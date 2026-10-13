-- pgTAP: pockets access and RPCs (C2.a part 2; spec RLS-2, RLS-5, RPC-5, RPC-13, SDA-6).
-- Covers: policies and column grants on finanzapp_pockets, fz_create_pocket, fz_pocket_deposit,
-- fz_pocket_withdraw, fz_delete_pocket (balance maths from the Go integration tests and RPC-5), atomic rollback of
-- the two-row operations, cross-user isolation, anon denial and the SECURITY DEFINER catalog discipline.
-- Decisions (documented in the migration): no household partner access to pockets (same as accounts); missing,
-- foreign and soft-deleted-account pockets are indistinguishable (FZ404); insufficient funds and non-positive
-- amounts are FZ400 (Go answered 400 for deposit/withdraw errors).
begin;
select plan(103);

-- Users: A (...6a1), B (...6b1, active household partner of A), C (...6c1, unrelated).
insert into public.finanzapp_users (id, email, full_name) values
  ('00000000-0000-0000-0000-0000000006a1', 'fz-pkt-a@example.test', 'Pocket A'),
  ('00000000-0000-0000-0000-0000000006b1', 'fz-pkt-b@example.test', 'Pocket B'),
  ('00000000-0000-0000-0000-0000000006c1', 'fz-pkt-c@example.test', 'Pocket C');
insert into public.finanzapp_households (user_a_id, user_b_id, status) values
  ('00000000-0000-0000-0000-0000000006a1', '00000000-0000-0000-0000-0000000006b1', 'active');
-- A: acc1 (1000), acc2 (100), acc3 (0, will hold atomic-rollback checks), acc4 credit (-500), acc5 soft-deleted.
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order, deleted_at) values
  ('00000000-0000-0000-0000-0000000006a2', '00000000-0000-0000-0000-0000000006a1', 'A1', 'cash', 1000, 1, null),
  ('00000000-0000-0000-0000-0000000006a3', '00000000-0000-0000-0000-0000000006a1', 'A2', 'cash', 100, 2, null),
  ('00000000-0000-0000-0000-0000000006a4', '00000000-0000-0000-0000-0000000006a1', 'A3', 'cash', 0, 3, null),
  ('00000000-0000-0000-0000-0000000006a5', '00000000-0000-0000-0000-0000000006a1', 'A4', 'credit', -500, 4, null),
  ('00000000-0000-0000-0000-0000000006a6', '00000000-0000-0000-0000-0000000006a1', 'A5', 'cash', 5, 5, now()),
  ('00000000-0000-0000-0000-0000000006b2', '00000000-0000-0000-0000-0000000006b1', 'B1', 'cash', 70, 1, null);
-- Pockets: p1 (A1, 0), p2 (A2, 0), p3 (A3, 100), p4 (A3, 50), p5 (A5 deleted account, 10), p6 (B1, 30), p7 (A4 credit, 0).
insert into public.finanzapp_pockets (id, account_id, name, balance) values
  ('00000000-0000-0000-0000-0000000006e1', '00000000-0000-0000-0000-0000000006a2', 'P1', 0),
  ('00000000-0000-0000-0000-0000000006e2', '00000000-0000-0000-0000-0000000006a3', 'P2', 0),
  ('00000000-0000-0000-0000-0000000006e3', '00000000-0000-0000-0000-0000000006a4', 'P3', 100),
  ('00000000-0000-0000-0000-0000000006e4', '00000000-0000-0000-0000-0000000006a4', 'P4', 50),
  ('00000000-0000-0000-0000-0000000006e5', '00000000-0000-0000-0000-0000000006a6', 'P5', 10),
  ('00000000-0000-0000-0000-0000000006e6', '00000000-0000-0000-0000-0000000006b2', 'P6', 30),
  ('00000000-0000-0000-0000-0000000006e7', '00000000-0000-0000-0000-0000000006a5', 'P7', 0);

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_pockets'),
  2, 'finanzapp_pockets has exactly two policies (select own, update own)');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_pockets'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['account_id', 'balance', 'created_at', 'id', 'name', 'updated_at'],
  'authenticated has column-level SELECT on the pocket columns');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_pockets'
              and grantee = 'authenticated' and privilege_type = 'UPDATE'),
  array['name'], 'authenticated has column-level UPDATE on name only (balance moves go through RPCs)');

