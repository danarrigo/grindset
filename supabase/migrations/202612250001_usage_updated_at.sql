-- When the server last stored a change to a usage row, so a device can ask
-- only for what changed. Clients that do not know the column keep working.
begin;

alter table public.usage_intervals
  add column updated_at timestamptz not null default now();
create index usage_intervals_user_updated on public.usage_intervals(user_id, updated_at);

create function public.stamp_usage() returns trigger language plpgsql
set search_path = '' as $$
begin
  new.updated_at := pg_catalog.clock_timestamp();
  return new;
end;
$$;
create trigger usage_stamp before insert on public.usage_intervals
  for each row execute function public.stamp_usage();

create or replace function public.preserve_usage_identity() returns trigger language plpgsql
set search_path = '' as $$
begin
  if new.device_id <> old.device_id or new.source <> old.source
     or new.started_at <> old.started_at then
    raise exception 'Usage interval identity is immutable';
  end if;
  new.ended_at := greatest(new.ended_at, old.ended_at);
  new.updated_at := case when new.ended_at > old.ended_at
    then pg_catalog.clock_timestamp() else old.updated_at end;
  return new;
end;
$$;

revoke all on function public.stamp_usage(), public.preserve_usage_identity()
  from public, anon, authenticated;
commit;
