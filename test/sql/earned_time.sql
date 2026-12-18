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
-- turning off clears it, and turning on again moves it forward.
reset role;
delete from public.earned_time;
set role authenticated;
insert into public.earned_time(user_id,enabled,focus_minutes) values(auth.uid(),false,5);
do $$
declare first timestamptz; later timestamptz;
begin
  if (select enabled_at from public.earned_time where user_id=auth.uid()) is not null then
    raise exception 'Earned time turned off has a start';
  end if;
  update public.earned_time set enabled=true where user_id=auth.uid();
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
  perform pg_catalog.pg_sleep(0.01);
  update public.earned_time set enabled=true where user_id=auth.uid();
  later := (select enabled_at from public.earned_time where user_id=auth.uid());
  if later is null or later <= first then raise exception 'Turning earned time on again did not move the start'; end if;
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
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
select set_config('request.jwt.claims','{"session_id":"22222222-2222-4222-8222-22222222222a"}',false);
do $$ begin
  if exists(select 1 from public.earned_time) then raise exception 'Another account''s earned time was readable'; end if;
end $$;
rollback;
\echo 'Earned time checks passed.'
