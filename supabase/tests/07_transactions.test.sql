-- pgTAP: transaction access and create/update/delete RPCs (C3.a part 1; spec RLS-2, RLS-3, RLS-5, RPC-2, RPC-9,
-- RPC-13, RPC-14, SDA-6; design D5/D6). Ports finanzapp-backend transaction_service.go Create/Update/Delete.
-- Covers: the SELECT policy (owned account OR active household member), no direct client writes, balance trigger as
-- the single source of truth (exclude_from_balance, paid_with_credit_card, transfers), installments, Bogota month
-- boundaries for household period find-or-create, FZ423 on settled/locked periods (old and target date), transfer
-- and reference ownership, spoofed user_id, cross-user isolation, atomic rollback, anon denial and the SECURITY
-- DEFINER catalog discipline.
begin;
select plan(193);

-- Short ids: fz_tid('a2') = 00000000-0000-0000-0000-0000000007a2
create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000007' || s)::uuid $$;
grant execute on function public.fz_tid(text) to authenticated;

-- Default payload (personal expense of 100 on A cash); overrides win.
create function public.fz_tp(o jsonb default '{}') returns jsonb language sql immutable as
$$ select jsonb_build_object('account_id', public.fz_tid('a2'), 'amount', 100, 'type', 'expense',
                             'category', 'Food', 'description', 'lunch', 'date', '2026-05-10T15:00:00Z',
                             'context', 'personal', 'installments', 1) || coalesce(o, '{}'::jsonb) $$;
grant execute on function public.fz_tp(jsonb) to authenticated;

create function public.fz_test_rows(p_sql text) returns integer
language plpgsql as $$
declare n integer;
begin
  execute p_sql;
  get diagnostics n = row_count;
  return n;
end $$;
grant execute on function public.fz_test_rows(text) to authenticated;

-- Test-only readers (SECURITY DEFINER, rolled back with the test) so balances of any user can be asserted.
create function public.fz_test_acc(p_id uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select balance from public.finanzapp_accounts where id = p_id $$;
create function public.fz_test_pkt(p_id uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select balance from public.finanzapp_pockets where id = p_id $$;
create function public.fz_test_tx(p_id uuid) returns jsonb
language sql stable security definer set search_path = '' as
$$ select to_jsonb(t) from public.finanzapp_transactions t where t.id = p_id $$;
grant execute on function public.fz_test_acc(uuid), public.fz_test_pkt(uuid), public.fz_test_tx(uuid) to authenticated;

-- Payload for update tests on the dedicated accounts, and its household variant.
create function public.fz_tu(o jsonb default '{}') returns jsonb language sql immutable as
$$ select public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'amount', 250) || coalesce(o, '{}'::jsonb)) $$;
create function public.fz_thu(o jsonb default '{}') returns jsonb language sql immutable as
$$ select public.fz_tu(jsonb_build_object('amount', 20, 'context', 'household', 'household_id', public.fz_tid('f1'),
                                          'date', '2026-08-10T15:00:00Z') || coalesce(o, '{}'::jsonb)) $$;
grant execute on function public.fz_tu(jsonb), public.fz_thu(jsonb) to authenticated;

-- Fixtures (superuser). A (...a1) and B (...b1) are active members of H1; C (...c1) and D (...d1) share a PENDING
-- household H2; C is also the unrelated outsider for H1.
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-tx-a@example.test', 'Tx A'),
  (public.fz_tid('b1'), 'fz-tx-b@example.test', 'Tx B'),
  (public.fz_tid('c1'), 'fz-tx-c@example.test', 'Tx C'),
  (public.fz_tid('d1'), 'fz-tx-d@example.test', 'Tx D');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active'),
  (public.fz_tid('f2'), public.fz_tid('c1'), public.fz_tid('d1'), 'pending');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A cash', 'cash', 1000, 1),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A savings', 'savings', 500, 2),
  (public.fz_tid('a4'), public.fz_tid('a1'), 'A credit', 'credit', 0, 3),
  (public.fz_tid('a5'), public.fz_tid('a1'), 'A upd cash', 'cash', 1000, 4),
  (public.fz_tid('a6'), public.fz_tid('a1'), 'A upd savings', 'savings', 200, 5),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B cash', 'cash', 700, 1),
  (public.fz_tid('c2'), public.fz_tid('c1'), 'C cash', 'cash', 300, 1);
insert into public.finanzapp_account_vault (id, account_id, title, data, is_card, deleted_at) values
  (public.fz_tid('e1'), public.fz_tid('a4'), 'A card', '{"card_type":"credit"}', true, null),
  (public.fz_tid('e2'), public.fz_tid('a4'), 'A archived card', '{"card_type":"credit"}', true, now()),
  (public.fz_tid('e3'), public.fz_tid('b2'), 'B card', '{"card_type":"credit"}', true, null);
insert into public.finanzapp_budgets (id, user_id, category, amount, period) values
  (public.fz_tid('ba'), public.fz_tid('a1'), 'A budget', 500, 'monthly'),
  (public.fz_tid('bb'), public.fz_tid('b1'), 'B budget', 500, 'monthly');
insert into public.finanzapp_pockets (id, account_id, name, balance) values
  (public.fz_tid('aa'), public.fz_tid('a2'), 'A pocket', 100),
  (public.fz_tid('ab'), public.fz_tid('b2'), 'B pocket', 100),
  (public.fz_tid('ac'), public.fz_tid('a5'), 'A upd pocket', 100),
  (public.fz_tid('ad'), public.fz_tid('a5'), 'A full pocket', 9999999999999.00);

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_transactions'),
  1, 'finanzapp_transactions has exactly one policy (select)');

select is((select polcmd::text from pg_policy where polrelid = 'public.finanzapp_transactions'::regclass),
  'r', 'the only policy is a SELECT policy');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_transactions'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['account_id', 'amount', 'budget_id', 'category', 'context', 'created_at', 'credit_card_account_id', 'date',
        'description', 'destination_account_id', 'exclude_from_balance', 'household_id', 'id', 'installments',
        'is_internal_transfer', 'paid_with_credit_card', 'period_id', 'pocket_id', 'type', 'vault_card_id'],
  'authenticated has column-level SELECT on every transaction column');

