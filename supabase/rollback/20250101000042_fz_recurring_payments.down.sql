-- Reverts 20250101000042_fz_recurring_payments. Manual use only (never auto-run), after a backup.
-- Removes the recurring payment RPCs and helpers, the SELECT policy and the column grants. Payment rows and the
-- transactions they generated are data and are NOT touched. After this runs, finanzapp_recurring_payments is again
-- reachable only through the Go API (RLS stays enabled by the lockdown migration 027; authenticated has no privilege
-- on the table). Run this BEFORE the rollback of 041.

set lock_timeout = '5s';

drop function if exists public.fz_delete_recurring_payment(uuid);
drop function if exists public.fz_update_recurring_payment(uuid, jsonb);
drop function if exists public.fz_create_recurring_payment(jsonb);
drop function if exists public.fz_execute_recurring_payment(uuid);
drop function if exists public.fz_pending_recurring_payments();
drop function if exists public.fz_recurring_payment_input(jsonb, boolean);
drop function if exists public.fz_recurring_payment_to_json(public.finanzapp_recurring_payments);

drop policy if exists fz_recurring_payments_select_own on public.finanzapp_recurring_payments;

revoke select (id, user_id, account_id, category, description, amount, frequency, start_date, next_execution_date,
               last_executed_at, is_auto_confirm, is_active, created_at, context, household_id, budget_id)
  on public.finanzapp_recurring_payments from authenticated;
