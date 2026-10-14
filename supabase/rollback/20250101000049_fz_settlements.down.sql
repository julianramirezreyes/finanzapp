-- Reverts 20250101000049_fz_settlements. Manual use only (never auto-run), after a backup.
-- Drops the settlement RPCs, the internal helpers, the select policy and the column grants on finanzapp_settlements.
-- Data is not touched: frozen rows and period statuses stay as they are. After this the client has no access to
-- finanzapp_settlements (RLS stays on, no policy, no grants: the 027 baseline) and the Go API keeps working (it uses
-- a role that bypasses RLS and keeps toggling periods and reading the same rows).

set lock_timeout = '5s';

drop function if exists public.fz_toggle_settlement(uuid);
drop function if exists public.fz_get_settlement(uuid);
drop function if exists public.fz_settlement_compute(uuid);
drop function if exists public.fz_settlement_row_json(public.finanzapp_settlements);

drop policy if exists fz_settlements_select on public.finanzapp_settlements;
revoke select (id, period_id, total_income_a, total_income_b, total_household_expenses, proportion_a, proportion_b,
               responsibility_a, responsibility_b, paid_a, paid_b, delta_a, delta_b, debtor_user_id, creditor_user_id,
               amount_due, status, created_at)
  on public.finanzapp_settlements from authenticated;
