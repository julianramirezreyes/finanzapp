-- pgTAP: household snapshots (C9.a slice 4; spec RPC-2, RPC-10, RPC-13, RLS-3, RLS-5, HH-1; design D5/D6).
-- Ports finanzapp-backend household_snapshot_service.go + period_guard.go + household_snapshot_handler.go
-- (POST /households/{h}/sync, POST /households/{h}/clear, GET /households/{h}/snapshot) behind
-- fz_sync_household_snapshot, fz_clear_household_snapshot and fz_get_household_snapshot, and adds the SELECT policies +
-- column grants on finanzapp_household_snapshots and finanzapp_household_items (RPC-only writes).
-- The item edit/delete RPCs (PUT/DELETE /household-items/{id}) are covered by 26_household_items.
--
-- Users: A (admin of H1) and B (partner of H1, removed at the end), C and D (second active household H2),
-- E and G (pending household H3), X and Z (closed household H4), O (outsider).
-- Covered: legacy sync semantics (items only for income/expense, household transactions plus incomes of either member,
-- budget category over transaction category, UTC month window with inclusive start and a window that ends one second
-- before the next month, idempotent re-sync, edited / excluded / deleted items, totals over non-excluded items),
-- clear (items removed, totals zeroed, status back to open), get (exact JSON, newest first, FZ404 when absent),
-- the settled/locked guard on sync and clear through the (household, year, month) natural key, the settlement
-- interaction, atomicity, uniform FZ403 for outsider / other household / pending / closed / removed / nonexistent,
-- policy and column grants, no direct DML, anon and unauthenticated denial, SECURITY DEFINER catalog discipline.
begin;
select plan(148);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000025' || s)::uuid $$;
create function public.fz_test_as(p_user uuid) returns void language sql as
$$ select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', p_user), true) $$;

-- Superuser views of the stored state.
create function public.fz_test_nitems(p_h uuid, p_year int, p_month int) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_household_items i join public.finanzapp_household_snapshots s on s.id = i.snapshot_id
    where s.household_id = p_h and s.year = p_year and s.month = p_month $$;
create function public.fz_test_snap(p_h uuid, p_year int, p_month int) returns text
language sql stable security definer set search_path = '' as
$$ select s.status || ' a=' || trim_scale(s.total_income_a) || ' b=' || trim_scale(s.total_income_b)
       || ' exp=' || trim_scale(s.total_expenses) || ' bal=' || trim_scale(s.balance)
     from public.finanzapp_household_snapshots s where s.household_id = p_h and s.year = p_year and s.month = p_month $$;
create function public.fz_test_nsnap(p_h uuid, p_year int, p_month int) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_household_snapshots s where s.household_id = p_h and s.year = p_year and s.month = p_month $$;
create function public.fz_test_snapid(p_h uuid, p_year int, p_month int) returns uuid
language sql stable security definer set search_path = '' as
$$ select s.id from public.finanzapp_household_snapshots s where s.household_id = p_h and s.year = p_year and s.month = p_month $$;
-- Items of a snapshot as one string ordered by amount: 'type:amount:category:owner:excluded'.
create function public.fz_test_items(p_h uuid, p_year int, p_month int) returns text
language sql stable security definer set search_path = '' as
$$ select string_agg(i.type || ':' || trim_scale(i.amount) || ':' || coalesce(i.category, '-') || ':'
                     || coalesce(case when i.user_id = public.fz_tid('a1') then 'A' when i.user_id = public.fz_tid('b1') then 'B' end, '?')
                     || ':' || case when i.is_excluded then 'x' else 'o' end, ' ' order by i.amount, i.type)
     from public.finanzapp_household_items i join public.finanzapp_household_snapshots s on s.id = i.snapshot_id
    where s.household_id = p_h and s.year = p_year and s.month = p_month $$;
create function public.fz_test_pstatus(p_h uuid, p_year int, p_month int) returns text
language sql stable security definer set search_path = '' as
$$ select p.status from public.finanzapp_periods p where p.household_id = p_h and p.year = p_year and p.month = p_month $$;
grant execute on function public.fz_tid(text), public.fz_test_as(uuid), public.fz_test_nitems(uuid, int, int),
  public.fz_test_snap(uuid, int, int), public.fz_test_nsnap(uuid, int, int), public.fz_test_snapid(uuid, int, int),
  public.fz_test_items(uuid, int, int), public.fz_test_pstatus(uuid, int, int) to authenticated, anon;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-sn-a@example.test', 'Sn A'),
  (public.fz_tid('b1'), 'fz-sn-b@example.test', 'Sn B'),
  (public.fz_tid('c1'), 'fz-sn-c@example.test', 'Sn C'),
  (public.fz_tid('d1'), 'fz-sn-d@example.test', 'Sn D'),
  (public.fz_tid('e1'), 'fz-sn-e@example.test', 'Sn E'),
  (public.fz_tid('91'), 'fz-sn-g@example.test', 'Sn G'),
  (public.fz_tid('f1'), 'fz-sn-o@example.test', 'Sn O'),
  (public.fz_tid('c2'), 'fz-sn-x@example.test', 'Sn X'),
  (public.fz_tid('c3'), 'fz-sn-z@example.test', 'Sn Z');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status, closed_at) values
  (public.fz_tid('11'), public.fz_tid('a1'), public.fz_tid('b1'), 'active', null),
  (public.fz_tid('12'), public.fz_tid('c1'), public.fz_tid('d1'), 'active', null),
  (public.fz_tid('13'), public.fz_tid('e1'), public.fz_tid('91'), 'pending', null),
  (public.fz_tid('14'), public.fz_tid('c2'), public.fz_tid('c3'), 'closed', now());
