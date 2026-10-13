-- pgTAP: transaction listing RPCs (C3.a part 3; spec RLS-2, RLS-3, RPC-14, SDA-7; design D6). Ports
-- finanzapp-backend GetTransactions, GetBudgetHistory and GetHouseholdTransactions behind
-- fz_list_transactions, fz_budget_history and fz_list_household_transactions.
-- Covers: caller-owned accounts only, filters (account, inclusive date range, budget), ordering and limit
-- clamp (default 50, max 500), the budget history rules (eligible consumption SQL, recurrent budgets limited to the
-- current Bogota month, household budgets across both members, foreign budget = empty), the household list
-- (limit 100) and the AUTHORIZATION DELTA: the household list requires ACTIVE membership (Go had no check).
begin;
select plan(57);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000009' || s)::uuid $$;
create function public.fz_test_len(p jsonb) returns integer language sql immutable as
$$ select jsonb_array_length(p) $$;
-- Ordered amounts of a result, as text (e.g. '300,200,100').
create function public.fz_test_amounts(p jsonb) returns text language sql immutable as
$$ select coalesce(string_agg(trim_scale((e ->> 'amount')::numeric)::text, ',' order by n), '')
     from jsonb_array_elements(p) with ordinality as x(e, n) $$;
-- Number of elements whose account_id is one of the given ids.
create function public.fz_test_on(p jsonb, p_ids uuid[]) returns integer language sql immutable as
$$ select count(*)::int from jsonb_array_elements(p) e where (e ->> 'account_id')::uuid = any (p_ids) $$;
grant execute on function public.fz_tid(text), public.fz_test_len(jsonb), public.fz_test_amounts(jsonb),
  public.fz_test_on(jsonb, uuid[]) to authenticated;

-- Fixtures. A and B: active household H1. C and D: pending household H2 (C is the outsider for H1).
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-list-a@example.test', 'List A'),
  (public.fz_tid('b1'), 'fz-list-b@example.test', 'List B'),
  (public.fz_tid('c1'), 'fz-list-c@example.test', 'List C'),
  (public.fz_tid('d1'), 'fz-list-d@example.test', 'List D');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active'),
  (public.fz_tid('f2'), public.fz_tid('c1'), public.fz_tid('d1'), 'pending');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A list', 'cash', 0, 1),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A budgets', 'savings', 0, 2),
  (public.fz_tid('a4'), public.fz_tid('a1'), 'A bulk', 'cash', 0, 3),
  (public.fz_tid('a5'), public.fz_tid('a1'), 'A household', 'cash', 0, 4),
  (public.fz_tid('a6'), public.fz_tid('a1'), 'A other', 'cash', 0, 5),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B cash', 'cash', 0, 1),
  (public.fz_tid('c2'), public.fz_tid('c1'), 'C cash', 'cash', 0, 1);
insert into public.finanzapp_account_vault (id, account_id, title, data, is_card, deleted_at) values
  (public.fz_tid('e1'), public.fz_tid('a3'), 'A card', '{"card_type":"credit"}', true, null);
insert into public.finanzapp_budgets (id, user_id, category, amount, period, is_recurrent, household_id) values
  (public.fz_tid('ba'), public.fz_tid('a1'), 'A accumulative', 500, 'monthly', false, null),
  (public.fz_tid('bc'), public.fz_tid('a1'), 'A recurrent', 500, 'monthly', true, null),
  (public.fz_tid('b4'), public.fz_tid('a1'), 'H1 accumulative', 500, 'monthly', false, public.fz_tid('f1')),
  (public.fz_tid('b5'), public.fz_tid('a1'), 'H1 recurrent', 500, 'monthly', true, public.fz_tid('f1')),
  (public.fz_tid('bd'), public.fz_tid('c1'), 'C budget', 500, 'monthly', false, null);

