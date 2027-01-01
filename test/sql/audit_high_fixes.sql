-- One device per sign-in on every path, writing only as the own device, late
-- earned time edits and what an AI check allowed, as
-- 202701010001_audit_high_fixes.sql has them.
do $$ begin
  if has_function_privilege('authenticated','public.guard_device()','EXECUTE')
     or has_function_privilege('authenticated','public.require_pass_grant()','EXECUTE')
     or has_function_privilege('anon','public.active_device(uuid,text)','EXECUTE')
     or has_function_privilege('anon','public.save_earned_time(boolean,integer,boolean,timestamptz)','EXECUTE') then
    raise exception 'A function is callable by the wrong role';
  end if;
  if not has_function_privilege('authenticated','public.active_device(uuid,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.save_earned_time(boolean,integer,boolean,timestamptz)','EXECUTE')
     or not has_function_privilege('service_role','public.valid_source(text)','EXECUTE') then
    raise exception 'A role cannot call its functions';
  end if;
  if (select count(*) from pg_proc where proname='save_earned_time' and pronamespace='public'::regnamespace) <> 1 then
    raise exception 'The call of version 1.23.0 is ambiguous';
  end if;
end $$;
begin;
insert into auth.sessions(id,user_id,created_at) values
  ('ffffffff-ffff-4fff-8fff-ffffffffff01','11111111-1111-4111-8111-111111111111',now()-interval '3 days'),
  ('ffffffff-ffff-4fff-8fff-ffffffffff02','11111111-1111-4111-8111-111111111111',now()-interval '2 days'),
  ('ffffffff-ffff-4fff-8fff-ffffffffff03','11111111-1111-4111-8111-111111111111',now()-interval '1 day');
-- From before sessions were recorded, and one whose sign-in is over.
insert into public.devices(user_id,id,label,platform,session_id) values
  ('11111111-1111-4111-8111-111111111111','unclaimed','Old','Windows',null),
  ('11111111-1111-4111-8111-111111111111','ended','Signed out','Windows','ffffffff-ffff-4fff-8fff-ffffffffff99');
create function pg_temp.sign_in(nr integer) returns void language sql as $$
  select set_config('request.jwt.claims',format('{"session_id":"ffffffff-ffff-4fff-8fff-ffffffffff%s"}',lpad(nr::text,2,'0')),false);
$$;
create function pg_temp.save_device(device text) returns text
language plpgsql as $$
begin
  insert into public.devices(user_id,id,label,platform) values(auth.uid(),device,device,'Windows')
    on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
  return 'saved';
exception when insufficient_privilege then return sqlerrm;
end;
$$;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);

-- A sign-in with a device claims no other one, neither by the app's upsert nor
-- by a plain update.
select pg_temp.sign_in(1);
do $$
declare
  device text;
  denied boolean;
begin
  if pg_temp.save_device('pc') <> 'saved' then raise exception 'A new device was refused'; end if;
  if not exists(select 1 from pg_locks where locktype='advisory' and pid=pg_backend_pid()) then
    raise exception 'Two requests of one sign-in do not wait for each other';
  end if;
  foreach device in array array['unclaimed','ended'] loop
    if pg_temp.save_device(device) = 'saved' then raise exception 'A sign-in with a device claimed % too', device; end if;
    denied := false;
    begin
      update public.devices set platform='Windows' where id=device;
    exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'An update claimed % too', device; end if;
  end loop;
  if (select session_id from public.devices where id='unclaimed') is not null
     or (select session_id from public.devices where id='ended') <> 'ffffffff-ffff-4fff-8fff-ffffffffff99' then
    raise exception 'A refused claim was stored';
  end if;
  if pg_temp.save_device('pc') <> 'saved' then raise exception 'A device could not check in again'; end if;
end $$;
-- One without a device still gets a device from before, or one signed out.
select pg_temp.sign_in(2);
do $$ begin
  if pg_temp.save_device('unclaimed') <> 'saved' then raise exception 'A device without a session could not check in'; end if;
end $$;
select pg_temp.sign_in(3);
do $$ begin
  if pg_temp.save_device('ended') <> 'saved' then raise exception 'Signing in again on a device was refused'; end if;
end $$;

