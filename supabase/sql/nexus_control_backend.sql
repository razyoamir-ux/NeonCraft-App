-- Nexus Craft Control backend schema.
-- This file documents the schema already applied to the Nexuscraft Supabase project.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to service_role;

create table if not exists public.nexus_server_status (
  server_id text primary key,
  server_name text not null default '§1Nexuscraft',
  is_online boolean not null default false,
  online_players integer not null default 0 check (online_players >= 0),
  max_players integer not null default 0 check (max_players >= 0),
  minecraft_version text not null default '',
  motd text not null default '',
  player_names jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.nexus_server_status add column if not exists server_name text not null default '§1Nexuscraft';
alter table public.nexus_server_status enable row level security;
drop policy if exists "Public can read Nexus server status" on public.nexus_server_status;
create policy "Public can read Nexus server status"
  on public.nexus_server_status for select to anon, authenticated using (true);
revoke all on public.nexus_server_status from public;
grant select on public.nexus_server_status to anon, authenticated;
grant all on public.nexus_server_status to service_role;

create table if not exists public.nexus_server_events (
  id uuid primary key default gen_random_uuid(),
  server_id text not null,
  event_type text not null check (event_type in ('player_join','player_quit')),
  player_uuid uuid,
  player_name text not null check (char_length(player_name) between 1 and 16),
  occurred_at timestamptz not null default now()
);
alter table public.nexus_server_events enable row level security;
revoke all on public.nexus_server_events from public, anon, authenticated;
grant all on public.nexus_server_events to service_role;
create index if not exists nexus_server_events_occurred_idx
  on public.nexus_server_events (occurred_at desc);

create table if not exists private.nexus_user_roles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('staff','admin','owner')),
  active boolean not null default true,
  granted_at timestamptz not null default now()
);
alter table private.nexus_user_roles enable row level security;
revoke all on private.nexus_user_roles from public, anon, authenticated;
grant all on private.nexus_user_roles to service_role;

create table if not exists private.nexus_control_commands (
  id uuid primary key default gen_random_uuid(),
  server_id text not null,
  command_type text not null check (command_type in ('kick','ban','pardon','mute','unmute','broadcast','console')),
  player_name text not null check (player_name ~ '^[A-Za-z0-9_]{3,16}$'),
  reason text not null default '' check (char_length(reason) <= 200),
  duration_seconds integer check (duration_seconds is null or duration_seconds between 60 and 604800),
  created_by uuid not null references auth.users(id),
  status text not null default 'pending' check (status in ('pending','claimed','completed','failed','expired')),
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  completed_at timestamptz,
  expires_at timestamptz not null default (now() + interval '10 minutes')
);
alter table private.nexus_control_commands enable row level security;
revoke all on private.nexus_control_commands from public, anon, authenticated;
grant all on private.nexus_control_commands to service_role;
create index if not exists nexus_control_commands_poll_idx
  on private.nexus_control_commands (server_id, status, created_at);

create table if not exists private.nexus_control_audit (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id),
  server_id text not null,
  action text not null,
  target_player text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
alter table private.nexus_control_audit enable row level security;
revoke all on private.nexus_control_audit from public, anon, authenticated;
grant all on private.nexus_control_audit to service_role;
create index if not exists nexus_control_audit_created_idx
  on private.nexus_control_audit (created_at desc);

create or replace function public.nexus_claim_commands(p_server_id text)
returns table(id uuid, command_type text, player_name text, reason text, duration_seconds integer)
language plpgsql security definer set search_path = ''
as $$
begin
  return query
  with picked as (
    select c.id from private.nexus_control_commands c
    where c.server_id = p_server_id and c.status = 'pending' and c.expires_at > now()
    order by c.created_at asc for update skip locked limit 10
  ), claimed as (
    update private.nexus_control_commands c set status = 'claimed', claimed_at = now()
    from picked p where c.id = p.id
    returning c.id, c.command_type, c.player_name, c.reason, c.duration_seconds
  )
  select claimed.id, claimed.command_type, claimed.player_name, claimed.reason, claimed.duration_seconds
  from claimed;
end;
$$;
revoke all on function public.nexus_claim_commands(text) from public, anon, authenticated;
grant execute on function public.nexus_claim_commands(text) to service_role;

create or replace function public.nexus_expire_commands()
returns integer language plpgsql security definer set search_path = ''
as $$
declare affected integer;
begin
  update private.nexus_control_commands set status = 'expired'
  where status in ('pending','claimed') and expires_at <= now();
  get diagnostics affected = row_count;
  return affected;
end;
$$;
revoke all on function public.nexus_expire_commands() from public, anon, authenticated;
grant execute on function public.nexus_expire_commands() to service_role;