insert into public.finanzapp_accounts (id, user_id, name, type) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A main', 'cash'),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A second', 'cash'),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B main', 'cash'),
  (public.fz_tid('c4'), public.fz_tid('c1'), 'C main', 'cash'),
  (public.fz_tid('f2'), public.fz_tid('f1'), 'O main', 'cash');
insert into public.finanzapp_budgets (id, user_id, category, amount, household_id) values
  (public.fz_tid('b9'), public.fz_tid('a1'), 'Mercado', 5000, public.fz_tid('11'));

-- May 2026 (UTC window) in H1: what the legacy function must and must not copy.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id, budget_id) values
  (public.fz_tid('01'), public.fz_tid('a2'), 1000, 'expense', 'Food',   't1 A household with budget', '2026-05-10 12:00:00+00', 'household', public.fz_tid('11'), public.fz_tid('b9')),
  (public.fz_tid('02'), public.fz_tid('b2'),  500, 'expense', 'Rent',   't2 B household',             '2026-05-15 12:00:00+00', 'household', public.fz_tid('11'), null),
  (public.fz_tid('09'), public.fz_tid('a2'),  200, 'income',  'Bonus',  't9 A household income',      '2026-05-08 12:00:00+00', 'household', public.fz_tid('11'), null),
  (public.fz_tid('0a'), public.fz_tid('a2'),   11, 'expense', 'Edge',   'tb1 first instant of May',   '2026-05-01 00:00:00+00', 'household', public.fz_tid('11'), null),
  (public.fz_tid('0b'), public.fz_tid('a2'),   12, 'expense', 'Edge',   'tb2 last whole second',      '2026-05-31 23:59:59+00', 'household', public.fz_tid('11'), null),
  (public.fz_tid('0c'), public.fz_tid('a2'),   13, 'expense', 'Edge',   'tb3 half second later',      '2026-05-31 23:59:59.5+00', 'household', public.fz_tid('11'), null),
  (public.fz_tid('0d'), public.fz_tid('a2'),   14, 'expense', 'Edge',   'tb4 first instant of June',  '2026-06-01 00:00:00+00', 'household', public.fz_tid('11'), null),
  (public.fz_tid('0e'), public.fz_tid('a2'),   15, 'expense', 'Edge',   'tb5 last second of April',   '2026-04-30 23:59:59+00', 'household', public.fz_tid('11'), null),
  (public.fz_tid('0f'), public.fz_tid('c4'),  800, 'expense', 'Other',  't8 other household',         '2026-05-07 12:00:00+00', 'household', public.fz_tid('12'), null);
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context) values
  (public.fz_tid('03'), public.fz_tid('a2'), 3000, 'income',  'Salary', 't3 A personal income',  '2026-05-02 12:00:00+00', 'personal'),
  (public.fz_tid('04'), public.fz_tid('b2'), 1000, 'income',  'Salary', 't4 B personal income',  '2026-05-03 12:00:00+00', 'personal'),
  (public.fz_tid('05'), public.fz_tid('a2'),  700, 'expense', 'Fun',    't5 A personal expense', '2026-05-04 12:00:00+00', 'personal'),
  (public.fz_tid('06'), public.fz_tid('f2'), 9999, 'income',  'Salary', 't6 outsider income',    '2026-05-04 12:00:00+00', 'personal');
insert into public.finanzapp_transactions (id, account_id, destination_account_id, amount, type, category, description, date, context, household_id) values
  (public.fz_tid('07'), public.fz_tid('a2'), public.fz_tid('a3'), 100, 'transfer', 'Move', 't7 transfer', '2026-05-06 12:00:00+00', 'household', public.fz_tid('11'));
-- July (settled) and September (locked): a snapshot with one item each, plus a household transaction that a sync would copy.
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status) values
  (public.fz_tid('71'), public.fz_tid('11'), 2026, 7, '2026-07-01', '2026-07-31', 'settled'),
  (public.fz_tid('72'), public.fz_tid('11'), 2026, 9, '2026-09-01', '2026-09-30', 'locked'),
  (public.fz_tid('73'), public.fz_tid('12'), 2026, 7, '2026-07-01', '2026-07-31', 'open');
