-- A newer sign-in that takes a device over from an older live session ends
-- that older session, so it can no longer act for the account. guard_device()
-- runs as the client and cannot delete Auth sessions; like revoke_device(),
-- this security-definer trigger does it, after guard_device() allowed the
-- takeover. Clients cannot call a trigger function.
--
-- require_pass_grant() runs before row-level security checks the new row, so
-- a pass for another account is refused before it can learn whether that
-- account has an unused AI check.
begin;

create function public.end_replaced_session() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from auth.sessions where id = old.session_id and user_id = old.user_id;
  return null;
end;
$$;
revoke all on function public.end_replaced_session() from public, anon, authenticated;

create trigger devices_end_replaced_session after update on public.devices
  for each row
  when (old.session_id is not null
        and new.session_id is distinct from old.session_id
        and old.revoked_at is null
        and new.revoked_at is null)
  execute function public.end_replaced_session();

create or replace function public.require_pass_grant() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  grant_id bigint;
begin
  if pg_catalog.current_setting('role', true) in ('authenticated', 'anon')
     and new.user_id is distinct from auth.uid() then
    raise exception 'new row violates row-level security policy for table "ai_passes"'
      using errcode = '42501';
  end if;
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
