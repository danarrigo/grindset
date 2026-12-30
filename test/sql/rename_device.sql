-- Renaming a device works for itself or a sibling without changing ownership
-- or last_seen_at, and routine upserts never clobber a custom label.
begin;
insert into auth.sessions(id,user_id,created_at) values
  ('dddddddd-dddd-4ddd-8ddd-ddddddddddd1','11111111-1111-4111-8111-111111111111',now()-interval '1 day'),
  ('dddddddd-dddd-4ddd-8ddd-ddddddddddd2','11111111-1111-4111-8111-111111111111',now()-interval '1 day');
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"dddddddd-dddd-4ddd-8ddd-ddddddddddd1"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'pc','Windows device','Windows');

select set_config('request.jwt.claims','{"session_id":"dddddddd-dddd-4ddd-8ddd-ddddddddddd2"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Android device','Android');

-- PC renames both itself and the sibling phone; phone keeps its session and last_seen_at.
select set_config('request.jwt.claims','{"session_id":"dddddddd-dddd-4ddd-8ddd-ddddddddddd1"}',false);
do $$
declare
  phone_seen timestamptz;
  denied boolean;
begin
  select last_seen_at into phone_seen from public.devices where id='phone';
  perform pg_sleep(0.01);
  perform public.rename_device('pc', '  Work PC  ');
  perform public.rename_device('phone', 'Pixel 9');
  if (select label from public.devices where id='pc') <> 'Work PC' then
    raise exception 'Own device was not renamed and trimmed';
  end if;
  if (select label from public.devices where id='phone') <> 'Pixel 9' then
    raise exception 'Sibling device was not renamed';
  end if;
  if (select session_id from public.devices where id='phone') <> 'dddddddd-dddd-4ddd-8ddd-ddddddddddd2' then
    raise exception 'Renaming a sibling device changed its session';
  end if;
  if (select last_seen_at from public.devices where id='phone') <> phone_seen then
    raise exception 'Renaming a sibling device touched last_seen_at';
  end if;
  -- Empty, whitespace-only, or overlong labels are rejected.
  denied := false;
  begin perform public.rename_device('pc', '   '); exception when invalid_parameter_value then denied := true; end;
  if not denied then raise exception 'Blank label was accepted'; end if;
  denied := false;
  begin perform public.rename_device('pc', repeat('a', 121)); exception when invalid_parameter_value then denied := true; end;
  if not denied then raise exception 'Overlong label was accepted'; end if;
end $$;

-- Phone's routine heartbeat upsert preserves the custom label set by PC.
select set_config('request.jwt.claims','{"session_id":"dddddddd-dddd-4ddd-8ddd-ddddddddddd2"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Android device','Android')
  on conflict(user_id,id) do update set label=excluded.label, platform=excluded.platform;
do $$ begin
  if (select label from public.devices where id='phone') <> 'Pixel 9' then
    raise exception 'Heartbeat upsert clobbered renamed label';
  end if;
end $$;

-- Revoking phone prevents it from renaming devices and prevents renaming revoked phone.
select set_config('request.jwt.claims','{"session_id":"dddddddd-dddd-4ddd-8ddd-ddddddddddd1"}',false);
select public.revoke_device('phone');
select public.rename_device('phone', 'Ghost');
do $$ begin
  if (select label from public.devices where id='phone') <> 'Pixel 9' then
    raise exception 'Revoked device was renamed';
  end if;
end $$;

select set_config('request.jwt.claims','{"session_id":"dddddddd-dddd-4ddd-8ddd-ddddddddddd2"}',false);
do $$
declare denied boolean := false;
begin
  begin perform public.rename_device('pc', 'Hacked'); exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Revoked device renamed another device'; end if;
end $$;

-- Another account cannot rename this account's devices.
reset role;
insert into auth.sessions(id,user_id) values('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1','22222222-2222-4222-8222-222222222222');
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select set_config('request.jwt.claims','{"session_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1"}',false);
select public.rename_device('pc', 'Stolen');
reset role;
do $$ begin
  if (select label from public.devices where id='pc') <> 'Work PC' then
    raise exception 'Another account renamed a device';
  end if;
end $$;
rollback;
\echo 'Device rename checks passed.'
