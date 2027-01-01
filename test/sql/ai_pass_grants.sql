-- An AI pass needs an AI check that allowed it: one pass per allowed check, no
-- longer than its minutes and near its time. A signed-in user cannot add one.
do $$ begin
  if has_table_privilege('authenticated','public.unlock_checks','SELECT')
     or has_table_privilege('authenticated','public.unlock_checks','INSERT')
     or has_table_privilege('authenticated','public.unlock_checks','UPDATE') then
    raise exception 'Signed-in users can reach AI checks';
  end if;
end $$;
begin;
insert into public.unlock_checks(user_id,checked_at,allowed,pass_minutes) values
  ('11111111-1111-4111-8111-111111111111',now()-interval '1 minute',true,5),
  ('11111111-1111-4111-8111-111111111111',now()-interval '1 minute',false,30),
  ('11111111-1111-4111-8111-111111111111',now()-interval '13 hours',true,30),
  ('22222222-2222-4222-8222-222222222222',now()-interval '1 minute',true,30);
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android');
do $$
declare denied boolean := false;
begin
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'long','phone','web:example.com',now(),now()+interval '6 minutes');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A pass longer than the AI allowed was accepted'; end if;
end $$;
insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'p1','phone','web:example.com',now(),now()+interval '5 minutes');
insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'p1','phone','web:example.com',now(),now()+interval '5 minutes')
  on conflict(user_id,id) do nothing;
do $$
declare denied boolean := false;
begin
  if (select count(*) from public.ai_passes) <> 1 then raise exception 'The allowed pass is missing'; end if;
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'p2','phone','web:example.com',now(),now()+interval '1 minute');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'One AI check covered two passes'; end if;
end $$;
reset role;
insert into public.unlock_checks(user_id,checked_at,allowed)
  values('11111111-1111-4111-8111-111111111111',now()-interval '2 minutes',true);
set role authenticated;
-- A check without minutes was not for a pass.
do $$
declare denied boolean := false;
begin
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'no-minutes','phone','web:example.com',now(),now()+interval '1 minute');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A check that was not for a pass covered one'; end if;
end $$;
reset role;
insert into public.unlock_checks(user_id,checked_at,allowed,pass_minutes)
  values('11111111-1111-4111-8111-111111111111',now()-interval '3 minutes',true,60);
set role authenticated;
insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'music','phone','web:music.youtube.com',now(),now()+interval '60 minutes');
reset role;
-- A pass stored before checks were needed has no check linked to it. A retried
-- upload of it does nothing and uses no check.
alter table public.ai_passes disable trigger ai_passes_require_grant;
insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
  values('11111111-1111-4111-8111-111111111111','stored','phone','web:example.com',now(),now()+interval '5 minutes');
alter table public.ai_passes enable trigger ai_passes_require_grant;
set role authenticated;
insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'stored','phone','web:example.com',now(),now()+interval '5 minutes')
  on conflict(user_id,id) do nothing;
reset role;
insert into public.unlock_checks(user_id,checked_at,allowed,pass_minutes)
  values('11111111-1111-4111-8111-111111111111',now()-interval '4 minutes',true,10);
set role authenticated;
insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'stored','phone','web:example.com',now(),now()+interval '5 minutes')
  on conflict(user_id,id) do nothing;
-- A pass for another account is refused before it can tell whether that
-- account has an unused AI check.
do $$
declare
  message text;
begin
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values('22222222-2222-4222-8222-222222222222','probe','phone','web:example.com',now(),now()+interval '1 minute');
  exception when insufficient_privilege then message := sqlerrm; end;
  if message is distinct from 'new row violates row-level security policy for table "ai_passes"' then
    raise exception 'A pass for another account got %', coalesce(message, 'through');
  end if;
end $$;
reset role;
do $$ begin
  if has_function_privilege('authenticated','public.end_replaced_session()','EXECUTE')
     or has_function_privilege('anon','public.end_replaced_session()','EXECUTE') then
    raise exception 'Clients can run the session trigger function';
  end if;
  if has_function_privilege('authenticated','public.require_pass_grant()','EXECUTE')
     or has_function_privilege('anon','public.require_pass_grant()','EXECUTE') then
    raise exception 'Clients can run the AI pass trigger function';
  end if;
  if (select count(*) from public.ai_passes where id = 'stored') <> 1
     or (select pass_id from public.unlock_checks where pass_minutes = 10) is not null
     or exists(select 1 from public.unlock_checks where pass_id = 'stored') then
    raise exception 'A retried upload of a stored pass used an AI check';
  end if;
end $$;
do $$ begin
  if (select pass_id from public.unlock_checks where pass_minutes = 60) <> 'music'
     or (select pass_id from public.unlock_checks where pass_minutes = 5) <> 'p1'
     or (select pass_id from public.unlock_checks where pass_minutes is null) is not null
     or exists(select 1 from public.unlock_checks where not allowed and pass_id is not null)
     or exists(select 1 from public.unlock_checks where checked_at < now()-interval '12 hours' and pass_id is not null)
     or exists(select 1 from public.unlock_checks
               where user_id = '22222222-2222-4222-8222-222222222222' and pass_id is not null) then
    raise exception 'A pass used the wrong AI check';
  end if;
end $$;
rollback;
\echo 'AI pass grant checks passed.'
