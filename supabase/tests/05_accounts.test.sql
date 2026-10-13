-- pgTAP: accounts access and RPCs (C2.a part 1; spec RLS-2, RLS-5, RPC-13, RPC-14, SDA-6, SDA-7).
-- Covers: policies and column grants on finanzapp_accounts, fz_create_account (credit vs non-credit, initial
-- balance transaction, atomic rollback), fz_delete_account, fz_reorder_accounts, fz_account_debt_summary
-- (America/Bogota month window and cutoff days), the two pure Bogota helpers, cross-user isolation, anon denial
-- and the SECURITY DEFINER catalog discipline.
-- Decision (documented in the migration): no household partner access to accounts. The Go account endpoints are
-- strictly user_id scoped and the design (D5) states a partner never sees accounts.
begin;
select plan(102);

-- Fixed users: A (...5a1), B (...5b1, active household partner of A), C (...5c1, unrelated).
insert into public.finanzapp_users (id, email, full_name) values
  ('00000000-0000-0000-0000-0000000005a1', 'fz-acc-a@example.test', 'Account A'),
  ('00000000-0000-0000-0000-0000000005b1', 'fz-acc-b@example.test', 'Account B'),
  ('00000000-0000-0000-0000-0000000005c1', 'fz-acc-c@example.test', 'Account C');
insert into public.finanzapp_households (user_a_id, user_b_id, status) values
  ('00000000-0000-0000-0000-0000000005a1', '00000000-0000-0000-0000-0000000005b1', 'active');

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_accounts'),
  2, 'finanzapp_accounts has exactly two policies (select own, update own)');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_accounts'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['balance', 'created_at', 'currency', 'cutoff_day', 'deleted_at', 'display_order', 'id',
        'include_in_net_worth', 'name', 'type', 'user_id'],
  'authenticated has column-level SELECT on the account columns');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_accounts'
              and grantee = 'authenticated' and privilege_type = 'UPDATE'),
  array['currency', 'cutoff_day', 'include_in_net_worth', 'name', 'type'],
  'authenticated has column-level UPDATE on the editable columns only (no balance, order, owner, deleted_at)');

select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_accounts', 'insert')
          and not has_table_privilege('authenticated', 'public.finanzapp_accounts', 'delete'),
  'authenticated has no INSERT and no DELETE on finanzapp_accounts (RPC only)');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_accounts', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_accounts', 'delete'),
  'anon has no privilege on finanzapp_accounts');

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_accounts'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_accounts for anon, authenticated or PUBLIC');

select is((select count(*)::int from pg_constraint
            where conrelid = 'public.finanzapp_accounts'::regclass and conname = 'fz_accounts_cutoff_day_range'),
  1, 'cutoff_day range constraint exists');

-- SECURITY DEFINER discipline for every account RPC.
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_account', 'fz_delete_account', 'fz_reorder_accounts',
                                'fz_account_debt_summary')
              and p.prosecdef and p.proconfig @> array['search_path=""']),
  4, 'the four account RPCs are SECURITY DEFINER with search_path pinned to empty');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_account', 'fz_delete_account', 'fz_reorder_accounts',
                                'fz_account_debt_summary', 'fz_days_until_cutoff', 'fz_bogota_month_start')
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  6, 'account RPCs and Bogota helpers are executable by authenticated and not by anon');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_create_account', 'fz_delete_account', 'fz_reorder_accounts',
                                'fz_account_debt_summary', 'fz_days_until_cutoff', 'fz_bogota_month_start')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'account RPCs and helpers have no PUBLIC execute');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_account', 'fz_delete_account', 'fz_reorder_accounts',
                                'fz_account_debt_summary')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no account RPC takes a caller identity parameter (identity only from auth.uid())');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('update_account_balance', 'audit_transaction_changes', 'check_period_locked',
                                'check_transfer_ownership', 'check_household_membership',
                                'check_period_household_coherence')
              and p.proconfig @> array['search_path=public, pg_temp']),
  6, 'the six transaction trigger functions pin search_path so they work when fired from fz_* RPCs');

-- ---------------------------------------------------------------------------------------------
-- Pure Bogota helpers (deterministic fixed instants, RPC-14).
-- ---------------------------------------------------------------------------------------------
select is(public.fz_bogota_month_start('2026-06-01 04:30:00+00'), '2026-05-01 05:00:00+00'::timestamptz,
  'month start: 2026-06-01 04:30 UTC is still May in Bogota');
