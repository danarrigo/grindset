-- A device that signed out offline leaves its old Auth session behind. When the
-- user signs in again on the same device, the newer session takes the device
-- row over from the older live one, unless it already owns another device.
begin;

create or replace function public.guard_device() returns trigger
language plpgsql set search_path = '' as $$
declare
  session uuid := nullif(auth.jwt()->>'session_id', '')::uuid;
  signed_in timestamptz;
  owner_started timestamptz;
begin
  if current_user <> 'authenticated' then return new; end if;
  if tg_op = 'INSERT' then
    if not public.session_active() then
      raise exception 'This device was removed from the account' using errcode = '42501';
    end if;
    new.revoked_at := null;
    new.session_id := session;
    return new;
  end if;
  if old.revoked_at is null then
    if not public.session_active() then
      raise exception 'This device was removed from the account' using errcode = '42501';
    end if;
    if old.session_id is not null and old.session_id <> session then
      owner_started := public.session_started(old.session_id);
      if owner_started is not null then
        signed_in := public.session_started(session);
        if signed_in is null or signed_in <= owner_started or exists(
          select 1 from public.devices d
          where d.user_id = new.user_id and d.session_id = session and d.id <> new.id
        ) then
          raise exception 'Another active session owns this device' using errcode = '42501';
        end if;
      end if;
    end if;
    new.revoked_at := null;
    new.session_id := session;
    return new;
  end if;
  signed_in := public.session_started(session);
  if signed_in is not null and signed_in > old.revoked_at then
    if exists(
      select 1 from public.devices d
      where d.user_id = new.user_id and d.session_id = session
        and d.revoked_at is not null and d.id <> new.id
    ) then
      raise exception 'This device was removed from the account' using errcode = '42501';
    end if;
    new.revoked_at := null;
    new.session_id := session;
    return new;
  end if;
  if session is not null and session = old.session_id then
    new.revoked_at := old.revoked_at;
    new.session_id := old.session_id;
    return new;
  end if;
  raise exception 'This device was removed from the account' using errcode = '42501';
end;
$$;

revoke all on function public.guard_device() from public, anon, authenticated;
commit;