-- General list on a2 (+ one row on a6): 06-01 400, 03-05 200, 01-10 100 and a same-instant pair (500, 600).
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, created_at) values
  (public.fz_tid('01'), public.fz_tid('a2'), 100, 'expense', 'Food', 'jan', '2026-01-10T12:00:00Z', 'personal', '2026-01-10T12:00:00Z'),
  (public.fz_tid('02'), public.fz_tid('a2'), 200, 'income',  'Pay',  'mar', '2026-03-05T12:00:00Z', 'personal', '2026-03-05T12:00:00Z'),
  (public.fz_tid('03'), public.fz_tid('a6'), 300, 'expense', 'Food', 'apr', '2026-04-20T12:00:00Z', 'personal', '2026-04-20T12:00:00Z'),
  (public.fz_tid('04'), public.fz_tid('a2'), 400, 'expense', 'Food', 'jun', '2026-06-01T12:00:00Z', 'personal', '2026-06-01T12:00:00Z'),
  (public.fz_tid('05'), public.fz_tid('a2'), 500, 'expense', 'Food', 'tie 1', '2026-07-01T12:00:00Z', 'personal', '2026-07-01T12:00:01Z'),
  (public.fz_tid('06'), public.fz_tid('a2'), 600, 'expense', 'Food', 'tie 2', '2026-07-01T12:00:00Z', 'personal', '2026-07-01T12:00:02Z');

-- Budget ba (accumulative, personal) on a3. Eligible: 10, 20 and the card purchase 70 (the Go SQL has no
-- paid_with_credit_card filter). Not eligible: income, internal transfer, canonical card payment, household context.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id, budget_id,
                                           is_internal_transfer, vault_card_id, paid_with_credit_card) values
  (public.fz_tid('11'), public.fz_tid('a3'), 10, 'expense', 'Food', 'ba e1', '2026-01-05T12:00:00Z', 'personal', null, public.fz_tid('ba'), false, null, false),
  (public.fz_tid('12'), public.fz_tid('a3'), 20, 'expense', 'Food', 'ba e2', '2026-02-05T12:00:00Z', 'personal', null, public.fz_tid('ba'), false, null, false),
  (public.fz_tid('13'), public.fz_tid('a3'), 30, 'income',  'Pay',  'ba income', '2026-02-06T12:00:00Z', 'personal', null, public.fz_tid('ba'), false, null, false),
  (public.fz_tid('14'), public.fz_tid('a3'), 40, 'expense', 'Food', 'ba internal', '2026-02-07T12:00:00Z', 'personal', null, public.fz_tid('ba'), true, null, false),
  (public.fz_tid('15'), public.fz_tid('a3'), 50, 'expense', 'Pago Tarjeta', 'ba payment', '2026-02-08T12:00:00Z', 'personal', null, public.fz_tid('ba'), false, public.fz_tid('e1'), false),
  (public.fz_tid('16'), public.fz_tid('a3'), 60, 'expense', 'Food', 'ba household ctx', '2026-02-09T12:00:00Z', 'household', public.fz_tid('f1'), public.fz_tid('ba'), false, null, false),
  (public.fz_tid('17'), public.fz_tid('a3'), 70, 'expense', 'Compras', 'ba card purchase', '2026-02-10T12:00:00Z', 'personal', null, public.fz_tid('ba'), false, public.fz_tid('e1'), true);
-- Recurrent budget bc: first instant of the current Bogota month (counts), one second before it, and now().
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, budget_id) values
  (public.fz_tid('21'), public.fz_tid('a3'), 5, 'expense', 'Food', 'bc month start', public.fz_bogota_month_start(now()), 'personal', public.fz_tid('bc')),
  (public.fz_tid('22'), public.fz_tid('a3'), 6, 'expense', 'Food', 'bc prev month', public.fz_bogota_month_start(now()) - interval '1 second', 'personal', public.fz_tid('bc')),
  (public.fz_tid('23'), public.fz_tid('a3'), 7, 'expense', 'Food', 'bc now', now(), 'personal', public.fz_tid('bc'));