select is(public.fz_bogota_month_start('2026-06-01 05:00:00+00'), '2026-06-01 05:00:00+00'::timestamptz,
  'month start: 2026-06-01 05:00 UTC is exactly June 00:00 Bogota');
select is(public.fz_bogota_month_start('2026-03-01 02:00:00+00'), '2026-02-01 05:00:00+00'::timestamptz,
  'month start: 2026-03-01 02:00 UTC counts in February (spec SDA-7)');
select is(public.fz_bogota_month_start('2026-01-01 04:59:59+00'), '2025-12-01 05:00:00+00'::timestamptz,
  'month start: year boundary Dec 31 23:59:59 Bogota is December of the previous year');

-- Go TestDaysUntilCutoff cases.
select is(public.fz_days_until_cutoff('2026-06-03 12:00:00+00', 5), 2, 'cutoff: before cutoff, same month');
select is(public.fz_days_until_cutoff('2026-06-20 12:00:00+00', 5), 15, 'cutoff: after cutoff rolls to next month');
select is(public.fz_days_until_cutoff('2026-01-31 12:00:00+00', 15), 15, 'cutoff: last day of a 31-day month');
select is(public.fz_days_until_cutoff('2026-02-28 12:00:00+00', 10), 10, 'cutoff: february length is respected');
select is(public.fz_days_until_cutoff('2026-02-01 04:30:00+00', 15), 15,
  'cutoff: Bogota month boundary uses the Bogota calendar (UTC would give 14)');
select is(public.fz_days_until_cutoff('2026-06-05 12:00:00+00', 5), 30, 'cutoff: on the cutoff day itself counts to next month');

-- ---------------------------------------------------------------------------------------------
-- Test helpers (SECURITY INVOKER, rolled back with the test).
-- ---------------------------------------------------------------------------------------------
create function public.fz_test_rows(p_sql text) returns integer
language plpgsql as $$
declare n integer;
begin
  execute p_sql;
  get diagnostics n = row_count;
  return n;
end $$;
grant execute on function public.fz_test_rows(text) to authenticated;

-- ---------------------------------------------------------------------------------------------
-- fz_create_account as A.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000005a1","role":"authenticated"}', true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'cash', public.fz_create_account('Caja', 'cash', 'COP', 500, true);
select is((select (v ->> 'balance')::numeric from fz_res where k = 'cash'), 500::numeric,
  'non-credit account with initial balance 500 ends at balance 500');
select is((select (v ->> 'display_order')::int from fz_res where k = 'cash'), 1, 'first account gets display_order 1');
select is((select v ->> 'user_id' from fz_res where k = 'cash'), '00000000-0000-0000-0000-0000000005a1',
  'the owner is the caller, never a parameter');
select is((select v ->> 'name' || '/' || (v ->> 'type') || '/' || (v ->> 'currency') from fz_res where k = 'cash'),
  'Caja/cash/COP', 'the returned json carries name, type and currency');

reset role;
select is((select count(*)::int from public.finanzapp_transactions t
            where t.account_id = (select (v ->> 'id')::uuid from fz_res where k = 'cash')
              and t.type = 'income' and t.category = 'Initial Balance' and t.description = 'Initial Balance'
              and t.amount = 500 and t.context = 'personal'),
  1, 'non-credit initial balance creates exactly one Initial Balance income transaction');
set local role authenticated;

insert into fz_res select 'credit', public.fz_create_account('Visa', 'credit', 'COP', 500, true);
select is((select (v ->> 'balance')::numeric from fz_res where k = 'credit'), -500::numeric,
  'credit account initial balance is stored as debt (negative balance)');
select is((select (v ->> 'display_order')::int from fz_res where k = 'credit'), 2, 'second account gets display_order 2');

reset role;
select is((select count(*)::int from public.finanzapp_transactions
            where account_id = (select (v ->> 'id')::uuid from fz_res where k = 'credit')),
  0, 'credit account creates no transaction');
set local role authenticated;

insert into fz_res select 'credit0', public.fz_create_account('Visa0', 'credit', 'COP', 0, true);
insert into fz_res select 'cash0', public.fz_create_account('Caja0', 'savings', 'COP', 0, false);
select is((select (v ->> 'balance')::numeric from fz_res where k = 'credit0'), 0::numeric,
  'credit account with zero initial balance has no debt');
