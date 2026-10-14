-- Reverts 20250101000043_fz_tax_legacy_search_path. Manual use only (never auto-run), after a backup.
-- Removes the function-level search_path from calculate_tax_status (metadata only, body untouched).
-- Run the rollback of 044 first: the fz_tax_aggregates wrapper needs the pin.

set lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.calculate_tax_status(uuid,integer)') is not null then
    alter function public.calculate_tax_status(uuid, integer) reset search_path;
  end if;
end
$$;