insert into public.finanzapp_household_snapshots (id, household_id, year, month, status, total_income_a, total_income_b, total_expenses, balance) values
  (public.fz_tid('81'), public.fz_tid('11'), 2026, 7, 'settled', 0, 0, 40, -40),
  (public.fz_tid('82'), public.fz_tid('11'), 2026, 9, 'open', 0, 0, 50, -50),
  (public.fz_tid('83'), public.fz_tid('12'), 2026, 7, 'open', 0, 0, 60, -60);
insert into public.finanzapp_household_items (id, snapshot_id, user_id, amount, type, description, category, date) values
  (public.fz_tid('91'), public.fz_tid('81'), public.fz_tid('a1'), 40, 'expense', 'july item', 'Seed', '2026-07-05 12:00:00+00'),
  (public.fz_tid('92'), public.fz_tid('82'), public.fz_tid('a1'), 50, 'expense', 'sept item', 'Seed', '2026-09-05 12:00:00+00'),
  (public.fz_tid('93'), public.fz_tid('83'), public.fz_tid('c1'), 60, 'expense', 'h2 july item', 'Seed', '2026-07-05 12:00:00+00');
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id) values
  (public.fz_tid('d2'), public.fz_tid('a2'), 77, 'expense', 'Late', 'july tx not yet copied', '2026-07-10 12:00:00+00', 'household', public.fz_tid('11')),
  (public.fz_tid('d3'), public.fz_tid('a2'), 78, 'expense', 'Late', 'sept tx not yet copied', '2026-09-10 12:00:00+00', 'household', public.fz_tid('11'));

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_sync_household_snapshot', 'fz_clear_household_snapshot', 'fz_get_household_snapshot')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  3, 'the 3 snapshot RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname in ('fz_sync_household_snapshot', 'fz_clear_household_snapshot', 'fz_get_household_snapshot', 'fz_snapshot_assert_open', 'fz_household_snapshot_json')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no snapshot function has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_snapshot_assert_open', 'fz_household_snapshot_json')
              and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))),
  0, 'the internal snapshot helpers are not executable by any API role');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_sync_household_snapshot', 'fz_clear_household_snapshot', 'fz_get_household_snapshot')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no snapshot RPC takes a caller identity parameter');
select is((select p.proconfig from pg_proc p where p.oid = to_regprocedure('public.fz_sync_household_snapshot(uuid,integer,integer)')),
  array['search_path=""', 'TimeZone=UTC'], 'the sync wrapper pins search_path and the UTC time zone of the legacy month window');
select is((select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('public.sync_household_snapshot(uuid,integer,integer)')),
  '388e93a827bdfa84c3def38485133f5c', 'the legacy function body is still byte-identical (the Go API keeps using it)');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_household_snapshots'),
  1, 'finanzapp_household_snapshots has exactly one policy (select as an active member)');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_household_items'),
  1, 'finanzapp_household_items has exactly one policy (select as an active member of the snapshot household)');
select is((select count(*)::int from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_household_snapshots'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  (select count(*)::int from information_schema.columns where table_schema = 'public' and table_name = 'finanzapp_household_snapshots'),
  'authenticated has column-level SELECT on every snapshot column');
select is((select count(*)::int from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_household_items'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  (select count(*)::int from information_schema.columns where table_schema = 'public' and table_name = 'finanzapp_household_items'),
  'authenticated has column-level SELECT on every item column');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_household_snapshots', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_household_snapshots', 'delete')
          and not has_any_column_privilege('authenticated', 'public.finanzapp_household_items', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_household_items', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on snapshots or items (RPC only)');
select ok(not has_any_column_privilege('anon', 'public.finanzapp_household_snapshots', 'select,insert,update,references')
          and not has_any_column_privilege('anon', 'public.finanzapp_household_items', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_household_snapshots', 'delete')
          and not has_table_privilege('anon', 'public.finanzapp_household_items', 'delete'),
  'anon has no privilege on snapshots or items');
select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name in ('finanzapp_household_snapshots', 'finanzapp_household_items')
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on snapshots or items for anon, authenticated or PUBLIC');

-- ---------------------------------------------------------------------------------------------
-- Anon and unauthenticated callers.
-- ---------------------------------------------------------------------------------------------
set local role anon;
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), '42501', null, 'anon cannot call fz_sync_household_snapshot');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), '42501', null, 'anon cannot call fz_clear_household_snapshot');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), '42501', null, 'anon cannot call fz_get_household_snapshot');
select throws_ok($$ select count(*) from public.finanzapp_household_snapshots $$, '42501', null, 'anon cannot read snapshots');
select throws_ok($$ select count(*) from public.finanzapp_household_items $$, '42501', null, 'anon cannot read items');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ401', 'Tu sesión expiró. Inicia sesión de nuevo', 'no session: sync raises FZ401');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ401', null, 'no session: clear raises FZ401');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ401', null, 'no session: get raises FZ401');
reset role;
select is(public.fz_test_nsnap(public.fz_tid('11'), 2026, 5), 0, 'nothing was created without a session');

