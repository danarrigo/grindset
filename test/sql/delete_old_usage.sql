-- Usage that ended more than 30 days ago is deleted, and nothing else is.
do $$ begin
  if has_function_privilege('anon','public.delete_old_usage()','EXECUTE')
     or has_function_privilege('authenticated','public.delete_old_usage()','EXECUTE') then
    raise exception 'Clients can run the deletion of old usage';
  end if;
  if has_table_privilege('anon','public.usage_intervals','DELETE')
     or has_table_privilege('authenticated','public.usage_intervals','DELETE') then
    raise exception 'Clients can delete usage';
  end if;
end $$;
begin;
insert into public.devices(user_id,id,label,platform,session_id) values
  ('11111111-1111-4111-8111-111111111111','pc','PC','Windows','11111111-1111-4111-8111-11111111111a'),
  ('22222222-2222-4222-8222-222222222222','phone','Phone','Android','22222222-2222-4222-8222-22222222222a');
insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at) values
  ('11111111-1111-4111-8111-111111111111','outside','pc','web:example.com',now()-interval '30 days 1 hour',now()-interval '30 days 1 second'),
  ('11111111-1111-4111-8111-111111111111','exactly','pc','web:example.com',now()-interval '30 days 1 hour',now()-interval '30 days'),
  ('11111111-1111-4111-8111-111111111111','inside','pc','web:example.com',now()-interval '30 days 1 hour',now()-interval '30 days'+interval '1 second'),
  ('11111111-1111-4111-8111-111111111111','today','pc','web:example.com',now()-interval '1 hour',now()),
  ('22222222-2222-4222-8222-222222222222','ancient','phone','web:example.com',now()-interval '400 days',now()-interval '399 days'),
  ('22222222-2222-4222-8222-222222222222','yesterday','phone','web:example.com',now()-interval '1 day',now()-interval '23 hours');
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',true);
insert into public.shared_state(user_id,kind,id,revision,value,updated_by) values
  ('11111111-1111-4111-8111-111111111111','session','old',1,jsonb_build_object('id','old','phase','focus','started_at',now()-interval '60 days','ended_at',now()-interval '59 days','label','Old'),'pc');
insert into public.study_periods(user_id,id,device_id,source,started_at,ended_at) values
  ('11111111-1111-4111-8111-111111111111','old','pc','web:example.com',now()-interval '60 days',now()-interval '60 days'+interval '10 minutes');

create temporary table counts(name text primary key, rows bigint) on commit drop;
create function pg_temp.count_rows() returns table(name text, rows bigint) language plpgsql as $$
declare t record;
begin
  for t in select c.oid::regclass::text as name from pg_class c
    where c.relkind='r' and c.relnamespace in ('public'::regnamespace,'auth'::regnamespace)
      and c.oid<>'public.usage_intervals'::regclass loop
    return query execute format('select %L::text, count(*) from %s', t.name, t.name);
  end loop;
end $$;
insert into counts select * from pg_temp.count_rows();

set local role authenticated;
do $$
declare denied boolean := false;
begin
  begin perform public.delete_old_usage(); exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A signed-in client ran the deletion'; end if;
  denied := false;
  begin delete from public.usage_intervals where id='outside'; exception when insufficient_privilege then denied := true; end;
  if not denied then raise exception 'A signed-in client deleted usage'; end if;
end $$;
reset role;

do $$ begin
  if public.delete_old_usage()<>2 then raise exception 'The wrong number of rows was deleted'; end if;
  if (select array_agg(id order by id) from public.usage_intervals)<>array['exactly','inside','today','yesterday'] then
    raise exception 'The wrong usage was deleted: % is left', (select array_agg(id order by id) from public.usage_intervals);
  end if;
  if public.delete_old_usage()<>0 or (select count(*) from public.usage_intervals)<>4 then
    raise exception 'A second run deleted more';
  end if;
  if (select count(*) from counts)<5 or exists(
    select 1 from counts full join pg_temp.count_rows() after using(name) where counts.rows is distinct from after.rows
  ) then raise exception 'Another table changed'; end if;
end $$;
rollback;
\echo 'Old usage deletion checks passed.'
