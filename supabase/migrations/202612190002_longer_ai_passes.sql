-- AI passes can last up to 60 minutes, e.g. background music while working.
begin;

alter table public.ai_passes drop constraint ai_passes_check;
alter table public.ai_passes add constraint ai_passes_check
  check (ended_at > started_at and ended_at <= started_at + interval '60 minutes');

alter table public.unlock_checks drop constraint unlock_checks_pass_minutes_check;
alter table public.unlock_checks add constraint unlock_checks_pass_minutes_check
  check (pass_minutes between 1 and 60);

commit;
