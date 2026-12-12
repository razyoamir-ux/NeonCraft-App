create table if not exists public.nexus_social_links (
 server_id text primary key,
 rubika_url text,
 myket_url text,
 updated_by uuid references auth.users(id) on delete set null,
 updated_at timestamptz not null default now(),
 constraint nexus_social_links_rubika_https check (rubika_url is null or rubika_url ~* '^https://'),
 constraint nexus_social_links_myket_https check (myket_url is null or myket_url ~* '^https://')
);
alter table public.nexus_social_links enable row level security;
revoke all on public.nexus_social_links from anon, authenticated;
grant all on public.nexus_social_links to service_role;