-- A sign-in writes as its own device only.
select pg_temp.sign_in(1);
insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'own','pc','web:example.com',now()-interval '10 minutes',now()-interval '5 minutes');
insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'own-study','pc','web:example.com',now()-interval '10 minutes',now()-interval '5 minutes');
do $$ begin
  if (public.apply_shared_changes('pc','[{"kind":"setting","id":"timezone","mutation_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1","base_revision":0,"value":{"timezone":"UTC"}}]'))->0->'applied' <> 'true'::jsonb then
    raise exception 'A device could not share a change';
  end if;
end $$;
reset role;
insert into public.unlock_checks(user_id,allowed,pass_minutes) values('11111111-1111-4111-8111-111111111111',true,30);
set role authenticated;
do $$
declare
  attempt text;
  denied boolean;
begin
  if not public.active_device(auth.uid(),'pc') or public.active_device(auth.uid(),'ended') then
    raise exception 'A device is not tied to its sign-in';
  end if;
  foreach attempt in array array[
    $q$insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at) values(auth.uid(),'forged','ended','web:example.com',now()-interval '2 minutes',now())$q$,
    $q$insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at) values(auth.uid(),'forged','ended','web:example.com',now(),now()+interval '5 minutes')$q$,
    $q$insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at) values(auth.uid(),'forged','ended','web:example.com',now()-interval '2 minutes',now())$q$,
    $q$select public.apply_shared_changes('ended','[{"kind":"setting","id":"strict_mode","mutation_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2","base_revision":0,"value":{"enabled":false}}]')$q$
  ] loop
    denied := false;
    begin execute attempt; exception when insufficient_privilege then denied := true; end;
    if not denied then raise exception 'A sign-in wrote as another device: %', attempt; end if;
  end loop;
end $$;
-- Nor does it extend what another device wrote.
select pg_temp.sign_in(3);
do $$
declare
  denied boolean := false;
  changed integer := 0;
begin
  begin update public.usage_intervals set ended_at=now() where id='own'; exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A sign-in extended usage of another device'; end if;
  denied := false;
  begin
    update public.study_periods set ended_at=now() where id='own-study';
    get diagnostics changed = row_count;
  exception when insufficient_privilege then denied := true; end;
  if not denied and changed > 0 then raise exception 'A sign-in extended study time of another device'; end if;
  -- But it can undo study time of another device.
  delete from public.study_periods where id='own-study';
  if exists(select 1 from public.study_periods where id='own-study') then
    raise exception 'Study time of another device could not be undone';
  end if;
end $$;
select pg_temp.sign_in(1);
insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'left-behind','pc','web:example.com',now()-interval '10 minutes',now()-interval '5 minutes'),
        (auth.uid(),'kept','pc','web:example.com',now()-interval '10 minutes',now()-interval '5 minutes');
select pg_temp.sign_in(3);
select public.revoke_device('pc');
-- The removed device undoes nothing; the others undo what it left behind.
select pg_temp.sign_in(1);
delete from public.study_periods where id='kept';
select pg_temp.sign_in(3);
delete from public.study_periods where id='left-behind';
do $$ begin
  if (select array_agg(id) from public.study_periods) is distinct from array['kept'] then
    raise exception 'Study time left: %', (select array_agg(id) from public.study_periods);
  end if;
end $$;

-- Earned time saved over what the caller saw, and not over anything newer.
reset role;
delete from public.earned_time;
set role authenticated;
do $$
declare
  first public.earned_time;
  second public.earned_time;
  answer public.earned_time;
begin
  first := public.save_earned_time(true, 5, false, '-infinity');
  if first.focus_minutes <> 5 then raise exception 'A first save was refused'; end if;
  -- Another device made the row meanwhile.
  answer := public.save_earned_time(false, 1, false, '-infinity');
  if answer is distinct from first then raise exception 'A save over no row replaced one'; end if;
  second := public.save_earned_time(true, 7, false, first.updated_at);
  if second.focus_minutes <> 7 or second.updated_at <= first.updated_at then raise exception 'A save over the newest row was refused'; end if;
  answer := public.save_earned_time(false, 1, true, first.updated_at);
  if answer is distinct from second or (select e from public.earned_time e) is distinct from second then
    raise exception 'A late edit replaced a newer one';
  end if;
  -- As the app sends it back: the time as JSON writes it.
  answer := public.save_earned_time(true, 8, false, (pg_catalog.to_jsonb(second)->>'updated_at')::timestamptz);
  if answer.focus_minutes <> 8 then raise exception 'The time did not survive JSON'; end if;
  -- Version 1.23.0 sends three arguments, by name.
  answer := public.save_earned_time(p_enabled => false, p_focus_minutes => 9, p_keep_day => false);
  if answer.enabled or answer.focus_minutes <> 9 then raise exception 'The call of version 1.23.0 stopped saving'; end if;
