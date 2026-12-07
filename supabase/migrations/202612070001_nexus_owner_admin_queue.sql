-- NexusBridge 0.5.0 owner-only administration queue.
create table if not exists private.nexus_admin_commands (
  id uuid primary key default gen_random_uuid(),
  server_id text not null,
  operation text not null check (operation in ('file_list','file_read','file_write','file_delete','permission_toggle')),
  payload jsonb not null default '{}'::jsonb,
  created_by uuid not null references auth.users(id),
  status text not null default 'pending' check (status in ('pending','claimed','completed','failed','expired')),
  result jsonb,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  completed_at timestamptz,
  expires_at timestamptz not null default (now() + interval '5 minutes')
);
alter table private.nexus_admin_commands enable row level security;
revoke all on private.nexus_admin_commands from public, anon, authenticated;
grant all on private.nexus_admin_commands to service_role;
create index if not exists nexus_admin_commands_poll_idx
  on private.nexus_admin_commands(server_id,status,created_at);

create or replace function public.nexus_create_admin_command(
  p_actor_id uuid, p_server_id text, p_operation text, p_payload jsonb
) returns uuid language plpgsql security definer set search_path = ''
as $$
declare actor_role text; command_id uuid;
begin
  select r.role into actor_role from private.nexus_user_roles r
   where r.user_id=p_actor_id and r.active=true;
  if actor_role is distinct from 'owner' then raise exception 'not_authorized' using errcode='42501'; end if;
  if p_operation not in ('file_list','file_read','file_write','file_delete','permission_toggle') then
    raise exception 'invalid_operation' using errcode='22023';
  end if;
  if pg_column_size(p_payload)>600000 then raise exception 'payload_too_large' using errcode='22023'; end if;
  insert into private.nexus_admin_commands(server_id,operation,payload,created_by)
  values(p_server_id,p_operation,coalesce(p_payload,'{}'::jsonb),p_actor_id)
  returning id into command_id;
  insert into private.nexus_control_audit(actor_id,server_id,action,details)
  values(p_actor_id,p_server_id,'admin_'||p_operation,jsonb_build_object('command_id',command_id));
  return command_id;
end;
$$;
revoke all on function public.nexus_create_admin_command(uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.nexus_create_admin_command(uuid,text,text,jsonb) to service_role;

create or replace function public.nexus_claim_admin_commands(p_server_id text)
returns table(id uuid,operation text,payload jsonb)
language plpgsql security definer set search_path = ''
as $$
begin
 update private.nexus_admin_commands set status='expired'
  where status in ('pending','claimed') and expires_at<=now();
 return query
 with picked as (
   select c.id from private.nexus_admin_commands c
   where c.server_id=p_server_id and c.status='pending' and c.expires_at>now()
   order by c.created_at asc for update skip locked limit 5
 ), claimed as (
   update private.nexus_admin_commands c set status='claimed',claimed_at=now()
   from picked p where c.id=p.id returning c.id,c.operation,c.payload
 )
 select claimed.id,claimed.operation,claimed.payload from claimed;
end;
$$;
revoke all on function public.nexus_claim_admin_commands(text) from public,anon,authenticated;
grant execute on function public.nexus_claim_admin_commands(text) to service_role;

create or replace function public.nexus_complete_admin_command(p_command_id uuid,p_success boolean,p_result jsonb)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare target_server text; target_actor uuid; target_operation text;
begin
 update private.nexus_admin_commands
 set status=case when p_success then 'completed' else 'failed' end,
     result=coalesce(p_result,'{}'::jsonb),completed_at=now()
 where id=p_command_id and status='claimed'
 returning server_id,created_by,operation into target_server,target_actor,target_operation;
 if target_server is null then return false; end if;
 insert into private.nexus_control_audit(actor_id,server_id,action,details)
 values(target_actor,target_server,'admin_'||target_operation||case when p_success then '_completed' else '_failed' end,
        jsonb_build_object('command_id',p_command_id,'result',coalesce(p_result,'{}'::jsonb)));
 return true;
end;
$$;
revoke all on function public.nexus_complete_admin_command(uuid,boolean,jsonb) from public,anon,authenticated;
grant execute on function public.nexus_complete_admin_command(uuid,boolean,jsonb) to service_role;
