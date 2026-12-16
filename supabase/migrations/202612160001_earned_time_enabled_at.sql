-- When earned time was last turned on. App use before then does not count
-- against that day's earned minutes. The server sets it, so every device
-- agrees and app versions that never send it keep working. Null on rows from
-- before this column means the whole day counts.
begin;

alter table public.earned_time add column enabled_at timestamptz;

create function public.set_earned_time_enabled_at() returns trigger language plpgsql
set search_path = '' as $$
begin
  if not new.enabled then
    new.enabled_at := null;
  elsif tg_op = 'UPDATE' and old.enabled then
    new.enabled_at := old.enabled_at;
  else
    new.enabled_at := pg_catalog.clock_timestamp();
  end if;
  return new;
end;
$$;
create trigger earned_time_enabled_at before insert or update on public.earned_time
  for each row execute function public.set_earned_time_enabled_at();

revoke all on function public.set_earned_time_enabled_at() from public, anon, authenticated;
commit;
