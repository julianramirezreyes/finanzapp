-- Reverts 20250101000033_fz_transactions. Manual use only (never auto-run), after a backup.
-- Removes the transaction RPCs, the two internal helpers, the SELECT policy and the column grants. Transactions,
-- periods created by fz_tx_period_for and balances are data and are NOT touched.
-- After this runs, finanzapp_transactions is again reachable only through the Go API (RLS stays enabled by the
-- lockdown migration 027; authenticated has no privilege on the table).

set lock_timeout = '5s';

drop function if exists public.fz_delete_transaction(uuid);
drop function if exists public.fz_update_transaction(uuid, jsonb);
drop function if exists public.fz_create_transaction(jsonb);
drop function if exists public.fz_tx_period_for(uuid, timestamptz);
drop function if exists public.fz_transaction_to_json(public.finanzapp_transactions);

drop policy if exists fz_transactions_select on public.finanzapp_transactions;

revoke select (id, account_id, amount, type, category, description, date, context, household_id, period_id,
               destination_account_id, created_at, exclude_from_balance, paid_with_credit_card,
               credit_card_account_id, is_internal_transfer, vault_card_id, installments, budget_id, pocket_id)
  on public.finanzapp_transactions from authenticated;