select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_pockets', 'insert')
          and not has_table_privilege('authenticated', 'public.finanzapp_pockets', 'delete'),
  'authenticated has no INSERT and no DELETE on finanzapp_pockets (RPC only)');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_pockets', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_pockets', 'delete'),
  'anon has no privilege on finanzapp_pockets');

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_pockets'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_pockets for anon, authenticated or PUBLIC');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_pocket', 'fz_pocket_deposit', 'fz_pocket_withdraw', 'fz_delete_pocket')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  4, 'the four pocket RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_create_pocket', 'fz_pocket_deposit', 'fz_pocket_withdraw', 'fz_delete_pocket',
                                'fz_pocket_to_json')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'pocket RPCs have no PUBLIC execute');

select ok(not has_function_privilege('authenticated', 'public.fz_pocket_to_json(public.finanzapp_pockets)', 'execute')
          and not has_function_privilege('anon', 'public.fz_pocket_to_json(public.finanzapp_pockets)', 'execute'),
  'the internal json helper is not callable by clients');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_pocket', 'fz_pocket_deposit', 'fz_pocket_withdraw', 'fz_delete_pocket')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no pocket RPC takes a caller identity parameter (identity only from auth.uid())');

-- ---------------------------------------------------------------------------------------------
-- Helpers (SECURITY INVOKER, rolled back with the test).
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