select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_transactions', 'insert,update,references')
          and not has_table_privilege('authenticated', 'public.finanzapp_transactions', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_transactions (RPC only)');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_transactions', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_transactions', 'delete'),
  'anon has no privilege on finanzapp_transactions');

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_transactions'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_transactions for anon, authenticated or PUBLIC');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_transaction', 'fz_update_transaction', 'fz_delete_transaction')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  3, 'create/update/delete RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_create_transaction', 'fz_update_transaction', 'fz_delete_transaction',
                                'fz_transaction_to_json')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'transaction RPCs and the json helper have no PUBLIC execute');

select ok(exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                   where n.nspname = 'public' and p.proname = 'fz_transaction_to_json')
          and not has_function_privilege('authenticated',
                'public.fz_transaction_to_json(public.finanzapp_transactions)', 'execute')
          and not has_function_privilege('anon',
                'public.fz_transaction_to_json(public.finanzapp_transactions)', 'execute'),
  'the json helper exists and is not callable by clients');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_transaction', 'fz_update_transaction', 'fz_delete_transaction')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no transaction RPC takes a caller identity parameter (identity only from auth.uid())');

-- ---------------------------------------------------------------------------------------------
-- fz_create_transaction as A: personal flows, balance trigger stays the single source of truth.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'c1', public.fz_create_transaction(public.fz_tp());
select is((select (v ->> 'amount')::numeric from fz_res where k = 'c1'), 100::numeric, 'create returns the stored amount');
select is((select v ->> 'type' || '/' || (v ->> 'category') || '/' || (v ->> 'context') from fz_res where k = 'c1'),
  'expense/Food/personal', 'create returns type, category and context');
select is((select v ->> 'installments' from fz_res where k = 'c1'), '1', 'installments default to 1');
select is((select v ->> 'is_internal_transfer' from fz_res where k = 'c1'), 'false', 'a plain expense is not an internal transfer');
select is((select v ->> 'exclude_from_balance' || '/' || (v ->> 'paid_with_credit_card') from fz_res where k = 'c1'),
  'false/false', 'flags default to false');
select is((select v ->> 'period_id' from fz_res where k = 'c1'), null, 'a personal transaction has no period');
select is(public.fz_test_acc(public.fz_tid('a2')), 900::numeric, 'expense 100 lowers the balance by 100 (trigger)');

insert into fz_res select 'c2', public.fz_create_transaction(public.fz_tp('{"type":"income","amount":250,"category":"Salary"}'));
select is(public.fz_test_acc(public.fz_tid('a2')), 1150::numeric, 'income 250 raises the balance (900 + 250)');

insert into fz_res select 'c3', public.fz_create_transaction(public.fz_tp('{"amount":40,"exclude_from_balance":true}'));
select is(public.fz_test_acc(public.fz_tid('a2')), 1150::numeric, 'exclude_from_balance leaves the balance untouched');
select is((select v ->> 'exclude_from_balance' from fz_res where k = 'c3'), 'true', 'exclude_from_balance is stored');

insert into fz_res select 'c4', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 500, 'paid_with_credit_card', true, 'vault_card_id', public.fz_tid('e1'),
                                  'installments', 6, 'budget_id', public.fz_tid('ba'))));
select is(public.fz_test_acc(public.fz_tid('a2')), 1150::numeric, 'paid_with_credit_card does not move cash (debt only)');
select is((select v ->> 'installments' || '/' || (v ->> 'paid_with_credit_card') from fz_res where k = 'c4'),
  '6/true', 'installments 6 and the credit card flag are stored');
select is((select v ->> 'vault_card_id' from fz_res where k = 'c4'), public.fz_tid('e1')::text, 'vault_card_id is stored');
select is((select v ->> 'budget_id' from fz_res where k = 'c4'), public.fz_tid('ba')::text, 'budget_id is stored');

insert into fz_res select 'c5', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('type', 'transfer', 'amount', 200, 'category', 'Transferencia',
                                  'destination_account_id', public.fz_tid('a3'))));
select is(public.fz_test_acc(public.fz_tid('a2')), 950::numeric, 'transfer debits the source (1150 - 200)');
select is(public.fz_test_acc(public.fz_tid('a3')), 700::numeric, 'transfer credits the destination (500 + 200)');
select is((select v ->> 'is_internal_transfer' from fz_res where k = 'c5'), 'false', 'a transfer without a pocket is not internal');

insert into fz_res select 'c6', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a3'), 'type', 'transfer', 'amount', 50,
                                  'category', 'Transferencia', 'destination_account_id', public.fz_tid('a2'),
                                  'pocket_id', public.fz_tid('aa'))));
select is((select v ->> 'is_internal_transfer' from fz_res where k = 'c6'), 'true',
  'a transfer with a pocket is derived as internal (not for DIAN)');
select is(public.fz_test_acc(public.fz_tid('a2')), 1000::numeric, 'second transfer credits cash (950 + 50)');
select is(public.fz_test_acc(public.fz_tid('a3')), 650::numeric, 'second transfer debits savings (700 - 50)');
select is(public.fz_test_pkt(public.fz_tid('aa')), 100::numeric, 'creating a transaction never moves a pocket balance (Go parity)');

select is((select count(*)::int from public.finanzapp_transactions), 6, 'A sees exactly the six transactions created so far');

-- A client-supplied internal flag, id and period are ignored (derived server-side).
insert into fz_res select 'c7', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 1, 'is_internal_transfer', true, 'id', public.fz_tid('99'),
                                  'period_id', public.fz_tid('98'))));
select is((select v ->> 'is_internal_transfer' from fz_res where k = 'c7'), 'false', 'a client is_internal_transfer is ignored');
select isnt((select v ->> 'id' from fz_res where k = 'c7'), public.fz_tid('99')::text, 'a client id is ignored');
select is((select v ->> 'period_id' from fz_res where k = 'c7'), null, 'a client period_id is ignored');
select is(public.fz_test_acc(public.fz_tid('a2')), 999::numeric, 'cash is 999 after the 1 expense');

