-- pgTAP: tax policies, grants and RPCs (C7.a part 2; spec RLS-2, RLS-5, RPC-11, RPC-12; design D4/D5/D6).
-- Ports the DATABASE half of finanzapp-backend tax_service.go: the fiscal-year aggregates wrap the legacy
-- calculate_tax_status(auth.uid(), year), the "movements" figure (income + expense + 2 x transfer) is computed in the
-- same call, the threshold row (or the Go hard-coded fallback when the year is not seeded) and the caller's custom UVT
-- travel in one atomic snapshot. The threshold / percentage / should_declare math stays in Dart (pure presentation).
-- Covers: caller identity only from auth.uid(), custom UVT upsert and validation, Bogota fiscal-year boundaries,
-- credit-card consumption guards (022/024), cross-user isolation, no direct client writes, anon denial and the
-- SECURITY DEFINER catalog discipline.
begin;
select plan(80);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000018' || s)::uuid $$;
create function public.fz_test_uvt(p_user uuid, p_year int) returns text
language sql stable security definer set search_path = '' as
$$ select uvt_value::text from public.finanzapp_user_tax_settings where user_id = p_user and year = p_year $$;
create function public.fz_test_settings_count(p_user uuid) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_user_tax_settings where user_id = p_user $$;
grant execute on function public.fz_tid(text), public.fz_test_uvt(uuid, int), public.fz_test_settings_count(uuid) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-tax-a@example.test', 'Tax A'),
  (public.fz_tid('b1'), 'fz-tax-b@example.test', 'Tax B');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, deleted_at) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A cash', 'cash', 0, null),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A credit', 'credit', 0, null),
  (public.fz_tid('a4'), public.fz_tid('a1'), 'A deleted', 'cash', 0, '2026-02-01'),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B cash', 'cash', 0, null);

-- User A, 2026 (mid-year UTC noon: the same instant in Bogota, no boundary effects).
insert into public.finanzapp_transactions
  (id, account_id, amount, type, category, description, date, context, is_internal_transfer, paid_with_credit_card,
   exclude_from_balance, destination_account_id) values
  (public.fz_tid('01'), public.fz_tid('a2'), 1000, 'income',   'Pay',  'income',                   '2026-03-05T12:00:00Z', 'personal', false, false, false, null),
  (public.fz_tid('02'), public.fz_tid('a2'),  300, 'income',   'Pay',  'internal income',          '2026-03-06T12:00:00Z', 'personal', true,  false, false, null),
  (public.fz_tid('03'), public.fz_tid('a2'),  400, 'expense',  'Food', 'plain expense',            '2026-04-01T12:00:00Z', 'personal', false, false, false, null),
  (public.fz_tid('04'), public.fz_tid('a3'),  150, 'expense',  'Food', 'card expense',             '2026-04-02T12:00:00Z', 'personal', false, true,  false, null),
  (public.fz_tid('05'), public.fz_tid('a3'),   60, 'expense',  'Food', 'card internal',            '2026-04-03T12:00:00Z', 'personal', true,  true,  false, null),
  (public.fz_tid('06'), public.fz_tid('a3'),   70, 'expense',  'Food', 'card excluded',            '2026-04-04T12:00:00Z', 'personal', false, true,  true,  null),
  (public.fz_tid('07'), public.fz_tid('a2'),   25, 'expense',  'Food', 'excluded not card',        '2026-04-05T12:00:00Z', 'personal', false, false, true,  null),
  (public.fz_tid('08'), public.fz_tid('a2'),  500, 'transfer', 'Move', 'transfer',                 '2026-04-06T12:00:00Z', 'personal', false, false, false, public.fz_tid('a3')),
  (public.fz_tid('09'), public.fz_tid('a2'),   90, 'transfer', 'Move', 'internal transfer',        '2026-04-07T12:00:00Z', 'personal', true,  false, false, public.fz_tid('a3'));
