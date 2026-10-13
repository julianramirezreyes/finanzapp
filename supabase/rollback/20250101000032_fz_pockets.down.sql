-- Reverts 20250101000032_fz_pockets. Manual use only (never auto-run), after a backup.
-- Removes the pocket RPCs, the internal json helper, the two policies and the column grants. Pocket rows and
-- balances are data and are NOT touched. After this runs, finanzapp_pockets is again reachable only through the
-- Go API (RLS stays enabled by the lockdown migration 027; authenticated has no privilege on the table).

set lock_timeout = '5s';

drop function if exists public.fz_delete_pocket(uuid);
drop function if exists public.fz_pocket_withdraw(uuid, numeric);
drop function if exists public.fz_pocket_deposit(uuid, numeric);
drop function if exists public.fz_create_pocket(uuid, text, numeric);
drop function if exists public.fz_pocket_to_json(public.finanzapp_pockets);

drop policy if exists fz_pockets_update_own on public.finanzapp_pockets;
drop policy if exists fz_pockets_select_own on public.finanzapp_pockets;

revoke select (id, account_id, name, balance, created_at, updated_at) on public.finanzapp_pockets from authenticated;
revoke update (name) on public.finanzapp_pockets from authenticated;
