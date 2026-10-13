-- Reverts 20250101000036_fz_budgets. Manual use only (never auto-run), after a backup.
-- Removes the budget RPCs and internal helpers, the SELECT policy and the column grants. Budget rows, their
-- transactions and recurring payments are data and are NOT touched. After this runs, finanzapp_budgets is again
-- reachable only through the Go API (RLS stays enabled by the lockdown migration 027). fz_budget_history (035) keeps
-- working: it is SECURITY DEFINER and does not depend on the policy.

set lock_timeout = '5s';

drop function if exists public.fz_delete_budget(uuid);
drop function if exists public.fz_update_budget(uuid, jsonb);
drop function if exists public.fz_create_budget(jsonb);
drop function if exists public.fz_list_budgets(uuid);
drop function if exists public.fz_budget_payload(jsonb, boolean);
drop function if exists public.fz_budget_to_json(public.finanzapp_budgets, numeric);

drop policy if exists fz_budgets_select on public.finanzapp_budgets;

revoke select (id, user_id, household_id, category, amount, period, type, target_amount, target_date, icon, color,
               is_archived, months, is_recurrent, monthly_quota, display_order, created_at)
  on public.finanzapp_budgets from authenticated;
