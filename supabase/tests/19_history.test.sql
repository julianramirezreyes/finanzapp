-- pgTAP: personal history and yearly summary RPCs (C8.a; spec RPC-14, RLS-2, RLS-5; design D4/D6).
-- Ports finanzapp-backend transaction_service.go GetPersonalHistory / GetYearlySummary (GET /history/personal and
-- GET /history/yearly-summary) behind fz_personal_history(month, year) and fz_yearly_summary(year).
-- Covers: caller-owned accounts only (soft-deleted accounts included, partner rows never), Bogota calendar month and
-- year boundaries (UTC-5, no DST), every flag Go applies (card purchases and exclude_from_balance leave the expense
-- figures, income ignores both flags, transfers only count in movements x2, internal flag is NOT a filter), the
-- personal / household split, ordering, the null defaults (current Bogota month / year), validation (FZ400),
-- cross-user isolation, no identity parameter, anon denial and the SECURITY DEFINER catalog discipline.
begin;
select plan(85);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000019' || s)::uuid $$;
create function public.fz_test_len(p jsonb) returns integer language sql immutable as
$$ select jsonb_array_length(p) $$;
-- Ordered amounts of a transaction array, as text (e.g. '6,5').
create function public.fz_test_amounts(p jsonb) returns text language sql immutable as
$$ select coalesce(string_agg(trim_scale((e ->> 'amount')::numeric)::text, ',' order by n), '')
     from jsonb_array_elements(p) with ordinality as x(e, n) $$;
create function public.fz_test_keys(p jsonb) returns text[] language sql immutable as
$$ select array_agg(k order by k) from jsonb_object_keys(p) as k $$;
grant execute on function public.fz_tid(text), public.fz_test_len(jsonb), public.fz_test_amounts(jsonb),
  public.fz_test_keys(jsonb) to authenticated;

-- Fixtures. A and B share the active household f1. C has data only "now". D has nothing.
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-hist-a@example.test', 'Hist A'),
  (public.fz_tid('b1'), 'fz-hist-b@example.test', 'Hist B'),
  (public.fz_tid('c1'), 'fz-hist-c@example.test', 'Hist C'),
  (public.fz_tid('d1'), 'fz-hist-d@example.test', 'Hist D');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, deleted_at) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A cash', 'cash', 0, null),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A savings', 'savings', 0, null),
  (public.fz_tid('a4'), public.fz_tid('a1'), 'A deleted', 'cash', 0, '2026-02-01'),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B cash', 'cash', 0, null),
  (public.fz_tid('c2'), public.fz_tid('c1'), 'C cash', 'cash', 0, null);

-- User A, May 2026 (mid-month UTC noon: no boundary effects).
insert into public.finanzapp_transactions
  (id, account_id, amount, type, category, description, date, context, household_id, destination_account_id,
   paid_with_credit_card, exclude_from_balance, is_internal_transfer) values
  (public.fz_tid('01'), public.fz_tid('a2'), 1000, 'income',   'Pay',  'income',               '2026-05-10T12:00:00Z', 'personal',  null,                 null,                   false, false, false),
  (public.fz_tid('02'), public.fz_tid('a2'),   50, 'income',   'Pay',  'household income',     '2026-05-11T12:00:00Z', 'household', public.fz_tid('f1'), null,                   false, false, false),
  (public.fz_tid('03'), public.fz_tid('a2'),  300, 'expense',  'Food', 'personal expense',     '2026-05-12T12:00:00Z', 'personal',  null,                 null,                   false, false, false),
  (public.fz_tid('04'), public.fz_tid('a2'),  120, 'expense',  'Food', 'household expense',    '2026-05-13T12:00:00Z', 'household', public.fz_tid('f1'), null,                   false, false, false),
  (public.fz_tid('05'), public.fz_tid('a2'),   80, 'expense',  'Food', 'card purchase',        '2026-05-14T12:00:00Z', 'personal',  null,                 null,                   true,  false, false),
  (public.fz_tid('06'), public.fz_tid('a2'),   70, 'expense',  'Food', 'excluded from balance','2026-05-15T12:00:00Z', 'personal',  null,                 null,                   false, true,  false),
  (public.fz_tid('07'), public.fz_tid('a2'),  500, 'transfer', 'Move', 'transfer',             '2026-05-16T12:00:00Z', 'personal',  null,                 public.fz_tid('a3'),    false, false, false),
  (public.fz_tid('08'), public.fz_tid('a2'),  300, 'income',   'Pay',  'internal income',      '2026-05-17T12:00:00Z', 'personal',  null,                 null,                   false, false, true),
  (public.fz_tid('09'), public.fz_tid('a2'),   15, 'income',   'Pay',  'excluded income',      '2026-05-18T12:00:00Z', 'personal',  null,                 null,                   false, true,  false),
  (public.fz_tid('0a'), public.fz_tid('a4'),    7, 'income',   'Pay',  'deleted account row',  '2026-05-19T12:00:00Z', 'personal',  null,                 null,                   false, false, false);