select is((select (v ->> 'include_in_net_worth')::boolean from fz_res where k = 'cash0'), false,
  'include_in_net_worth is honored');
select is((select (v ->> 'display_order')::int from fz_res where k = 'cash0'), 4, 'fourth account gets display_order 4');

reset role;
select is((select count(*)::int from public.finanzapp_transactions
            where account_id in (select (v ->> 'id')::uuid from fz_res where k in ('credit0', 'cash0'))),
  0, 'zero initial balance creates no transaction for credit or non-credit');
set local role authenticated;

insert into fz_res select 'creditneg', public.fz_create_account('VisaNeg', 'credit', 'COP', -200, true);
select is((select (v ->> 'balance')::numeric from fz_res where k = 'creditneg'), 200::numeric,
  'Go parity: a negative credit initial balance is stored as positive balance (-(-200))');

-- Validation (FZ400) leaves no account behind.
select throws_ok($$ select public.fz_create_account('Rara', 'banana', 'COP', 0, true) $$, 'FZ400', null,
  'unknown account type is rejected with FZ400');
select throws_ok($$ select public.fz_create_account('Neg', 'cash', 'COP', -100, true) $$, 'FZ400', null,
  'negative initial balance on a non-credit account is rejected with FZ400');
select throws_ok($$ select public.fz_create_account(null, 'cash', 'COP', 0, true) $$, 'FZ400', null,
  'a null name is rejected with FZ400');
select is((select count(*)::int from public.finanzapp_accounts), 5, 'rejected creations leave no account behind (A has 5)');

-- Atomic rollback: the account row is inserted first, the initial-balance transaction overflows numeric(15,2).
select throws_ok($$ select public.fz_create_account('Overflow', 'cash', 'COP', 100000000000000, true) $$,
  '22003', null, 'a failing second statement raises the numeric overflow');
select is((select count(*)::int from public.finanzapp_accounts), 5,
  'atomic rollback: the account inserted before the failing transaction is rolled back');

-- display_order is MAX(active)+1: a soft-deleted account does not hold a slot.
select lives_ok(format($$ select public.fz_delete_account(%L) $$, (select v ->> 'id' from fz_res where k = 'creditneg')),
  'A soft-deletes their own account (the one holding the highest display_order 5)');
insert into fz_res select 'after_delete', public.fz_create_account('Despues', 'cash', 'COP', 0, true);
select is((select (v ->> 'display_order')::int from fz_res where k = 'after_delete'), 5,
  'display_order is MAX over ACTIVE accounts + 1: the deleted account (5) does not hold its slot (4+1)');

-- ---------------------------------------------------------------------------------------------
-- fz_delete_account.
-- ---------------------------------------------------------------------------------------------
select throws_ok(format($$ select public.fz_delete_account(%L) $$, (select v ->> 'id' from fz_res where k = 'creditneg')),
  'FZ404', null, 'deleting an already deleted account raises FZ404');
select throws_ok($$ select public.fz_delete_account('00000000-0000-0000-0000-00000000dead') $$, 'FZ404', null,
  'deleting a nonexistent account raises FZ404');

reset role;
select is((select deleted_at is not null from public.finanzapp_accounts
            where id = (select (v ->> 'id')::uuid from fz_res where k = 'creditneg')),
  true, 'soft delete sets deleted_at and keeps the row');
select is((select count(*)::int from public.finanzapp_accounts
            where id = (select (v ->> 'id')::uuid from fz_res where k = 'creditneg')),
  1, 'the row is not physically deleted');

-- B fixtures (superuser) for isolation.
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  ('00000000-0000-0000-0000-0000000005b2', '00000000-0000-0000-0000-0000000005b1', 'B Cash', 'cash', 70, 1);

-- ---------------------------------------------------------------------------------------------
-- Cross-user isolation (RLS-2) as A.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;

select is((select count(*)::int from public.finanzapp_accounts where user_id <> '00000000-0000-0000-0000-0000000005a1'),
  0, 'A never sees accounts of another user (including the active household partner)');
select is((select count(*)::int from public.finanzapp_accounts where id = '00000000-0000-0000-0000-0000000005b2'),
  0, 'A cannot read B account by id');

select throws_ok($$ select public.fz_delete_account('00000000-0000-0000-0000-0000000005b2') $$, 'FZ404', null,
  'A cannot delete B account (FZ404, same as missing)');
