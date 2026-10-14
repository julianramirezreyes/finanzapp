-- Reverts 20250101000051_fz_snapshots. Manual use only (never auto-run), after a backup.
-- Drops the snapshot RPCs, the internal helpers, the select policies and the column grants on
-- finanzapp_household_snapshots and finanzapp_household_items. Data is not touched. After this the client has no
-- access to those tables (RLS stays on, no policy, no grants: the 027 baseline) and the Go API keeps working (it uses
-- a role that bypasses RLS and keeps calling sync_household_snapshot). Run the rollback of 052 first if it was applied.

set lock_timeout = '5s';

drop function if exists public.fz_sync_household_snapshot(uuid, integer, integer);
drop function if exists public.fz_clear_household_snapshot(uuid, integer, integer);
drop function if exists public.fz_get_household_snapshot(uuid, integer, integer);
drop function if exists public.fz_snapshot_assert_open(uuid, integer, integer);
drop function if exists public.fz_household_snapshot_json(public.finanzapp_household_snapshots);

drop policy if exists fz_household_items_select on public.finanzapp_household_items;
drop policy if exists fz_household_snapshots_select on public.finanzapp_household_snapshots;
revoke select (id, household_id, year, month, status, total_income_a, total_income_b, total_expenses, balance,
               created_at, updated_at)
  on public.finanzapp_household_snapshots from authenticated;
revoke select (id, snapshot_id, original_transaction_id, user_id, amount, type, description, category, date,
               is_excluded, created_at)
  on public.finanzapp_household_items from authenticated;