-- Fiscal-year boundaries (income rows). Bogota is UTC-5 all year.
insert into public.finanzapp_transactions
  (id, account_id, amount, type, category, description, date, context, is_internal_transfer) values
  (public.fz_tid('11'), public.fz_tid('a2'), 11, 'income', 'Pay', '2025-12-31 23:30 Bogota',       '2026-01-01T04:30:00Z',     'personal', false),
  (public.fz_tid('12'), public.fz_tid('a2'), 22, 'income', 'Pay', '2026-01-01 00:00 Bogota',       '2026-01-01T05:00:00Z',     'personal', false),
  (public.fz_tid('13'), public.fz_tid('a2'), 33, 'income', 'Pay', '2024-12-31 23:59:59 Bogota',    '2025-01-01T04:59:59Z',     'personal', false),
  (public.fz_tid('14'), public.fz_tid('a2'), 44, 'income', 'Pay', '2025-01-01 00:00 Bogota',       '2025-01-01T05:00:00Z',     'personal', false),
  (public.fz_tid('15'), public.fz_tid('a2'), 55, 'income', 'Pay', '2025-12-31 23:59:59.5 Bogota',  '2026-01-01T04:59:59.5Z',   'personal', false);
-- User B, 2026.
insert into public.finanzapp_transactions
  (id, account_id, amount, type, category, description, date, context, is_internal_transfer) values
  (public.fz_tid('21'), public.fz_tid('b2'), 9999, 'income',  'Pay',  'B income',  '2026-03-05T12:00:00Z', 'personal', false),
  (public.fz_tid('22'), public.fz_tid('b2'),  888, 'expense', 'Food', 'B expense', '2026-04-01T12:00:00Z', 'personal', false);
-- The balance trigger moved the balances; pin them to known values for gross_assets (deleted account included: legacy).
update public.finanzapp_accounts set balance = 1000000 where id = public.fz_tid('a2');
update public.finanzapp_accounts set balance = -200000 where id = public.fz_tid('a3');
update public.finanzapp_accounts set balance = 5000 where id = public.fz_tid('a4');
update public.finanzapp_accounts set balance = 777 where id = public.fz_tid('b2');
-- B already has a custom UVT for 2026 (set by a previous Go call).
insert into public.finanzapp_user_tax_settings (user_id, year, uvt_value) values (public.fz_tid('b1'), 2026, 11111.00);

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_tax_aggregates', 'fz_set_user_uvt')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  2, 'the 2 tax RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname in ('fz_tax_aggregates', 'fz_set_user_uvt')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no tax RPC has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_tax_aggregates', 'fz_set_user_uvt')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no tax RPC takes a caller identity parameter');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_user_tax_settings'),
  1, 'finanzapp_user_tax_settings has exactly one policy (select own)');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_tax_thresholds'),
  1, 'finanzapp_tax_thresholds has exactly one policy (select for authenticated)');
select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_user_tax_settings'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['created_at', 'id', 'updated_at', 'user_id', 'uvt_value', 'year']::text[],
  'authenticated has column-level SELECT on every settings column');
select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_tax_thresholds'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['cc_consumption_uvt', 'created_at', 'gross_assets_uvt', 'gross_income_uvt', 'total_purchases_uvt',
        'total_transfers_uvt', 'uvt_value', 'year']::text[],
  'authenticated has column-level SELECT on every threshold column');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_user_tax_settings', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_user_tax_settings', 'delete')
          and not has_any_column_privilege('authenticated', 'public.finanzapp_tax_thresholds', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_tax_thresholds', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on either tax table (RPC only / reference data)');