select throws_ok($$ select public.fz_account_debt_summary('00000000-0000-0000-0000-0000000005b2') $$, 'FZ404', null,
  'A cannot read the debt summary of B account (FZ404)');

select throws_ok($$ insert into public.finanzapp_accounts (user_id, name, type)
                     values ('00000000-0000-0000-0000-0000000005a1', 'Direct', 'cash') $$,
  '42501', null, 'A cannot insert accounts directly');
select throws_ok($$ delete from public.finanzapp_accounts where user_id = '00000000-0000-0000-0000-0000000005a1' $$,
  '42501', null, 'A cannot delete accounts directly');
select throws_ok($$ update public.finanzapp_accounts set balance = 999999 where user_id = '00000000-0000-0000-0000-0000000005a1' $$,
  '42501', null, 'A cannot edit the balance directly');
select throws_ok($$ update public.finanzapp_accounts set user_id = '00000000-0000-0000-0000-0000000005b1'
                     where user_id = '00000000-0000-0000-0000-0000000005a1' $$,
  '42501', null, 'A cannot reassign ownership (no column grant)');
select throws_ok($$ update public.finanzapp_accounts set display_order = 99 where user_id = '00000000-0000-0000-0000-0000000005a1' $$,
  '42501', null, 'A cannot edit display_order directly (use fz_reorder_accounts)');
select throws_ok($$ update public.finanzapp_accounts set deleted_at = null where user_id = '00000000-0000-0000-0000-0000000005a1' $$,
  '42501', null, 'A cannot un-delete or soft-delete through a direct update');

select is(public.fz_test_rows($$ update public.finanzapp_accounts set name = 'Renombrada'
                                  where id = (select id from public.finanzapp_accounts where name = 'Caja') $$),
  1, 'A edits the name of their own account');
select is(public.fz_test_rows($$ update public.finanzapp_accounts set name = 'Hacked'
                                  where id = '00000000-0000-0000-0000-0000000005b2' $$),
  0, 'A updating B account affects 0 rows (RLS)');
select is(public.fz_test_rows($$ update public.finanzapp_accounts set name = 'Zombie'
                                  where id = (select (v ->> 'id')::uuid from fz_res where k = 'creditneg') $$),
  0, 'a soft-deleted account cannot be edited (parity with deleted_at IS NULL)');
select is(public.fz_test_rows($$ update public.finanzapp_accounts set type = 'investment', currency = 'USD',
                                        include_in_net_worth = false, cutoff_day = 15
                                  where id = (select id from public.finanzapp_accounts where name = 'Renombrada') $$),
  1, 'A edits type, currency, include_in_net_worth and cutoff_day of their own account');
select throws_ok($$ update public.finanzapp_accounts set cutoff_day = 32
                     where id = (select id from public.finanzapp_accounts where name = 'Renombrada') $$,
  '23514', null, 'cutoff_day 32 is rejected');
select throws_ok($$ update public.finanzapp_accounts set cutoff_day = 0
                     where id = (select id from public.finanzapp_accounts where name = 'Renombrada') $$,
  '23514', null, 'cutoff_day 0 is rejected');
select is(public.fz_test_rows($$ update public.finanzapp_accounts set cutoff_day = null
                                  where id = (select id from public.finanzapp_accounts where name = 'Renombrada') $$),
  1, 'cutoff_day can be cleared');
select throws_ok($$ update public.finanzapp_accounts set type = 'banana'
                     where id = (select id from public.finanzapp_accounts where name = 'Renombrada') $$,
  '23514', null, 'an invalid type is rejected by the existing check constraint');

-- ---------------------------------------------------------------------------------------------
-- fz_reorder_accounts as A (active: Renombrada, Visa, Visa0, Caja0, Despues).
-- ---------------------------------------------------------------------------------------------
create temp table fz_ids as
  select name, id from public.finanzapp_accounts where deleted_at is null;
grant select on fz_ids to authenticated;

select lives_ok(format($$ select public.fz_reorder_accounts(%L::jsonb) $$,
    (select jsonb_build_array(
        jsonb_build_object('id', (select id from fz_ids where name = 'Despues'), 'order', 0),
        jsonb_build_object('id', (select id from fz_ids where name = 'Renombrada'), 'order', 1),
        jsonb_build_object('id', (select id from fz_ids where name = 'Visa'), 'order', 2),
        jsonb_build_object('id', '00000000-0000-0000-0000-0000000005b2', 'order', 7),
        jsonb_build_object('id', (select id from fz_ids where name = 'Visa0'), 'order', 3),
        jsonb_build_object('id', (select id from fz_ids where name = 'Caja0'), 'order', 4,
                           'expected_order', 999))::text)),
  'A reorders their accounts (foreign id and stale expected_order are ignored like Go)');
