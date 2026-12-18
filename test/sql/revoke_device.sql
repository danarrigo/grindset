-- Revoking a device ends its session and stops its uploads; its history stays.
begin;
insert into auth.sessions(id,user_id,created_at) values
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1','11111111-1111-4111-8111-111111111111',now()-interval '1 day'),
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2','11111111-1111-4111-8111-111111111111',now()-interval '1 day');
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android');
insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
  values(auth.uid(),'u1','phone','web:example.com',now()-interval '2 minutes',now()-interval '1 minute');
-- Clients cannot revoke or restore by writing the columns.
update public.devices set revoked_at=now(), session_id=null where id='phone';
do $$ begin
  if (select revoked_at from public.devices where id='phone') is not null then raise exception 'A client set revoked_at'; end if;
end $$;
select set_config('request.jwt.claims','{"session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'pc','PC','Windows');
do $$
declare denied boolean;
begin
  if (select session_id from public.devices where id='phone')<>'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2' then raise exception 'The session was not recorded'; end if;
  denied := false;
  begin perform public.revoke_device('pc'); exception when invalid_parameter_value then denied := true; end;
  if not denied then raise exception 'A device revoked itself'; end if;
  perform public.revoke_device('phone');
  if (select revoked_at from public.devices where id='phone') is null then raise exception 'The device was not revoked'; end if;
  if not exists(select 1 from public.usage_intervals where id='u1') then raise exception 'History was deleted'; end if;
  perform public.revoke_device('phone');
end;
$$;
-- The removed phone, still holding an access token.
select set_config('request.jwt.claims','{"session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2"}',false);
do $$
declare denied boolean;
begin
  update public.devices set label='Phone' where id='phone';
  if (select revoked_at from public.devices where id='phone') is null then raise exception 'An upsert restored a revoked device'; end if;
  denied := false;
  begin
    insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'u2','phone','web:example.com',now()-interval '2 minutes',now()-interval '1 minute');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device uploaded usage'; end if;
  denied := false;
  begin
    update public.usage_intervals set ended_at=now() where id='u1';
    if found then raise exception 'A revoked device extended usage'; end if;
  exception when insufficient_privilege then denied := true; end;
  denied := false;
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'p1','phone','web:example.com',now(),now()+interval '5 minutes');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device added an AI pass'; end if;
  denied := false;
  begin
    insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'s1','phone','web:example.com',now()-interval '5 minutes',now());
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device added a study period'; end if;
  denied := false;
  begin
    perform public.apply_shared_changes('phone','[{"kind":"setting","id":"strict_mode","mutation_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee2","base_revision":0,"value":{"enabled":true}}]');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device changed shared state'; end if;
  denied := false;
  begin
    insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone-2','Phone','Android');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device joined again under a new id'; end if;
  denied := false;
  begin
    delete from public.devices where id='phone';
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device deleted its row'; end if;
  denied := false;
  begin
    delete from public.usage_intervals where id='u1';
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device deleted usage history'; end if;
  denied := false;
  begin
    insert into public.earned_time(user_id,enabled,focus_minutes) values(auth.uid(),false,1);
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device changed earned time'; end if;
  denied := false;
  begin
    perform public.revoke_device('pc');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device revoked another device'; end if;
  denied := false;
  begin
    perform public.delete_account();
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device deleted the account'; end if;
  -- A revoked device cannot spoof an active sibling device's ID either.
  denied := false;
  begin
    insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'u-spoof','pc','web:example.com',now()-interval '2 minutes',now()-interval '1 minute');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device spoofed another device for usage'; end if;
  denied := false;
  begin
    insert into public.ai_passes(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'p-spoof','pc','web:example.com',now(),now()+interval '5 minutes');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device spoofed another device for AI passes'; end if;
  denied := false;
  begin
    insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at)
      values(auth.uid(),'s-spoof','pc','web:example.com',now()-interval '5 minutes',now());
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device spoofed another device for study periods'; end if;
  denied := false;
  begin
    perform public.apply_shared_changes('pc','[{"kind":"setting","id":"strict_mode","mutation_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee3","base_revision":0,"value":{"enabled":false}}]');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device spoofed another device for shared state'; end if;
  -- Revoked device cannot SELECT usage, shared_state, ai_passes, study_periods,
  -- earned_time, or sibling devices.
  if exists(select 1 from public.usage_intervals) then raise exception 'A revoked device read usage'; end if;
  if exists(select 1 from public.devices where id='pc') then raise exception 'A revoked device read sibling devices'; end if;
  -- Even a non-applying shared change must fail immediately with 42501.
  denied := false;
  begin
    perform public.apply_shared_changes('pc','[{"kind":"setting","id":"strict_mode","mutation_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee4","base_revision":999,"value":{"enabled":false}}]');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A revoked device hit shared_state with stale base_revision'; end if;