-- Spoofed user_id: ignored, the transaction belongs to the caller account; B is untouched.
insert into fz_res select 'spoof', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 9, 'user_id', public.fz_tid('b1'))));
select is(public.fz_test_acc(public.fz_tid('a2')), 990::numeric, 'spoofed user_id: the expense lands on the caller account');
select is(public.fz_test_acc(public.fz_tid('b2')), 700::numeric, 'spoofed user_id: B balance is untouched');
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('b2')), 0,
  'spoofed user_id: no transaction was created for B');

-- Validation (FZ400) leaves nothing behind.
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"amount":0}')) $$, 'FZ400', null, 'amount 0 raises FZ400');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"amount":-5}')) $$, 'FZ400', null, 'negative amount raises FZ400');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"amount":"abc"}')) $$, 'FZ400', null, 'non numeric amount raises FZ400');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"amount":null}')) $$, 'FZ400', null, 'missing amount raises FZ400');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"type":"loan"}')) $$, 'FZ400', null, 'invalid type raises FZ400');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"context":"shared"}')) $$, 'FZ400', null, 'invalid context raises FZ400');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp() - 'context') $$, 'FZ400', null, 'missing context raises FZ400 (Go parity)');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp() - 'date') $$, 'FZ400', null, 'missing date raises FZ400');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"date":"not a date"}')) $$, 'FZ400', null, 'unparseable date raises FZ400');
select throws_ok($$ select public.fz_create_transaction('[]'::jsonb) $$, 'FZ400', null, 'a non object payload raises FZ400');
select throws_ok($$ select public.fz_create_transaction(null) $$, 'FZ400', null, 'a null payload raises FZ400');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp() - 'account_id') $$, 'FZ404', null, 'missing account raises FZ404');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"type":"transfer"}')) $$, 'FZ400', null,
  'a transfer without destination raises FZ400');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('type','transfer','destination_account_id','%s'))) $$,
                        public.fz_tid('a2')), 'FZ400', null, 'a transfer to the same account raises FZ400');
select is(public.fz_test_acc(public.fz_tid('a2')), 990::numeric, 'rejected creations did not move the balance');

-- Ownership of every referenced id.
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('account_id','%s'))) $$, public.fz_tid('b2')),
  'FZ404', null, 'creating on a foreign account raises FZ404');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('type','transfer','destination_account_id','%s'))) $$, public.fz_tid('b2')),
  'FZ403', null, 'transferring to a foreign account raises FZ403');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('account_id','%s','type','transfer','destination_account_id','%s'))) $$,
                        public.fz_tid('b2'), public.fz_tid('a2')),
  'FZ404', null, 'transferring FROM a foreign account raises FZ404');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('vault_card_id','%s','paid_with_credit_card',true))) $$, public.fz_tid('e3')),
  'FZ403', null, 'charging a foreign vault card raises FZ403');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('vault_card_id','%s','paid_with_credit_card',true))) $$, public.fz_tid('e2')),
  'FZ403', null, 'charging an archived vault card raises FZ403');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('budget_id','%s'))) $$, public.fz_tid('bb')),
  'FZ403', null, 'linking a foreign budget raises FZ403');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('pocket_id','%s','type','transfer','destination_account_id','%s'))) $$,
                        public.fz_tid('ab'), public.fz_tid('a3')),
  'FZ404', null, 'using a foreign pocket raises FZ404');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('credit_card_account_id','%s'))) $$, public.fz_tid('b2')),
  'FZ403', null, 'a foreign legacy credit_card_account_id raises FZ403');
select is(public.fz_test_acc(public.fz_tid('b2')), 700::numeric, 'foreign account B is untouched by every rejected attempt');
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('b2')), 0,
  'no transaction was created on B account');

-- Atomic rollback: the numeric overflow happens in the INSERT after the account was locked/read.
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"amount":100000000000000}')) $$, '22003', null,
  'an amount that overflows numeric(15,2) fails');
select is(public.fz_test_acc(public.fz_tid('a2')), 990::numeric, 'overflow failure left the balance unchanged');

-- ---------------------------------------------------------------------------------------------
-- Household context: period find-or-create in America/Bogota (RPC-9) and FZ423 (RPC-2).
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'h1', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 80, 'context', 'household', 'household_id', public.fz_tid('f1'),
                                  'date', '2026-05-03T15:00:00Z')));
select isnt((select v ->> 'period_id' from fz_res where k = 'h1'), null, 'a household transaction is linked to a period');
select is(public.fz_test_acc(public.fz_tid('a2')), 910::numeric, 'household expense lowers the balance (990 - 80)');

reset role;
select is((select count(*)::int from public.finanzapp_periods
            where household_id = public.fz_tid('f1') and year = 2026 and month = 5 and status = 'open'
              and start_date = date '2026-05-01' and end_date = date '2026-05-31'
              and id = (select (v ->> 'period_id')::uuid from fz_res where k = 'h1')),
  1, 'the May 2026 period was auto-created open (start 05-01, end 05-31) and linked');
set local role authenticated;

-- 2026-06-01 04:30 UTC is 2026-05-31 23:30 in Bogota: still May.
insert into fz_res select 'h2', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 10, 'context', 'household', 'household_id', public.fz_tid('f1'),
                                  'date', '2026-06-01T04:30:00Z')));
select is((select v ->> 'period_id' from fz_res where k = 'h2'), (select v ->> 'period_id' from fz_res where k = 'h1'),
  'month boundary: 2026-06-01 04:30 UTC belongs to the May period (Bogota)');

-- 2026-06-01 05:00 UTC is exactly 2026-06-01 00:00 in Bogota: June.
insert into fz_res select 'h3', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 10, 'context', 'household', 'household_id', public.fz_tid('f1'),
                                  'date', '2026-06-01T05:00:00Z')));
