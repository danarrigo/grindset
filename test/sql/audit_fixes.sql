-- Usage times, saving earned time and one sign-in per device, as
-- 202612310001_audit_fixes.sql has them.
do $$ begin
  if has_function_privilege('authenticated','public.guard_usage_time()','EXECUTE')
     or has_function_privilege('anon','public.guard_usage_time()','EXECUTE')
     or has_function_privilege('authenticated','public.guard_device()','EXECUTE')
     or has_function_privilege('anon','public.save_earned_time(boolean,integer,boolean,timestamptz)','EXECUTE')
     or has_function_privilege('anon','public.apply_shared_changes(text,jsonb,uuid)','EXECUTE') then
    raise exception 'A function is callable by the wrong role';
  end if;
  if not has_function_privilege('authenticated','public.save_earned_time(boolean,integer,boolean,timestamptz)','EXECUTE')
     or not has_function_privilege('authenticated','public.apply_shared_changes(text,jsonb,uuid)','EXECUTE') then
    raise exception 'Signed-in clients cannot call their functions';
  end if;
end $$;
begin;
insert into auth.sessions(id,user_id,created_at) values
  ('ffffffff-ffff-4fff-8fff-fffffffffff1','11111111-1111-4111-8111-111111111111',now()-interval '2 days'),
  ('ffffffff-ffff-4fff-8fff-fffffffffff2','11111111-1111-4111-8111-111111111111',now()-interval '1 day');
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"ffffffff-ffff-4fff-8fff-fffffffffff1"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'pc','PC','Windows');

do $$
declare
  c record;
  answer text;
  start_at timestamptz := clock_timestamp() - interval '26 hours';
begin
  for c in select * from (values
    -- name, id, start, end, the error or null
    ('a usual interval',       'usual',         (now()-interval '1 hour')::text, now()::text, null),
    ('exactly 25 hours',       'long',          start_at::text, (start_at+interval '25 hours')::text, null),
    ('over 25 hours',          'too-long',      start_at::text, (start_at+interval '25 hours 1 second')::text, '23514'),
    ('a clock 4 minutes fast', 'fast',          (now()+interval '3 minutes')::text, (now()+interval '4 minutes')::text, null),
    ('an end in the future',   'future-end',    now()::text, (clock_timestamp()+interval '6 minutes')::text, '22007'),
    ('a start in the future',  'future-start',  (clock_timestamp()+interval '6 minutes')::text, (clock_timestamp()+interval '7 minutes')::text, '22007'),
    ('an endless interval',    'endless',       now()::text, 'infinity', '22007'),
    ('one without a start',    'startless',     '-infinity', now()::text, '23514'),
    ('no id',                  '',              (now()-interval '1 hour')::text, now()::text, '23514'),
    ('an id of 200',           repeat('i',200), (now()-interval '1 hour')::text, now()::text, null),
    ('an id of 201',           repeat('i',201), (now()-interval '1 hour')::text, now()::text, '23514')
  ) as cases(name, id, started, ended, error) loop
    answer := null;
    begin
      insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
        values(auth.uid(),c.id,'pc','web:example.com',c.started::timestamptz,c.ended::timestamptz);
    exception when others then answer := sqlstate; end;
    if answer is distinct from c.error then
      raise exception 'Wrong answer for %: %', c.name, coalesce(answer,'accepted');
    end if;
  end loop;
  -- The upsert installed versions send, for a row that grows.
  insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
    values(auth.uid(),'usual','pc','web:example.com',now()-interval '1 hour',now()+interval '1 minute')
    on conflict(user_id,id) do update set device_id=excluded.device_id,source=excluded.source,started_at=excluded.started_at,ended_at=excluded.ended_at;
  if (select ended_at from public.usage_intervals where id='usual') <> now()+interval '1 minute' then
    raise exception 'A growing interval did not grow';
  end if;
  foreach answer in array array['1 day','infinity'] loop
    begin
      update public.usage_intervals set ended_at = case answer when 'infinity' then 'infinity' else now()+answer::interval end where id='usual';
      raise exception 'An update moved usage to the future: %', answer;
    exception when invalid_datetime_format then null; end;
  end loop;
end;
$$;

-- An old row that breaks a rule stays, as the rules are not checked on it.
do $$ begin
  if (select count(*) from pg_constraint where conrelid='public.usage_intervals'::regclass
      and conname in ('usage_finite_times','usage_length','usage_id_length') and not convalidated) <> 3 then
    raise exception 'The usage rules would be checked against stored rows';
  end if;
end $$;

-- Saving earned time.
reset role;
delete from public.earned_time;
set role authenticated;
do $$
declare
  saved public.earned_time;
  first timestamptz;
  bad record;
  denied boolean;
