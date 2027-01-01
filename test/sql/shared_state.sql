-- Exercise actual PostgreSQL policies/RPCs with two fixture users. The Auth
-- boundary is provided by bootstrap.sql; live Supabase Auth is a separate test.
do $$
begin
  if has_function_privilege('anon','public.apply_shared_changes(text,jsonb,uuid)','EXECUTE')
     or has_function_privilege('anon','public.valid_source(text)','EXECUTE') then
    raise exception 'Anonymous function execution survived hosted default privileges';
  end if;
  if not has_function_privilege('authenticated','public.apply_shared_changes(text,jsonb,uuid)','EXECUTE')
     or has_function_privilege('authenticated','public.validate_shared_value(text,text,jsonb)','EXECUTE') then
    raise exception 'The authenticated RPC/helper grants are incorrect';
  end if;
end;
$$;
begin;
insert into auth.sessions(id,user_id,created_at) values
 ('11111111-1111-4111-8111-11111111111b','11111111-1111-4111-8111-111111111111',now()-interval '1 day');
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
insert into public.devices(user_id,id,label,platform) values
 ('11111111-1111-4111-8111-111111111111','desktop','Desktop','Windows');
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111b"}',false);
insert into public.devices(user_id,id,label,platform) values
 ('11111111-1111-4111-8111-111111111111','phone','Phone','Android');
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
-- A device sends changes with its own sign-in only.
create function pg_temp.phone_changes(changes jsonb, owner uuid default auth.uid()) returns jsonb
language plpgsql as $$
declare
  before text := current_setting('request.jwt.claims');
  result jsonb;
begin
  perform set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111b"}',false);
  result := public.apply_shared_changes('phone', changes, owner);
  perform set_config('request.jwt.claims',before,false);
  return result;
end;
$$;

do $$
declare
  first jsonb;
  replay jsonb;
  result jsonb;
  version bigint;
  denied boolean;
  change jsonb;
  session jsonb := jsonb_build_object('id','focus-a','phase','focus','started_at',now()-interval '10 seconds','ended_at',now()+interval '25 minutes','label','Deep work');
  malformed jsonb;