create function public.fz_test_acc(p_id uuid) returns numeric
language sql stable as $$ select balance from public.finanzapp_accounts where id = p_id $$;
create function public.fz_test_pkt(p_id uuid) returns numeric
language sql stable as $$ select balance from public.finanzapp_pockets where id = p_id $$;
grant execute on function public.fz_test_acc(uuid), public.fz_test_pkt(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Deposit / withdraw / delete maths as A (Go integration test numbers).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000006a1","role":"authenticated"}', true);
set local role authenticated;

-- Go TestIntegration_DeletePocketReturnsBalanceToAccount: account 1000, deposit 300, delete.
select is((public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e1', 300) ->> 'balance')::numeric, 300::numeric,
  'deposit 300 returns the pocket with balance 300');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a2'), 700::numeric, 'deposit carves 300 out of the account (700)');
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e1'), 300::numeric, 'the pocket holds 300');
select lives_ok($$ select public.fz_delete_pocket('00000000-0000-0000-0000-0000000006e1') $$, 'A deletes their pocket');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a2'), 1000::numeric,
  'deleting the pocket returns its balance to the account (1000)');
select is((select count(*)::int from public.finanzapp_pockets where id = '00000000-0000-0000-0000-0000000006e1'),
  0, 'the pocket is gone');

-- Go TestIntegration_DepositRejectsInsufficientBalanceAtomically: account 100, deposit 500 fails, deposit 60 works.
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e2', 500) $$, 'FZ400', null,
  'depositing more than the account holds raises FZ400');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a3'), 100::numeric, 'rejected deposit leaves the account at 100');
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e2'), 0::numeric, 'rejected deposit leaves the pocket at 0');
select is((public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e2', 60) ->> 'balance')::numeric, 60::numeric,
  'a valid deposit of 60 succeeds');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a3'), 40::numeric, 'account is 40 after the valid deposit');
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e2'), 60::numeric, 'pocket is 60 after the valid deposit');
select is((public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e2', 40) ->> 'balance')::numeric, 100::numeric,
  'depositing exactly the remaining account balance is allowed');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a3'), 0::numeric, 'account reaches exactly 0');

-- Go TestIntegration_WithdrawIsAtomicAndValidatesPocketBalance.
select is((public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e3', 60) ->> 'balance')::numeric, 40::numeric,
  'withdraw 60 from a 100 pocket leaves 40');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a4'), 60::numeric, 'the account gains the withdrawn 60');
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e4', 80) $$, 'FZ400', null,
  'withdrawing 80 from a 50 pocket raises FZ400');
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e4'), 50::numeric, 'rejected withdraw leaves the pocket at 50');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a4'), 60::numeric, 'rejected withdraw leaves the account at 60');
-- Spec RPC-5: pocket balance 100, withdraw 150 -> failure, balances unchanged.
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e2', 150) $$, 'FZ400', null,
  'RPC-5: withdraw 150 from a 100 pocket fails');
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e2'), 100::numeric, 'RPC-5: pocket stays at 100');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a3'), 0::numeric, 'RPC-5: account stays at 0');
select is((public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e4', 50) ->> 'balance')::numeric, 0::numeric,
  'withdrawing exactly the pocket balance is allowed');

-- Non-positive and null amounts touch nothing.
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e3', 0) $$, 'FZ400', null, 'withdraw 0 raises FZ400');
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e3', -5) $$, 'FZ400', null, 'withdraw -5 raises FZ400');
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e3', 0) $$, 'FZ400', null, 'deposit 0 raises FZ400');
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e3', -5) $$, 'FZ400', null, 'deposit -5 raises FZ400');
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e3', null) $$, 'FZ400', null, 'deposit null raises FZ400');
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e3'), 40::numeric, 'non-positive amounts left the pocket at 40');

-- Cents are exact (numeric, not float).
select is((public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e3', 0.10) ->> 'balance')::numeric, 40.10::numeric,
  'deposit of 0.10 is exact');
select is((public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e3', 0.10) ->> 'balance')::numeric, 40.00::numeric,
  'withdraw of 0.10 is exact');

-- A credit account holds debt (negative balance): Go cannot deposit from it (balance < amount).
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e7', 1) $$, 'FZ400', null,
  'Go parity: a negative (credit) account balance cannot fund a deposit');

-- ---------------------------------------------------------------------------------------------
-- fz_create_pocket.
-- ---------------------------------------------------------------------------------------------
create temp table fz_res (k text primary key, v jsonb);
insert into fz_res select 'p', public.fz_create_pocket('00000000-0000-0000-0000-0000000006a2', 'Viaje', 0);
select is((select v ->> 'name' from fz_res where k = 'p'), 'Viaje', 'create returns the pocket name');
select is((select (v ->> 'balance')::numeric from fz_res where k = 'p'), 0::numeric, 'create returns balance 0');
select is((select v ->> 'account_id' from fz_res where k = 'p'), '00000000-0000-0000-0000-0000000006a2',
  'create returns the account id');
select ok((select (v ->> 'created_at')::timestamptz is not null and (v ->> 'updated_at')::timestamptz is not null
            from fz_res where k = 'p'), 'create returns created_at and updated_at');

-- Go parity: the initial balance is NOT debited from the account (CreatePocket never touched the account).
insert into fz_res select 'p2', public.fz_create_pocket('00000000-0000-0000-0000-0000000006a2', 'Con saldo', 250);
select is((select (v ->> 'balance')::numeric from fz_res where k = 'p2'), 250::numeric, 'create with initial balance 250');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a2'), 1000::numeric,
  'Go parity: creating a pocket with an initial balance does not debit the account');
insert into fz_res select 'p3', public.fz_create_pocket('00000000-0000-0000-0000-0000000006a2', 'Default');
select is((select (v ->> 'balance')::numeric from fz_res where k = 'p3'), 0::numeric, 'the initial balance defaults to 0');

select throws_ok($$ select public.fz_create_pocket('00000000-0000-0000-0000-0000000006a2', null, 0) $$, 'FZ400', null,
  'a null name raises FZ400');
select throws_ok($$ select public.fz_create_pocket('00000000-0000-0000-0000-0000000006a6', 'X', 0) $$, 'FZ404', null,
  'creating a pocket on a soft-deleted account raises FZ404');
select throws_ok($$ select public.fz_create_pocket('00000000-0000-0000-0000-0000000006b2', 'X', 0) $$, 'FZ404', null,
  'creating a pocket on a foreign account raises FZ404');
select throws_ok($$ select public.fz_create_pocket('00000000-0000-0000-0000-00000000dead', 'X', 0) $$, 'FZ404', null,
  'creating a pocket on a nonexistent account raises FZ404');
select throws_ok($$ select public.fz_create_pocket(null, 'X', 0) $$, 'FZ404', null,
  'a null account raises FZ404');

-- ---------------------------------------------------------------------------------------------
-- Atomic rollback of two-row operations.
-- ---------------------------------------------------------------------------------------------
reset role;
-- Withdraw: the pocket UPDATE succeeds, the account UPDATE overflows numeric(15,2): both must roll back.
update public.finanzapp_accounts set balance = 9999999999999.99 where id = '00000000-0000-0000-0000-0000000006a4';
set local role authenticated;
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e3', 1) $$, '22003', null,
  'the second UPDATE overflows the account balance');
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e3'), 40::numeric,
  'atomic rollback: the pocket UPDATE done before the failure is rolled back');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a4'), 9999999999999.99::numeric,
  'atomic rollback: the account is unchanged');