-- ---------------------------------------------------------------------------------------------
-- Denial: outsider, other household, pending, closed, nonexistent (one uniform FZ403, nothing changes).
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('f1'));
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ403', 'No tienes acceso a este hogar', 'O (outsider) cannot sync');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'FZ403', 'No tienes acceso a este hogar', 'O (outsider) cannot clear');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'FZ403', 'No tienes acceso a este hogar', 'O (outsider) cannot read');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 7) $$, public.fz_tid('99')), 'FZ403', 'No tienes acceso a este hogar', 'a nonexistent household answers the same FZ403');
select throws_ok($$ select public.fz_sync_household_snapshot(null, 2026, 5) $$, 'FZ403', null, 'a null household is denied like any unknown one');
-- C (member of ANOTHER active household) cannot touch H1, nor can A touch H2.
select public.fz_test_as(public.fz_tid('c1'));
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ403', null, 'C (other household) cannot sync H1');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'FZ403', null, 'C (other household) cannot read H1');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'FZ403', null, 'C (other household) cannot clear H1');
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 7) $$, public.fz_tid('12')), 'FZ403', null, 'A cannot sync H2');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 7) $$, public.fz_tid('12')), 'FZ403', null, 'A cannot read H2');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 7) $$, public.fz_tid('12')), 'FZ403', null, 'A cannot clear H2');
-- E / G: PENDING household. X / Z: CLOSED household.
select public.fz_test_as(public.fz_tid('e1'));
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('13')), 'FZ403', null, 'E (pending household) cannot sync');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 5) $$, public.fz_tid('13')), 'FZ403', null, 'E (pending household) cannot read');
select public.fz_test_as(public.fz_tid('c2'));
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('14')), 'FZ403', null, 'X (closed household) cannot sync');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 5) $$, public.fz_tid('14')), 'FZ403', null, 'X (closed household) cannot clear');
reset role;
select is(public.fz_test_nsnap(public.fz_tid('11'), 2026, 5) + public.fz_test_nsnap(public.fz_tid('13'), 2026, 5) + public.fz_test_nsnap(public.fz_tid('14'), 2026, 5), 0,
  'no denied call created a snapshot');
select is(public.fz_test_nitems(public.fz_tid('12'), 2026, 7), 1, 'H2 data is untouched by the denied calls of A');

-- ---------------------------------------------------------------------------------------------
-- Validation (FZ400).
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 1899, 5) $$, public.fz_tid('11')), 'FZ400', 'El año debe estar entre 1900 y 2200', 'year 1899 is rejected');
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2201, 5) $$, public.fz_tid('11')), 'FZ400', null, 'year 2201 is rejected');
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 13) $$, public.fz_tid('11')), 'FZ400', 'El mes debe estar entre 1 y 12', 'month 13 is rejected');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 0) $$, public.fz_tid('11')), 'FZ400', null, 'clear rejects month 0');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 0, 5) $$, public.fz_tid('11')), 'FZ400', null, 'get rejects year 0');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', null, 5) $$, public.fz_tid('11')), 'FZ400', null, 'get rejects a null year');
reset role;
select is(public.fz_test_nsnap(public.fz_tid('11'), 2026, 13) + public.fz_test_nsnap(public.fz_tid('11'), 1899, 5), 0, 'invalid periods created nothing');

-- ---------------------------------------------------------------------------------------------
-- Get before any sync: FZ404 (Go: 404).
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ404', 'No hay snapshot para este mes', 'get before the first sync raises FZ404');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ404', 'No hay snapshot para este mes', 'clear without a snapshot raises FZ404 (Go: 500 no rows)');

-- ---------------------------------------------------------------------------------------------
-- Sync: legacy semantics. No period exists for May yet: a snapshot with no period is editable (Go).
-- ---------------------------------------------------------------------------------------------
create temp table fz_res (k text primary key, v text);
grant all on fz_res to authenticated;
insert into fz_res select 'sync1', public.fz_sync_household_snapshot(public.fz_tid('11'), 2026, 5)::text;
reset role;
select is((select v from fz_res where k = 'sync1')::uuid, public.fz_test_snapid(public.fz_tid('11'), 2026, 5), 'sync returns the id of the snapshot row');
select is(public.fz_test_snap(public.fz_tid('11'), 2026, 5), 'open a=3200 b=1000 exp=1523 bal=2677',
  'totals: incomes per member (personal and household), expenses summed, balance = incomes - expenses');
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 5), 7, 'seven items copied');
select is(public.fz_test_items(public.fz_tid('11'), 2026, 5),
  'expense:11:Edge:A:o expense:12:Edge:A:o income:200:Bonus:A:o expense:500:Rent:B:o expense:1000:Mercado:A:o income:1000:Salary:B:o income:3000:Salary:A:o',
  'items: category from the budget when there is one, owner = account owner, nothing excluded');