-- Household budgets bh/br: rows of both members; C is not a member of H1.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id, budget_id) values
  (public.fz_tid('31'), public.fz_tid('a3'), 1, 'expense', 'Home', 'bh A', '2026-02-01T12:00:00Z', 'household', public.fz_tid('f1'), public.fz_tid('b4')),
  (public.fz_tid('32'), public.fz_tid('b2'), 2, 'expense', 'Home', 'bh B', '2026-02-02T12:00:00Z', 'household', public.fz_tid('f1'), public.fz_tid('b4')),
  (public.fz_tid('33'), public.fz_tid('c2'), 3, 'expense', 'Home', 'bh C', '2026-02-03T12:00:00Z', 'personal', null, public.fz_tid('b4')),
  (public.fz_tid('34'), public.fz_tid('b2'), 4, 'expense', 'Home', 'br B now', now() + interval '1 second', 'household', public.fz_tid('f1'), public.fz_tid('b5')),
  (public.fz_tid('35'), public.fz_tid('a3'), 8, 'expense', 'Home', 'br A old', '2025-01-02T12:00:00Z', 'household', public.fz_tid('f1'), public.fz_tid('b5')),
  (public.fz_tid('36'), public.fz_tid('c2'), 9, 'expense', 'Own', 'bx C', '2026-02-03T12:00:00Z', 'personal', null, public.fz_tid('bd'));
-- 120 older household rows across both members (household list cap of 100) and 600 old personal rows (limit clamp).
insert into public.finanzapp_transactions (account_id, amount, type, category, description, date, context, household_id)
select case when g % 2 = 0 then public.fz_tid('a5') else public.fz_tid('b2') end, 1, 'expense', 'Home', 'hh ' || g,
       timestamptz '2025-06-01 12:00:00+00' + (g || ' minutes')::interval, 'household', public.fz_tid('f1')
  from generate_series(1, 120) g;
insert into public.finanzapp_transactions (account_id, amount, type, category, description, date, context)
select public.fz_tid('a4'), 1, 'expense', 'Bulk', 'bulk ' || g, timestamptz '2024-01-01 00:00:00+00' + (g || ' minutes')::interval, 'personal'
  from generate_series(1, 600) g;

-- Catalog (superuser).
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_transactions', 'fz_budget_history', 'fz_list_household_transactions')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  3, 'the three list RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_list_transactions', 'fz_budget_history', 'fz_list_household_transactions')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'the list RPCs have no PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_transactions', 'fz_budget_history', 'fz_list_household_transactions')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no list RPC takes a caller identity parameter');

-- ---------------------------------------------------------------------------------------------
-- fz_list_transactions as A (personal list: accounts owned by the caller only).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;

select is(public.fz_test_len(public.fz_list_transactions()), 50, 'no limit: the default page is 50 rows');
select is(public.fz_test_len(public.fz_list_transactions(p_limit => 0)), 50, 'limit 0 falls back to 50');
select is(public.fz_test_len(public.fz_list_transactions(p_limit => -3)), 50, 'a negative limit falls back to 50');
select is(public.fz_test_len(public.fz_list_transactions(p_limit => 1000)), 500, 'limit 1000 is clamped to 500');
select is(public.fz_test_len(public.fz_list_transactions(p_limit => 500)), 500, 'limit 500 is allowed');
select is(public.fz_test_len(public.fz_list_transactions(p_limit => 7)), 7, 'an explicit limit of 7 is honoured');

select is(public.fz_test_amounts(public.fz_list_transactions(p_account_id => public.fz_tid('a2'))), '600,500,400,200,100',
  'account filter: newest first, the same-instant pair ordered by created_at desc');
select is(public.fz_test_amounts(public.fz_list_transactions(p_account_id => public.fz_tid('a6'))), '300', 'account filter on another own account');
select is(public.fz_test_amounts(public.fz_list_transactions(p_account_id => public.fz_tid('a2'), p_limit => 2)), '600,500',
  'limit keeps the newest rows');
select is(public.fz_test_amounts(public.fz_list_transactions(p_start => '2026-03-05T12:00:00Z', p_end => '2026-04-20T12:00:00Z')),
  '300,200', 'the date range is inclusive at both ends (a2 and a6 rows)');
select is(public.fz_test_amounts(public.fz_list_transactions(p_account_id => public.fz_tid('a2'), p_start => '2026-06-01T12:00:00Z')),
  '600,500,400', 'start only (inclusive)');
select is(public.fz_test_amounts(public.fz_list_transactions(p_account_id => public.fz_tid('a2'), p_end => '2026-01-10T12:00:00Z')),
  '100', 'end only (inclusive)');
select is(public.fz_test_amounts(public.fz_list_transactions(p_account_id => public.fz_tid('a2'), p_start => '2030-01-01T00:00:00Z')),
  '', 'an empty range returns an empty array, not null');