select is((select array_agg(name order by display_order)
             from public.finanzapp_accounts where deleted_at is null),
  array['Despues', 'Renombrada', 'Visa', 'Visa0', 'Caja0'],
  'display_order persists in the requested order');

reset role;
select is((select display_order from public.finanzapp_accounts where id = '00000000-0000-0000-0000-0000000005b2'),
  1, 'the foreign account in the batch is untouched (no write, no leak)');
set local role authenticated;

-- Invalid payload: nothing changes (validated before any write).
select throws_ok(format($$ select public.fz_reorder_accounts(%L::jsonb) $$,
    (select jsonb_build_array(
        jsonb_build_object('id', (select id from fz_ids where name = 'Visa'), 'order', 0),
        jsonb_build_object('id', 'not-a-uuid', 'order', 1))::text)),
  'FZ400', null, 'a malformed item raises FZ400');
select throws_ok(format($$ select public.fz_reorder_accounts(%L::jsonb) $$,
    (select jsonb_build_array(
        jsonb_build_object('id', (select id from fz_ids where name = 'Visa'), 'order', 0),
        jsonb_build_object('id', (select id from fz_ids where name = 'Visa0')))::text)),
  'FZ400', null, 'an item without order raises FZ400');
select throws_ok($$ select public.fz_reorder_accounts('{"id":"x"}'::jsonb) $$, 'FZ400', null,
  'a non-array payload raises FZ400');
select throws_ok(format($$ select public.fz_reorder_accounts(%L::jsonb) $$,
    (select jsonb_build_array(
        jsonb_build_object('id', (select id from fz_ids where name = 'Visa'), 'order', 0),
        jsonb_build_object('id', (select id from fz_ids where name = 'Visa0'), 'order', 99999999999))::text)),
  'FZ400', null, 'an out-of-range order raises FZ400 (validated before any write)');
select is((select array_agg(name order by display_order)
             from public.finanzapp_accounts where deleted_at is null),
  array['Despues', 'Renombrada', 'Visa', 'Visa0', 'Caja0'],
  'rejected batches persist nothing (validated before any write)');
select lives_ok($$ select public.fz_reorder_accounts('[]'::jsonb) $$, 'an empty batch is a no-op (Go parity)');

-- ---------------------------------------------------------------------------------------------
-- fz_account_debt_summary (Bogota month window), as superuser fixtures then A.
-- ---------------------------------------------------------------------------------------------
reset role;
create temp table fz_debt as
  select (select id from public.finanzapp_accounts where name = 'Visa' and user_id = '00000000-0000-0000-0000-0000000005a1') as card,
         (select id from public.finanzapp_accounts where name = 'Despues' and user_id = '00000000-0000-0000-0000-0000000005a1') as cash,
         public.fz_bogota_month_start(now()) as month_start;
grant select on fz_debt to authenticated;
update public.finanzapp_accounts set cutoff_day = 15 where id = (select card from fz_debt);

insert into public.finanzapp_transactions (account_id, credit_card_account_id, amount, type, category, description, date, exclude_from_balance)
select cash, card, v.amount, v.type, 'Compra', 'tx', v.d, false
  from fz_debt, (values
    (100::numeric, 'expense', (select month_start + interval '6 hours' from fz_debt)),
    (999::numeric, 'expense', (select month_start - interval '30 minutes' from fz_debt)),
    (7::numeric,   'expense', (select month_start from fz_debt)),
    (11::numeric,  'expense', (select now() + interval '40 days')),
    (13::numeric,  'income',  (select month_start + interval '1 day' from fz_debt))
  ) as v(amount, type, d);

set local role authenticated;
create temp table fz_sum as select public.fz_account_debt_summary((select card from fz_debt)) as j;
grant select on fz_sum to authenticated;

select is((select (j ->> 'total_debt')::numeric from fz_sum), 1117::numeric,
  'total debt sums every expense on the card (100+999+7+11), income excluded');
select is((select (j ->> 'month_debt')::numeric from fz_sum), 118::numeric,
  'month debt counts from the Bogota month start inclusive: 23:30-Bogota boundary row excluded (100+7+11)');
