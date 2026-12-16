-- Time the user marked as study in one app or site, so every device of the
-- account leaves it out of earned minutes and daily limits. Modeled on
-- ai_passes: a table of its own, which app versions without it never read.
begin;

create table public.study_periods (
  user_id uuid not null references auth.users(id) on delete cascade,
  id text not null check (length(id) between 1 and 200),
  device_id text not null,
  source text not null check (public.valid_source(source)),
  started_at timestamptz not null,
  ended_at timestamptz not null,
  primary key (user_id, id),
  foreign key (user_id, device_id) references public.devices(user_id, id) on delete cascade,
  -- A period ends with its account day at the latest: 25 hours on the day
  -- clocks go back.
  check (ended_at > started_at and ended_at <= started_at + interval '25 hours')
);
create index study_periods_user_time on public.study_periods(user_id, ended_at);

alter table public.study_periods enable row level security;
create policy owner_read on public.study_periods for select to authenticated
  using ((select auth.uid()) = user_id);
create policy owner_add on public.study_periods for insert to authenticated
  with check ((select auth.uid()) = user_id);
create policy active_device_add on public.study_periods as restrictive
  for insert to authenticated
  with check (public.active_device(user_id, device_id));
-- Hosted defaults grant new tables to the API roles; a period is only added.
revoke all on public.study_periods from public, anon, authenticated;
grant select, insert on public.study_periods to authenticated;
commit;
