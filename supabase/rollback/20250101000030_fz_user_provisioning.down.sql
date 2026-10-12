-- Reverts 20250101000030_fz_user_provisioning. Manual use only (never auto-run), after a backup.
-- Removes the trigger, the functions, the policies and the column grants. It does NOT delete the
-- finanzapp_users rows created by the trigger/backfill/ensure (data, harmless, and the Go API keeps working
-- with them). After this runs, new signups are provisioned again only by the Go JIT middleware.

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
