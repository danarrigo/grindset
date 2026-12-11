-- Earned time, one row per account: whether blocking rules need minutes
-- earned by focusing, and how many focused minutes earn one. A table of its
-- own, like ai_passes: a new shared_state setting would stop older app
-- versions' shared sync.
begin;

create table public.earned_time (
  user_id uuid primary key references auth.users(id) on delete cascade,
  enabled boolean not null,
  focus_minutes integer not null check (focus_minutes between 1 and 120),
  updated_at timestamptz not null default now()
);

create function public.touch_earned_time() returns trigger language plpgsql
set search_path = '' as $$
begin
  new.updated_at := pg_catalog.clock_timestamp();
  return new;
end;
$$;
create trigger earned_time_touch before insert or update on public.earned_time
  for each row execute function public.touch_earned_time();

alter table public.earned_time enable row level security;
create policy owner_only on public.earned_time for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
revoke all on public.earned_time from public, anon, authenticated;
grant select, insert, update on public.earned_time to authenticated;
revoke all on function public.touch_earned_time() from public, anon, authenticated;
commit;