begin
  saved := public.save_earned_time(true, 7, true);
  if not saved.enabled or saved.focus_minutes <> 7 or saved.enabled_at is not null or saved.user_id <> auth.uid() then
    raise exception 'A first save did not keep the whole day';
  end if;
  if (select e from public.earned_time e) is distinct from saved then raise exception 'The answer is not what was stored'; end if;
  saved := public.save_earned_time(true, 9);
  if saved.enabled_at is not null or saved.focus_minutes <> 9 then raise exception 'A rate change moved the whole day'; end if;
  saved := public.save_earned_time(false, 9);
  if saved.enabled or saved.turned_off_at is null then raise exception 'Turning it off was not saved'; end if;
  saved := public.save_earned_time(true, 9);
  if saved.enabled_at is not null then raise exception 'Off and on again lost the whole day'; end if;
  for bad in select * from (values (null::boolean,5),(true,null::integer),(true,0),(true,121)) as v(enabled,minutes) loop
    denied := false;
    begin perform public.save_earned_time(bad.enabled, bad.minutes); exception when invalid_parameter_value then denied := true; end;
    if not denied then raise exception 'A bad value was saved: %', bad; end if;
  end loop;
end;
$$;
reset role;
delete from public.earned_time;
set role authenticated;
do $$
declare
  saved public.earned_time;
  first timestamptz;
begin
  -- Without p_keep_day a new row starts now, as an upsert from version 1.22.0.
  saved := public.save_earned_time(true, 5);
  first := saved.enabled_at;
  if first is null or first < now() then raise exception 'A new row that is on did not start now'; end if;
  -- Another device saved first: its start stays.
  saved := public.save_earned_time(true, 6, true);
  if saved.enabled_at is distinct from first or saved.focus_minutes <> 6 then raise exception 'Keeping the day moved a start that was there'; end if;
  insert into public.earned_time(user_id,enabled,focus_minutes) values(auth.uid(),true,8)
    on conflict(user_id) do update set enabled=excluded.enabled, focus_minutes=excluded.focus_minutes;
  if (select enabled_at from public.earned_time) is distinct from first then raise exception 'The direct upsert stopped working'; end if;
end;
$$;

-- One sign-in holds one device, when adding, restoring and taking over one.
create function pg_temp.save_device(device text, platform text) returns text
language plpgsql as $$
begin
  insert into public.devices(user_id,id,label,platform) values(auth.uid(),device,device,platform)
    on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
  return 'saved';
exception when insufficient_privilege then return sqlerrm;
end;
$$;
do $$ begin
  if pg_temp.save_device('pc','Windows') <> 'saved' then raise exception 'A device could not check in again'; end if;
  if pg_temp.save_device('second','Windows') <> 'This sign-in already belongs to another device' then
    raise exception 'One sign-in added a second device';
  end if;
  if exists(select 1 from public.devices where id='second') then raise exception 'The second device was stored'; end if;
end $$;
select set_config('request.jwt.claims','{"session_id":"ffffffff-ffff-4fff-8fff-fffffffffff2"}',false);
do $$ begin
  if pg_temp.save_device('phone','Android') <> 'saved' then raise exception 'Another sign-in could not add its device'; end if;
  if pg_temp.save_device('pc','Windows') = 'saved' then raise exception 'A sign-in with a device took another over'; end if;
end $$;
select public.revoke_device('pc');
do $$ begin
  if pg_temp.save_device('pc','Windows') = 'saved' then raise exception 'A sign-in with a device restored another'; end if;
  update public.devices set platform='Windows' where id='pc';
  raise exception 'A sign-in with a device restored another by an update';
exception when insufficient_privilege then null;
end $$;
do $$ begin
  if (select revoked_at from public.devices where id='pc') is null then raise exception 'The removed device came back'; end if;
end $$;
reset role;
insert into auth.sessions(id,user_id) values('ffffffff-ffff-4fff-8fff-fffffffffff3','11111111-1111-4111-8111-111111111111');
-- Two devices that already share a sign-in keep working, but get no third.
insert into public.devices(user_id,id,label,platform,session_id) values
  ('11111111-1111-4111-8111-111111111111','twin','Twin','Android','ffffffff-ffff-4fff-8fff-fffffffffff2');
set role authenticated;
do $$ begin
  if pg_temp.save_device('phone','Android') <> 'saved' or pg_temp.save_device('twin','Android') <> 'saved' then
    raise exception 'Devices that shared a sign-in stopped working';
  end if;
  if pg_temp.save_device('third','Android') = 'saved' then raise exception 'They got a third device'; end if;
end $$;
select set_config('request.jwt.claims','{"session_id":"ffffffff-ffff-4fff-8fff-fffffffffff3"}',false);
do $$ begin
  if pg_temp.save_device('pc','Windows') <> 'saved' then raise exception 'Signing in again was refused'; end if;
  if (select revoked_at from public.devices where id='pc') is not null then
    raise exception 'Signing in again did not restore the device';
  end if;
end $$;

-- A removed device saves no earned time.
select public.revoke_device('phone');
select set_config('request.jwt.claims','{"session_id":"ffffffff-ffff-4fff-8fff-fffffffffff2"}',false);
do $$
declare denied boolean := false;
begin
  begin perform public.save_earned_time(false, 1); exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A removed device saved earned time'; end if;
end $$;
reset role;
rollback;
\echo 'Audit fix checks passed.'
