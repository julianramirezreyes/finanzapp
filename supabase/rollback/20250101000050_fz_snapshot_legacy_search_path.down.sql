-- Reverts 20250101000050_fz_snapshot_legacy_search_path. Manual use only (never auto-run), after a backup.
-- Removes the function-level search_path from sync_household_snapshot (metadata only, body untouched).
-- Run the rollback of 051 first: the snapshot wrapper needs the pin to call the function from an empty search_path.

set lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.sync_household_snapshot(uuid,integer,integer)') is not null then
    alter function public.sync_household_snapshot(uuid, integer, integer) reset search_path;
  end if;
end
$$;
