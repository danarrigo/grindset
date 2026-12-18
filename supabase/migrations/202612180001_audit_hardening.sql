-- Audit hardening: fail-closed device/session revocation, SELECT RLS policies,
-- strict shared_state validation, paused focus sync, live study period updates,
-- future-timestamp guards on exempt periods, and atomic unlock-check quota.
begin;

create or replace function public.session_active() returns boolean
language sql stable security definer set search_path = '' as $$
  with caller as (
    select auth.uid() as owner, nullif(auth.jwt()->>'session_id', '')::uuid as session
  )
  select owner is not null
    and session is not null
    and exists(select 1 from auth.sessions s where s.id = session and s.user_id = owner)
    and not exists(
      select 1 from public.devices d
      where d.user_id = owner and d.session_id = session and d.revoked_at is not null
    )
  from caller;
$$;

create or replace function public.guard_device() returns trigger
language plpgsql set search_path = '' as $$
declare
  session uuid := nullif(auth.jwt()->>'session_id', '')::uuid;
  signed_in timestamptz;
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
    if old.session_id is not null and old.session_id <> session
       and public.session_started(old.session_id) is not null then
      raise exception 'Another active session owns this device' using errcode = '42501';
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
    where user_id = owner and id = p_device_id and revoked_at is null
    for update;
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

create policy active_session_read on public.devices as restrictive
  for select to authenticated
  using (
    public.session_active()
    or (revoked_at is not null and session_id = nullif(auth.jwt()->>'session_id', '')::uuid)
  );
create policy active_session_read on public.usage_intervals as restrictive
  for select to authenticated
  using (public.session_active());
create policy active_session_read on public.shared_state as restrictive
  for select to authenticated
  using (public.session_active());
create policy active_session_read on public.ai_passes as restrictive
  for select to authenticated
  using (public.session_active());
create policy active_session_read on public.earned_time as restrictive
  for select to authenticated
  using (public.session_active());
create policy active_session_read on public.study_periods as restrictive
  for select to authenticated
  using (public.session_active());

create or replace function public.valid_source(source text) returns boolean
language sql immutable strict set search_path = '' as $$
  select length(source) <= 512 and case
    when source like 'android:%' then source ~ '^android:[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$'
    when source like 'windows:%' then source ~ '^windows:[^/\\:\x00-\x1f]+\.exe$'
    when source like 'web:%' then
      length(substring(source from 5)) between 1 and 253
      and pg_catalog.rtrim(pg_catalog.lower(substring(source from 5)), '.') <> ''
      and not exists (
        select 1 from pg_catalog.unnest(pg_catalog.string_to_array(pg_catalog.rtrim(pg_catalog.lower(substring(source from 5)), '.'), '.')) as label
        where label !~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'
      )
    else false end;
$$;

create or replace function public.validate_schedules(schedules jsonb) returns void
language plpgsql set search_path = '' as $$
declare
  item jsonb;
begin
  for item in select * from pg_catalog.jsonb_array_elements(schedules) loop
    if pg_catalog.jsonb_typeof(item) <> 'object'
       or item - array['weekdays','start_minute','end_minute'] <> '{}'::jsonb
       or pg_catalog.jsonb_typeof(item->'weekdays') is distinct from 'array'
       or pg_catalog.jsonb_array_length(item->'weekdays') not between 1 and 7
       or pg_catalog.jsonb_typeof(item->'start_minute') is distinct from 'number'
       or pg_catalog.jsonb_typeof(item->'end_minute') is distinct from 'number'
       or length(item->>'start_minute') > 4 or length(item->>'end_minute') > 4
       or (item->>'start_minute') !~ '^[0-9]+$' or (item->>'end_minute') !~ '^[0-9]+$'
       or (item->>'start_minute')::integer not between 0 and 1439
       or (item->>'end_minute')::integer not between 0 and 1439
       or item->>'start_minute' = item->>'end_minute'
       or exists(select 1 from pg_catalog.jsonb_array_elements(item->'weekdays') as day where pg_catalog.jsonb_typeof(day) <> 'number' or day::text !~ '^[1-7]$') then
      raise exception 'Invalid schedule';
    end if;
  end loop;
end;
$$;

create or replace function public.validate_shared_value(kind text, entity_id text, value jsonb) returns void
language plpgsql set search_path = '' as $$
declare
  item jsonb;
  source text;
  started timestamptz;
  ended timestamptz;
