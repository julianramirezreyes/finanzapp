-- Reverts 20250101000047_fz_households. Manual use only (never auto-run), after a backup.
-- Drops the household lifecycle RPCs, the internal JSON builder, the select policy and the column grants on
-- finanzapp_households. Data is not touched. After this the client has no access to finanzapp_households (RLS stays on,
-- no policy, no grants: the 027 baseline) and the Go API keeps working (it uses a role that bypasses RLS).

set lock_timeout = '5s';

drop function if exists public.fz_get_my_household();
drop function if exists public.fz_request_household(text);
drop function if exists public.fz_accept_household(uuid);
drop function if exists public.fz_invite_household_member(uuid, text);
drop function if exists public.fz_remove_household_member(uuid, uuid);
drop function if exists public.fz_close_household(uuid);
drop function if exists public.fz_household_json(uuid);

drop policy if exists fz_households_select_party on public.finanzapp_households;
revoke select (id, user_a_id, user_b_id, status, created_at, closed_at) on public.finanzapp_households from authenticated;