-- Bogota month boundaries (UTC-5 all year).
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context) values
  (public.fz_tid('11'), public.fz_tid('a2'), 11, 'income', 'Pay', '2026-05-31 23:30 Bogota',     '2026-06-01T04:30:00Z', 'personal'),
  (public.fz_tid('12'), public.fz_tid('a2'), 22, 'income', 'Pay', '2026-06-01 00:00 Bogota',     '2026-06-01T05:00:00Z', 'personal'),
  (public.fz_tid('13'), public.fz_tid('a2'), 33, 'income', 'Pay', '2026-04-30 23:59:59 Bogota',  '2026-05-01T04:59:59Z', 'personal'),
  (public.fz_tid('14'), public.fz_tid('a2'), 44, 'income', 'Pay', '2026-05-01 00:00 Bogota',     '2026-05-01T05:00:00Z', 'personal');
-- Bogota year boundaries.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context) values
  (public.fz_tid('21'), public.fz_tid('a2'), 101, 'income', 'Pay', '2025-12-31 23:30 Bogota',    '2026-01-01T04:30:00Z', 'personal'),
  (public.fz_tid('22'), public.fz_tid('a2'), 202, 'income', 'Pay', '2026-01-01 00:00 Bogota',    '2026-01-01T05:00:00Z', 'personal'),
  (public.fz_tid('23'), public.fz_tid('a2'), 303, 'income', 'Pay', '2024-12-31 23:59:59 Bogota', '2025-01-01T04:59:59Z', 'personal'),
  (public.fz_tid('24'), public.fz_tid('a2'), 404, 'income', 'Pay', '2025-01-01 00:00 Bogota',    '2025-01-01T05:00:00Z', 'personal'),
  (public.fz_tid('25'), public.fz_tid('a2'), 505, 'income', 'Pay', '2026-12-31 23:30 Bogota',    '2027-01-01T04:30:00Z', 'personal');
-- Same-instant pair (March 2026): created_at breaks the tie, newest first.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, created_at) values
  (public.fz_tid('31'), public.fz_tid('a2'), 5, 'income', 'Pay', 'tie 1', '2026-03-10T12:00:00Z', 'personal', '2026-03-10T12:00:01Z'),
  (public.fz_tid('32'), public.fz_tid('a2'), 6, 'income', 'Pay', 'tie 2', '2026-03-10T12:00:00Z', 'personal', '2026-03-10T12:00:02Z');
-- User B, May 2026 (own and household rows must never reach A).
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id) values
  (public.fz_tid('41'), public.fz_tid('b2'), 9999, 'income',  'Pay',  'B income',           '2026-05-10T12:00:00Z', 'personal',  null),
  (public.fz_tid('42'), public.fz_tid('b2'),  888, 'expense', 'Food', 'B personal expense', '2026-05-11T12:00:00Z', 'personal',  null),
  (public.fz_tid('43'), public.fz_tid('b2'),  777, 'expense', 'Food', 'B household expense','2026-05-12T12:00:00Z', 'household', public.fz_tid('f1'));
