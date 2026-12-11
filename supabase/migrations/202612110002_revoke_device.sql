-- Revoking a device signs it out of the account: its Auth session ends, and
-- it can no longer upload usage, AI passes or shared changes. What it already
-- recorded stays. Signing in on it again (a newer Auth session) restores it.
begin;

alter table public.devices
  add column revoked_at timestamptz,
  add column session_id uuid;

-- Clients cannot set revoked_at or session_id themselves. Each upsert records
-- the Auth session it came from; a revoked row comes back only from a session
-- created after it was revoked.
create function public.session_started(session uuid) returns timestamptz
language sql stable security definer set search_path = '' as $$
  select created_at from auth.sessions where id = session and user_id = auth.uid();
$$;

-- Not security definer: revoke_device's own update runs as its owner and
-- passes through.
create function public.guard_device() returns trigger
language plpgsql set search_path = '' as $$
declare
  session uuid := nullif(auth.jwt()->>'session_id', '')::uuid;
  signed_in timestamptz;
begin
  if current_user <> 'authenticated' then return new; end if;
  if session is not null and exists(
    select 1 from public.devices d
    where d.user_id = new.user_id and d.session_id = session
      and d.revoked_at is not null and d.id <> new.id
  ) then
    raise exception 'This device was removed from the account' using errcode = '42501';
  end if;
  if tg_op = 'INSERT' then
    new.revoked_at := null;
    new.session_id := session;
    return new;
  end if;
  new.revoked_at := old.revoked_at;
  new.session_id := coalesce(session, old.session_id);
  if old.revoked_at is not null then
    signed_in := public.session_started(session);
    if signed_in is null or signed_in <= old.revoked_at then
      new.session_id := old.session_id;
      return new;
    end if;
    new.revoked_at := null;
  end if;
  return new;
end;
$$;
create trigger devices_guard before insert or update on public.devices
  for each row execute function public.guard_device();

create function public.revoke_device(p_device_id text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  owner uuid := auth.uid();
  session uuid := nullif(auth.jwt()->>'session_id', '')::uuid;
  target uuid;
begin
  if owner is null then
    raise exception 'Sign in to remove a device' using errcode = '42501';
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

create function public.active_device(owner uuid, device text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(
    select 1 from public.devices
    where user_id = owner and owner = auth.uid() and id = device
      and revoked_at is null
  );
$$;

create policy active_device_add on public.usage_intervals as restrictive
  for insert to authenticated
  with check (public.active_device(user_id, device_id));
create policy active_device_change on public.usage_intervals as restrictive
  for update to authenticated
  using (true)
  with check (public.active_device(user_id, device_id));
create policy active_device_add on public.ai_passes as restrictive
  for insert to authenticated
  with check (public.active_device(user_id, device_id));

create function public.guard_shared_writer() returns trigger
language plpgsql set search_path = '' as $$
begin
  if not public.active_device(new.user_id, new.updated_by) then
    raise exception 'This device was removed from the account' using errcode = '42501';
  end if;
  return new;
end;
$$;
create trigger shared_state_writer before insert or update on public.shared_state
  for each row execute function public.guard_shared_writer();

-- A removed device must not delete its row and join again unrevoked.
revoke delete on public.devices from authenticated;
revoke all on function public.guard_device(), public.guard_shared_writer()
  from public, anon, authenticated;
revoke all on function public.revoke_device(text), public.active_device(uuid, text),
  public.session_started(uuid) from public, anon, authenticated;
grant execute on function public.revoke_device(text), public.active_device(uuid, text),
  public.session_started(uuid) to authenticated;
commit;
