-- Reverts 20250101000035_fz_transaction_lists. Manual use only (never auto-run), after a backup.
-- Removes the three list RPCs. No data is touched.

set lock_timeout = '5s';

drop function if exists public.fz_list_household_transactions(uuid);
drop function if exists public.fz_list_transactions(uuid, timestamptz, timestamptz, uuid, integer);
drop function if exists public.fz_budget_history(uuid, integer);