select is((select count(*)::int from public.finanzapp_household_items i where i.original_transaction_id in
            (public.fz_tid('05'), public.fz_tid('06'), public.fz_tid('07'), public.fz_tid('0f'))),
  0, 'not copied: a personal expense, an outsider income, a transfer, a transaction of another household');
select is((select count(*)::int from public.finanzapp_household_items i where i.original_transaction_id in
            (public.fz_tid('0a'), public.fz_tid('0b'))),
  2, 'the window is inclusive: the first instant of May and 23:59:59 on the 31st are copied');
select is((select count(*)::int from public.finanzapp_household_items i where i.original_transaction_id in
            (public.fz_tid('0c'), public.fz_tid('0d'), public.fz_tid('0e'))),
  0, 'the window ends one second before June: 23:59:59.5 on the 31st, June 1st 00:00 and April 30th are not copied (legacy)');
select is((select count(*)::int from public.finanzapp_periods where household_id = public.fz_tid('11') and year = 2026 and month = 5), 0,
  'sync does not create a period');

-- Idempotent re-sync: same snapshot, same items, same totals.
create temp table fz_before as select i.id from public.finanzapp_household_items i join public.finanzapp_household_snapshots s on s.id = i.snapshot_id
  where s.household_id = public.fz_tid('11') and s.year = 2026 and s.month = 5;
set local role authenticated;
select public.fz_test_as(public.fz_tid('b1'));
insert into fz_res select 'sync2', public.fz_sync_household_snapshot(public.fz_tid('11'), 2026, 5)::text;
reset role;
select is((select v from fz_res where k = 'sync2'), (select v from fz_res where k = 'sync1'), 'B (partner) re-syncs the same snapshot');
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 5), 7, 're-sync adds no duplicate items');
select is((select count(*)::int from public.finanzapp_household_items i where i.id in (select id from fz_before)), 7, 're-sync keeps the very same item rows');
select is(public.fz_test_snap(public.fz_tid('11'), 2026, 5), 'open a=3200 b=1000 exp=1523 bal=2677', 're-sync leaves the totals unchanged');
select is(public.fz_test_nsnap(public.fz_tid('11'), 2026, 5), 1, 'still a single snapshot row for the month');

-- A new transaction is picked up by the next sync.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id) values
  (public.fz_tid('d4'), public.fz_tid('b2'), 250, 'expense', 'New', 'late household expense', '2026-05-20 12:00:00+00', 'household', public.fz_tid('11'));
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'A syncs again');
reset role;
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 5), 8, 'the new transaction was copied');
select is(public.fz_test_snap(public.fz_tid('11'), 2026, 5), 'open a=3200 b=1000 exp=1773 bal=2427', 'and the totals include it');

-- Edited, excluded and deleted items (legacy parity): edits and exclusions survive a re-sync and drive the totals; a
-- deleted item comes back because its transaction is still there.
update public.finanzapp_household_items set amount = 1200 where original_transaction_id = public.fz_tid('01');
update public.finanzapp_household_items set is_excluded = true where original_transaction_id = public.fz_tid('04');
delete from public.finanzapp_household_items where original_transaction_id = public.fz_tid('d4');
set local role authenticated;
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'A syncs after local edits');
reset role;
select is(public.fz_test_snap(public.fz_tid('11'), 2026, 5), 'open a=3200 b=0 exp=1973 bal=1227',
  'totals are recomputed over NON-excluded items with the edited amount (excluded income of B left out, 1200 instead of 1000, deleted item re-copied)');
select is((select amount from public.finanzapp_household_items where original_transaction_id = public.fz_tid('01')), 1200.00, 'the edited amount was not overwritten');
select is((select is_excluded from public.finanzapp_household_items where original_transaction_id = public.fz_tid('04')), true, 'the excluded flag was not reset');
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 5), 8, 'the deleted item came back (legacy: its transaction still exists) and nothing was duplicated');

-- The month window is UTC whatever the caller's session time zone (legacy used the session zone, UTC in production).
set local role authenticated;
set local timezone = 'America/Bogota';
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 6) $$, public.fz_tid('11')), 'sync for June from a Bogota session');
select is(current_setting('TimeZone'), 'America/Bogota', 'the session time zone is restored after the call');
reset role;
set local timezone = 'UTC';
select is(public.fz_test_items(public.fz_tid('11'), 2026, 6), 'expense:14:Edge:A:o',
  'June 1st 00:00 UTC belongs to June even from a Bogota session (the wrapper pins UTC)');

