-- Reverts 20250101000040_fz_assets. Manual use only (never auto-run), after a backup.
-- Removes the asset RPCs, the SELECT policy and the column grants. Asset rows are data and are NOT touched.
-- After this runs, finanzapp_assets is again reachable only through the Go API (RLS stays enabled by the
-- lockdown migration 027; authenticated has no privilege on the table).

set lock_timeout = '5s';

drop function if exists public.fz_delete_asset(uuid);
drop function if exists public.fz_update_asset(uuid, text, numeric, text, boolean);
drop function if exists public.fz_create_asset(text, numeric, text, boolean);

drop policy if exists fz_assets_select_own on public.finanzapp_assets;

revoke select (id, user_id, name, value, type, is_taxable, created_at, updated_at)
  on public.finanzapp_assets from authenticated;