create or replace function public.nexus_create_command(
  p_actor_id uuid, p_server_id text, p_command_type text,
  p_player_name text, p_reason text, p_duration_seconds integer
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare actor_role text; command_id uuid;
begin
  select r.role into actor_role from private.nexus_user_roles r
  where r.user_id = p_actor_id and r.active = true;
  if actor_role is null then raise exception 'not_authorized' using errcode = '42501'; end if;
  if p_command_type not in ('kick','ban','pardon','mute','unmute','broadcast','console') then
    raise exception 'invalid_command' using errcode = '22023';
  end if;
  if actor_role = 'staff' and p_command_type not in ('kick','mute','unmute') then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  if p_command_type in ('ban','pardon','broadcast') and actor_role not in ('admin','owner') then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  if p_command_type = 'console' and actor_role <> 'owner' then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  if actor_role not in ('staff','admin','owner') then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  insert into private.nexus_control_commands
    (server_id,command_type,player_name,reason,duration_seconds,created_by)
  values (p_server_id,p_command_type,p_player_name,coalesce(p_reason,''),p_duration_seconds,p_actor_id)
  returning id into command_id;
  insert into private.nexus_control_audit(actor_id,server_id,action,target_player,details)
  values (p_actor_id,p_server_id,p_command_type,p_player_name,
    jsonb_build_object('command_id',command_id,'reason',coalesce(p_reason,''),'duration_seconds',p_duration_seconds));
  return command_id;
end;
$$;
revoke all on function public.nexus_create_command(uuid,text,text,text,text,integer) from public, anon, authenticated;
grant execute on function public.nexus_create_command(uuid,text,text,text,text,integer) to service_role;

create or replace function public.nexus_get_user_role(p_user_id uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select r.role from private.nexus_user_roles r
  where r.user_id = p_user_id and r.active = true limit 1;
$$;
revoke all on function public.nexus_get_user_role(uuid) from public, anon, authenticated;
grant execute on function public.nexus_get_user_role(uuid) to service_role;

-- Replay protection for signed server requests.
create table if not exists private.nexus_bridge_nonces (
  signature text primary key,
  created_at timestamptz not null default now()
);
alter table private.nexus_bridge_nonces enable row level security;
revoke all on private.nexus_bridge_nonces from public, anon, authenticated;
grant all on private.nexus_bridge_nonces to service_role;

create or replace function public.nexus_consume_bridge_nonce(p_signature text)
returns boolean language plpgsql security definer set search_path = ''
as $$
begin
  delete from private.nexus_bridge_nonces where created_at < now() - interval '10 minutes';
  insert into private.nexus_bridge_nonces(signature) values (p_signature);
  return true;
exception when unique_violation then
  return false;
end;
$$;
revoke all on function public.nexus_consume_bridge_nonce(text) from public, anon, authenticated;
grant execute on function public.nexus_consume_bridge_nonce(text) to service_role;

-- Mark a claimed server command as completed or failed after execution.
create or replace function public.nexus_complete_command(p_command_id uuid, p_success boolean)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare affected integer; target_name text; target_server text;
begin
  update private.nexus_control_commands
     set status = case when p_success then 'completed' else 'failed' end,
         completed_at = now()
   where id = p_command_id and status = 'claimed'
   returning player_name, server_id into target_name, target_server;
  get diagnostics affected = row_count;
  if affected = 0 then return false; end if;
  insert into private.nexus_control_audit(actor_id,server_id,action,target_player,details)
  values (null,target_server,
    case when p_success then 'execution_completed' else 'execution_failed' end,
    target_name,jsonb_build_object('command_id',p_command_id));
  return true;
end;
$$;
revoke all on function public.nexus_complete_command(uuid,boolean) from public, anon, authenticated;
grant execute on function public.nexus_complete_command(uuid,boolean) to service_role;


-- Nexus Craft Controller application features (December 2026).
-- All app-private data is service-role-only; the mobile client uses the Edge Function.
create table if not exists public.nexus_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  minecraft_uuid uuid unique,
  minecraft_name text,
  notifications_enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  linked_at timestamptz
);
alter table public.nexus_profiles enable row level security;
revoke all on public.nexus_profiles from public, anon, authenticated;
grant all on public.nexus_profiles to service_role;

create table if not exists public.nexus_link_codes (
  code text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  expires_at timestamptz not null,
  used_at timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.nexus_app_messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  check (sender_id <> recipient_id)
);
create table if not exists public.nexus_tasks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 100),
  description text not null default '' check (char_length(description) <= 1000),
  is_done boolean not null default false,
  due_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.nexus_friendships (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references auth.users(id) on delete cascade,
  addressee_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (requester_id <> addressee_id),
  unique (requester_id, addressee_id)
);
alter table public.nexus_link_codes enable row level security;
alter table public.nexus_app_messages enable row level security;
alter table public.nexus_tasks enable row level security;
alter table public.nexus_friendships enable row level security;
revoke all on public.nexus_link_codes, public.nexus_app_messages, public.nexus_tasks, public.nexus_friendships from public, anon, authenticated;
grant all on public.nexus_link_codes, public.nexus_app_messages, public.nexus_tasks, public.nexus_friendships to service_role;

create or replace function public.nexus_consume_link_code(p_code text, p_player_uuid uuid, p_player_name text)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare linked_user uuid;
begin
  if p_code !~ '^[A-Z0-9]{8,12}$' or p_player_name !~ '^[A-Za-z0-9_]{3,16}$' then return false; end if;
  select c.user_id into linked_user from public.nexus_link_codes c
   where c.code = p_code and c.used_at is null and c.expires_at > now() for update;
  if linked_user is null then return false; end if;
  update public.nexus_link_codes set used_at = now() where code = p_code;
  insert into public.nexus_profiles(user_id,minecraft_uuid,minecraft_name,linked_at,updated_at)
  values (linked_user,p_player_uuid,p_player_name,now(),now())
  on conflict (user_id) do update set minecraft_uuid=excluded.minecraft_uuid,
    minecraft_name=excluded.minecraft_name,linked_at=now(),updated_at=now();
  return true;
exception when unique_violation then return false;
end;
$$;
revoke all on function public.nexus_consume_link_code(text,uuid,text) from public, anon, authenticated;
grant execute on function public.nexus_consume_link_code(text,uuid,text) to service_role;
