-- A newer sign-in on the same device takes it over from an older live session.
begin;
insert into auth.users values('33333333-3333-4333-8333-333333333333');
insert into auth.sessions(id,user_id,created_at) values
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc0','33333333-3333-4333-8333-333333333333',now()-interval '3 days'),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc1','33333333-3333-4333-8333-333333333333',now()-interval '2 days'),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc2','33333333-3333-4333-8333-333333333333',now()-interval '1 hour'),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc3','33333333-3333-4333-8333-333333333333',now()-interval '30 minutes');
set role authenticated;
select set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',false);
-- The first sign-in registers the phone, the latest one registers a tablet.
select set_config('request.jwt.claims','{"session_id":"cccccccc-cccc-4ccc-8ccc-ccccccccccc1"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android')
  on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
select set_config('request.jwt.claims','{"session_id":"cccccccc-cccc-4ccc-8ccc-ccccccccccc3"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'tablet','Tablet','Android')
  on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
-- A session that already owns another device cannot take the phone.
do $$
declare denied boolean := false;
begin
  begin
    insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android')
      on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A session that owns another device took over the phone'; end if;
  if (select session_id from public.devices where id='phone')<>'cccccccc-cccc-4ccc-8ccc-ccccccccccc1' then
    raise exception 'The phone changed owner';
  end if;
end $$;
-- A session created before the owner's cannot take the phone.
select set_config('request.jwt.claims','{"session_id":"cccccccc-cccc-4ccc-8ccc-ccccccccccc0"}',false);
do $$
declare denied boolean := false;
begin
  begin
    insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android')
      on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'An older session took over the phone'; end if;
  denied := false;
  begin
    update public.devices set label='Phone' where id='phone';
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'An older session updated the phone'; end if;
  if (select session_id from public.devices where id='phone')<>'cccccccc-cccc-4ccc-8ccc-ccccccccccc1' then
    raise exception 'The phone changed owner';
  end if;
end $$;
-- The phone signed out offline, so its session is still live. Signing in again
-- on it takes the phone over, and the phone can upload usage.
select set_config('request.jwt.claims','{"session_id":"cccccccc-cccc-4ccc-8ccc-ccccccccccc2"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android')
  on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
do $$ begin
  if (select session_id from public.devices where id='phone')<>'cccccccc-cccc-4ccc-8ccc-ccccccccccc2' then
    raise exception 'The newer sign-in did not take over the phone';
  end if;
  if (select revoked_at from public.devices where id='phone') is not null then raise exception 'The phone was revoked'; end if;
  insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
    values(auth.uid(),'t1','phone','web:example.com',now()-interval '2 minutes',now()-interval '1 minute');
  update public.devices set label='Phone' where id='phone';
end $$;
-- The older session can no longer write the phone's row.
select set_config('request.jwt.claims','{"session_id":"cccccccc-cccc-4ccc-8ccc-ccccccccccc1"}',false);
do $$
declare
  denied boolean := false;
  changed integer := 0;
begin
  begin
    insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android')
      on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'The older session took the phone back'; end if;
  denied := false;
  -- Its session has ended, so it may not even see the phone.
  begin
    update public.devices set label='Old' where id='phone';
    get diagnostics changed = row_count;
  exception when insufficient_privilege then denied := true; end;
  if not denied and changed > 0 then raise exception 'The older session updated the phone'; end if;
  if (select session_id from public.devices where id='phone')<>'cccccccc-cccc-4ccc-8ccc-ccccccccccc2' then
    raise exception 'The phone changed owner';
  end if;
end $$;
-- The tablet still belongs to its own session.
reset role;
-- The takeover ended the session it replaced, and only that one.
do $$ begin
  if exists(select 1 from auth.sessions where id='cccccccc-cccc-4ccc-8ccc-ccccccccccc1') then
    raise exception 'The replaced session is still live';
  end if;
  if (select count(*) from auth.sessions where user_id='33333333-3333-4333-8333-333333333333') <> 3 then
    raise exception 'A takeover ended another session';
  end if;
end $$;
do $$ begin
  if (select session_id from public.devices where user_id='33333333-3333-4333-8333-333333333333' and id='tablet')<>'cccccccc-cccc-4ccc-8ccc-ccccccccccc3' then
    raise exception 'The tablet changed owner';
  end if;
  if (select label from public.devices where user_id='33333333-3333-4333-8333-333333333333' and id='phone')<>'Phone' then
    raise exception 'A denied write changed the phone';
  end if;
end $$;
rollback;
\echo 'Device takeover checks passed.'
