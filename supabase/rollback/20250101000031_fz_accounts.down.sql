-- Reverts 20250101000031_fz_accounts. Manual use only (never auto-run), after a backup.
-- Removes the account RPCs, the Bogota helpers, the two policies, the column grants and the cutoff_day range
-- constraint. Account rows, balances and Initial Balance transactions are data and are NOT touched.
-- After this runs, finanzapp_accounts is again reachable only through the Go API (RLS stays enabled by the
-- lockdown migration 027; authenticated has no privilege on the table).

set lock_timeout = '5s';

drop function if exists public.fz_account_debt_summary(uuid);
drop function if exists public.fz_reorder_accounts(jsonb);
drop function if exists public.fz_delete_account(uuid);
drop function if exists public.fz_create_account(text, text, text, numeric, boolean);
drop function if exists public.fz_days_until_cutoff(timestamptz, integer);
drop function if exists public.fz_bogota_month_start(timestamptz);

drop policy if exists fz_accounts_update_own on public.finanzapp_accounts;
drop policy if exists fz_accounts_select_own on public.finanzapp_accounts;

revoke select (id, user_id, name, type, balance, currency, include_in_net_worth, created_at, deleted_at,
               display_order, cutoff_day)
  on public.finanzapp_accounts from authenticated;
revoke update (name, type, currency, include_in_net_worth, cutoff_day)
  on public.finanzapp_accounts from authenticated;

alter table public.finanzapp_accounts drop constraint if exists fz_accounts_cutoff_day_range;

-- Restores the six transaction trigger functions to the caller's search_path (their state before 031).
do $$
declare
  v_sig text;
begin
  foreach v_sig in array array[
    'public.update_account_balance()', 'public.audit_transaction_changes()',
    'public.check_period_locked()', 'public.check_transfer_ownership()',
    'public.check_household_membership()', 'public.check_period_household_coherence()'
  ] loop
    if to_regprocedure(v_sig) is not null then
      execute format('alter function %s reset search_path', v_sig);
    end if;
  end loop;
end
$$;