begin
  if kind is null or kind not in ('rule','setting','focus','session') then raise exception 'Unknown shared entity'; end if;
  if (kind='focus' and entity_id<>'active') or (kind='setting' and entity_id not in ('timezone','focus_hours','strict_mode')) then raise exception 'Invalid singleton identifier'; end if;
  if value is null then
    if kind='setting' then raise exception 'Account settings cannot be deleted'; end if;
    return;
  end if;
  if pg_catalog.jsonb_typeof(value)<>'object' then raise exception 'Expected a shared object'; end if;
  if kind='rule' then
    if value - array['id','name','sources','daily_minutes','schedules','earned_block'] <> '{}'::jsonb
       or value->>'id' is distinct from entity_id
       or pg_catalog.jsonb_typeof(value->'name') is distinct from 'string'
       or length(pg_catalog.btrim(value->>'name')) not between 1 and 120
       or pg_catalog.jsonb_typeof(value->'sources') is distinct from 'array'
       or pg_catalog.jsonb_array_length(value->'sources') not between 1 and 256
       or pg_catalog.jsonb_typeof(value->'schedules') is distinct from 'array'
       or pg_catalog.jsonb_array_length(value->'schedules') > 64
       or (value ? 'earned_block' and pg_catalog.jsonb_typeof(value->'earned_block') is distinct from 'boolean') then
      raise exception 'Invalid shared rule';
    end if;
    for item in select * from pg_catalog.jsonb_array_elements(value->'sources') loop
      if pg_catalog.jsonb_typeof(item)<>'string' then raise exception 'Expected source identifiers'; end if;
      source := item #>> '{}';
      if not public.valid_source(source) then raise exception 'Sources must be app identifiers or hosts, never paths or complete URLs'; end if;
    end loop;
    if value->'daily_minutes' is not null and value->'daily_minutes'<>'null'::jsonb then
      if pg_catalog.jsonb_typeof(value->'daily_minutes') <> 'number'
         or length(value->>'daily_minutes') > 4
         or (value->>'daily_minutes') !~ '^[0-9]+$'
         or (value->>'daily_minutes')::integer not between 1 and 1440 then
        raise exception 'Invalid daily budget';
      end if;
    end if;
    perform public.validate_schedules(value->'schedules');
  elsif kind='setting' and entity_id='strict_mode' then
    if value - array['enabled'] <> '{}'::jsonb
       or pg_catalog.jsonb_typeof(value->'enabled') is distinct from 'boolean' then raise exception 'Invalid strict mode'; end if;
  elsif kind='setting' and entity_id='focus_hours' then
    if value - array['schedules','saved'] <> '{}'::jsonb
       or pg_catalog.jsonb_typeof(value->'schedules') is distinct from 'array'
       or pg_catalog.jsonb_array_length(value->'schedules') > 64
       or (value ? 'saved' and (pg_catalog.jsonb_typeof(value->'saved') is distinct from 'array'
           or pg_catalog.jsonb_array_length(value->'saved') > 64)) then raise exception 'Invalid Focus hours'; end if;
    perform public.validate_schedules(value->'schedules');
    if value ? 'saved' then perform public.validate_schedules(value->'saved'); end if;
  elsif kind='setting' then
    if value - array['timezone'] <> '{}'::jsonb or not exists(select 1 from pg_catalog.pg_timezone_names where name=value->>'timezone') then raise exception 'Choose an IANA account timezone'; end if;
  else
    if (kind='focus' and value - array['id','phase','started_at','ended_at','label','paused_left_ms'] <> '{}'::jsonb)
       or (kind='session' and value - array['id','phase','started_at','ended_at','label'] <> '{}'::jsonb)
       or pg_catalog.jsonb_typeof(value->'id') is distinct from 'string'
       or length(value->>'id') not between 1 and 200
       or (kind='session' and value->>'id' is distinct from entity_id)
       or pg_catalog.jsonb_typeof(value->'phase') is distinct from 'string'
       or value->>'phase' not in ('focus','rest')
       or pg_catalog.jsonb_typeof(value->'label') is distinct from 'string'
       or length(value->>'label') not between 1 and 120
       or pg_catalog.jsonb_typeof(value->'started_at') is distinct from 'string'
       or pg_catalog.jsonb_typeof(value->'ended_at') is distinct from 'string' then
      raise exception 'Invalid focus session';
    end if;
    if kind='focus' and value ? 'paused_left_ms' and value->'paused_left_ms' <> 'null'::jsonb then
      if value->>'phase' <> 'focus'
         or pg_catalog.jsonb_typeof(value->'paused_left_ms') <> 'number'
         or length(value->>'paused_left_ms') > 8
         or (value->>'paused_left_ms') !~ '^[0-9]+$'
         or (value->>'paused_left_ms')::integer not between 1 and 86400000 then
        raise exception 'Invalid focus session';
      end if;
    end if;
    started := (value->>'started_at')::timestamptz;
    ended := (value->>'ended_at')::timestamptz;
    if ended <= started or ended > started + interval '24 hours' or started > pg_catalog.clock_timestamp() + interval '5 minutes' then raise exception 'Invalid session dates or device clock'; end if;
  end if;