begin
  if public.valid_source('web:https://example.com/private') or public.valid_source('windows:C:\private\app.exe')
     or public.valid_source('web:.') or public.valid_source('web:...')
     or not public.valid_source('windows:some app.exe') or not public.valid_source('android:com.android.chrome') then raise exception 'Source privacy validation failed'; end if;
  denied := false;
  begin perform public.apply_shared_changes('desktop','[]','22222222-2222-4222-8222-222222222222'); exception when raise_exception then denied := sqlerrm='An authenticated device is required'; end;
  if not denied then raise exception 'A switched account rebound pending state'; end if;
  first := public.apply_shared_changes('desktop','[{"kind":"setting","id":"timezone","mutation_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1","base_revision":0,"value":{"timezone":"UTC"}}]');
  if first->0->'applied' <> 'true'::jsonb then raise exception 'Initial timezone was not accepted'; end if;
  version := (first->0->'record'->>'revision')::bigint;
  perform public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','setting','id','timezone','mutation_id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2','base_revision',version,'value',jsonb_build_object('timezone','America/New_York'))));
  replay := public.apply_shared_changes('desktop','[{"kind":"setting","id":"timezone","mutation_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1","base_revision":0,"value":{"timezone":"UTC"}}]');
  if replay<>first or (select value->>'timezone' from public.shared_state where kind='setting')<>'America/New_York' then raise exception 'A lost acknowledgement was not idempotent'; end if;

  change := '{"kind":"rule","id":"video","mutation_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3","base_revision":0,"value":{"id":"video","name":"Confirmed","sources":["web:example.com"],"daily_minutes":30,"schedules":[]}}';
  perform public.apply_shared_changes('desktop',jsonb_build_array(change));
  result := pg_temp.phone_changes(jsonb_build_array(jsonb_set(jsonb_set(change,'{mutation_id}','"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa4"'),'{value,name}','"Offline edit"')));
  if result->0->'applied'<>'false'::jsonb or result->0->'record'->'value'->>'name'<>'Confirmed' then raise exception 'A stale edit overwrote confirmed policy'; end if;
  denied := false;
  begin
    perform public.apply_shared_changes('desktop',jsonb_build_array(jsonb_set(change,'{value,name}','"Mutated receipt"')));
  exception when raise_exception then denied := sqlerrm='Mutation identifiers are immutable'; end;
  if not denied then raise exception 'Mutation identity was mutable'; end if;

  result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa5','base_revision',0,'value',session)));
  version := (result->0->'record'->>'revision')::bigint;
  result := pg_temp.phone_changes(jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa6','base_revision',version,'value',session || '{"id":"competing"}'::jsonb)));
  if result->0->'applied'<>'false'::jsonb or result->0->'record'->'value'->>'id'<>'focus-a' then raise exception 'A running shared focus was replaced'; end if;
  result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','session','id','focus-a','mutation_id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa7','base_revision',0,'value',session)));
  version := (result->0->'record'->>'revision')::bigint;
  result := pg_temp.phone_changes(jsonb_build_array(jsonb_build_object('kind','session','id','focus-a','mutation_id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa8','base_revision',0,'value',session || jsonb_build_object('ended_at',now()))));
  if result->0->'applied'<>'true'::jsonb or (result->0->'record'->'value'->>'ended_at')::timestamptz>now() then raise exception 'Confirmed session history did not shorten safely'; end if;
  if (select (value->>'ended_at')::timestamptz from public.shared_state where kind='focus')>now() then raise exception 'Shortened history left the shared focus slot running'; end if;
  result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','session','id','focus-a','mutation_id','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa9','base_revision',version,'value',session)));
  if (result->0->'record'->'value'->>'ended_at')::timestamptz>now() then raise exception 'A retry resurrected a finished session'; end if;

  for malformed in select value from jsonb_array_elements(jsonb_build_array(
    '{"id":"video","name":"Bad","sources":["web:https://example.com/private?q=secret"],"schedules":[]}'::jsonb,
    '{"id":"video","name":"Bad","sources":["web:example.com"],"daily_minutes":"60","schedules":[]}'::jsonb,
    '{"id":"video","name":"Bad","sources":["web:example.com"],"earned_block":"yes","schedules":[]}'::jsonb,
    '{"id":"video","name":"Bad","sources":["web:example.com"],"schedules":[{"weekdays":[1],"end_minute":100}]}'::jsonb,
    '{"id":"video","name":"Bad","sources":["web:example.com"],"schedules":[{"weekdays":["1"],"start_minute":50,"end_minute":100}]}'::jsonb
  )) loop
    denied := false;
    begin perform public.validate_shared_value('rule','video',malformed); exception when others then denied := true; end;
    -- This helper is intentionally not directly callable by authenticated users.
    -- Exercise it through the authenticated RPC as well.
    begin
      perform public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','rule','id','bad','mutation_id',gen_random_uuid(),'base_revision',0,'value',malformed || '{"id":"bad"}'::jsonb)));
      denied := false;
    exception when others then null; end;
    if not denied then raise exception 'Malformed rule was stored'; end if;
  end loop;
  denied := false;
  begin perform public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','session','id','bad','mutation_id',gen_random_uuid(),'base_revision',0,'value',(session - 'phase') || '{"id":"bad"}'::jsonb))); exception when others then denied := true; end;
  if not denied then raise exception 'Missing session phase was accepted'; end if;
  denied := false;
  begin insert into public.shared_state values(auth.uid(),'setting','timezone',999,'{"timezone":"UTC"}','desktop'); exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Direct writes bypassed the revision protocol'; end if;
  -- Optional earned_block boolean on rules and paused_left_ms on focus/active.
  result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','rule','id','earned-rule','mutation_id',gen_random_uuid(),'base_revision',0,'value','{"id":"earned-rule","name":"Games","sources":["web:example.com"],"daily_minutes":null,"schedules":[],"earned_block":false}'::jsonb)));
  if result->0->'applied'<>'true'::jsonb then raise exception 'earned_block rule flag was rejected'; end if;
  result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id',gen_random_uuid(),'base_revision',(select revision from public.shared_state where kind='focus' and id='active'),'value',jsonb_build_object('id','paused-1','phase','focus','started_at',now()-interval '10 minutes','ended_at',now()-interval '1 second','label','Deep work','paused_left_ms',900000))));
  if result->0->'applied'<>'true'::jsonb then raise exception 'Paused focus state was rejected'; end if;
  -- Competing session with a different rootId cannot overwrite a paused focus.
  result := pg_temp.phone_changes(jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id',gen_random_uuid(),'base_revision',(result->0->'record'->>'revision')::bigint,'value',jsonb_build_object('id','other-session','phase','focus','started_at',now()-interval '1 second','ended_at',now()+interval '20 minutes','label','Other'))));
  if result->0->'applied'<>'false'::jsonb then raise exception 'Competing session overwrote a paused focus'; end if;
  -- Once the pause is ended, the competing session goes through.
  result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id',gen_random_uuid(),'base_revision',(result->0->'record'->>'revision')::bigint,'value',(result->0->'record'->'value') - 'paused_left_ms')));
  if result->0->'applied'<>'true'::jsonb then raise exception 'The end of a pause was rejected'; end if;
  result := pg_temp.phone_changes(jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id',gen_random_uuid(),'base_revision',(result->0->'record'->>'revision')::bigint,'value',jsonb_build_object('id','other-session','phase','focus','started_at',now()-interval '1 second','ended_at',now()+interval '20 minutes','label','Other'))));
  if result->0->'applied'<>'true'::jsonb or result->0->'record'->'value'->>'id'<>'other-session' then raise exception 'A session after an ended pause was rejected'; end if;
  -- An optional weekend_minutes next to daily_minutes, 1 to 1440 whole minutes.
  for malformed in select value from jsonb_array_elements(jsonb_build_array(
    '{"daily_minutes":30,"weekend_minutes":120}'::jsonb,
    '{"daily_minutes":30,"weekend_minutes":null}'::jsonb,
    '{"daily_minutes":30}'::jsonb
  )) loop
    result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','rule','id','weekend-ok','mutation_id',gen_random_uuid(),'base_revision',coalesce((select revision from public.shared_state where kind='rule' and id='weekend-ok'),0),'value','{"id":"weekend-ok","name":"Video","sources":["web:example.com"],"schedules":[]}'::jsonb || malformed)));
    if result->0->'applied'<>'true'::jsonb or result->0->'record'->'value'<>'{"id":"weekend-ok","name":"Video","sources":["web:example.com"],"schedules":[]}'::jsonb || malformed then raise exception 'A valid weekend budget was rejected: %', malformed; end if;
  end loop;
  for malformed in select value from jsonb_array_elements(jsonb_build_array(
    '{"daily_minutes":30,"weekend_minutes":"120"}'::jsonb,
    '{"daily_minutes":30,"weekend_minutes":0}'::jsonb,
    '{"daily_minutes":30,"weekend_minutes":1441}'::jsonb,
    '{"daily_minutes":30,"weekend_minutes":12.5}'::jsonb,
    '{"daily_minutes":30,"weekend_minutes":-5}'::jsonb,
    '{"daily_minutes":30,"weekend_minutes":true}'::jsonb,
    '{"weekend_minutes":120}'::jsonb,
    '{"daily_minutes":null,"weekend_minutes":120}'::jsonb
  )) loop
    denied := false;
    begin
      perform public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','rule','id','weekend-bad','mutation_id',gen_random_uuid(),'base_revision',0,'value','{"id":"weekend-bad","name":"Video","sources":["web:example.com"],"schedules":[]}'::jsonb || malformed)));
    exception when raise_exception then denied := sqlerrm='Invalid weekend budget'; end;
    if not denied then raise exception 'A bad weekend budget was not refused as one: %', malformed; end if;
  end loop;
  if exists(select 1 from public.shared_state where kind='rule' and id='weekend-bad') then raise exception 'A bad weekend budget was stored'; end if;
  -- An optional counted_from: since when each source counts, never compared
  -- with the server's clock.
  for malformed in select value from jsonb_array_elements(jsonb_build_array(
    '{"counted_from":{"web:example.com":"2026-12-27T09:25:00.000Z"}}'::jsonb,
    '{"counted_from":{"web:example.com":"2026-12-27T09:25:00.123456Z","android:com.example.app":"2026-12-26T09:25:00Z"}}'::jsonb,
    '{"counted_from":{"web:example.com":"2099-01-01T00:00:00.000Z"}}'::jsonb,
    '{"counted_from":{}}'::jsonb,
    '{}'::jsonb
  )) loop
    result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','rule','id','counted-ok','mutation_id',gen_random_uuid(),'base_revision',coalesce((select revision from public.shared_state where kind='rule' and id='counted-ok'),0),'value','{"id":"counted-ok","name":"Video","sources":["web:example.com","android:com.example.app"],"schedules":[]}'::jsonb || malformed)));
    if result->0->'applied'<>'true'::jsonb or result->0->'record'->'value'<>'{"id":"counted-ok","name":"Video","sources":["web:example.com","android:com.example.app"],"schedules":[]}'::jsonb || malformed then raise exception 'Valid counted moments were rejected: %', malformed; end if;
  end loop;
  -- As many moments as a rule may have sources.
  select jsonb_build_object('id','counted-many','name','Many','schedules','[]'::jsonb,'sources',jsonb_agg('web:s'||n||'.example.com'),'counted_from',jsonb_object_agg('web:s'||n||'.example.com','2026-12-27T09:25:00.000Z')) into change from generate_series(1,256) n;
  result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','rule','id','counted-many','mutation_id',gen_random_uuid(),'base_revision',0,'value',change)));
  if result->0->'applied'<>'true'::jsonb then raise exception 'Moments for every source were rejected'; end if;
  for malformed in select value from jsonb_array_elements(jsonb_build_array(
    '{"counted_from":{"web:other.com":"2026-12-27T09:25:00.000Z"}}'::jsonb,
    '{"counted_from":{"web:example.com":"2026-12-27T09:25:00.000Z","web:other.com":"2026-12-27T09:25:00.000Z"}}'::jsonb,
    '{"counted_from":{"web:example.com":"2026-13-27T09:25:00.000Z"}}'::jsonb,
    '{"counted_from":{"web:example.com":"2026-02-30T09:25:00.000Z"}}'::jsonb,
    '{"counted_from":{"web:example.com":"2026-12-27T25:25:00.000Z"}}'::jsonb,
    '{"counted_from":{"web:example.com":"2026-12-27T09:25:00.000+07:00"}}'::jsonb,
    '{"counted_from":{"web:example.com":"2026-12-27"}}'::jsonb,
    '{"counted_from":{"web:example.com":"now"}}'::jsonb,
    '{"counted_from":{"web:example.com":""}}'::jsonb,
    '{"counted_from":{"web:example.com":1798363500}}'::jsonb,
    '{"counted_from":{"web:example.com":null}}'::jsonb,
    '{"counted_from":{"web:example.com":{"at":"2026-12-27T09:25:00.000Z"}}}'::jsonb,
    '{"counted_from":null}'::jsonb,
    '{"counted_from":[]}'::jsonb,
    '{"counted_from":["web:example.com"]}'::jsonb,
    '{"counted_from":"2026-12-27T09:25:00.000Z"}'::jsonb
  )) loop
    denied := false;
    begin
      perform public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','rule','id','counted-bad','mutation_id',gen_random_uuid(),'base_revision',0,'value','{"id":"counted-bad","name":"Video","sources":["web:example.com"],"schedules":[]}'::jsonb || malformed)));
    exception when raise_exception then denied := sqlerrm='Invalid counted moments'; end;
    if not denied then raise exception 'Bad counted moments were not refused as such: %', malformed; end if;
  end loop;
  denied := false;
  begin
    perform public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','rule','id','counted-bad','mutation_id',gen_random_uuid(),'base_revision',0,'value','{"id":"counted-bad","name":"Video","sources":["web:example.com"],"schedules":[],"added_at":"2026-12-27T09:25:00.000Z"}'::jsonb)));
  exception when raise_exception then denied := sqlerrm='Invalid shared rule'; end;
  if not denied then raise exception 'Another new rule key was accepted'; end if;
  if exists(select 1 from public.shared_state where kind='rule' and id='counted-bad') then raise exception 'Bad counted moments were stored'; end if;
end;
$$;

-- A session that is over never blocks the next one; a running or paused one does.
do $$
declare
  owner constant uuid := '11111111-1111-4111-8111-111111111111';
  c record;
  result jsonb;
  stored jsonb;
  incoming jsonb;
  version bigint;
begin
  for c in select * from (values
    -- name, stored end, stored extra, incoming id, incoming start, incoming end, base is current, applied
    ('finished, current revision',          interval '-1 minute',  '{}',                       'next',       interval '0',           interval '25 minutes', true,  true),
    ('finished, sender is behind',          interval '-1 minute',  '{}',                       'next',       interval '0',           interval '25 minutes', false, true),
    ('older finished, sender is behind',    interval '-1 minute',  '{}',                       'next',       interval '-9 minutes',  interval '-2 minutes', false, false),
    ('last minute, over for the sender',    interval '59 seconds', '{}',                       'next',       interval '62 seconds',  interval '25 minutes', true,  true),
    ('last minute, sender is behind',       interval '59 seconds', '{}',                       'next',       interval '62 seconds',  interval '25 minutes', false, true),
    ('last minute, not over for the sender',interval '50 seconds', '{}',                       'next',       interval '49 seconds',  interval '25 minutes', true,  false),
    ('over a minute left',                  interval '61 seconds', '{}',                       'next',       interval '62 seconds',  interval '25 minutes', true,  false),
    ('over a minute left, sender is behind',interval '61 seconds', '{}',                       'next',       interval '62 seconds',  interval '25 minutes', false, false),
    ('paused, other session',               interval '-1 minute',  '{"paused_left_ms":60000}', 'next',       interval '0',           interval '25 minutes', true,  false),
    ('paused, other session, behind',       interval '-1 minute',  '{"paused_left_ms":60000}', 'next',       interval '0',           interval '25 minutes', false, false),
    ('paused, resumed by a fast clock',     interval '5 seconds',  '{"paused_left_ms":60000}', 'shared+2',   interval '10 seconds',  interval '25 minutes', true,  true),
    ('paused, resumed',                     interval '-1 minute',  '{"paused_left_ms":60000}', 'shared+2',   interval '0',           interval '25 minutes', true,  true),
    ('paused, resumed by a device behind',  interval '-1 minute',  '{"paused_left_ms":60000}', 'shared+2',   interval '0',           interval '25 minutes', false, false),
    ('finished, overlapping resume, behind',interval '-1 minute',  '{}',                       'shared+2',   interval '-2 minutes',  interval '25 minutes', false, false),
    ('finished, overlapping, current',      interval '-1 minute',  '{}',                       'shared+2',   interval '-2 minutes',  interval '25 minutes', true,  true)
  ) as cases(name, stored_end, extra, id, started, ended, current, applied) loop
    select revision into version from public.shared_state where kind='focus' and id='active';
    perform public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id',gen_random_uuid(),'base_revision',version,'value',null)),owner);
    stored := jsonb_build_object('id','shared','phase','focus','started_at',clock_timestamp()-interval '10 minutes','ended_at',clock_timestamp()+c.stored_end,'label','Shared') || c.extra::jsonb;
    result := public.apply_shared_changes('desktop',jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id',gen_random_uuid(),'base_revision',(select revision from public.shared_state where kind='focus' and id='active'),'value',stored)),owner);
    if result->0->'applied'<>'true'::jsonb then raise exception 'Could not prepare: %', c.name; end if;
    version := (result->0->'record'->>'revision')::bigint;
    incoming := jsonb_build_object('id',c.id,'phase','focus','started_at',clock_timestamp()+c.started,'ended_at',clock_timestamp()+c.ended,'label','Next');
    result := pg_temp.phone_changes(jsonb_build_array(jsonb_build_object('kind','focus','id','active','mutation_id',gen_random_uuid(),'base_revision',case when c.current then version else version-1 end,'value',incoming)),owner);
    if (result->0->>'applied')::boolean<>c.applied
       or (select value from public.shared_state where kind='focus' and id='active')<>(case when c.applied then incoming else stored end) then
      raise exception 'Wrong answer for a next session: %', c.name;
    end if;
  end loop;
end;
$$;

-- A second authenticated user sees none of the first user's rows and cannot
-- use the first user's device as an authenticated mutation identity.
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select set_config('request.jwt.claims','{"session_id":"22222222-2222-4222-8222-22222222222a"}',false);
do $$
declare denied boolean := false;
begin
  if exists(select 1 from public.shared_state) or exists(select 1 from public.devices) then raise exception 'Cross-user read leak'; end if;
  begin perform public.apply_shared_changes('desktop','[]'); exception when raise_exception then denied := sqlerrm='An authenticated device is required'; end;
  if not denied then raise exception 'Cross-user device identity accepted'; end if;
  denied := false;
  begin insert into public.devices(user_id,id,label,platform) values('11111111-1111-4111-8111-111111111111','attack','Not mine','Windows'); exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Cross-user write leak'; end if;
end;
$$;
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'desktop','Other owner','Windows');
select public.apply_shared_changes('desktop','[{"kind":"setting","id":"timezone","mutation_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1","base_revision":0,"value":{"timezone":"Asia/Tokyo"}}]');
reset role;
do $$ begin
  if (select count(*) from public.shared_state where kind='setting')<>2 then raise exception 'Owner-scoped singleton collision'; end if;
end $$;
rollback;
\echo 'Shared-state RPC, idempotency, conflict and two-user RLS checks passed.'