-- ---------------------------------------------------------------------------------------------
-- Get: exact JSON.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('b1'));
insert into fz_res select 'get', public.fz_get_household_snapshot(public.fz_tid('11'), 2026, 5)::text;
reset role;
select is((select array_agg(k order by k) from jsonb_object_keys((select v::jsonb from fz_res where k = 'get')) k), array['items', 'snapshot'], 'get returns {snapshot, items}');
select is((select array_agg(k order by k) from jsonb_object_keys((select v::jsonb -> 'snapshot' from fz_res where k = 'get')) k),
  array['balance', 'created_at', 'household_id', 'id', 'month', 'status', 'total_expenses', 'total_income_a', 'total_income_b', 'updated_at', 'year'],
  'the snapshot has exactly the Go fields');
select is((select array_agg(k order by k) from jsonb_object_keys((select v::jsonb -> 'items' -> 0 from fz_res where k = 'get')) k),
  array['amount', 'category', 'created_at', 'date', 'description', 'id', 'is_excluded', 'original_transaction_id', 'snapshot_id', 'type', 'user_id'],
  'every item has exactly the Go fields');
select is((select v::jsonb -> 'snapshot' ->> 'household_id' from fz_res where k = 'get'), public.fz_tid('11')::text, 'snapshot.household_id');
select is((select (v::jsonb -> 'snapshot' ->> 'total_income_a')::numeric || '/' || (v::jsonb -> 'snapshot' ->> 'total_expenses')::numeric from fz_res where k = 'get'),
  '3200.00/1973.00', 'snapshot totals are JSON numbers');
select is((select jsonb_array_length(v::jsonb -> 'items') from fz_res where k = 'get'), 8, 'all items are listed (excluded ones too)');
select is((select v::jsonb -> 'items' -> 0 ->> 'date' from fz_res where k = 'get'), '2026-05-31T23:59:59.000000Z', 'items are newest first and dates are ISO UTC');
select is((select string_agg(i ->> 'description', '|' order by ord) from fz_res, jsonb_array_elements(v::jsonb -> 'items') with ordinality t(i, ord) where k = 'get' and ord <= 3),
  'tb2 last whole second|late household expense|t2 B household', 'ordering by date descending');
select is((select (i ->> 'is_excluded') from fz_res, jsonb_array_elements(v::jsonb -> 'items') i where k = 'get' and i ->> 'original_transaction_id' = public.fz_tid('04')::text),
  'true', 'the excluded flag is exposed');
select is((select i ->> 'category' from fz_res, jsonb_array_elements(v::jsonb -> 'items') i where k = 'get' and i ->> 'original_transaction_id' = public.fz_tid('01')::text),
  'Mercado', 'the budget category is exposed');

-- ---------------------------------------------------------------------------------------------
-- Guard: settled and locked periods reject sync and clear (FZ423); open periods and a missing period allow them.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'FZ423', 'El periodo está liquidado y no admite cambios', 'sync of a settled period is rejected');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'FZ423', 'El periodo está liquidado y no admite cambios', 'clear of a settled period is rejected');
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 9) $$, public.fz_tid('11')), 'FZ423', null, 'sync of a locked period is rejected');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 9) $$, public.fz_tid('11')), 'FZ423', null, 'clear of a locked period is rejected');
-- Reading is never guarded.
select lives_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'a settled snapshot can still be read');
reset role;
select is(public.fz_test_items(public.fz_tid('11'), 2026, 7), 'expense:40:Seed:A:o', 'the settled snapshot is unchanged (no item added by the rejected sync)');
select is(public.fz_test_snap(public.fz_tid('11'), 2026, 7), 'settled a=0 b=0 exp=40 bal=-40', 'and its header is unchanged');
select is(public.fz_test_items(public.fz_tid('11'), 2026, 9), 'expense:50:Seed:A:o', 'the locked snapshot is unchanged (the rejected clear did not delete)');
-- The guard follows the period, not the snapshot status: reopen July and the same call works.
update public.finanzapp_periods set status = 'open' where id = public.fz_tid('71');
set local role authenticated;
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'after the period is reopened, sync works');
reset role;
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 7), 2, 'and copied the July transaction');
select is(public.fz_test_pstatus(public.fz_tid('11'), 2026, 7), 'open', 'sync does not touch the period status');
-- The other household settled period does not affect this one (natural key includes the household).
update public.finanzapp_periods set status = 'settled' where id = public.fz_tid('73');
set local role authenticated;
select lives_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 7) $$, public.fz_tid('11')), 'a settled period of ANOTHER household does not block H1');
reset role;

