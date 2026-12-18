-- Local PostgreSQL test-only Auth boundary. Not a Supabase deployment.
do $$ begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
end $$;
-- Match the hosted defaults that exposed anonymous RPC execution during live setup.
alter default privileges in schema public grant execute on functions to anon,authenticated;
create schema auth;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid;
$$;
grant usage on schema auth to authenticated,anon;
grant execute on function auth.uid() to authenticated,anon;
insert into auth.users values('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
create function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true),'')::jsonb, '{}'::jsonb);
$$;
grant execute on function auth.jwt() to authenticated,anon;
create table auth.sessions(id uuid primary key, user_id uuid not null references auth.users(id) on delete cascade, created_at timestamptz not null default clock_timestamp());
insert into auth.sessions(id,user_id,created_at) values
  ('11111111-1111-4111-8111-11111111111a','11111111-1111-4111-8111-111111111111',now()-interval '1 day'),
  ('22222222-2222-4222-8222-22222222222a','22222222-2222-4222-8222-222222222222',now()-interval '1 day');