select is(public.fz_list_transactions(p_account_id => public.fz_tid('a2'), p_start => '2030-01-01T00:00:00Z'), '[]'::jsonb,
  'the empty result is the JSON array []');

-- Ownership: only accounts of the caller. A can READ B household rows through the table policy, but the list is
-- account-owner scoped (Go parity).
select is(public.fz_test_on(public.fz_list_transactions(p_start => '2026-01-01T00:00:00Z', p_limit => 500),
                            array[public.fz_tid('b2'), public.fz_tid('c2')]), 0,
  'the personal list never returns rows of another user, not even household partner rows');
select is(public.fz_list_transactions(p_account_id => public.fz_tid('b2')), '[]'::jsonb, 'filtering by a partner account returns nothing');
select is(public.fz_list_transactions(p_account_id => public.fz_tid('c2')), '[]'::jsonb, 'filtering by a foreign account returns nothing');

-- JSON shape of Go domain.Transaction.
select is((select count(*)::int from jsonb_object_keys((public.fz_list_transactions(p_account_id => public.fz_tid('a6')) -> 0))), 20,
  'each element carries the 20 transaction fields');
select is(jsonb_typeof(public.fz_list_transactions(p_account_id => public.fz_tid('a6')) -> 0 -> 'amount'), 'number', 'amount is a JSON number');
select is(public.fz_list_transactions(p_account_id => public.fz_tid('a6')) -> 0 ->> 'id', public.fz_tid('03')::text, 'the id is returned');

-- budget_id routes to the budget history and ignores the other filters (Go handler).
select is(public.fz_list_transactions(p_budget_id => public.fz_tid('ba'), p_account_id => public.fz_tid('c2'), p_start => '2030-01-01T00:00:00Z'),
  public.fz_budget_history(public.fz_tid('ba')), 'budget_id switches to the budget history and ignores account and date filters');

-- ---------------------------------------------------------------------------------------------
-- fz_budget_history.
-- ---------------------------------------------------------------------------------------------
select is(public.fz_test_amounts(public.fz_budget_history(public.fz_tid('ba'))), '70,20,10',
  'accumulative budget: eligible expenses only (no income, internal transfer, canonical payment or household context)');
select is(public.fz_test_amounts(public.fz_budget_history(public.fz_tid('ba'), 2)), '70,20', 'history limit keeps the newest rows');
select is(public.fz_test_amounts(public.fz_budget_history(public.fz_tid('bc'))), '7,5',
  'recurrent budget: only the current Bogota month (month start inclusive, one second before excluded)');
select is(public.fz_test_amounts(public.fz_budget_history(public.fz_tid('b4'))), '2,1',
  'household budget: rows of both members, never a non-member row');
select is(public.fz_test_amounts(public.fz_budget_history(public.fz_tid('b5'))), '4', 'household recurrent budget: current month only');
select is(public.fz_budget_history(public.fz_tid('bd')), '[]'::jsonb, 'a foreign budget yields an empty list (no leak, no 403)');
select is(public.fz_budget_history(public.fz_tid('99')), '[]'::jsonb, 'an unknown budget yields an empty list');
select is(public.fz_test_len(public.fz_budget_history(public.fz_tid('ba'), 1000)), 3, 'history limit above the rows is harmless');

-- B (active household partner), C (outsider).
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
select is(public.fz_test_amounts(public.fz_budget_history(public.fz_tid('b4'))), '2,1', 'B (active member) sees the household budget history');
select is(public.fz_test_amounts(public.fz_budget_history(public.fz_tid('b5'))), '4', 'B sees the household recurrent history');
select is(public.fz_budget_history(public.fz_tid('ba')), '[]'::jsonb, 'B never sees the personal budget history of A');
select is(public.fz_test_amounts(public.fz_list_transactions(p_budget_id => public.fz_tid('b4'))), '2,1',
  'the list RPC with budget_id returns the same household history for B');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('c1')), true);
select is(public.fz_budget_history(public.fz_tid('b4')), '[]'::jsonb, 'outsider C sees nothing of the household budget');
select is(public.fz_test_amounts(public.fz_budget_history(public.fz_tid('bd'))), '9', 'C sees the history of their own budget');

