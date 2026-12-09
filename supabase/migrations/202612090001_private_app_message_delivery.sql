-- Durable private app-to-Minecraft delivery queue.
alter table public.nexus_app_messages
  add column if not exists delivery_status text not null default 'not_queued'
    check (delivery_status in ('not_queued','queued','delivered')),
  add column if not exists delivered_at timestamptz,
  add column if not exists delivery_error text;
create table if not exists private.nexus_server_message_queue (
  id uuid primary key default gen_random_uuid(),
  app_message_id uuid not null unique references public.nexus_app_messages(id) on delete cascade,
  server_id text not null,
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  sender_name text not null, recipient_uuid uuid not null, recipient_name text not null,
  body text not null check (char_length(body) between 1 and 1000),
  status text not null default 'pending' check (status in ('pending','claimed','delivered')),
  attempts integer not null default 0 check (attempts >= 0),
  created_at timestamptz not null default now(), claimed_at timestamptz,
  delivered_at timestamptz, last_error text
);
alter table private.nexus_server_message_queue enable row level security;
revoke all on private.nexus_server_message_queue from public,anon,authenticated;
grant all on private.nexus_server_message_queue to service_role;
create index if not exists nexus_server_message_queue_poll_idx on private.nexus_server_message_queue(server_id,status,created_at);

create or replace function public.nexus_enqueue_app_message(p_server_id text,p_sender_id uuid,p_recipient_id uuid,p_body text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare sender_profile record; recipient_profile record; message_id uuid;
begin
  if p_server_id is null or char_length(p_server_id)<1 or char_length(p_server_id)>80
     or p_sender_id is null or p_recipient_id is null or p_sender_id=p_recipient_id or p_body is null
     or char_length(btrim(p_body))<1 or char_length(p_body)>1000 then
    raise exception 'invalid_message' using errcode='22023';
  end if;
  select minecraft_uuid,minecraft_name into sender_profile from public.nexus_profiles where user_id=p_sender_id;
  select minecraft_uuid,minecraft_name into recipient_profile from public.nexus_profiles where user_id=p_recipient_id;
  if sender_profile.minecraft_uuid is null or sender_profile.minecraft_name is null then raise exception 'sender_not_linked'; end if;
  if recipient_profile.minecraft_uuid is null or recipient_profile.minecraft_name is null then raise exception 'recipient_not_linked'; end if;
  insert into public.nexus_app_messages(sender_id,recipient_id,body,delivery_status)
    values(p_sender_id,p_recipient_id,btrim(p_body),'queued') returning id into message_id;
  insert into private.nexus_server_message_queue(app_message_id,server_id,sender_id,recipient_id,sender_name,recipient_uuid,recipient_name,body)
    values(message_id,p_server_id,p_sender_id,p_recipient_id,sender_profile.minecraft_name,recipient_profile.minecraft_uuid,recipient_profile.minecraft_name,btrim(p_body));
  insert into private.nexus_control_audit(actor_id,server_id,action,target_player,details)
    values(p_sender_id,p_server_id,'app_message_queued',recipient_profile.minecraft_name,
      jsonb_build_object('message_id',message_id,'sender_name',sender_profile.minecraft_name));
  return message_id;
end;
$$;
revoke all on function public.nexus_enqueue_app_message(text,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.nexus_enqueue_app_message(text,uuid,uuid,text) to service_role;

create or replace function public.nexus_claim_app_messages(p_server_id text,p_online_uuids uuid[])
returns table(id uuid,sender_name text,recipient_uuid uuid,body text)
language plpgsql security definer set search_path = ''
as $$
begin
  update private.nexus_server_message_queue set status='pending',claimed_at=null
   where server_id=p_server_id and status='claimed' and claimed_at<now()-interval '90 seconds';
  return query
  with picked as (
    select q.id from private.nexus_server_message_queue q where q.server_id=p_server_id and q.status='pending'
      and q.recipient_uuid=any(coalesce(p_online_uuids,'{}'::uuid[]))
    order by q.created_at asc for update skip locked limit 25
  ), claimed as (
    update private.nexus_server_message_queue q set status='claimed',claimed_at=now(),attempts=q.attempts+1
      from picked p where q.id=p.id returning q.id,q.sender_name,q.recipient_uuid,q.body
  ) select claimed.id,claimed.sender_name,claimed.recipient_uuid,claimed.body from claimed;
end;
$$;
revoke all on function public.nexus_claim_app_messages(text,uuid[]) from public,anon,authenticated;
grant execute on function public.nexus_claim_app_messages(text,uuid[]) to service_role;

create or replace function public.nexus_complete_app_message(p_queue_id uuid,p_success boolean,p_error text default null)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare q record;
begin
  update private.nexus_server_message_queue set status=case when p_success then 'delivered' else 'pending' end,
    claimed_at=null,delivered_at=case when p_success then now() else null end,
    last_error=case when p_success then null else left(coalesce(p_error,'delivery_failed'),240) end
   where id=p_queue_id and status='claimed'
   returning app_message_id,server_id,sender_id,recipient_name,sender_name into q;
  if not found then return false; end if;
  update public.nexus_app_messages set delivery_status=case when p_success then 'delivered' else 'queued' end,
    delivered_at=case when p_success then now() else null end,
    delivery_error=case when p_success then null else left(coalesce(p_error,'delivery_failed'),240) end
   where id=q.app_message_id;
  insert into private.nexus_control_audit(actor_id,server_id,action,target_player,details)
    values(q.sender_id,q.server_id,case when p_success then 'app_message_delivered' else 'app_message_delivery_retry' end,
      q.recipient_name,jsonb_build_object('sender_name',q.sender_name,'message_id',q.app_message_id,
      'error',case when p_success then null else left(coalesce(p_error,'delivery_failed'),240) end));
  return true;
end;
$$;
revoke all on function public.nexus_complete_app_message(uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.nexus_complete_app_message(uuid,boolean,text) to service_role;