-- ---------------------------------------------------------------------------------------------
-- Clear: items removed, totals zeroed, status back to open.
-- ---------------------------------------------------------------------------------------------
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 7), 0, 'clear removed the items');
select is(public.fz_test_snap(public.fz_tid('11'), 2026, 7), 'open a=0 b=0 exp=0 bal=0', 'clear zeroed the totals');
update public.finanzapp_household_snapshots set status = 'locked' where household_id = public.fz_tid('11') and year = 2026 and month = 5;
set local role authenticated;
select lives_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'B clears the May snapshot (no period: allowed)');
reset role;
select is(public.fz_test_snap(public.fz_tid('11'), 2026, 5), 'open a=0 b=0 exp=0 bal=0', 'clear resets a locked snapshot status to open (legacy)');
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 5), 0, 'May items are gone');
select is(public.fz_test_nitems(public.fz_tid('12'), 2026, 7), 1, 'clear never touches another household');
-- A clear snapshot can be synced again and the same month rebuilt.
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'sync after clear');
reset role;
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 5), 8, 'rebuilds all eight items');

-- An open period allows sync and clear.
insert into public.finanzapp_periods (household_id, year, month, start_date, end_date, status) values (public.fz_tid('11'), 2026, 5, '2026-05-01', '2026-05-31', 'open');
set local role authenticated;
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'sync with an OPEN period');
select lives_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'clear with an OPEN period');
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'and sync again');
reset role;

-- ---------------------------------------------------------------------------------------------
-- Settlement interaction: sync before settle is used by the settlement; sync after settle is denied; reopen allows it.
-- August 2026: A earns 3,000 and B 1,000 (personal incomes); household expenses A 400 / B 600.
-- ---------------------------------------------------------------------------------------------
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id) values
  (public.fz_tid('e2'), public.fz_tid('a2'), 3000, 'income',  'Salary', 'aug A income', '2026-08-02 12:00:00+00', 'personal', null),
  (public.fz_tid('e3'), public.fz_tid('b2'), 1000, 'income',  'Salary', 'aug B income', '2026-08-03 12:00:00+00', 'personal', null),
  (public.fz_tid('e4'), public.fz_tid('a2'),  400, 'expense', 'Food',   'aug A expense', '2026-08-05 12:00:00+00', 'household', public.fz_tid('11')),
  (public.fz_tid('e5'), public.fz_tid('b2'),  600, 'expense', 'Rent',   'aug B expense', '2026-08-06 12:00:00+00', 'household', public.fz_tid('11'));
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_create_period('%s', 2026, 8) $$, public.fz_tid('11')), 'A creates the August period');
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 8) $$, public.fz_tid('11')), 'A syncs August');
insert into fz_res select 'settle', public.fz_toggle_settlement((select id from public.finanzapp_periods where household_id = public.fz_tid('11') and year = 2026 and month = 8))::text;
reset role;
select is((select (v::jsonb ->> 'balance')::numeric || '/' || (v::jsonb ->> 'share_a')::numeric || '/' || (v::jsonb ->> 'proportion_a')::numeric from fz_res where k = 'settle'),
  '350.00/750.00/0.75', 'settling after a sync uses the synced numbers (due 350, shares 750 / 250, proportion 0.75)');
select is(public.fz_test_pstatus(public.fz_tid('11'), 2026, 8), 'settled', 'August is settled');
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id) values
  (public.fz_tid('e6'), public.fz_tid('a2'), 5, 'expense', 'Food', 'aug late expense', '2026-08-07 12:00:00+00', 'household', public.fz_tid('11'));
set local role authenticated;
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 8) $$, public.fz_tid('11')), 'FZ423', null, 'sync after settling is denied');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 8) $$, public.fz_tid('11')), 'FZ423', null, 'clear after settling is denied');
select lives_ok(format($$ select public.fz_toggle_settlement('%s') $$, (select id from public.finanzapp_periods where household_id = public.fz_tid('11') and year = 2026 and month = 8)), 'A reopens August');
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 8) $$, public.fz_tid('11')), 'after reopening, sync works again');
reset role;
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 8), 5, 'the four August items plus the late expense are there');

-- ---------------------------------------------------------------------------------------------
-- Atomicity: a failure in the middle of a sync or a clear leaves no partial state.
-- ---------------------------------------------------------------------------------------------
create function public.fz_test_boom() returns trigger language plpgsql as $$ begin raise exception 'boom' using errcode = 'P0001'; end $$;
create trigger fz_test_boom_ins before insert on public.finanzapp_household_items for each row
  when (new.category = 'Boom') execute function public.fz_test_boom();
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id) values
  (public.fz_tid('e7'), public.fz_tid('a2'), 9, 'expense', 'Boom', 'poisoned', '2026-10-05 12:00:00+00', 'household', public.fz_tid('11'));
set local role authenticated;
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 10) $$, public.fz_tid('11')), 'P0001', 'boom', 'a failing item insert aborts the sync');
reset role;
select is(public.fz_test_nsnap(public.fz_tid('11'), 2026, 10), 0, 'the snapshot row created by the aborted sync was rolled back');
drop trigger fz_test_boom_ins on public.finanzapp_household_items;
create trigger fz_test_boom_del before delete on public.finanzapp_household_items for each row execute function public.fz_test_boom();
set local role authenticated;
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'P0001', 'boom', 'a failing item delete aborts the clear');
reset role;
drop trigger fz_test_boom_del on public.finanzapp_household_items;
select is(public.fz_test_snap(public.fz_tid('11'), 2026, 5), 'open a=3200 b=1000 exp=1773 bal=2427', 'the totals were not zeroed by the aborted clear');
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 5), 8, 'the items were not deleted by the aborted clear');

