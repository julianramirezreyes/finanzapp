-- FinanzApp production lockdown (Phase 0a/0b), captured as an idempotent migration.
-- Already applied BY HAND in production on 2026-10-12: do NOT `db push` it there;
-- mark it applied with `supabase migration repair --status applied 20250101000027` (T0.8).
-- Scope: public.finanzapp_* tables and 10 named FinanzApp functions only.
-- Never touches mercapp_* / planning_web_* objects (project shared with other apps).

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
  -- Tables: dynamic, so prod's extra finanzapp_schema_migrations is covered too.
  for t in
    select tablename from pg_tables
     where schemaname = 'public' and tablename like 'finanzapp\_%'
  loop
    execute format('alter table public.%I enable row level security', t.tablename);
    execute format('revoke all on table public.%I from anon, authenticated', t.tablename);
  end loop;

  -- Functions: by name via pg_proc (all overloads); silently skip any that are absent.
  foreach fn in array fns loop
    for p in
      select pr.oid::regprocedure as sig
        from pg_proc pr join pg_namespace n on n.oid = pr.pronamespace
       where n.nspname = 'public' and pr.proname = fn
    loop
      execute format('revoke execute on function %s from public, anon, authenticated', p.sig);
    end loop;
  end loop;
end
$$;