select is((select (j ->> 'days_until_cutoff')::int from fz_sum), public.fz_days_until_cutoff(now(), 15),
  'days until cutoff uses the stored cutoff day and the Bogota calendar');
select is((select (j ->> 'cutoff_day')::int from fz_sum), 0, 'Go parity: the cutoff_day field of the summary is always 0');

select throws_ok(format($$ select public.fz_account_debt_summary(%L) $$, (select cash from fz_debt)),
  'FZ400', null, 'a non-credit account has no debt summary (FZ400)');
select throws_ok($$ select public.fz_account_debt_summary(null) $$, 'FZ404', null, 'null account id raises FZ404');
select throws_ok(format($$ select public.fz_account_debt_summary(%L) $$,
    (select (v ->> 'id') from fz_res where k = 'creditneg')),
  'FZ404', null, 'a soft-deleted account has no debt summary (FZ404)');

reset role;
update public.finanzapp_accounts set cutoff_day = null where id = (select card from fz_debt);
set local role authenticated;
select is((public.fz_account_debt_summary((select card from fz_debt)) ->> 'days_until_cutoff')::int, 0,
  'without a cutoff day the days until cutoff is 0');

-- ---------------------------------------------------------------------------------------------
-- B sees only B; partner and outsiders see nothing of A.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000005b1","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_accounts), 1, 'B sees only their own account');
select is((select name from public.finanzapp_accounts), 'B Cash', 'B sees B Cash and nothing of A');
select throws_ok(format($$ select public.fz_delete_account(%L) $$, (select card from fz_debt)), 'FZ404', null,
  'B cannot delete A account');
select is(public.fz_test_rows(format($$ update public.finanzapp_accounts set name = 'Hacked' where id = %L $$,
    (select card from fz_debt))), 0, 'B cannot rename A account (0 rows)');
select lives_ok(format($$ select public.fz_reorder_accounts(%L::jsonb) $$,
    jsonb_build_array(jsonb_build_object('id', (select card from fz_debt), 'order', 42))::text),
  'B reorder batch with A account id does not fail');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000005c1","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_accounts), 0, 'an unrelated user sees no accounts');

reset role;
select is((select display_order from public.finanzapp_accounts where id = (select card from fz_debt)), 2,
  'A account order was not changed by B reorder');
select is((select name from public.finanzapp_accounts where id = (select card from fz_debt)), 'Visa',
  'A account name was not changed by B');
select is((select deleted_at is null from public.finanzapp_accounts where id = (select card from fz_debt)), true,
  'A account was not deleted by B');

-- ---------------------------------------------------------------------------------------------
-- No session and anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_create_account('X', 'cash', 'COP', 0, true) $$, 'FZ401', null,
  'create without a session raises FZ401');
select throws_ok($$ select public.fz_delete_account('00000000-0000-0000-0000-0000000005b2') $$, 'FZ401', null,
  'delete without a session raises FZ401');
select throws_ok($$ select public.fz_reorder_accounts('[]'::jsonb) $$, 'FZ401', null,
  'reorder without a session raises FZ401');
select throws_ok($$ select public.fz_account_debt_summary('00000000-0000-0000-0000-0000000005b2') $$, 'FZ401', null,
  'debt summary without a session raises FZ401');

reset role;
set local role anon;
select throws_ok($$ select public.fz_create_account('X', 'cash', 'COP', 0, true) $$, '42501', null, 'anon cannot create accounts');
select throws_ok($$ select public.fz_delete_account('00000000-0000-0000-0000-0000000005b2') $$, '42501', null, 'anon cannot delete accounts');
select throws_ok($$ select public.fz_reorder_accounts('[]'::jsonb) $$, '42501', null, 'anon cannot reorder accounts');
select throws_ok($$ select public.fz_account_debt_summary('00000000-0000-0000-0000-0000000005b2') $$, '42501', null, 'anon cannot read debt summaries');
select throws_ok($$ select id from public.finanzapp_accounts $$, '42501', null, 'anon cannot select finanzapp_accounts');
select throws_ok($$ update public.finanzapp_accounts set name = 'x' $$, '42501', null, 'anon cannot update finanzapp_accounts');
reset role;

-- ---------------------------------------------------------------------------------------------
-- Idempotent re-apply of the migration body (guarded by the migration file itself; checked by the runbook flow).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_accounts'),
  2, 'policies are still exactly two at the end of the run');

select * from finish();
rollback;