select ok(not has_any_column_privilege('anon', 'public.finanzapp_user_tax_settings', 'select,insert,update,references')
          and not has_any_column_privilege('anon', 'public.finanzapp_tax_thresholds', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_user_tax_settings', 'delete')
          and not has_table_privilege('anon', 'public.finanzapp_tax_thresholds', 'delete'),
  'anon has no privilege on either tax table');
select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name in ('finanzapp_user_tax_settings', 'finanzapp_tax_thresholds')
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on the tax tables for anon, authenticated or PUBLIC');
select is((select count(*)::int from pg_class c where c.relname in ('finanzapp_user_tax_settings', 'finanzapp_tax_thresholds')
                                                  and c.relnamespace = 'public'::regnamespace and c.relrowsecurity),
  2, 'row level security stays enabled on both tax tables');

-- ---------------------------------------------------------------------------------------------
-- Act as A: aggregates.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'a26', public.fz_tax_aggregates(2026);
select is((select v ->> 'year' from fz_res where k = 'a26'), '2026', 'the response carries the requested year');
select is((select (v ->> 'gross_income')::numeric from fz_res where k = 'a26'), 1022::numeric,
  'gross_income 2026 = income rows without internal transfers (1000 + 22 at the Bogota year start)');
select is((select (v ->> 'total_consignments')::numeric from fz_res where k = 'a26'), 1022::numeric, 'total_consignments 2026 = 1022');
select is((select (v ->> 'gross_assets')::numeric from fz_res where k = 'a26'), 805000::numeric,
  'gross_assets = sum of the caller account balances (legacy: includes the soft-deleted account)');
select is((select (v ->> 'total_purchases')::numeric from fz_res where k = 'a26'), 550::numeric,
  'total_purchases excludes internal transfers and exclude_from_balance expenses (400 + 150)');
select is((select (v ->> 'cc_consumption')::numeric from fz_res where k = 'a26'), 150::numeric,
  'cc_consumption counts only card expenses that are not internal and not excluded (024 guards)');
select is((select (v ->> 'movements')::numeric from fz_res where k = 'a26'), 2667::numeric,
  'movements = income 1022 + expense 645 (exclude_from_balance counts, internal does not) + 2 x transfer 500');
select is((select v -> 'thresholds' from fz_res where k = 'a26'),
  '{"uvt_value": 49799, "gross_income_uvt": 1400, "gross_assets_uvt": 4500, "cc_consumption_uvt": 1400,
    "total_purchases_uvt": 1400, "total_transfers_uvt": 1400}'::jsonb,
  'an unseeded year falls back to the Go hard-coded thresholds (2025 estimate)');
select is((select v -> 'custom_uvt_value' from fz_res where k = 'a26'), 'null'::jsonb, 'no custom UVT yet');

-- Bogota fiscal-year boundaries.
insert into fz_res select 'a25', public.fz_tax_aggregates(2025);
insert into fz_res select 'a24', public.fz_tax_aggregates(2024);
select is((select (v ->> 'gross_income')::numeric from fz_res where k = 'a25'), 55::numeric,
  '2025 = 23:30 Bogota on Dec 31 (11, 04:30 UTC Jan 1) + Jan 1 00:00 Bogota 2025 (44); the 2026 00:00 row is not in 2025');
select is((select (v ->> 'gross_income')::numeric from fz_res where k = 'a24'), 33::numeric,
  '2024 = 23:59:59 Bogota on Dec 31 2024 (04:59:59 UTC Jan 1 2025) only');
select is((select (v ->> 'gross_income')::numeric from fz_res where k = 'a26'), 1022::numeric,
  '2026 starts at 00:00 Bogota (05:00 UTC): the 22 row belongs to 2026, the 04:30 UTC row does not');
select is((select (v ->> 'movements')::numeric from fz_res where k = 'a25'), 110::numeric,
  'legacy quirk: the last second of the year (23:59:59.5 Bogota) is outside calculate_tax_status but inside movements (11 + 44 + 55)');
select is((select (v -> 'thresholds' ->> 'uvt_value')::numeric from fz_res where k = 'a24'), 47065::numeric, 'a seeded year uses the table thresholds (2024 UVT)');
select is((select (v ->> 'gross_assets')::numeric from fz_res where k = 'a24'), 805000::numeric, 'gross_assets is a snapshot, not per year');
select is((select (v ->> 'cc_consumption')::numeric from fz_res where k = 'a25'), 0::numeric, 'cc_consumption 2025 = 0 (the 2026 card rows do not leak)');

-- ---------------------------------------------------------------------------------------------
-- Custom UVT.
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'set1', public.fz_set_user_uvt(2026, 52000.5);
select is((select v ->> 'uvt_value' from fz_res where k = 'set1'), '52000.50', 'set returns the stored value rounded to 2 decimals');
select is((select v ->> 'year' from fz_res where k = 'set1'), '2026', 'set returns the year');
insert into fz_res select 'a26b', public.fz_tax_aggregates(2026);
select is((select (v ->> 'custom_uvt_value')::numeric from fz_res where k = 'a26b'), 52000.50, 'the custom UVT overrides in the snapshot');
select is((select (v -> 'thresholds' ->> 'uvt_value')::numeric from fz_res where k = 'a26b'), 49799::numeric,
  'the default threshold UVT is left untouched next to the override (Dart picks the custom one)');