-- User C: one income right now (null defaults).
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context) values
  (public.fz_tid('51'), public.fz_tid('c2'), 1, 'income', 'Pay', 'C now', now(), 'personal');

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_personal_history', 'fz_yearly_summary')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  2, 'the 2 history RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname in ('fz_personal_history', 'fz_yearly_summary')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no history RPC has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_personal_history', 'fz_yearly_summary')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no history RPC takes a caller identity parameter');
select is((select p.proargnames from pg_proc p where p.proname = 'fz_personal_history' and p.pronamespace = 'public'::regnamespace),
  array['p_month', 'p_year']::text[], 'fz_personal_history takes only (p_month, p_year)');
select is((select p.proargnames from pg_proc p where p.proname = 'fz_yearly_summary' and p.pronamespace = 'public'::regnamespace),
  array['p_year']::text[], 'fz_yearly_summary takes only (p_year)');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_transactions'),
  1, 'finanzapp_transactions still has exactly one policy: history adds no table access');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_transactions', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_transactions', 'delete'),
  'the client still has no write privilege on finanzapp_transactions');

-- ---------------------------------------------------------------------------------------------
-- Act as A: personal history.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'may', public.fz_personal_history(5, 2026);
select is(public.fz_test_keys((select v from fz_res where k = 'may')),
  array['balance', 'count', 'expense_household', 'expense_personal', 'movements', 'total_expense', 'total_income', 'transactions']::text[],
  'the personal history carries exactly the 8 Go keys');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'may'), 1427::numeric,
  'total_income May = 1000 + 50 + 300 (internal flag is not a filter) + 15 (exclude flag ignored on income) + 7 (deleted account) + 11 + 44 boundary rows');
select is((select (v ->> 'total_expense')::numeric from fz_res where k = 'may'), 420::numeric,
  'total_expense May = 300 + 120 (card purchase 80 and exclude_from_balance 70 are outside)');
select is((select (v ->> 'expense_personal')::numeric from fz_res where k = 'may'), 300::numeric, 'expense_personal = the personal context expense only');
select is((select (v ->> 'expense_household')::numeric from fz_res where k = 'may'), 120::numeric, 'expense_household = the household context expense only');
select is((select (v ->> 'movements')::numeric from fz_res where k = 'may'), 2847::numeric,
  'movements = income 1427 + counted expense 420 + 2 x transfer 500');
select is((select (v ->> 'balance')::numeric from fz_res where k = 'may'), 1007::numeric, 'balance = total_income - total_expense');
select is((select (v ->> 'count')::int from fz_res where k = 'may'), 12,
  'count = every row of the month, including the rows the expense figures leave out (12)');
select is(public.fz_test_len((select v -> 'transactions' from fz_res where k = 'may')), 12, 'the transactions array has the same 12 rows');
select is(jsonb_typeof((select v -> 'count' from fz_res where k = 'may')), 'number', 'count is a JSON number (Dart reads it as int)');
select is(public.fz_test_keys((select v -> 'transactions' -> 0 from fz_res where k = 'may')),
  array['account_id', 'amount', 'budget_id', 'category', 'context', 'created_at', 'credit_card_account_id', 'date',
        'description', 'destination_account_id', 'exclude_from_balance', 'household_id', 'id', 'installments',
        'is_internal_transfer', 'paid_with_credit_card', 'period_id', 'pocket_id', 'type', 'vault_card_id']::text[],
  'each transaction has the 20 Go domain.Transaction keys');
select is((select v -> 'transactions' -> 0 ->> 'description' from fz_res where k = 'may'), '2026-05-31 23:30 Bogota',
  'the newest row of May comes first (date desc)');
select is((select v -> 'transactions' -> 11 ->> 'description' from fz_res where k = 'may'), '2026-05-01 00:00 Bogota',
  'the oldest row of May comes last (the first instant of the month in Bogota)');

-- Bogota month boundaries.
insert into fz_res select 'jun', public.fz_personal_history(6, 2026);
insert into fz_res select 'apr', public.fz_personal_history(4, 2026);
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'jun'), 22::numeric,
  'June = only the row at 00:00 Bogota on June 1 (05:00 UTC); 04:30 UTC is still May');
select is((select (v ->> 'count')::int from fz_res where k = 'jun'), 1, 'June holds exactly one row');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'apr'), 33::numeric,
  'April = the row at 23:59:59 Bogota on April 30 (04:59:59 UTC on May 1)');
