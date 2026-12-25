-- The server alone decides when a usage row last changed.
begin;
do $$ begin
  if has_function_privilege('authenticated','public.stamp_usage()','EXECUTE')
     or has_function_privilege('anon','public.stamp_usage()','EXECUTE')
     or has_function_privilege('authenticated','public.preserve_usage_identity()','EXECUTE') then
    raise exception 'A usage trigger function is callable by clients';
  end if;
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
select set_config('request.jwt.claims','{"session_id":"11111111-1111-4111-8111-11111111111a"}',false);
insert into public.devices(user_id,id,label,platform) values(auth.uid(),'phone','Phone','Android');

do $$
declare
  before timestamptz := clock_timestamp();
  start_at timestamptz := now() - interval '1 hour';
  stamped timestamptz;
  last timestamptz;
begin
  insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
    values(auth.uid(),'row','phone','web:example.com',start_at,start_at+interval '1 minute');
  select updated_at into stamped from public.usage_intervals where id='row';
  if stamped < before or stamped > clock_timestamp() then raise exception 'An insert was not stamped by the server'; end if;

  -- The upsert installed versions send: every column but updated_at.
  perform pg_sleep(0.01);
  insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
    values(auth.uid(),'row','phone','web:example.com',start_at,start_at+interval '1 minute')
    on conflict(user_id,id) do update set device_id=excluded.device_id,source=excluded.source,started_at=excluded.started_at,ended_at=excluded.ended_at;
  select updated_at into last from public.usage_intervals where id='row';
  if last <> stamped then raise exception 'An unchanged upload was marked as a change'; end if;

  insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
    values(auth.uid(),'row','phone','web:example.com',start_at,start_at+interval '30 seconds')
    on conflict(user_id,id) do update set ended_at=excluded.ended_at;
  select updated_at into last from public.usage_intervals where id='row' and ended_at=start_at+interval '1 minute';
  if last is distinct from stamped then raise exception 'A shorter upload changed the row or its time'; end if;

  insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at)
    values(auth.uid(),'row','phone','web:example.com',start_at,start_at+interval '2 minutes')
    on conflict(user_id,id) do update set ended_at=excluded.ended_at;
  select updated_at into last from public.usage_intervals where id='row';
  if last <= stamped then raise exception 'A longer upload was not marked as a change'; end if;
  stamped := last;

  update public.usage_intervals set updated_at='2000-01-01' where id='row';
  select updated_at into last from public.usage_intervals where id='row';
  if last <> stamped then raise exception 'A client moved the change time without a change'; end if;
  update public.usage_intervals set updated_at='2100-01-01',ended_at=start_at+interval '3 minutes' where id='row';
  select updated_at into last from public.usage_intervals where id='row';
  if last <= stamped or last > clock_timestamp() then raise exception 'A client chose the time of a change'; end if;
  insert into public.usage_intervals(user_id,id,device_id,source,started_at,ended_at,updated_at)
    values(auth.uid(),'forged','phone','web:example.com',start_at,start_at+interval '1 minute','2100-01-01');
  select updated_at into last from public.usage_intervals where id='forged';
  if last > clock_timestamp() then raise exception 'A client chose the time of an insert'; end if;
end;
$$;
reset role;
rollback;
\echo 'Usage change-time checks passed.'
