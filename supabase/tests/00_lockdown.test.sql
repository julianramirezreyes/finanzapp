-- pgTAP: FinanzApp RLS / privilege lockdown (T0.4).
begin;
select plan(7);

-- 1. every finanzapp_* table has RLS enabled (catalog guard; also protects future tables)
select is(
  (select count(*)::int from pg_class c
     join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r'
      and c.relname like 'finanzapp\_%' and not c.relrowsecurity),
  0, 'every public.finanzapp_* table has RLS enabled');

select cmp_ok(
  (select count(*)::int from pg_tables where schemaname = 'public' and tablename like 'finanzapp\_%'),
  '>=', 18, 'at least 18 finanzapp_* tables exist (guard is not vacuous)');

-- 2. anon / authenticated have no table privileges on finanzapp_*
select is(
  (select count(*)::int from information_schema.role_table_grants
    where table_schema = 'public' and table_name like 'finanzapp\_%'
      and grantee in ('anon', 'authenticated')),
  0, 'anon/authenticated have no grants on finanzapp_* tables');

-- 3. the 10 functions are not executable by anon/authenticated/public
select is(
  (select count(*)::int from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('audit_transaction_changes','calculate_tax_status','check_household_membership',
        'check_period_household_coherence','check_period_locked','check_single_active_household',
        'check_transfer_ownership','execute_recurring_payment','sync_household_snapshot','update_account_balance')
      and (has_function_privilege('anon', p.oid, 'execute')
        or has_function_privilege('authenticated', p.oid, 'execute'))),
  0, 'the 10 FinanzApp functions are not executable by anon/authenticated');

select is(
  (select count(*)::int from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
     cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
    where n.nspname = 'public'
      and p.proname in ('audit_transaction_changes','calculate_tax_status','check_household_membership',
        'check_period_household_coherence','check_period_locked','check_single_active_household',
        'check_transfer_ownership','execute_recurring_payment','sync_household_snapshot','update_account_balance')
      and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'the 10 FinanzApp functions have no PUBLIC execute');

select cmp_ok(
  (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('audit_transaction_changes','calculate_tax_status','check_household_membership',
        'check_period_household_coherence','check_period_locked','check_single_active_household',
        'check_transfer_ownership','execute_recurring_payment','sync_household_snapshot','update_account_balance')),
  '>=', 10, 'all 10 named functions exist locally');

-- 4. scope guard: the migration must not touch non-FinanzApp objects
select is(
  (select count(*)::int from pg_tables t
    where t.schemaname = 'public' and t.tablename not like 'finanzapp\_%'
      and t.tablename in (select c.relname from pg_class c where c.relrowsecurity)),
  0, 'non-finanzapp tables were not given RLS by the lockdown');

select * from finish();
rollback;
