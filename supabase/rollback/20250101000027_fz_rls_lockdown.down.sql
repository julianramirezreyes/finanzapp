-- DANGEROUS: reverts the FinanzApp lockdown and re-exposes data to the public anon key.
-- Manual use only (never auto-run), after a backup, e.g. to recover from a lockout.
-- Restores the pre-lockdown state: RLS off and full grants to anon/authenticated on
-- public.finanzapp_* tables; default EXECUTE (PUBLIC) on the 10 FinanzApp functions.

set lock_timeout = '5s';

do $$
declare
  t record;
  fn text;
  fns text[] := array[
    'audit_transaction_changes', 'calculate_tax_status', 'check_household_membership',
    'check_period_household_coherence', 'check_period_locked', 'check_single_active_household',
    'check_transfer_ownership', 'execute_recurring_payment', 'sync_household_snapshot',
    'update_account_balance'
  ];
  p record;
begin
  for t in
    select tablename from pg_tables
     where schemaname = 'public' and tablename like 'finanzapp\_%'
  loop
    execute format('alter table public.%I disable row level security', t.tablename);
    execute format('grant all on table public.%I to anon, authenticated', t.tablename);
  end loop;

  foreach fn in array fns loop
    for p in
      select pr.oid::regprocedure as sig
        from pg_proc pr join pg_namespace n on n.oid = pr.pronamespace
       where n.nspname = 'public' and pr.proname = fn
    loop
      execute format('grant execute on function %s to public, anon, authenticated', p.sig);
    end loop;
  end loop;
end
$$;
