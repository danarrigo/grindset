-- Source: time marked as study counts against neither earned minutes nor
-- daily limits on any of the account's devices, so each ended period's app or
-- site, device, start and end must reach the others, and no one else.
do $$ begin
  if has_table_privilege('anon','public.study_periods','SELECT')
     or has_table_privilege('anon','public.study_periods','INSERT')
     or has_table_privilege('authenticated','public.study_periods','UPDATE')
     or has_table_privilege('authenticated','public.study_periods','DELETE') then
    raise exception 'Study periods have more access than adding and reading';
  end if;
end $$;
begin;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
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
  denied := false;
  begin
    update public.study_periods set ended_at='2026-12-17T23:00:00Z' where id='s1';
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A study period was changed'; end if;
  denied := false;
  begin
    delete from public.study_periods where id='s1';
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A study period was deleted'; end if;
end $$;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$
declare denied boolean := false;
begin
  if exists(select 1 from public.study_periods) then raise exception 'Another account read a study period'; end if;
  begin
    insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
      values('11111111-1111-4111-8111-111111111111','forged','phone','web:example.com','2026-12-17T12:00:00Z','2026-12-17T12:05:00Z');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Another account added a study period'; end if;
end $$;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select public.delete_account();
reset role;
do $$ begin
  if exists(select 1 from public.study_periods) then raise exception 'A deleted account left study periods behind'; end if;
end $$;
rollback;
\echo 'Study period checks passed.'