select isnt((select v ->> 'period_id' from fz_res where k = 'h3'), (select v ->> 'period_id' from fz_res where k = 'h1'),
  'month boundary: 2026-06-01 05:00 UTC belongs to a different (June) period');

-- Year boundary: 2026-01-01 04:59 UTC is 2025-12-31 23:59 Bogota.
insert into fz_res select 'h4', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 10, 'context', 'household', 'household_id', public.fz_tid('f1'),
                                  'date', '2026-01-01T04:59:00Z')));

reset role;
select is((select count(*)::int from public.finanzapp_periods where household_id = public.fz_tid('f1')),
  3, 'exactly three periods exist (2025-12, 2026-05, 2026-06): the second May transaction reused its period');
select is((select year * 100 + month from public.finanzapp_periods where id = (select (v ->> 'period_id')::uuid from fz_res where k = 'h4')),
  202512, 'year boundary: 2026-01-01 04:59 UTC belongs to December 2025 (Bogota)');
select is((select count(*)::int from public.finanzapp_periods
            where household_id = public.fz_tid('f1') and year = 2026 and month = 6
              and start_date = date '2026-06-01' and end_date = date '2026-06-30'),
  1, 'June 2026 has start 06-01 and end 06-30');
set local role authenticated;

-- Concurrent first transactions: calling again for an existing month is idempotent (one row per month).
insert into fz_res select 'h5', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 1, 'context', 'household', 'household_id', public.fz_tid('f1'),
                                  'date', '2026-05-20T15:00:00Z')));
select is((select v ->> 'period_id' from fz_res where k = 'h5'), (select v ->> 'period_id' from fz_res where k = 'h1'),
  'a later May transaction reuses the existing period');
reset role;
select is((select count(*)::int from public.finanzapp_periods where household_id = public.fz_tid('f1') and year = 2026 and month = 5),
  1, 'there is a single May period row');
set local role authenticated;

-- Household rules.
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('context','household','household_id','%s'))) $$,
                        public.fz_tid('f2')), 'FZ403', null, 'A cannot write a household transaction into a household they are not in');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('household_id','%s'))) $$, public.fz_tid('f2')),
  'FZ403', null, 'a personal transaction cannot carry a foreign household id either');
select throws_ok($$ select public.fz_create_transaction(public.fz_tp('{"context":"household"}')) $$, 'FZ400', null,
  'household context without household_id raises FZ400');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('context','household','household_id','%s','date','2030-01-15T15:00:00Z'))) $$,
                        public.fz_tid('f2')), 'FZ403', null, 'the forbidden household write does not create a period either');

-- Settled / locked periods reject creation (FZ423) with nothing written.
reset role;
update public.finanzapp_periods set status = 'settled'
 where household_id = public.fz_tid('f1') and year = 2026 and month = 5;
update public.finanzapp_periods set status = 'locked'
 where household_id = public.fz_tid('f1') and year = 2026 and month = 6;
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;

select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('amount',5,'context','household','household_id','%s','date','2026-05-25T15:00:00Z'))) $$,
                        public.fz_tid('f1')), 'FZ423', null, 'creating into a settled period raises FZ423');
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('amount',5,'context','household','household_id','%s','date','2026-06-15T15:00:00Z'))) $$,
                        public.fz_tid('f1')), 'FZ423', null, 'creating into a locked period raises FZ423');
select is(public.fz_test_acc(public.fz_tid('a2')), 879::numeric,
  'closed period rejections moved no cash (990 - 80 - 10 - 10 - 10 - 1)');
select is((select count(*)::int from public.finanzapp_transactions
            where account_id = public.fz_tid('a2') and household_id = public.fz_tid('f1')), 5,
  'closed period rejections wrote no row (5 household transactions exist)');

-- Reopened periods accept transactions again.
reset role;
update public.finanzapp_periods set status = 'open'
 where household_id = public.fz_tid('f1') and year = 2026 and month = 5;
set local role authenticated;
insert into fz_res select 'h6', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('amount', 10, 'context', 'household', 'household_id', public.fz_tid('f1'),
                                  'date', '2026-05-25T15:00:00Z')));
select is((select v ->> 'period_id' from fz_res where k = 'h6'), (select v ->> 'period_id' from fz_res where k = 'h1'),
  'after reopening, the May period accepts a new transaction again');
select is(public.fz_test_acc(public.fz_tid('a2')), 869::numeric, 'the reopened period write moved cash (879 - 10)');

-- ---------------------------------------------------------------------------------------------
-- Household members and outsiders (B active partner, C outsider and admin of a PENDING household).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
insert into fz_res select 'bh', public.fz_create_transaction(
  jsonb_build_object('account_id', public.fz_tid('b2'), 'amount', 10, 'type', 'expense', 'category', 'Home',
                     'description', 'b household', 'date', '2026-05-26T15:00:00Z', 'context', 'household',
                     'household_id', public.fz_tid('f1')));
select is((select v ->> 'period_id' from fz_res where k = 'bh'), (select v ->> 'period_id' from fz_res where k = 'h1'),
  'the active partner B writes into the same household period');
insert into fz_res select 'bp', public.fz_create_transaction(
  jsonb_build_object('account_id', public.fz_tid('b2'), 'amount', 5, 'type', 'expense', 'category', 'Own',
                     'description', 'b personal', 'date', '2026-05-26T15:00:00Z', 'context', 'personal'));
select is(public.fz_test_acc(public.fz_tid('b2')), 685::numeric, 'B balance is 700 - 10 - 5');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('c1')), true);
select throws_ok(format($$ select public.fz_create_transaction(jsonb_build_object('account_id','%s','amount',10,'type','expense','category','x','date','2026-05-26T15:00:00Z','context','household','household_id','%s')) $$,
                        public.fz_tid('c2'), public.fz_tid('f1')),
  'FZ403', null, 'outsider C cannot write into household H1');
select throws_ok(format($$ select public.fz_create_transaction(jsonb_build_object('account_id','%s','amount',10,'type','expense','category','x','date','2026-05-26T15:00:00Z','context','household','household_id','%s')) $$,
                        public.fz_tid('c2'), public.fz_tid('f2')),
  'FZ403', null, 'the admin of a PENDING household is not an active member and cannot write household transactions');
