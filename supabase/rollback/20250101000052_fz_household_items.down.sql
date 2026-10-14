-- Reverts 20250101000052_fz_household_items. Manual use only (never auto-run), after a backup.
-- Drops the item edit / delete RPCs. Data is not touched. The Go API keeps working (it keeps editing items directly).

set lock_timeout = '5s';

drop function if exists public.fz_update_household_item(uuid, numeric, text, boolean);
drop function if exists public.fz_delete_household_item(uuid);
