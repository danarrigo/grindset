-- Turning earned time off and on again must not give back the minutes used
-- today. A row turned off keeps the start it had and when it was turned off,
-- and takes that start again when it is turned on the same account day. A
-- kept_start of null with a turned_off_at means the whole day counted. The
-- server sets both, like enabled_at. An account without a row has earned time
-- on for the whole day, so a new row that is off keeps that.
begin;

alter table public.earned_time
  add column turned_off_at timestamptz,
  add column kept_start timestamptz;

create or replace function public.set_earned_time_enabled_at() returns trigger language plpgsql
set search_path = '' as $$
declare
  at timestamptz := pg_catalog.clock_timestamp();
  zone text;
begin
  new.turned_off_at := null;
  new.kept_start := null;
  if not new.enabled then
    new.enabled_at := null;
    if tg_op = 'INSERT' then
      new.turned_off_at := at;
    elsif old.enabled then
      new.turned_off_at := at;
      new.kept_start := old.enabled_at;
    else
      new.turned_off_at := old.turned_off_at;
      new.kept_start := old.kept_start;
    end if;
  elsif tg_op = 'UPDATE' and old.enabled then
    new.enabled_at := old.enabled_at;
  else
    new.enabled_at := at;
    if tg_op = 'UPDATE' and old.turned_off_at is not null then
      select z.name into zone
        from public.shared_state s
        join pg_catalog.pg_timezone_names z on z.name = s.value->>'timezone'
        where s.user_id = new.user_id and s.kind = 'setting' and s.id = 'timezone';
      if old.turned_off_at >= pg_catalog.date_trunc('day', at, coalesce(zone, 'UTC')) then
        new.enabled_at := old.kept_start;
      end if;
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.set_earned_time_enabled_at() from public, anon, authenticated;
commit;