insert into fz_res select 'a25b', public.fz_tax_aggregates(2025);
select is((select v -> 'custom_uvt_value' from fz_res where k = 'a25b'), 'null'::jsonb, 'the override is per year: 2025 has none');
select lives_ok($$ select public.fz_set_user_uvt(2026, 60000) $$, 'setting the same year again updates it');
select is(public.fz_test_uvt(public.fz_tid('a1'), 2026), '60000.00', 'the second value replaced the first');
select is(public.fz_test_settings_count(public.fz_tid('a1')), 1, 'the upsert kept exactly one row for (user, year)');
select lives_ok($$ select public.fz_set_user_uvt(2027, 9999999999.99) $$, 'the largest value of numeric(12,2) is accepted');
select is((select array_agg(year order by year) from public.finanzapp_user_tax_settings), array[2026, 2027],
  'A reads only their own settings rows through the policy (B row hidden)');

-- Validation (FZ400). Go checked only uvt > 0; the rest were unmapped 500s or silent oddities.
select throws_ok($$ select public.fz_set_user_uvt(2026, null) $$, 'FZ400', null, 'null UVT is rejected');
select throws_ok($$ select public.fz_set_user_uvt(2026, 0) $$, 'FZ400', null, 'zero UVT is rejected');
select throws_ok($$ select public.fz_set_user_uvt(2026, -5) $$, 'FZ400', null, 'negative UVT is rejected');
select throws_ok($$ select public.fz_set_user_uvt(2026, 'NaN'::numeric) $$, 'FZ400', null, 'NaN UVT is rejected');
select throws_ok($$ select public.fz_set_user_uvt(2026, 10000000000) $$, 'FZ400', null, 'a UVT beyond numeric(12,2) is rejected');
select throws_ok($$ select public.fz_set_user_uvt(2026, 0.004) $$, 'FZ400', null, 'a UVT that rounds to 0.00 is rejected');
select throws_ok($$ select public.fz_set_user_uvt(null, 100) $$, 'FZ400', null, 'null year is rejected on set');
select throws_ok($$ select public.fz_set_user_uvt(1899, 100) $$, 'FZ400', null, 'a year before 1900 is rejected on set');
select throws_ok($$ select public.fz_set_user_uvt(2201, 100) $$, 'FZ400', null, 'a year after 2200 is rejected on set');
select throws_ok($$ select public.fz_tax_aggregates(null) $$, 'FZ400', null, 'null year is rejected on aggregates');
select throws_ok($$ select public.fz_tax_aggregates(1899) $$, 'FZ400', null, 'a year before 1900 is rejected on aggregates');
select throws_ok($$ select public.fz_tax_aggregates(2201) $$, 'FZ400', null, 'a year after 2200 is rejected on aggregates');
select is(public.fz_test_uvt(public.fz_tid('a1'), 2026), '60000.00', 'rejected calls left the stored value unchanged');

-- No direct client writes; reference data is readable.
select throws_ok($$ insert into public.finanzapp_user_tax_settings (user_id, year, uvt_value) values (auth.uid(), 2030, 1) $$,
  '42501', null, 'authenticated cannot insert settings directly');
select throws_ok($$ update public.finanzapp_user_tax_settings set uvt_value = 1 $$, '42501', null, 'authenticated cannot update settings directly');
select throws_ok($$ delete from public.finanzapp_user_tax_settings $$, '42501', null, 'authenticated cannot delete settings directly');
select throws_ok($$ insert into public.finanzapp_tax_thresholds (year, uvt_value, gross_income_uvt, gross_assets_uvt, cc_consumption_uvt, total_purchases_uvt, total_transfers_uvt) values (2099, 1, 1, 1, 1, 1, 1) $$,
  '42501', null, 'authenticated cannot insert thresholds');
select throws_ok($$ update public.finanzapp_tax_thresholds set uvt_value = 1 $$, '42501', null, 'authenticated cannot update thresholds');
select throws_ok($$ delete from public.finanzapp_tax_thresholds $$, '42501', null, 'authenticated cannot delete thresholds');
select is((select array_agg(year order by year) from public.finanzapp_tax_thresholds), array[2024, 2025],
  'authenticated reads the seeded reference thresholds');

