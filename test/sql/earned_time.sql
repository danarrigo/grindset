-- Earned time is one row per account, readable and writable only by its owner.
begin;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
insert into public.earned_time(user_id,enabled,focus_minutes) values(auth.uid(),true,10);
update public.earned_time set enabled=false, focus_minutes=3 where user_id=auth.uid();
do $$
declare denied boolean;
begin
  if (select focus_minutes from public.earned_time where user_id=auth.uid())<>3 then raise exception 'Earned time was not saved'; end if;
  denied := false;
  begin
    update public.earned_time set focus_minutes=0 where user_id=auth.uid();
  exception when check_violation then denied := true; end;
  if not denied then raise exception 'A ratio of 0 was accepted'; end if;
  denied := false;
  begin
    insert into public.earned_time(user_id,enabled,focus_minutes) values('22222222-2222-4222-8222-222222222222',true,5);
  exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'Another account''s earned time was written'; end if;
end;
$$;
-- The server keeps when earned time was turned on: a rate change leaves it,
-- turning off clears it, and turning on again the same day restores it.
reset role;
delete from public.earned_time;
set role authenticated;
insert into public.earned_time(user_id,enabled,focus_minutes) values(auth.uid(),true,5);
do $$
declare first timestamptz; off_at timestamptz; row public.earned_time;
begin
  first := (select enabled_at from public.earned_time where user_id=auth.uid());
  if first is null then raise exception 'Turning earned time on set no start'; end if;
  perform pg_catalog.pg_sleep(0.01);
  update public.earned_time set focus_minutes=8 where user_id=auth.uid();
  if (select enabled_at from public.earned_time where user_id=auth.uid()) is distinct from first then
    raise exception 'A rate change moved the start';
  end if;
  update public.earned_time set enabled_at='2000-01-01' where user_id=auth.uid();
  if (select enabled_at from public.earned_time where user_id=auth.uid()) is distinct from first then
    raise exception 'A client moved the start';
  end if;
  insert into public.earned_time(user_id,enabled,focus_minutes) values(auth.uid(),true,9)
    on conflict(user_id) do update set enabled=excluded.enabled, focus_minutes=excluded.focus_minutes;
  if (select enabled_at from public.earned_time where user_id=auth.uid()) is distinct from first then
    raise exception 'An upsert that keeps it on moved the start';
  end if;
  update public.earned_time set enabled=false where user_id=auth.uid();
  if (select enabled_at from public.earned_time where user_id=auth.uid()) is not null then
    raise exception 'Turning earned time off kept its start';
  end if;
  off_at := (select turned_off_at from public.earned_time where user_id=auth.uid());
  if off_at is null or off_at < first then raise exception 'Turning earned time off was not remembered'; end if;
  -- Saving it while off, with any values from a client, loses nothing.
  perform pg_catalog.pg_sleep(0.01);
  update public.earned_time set focus_minutes=9 where user_id=auth.uid();
  insert into public.earned_time(user_id,enabled,focus_minutes,enabled_at,turned_off_at,kept_start)
    values(auth.uid(),false,7,'2000-01-01','2000-01-01',null)
    on conflict(user_id) do update set enabled=excluded.enabled, focus_minutes=excluded.focus_minutes,
      enabled_at='2000-01-01', turned_off_at='2000-01-01', kept_start='2000-01-01';
  select * into row from public.earned_time where user_id=auth.uid();
  if row.enabled_at is not null or row.turned_off_at is distinct from off_at or row.kept_start is distinct from first then
    raise exception 'Saving earned time while off changed what it remembers';
  end if;
  -- On, off and on again: still the first start.
  for turn in 1..2 loop
    update public.earned_time set enabled=true, enabled_at=now(), turned_off_at=now(), kept_start=now() where user_id=auth.uid();
    select * into row from public.earned_time where user_id=auth.uid();
    if row.enabled_at is distinct from first or row.turned_off_at is not null or row.kept_start is not null then
      raise exception 'Turning earned time on again the same day did not restore its start';
    end if;
    update public.earned_time set enabled=false, kept_start=now() where user_id=auth.uid();
    if (select kept_start from public.earned_time where user_id=auth.uid()) is distinct from first then
      raise exception 'A client set the remembered start';
    end if;
  end loop;
end;
$$;
reset role;
delete from public.earned_time;
set role authenticated;
insert into public.earned_time(user_id,enabled,focus_minutes,enabled_at) values(auth.uid(),true,5,'2000-01-01');
do $$ begin
  if (select enabled_at from public.earned_time where user_id=auth.uid()) < pg_catalog.now() then
    raise exception 'A new row turned on did not start now';
  end if;
