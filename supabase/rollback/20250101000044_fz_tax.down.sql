-- Reverts 20250101000044_fz_tax. Manual use only (never auto-run), after a backup.
-- Removes the tax RPCs, the two SELECT policies and the column grants. Settings and threshold rows are data and are
-- NOT touched. After this runs, both tax tables are again reachable only through the Go API (RLS stays enabled by the
-- lockdown migration 027; authenticated has no privilege on them). Run this BEFORE the rollback of 043.

set lock_timeout = '5s';

drop function if exists public.fz_set_user_uvt(integer, numeric);
drop function if exists public.fz_tax_aggregates(integer);

drop policy if exists fz_user_tax_settings_select_own on public.finanzapp_user_tax_settings;
drop policy if exists fz_tax_thresholds_select on public.finanzapp_tax_thresholds;

revoke select (id, user_id, year, uvt_value, created_at, updated_at)
  on public.finanzapp_user_tax_settings from authenticated;
revoke select (year, uvt_value, gross_income_uvt, gross_assets_uvt, cc_consumption_uvt, total_purchases_uvt,
               total_transfers_uvt, created_at)
  on public.finanzapp_tax_thresholds from authenticated;