end $$;

-- AI checks and the passes they allow.
reset role;
delete from public.unlock_checks;
create function pg_temp.allow(minutes integer, source text, age interval) returns bigint
language sql as $$
  insert into public.unlock_checks(user_id,checked_at,allowed,pass_minutes,pass_source)
    values('11111111-1111-4111-8111-111111111111',now()-age,true,minutes,source) returning id;
$$;
create function pg_temp.upload(pass text, source text, minutes integer) returns text
language plpgsql as $$
declare answer text := 'saved';
begin
  set local role authenticated;
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),pass,'ended',source,now(),now()+pg_catalog.make_interval(mins => minutes));
  exception when insufficient_privilege then answer := 'refused'; end;
  reset role;
  return answer;
end;
$$;
do $$
declare
  c record;
  answer text;
begin
  for c in select * from (values
    -- name, the check's minutes, source and age, the pass's source and minutes, the answer
    ('same-source',      5,    'web:example.com', '1 minute',    'web:example.com', 5, 'saved'),
    ('other-source',     5,    'web:example.com', '1 minute',    'web:youtube.com', 5, 'refused'),
    ('too-long',         5,    'web:example.com', '1 minute',    'web:example.com', 6, 'refused'),
    ('version-1.23.0',   5,    null,              '1 minute',    'web:youtube.com', 5, 'saved'),
    ('not-for-a-pass',   null, null,              '1 minute',    'web:youtube.com', 1, 'refused'),
    ('14-minutes-old',   5,    null,              '14 minutes',  'web:example.com', 5, 'saved'),
    ('16-minutes-old',   5,    null,              '16 minutes',  'web:example.com', 5, 'refused'),
    ('fast-check-14',    5,    null,              '-14 minutes', 'web:example.com', 5, 'saved'),
    ('backdated-16',     5,    null,              '-16 minutes', 'web:example.com', 5, 'refused'),
    ('backdated-hours',  60,   'web:example.com', '-6 hours',    'web:example.com', 60, 'refused')
  ) as cases(name, allowed, for_source, age, source, minutes, answer) loop
    delete from public.unlock_checks;
    perform pg_temp.allow(c.allowed, c.for_source, c.age::interval);
    answer := pg_temp.upload(c.name, c.source, c.minutes);
    if answer <> c.answer then raise exception 'Wrong answer for %: %', c.name, answer; end if;
    if (select pass_id from public.unlock_checks) is distinct from (case c.answer when 'saved' then c.name end) then
      raise exception 'The wrong check was used for %', c.name;
    end if;
  end loop;
  -- A check for the same site goes first, so the other one is left for a pass
  -- it alone can cover.
  delete from public.unlock_checks;
  perform pg_temp.allow(5, null, interval '3 minutes');
  perform pg_temp.allow(5, 'web:example.com', interval '1 minute');
  if pg_temp.upload('both-1','web:example.com',5) <> 'saved' or pg_temp.upload('both-2','web:youtube.com',5) <> 'saved' then
    raise exception 'A check for any site was used before the one for this site';
  end if;
end $$;
do $$
declare denied boolean := false;
begin
  begin perform pg_temp.allow(5, 'web:example.com/path', interval '0'); exception when check_violation then denied := true; end;
  if not denied then raise exception 'A check was stored for an address'; end if;
end $$;
-- As the unlock-check function stores it, without more rights than it has.
grant update, select on public.unlock_checks to service_role;
alter role service_role bypassrls;
set role service_role;
update public.unlock_checks set pass_source='web:youtube.com', pass_minutes=3 where pass_id='both-1';
reset role;
rollback;
\echo 'High-severity audit fix checks passed.'
