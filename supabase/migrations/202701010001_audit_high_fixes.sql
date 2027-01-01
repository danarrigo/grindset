-- High-severity audit fixes: a sign-in writes only as its own device and holds
-- one device on every path, a late offline edit no longer replaces a newer
-- earned time, and an AI pass matches the site and time it was allowed for.
-- Version 1.23.0 keeps working: what it does not send is optional.
begin;

create or replace function public.guard_device() returns trigger
language plpgsql set search_path = '' as $$
declare
  session uuid := nullif(auth.jwt()->>'session_id', '')::uuid;
  signed_in timestamptz;
  owner_started timestamptz;
  owns_another boolean;
begin
  if current_user <> 'authenticated' then return new; end if;
  -- Two requests of one sign-in wait for each other, so the second one sees
  -- the device the first one claimed.
  if session is not null and (tg_op = 'INSERT' or old.session_id is distinct from session) then
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('device:' || new.user_id::text || ':' || session::text, 0));
  end if;
  owns_another := exists(
    select 1 from public.devices d
    where d.user_id = new.user_id and d.session_id = session and d.id <> new.id
  );
  if tg_op = 'INSERT' then
    if not public.session_active() then
      raise exception 'This device was removed from the account' using errcode = '42501';
    end if;
    -- An upsert of a stored device runs this before its update. One that already
    -- has this session keeps working, also next to another from before this rule.
    if owns_another and not exists(
      select 1 from public.devices d
      where d.user_id = new.user_id and d.id = new.id and d.session_id = session
    ) then
      raise exception 'This sign-in already belongs to another device' using errcode = '42501';
    end if;
    new.revoked_at := null;
    new.session_id := session;
    return new;
  end if;
  if old.revoked_at is null then
    if not public.session_active() then
      raise exception 'This device was removed from the account' using errcode = '42501';
    end if;
    if old.session_id is distinct from session then
      owner_started := public.session_started(old.session_id);
      if owner_started is not null then
        signed_in := public.session_started(session);
        if signed_in is null or signed_in <= owner_started or owns_another then
          raise exception 'Another active session owns this device' using errcode = '42501';
        end if;
      elsif owns_another then
        raise exception 'This sign-in already belongs to another device' using errcode = '42501';
      end if;
    end if;
    new.label := old.label;
    new.revoked_at := null;
    new.session_id := session;
    return new;
  end if;
  signed_in := public.session_started(session);
  if signed_in is not null and signed_in > old.revoked_at then
    if owns_another then
      raise exception 'This sign-in already belongs to another device' using errcode = '42501';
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

-- Every sync registers its device first, which gives the row this session.
create or replace function public.active_device(owner uuid, device text) returns boolean
language sql stable security definer set search_path = '' as $$
  with caller as (
    select nullif(auth.jwt()->>'session_id', '')::uuid as session
  )
  select public.session_active() and exists(
    select 1 from public.devices d, caller
    where d.user_id = owner and owner = auth.uid() and d.id = device
      and d.revoked_at is null
      and (caller.session is null or d.session_id = caller.session)
  );
$$;

-- Any device in the account can undo study time, also of another device.
drop policy active_device_delete on public.study_periods;
create policy active_device_delete on public.study_periods as restrictive
  for delete to authenticated
  using (public.session_active());

-- p_expected_updated_at is the row's updated_at as the caller last saw it, or
-- -infinity when it saw none. A row that changed since then stays and is
-- returned. Version 1.23.0 does not send it and always saves. Replaced, not
-- added next to the old one, so its three-argument call stays unambiguous.
drop function public.save_earned_time(boolean, integer, boolean);
create function public.save_earned_time(
  p_enabled boolean, p_focus_minutes integer, p_keep_day boolean default false,
  p_expected_updated_at timestamptz default null
) returns public.earned_time
language plpgsql set search_path = '' as $$
declare
  owner uuid := auth.uid();
  saved public.earned_time;
begin
  if owner is null then
    raise exception 'Sign in to save earned time' using errcode = '42501';
  end if;
  if not public.session_active() then
    raise exception 'This device was removed from the account' using errcode = '42501';
  end if;
  if p_enabled is null or p_focus_minutes is null or p_focus_minutes not between 1 and 120 then
    raise exception 'Choose 1 to 120 focused minutes' using errcode = '22023';
  end if;
  if p_expected_updated_at is not null then
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('earned_time:' || owner::text, 0));
    select * into saved from public.earned_time where user_id = owner for update;
    if found and saved.updated_at <> p_expected_updated_at then
      return saved;
    end if;
  end if;
  if p_keep_day then
    insert into public.earned_time(user_id, enabled, focus_minutes)
      values(owner, false, p_focus_minutes)
      on conflict(user_id) do nothing;
  end if;
  insert into public.earned_time(user_id, enabled, focus_minutes)
    values(owner, p_enabled, p_focus_minutes)
    on conflict(user_id) do update
      set enabled = excluded.enabled, focus_minutes = excluded.focus_minutes
    returning * into saved;
  return saved;
end;
$$;

-- What an AI check allowed: pass_minutes is null when it was not for a pass,
-- pass_source is null when the app did not say what the pass is for.
alter table public.unlock_checks
  add column pass_source text check (pass_source is null or public.valid_source(pass_source));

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
      and pass_minutes is not null
      and (pass_source is null or pass_source = new.source)
      and checked_at between new.started_at - interval '15 minutes'
                         and new.started_at + interval '15 minutes'
      and new.ended_at - new.started_at <= pg_catalog.make_interval(mins => pass_minutes)
    order by pass_source is null, checked_at
    limit 1
    for update skip locked;
  if grant_id is null then
    raise exception 'No AI check allowed this pass' using errcode = '42501';
  end if;
  update public.unlock_checks set pass_id = new.id where id = grant_id;
  return new;
end;
$$;

revoke all on function public.guard_device(), public.require_pass_grant()
  from public, anon, authenticated;
revoke all on function public.active_device(uuid, text),
  public.save_earned_time(boolean, integer, boolean, timestamptz)
  from public, anon, authenticated;
grant execute on function public.active_device(uuid, text),
  public.save_earned_time(boolean, integer, boolean, timestamptz) to authenticated;
-- The unlock-check function stores pass_source, which its check runs this for.
do $$ begin
  if exists(select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.valid_source(text) to service_role;
  end if;
end $$;
commit;