end $$;
-- A new row that is off keeps the whole day, which counted without a row.
reset role;
delete from public.earned_time;
set role authenticated;
insert into public.earned_time(user_id,enabled,focus_minutes,turned_off_at,kept_start) values(auth.uid(),false,5,'2000-01-01','2000-01-01');
do $$
declare row public.earned_time;
begin
  select * into row from public.earned_time where user_id=auth.uid();
  if row.enabled_at is not null or row.kept_start is not null or row.turned_off_at < pg_catalog.now() then
    raise exception 'A new row turned off remembered the wrong start';
  end if;
  update public.earned_time set enabled=true where user_id=auth.uid();
  if (select enabled_at from public.earned_time where user_id=auth.uid()) is not null then
    raise exception 'The whole day was not restored';
  end if;
end;
$$;
-- The day is the account's: midnight in its own timezone, or in UTC when that
-- is missing or unreadable. Another account's timezone is never used, also
-- when row level security does not hide it.
reset role;
create temp table day_cases(label text, setting jsonb, zone text);
insert into day_cases values
  ('Asia/Jakarta','{"timezone":"Asia/Jakarta"}','Asia/Jakarta'),
  ('America/New_York','{"timezone":"America/New_York"}','America/New_York'),
  ('no timezone',null,'UTC'),
  ('an unknown timezone','{"timezone":"Nowhere/Land"}','UTC'),
  ('an empty timezone','{"timezone":""}','UTC'),
  ('a timezone that is no text','{"timezone":{"a":1}}','UTC'),
  ('a setting that is no object','[1]','UTC');
delete from public.shared_state;
set local session_replication_role = replica;
insert into public.shared_state(user_id,kind,id,revision,value,updated_by)
  values('22222222-2222-4222-8222-222222222222','setting','timezone',1,'{"timezone":"Asia/Jakarta"}','desktop');
set local session_replication_role = origin;
do $$
declare
  owner constant uuid := '11111111-1111-4111-8111-111111111111';
  start constant timestamptz := '2026-01-02 03:04:05+00';
  c record; midnight timestamptz; result timestamptz; before timestamptz; kept timestamptz; caller text;
begin
  for c in select * from day_cases loop
    delete from public.shared_state where user_id=owner;
    if c.setting is not null then
      perform set_config('session_replication_role','replica',true);
      insert into public.shared_state(user_id,kind,id,revision,value,updated_by) values(owner,'setting','timezone',1,c.setting,'desktop');
      perform set_config('session_replication_role','origin',true);
    end if;
    midnight := pg_catalog.date_trunc('day', pg_catalog.clock_timestamp(), c.zone);
    foreach caller in array array['authenticated','postgres'] loop
      foreach kept in array array[start,null] loop
        -- Past the triggers, to turn it off at a chosen time.
        perform set_config('session_replication_role','replica',true);
        update public.earned_time set enabled=false, enabled_at=null, turned_off_at=midnight, kept_start=kept where user_id=owner;
        perform set_config('session_replication_role','origin',true);
        perform set_config('role',caller,true);
        update public.earned_time set enabled=true where user_id=owner;
        perform set_config('role','none',true);
        result := (select enabled_at from public.earned_time where user_id=owner);
        if result is distinct from kept then raise exception 'Off at midnight and on the same day moved the start with % as %', c.label, caller; end if;
        perform set_config('session_replication_role','replica',true);
        update public.earned_time set enabled=false, enabled_at=null, turned_off_at=midnight-interval '1 millisecond', kept_start=kept where user_id=owner;
        perform set_config('session_replication_role','origin',true);
        perform set_config('role',caller,true);
        before := pg_catalog.clock_timestamp();
        update public.earned_time set enabled=true where user_id=owner;
        perform set_config('role','none',true);
        result := (select enabled_at from public.earned_time where user_id=owner);
        if result is null or result < before then raise exception 'Off before midnight and on after it kept the start with % as %', c.label, caller; end if;
      end loop;
    end loop;
  end loop;
  -- A row turned off before the server remembered it has nothing to restore.
  perform set_config('session_replication_role','replica',true);
  update public.earned_time set enabled=false, enabled_at=null, turned_off_at=null, kept_start=null where user_id=owner;
  perform set_config('session_replication_role','origin',true);
  update public.earned_time set enabled=true where user_id=owner;
  if (select enabled_at from public.earned_time where user_id=owner) is null then
    raise exception 'A row with nothing remembered got the whole day';
  end if;
  if has_function_privilege('anon','public.set_earned_time_enabled_at()','execute')
     or has_function_privilege('authenticated','public.set_earned_time_enabled_at()','execute') then
    raise exception 'A client can run the earned time trigger function';
  end if;
  if (select prosecdef from pg_catalog.pg_proc where oid='public.set_earned_time_enabled_at()'::regprocedure) then
    raise exception 'The earned time trigger function runs as its owner';
  end if;
end;
$$;
set role authenticated;
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select set_config('request.jwt.claims','{"session_id":"22222222-2222-4222-8222-22222222222a"}',false);
do $$ begin
  if exists(select 1 from public.earned_time) then raise exception 'Another account''s earned time was readable'; end if;
end $$;
rollback;
\echo 'Earned time checks passed.'