select is((select (v ->> 'count')::int from fz_res where k = 'apr'), 1, 'April holds exactly one row');
select ok((select v -> 'transactions' from fz_res where k = 'may') @> '[{"description": "2026-05-31 23:30 Bogota"}]'::jsonb
          and (select v -> 'transactions' from fz_res where k = 'may') @> '[{"description": "2026-05-01 00:00 Bogota"}]'::jsonb,
  'May holds both its Bogota edges: 23:30 on May 31 (04:30 UTC June 1) and 00:00 on May 1 (05:00 UTC)');
select ok(not ((select v -> 'transactions' from fz_res where k = 'may') @> '[{"description": "2026-04-30 23:59:59 Bogota"}]'::jsonb)
          and not ((select v -> 'transactions' from fz_res where k = 'may') @> '[{"description": "2026-06-01 00:00 Bogota"}]'::jsonb),
  'May holds neither the April 30 23:59:59 nor the June 1 00:00 Bogota rows');

-- Dec 31 / Jan 1 edges through the monthly view.
insert into fz_res select 'dec25', public.fz_personal_history(12, 2025);
insert into fz_res select 'jan26', public.fz_personal_history(1, 2026);
insert into fz_res select 'dec26', public.fz_personal_history(12, 2026);
insert into fz_res select 'jan27', public.fz_personal_history(1, 2027);
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'dec25'), 101::numeric,
  'December 2025 = 23:30 Bogota on Dec 31 (04:30 UTC on Jan 1, a UTC calendar would say January 2026)');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'jan26'), 202::numeric,
  'January 2026 = 00:00 Bogota on Jan 1 (05:00 UTC) only');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'dec26'), 505::numeric,
  'December 2026 = 23:30 Bogota on Dec 31 2026 (2027-01-01 04:30 UTC)');
select is((select (v ->> 'count')::int from fz_res where k = 'jan27'), 0, 'January 2027 is empty: that row is still December 2026 in Bogota');

-- Ordering and empty months.
insert into fz_res select 'mar', public.fz_personal_history(3, 2026);
select is(public.fz_test_amounts((select v -> 'transactions' from fz_res where k = 'mar')), '6,5',
  'rows with the same date come newest created_at first');
insert into fz_res select 'empty', public.fz_personal_history(8, 2026);
select is((select v from fz_res where k = 'empty'),
  '{"balance": 0, "count": 0, "movements": 0, "total_income": 0, "total_expense": 0, "expense_personal": 0,
    "expense_household": 0, "transactions": []}'::jsonb,
  'an empty month is all zeros with an empty transactions array (never null)');

-- Isolation inside the same month: B rows (and the household expense of B) never reach A.
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'may'), 1427::numeric, 'B income 9999 is not in the history of A');
select is((select (v ->> 'expense_household')::numeric from fz_res where k = 'may'), 120::numeric,
  'the household expense 777 of B (same household) is not in the history of A');

-- ---------------------------------------------------------------------------------------------
-- Yearly summary.
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'y26', public.fz_yearly_summary(2026);
insert into fz_res select 'y25', public.fz_yearly_summary(2025);
insert into fz_res select 'y24', public.fz_yearly_summary(2024);
insert into fz_res select 'y27', public.fz_yearly_summary(2027);
select is(public.fz_test_keys((select v from fz_res where k = 'y26')),
  array['balance', 'household_expense', 'household_income', 'personal_expense', 'personal_income', 'total_expense', 'total_income']::text[],
  'the yearly summary carries exactly the 7 Go keys');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'y26'), 2200::numeric,
  'total_income 2026 = every income row of the Bogota year (transfers and flags ignored; incl. the 2026-12-31 23:30 Bogota row)');
select is((select (v ->> 'personal_income')::numeric from fz_res where k = 'y26'), 2150::numeric, 'personal_income 2026 = 2200 - household income 50');
select is((select (v ->> 'household_income')::numeric from fz_res where k = 'y26'), 50::numeric, 'household_income 2026 = 50');
select is((select (v ->> 'total_expense')::numeric from fz_res where k = 'y26'), 420::numeric,
  'total_expense 2026 = 300 + 120 (card purchase and exclude_from_balance expenses are outside)');
