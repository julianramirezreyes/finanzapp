-- Reverts 20250101000046_fz_household_legacy_search_path. Manual use only (never auto-run), after a backup.
-- Removes the function-level search_path from check_single_active_household (metadata only, body untouched).
-- Run the rollback of 047 first: the household RPCs need the pin to raise FZ409 from an empty search_path.

set lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.check_single_active_household()') is not null then
    alter function public.check_single_active_household() reset search_path;
  end if;
end
$$;
