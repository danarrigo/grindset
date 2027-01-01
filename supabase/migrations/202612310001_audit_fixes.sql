-- Audit fixes: usage times are checked like AI passes and study periods, a
-- stale resume cannot replace newer shared focus, earned time is saved in one
-- step, and one sign-in holds one device. Installed versions keep working.
begin;

-- Not checked against stored rows: an old one that breaks a rule must not stop
-- this migration, and old usage is deleted after 30 days.
alter table public.usage_intervals
  add constraint usage_finite_times check (
    pg_catalog.isfinite(started_at) and pg_catalog.isfinite(ended_at)) not valid,
  add constraint usage_length check (ended_at <= started_at + interval '25 hours') not valid,
  add constraint usage_id_length check (length(id) between 1 and 200) not valid;

create function public.guard_usage_time() returns trigger
language plpgsql set search_path = '' as $$
declare
  latest timestamptz := pg_catalog.clock_timestamp() + interval '5 minutes';
begin
  if new.started_at > latest or new.ended_at > latest then
    raise exception 'Usage is too far in the future' using errcode = '22007';
  end if;
  return new;
end;
$$;
create trigger usage_future_guard before insert or update on public.usage_intervals
  for each row execute function public.guard_usage_time();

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
  stored_end timestamptz;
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
      -- A session that is over never stands in the way of the next one, even
      -- when the sending device is behind. Its clock may be a minute fast. One
      -- that is paused, or that the incoming one overlaps, is no such session:
      -- then only a device that knows it may replace it.
      if current_row.value->>'id'<>incoming->>'id' then
        current_paused := current_row.value ? 'paused_left_ms' and current_row.value->'paused_left_ms' <> 'null'::jsonb;
        stored_end := (current_row.value->>'ended_at')::timestamptz;
        if (current_paused and pg_catalog.split_part(incoming->>'id', '+', 1) <> pg_catalog.split_part(current_row.value->>'id', '+', 1))
           or (stored_end > pg_catalog.clock_timestamp()
               and (stored_end > (incoming->>'started_at')::timestamptz
                    or stored_end > pg_catalog.clock_timestamp() + interval '1 minute')) then
          applied := false;
        elsif not current_paused
           and (incoming->>'started_at')::timestamptz >= stored_end
           and (incoming->>'ended_at')::timestamptz > stored_end then
          applied := true;
        end if;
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

-- Saves the caller's earned time. Without a row, the whole day counted: a first
-- save with p_keep_day keeps that, as set_earned_time_enabled_at() does for a
-- row that was off, and other devices never see the step in between. Row level
-- security still applies, and versions that write the table keep working.
create function public.save_earned_time(
  p_enabled boolean, p_focus_minutes integer, p_keep_day boolean default false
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

create or replace function public.guard_device() returns trigger
language plpgsql set search_path = '' as $$
declare
  session uuid := nullif(auth.jwt()->>'session_id', '')::uuid;
  signed_in timestamptz;
  owner_started timestamptz;
  owns_another boolean;
begin
  if current_user <> 'authenticated' then return new; end if;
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
    if old.session_id is not null and old.session_id <> session then
      owner_started := public.session_started(old.session_id);
      if owner_started is not null then
        signed_in := public.session_started(session);
        if signed_in is null or signed_in <= owner_started or owns_another then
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

revoke all on function public.guard_usage_time(), public.guard_device()
  from public, anon, authenticated;
revoke all on function public.apply_shared_changes(text, jsonb, uuid),
  public.save_earned_time(boolean, integer, boolean) from public, anon, authenticated;
grant execute on function public.apply_shared_changes(text, jsonb, uuid),
  public.save_earned_time(boolean, integer, boolean) to authenticated;
commit;
