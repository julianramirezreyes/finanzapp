-- Reverts 20250101000041_fz_legacy_search_path. Manual use only (never auto-run), after a backup.
-- Removes the function-level search_path from execute_recurring_payment (metadata only, body untouched).
-- Run the rollback of 042 first: the fz_execute_recurring_payment wrapper needs the pin.

set lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.execute_recurring_payment(uuid)') is not null then
    alter function public.execute_recurring_payment(uuid) reset search_path;
  end if;
end
$$;
