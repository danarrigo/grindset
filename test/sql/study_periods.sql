-- Source: time marked as study counts against neither earned minutes nor
-- daily limits on any of the account's devices, so each ended period's app or
-- site, device, start and end must reach the others, and no one else. Undo
-- removes a period, from a device still in the account.
do $$ begin
  if has_table_privilege('anon','public.study_periods','SELECT')
     or has_table_privilege('anon','public.study_periods','INSERT')
     or has_table_privilege('anon','public.study_periods','UPDATE')
     or has_table_privilege('anon','public.study_periods','DELETE') then
    raise exception 'Anonymous study period access is open';
  end if;
  if not has_table_privilege('authenticated','public.study_periods','DELETE')
     or not has_table_privilege('authenticated','public.study_periods','UPDATE') then
    raise exception 'Study periods cannot be updated or removed';
  end if;
end $$;
begin;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android');
-- The app's upload: a retry of the same period keeps the stored one.
insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'s1','phone','android:com.google.android.youtube','2026-12-17T10:00:00Z','2026-12-17T10:40:00Z')
  on conflict(user_id,id) do nothing;
insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'s1','phone','android:com.google.android.youtube','2026-12-17T10:00:00Z','2026-12-17T12:00:00Z')
  on conflict(user_id,id) do nothing;
-- The longest day, when clocks go back, still fits.
insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'s2','phone','web:youtube.com','2026-12-17T00:00:00Z','2026-12-18T01:00:00Z');
do $$
declare bad record; denied boolean;
begin
  if (select ended_at from public.study_periods where id='s1') <> '2026-12-17T10:40:00Z' then
    raise exception 'A retried upload changed a study period';
  end if;
  for bad in select * from (values
      ('windows:C:\x\app.exe','2026-12-17T11:00:00Z'::timestamptz,'2026-12-17T11:05:00Z'::timestamptz),
      ('web:example.com/path','2026-12-17T11:00:00Z','2026-12-17T11:05:00Z'),
      ('web:example.com','2026-12-17T11:00:00Z','2026-12-17T11:00:00Z'),
      ('web:example.com','2026-12-17T11:00:00Z','2026-12-17T10:59:00Z'),
      ('web:example.com','2026-12-17T00:00:00Z','2026-12-18T01:00:01Z')) as v(source,started,ended) loop
    denied := false;
    begin
      insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
        values(auth.uid(),'bad','phone',bad.source,bad.started,bad.ended);
    exception when check_violation then denied := true; end;
    if not denied then raise exception 'Invalid study period was accepted: %', bad; end if;
  end loop;
  denied := false;
  begin
    insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'nodevice','tablet','web:example.com','2026-12-17T11:00:00Z','2026-12-17T11:05:00Z');
  exception when foreign_key_violation or insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A period of an unknown device was accepted'; end if;
  -- Live study updates extend ended_at monotonically and keep identity immutable.
  update public.study_periods set ended_at='2026-12-17T10:45:00Z' where id='s1';
  if (select ended_at from public.study_periods where id='s1') <> '2026-12-17T10:45:00Z' then
    raise exception 'A live study period could not extend';
  end if;
  update public.study_periods set ended_at='2026-12-17T10:30:00Z' where id='s1';
  if (select ended_at from public.study_periods where id='s1') <> '2026-12-17T10:45:00Z' then
    raise exception 'A study period was shortened';
  end if;
  denied := false;
  begin
    update public.study_periods set source='web:other.com' where id='s1';
  exception when raise_exception then denied := true; end;
  if not denied then raise exception 'Study period identity was mutable'; end if;
  denied := false;
  begin
    insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'future','phone','web:example.com',now()+interval '1 hour',now()+interval '1 hour 5 minutes');
  exception when invalid_datetime_format then denied := true; end;
  if not denied then raise exception 'Future study period was accepted'; end if;
end $$;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select set_config('request.jwt.claims','{"session_id":"22222222-2222-4222-8222-22222222222a"}',false);
do $$
declare denied boolean := false;
begin
  if exists(select 1 from public.study_periods) then raise exception 'Another account read a study period'; end if;
  delete from public.study_periods where id='s1';
  delete from public.study_periods where user_id='11111111-1111-4111-8111-111111111111';
  begin
    insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
      values('11111111-1111-4111-8111-111111111111','forged','phone','web:example.com','2026-12-17T12:00:00Z','2026-12-17T12:05:00Z');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Another account added a study period'; end if;
end $$;
reset role;
do $$ begin
  if (select count(*) from public.study_periods) <> 2 then raise exception 'Another account removed a study period'; end if;
end $$;
set role anon;
do $$
declare denied boolean := false;
begin
  begin
    delete from public.study_periods where id='s1';
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Anonymous access removed a study period'; end if;
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
-- The app's undo: the owner removes a period of their own device.
delete from public.study_periods where user_id=auth.uid() and id in ('s2');
do $$ begin
  if exists(select 1 from public.study_periods where id='s2') then raise exception 'The owner could not remove a study period'; end if;
  if not exists(select 1 from public.study_periods where id='s1') then raise exception 'Undo removed another study period'; end if;
end $$;
-- A device removed from the account removes nothing.
reset role;
update public.devices set revoked_at=now() where id='phone';
set role authenticated;
delete from public.study_periods where user_id=auth.uid() and id='s1';
reset role;
do $$ begin
  if not exists(select 1 from public.study_periods where id='s1') then raise exception 'A removed device removed a study period'; end if;
end $$;
update public.devices set revoked_at=null where id='phone';
set role authenticated;
select public.delete_account();
reset role;
do $$ begin
  if exists(select 1 from public.study_periods) then raise exception 'A deleted account left study periods behind'; end if;
end $$;
rollback;
\echo 'Study period checks passed.'