-- ---------------------------------------------------------------------------------------------
-- Policies: active members read their household only; no direct DML.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('b1'));
select is((select count(distinct household_id)::int from public.finanzapp_household_snapshots), 1, 'B sees snapshots of one household');
select is((select count(*)::int from public.finanzapp_household_snapshots where household_id = public.fz_tid('12')), 0, 'B does not see the snapshots of H2');
select is((select count(*)::int from public.finanzapp_household_items i where i.id = public.fz_tid('93')), 0, 'B does not see the items of H2');
select is((select count(*)::int from public.finanzapp_household_items) > 0, true, 'B sees the items of H1 through the policy');
select throws_ok($$ insert into public.finanzapp_household_snapshots (household_id, year, month) values ('00000000-0000-0000-0000-000000002511', 2030, 1) $$, '42501', null, 'B cannot insert a snapshot directly');
select throws_ok($$ update public.finanzapp_household_snapshots set balance = 1 $$, '42501', null, 'B cannot update a snapshot directly');
select throws_ok($$ delete from public.finanzapp_household_snapshots $$, '42501', null, 'B cannot delete a snapshot directly');
select throws_ok($$ insert into public.finanzapp_household_items (snapshot_id, amount, type, date) values ('00000000-0000-0000-0000-000000002581', 1, 'expense', now()) $$, '42501', null, 'B cannot insert an item directly');
select throws_ok($$ update public.finanzapp_household_items set amount = 1 $$, '42501', null, 'B cannot update an item directly');
select throws_ok($$ delete from public.finanzapp_household_items $$, '42501', null, 'B cannot delete an item directly');
select public.fz_test_as(public.fz_tid('c1'));
select is((select count(distinct household_id)::int from public.finanzapp_household_snapshots), 1, 'C sees one household');
select is((select count(*)::int from public.finanzapp_household_snapshots where household_id = public.fz_tid('11')), 0, 'C does not see the snapshots of H1');
select is((select count(*)::int from public.finanzapp_household_items i join public.finanzapp_household_snapshots s on s.id = i.snapshot_id where s.household_id = public.fz_tid('11')), 0,
  'C does not see the items of H1');
select public.fz_test_as(public.fz_tid('f1'));
select is((select count(*)::int from public.finanzapp_household_snapshots) + (select count(*)::int from public.finanzapp_household_items), 0, 'O (outsider) sees no snapshot and no item');
select public.fz_test_as(public.fz_tid('e1'));
select is((select count(*)::int from public.finanzapp_household_snapshots) + (select count(*)::int from public.finanzapp_household_items), 0, 'E (pending household) sees nothing');
select public.fz_test_as(public.fz_tid('c2'));
select is((select count(*)::int from public.finanzapp_household_snapshots) + (select count(*)::int from public.finanzapp_household_items), 0, 'X (closed household) sees nothing');
reset role;

-- ---------------------------------------------------------------------------------------------
-- Removed member and closed household: access disappears immediately, data stays.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, public.fz_tid('11'), public.fz_tid('b1')), 'A removes B');
select public.fz_test_as(public.fz_tid('b1'));
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ403', null, 'B (removed) cannot sync');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ403', null, 'B (removed) cannot read');
select throws_ok(format($$ select public.fz_clear_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ403', null, 'B (removed) cannot clear');
select is((select count(*)::int from public.finanzapp_household_snapshots), 0, 'B (removed) sees no snapshot, immediately');
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'A still reads');
select lives_ok(format($$ select public.fz_close_household('%s') $$, public.fz_tid('11')), 'A closes the household');
select throws_ok(format($$ select public.fz_get_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ403', null, 'after closing, A cannot read');
select throws_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'FZ403', null, 'after closing, A cannot sync');
select is((select count(*)::int from public.finanzapp_household_items), 0, 'after closing, A sees no item');
reset role;
select is(public.fz_test_nitems(public.fz_tid('11'), 2026, 5), 8, 'history is kept: the items of a closed household stay');

-- ---------------------------------------------------------------------------------------------
-- Catalog discipline across the whole fz_ surface (RLS-5).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
             and p.proname not like 'fz\_test\_%' and p.proname <> 'fz_tid'
             and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false)),
  0, 'every SECURITY DEFINER fz_ function pins search_path to empty');
select is((select count(*)::int from pg_proc p cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
              and p.proname not like 'fz\_test\_%' and p.proname <> 'fz_tid' and a.grantee = 0),
  0, 'no fz_ function has PUBLIC execute');

select * from finish();
rollback;
