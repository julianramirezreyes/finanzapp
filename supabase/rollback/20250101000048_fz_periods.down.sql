-- Reverts 20250101000048_fz_periods. Manual use only (never auto-run), after a backup.
-- Drops the period RPCs, the internal JSON builder, the select policy and the column grants on finanzapp_periods.
-- Data is not touched. After this the client has no access to finanzapp_periods (RLS stays on, no policy, no grants:
-- the 027 baseline) and the Go API keeps working (it uses a role that bypasses RLS).

set lock_timeout = '5s';

drop function if exists public.fz_list_periods(uuid);
drop function if exists public.fz_create_period(uuid, integer, integer);
drop function if exists public.fz_period_json(public.finanzapp_periods);

drop policy if exists fz_periods_select on public.finanzapp_periods;
revoke select (id, household_id, year, month, start_date, end_date, status, created_at) on public.finanzapp_periods from authenticated;
