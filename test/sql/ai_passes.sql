-- Source: the ask that time an AI allowed is never owed, on any device, so each
-- AI pass's app or site, start and end must reach the account's other devices.
do $$ begin
  if has_table_privilege('anon','public.ai_passes','SELECT')
     or has_table_privilege('authenticated','public.ai_passes','UPDATE')
     or has_table_privilege('authenticated','public.ai_passes','DELETE') then
    raise exception 'AI passes have more access than adding and reading';
  end if;
end $$;
begin;
-- AI checks that allowed the passes below.
insert into public.unlock_checks(user_id,checked_at,allowed,pass_minutes) values
  ('11111111-1111-4111-8111-111111111111','2026-12-02T10:00:00Z',true,10),
  ('11111111-1111-4111-8111-111111111111','2026-12-02T11:00:00Z',true,30);
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android');
-- The app's upload: a retry of the same pass keeps the stored one.
insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'p1','phone','android:com.google.android.youtube','2026-12-02T10:00:00Z','2026-12-02T10:10:00Z')
  on conflict(user_id,id) do nothing;
insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'p1','phone','android:com.google.android.youtube','2026-12-02T10:00:00Z','2026-12-02T10:30:00Z')
  on conflict(user_id,id) do nothing;
do $$
declare bad record; denied boolean;
begin
  if (select ended_at from public.ai_passes where id='p1') <> '2026-12-02T10:10:00Z' then
    raise exception 'A retried upload changed a pass';
  end if;
  for bad in select * from (values
      ('windows:C:\x\app.exe','2026-12-02T11:00:00Z'::timestamptz,'2026-12-02T11:05:00Z'::timestamptz),
      ('web:example.com/path','2026-12-02T11:00:00Z','2026-12-02T11:05:00Z'),
      ('web:example.com','2026-12-02T11:00:00Z','2026-12-02T11:00:00Z'),
      ('web:example.com','2026-12-02T11:00:00Z','2026-12-02T12:01:00Z')) as v(source,started,ended) loop
    denied := false;
    begin
      insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
        values(auth.uid(),'bad','phone',bad.source,bad.started,bad.ended);
    exception when check_violation or insufficient_privilege then denied := true; end;
    if not denied then raise exception 'Invalid pass was accepted: %', bad; end if;
  end loop;
  denied := false;
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'future','phone','web:example.com',now()+interval '1 hour',now()+interval '1 hour 5 minutes');
  exception when invalid_datetime_format then denied := true; end;
  if not denied then raise exception 'Future AI pass was accepted'; end if;
end $$;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select set_config('request.jwt.claims','{"session_id":"22222222-2222-4222-8222-22222222222a"}',false);
do $$
declare denied boolean := false;
begin
  if exists(select 1 from public.ai_passes) then raise exception 'Another account read a pass'; end if;
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values('11111111-1111-4111-8111-111111111111','forged','phone','web:example.com','2026-12-02T12:00:00Z','2026-12-02T12:05:00Z');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Another account added a pass'; end if;
end $$;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
select public.delete_account();
reset role;
do $$ begin
  if exists(select 1 from public.ai_passes) then raise exception 'A deleted account left passes behind'; end if;
end $$;
rollback;
\echo 'AI pass checks passed.'