end;
$$;

create or replace function public.apply_shared_changes(p_device_id text, p_changes jsonb, p_expected_owner uuid default auth.uid()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  owner uuid := auth.uid();
  change jsonb;
  nonce uuid;
  entity_kind text;
  entity_id text;
  expected bigint;
  incoming jsonb;
  current_row public.shared_state%rowtype;
  receipt public.shared_receipts%rowtype;
  applied boolean;
  version bigint;
  result jsonb;
  results jsonb := '[]'::jsonb;
  current_paused boolean;
begin
  if owner is null or owner is distinct from p_expected_owner or not exists(select 1 from public.devices where user_id=owner and id=p_device_id) then
    raise exception 'An authenticated device is required';
  end if;
  if not public.active_device(owner, p_device_id) then
    raise exception 'This device was removed from the account' using errcode = '42501';
  end if;
  if pg_catalog.jsonb_typeof(p_changes) is distinct from 'array' or pg_catalog.jsonb_array_length(p_changes)>100 then raise exception 'Choose at most 100 changes'; end if;
  insert into public.shared_heads(user_id) values(owner) on conflict do nothing;
  perform 1 from public.shared_heads where user_id=owner for update;
  for change in select * from pg_catalog.jsonb_array_elements(p_changes) loop
    if pg_catalog.jsonb_typeof(change) is distinct from 'object'
       or change - array['kind','id','mutation_id','base_revision','value'] <> '{}'::jsonb
       or pg_catalog.jsonb_typeof(change->'kind') is distinct from 'string'
       or pg_catalog.jsonb_typeof(change->'id') is distinct from 'string'
       or pg_catalog.jsonb_typeof(change->'mutation_id') is distinct from 'string'
       or pg_catalog.jsonb_typeof(change->'base_revision') is distinct from 'number'
       or not (change ? 'value') or (change->>'base_revision') !~ '^[0-9]+$'
       or length(change->>'id') not between 1 and 200 then raise exception 'Invalid shared mutation'; end if;
    nonce := (change->>'mutation_id')::uuid;
    select * into receipt from public.shared_receipts where user_id=owner and mutation_id=nonce;
    if found then
      if receipt.request<>change then raise exception 'Mutation identifiers are immutable'; end if;
      results := results || pg_catalog.jsonb_build_array(receipt.response);
      continue;
    end if;
    entity_kind := change->>'kind'; entity_id := change->>'id'; expected := (change->>'base_revision')::bigint;
    incoming := nullif(change->'value','null'::jsonb);
    perform public.validate_shared_value(entity_kind, entity_id, incoming);
    select * into current_row from public.shared_state where user_id=owner and kind=entity_kind and id=entity_id;
    applied := coalesce(current_row.revision,0)=expected;
    if entity_kind='session' and current_row.value is not null and incoming is not null then
      if current_row.value->>'id' is distinct from incoming->>'id'
         or current_row.value->>'phase' is distinct from incoming->>'phase'
         or (current_row.value->>'started_at')::timestamptz<>(incoming->>'started_at')::timestamptz then raise exception 'Session identity is immutable'; end if;
      if (incoming->>'ended_at')::timestamptz >= (current_row.value->>'ended_at')::timestamptz then incoming := current_row.value; end if;
      applied := true;
    end if;
    if entity_kind='focus' and current_row.value is not null and incoming is not null then
      if current_row.value->>'id'=incoming->>'id' and (
          current_row.value->>'phase' is distinct from incoming->>'phase'
          or (current_row.value->>'started_at')::timestamptz<>(incoming->>'started_at')::timestamptz) then raise exception 'Session identity is immutable'; end if;
      current_paused := current_row.value ? 'paused_left_ms' and current_row.value->'paused_left_ms' <> 'null'::jsonb;
      if current_row.value->>'id'<>incoming->>'id' and (
          (current_row.value->>'ended_at')::timestamptz > pg_catalog.clock_timestamp()
          or (current_paused and pg_catalog.split_part(incoming->>'id', '+', 1) <> pg_catalog.split_part(current_row.value->>'id', '+', 1))
      ) then
        applied := false;
      end if;
      if current_row.value->>'id'=incoming->>'id' and (incoming->>'ended_at')::timestamptz>(current_row.value->>'ended_at')::timestamptz then applied := false; end if;
    end if;
    if applied and (current_row.revision is null or incoming is distinct from current_row.value) then
      update public.shared_heads set revision=revision+1 where user_id=owner returning revision into version;
      insert into public.shared_state(user_id,kind,id,revision,value,updated_by) values(owner,entity_kind,entity_id,version,incoming,p_device_id)
        on conflict(user_id,kind,id) do update set revision=excluded.revision,value=excluded.value,updated_by=excluded.updated_by
        returning * into current_row;
    elsif current_row.revision is null then raise exception 'The confirmed state is missing; do not reset local history silently'; end if;
    if applied and entity_kind='session' and incoming is not null and exists(
      select 1 from public.shared_state where user_id=owner and kind='focus' and id='active'
        and value->>'id'=entity_id and (value->>'ended_at')::timestamptz>(incoming->>'ended_at')::timestamptz
    ) then
      update public.shared_heads set revision=revision+1 where user_id=owner returning revision into version;
      update public.shared_state set revision=version,value=pg_catalog.jsonb_set(value - 'paused_left_ms','{ended_at}',incoming->'ended_at'),updated_by=p_device_id
        where user_id=owner and kind='focus' and id='active';
    end if;
    result := pg_catalog.jsonb_build_object('mutation_id',nonce,'applied',applied,'record',pg_catalog.jsonb_build_object('kind',entity_kind,'id',entity_id,'revision',current_row.revision,'value',current_row.value));
    insert into public.shared_receipts(user_id,mutation_id,request,response) values(owner,nonce,change,result);
    results := results || pg_catalog.jsonb_build_array(result);
  end loop;
  return results;
end;
$$;

create function public.guard_exempt_time() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.started_at > pg_catalog.clock_timestamp() + interval '5 minutes' then
    raise exception 'Exempt period start is too far in the future' using errcode = '22007';
  end if;
  return new;
end;
$$;
create trigger ai_passes_future_guard before insert on public.ai_passes
  for each row execute function public.guard_exempt_time();
create trigger study_periods_future_guard before insert or update on public.study_periods
  for each row execute function public.guard_exempt_time();

create function public.preserve_study_identity() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.device_id <> old.device_id or new.source <> old.source
     or new.started_at <> old.started_at then
    raise exception 'Study period identity is immutable';
  end if;
  new.ended_at := greatest(new.ended_at, old.ended_at);
  return new;
end;
$$;
create trigger study_periods_preserve before update on public.study_periods
  for each row execute function public.preserve_study_identity();

create policy owner_change on public.study_periods for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);
create policy active_device_change on public.study_periods as restrictive
  for update to authenticated
  using (public.active_device(user_id, device_id))
  with check (public.active_device(user_id, device_id));
