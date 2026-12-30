-- Let any active device rename itself or a sibling device without changing
-- session ownership or last_seen_at, and prevent routine device heartbeat
-- upserts from clobbering a custom label.
begin;

create or replace function public.touch_device() returns trigger language plpgsql
set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and current_user <> 'authenticated' then
    return new;
  end if;
  new.last_seen_at := pg_catalog.clock_timestamp();
  return new;
end;
$$;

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
    new.label := old.label;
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
    new.label := old.label;
    new.revoked_at := null;
    new.session_id := session;
    return new;
  end if;
  if session is not null and session = old.session_id then
    new.label := old.label;
    new.revoked_at := old.revoked_at;
    new.session_id := old.session_id;
    return new;
  end if;
  raise exception 'This device was removed from the account' using errcode = '42501';
end;
$$;

create or replace function public.rename_device(p_device_id text, p_label text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  owner uuid := auth.uid();
  trimmed text := pg_catalog.btrim(coalesce(p_label, ''));
begin
  if owner is null then
    raise exception 'Sign in to rename a device' using errcode = '42501';
  end if;
  if not public.session_active() then
    raise exception 'This device was removed from the account' using errcode = '42501';
  end if;
  if length(trimmed) not between 1 and 120 then
    raise exception 'Choose a device name between 1 and 120 characters' using errcode = '22023';
  end if;
  update public.devices set label = trimmed
    where user_id = owner and id = p_device_id and revoked_at is null;
end;
$$;

revoke all on function public.touch_device(), public.guard_device()
  from public, anon, authenticated;
revoke all on function public.rename_device(text, text)
  from public, anon, authenticated;
grant execute on function public.rename_device(text, text) to authenticated;
commit;
