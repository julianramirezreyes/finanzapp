-- Reverts 20250101000030_fz_user_provisioning. Manual use only (never auto-run), after a backup.
-- Removes the functions, the policies and the column grants. It does NOT delete the finanzapp_users rows
-- created by fz_ensure_current_user (data, harmless, and the Go API keeps working with them). After this runs,
-- users are provisioned again only by the Go JIT middleware.
-- The migration never created a trigger on auth.users, so there is nothing to drop there. The DROP statements
-- for fz_handle_new_user / fz_backfill_finanzapp_users and the fz_on_auth_user_created trigger are kept
-- (IF EXISTS) only to clean a local database that applied the earlier, unpublished trigger variant.

set lock_timeout = '5s';

drop trigger if exists fz_on_auth_user_created on auth.users;

drop policy if exists fz_users_select_own_or_partner on public.finanzapp_users;
drop policy if exists fz_users_update_own on public.finanzapp_users;

revoke select (id, email, full_name, created_at) on public.finanzapp_users from authenticated;
revoke update (full_name) on public.finanzapp_users from authenticated;

drop function if exists public.fz_shares_household_with(uuid);
drop function if exists public.fz_ensure_current_user();
drop function if exists public.fz_backfill_finanzapp_users();
drop function if exists public.fz_handle_new_user();
