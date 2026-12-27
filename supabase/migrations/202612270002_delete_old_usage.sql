-- The app shows the last 7 days. Usage that ended more than 30 days ago is
-- deleted every night at 19:17 UTC. Each device keeps its own copy.
begin;

create function public.delete_old_usage() returns bigint
language plpgsql set search_path = '' as $$
declare
  deleted bigint;
begin
  delete from public.usage_intervals
    where ended_at < pg_catalog.now() - interval '30 days';
  get diagnostics deleted = row_count;
  return deleted;
end;
$$;
revoke all on function public.delete_old_usage() from public, anon, authenticated;

-- PostgreSQL without pg_cron, as in the tests, gets everything but the schedule.
do $$ begin
  if not exists(select 1 from pg_catalog.pg_available_extensions where name = 'pg_cron') then
    raise notice 'pg_cron is not available: old usage is not deleted by itself.';
    return;
  end if;
  create extension if not exists pg_cron;
  perform cron.schedule('delete-old-usage', '17 19 * * *', 'select public.delete_old_usage()');
end $$;

commit;
