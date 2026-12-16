-- Undoing study time removes its period from the account, so every device
-- counts that time again. Only the owner, from a device still in the account.
begin;
create policy owner_delete on public.study_periods for delete to authenticated
  using ((select auth.uid()) = user_id);
create policy active_device_delete on public.study_periods as restrictive
  for delete to authenticated
  using (public.active_device(user_id, device_id));
grant delete on public.study_periods to authenticated;
commit;
