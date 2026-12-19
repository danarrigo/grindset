-- An AI pass needs an AI check that allowed it. The unlock-check function
-- records the allowed minutes; each allowed check covers one pass, no longer
-- than those minutes, starting within 12 hours of the check (device clocks can
-- be off). App versions that upload their own passes keep working unchanged.
begin;

alter table public.unlock_checks
  add column pass_minutes integer check (pass_minutes between 1 and 30),
  add column pass_id text;
create unique index unlock_checks_pass on public.unlock_checks (user_id, pass_id)
  where pass_id is not null;

create function public.require_pass_grant() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  grant_id bigint;
begin
  -- A retried upload of a stored pass: the insert then does nothing.
  if exists(select 1 from public.unlock_checks
            where user_id = new.user_id and pass_id = new.id) then
    return new;
  end if;
  select id into grant_id from public.unlock_checks
    where user_id = new.user_id
      and allowed
      and pass_id is null
      and checked_at between new.started_at - interval '12 hours'
                         and new.started_at + interval '12 hours'
      and new.ended_at - new.started_at
          <= pg_catalog.make_interval(mins => coalesce(pass_minutes, 30))
    order by checked_at
    limit 1
    for update skip locked;
  if grant_id is null then
    raise exception 'No AI check allowed this pass' using errcode = '42501';
  end if;
  update public.unlock_checks set pass_id = new.id where id = grant_id;
  return new;
end;
$$;
create trigger ai_passes_require_grant before insert on public.ai_passes
  for each row execute function public.require_pass_grant();
revoke all on function public.require_pass_grant() from public, anon, authenticated;

commit;