select is((select (v ->> 'personal_expense')::numeric from fz_res where k = 'y26'), 300::numeric, 'personal_expense 2026 = 300');
select is((select (v ->> 'household_expense')::numeric from fz_res where k = 'y26'), 120::numeric, 'household_expense 2026 = 120');
select is((select (v ->> 'balance')::numeric from fz_res where k = 'y26'), 1780::numeric, 'balance 2026 = income - expense');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'y25'), 505::numeric,
  '2025 = 23:30 Bogota on Dec 31 2025 (101, 04:30 UTC Jan 1 2026) + 00:00 Bogota on Jan 1 2025 (404, 05:00 UTC)');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'y24'), 303::numeric,
  '2024 = 23:59:59 Bogota on Dec 31 2024 (04:59:59 UTC on Jan 1 2025) only');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'y27'), 0::numeric,
  '2027 is empty: the 2027-01-01 04:30 UTC row is still December 31 2026 in Bogota');
select is((select v from fz_res where k = 'y27'),
  '{"balance": 0, "total_income": 0, "total_expense": 0, "personal_income": 0, "personal_expense": 0,
    "household_income": 0, "household_expense": 0}'::jsonb,
  'an empty year is all zeros');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'y26'),
          (select sum((v ->> 'total_income')::numeric) from fz_res where k in ('jan26', 'mar', 'apr', 'may', 'jun', 'dec26')),
  'the 2026 yearly income equals the sum of its monthly incomes (no row falls between months)');

-- ---------------------------------------------------------------------------------------------
-- Validation (FZ400). Go accepted any integer and answered 200 with an empty result.
-- ---------------------------------------------------------------------------------------------
select throws_ok($$ select public.fz_personal_history(0, 2026) $$, 'FZ400', null, 'month 0 is rejected');
select throws_ok($$ select public.fz_personal_history(13, 2026) $$, 'FZ400', null, 'month 13 is rejected');
select throws_ok($$ select public.fz_personal_history(-1, 2026) $$, 'FZ400', null, 'a negative month is rejected');
select throws_ok($$ select public.fz_personal_history(5, 1899) $$, 'FZ400', null, 'a year before 1900 is rejected (personal)');
select throws_ok($$ select public.fz_personal_history(5, 2201) $$, 'FZ400', null, 'a year after 2200 is rejected (personal)');
select throws_ok($$ select public.fz_yearly_summary(1899) $$, 'FZ400', null, 'a year before 1900 is rejected (yearly)');
select throws_ok($$ select public.fz_yearly_summary(2201) $$, 'FZ400', null, 'a year after 2200 is rejected (yearly)');
select lives_ok($$ select public.fz_personal_history(1, 1900) $$, 'year 1900 is accepted');
select lives_ok($$ select public.fz_personal_history(12, 2200) $$, 'year 2200 is accepted');
select lives_ok($$ select public.fz_yearly_summary(1900) $$, 'yearly year 1900 is accepted');
select lives_ok($$ select public.fz_yearly_summary(2200) $$, 'yearly year 2200 is accepted');

-- ---------------------------------------------------------------------------------------------
-- Null defaults: current Bogota month / year (Go: server current month / year).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('c1')), true);
insert into fz_res select 'cdef', public.fz_personal_history();
insert into fz_res select 'cmonth', public.fz_personal_history(
  extract(month from now() at time zone 'America/Bogota')::int, extract(year from now() at time zone 'America/Bogota')::int);
insert into fz_res select 'cyear', public.fz_yearly_summary();
select is((select (v ->> 'count')::int from fz_res where k = 'cdef'), 1, 'no arguments = the current Bogota month and year (the row created now is in it)');
select is((select v from fz_res where k = 'cdef'), (select v from fz_res where k = 'cmonth'), 'null month and year equal the explicit current Bogota month and year');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'cyear'), 1::numeric, 'no argument yearly summary = the current Bogota year');
select is((public.fz_personal_history(null, extract(year from now() at time zone 'America/Bogota')::int) ->> 'count')::int, 1,
  'a null month with an explicit year uses the current Bogota month of that year');
select is((public.fz_personal_history(null, 2020) ->> 'count')::int, 0, 'a null month in another year finds nothing');