grant update on public.study_periods to authenticated;

create function public.reserve_unlock_check(p_user_id uuid, p_limit integer default 30)
returns table(reserved_id bigint, unlocks_today integer, limited boolean)
language plpgsql security definer set search_path = '' as $$
declare
  total_count integer;
  allowed_count integer;
  new_id bigint;
  since timestamptz := pg_catalog.clock_timestamp() - interval '24 hours';
begin
  if p_user_id is null or p_limit is null or p_limit < 1 then
    raise exception 'Invalid unlock check reservation parameters';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_user_id::text, 0));
  select count(*)::integer, count(*) filter (where allowed)::integer
    into total_count, allowed_count
    from public.unlock_checks
    where user_id = p_user_id and checked_at >= since;
  if total_count >= p_limit then
    return query select null::bigint, allowed_count, true;
    return;
  end if;
  insert into public.unlock_checks(user_id, allowed)
    values (p_user_id, false)
    returning id into new_id;
  return query select new_id, allowed_count, false;
end;
$$;

revoke all on function public.guard_exempt_time(), public.preserve_study_identity(),
  public.reserve_unlock_check(uuid, integer) from public, anon, authenticated;
do $$ begin
  if exists(select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.reserve_unlock_check(uuid, integer) to service_role;
  end if;
end $$;

commit;