select is(public.fz_test_acc(public.fz_tid('c2')), 300::numeric, 'C balance is untouched');
reset role;
select is((select count(*)::int from public.finanzapp_periods where household_id = public.fz_tid('f2')), 0,
  'no period was created for the pending household');

-- ---------------------------------------------------------------------------------------------
-- SELECT policy: owned account OR active household member (RLS-2, RLS-3).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('b2')), 1,
  'A sees B household transaction (active member) but not B personal one');
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('b2') and context = 'personal'), 0,
  'A never sees B personal transactions');
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('c2')), 0,
  'A sees nothing of C');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('a2') and context = 'household'), 6,
  'B (active member) reads the six household transactions A wrote');
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('a2') and context = 'personal'), 0,
  'B never sees A personal transactions');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('c1')), true);
select is((select count(*)::int from public.finanzapp_transactions), 0, 'outsider C sees no transactions at all');

reset role;
update public.finanzapp_households set status = 'closed' where id = public.fz_tid('f1');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
set local role authenticated;
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('a2')), 0,
  'after the household is closed, B sees none of A transactions (no cached grants)');
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('b2')), 2,
  'B still sees their own transactions');
select throws_ok(format($$ select public.fz_create_transaction(jsonb_build_object('account_id','%s','amount',10,'type','expense','category','x','date','2026-05-26T15:00:00Z','context','household','household_id','%s')) $$,
                        public.fz_tid('b2'), public.fz_tid('f1')),
  'FZ403', null, 'a former member cannot write into the closed household');
reset role;
update public.finanzapp_households set status = 'active' where id = public.fz_tid('f1');

-- Direct client writes are impossible.
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select throws_ok(format($$ insert into public.finanzapp_transactions (account_id, amount, type, category, date, context)
                            values ('%s', 1, 'expense', 'x', now(), 'personal') $$, public.fz_tid('a2')),
  '42501', null, 'A cannot insert transactions directly');
select throws_ok($$ update public.finanzapp_transactions set amount = 1 $$, '42501', null, 'A cannot update transactions directly');
select throws_ok($$ delete from public.finanzapp_transactions $$, '42501', null, 'A cannot delete transactions directly');

-- No session identity: authenticated role without a subject.
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok($$ select public.fz_create_transaction(public.fz_tp()) $$, 'FZ401', null, 'create without auth.uid() raises FZ401');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tp()) $$, public.fz_tid('99')), 'FZ401', null,
  'update without auth.uid() raises FZ401');
select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, public.fz_tid('99')), 'FZ401', null,
  'delete without auth.uid() raises FZ401');

-- ---------------------------------------------------------------------------------------------
-- fz_update_transaction (accounts a5 = 1000 and a6 = 200 are dedicated to update/delete tests).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);


insert into fz_res select 'u1', public.fz_create_transaction(public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'amount', 100)));
select is(public.fz_test_acc(public.fz_tid('a5')), 900::numeric, 'u1: expense 100 on a5 (1000 -> 900)');

select is((public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'u1'), public.fz_tu()) ->> 'amount')::numeric,
  250::numeric, 'update returns the new amount');
select is(public.fz_test_acc(public.fz_tid('a5')), 750::numeric, 'update 100 -> 250 reverts and re-applies through the trigger (900 -> 750)');

-- Balance classification flags are not governed by the client (INV-2).
select is((public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'u1'),
            public.fz_tu('{"exclude_from_balance":true,"paid_with_credit_card":true}')) ->> 'exclude_from_balance')
          || '/' || (public.fz_test_tx((select (v ->> 'id')::uuid from fz_res where k = 'u1')) ->> 'paid_with_credit_card'),
  'false/false', 'an edit cannot flip exclude_from_balance or paid_with_credit_card');
select is(public.fz_test_acc(public.fz_tid('a5')), 750::numeric, 'ignored flags left the balance untouched');

-- Context is never written by an update (Go parity); an empty context means unchanged and is valid.
select is(public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'u1'), public.fz_tu('{"context":"household"}')) ->> 'context',
  'personal', 'an update cannot change the context');
select lives_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu('{"context":""}')) $$, (select v ->> 'id' from fz_res where k = 'u1')),
  'an empty context means unchanged and is accepted');

-- Move between own accounts and change type: the trigger reverts OLD and applies NEW.
select lives_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu(jsonb_build_object('account_id', public.fz_tid('a6')))) $$,
                       (select v ->> 'id' from fz_res where k = 'u1')), 'u1 moves to the savings account a6');
select is(public.fz_test_acc(public.fz_tid('a5')) || '/' || public.fz_test_acc(public.fz_tid('a6')), '1000.00/-50.00',
  'moving the expense: a5 reverted (1000), a6 charged (200 - 250)');
select lives_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu(jsonb_build_object('account_id', public.fz_tid('a6'), 'type', 'income'))) $$,
                       (select v ->> 'id' from fz_res where k = 'u1')), 'u1 becomes an income on a6');
select is(public.fz_test_acc(public.fz_tid('a6')), 450::numeric, 'expense reverted (+250) and income applied (+250): 200 + 250');
select lives_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu(jsonb_build_object('account_id', public.fz_tid('a5')))) $$,
                       (select v ->> 'id' from fz_res where k = 'u1')), 'u1 goes back to an expense on a5');
select is(public.fz_test_acc(public.fz_tid('a5')) || '/' || public.fz_test_acc(public.fz_tid('a6')), '750.00/200.00',
  'back on a5: 750 and a6 is back to 200');

