-- A retried upload of a pass the server already stores does nothing, even when
-- no AI check is linked to it (e.g. it was uploaded before checks were needed).
begin;

create or replace function public.require_pass_grant() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  grant_id bigint;
begin
  -- A retried upload of a stored pass: the insert then does nothing.
  if exists(select 1 from public.unlock_checks
            where user_id = new.user_id and pass_id = new.id)
     or exists(select 1 from public.ai_passes
               where user_id = new.user_id and id = new.id) then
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
revoke all on function public.require_pass_grant() from public, anon, authenticated;

commit;
