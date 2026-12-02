-- Time an AI allowed in one app or site, so every device of the account leaves
-- it out of earned minutes. A table of its own: app versions without it never
-- read it, while a new shared_state kind would stop their shared sync.
begin;

create table public.ai_passes (
  user_id uuid not null references auth.users(id) on delete cascade,
  id text not null check (length(id) between 1 and 200),
  device_id text not null,
  source text not null check (public.valid_source(source)),
  started_at timestamptz not null,
  ended_at timestamptz not null,
  primary key (user_id, id),
  foreign key (user_id, device_id) references public.devices(user_id, id) on delete cascade,
  -- The app never grants more than 30 minutes at once.
  check (ended_at > started_at and ended_at <= started_at + interval '30 minutes')
);
create index ai_passes_user_time on public.ai_passes(user_id, ended_at);

alter table public.ai_passes enable row level security;
create policy owner_read on public.ai_passes for select to authenticated
  using ((select auth.uid()) = user_id);
create policy owner_add on public.ai_passes for insert to authenticated
  with check ((select auth.uid()) = user_id);
-- Hosted defaults grant new tables to the API roles; a pass is only ever added.
revoke all on public.ai_passes from public, anon, authenticated;
grant select, insert on public.ai_passes to authenticated;
commit;