-- Ownership and validation leave the row untouched.
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu(jsonb_build_object('account_id', public.fz_tid('b2')))) $$,
                        (select v ->> 'id' from fz_res where k = 'u1')),
  'FZ404', null, 'moving a transaction to a foreign account raises FZ404');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu()) $$, public.fz_tid('99')), 'FZ404', null,
  'updating a missing transaction raises FZ404');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu()) $$, (select v ->> 'id' from fz_res where k = 'bh')),
  'FZ404', null, 'A cannot edit B household transaction even though A can read it (owner of the account only)');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu('{"amount":0}')) $$, (select v ->> 'id' from fz_res where k = 'u1')),
  'FZ400', null, 'update amount 0 raises FZ400');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu('{"type":"loan"}')) $$, (select v ->> 'id' from fz_res where k = 'u1')),
  'FZ400', null, 'update invalid type raises FZ400');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu('{"context":"bogus"}')) $$, (select v ->> 'id' from fz_res where k = 'u1')),
  'FZ400', null, 'update with an explicit invalid context raises FZ400');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu(jsonb_build_object('type','transfer','destination_account_id', public.fz_tid('a5')))) $$,
                        (select v ->> 'id' from fz_res where k = 'u1')),
  'FZ400', null, 'update transfer to the same account raises FZ400');
select is((public.fz_test_tx((select (v ->> 'id')::uuid from fz_res where k = 'u1')) ->> 'amount')::numeric, 250::numeric,
  'rejected updates left u1 unchanged');
select is(public.fz_test_acc(public.fz_tid('b2')), 685::numeric, 'B account was never touched by A attempts');

-- Atomic rollback on update: numeric overflow after the revert step.
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu('{"amount":100000000000000}')) $$, (select v ->> 'id' from fz_res where k = 'u1')),
  '22003', null, 'update with an overflowing amount fails');
select is(public.fz_test_acc(public.fz_tid('a5')), 750::numeric, 'overflow failure rolled the balance back (750)');

-- Transfers: destination ownership and the internal flag are re-derived.
insert into fz_res select 't1', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'type', 'transfer', 'amount', 100,
                                  'category', 'Transferencia', 'destination_account_id', public.fz_tid('a6'))));
select is(public.fz_test_acc(public.fz_tid('a5')) || '/' || public.fz_test_acc(public.fz_tid('a6')), '650.00/300.00', 't1: transfer 100 a5 -> a6');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu(jsonb_build_object('type','transfer','amount',100,'destination_account_id', public.fz_tid('b2')))) $$,
                        (select v ->> 'id' from fz_res where k = 't1')),
  'FZ403', null, 'updating a transfer to a foreign destination raises FZ403 (transfer ownership)');
select is(public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 't1'),
            public.fz_tu(jsonb_build_object('type','transfer','amount',100,'destination_account_id', public.fz_tid('a6'),
                                            'pocket_id', public.fz_tid('ac')))) ->> 'is_internal_transfer',
  'true', 'adding a pocket to a transfer derives is_internal_transfer = true');
select is(public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 't1'),
            public.fz_tu(jsonb_build_object('type','transfer','amount',100,'destination_account_id', public.fz_tid('a6')))) ->> 'is_internal_transfer',
  'false', 'removing the pocket derives is_internal_transfer = false');
select is(public.fz_test_acc(public.fz_tid('a5')) || '/' || public.fz_test_acc(public.fz_tid('a6')), '650.00/300.00',
  'repeated transfer edits keep the balances consistent');

-- Canonical card payment (seeded): only amount, description, date, account, destination and pocket are editable.
reset role;
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, vault_card_id)
values (public.fz_tid('c9'), public.fz_tid('a5'), 60, 'expense', 'Pago Tarjeta', 'payment', '2026-05-10T15:00:00Z', 'personal', public.fz_tid('e1'));
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select is(public.fz_test_acc(public.fz_tid('a5')), 590::numeric, 'seeded canonical payment moved 60 out of a5 (650 - 60)');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_tu(jsonb_build_object('amount',70,'budget_id', public.fz_tid('ba')))) $$, public.fz_tid('c9')),
  'FZ400', null, 'a canonical card payment cannot take a budget');
insert into fz_res select 'cp', public.fz_update_transaction(public.fz_tid('c9'),
  public.fz_tu(jsonb_build_object('amount', 70, 'type', 'income', 'category', 'Otro', 'context', 'household', 'installments', 12)));
select is((select v ->> 'type' || '/' || (v ->> 'category') || '/' || (v ->> 'vault_card_id') || '/' || (v ->> 'installments')
             || '/' || (v ->> 'paid_with_credit_card') from fz_res where k = 'cp'),
  'expense/Pago Tarjeta/' || public.fz_tid('e1')::text || '/1/false',
  'canonical payment keeps type, category and card, installments forced to 1, never a card purchase');
select is(public.fz_test_acc(public.fz_tid('a5')), 580::numeric, 'only the amount changed: 590 - (70 - 60)');

-- Card purchase: card, installments and budget are kept when the client omits them.
insert into fz_res select 'p1', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'amount', 30, 'paid_with_credit_card', true,
                                  'vault_card_id', public.fz_tid('e1'), 'installments', 3, 'budget_id', public.fz_tid('ba'))));
select is(public.fz_test_acc(public.fz_tid('a5')), 580::numeric, 'p1: card purchase does not move cash');
select is(public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'p1'), public.fz_tu('{"amount":35,"installments":0}'))
          ->> 'vault_card_id' || '/' ||
          (public.fz_test_tx((select (v ->> 'id')::uuid from fz_res where k = 'p1')) ->> 'installments') || '/' ||
          (public.fz_test_tx((select (v ->> 'id')::uuid from fz_res where k = 'p1')) ->> 'budget_id'),
  public.fz_tid('e1')::text || '/3/' || public.fz_tid('ba')::text,
  'card purchase edit keeps vault card, budget and installments (0 means unchanged)');
select is(public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'p1'), public.fz_tu('{"amount":35,"installments":12}')) ->> 'installments',
  '12', 'card purchase edit accepts a new installments value');
select is(public.fz_test_acc(public.fz_tid('a5')), 580::numeric, 'card purchase edits never move cash');

-- ---------------------------------------------------------------------------------------------
-- Household updates: target period find-or-create (Bogota) and FZ423 on the OLD and TARGET period.
-- ---------------------------------------------------------------------------------------------

