-- Earned time is one row per account, readable and writable only by its owner.
begin;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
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
select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
do $$ begin
  if exists(select 1 from public.earned_time) then raise exception 'Another account''s earned time was readable'; end if;
end $$;
rollback;
\echo 'Earned time checks passed.'