reset role;
update public.finanzapp_accounts set balance = 60 where id = '00000000-0000-0000-0000-0000000006a4';

-- Delete: a transfer references the pocket (FK pocket_id). The account credit must roll back with the failure.
insert into public.finanzapp_transactions (account_id, amount, type, category, description, date, destination_account_id,
                                           pocket_id, exclude_from_balance)
values ('00000000-0000-0000-0000-0000000006a3', 5, 'transfer', 'T', 't', now(), '00000000-0000-0000-0000-0000000006a2',
        '00000000-0000-0000-0000-0000000006e3', true);
set local role authenticated;
select throws_ok($$ select public.fz_delete_pocket('00000000-0000-0000-0000-0000000006e3') $$, '23503', null,
  'deleting a pocket referenced by a transaction fails on the foreign key');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a4'), 60::numeric,
  'atomic rollback: the account credit made before the failing DELETE is rolled back');
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e3'), 40::numeric, 'the referenced pocket is intact');

-- ---------------------------------------------------------------------------------------------
-- Soft-deleted account: pockets behave as if the account does not exist.
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from public.finanzapp_pockets where id = '00000000-0000-0000-0000-0000000006e5'),
  0, 'pockets of a soft-deleted account are not readable');
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e5', 1) $$, 'FZ404', null,
  'deposit into a pocket of a soft-deleted account raises FZ404');
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e5', 1) $$, 'FZ404', null,
  'withdraw from a pocket of a soft-deleted account raises FZ404');
select throws_ok($$ select public.fz_delete_pocket('00000000-0000-0000-0000-0000000006e5') $$, 'FZ404', null,
  'delete of a pocket of a soft-deleted account raises FZ404');
select is(public.fz_test_rows($$ update public.finanzapp_pockets set name = 'Zombie'
                                  where id = '00000000-0000-0000-0000-0000000006e5' $$),
  0, 'a pocket of a soft-deleted account cannot be renamed');

-- ---------------------------------------------------------------------------------------------
-- Cross-user isolation and direct table access as A.
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from public.finanzapp_pockets where id = '00000000-0000-0000-0000-0000000006e6'),
  0, 'A cannot read B pocket (including the active household partner)');
select is((select count(*)::int from public.finanzapp_pockets
            where account_id = '00000000-0000-0000-0000-0000000006b2'),
  0, 'A cannot list pockets of B account');

select throws_ok($$ insert into public.finanzapp_pockets (account_id, name, balance)
                     values ('00000000-0000-0000-0000-0000000006a2', 'Direct', 1000000) $$,
  '42501', null, 'A cannot insert pockets directly');
select throws_ok($$ delete from public.finanzapp_pockets where account_id = '00000000-0000-0000-0000-0000000006a4' $$,
  '42501', null, 'A cannot delete pockets directly');
select throws_ok($$ update public.finanzapp_pockets set balance = 999999
                     where account_id = '00000000-0000-0000-0000-0000000006a4' $$,
  '42501', null, 'A cannot edit a pocket balance directly');
select throws_ok($$ update public.finanzapp_pockets set account_id = '00000000-0000-0000-0000-0000000006b2'
                     where account_id = '00000000-0000-0000-0000-0000000006a4' $$,
  '42501', null, 'A cannot move a pocket to another account (no column grant)');
select is(public.fz_test_rows($$ update public.finanzapp_pockets set name = 'Renombrado'
                                  where id = '00000000-0000-0000-0000-0000000006e3' $$),
  1, 'A renames their own pocket');
select is(public.fz_test_rows($$ update public.finanzapp_pockets set name = 'Hacked'
                                  where id = '00000000-0000-0000-0000-0000000006e6' $$),
  0, 'A renaming B pocket affects 0 rows');

select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e6', 1) $$, 'FZ404', 'Bolsillo no encontrado',
  'A depositing into B pocket raises FZ404');
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-00000000dead', 1) $$, 'FZ404', 'Bolsillo no encontrado',
  'a nonexistent pocket raises the same FZ404 and message (existence does not leak)');
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e6', 1) $$, 'FZ404', 'Bolsillo no encontrado',
  'A withdrawing from B pocket raises FZ404');