insert into fz_res select 'hu', public.fz_create_transaction(public.fz_thu());
select is(public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'hu'), public.fz_thu('{"date":"2026-08-20T15:00:00Z"}')) ->> 'period_id',
  (select v ->> 'period_id' from fz_res where k = 'hu'), 'editing the date inside the month keeps the period');

insert into fz_res select 'hu2', public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'hu'),
  public.fz_thu('{"date":"2026-09-05T15:00:00Z"}'));
select isnt((select v ->> 'period_id' from fz_res where k = 'hu2'), (select v ->> 'period_id' from fz_res where k = 'hu'),
  'moving the date to September links the (auto-created) September period (RPC-9)');

-- Boundary on update: 2026-10-01 04:30 UTC is still September in Bogota.
select is(public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'hu'), public.fz_thu('{"date":"2026-10-01T04:30:00Z"}')) ->> 'period_id',
  (select v ->> 'period_id' from fz_res where k = 'hu2'), 'update month boundary: 2026-10-01 04:30 UTC stays in September (Bogota)');

reset role;
select is((select count(*)::int from public.finanzapp_periods where household_id = public.fz_tid('f1') and year = 2026 and month in (8, 9)), 2,
  'August and September periods exist once each');
update public.finanzapp_periods set status = 'settled' where household_id = public.fz_tid('f1') and year = 2026 and month = 8;
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;

select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_thu('{"date":"2026-08-15T15:00:00Z"}')) $$, (select v ->> 'id' from fz_res where k = 'hu')),
  'FZ423', null, 'moving a transaction into a settled period (target date) raises FZ423');
select is((public.fz_test_tx((select (v ->> 'id')::uuid from fz_res where k = 'hu')) ->> 'period_id'), (select v ->> 'period_id' from fz_res where k = 'hu2'),
  'the rejected move left the transaction in September');

reset role;
update public.finanzapp_periods set status = 'settled' where household_id = public.fz_tid('f1') and year = 2026 and month = 9;
set local role authenticated;
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_thu('{"date":"2026-10-02T15:00:00Z"}')) $$, (select v ->> 'id' from fz_res where k = 'hu')),
  'FZ423', null, 'editing a transaction that sits in a settled period (old date) raises FZ423');
select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'hu')),
  'FZ423', null, 'deleting a transaction in a settled period raises FZ423');
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_thu('{"date":"2026-11-10T15:00:00Z"}')) $$, (select v ->> 'id' from fz_res where k = 'hu')),
  'FZ423', null, 'moving OUT of a settled period to an open month is also rejected (old period check)');

reset role;
update public.finanzapp_periods set status = 'locked' where household_id = public.fz_tid('f1') and year = 2026 and month = 9;
set local role authenticated;
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_thu('{"date":"2026-10-02T15:00:00Z"}')) $$, (select v ->> 'id' from fz_res where k = 'hu')),
  'FZ423', null, 'a locked period behaves exactly like a settled one');

reset role;
update public.finanzapp_periods set status = 'open' where household_id = public.fz_tid('f1') and year = 2026 and month = 9;
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select lives_ok(format($$ select public.fz_update_transaction('%s', public.fz_thu('{"date":"2026-09-09T15:00:00Z"}')) $$, (select v ->> 'id' from fz_res where k = 'hu')),
  'after reopening September, the same edit succeeds');

-- The household partner can read but cannot edit or delete (owner of the account only, Go parity).
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
select throws_ok(format($$ select public.fz_update_transaction('%s', public.fz_thu()) $$, (select v ->> 'id' from fz_res where k = 'hu')),
  'FZ404', null, 'partner B cannot edit A household transaction');
select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'hu')),
  'FZ404', null, 'partner B cannot delete A household transaction');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);

-- ---------------------------------------------------------------------------------------------
-- fz_delete_transaction (pocket reversal parity: income subtracts, expense adds, transfers untouched).
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'a5_0', to_jsonb(public.fz_test_acc(public.fz_tid('a5')));
insert into fz_res select 'a6_0', to_jsonb(public.fz_test_acc(public.fz_tid('a6')));

insert into fz_res select 'd1', public.fz_create_transaction(public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'amount', 40)));
select lives_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'd1')), 'A deletes an expense');
select is(public.fz_test_acc(public.fz_tid('a5')), (select (v #>> '{}')::numeric from fz_res where k = 'a5_0'),
  'deleting the expense restores the balance (trigger)');
select is((select count(*)::int from public.finanzapp_transactions where id = (select (v ->> 'id')::uuid from fz_res where k = 'd1')), 0,
  'the deleted row is gone');

insert into fz_res select 'd2', public.fz_create_transaction(public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'type', 'income', 'amount', 30, 'pocket_id', public.fz_tid('ac'))));
select is(public.fz_test_pkt(public.fz_tid('ac')), 100::numeric, 'd2: creating an income with a pocket leaves the pocket at 100');
select lives_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'd2')), 'A deletes the income that references the pocket');
select is(public.fz_test_pkt(public.fz_tid('ac')), 70::numeric, 'deleting an income subtracts it from the pocket (Go parity: 100 - 30)');
select is(public.fz_test_acc(public.fz_tid('a5')), (select (v #>> '{}')::numeric from fz_res where k = 'a5_0'), 'the balance is restored too');

insert into fz_res select 'd3', public.fz_create_transaction(public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'amount', 20, 'pocket_id', public.fz_tid('ac'))));
select lives_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'd3')), 'A deletes the expense that references the pocket');
select is(public.fz_test_pkt(public.fz_tid('ac')), 90::numeric, 'deleting an expense adds it back to the pocket (Go parity: 70 + 20)');

insert into fz_res select 'd4', public.fz_create_transaction(
  public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'type', 'transfer', 'amount', 100,
                                  'destination_account_id', public.fz_tid('a6'), 'pocket_id', public.fz_tid('ac'))));
