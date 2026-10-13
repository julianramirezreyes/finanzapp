-- Reverts 20250101000039_fz_vault. Manual use only (never auto-run), after a backup.
-- Removes the vault RPCs, the Bogota cutoff helper, the SELECT policy and the column grants. Vault rows,
-- archived flags and forgiveness transactions are data and are NOT touched. After this runs,
-- finanzapp_account_vault is again reachable only through the Go API (RLS stays enabled by the lockdown
-- migration 027; authenticated has no privilege on the table).

set lock_timeout = '5s';

drop function if exists public.fz_vault_debt_summary(uuid);
drop function if exists public.fz_settle_vault_card(uuid);
drop function if exists public.fz_archive_vault_item(uuid);
drop function if exists public.fz_delete_vault_item(uuid);
drop function if exists public.fz_update_vault_item(uuid, text, text, boolean);
drop function if exists public.fz_create_vault_item(uuid, text, text, boolean);
drop function if exists public.fz_vault_days_until_cutoff(timestamptz, integer[]);

drop policy if exists fz_vault_select_own on public.finanzapp_account_vault;

revoke select (id, account_id, title, data, is_card, card_type, created_at, updated_at, deleted_at)
  on public.finanzapp_account_vault from authenticated;