select throws_ok($$ select public.fz_delete_pocket('00000000-0000-0000-0000-0000000006e6') $$, 'FZ404', 'Bolsillo no encontrado',
  'A deleting B pocket raises FZ404');
select throws_ok($$ select public.fz_pocket_deposit(null, 1) $$, 'FZ404', null, 'a null pocket id raises FZ404');

-- B and the unrelated user.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000006b1","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_pockets), 1, 'B sees only their own pocket');
select is((select name from public.finanzapp_pockets), 'P6', 'B sees P6 and nothing of A');
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e3', 1) $$, 'FZ404', null,
  'B cannot withdraw from A pocket');
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e3', 1) $$, 'FZ404', null,
  'B cannot deposit into A pocket');
select throws_ok($$ select public.fz_delete_pocket('00000000-0000-0000-0000-0000000006e3') $$, 'FZ404', null,
  'B cannot delete A pocket');
select throws_ok($$ select public.fz_create_pocket('00000000-0000-0000-0000-0000000006a2', 'Intruso', 0) $$, 'FZ404', null,
  'B cannot create a pocket in A account');
select is(public.fz_test_rows($$ update public.finanzapp_pockets set name = 'Hacked'
                                  where id = '00000000-0000-0000-0000-0000000006e3' $$),
  0, 'B renaming A pocket affects 0 rows');
select is((public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e6', 20) ->> 'balance')::numeric, 50::numeric,
  'B operates on their own pocket (account 70 -> 50, pocket 30 -> 50)');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006b2'), 50::numeric, 'B account is 50');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000006c1","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_pockets), 0, 'an unrelated user sees no pockets');

-- A state is untouched by B.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000006a1","role":"authenticated"}', true);
select is(public.fz_test_pkt('00000000-0000-0000-0000-0000000006e3'), 40::numeric, 'B did not change A pocket balance');
select is((select name from public.finanzapp_pockets where id = '00000000-0000-0000-0000-0000000006e3'), 'Renombrado',
  'B did not rename A pocket');
select is(public.fz_test_acc('00000000-0000-0000-0000-0000000006a4'), 60::numeric, 'B did not change A account balance');
select is((select count(*)::int from public.finanzapp_pockets where account_id = '00000000-0000-0000-0000-0000000006a2'),
  3, 'A account still has its three pockets (Viaje, Con saldo, Default); the B intruder pocket was not created');

-- ---------------------------------------------------------------------------------------------
-- No session and anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok($$ select public.fz_create_pocket('00000000-0000-0000-0000-0000000006a2', 'X', 0) $$, 'FZ401', null,
  'create without a session raises FZ401');
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e3', 1) $$, 'FZ401', null,
  'deposit without a session raises FZ401');
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e3', 1) $$, 'FZ401', null,
  'withdraw without a session raises FZ401');
select throws_ok($$ select public.fz_delete_pocket('00000000-0000-0000-0000-0000000006e3') $$, 'FZ401', null,
  'delete without a session raises FZ401');

reset role;
set local role anon;
select throws_ok($$ select public.fz_create_pocket('00000000-0000-0000-0000-0000000006a2', 'X', 0) $$, '42501', null, 'anon cannot create pockets');
select throws_ok($$ select public.fz_pocket_deposit('00000000-0000-0000-0000-0000000006e3', 1) $$, '42501', null, 'anon cannot deposit');
select throws_ok($$ select public.fz_pocket_withdraw('00000000-0000-0000-0000-0000000006e3', 1) $$, '42501', null, 'anon cannot withdraw');
select throws_ok($$ select public.fz_delete_pocket('00000000-0000-0000-0000-0000000006e3') $$, '42501', null, 'anon cannot delete pockets');
select throws_ok($$ select id from public.finanzapp_pockets $$, '42501', null, 'anon cannot select finanzapp_pockets');
select throws_ok($$ update public.finanzapp_pockets set name = 'x' $$, '42501', null, 'anon cannot update finanzapp_pockets');
reset role;

select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_pockets'),
  2, 'policies are still exactly two at the end of the run');

select * from finish();
rollback;