select lives_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'd4')), 'A deletes a transfer');
select is(public.fz_test_acc(public.fz_tid('a5')) || '/' || public.fz_test_acc(public.fz_tid('a6')),
  (select (v #>> '{}') from fz_res where k = 'a5_0') || '/' || (select (v #>> '{}') from fz_res where k = 'a6_0'),
  'deleting a transfer restores both accounts');
select is(public.fz_test_pkt(public.fz_tid('ac')), 90::numeric, 'a transfer delete never touches the pocket');

insert into fz_res select 'd5', public.fz_create_transaction(public.fz_tp(jsonb_build_object('account_id', public.fz_tid('a5'), 'amount', 15, 'exclude_from_balance', true)));
select lives_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'd5')), 'A deletes an excluded expense');
select is(public.fz_test_acc(public.fz_tid('a5')), (select (v #>> '{}')::numeric from fz_res where k = 'a5_0'),
  'deleting an excluded transaction leaves the balance untouched');

select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, public.fz_tid('99')), 'FZ404', null, 'deleting a missing transaction raises FZ404');
select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'bp')), 'FZ404', null,
  'A cannot delete B personal transaction');
select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'bh')), 'FZ404', null,
  'A cannot delete B household transaction');
reset role;
select is((select count(*)::int from public.finanzapp_transactions where account_id = public.fz_tid('b2')), 2, 'B transactions are all still there');
select is(public.fz_test_acc(public.fz_tid('b2')), 685::numeric, 'B balance is unchanged by every A attempt');

-- Settled period: nothing is written, the pocket reversal included (single transaction).
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status)
values (public.fz_tid('d7'), public.fz_tid('f1'), 2026, 10, '2026-10-01', '2026-10-31', 'open');
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id, period_id, pocket_id)
values (public.fz_tid('d6'), public.fz_tid('a5'), 10, 'income', 'x', 'in oct', '2026-10-10T15:00:00Z', 'household',
        public.fz_tid('f1'), public.fz_tid('d7'), public.fz_tid('ac'));
update public.finanzapp_periods set status = 'settled' where id = public.fz_tid('d7');
insert into fz_res select 'a5_1', to_jsonb(public.fz_test_acc(public.fz_tid('a5')));
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, public.fz_tid('d6')), 'FZ423', null,
  'deleting a transaction in a settled period raises FZ423');
select is(public.fz_test_pkt(public.fz_tid('ac')), 90::numeric, 'the rejected delete did not touch the pocket');
select is((select count(*)::int from public.finanzapp_transactions where id = public.fz_tid('d6')), 1, 'the transaction is still there');
select is(public.fz_test_acc(public.fz_tid('a5')), (select (v #>> '{}')::numeric from fz_res where k = 'a5_1'), 'and the balance is unchanged');

-- Atomic rollback on delete: the pocket reversal overflows numeric(15,2), so the delete is undone as a whole.
reset role;
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, pocket_id)
values (public.fz_tid('d8'), public.fz_tid('a5'), 5, 'expense', 'x', 'full pocket', '2026-05-10T15:00:00Z', 'personal', public.fz_tid('ad'));
insert into fz_res select 'a5_2', to_jsonb(public.fz_test_acc(public.fz_tid('a5')));
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, public.fz_tid('d8')), '22003', null,
  'a failing pocket reversal fails the whole delete');
select is((select count(*)::int from public.finanzapp_transactions where id = public.fz_tid('d8')), 1, 'atomic: the transaction survives');
select is(public.fz_test_acc(public.fz_tid('a5')), (select (v #>> '{}')::numeric from fz_res where k = 'a5_2'), 'atomic: the balance is unchanged');
select is(public.fz_test_pkt(public.fz_tid('ad')), 9999999999999.00::numeric, 'atomic: the pocket is unchanged');

-- ---------------------------------------------------------------------------------------------
-- Audit trail keeps working when the triggers fire from the DEFINER RPCs.
-- ---------------------------------------------------------------------------------------------
reset role;
select cmp_ok((select count(*)::int from public.finanzapp_transaction_audit_log
                where transaction_id = (select (v ->> 'id')::uuid from fz_res where k = 'u1') and action = 'UPDATE'),
  '>=', 5, 'u1 left UPDATE audit rows');
select is((select count(*)::int from public.finanzapp_transaction_audit_log
            where transaction_id = (select (v ->> 'id')::uuid from fz_res where k = 'c1') and action = 'INSERT'),
  1, 'c1 left one INSERT audit row');
select is((select count(*)::int from public.finanzapp_transaction_audit_log
            where transaction_id = (select (v ->> 'id')::uuid from fz_res where k = 'd1') and action = 'DELETE'),
  1, 'd1 left one DELETE audit row');

-- Atomic rollback of a household create: the period created first is undone with the failing insert.
set local role authenticated;
select throws_ok(format($$ select public.fz_create_transaction(public.fz_tp(jsonb_build_object('amount', 100000000000000, 'context', 'household',
                                   'household_id', '%s', 'date', '2027-03-15T15:00:00Z'))) $$, public.fz_tid('f1')),
  '22003', null, 'a failing household insert raises the numeric overflow');
reset role;
select is((select count(*)::int from public.finanzapp_periods where household_id = public.fz_tid('f1') and year = 2027 and month = 3), 0,
  'atomic: the auto-created period was rolled back with the failing transaction');

-- ---------------------------------------------------------------------------------------------
-- anon is denied at the privilege level.
-- ---------------------------------------------------------------------------------------------
set local role anon;
select throws_ok($$ select public.fz_create_transaction('{}'::jsonb) $$, '42501', null, 'anon cannot call fz_create_transaction');
select throws_ok(format($$ select public.fz_update_transaction('%s', '{}'::jsonb) $$, public.fz_tid('99')), '42501', null, 'anon cannot call fz_update_transaction');
select throws_ok(format($$ select public.fz_delete_transaction('%s') $$, public.fz_tid('99')), '42501', null, 'anon cannot call fz_delete_transaction');
select throws_ok($$ select count(*) from public.finanzapp_transactions $$, '42501', null, 'anon cannot read transactions');
reset role;

select * from finish();
rollback;