-- ---------------------------------------------------------------------------------------------
-- Act as B: only their own rows; identity only from the session.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
insert into fz_res select 'bmay', public.fz_personal_history(5, 2026);
insert into fz_res select 'by26', public.fz_yearly_summary(2026);
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'bmay'), 9999::numeric, 'B sees only their own income');
select is((select (v ->> 'total_expense')::numeric from fz_res where k = 'bmay'), 1665::numeric, 'B expense = 888 + 777');
select is((select (v ->> 'expense_household')::numeric from fz_res where k = 'bmay'), 777::numeric, 'B household expense is their own 777');
select is((select (v ->> 'count')::int from fz_res where k = 'bmay'), 3, 'B has exactly 3 rows in May');
select is((select (v ->> 'household_expense')::numeric from fz_res where k = 'by26'), 777::numeric, 'B yearly household expense is their own 777');
select is((select (v ->> 'total_income')::numeric from fz_res where k = 'by26'), 9999::numeric, 'B yearly income is their own');
-- Spoofing: there is no identity parameter to pass; the JWT sub is the only identity.
select throws_ok(format($$ select public.fz_personal_history(p_month => 5, p_year => 2026, p_user_id => '%s') $$, public.fz_tid('a1')),
  '42883', null, 'a spoofed p_user_id argument does not exist on fz_personal_history');
select throws_ok(format($$ select public.fz_yearly_summary(p_year => 2026, p_user_id => '%s') $$, public.fz_tid('a1')),
  '42883', null, 'a spoofed p_user_id argument does not exist on fz_yearly_summary');
select throws_ok(format($$ select public.fz_personal_history(5, 2026, '%s') $$, public.fz_tid('a1')),
  '42883', null, 'a positional third argument (user id) is not accepted either');

-- A user with data nowhere (D has a profile, no accounts): zeros, no error.
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('d1')), true);
select is((select (public.fz_personal_history(5, 2026) ->> 'count')::int), 0, 'a user without accounts gets an empty history');
select is((select (public.fz_yearly_summary(2026) ->> 'total_income')::numeric), 0::numeric, 'a user without accounts gets a zero yearly summary');
-- A session whose user has no finanzapp_users row at all behaves the same (read only, nothing to provision).
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('f9')), true);
select is((select (public.fz_personal_history(5, 2026) ->> 'count')::int), 0, 'an unprovisioned session gets an empty history');

-- ---------------------------------------------------------------------------------------------
-- Membership ended: the caller own rows stay in their own history (Go parity: only the account owner matters).
-- ---------------------------------------------------------------------------------------------
reset role;
update public.finanzapp_households set status = 'closed', closed_at = now() where id = public.fz_tid('f1');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select is((select (public.fz_personal_history(5, 2026) ->> 'expense_household')::numeric), 120::numeric,
  'after the household is closed, the own household-context expense of A is still in the history of A (Go parity)');
select is((select (public.fz_yearly_summary(2026) ->> 'household_income')::numeric), 50::numeric,
  'after the household is closed, the own household income of A is still in the yearly summary (Go parity)');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
select is((select (public.fz_personal_history(5, 2026) ->> 'expense_household')::numeric), 777::numeric,
  'and the same holds for B');

-- ---------------------------------------------------------------------------------------------
-- No session, anon, no direct table access for anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok($$ select public.fz_personal_history(5, 2026) $$, 'FZ401', null, 'personal history without a session raises FZ401');
select throws_ok($$ select public.fz_yearly_summary(2026) $$, 'FZ401', null, 'yearly summary without a session raises FZ401');
select throws_ok($$ select public.fz_personal_history() $$, 'FZ401', null, 'FZ401 comes before any default is applied');

reset role;
set local role anon;
select throws_ok($$ select public.fz_personal_history(5, 2026) $$, '42501', null, 'anon cannot call fz_personal_history');
select throws_ok($$ select public.fz_yearly_summary(2026) $$, '42501', null, 'anon cannot call fz_yearly_summary');
select throws_ok($$ select id from public.finanzapp_transactions $$, '42501', null, 'anon cannot select transactions directly');
reset role;

-- The suite left the policy count and the RPC count unchanged.
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_transactions'),
  1, 'the transactions policy count is still 1 at the end of the run');

select * from finish();
rollback;