-- Delta: a former member (closed household) loses the household budget history (Go kept it for any status).
reset role;
update public.finanzapp_households set status = 'closed' where id = public.fz_tid('f1');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
set local role authenticated;
select is(public.fz_budget_history(public.fz_tid('b4')), '[]'::jsonb, 'after the household is closed, B no longer sees the household budget history');
reset role;
update public.finanzapp_households set status = 'active' where id = public.fz_tid('f1');

-- ---------------------------------------------------------------------------------------------
-- fz_list_household_transactions: requires ACTIVE membership (authorization delta vs Go).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select is(public.fz_test_len(public.fz_list_household_transactions(public.fz_tid('f1'))), 100, 'an active member gets the 100 newest household rows');
select is(public.fz_list_household_transactions(public.fz_tid('f1')) -> 0 ->> 'id', public.fz_tid('34')::text, 'the newest household row comes first');
select ok(public.fz_test_on(public.fz_list_household_transactions(public.fz_tid('f1')), array[public.fz_tid('b2')]) > 0
          and public.fz_test_on(public.fz_list_household_transactions(public.fz_tid('f1')), array[public.fz_tid('a5'), public.fz_tid('a3')]) > 0,
  'the household list mixes the rows of both members');
select is((select count(*)::int from jsonb_array_elements(public.fz_list_household_transactions(public.fz_tid('f1'))) e
            where (e ->> 'household_id') is distinct from public.fz_tid('f1')::text), 0,
  'only rows of the requested household are returned');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
select is(public.fz_test_len(public.fz_list_household_transactions(public.fz_tid('f1'))), 100, 'the partner B reads the same household list');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('c1')), true);
select throws_ok(format($$ select public.fz_list_household_transactions('%s') $$, public.fz_tid('f1')), 'FZ403', null,
  'DELTA: an authenticated non-member gets FZ403 (Go returned the rows to anyone)');
select throws_ok(format($$ select public.fz_list_household_transactions('%s') $$, public.fz_tid('f2')), 'FZ403', null,
  'the admin of a PENDING household is not an active member: FZ403');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('d1')), true);
select throws_ok(format($$ select public.fz_list_household_transactions('%s') $$, public.fz_tid('f2')), 'FZ403', null,
  'a pending invitee cannot list the pending household: FZ403');
select throws_ok(format($$ select public.fz_list_household_transactions('%s') $$, public.fz_tid('f1')), 'FZ403', null,
  'a pending invitee cannot list another household: FZ403');
select throws_ok(format($$ select public.fz_list_household_transactions('%s') $$, public.fz_tid('99')), 'FZ403', null,
  'an unknown household raises FZ403');
select throws_ok($$ select public.fz_list_household_transactions(null) $$, 'FZ403', null, 'a null household raises FZ403');

reset role;
update public.finanzapp_households set status = 'closed' where id = public.fz_tid('f1');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
set local role authenticated;
select throws_ok(format($$ select public.fz_list_household_transactions('%s') $$, public.fz_tid('f1')), 'FZ403', null,
  'a former member (closed household) gets FZ403');
reset role;
update public.finanzapp_households set status = 'active' where id = public.fz_tid('f1');

-- No session identity and anon.
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_list_transactions() $$, 'FZ401', null, 'fz_list_transactions without auth.uid() raises FZ401');
select throws_ok(format($$ select public.fz_budget_history('%s') $$, public.fz_tid('ba')), 'FZ401', null, 'fz_budget_history without auth.uid() raises FZ401');
select throws_ok(format($$ select public.fz_list_household_transactions('%s') $$, public.fz_tid('f1')), 'FZ401', null,
  'fz_list_household_transactions without auth.uid() raises FZ401');
reset role;
set local role anon;
select throws_ok($$ select public.fz_list_transactions() $$, '42501', null, 'anon cannot call fz_list_transactions');
select throws_ok(format($$ select public.fz_budget_history('%s') $$, public.fz_tid('ba')), '42501', null, 'anon cannot call fz_budget_history');
select throws_ok(format($$ select public.fz_list_household_transactions('%s') $$, public.fz_tid('f1')), '42501', null,
  'anon cannot call fz_list_household_transactions');
reset role;

select * from finish();
rollback;
