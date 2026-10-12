-- Reverts 20250101000029_fz_authz_helpers. Manual use only (never auto-run), after a backup.
-- Run AFTER dropping any policy/RPC that depends on these helpers (later fz_* migrations'
-- down files), otherwise DROP FUNCTION fails on dependents (intentionally no CASCADE).

set lock_timeout = '5s';

drop function if exists public.fz_is_active_member(uuid);
drop function if exists public.fz_is_household_party(uuid);
drop function if exists public.fz_owns_account(uuid);
drop function if exists public.fz_owns_vault_item(uuid);
