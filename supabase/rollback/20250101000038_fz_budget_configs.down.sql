-- Reverts 20250101000038_fz_budget_configs. Manual use only (never auto-run), after a backup.
-- Removes the config RPCs and helper, the SELECT policy and the column grants. Config rows are data and are NOT
-- touched. After this runs, finanzapp_budget_configs is again reachable only through the Go API (RLS stays enabled
-- by the lockdown migration 027).

set lock_timeout = '5s';

drop function if exists public.fz_upsert_budget_config(jsonb);
drop function if exists public.fz_get_budget_config(text, uuid);
drop function if exists public.fz_budget_config_to_json(public.finanzapp_budget_configs);

drop policy if exists fz_budget_configs_select on public.finanzapp_budget_configs;

revoke select (id, household_id, user_id, income_a, income_b, personal_income, pct_expense, pct_savings, pct_investment,
               split_method, custom_split_a, custom_split_b, updated_at)
  on public.finanzapp_budget_configs from authenticated;
