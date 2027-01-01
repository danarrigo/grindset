-- Lock hours can have one-off blocks (events) and single dates on which a
-- weekly block does not start (skips). Values from installed versions, with
-- only schedules and saved, stay valid.
begin;

create function public.validate_lock_dates(items jsonb) returns void
language plpgsql set search_path = '' as $$
declare
  item jsonb;
begin
  if pg_catalog.jsonb_typeof(items) is distinct from 'array' then raise exception 'Invalid Lock hours dates'; end if;
  if pg_catalog.jsonb_array_length(items) > 128 then raise exception 'Invalid Lock hours dates'; end if;
  for item in select * from pg_catalog.jsonb_array_elements(items) loop
    if pg_catalog.jsonb_typeof(item) <> 'object' then raise exception 'Invalid Lock hours dates'; end if;
    if item - array['date','start_minute','end_minute'] <> '{}'::jsonb
       or pg_catalog.jsonb_typeof(item->'date') is distinct from 'string'
       or (item->>'date') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
       or pg_catalog.jsonb_typeof(item->'start_minute') is distinct from 'number'
       or pg_catalog.jsonb_typeof(item->'end_minute') is distinct from 'number'
       or (item->>'start_minute') !~ '^[0-9]{1,4}$' or (item->>'end_minute') !~ '^[0-9]{1,4}$' then
      raise exception 'Invalid Lock hours dates';
    end if;
    if (item->>'start_minute')::integer > 1439
       or (item->>'end_minute')::integer > 1439
       or (item->>'start_minute')::integer = (item->>'end_minute')::integer then
      raise exception 'Invalid Lock hours dates';
    end if;
    begin
      perform (item->>'date')::date;
    exception when datetime_field_overflow or invalid_datetime_format then
      raise exception 'Invalid Lock hours dates';
    end;
  end loop;
end;
$$;
revoke all on function public.validate_lock_dates(jsonb) from public, anon, authenticated;

create or replace function public.validate_shared_value(kind text, entity_id text, value jsonb) returns void
language plpgsql set search_path = '' as $$
declare
  item jsonb;
  moment record;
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
    if value - array['id','name','sources','daily_minutes','weekend_minutes','schedules','earned_block','counted_from'] <> '{}'::jsonb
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
    if value->'weekend_minutes' is not null and value->'weekend_minutes'<>'null'::jsonb then
      if pg_catalog.jsonb_typeof(value->'daily_minutes') is distinct from 'number'
         or pg_catalog.jsonb_typeof(value->'weekend_minutes') <> 'number'
         or length(value->>'weekend_minutes') > 4
         or (value->>'weekend_minutes') !~ '^[0-9]+$'
         or (value->>'weekend_minutes')::integer not between 1 and 1440 then
        raise exception 'Invalid weekend budget';
      end if;
    end if;
    if value ? 'counted_from' then
      if pg_catalog.jsonb_typeof(value->'counted_from') is distinct from 'object' then raise exception 'Invalid counted moments'; end if;
      -- Every key is one of the sources, so there are never more than those.
      for moment in select key, m.value as since from pg_catalog.jsonb_each(value->'counted_from') m loop
        if not value->'sources' ? moment.key
           or pg_catalog.jsonb_typeof(moment.since) <> 'string'
           or (moment.since #>> '{}') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?Z$' then
          raise exception 'Invalid counted moments';
        end if;
        begin
          perform (moment.since #>> '{}')::timestamptz;
        exception when datetime_field_overflow or invalid_datetime_format then
          raise exception 'Invalid counted moments';
        end;
      end loop;
    end if;
    perform public.validate_schedules(value->'schedules');
  elsif kind='setting' and entity_id='strict_mode' then
    if value - array['enabled'] <> '{}'::jsonb
       or pg_catalog.jsonb_typeof(value->'enabled') is distinct from 'boolean' then raise exception 'Invalid strict mode'; end if;
  elsif kind='setting' and entity_id='focus_hours' then
    if value - array['schedules','saved','events','skips'] <> '{}'::jsonb
       or pg_catalog.jsonb_typeof(value->'schedules') is distinct from 'array'
       or pg_catalog.jsonb_array_length(value->'schedules') > 64
       or (value ? 'saved' and (pg_catalog.jsonb_typeof(value->'saved') is distinct from 'array'
           or pg_catalog.jsonb_array_length(value->'saved') > 64)) then raise exception 'Invalid Focus hours'; end if;
    perform public.validate_schedules(value->'schedules');
    if value ? 'saved' then perform public.validate_schedules(value->'saved'); end if;
    if value ? 'events' then perform public.validate_lock_dates(value->'events'); end if;
    if value ? 'skips' then perform public.validate_lock_dates(value->'skips'); end if;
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

commit;
