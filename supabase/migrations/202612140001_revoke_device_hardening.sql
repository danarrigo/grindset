-- Close remaining privileges a revoked device held until its JWT expired:
-- deleting usage history, changing earned_time, revoking other devices, or
-- deleting the account.
begin;

create function public.session_active() returns boolean
language sql stable security definer set search_path = '' as $$
  with caller as (
    select auth.uid() as owner, nullif(auth.jwt()->>'session_id', '')::uuid as session
  )
  select owner is not null and (
    session is null
    or (
      exists(select 1 from auth.sessions s where s.id = session and s.user_id = owner)
      and not exists(
        select 1 from public.devices d
        where d.user_id = owner and d.session_id = session and d.revoked_at is not null
      )
    )
  )
  from caller;
$$;

revoke delete on public.usage_intervals from authenticated;

create or replace function public.active_device(owner uuid, device text) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.session_active() and exists(
    select 1 from public.devices
    where user_id = owner and owner = auth.uid() and id = device
      and revoked_at is null
  );
$$;

create policy active_session_add on public.earned_time as restrictive
  for insert to authenticated
  with check (public.session_active());
create policy active_session_change on public.earned_time as restrictive
  for update to authenticated
  using (public.session_active())
  with check (public.session_active());

create or replace function public.revoke_device(p_device_id text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  owner uuid := auth.uid();
  session uuid := nullif(auth.jwt()->>'session_id', '')::uuid;
  target uuid;
begin
  if owner is null then
    raise exception 'Sign in to remove a device' using errcode = '42501';
  end if;
  if not public.session_active() then
    raise exception 'This device was removed from the account' using errcode = '42501';
  end if;
  select session_id into target from public.devices
    where user_id = owner and id = p_device_id and revoked_at is null;
  if not found then return; end if;
  if target is not null and target = session then
    raise exception 'Sign out to remove this device' using errcode = '22023';
  end if;
  update public.devices set revoked_at = pg_catalog.clock_timestamp()
    where user_id = owner and id = p_device_id;
  if target is not null then
    delete from auth.sessions where id = target and user_id = owner;
  end if;
end;
$$;

create or replace function public.delete_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception 'Sign in to delete your account' using errcode = '42501';
  end if;
  if not public.session_active() then
    raise exception 'This device was removed from the account' using errcode = '42501';
  end if;
  delete from auth.users where id = auth.uid();
end;
$$;

revoke all on function public.session_active() from public, anon, authenticated;
grant execute on function public.session_active() to authenticated;
commit;