end;
$$;
-- Active device saves earned_time; revoked device cannot read or update it.
select set_config('request.jwt.claims','{"session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1"}',false);
insert into public.earned_time(user_id,enabled,focus_minutes) values(auth.uid(),true,5);
select set_config('request.jwt.claims','{"session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2"}',false);
do $$ begin
  if exists(select 1 from public.earned_time) then raise exception 'A revoked device read earned time'; end if;
  update public.earned_time set enabled=false, focus_minutes=1 where user_id=auth.uid();
  if found then raise exception 'A revoked device updated earned time'; end if;
end $$;
-- Signing in again on the phone starts a newer session and restores it.
reset role;
do $$ begin
  if exists(select 1 from auth.sessions where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2') then raise exception 'The session survived'; end if;
end $$;
insert into auth.sessions(id,user_id) values('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3','11111111-1111-4111-8111-111111111111');
set role authenticated;
select set_config('request.jwt.claims','{"session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3"}',false);
do $$ begin
  update public.devices set label='Phone' where id='phone';
  if (select revoked_at from public.devices where id='phone') is not null then raise exception 'Signing in again did not restore the device'; end if;
  insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
    values(auth.uid(),'u3','phone','web:example.com',now()-interval '2 minutes',now()-interval '1 minute');
end $$;
-- Old revoked JWT stays blocked even after phone re-signs in with a new session.
select set_config('request.jwt.claims','{"session_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2"}',false);
do $$
declare denied boolean;
begin
  denied := false;
  begin
    insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone-hijack','Hijack','Android');
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Old revoked JWT inserted a device after re-sign-in'; end if;
  denied := false;
  begin
    update public.devices set label='Hijacked' where id='pc';
    if found then raise exception 'Old revoked JWT hijacked sibling device'; end if;
  exception when insufficient_privilege then denied := true; end;
end $$;
-- Null session_id fails closed.
select set_config('request.jwt.claims','{}',false);
do $$ begin
  if public.session_active() then raise exception 'Missing session_id failed open'; end if;
end $$;
-- Atomic unlock-check quota reservation RPC: service_role only.
reset role;
do $$
declare r record;
begin
  if has_function_privilege('anon','public.reserve_unlock_check(uuid,integer)','EXECUTE')
     or has_function_privilege('authenticated','public.reserve_unlock_check(uuid,integer)','EXECUTE') then
    raise exception 'reserve_unlock_check is callable by non-service roles';
  end if;
  select * into r from public.reserve_unlock_check('11111111-1111-4111-8111-111111111111', 2);
  if r.limited or r.reserved_id is null or r.unlocks_today <> 0 then raise exception 'First reservation failed'; end if;
  update public.unlock_checks set allowed = true where id = r.reserved_id;
  select * into r from public.reserve_unlock_check('11111111-1111-4111-8111-111111111111', 2);
  if r.limited or r.unlocks_today <> 1 then raise exception 'Second reservation did not count allowed unlocks'; end if;
  select * into r from public.reserve_unlock_check('11111111-1111-4111-8111-111111111111', 2);
  if not r.limited or r.reserved_id is not null then raise exception 'Quota limit was not enforced'; end if;
end $$;
-- Another account cannot revoke this one's devices.
reset role;
insert into auth.sessions(id,user_id) values('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1','22222222-2222-4222-8222-222222222222');
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select set_config('request.jwt.claims','{"session_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1"}',false);
select public.revoke_device('pc');
reset role;
do $$ begin
  if (select revoked_at from public.devices where id='pc') is not null then raise exception 'Another account revoked a device'; end if;
end $$;
rollback;
\echo 'Device revoke checks passed.'