-- ---------------------------------------------------------------------------------------------
-- Act as B: nothing of A is visible or modifiable; identity only from the session.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
insert into fz_res select 'b26', public.fz_tax_aggregates(2026);
select is((select (v ->> 'gross_income')::numeric from fz_res where k = 'b26'), 9999::numeric, 'B sees only their own income');
select is((select (v ->> 'total_purchases')::numeric from fz_res where k = 'b26'), 888::numeric, 'B sees only their own purchases');
select is((select (v ->> 'gross_assets')::numeric from fz_res where k = 'b26'), 777::numeric, 'B sees only their own balances');
select is((select (v ->> 'cc_consumption')::numeric from fz_res where k = 'b26'), 0::numeric, 'B has no card consumption');
select is((select (v ->> 'movements')::numeric from fz_res where k = 'b26'), 10887::numeric, 'B movements = 9999 + 888');
select is((select (v ->> 'custom_uvt_value')::numeric from fz_res where k = 'b26'), 11111.00, 'B sees their own custom UVT, not the one of A');
select is((select array_agg(user_id::text) from public.finanzapp_user_tax_settings), array[public.fz_tid('b1')::text],
  'B reads only their own settings row');
select lives_ok($$ select public.fz_set_user_uvt(2026, 22222) $$, 'B sets their own UVT');
select is(public.fz_test_uvt(public.fz_tid('a1'), 2026), '60000.00', 'A UVT is unchanged by B');
select is(public.fz_test_uvt(public.fz_tid('b1'), 2026), '22222.00', 'B UVT was updated');
-- Spoofing: there is no identity parameter to pass, and the JWT sub is the only identity.
select throws_ok(format($$ select public.fz_set_user_uvt(p_year => 2026, p_uvt_value => 1, p_user_id => '%s') $$, public.fz_tid('a1')),
  '42883', null, 'a spoofed p_user_id argument does not exist on fz_set_user_uvt');
select throws_ok(format($$ select public.fz_tax_aggregates(p_year => 2026, p_user_id => '%s') $$, public.fz_tid('a1')),
  '42883', null, 'a spoofed p_user_id argument does not exist on fz_tax_aggregates');
select is(public.fz_test_uvt(public.fz_tid('a1'), 2026), '60000.00', 'A UVT is still unchanged after the spoof attempts');

-- ---------------------------------------------------------------------------------------------
-- A session whose user has no finanzapp_users row, no session at all, and anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('f9')), true);
insert into fz_res select 'ghost', public.fz_tax_aggregates(2026);
select is((select (v ->> 'gross_income')::numeric + (v ->> 'gross_assets')::numeric + (v ->> 'movements')::numeric
             from fz_res where k = 'ghost'), 0::numeric, 'a user without data gets all-zero aggregates (no error)');
select throws_ok($$ select public.fz_set_user_uvt(2026, 100) $$, 'FZ404', null, 'setting a UVT without a provisioned finanzapp_users row is FZ404');

select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok($$ select public.fz_tax_aggregates(2026) $$, 'FZ401', null, 'aggregates without a session raise FZ401');
select throws_ok($$ select public.fz_set_user_uvt(2026, 100) $$, 'FZ401', null, 'set without a session raises FZ401');
select is((select count(*)::int from public.finanzapp_user_tax_settings), 0, 'a session without a sub reads zero settings');

reset role;
set local role anon;
select throws_ok($$ select public.fz_tax_aggregates(2026) $$, '42501', null, 'anon cannot read aggregates');
select throws_ok($$ select public.fz_set_user_uvt(2026, 100) $$, '42501', null, 'anon cannot set a UVT');
select throws_ok($$ select year from public.finanzapp_tax_thresholds $$, '42501', null, 'anon cannot select thresholds');
select throws_ok($$ select id from public.finanzapp_user_tax_settings $$, '42501', null, 'anon cannot select settings');
reset role;

select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename in ('finanzapp_user_tax_settings', 'finanzapp_tax_thresholds')),
  2, 'policies are still exactly two at the end of the run');

select * from finish();
rollback;
