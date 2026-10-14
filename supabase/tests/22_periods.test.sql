-- pgTAP: household periods (C9.a slice 2; spec RLS-3, RPC-5/RPC-9 period find-or-create, RPC-14, HH-1; design D5/D6).
-- Ports finanzapp-backend period_service.go + period_handler.go (GET/POST /households/{h}/periods) behind
-- fz_list_periods and fz_create_period, and adds the SELECT policy + column grants on finanzapp_periods (RPC-only writes).
--
-- Users: A (admin of H1), B (partner in H1, removed later), C (requester of the pending H2), D (invitee of H2),
-- E (admin of the closed H3), G (partner in H3), O (outsider with no household).
-- Covers: list/create happy paths and JSON shape, Bogota calendar month dates (leap February, December), idempotent
-- find-or-create (same id, one row, an existing settled period is returned untouched), compatibility with
-- fz_tx_period_for (the transaction path) in both orders, validation (month 1..12, year 1900..2200, nulls), outsider /
-- pending / closed / removed / nonexistent denial with one uniform FZ403, cross-household isolation, policy and column
-- grants, no direct DML, anon and unauthenticated denial, no identity parameter, SECURITY DEFINER catalog discipline.
begin;
select plan(85);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000022' || s)::uuid $$;
create function public.fz_test_as(p_user uuid) returns void language sql as
$$ select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', p_user), true) $$;
-- Rows of a household as the superuser sees them (bypasses RLS).
create function public.fz_test_prows(p_hh uuid) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_periods p where p.household_id = p_hh $$;
-- Rows of a household visible to the caller through the policy.
create function public.fz_test_pvisible(p_hh uuid) returns integer language sql stable as
$$ select count(*)::int from public.finanzapp_periods where household_id = p_hh $$;
-- "year-month" labels of the JSON list, in returned order.
create function public.fz_test_labels(p jsonb) returns text
language sql immutable as
$$ select string_agg((e ->> 'year') || '-' || lpad(e ->> 'month', 2, '0'), ',' order by ord)
     from jsonb_array_elements(p) with ordinality as t(e, ord) $$;
grant execute on function public.fz_tid(text), public.fz_test_as(uuid), public.fz_test_prows(uuid),
  public.fz_test_pvisible(uuid), public.fz_test_labels(jsonb) to authenticated, anon;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-pe-a@example.test', 'Pe A'),
  (public.fz_tid('b1'), 'fz-pe-b@example.test', 'Pe B'),
  (public.fz_tid('c1'), 'fz-pe-c@example.test', 'Pe C'),
  (public.fz_tid('d1'), 'fz-pe-d@example.test', 'Pe D'),
  (public.fz_tid('e1'), 'fz-pe-e@example.test', 'Pe E'),
  (public.fz_tid('91'), 'fz-pe-g@example.test', 'Pe G'),
  (public.fz_tid('f1'), 'fz-pe-o@example.test', 'Pe O');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status, closed_at) values
  (public.fz_tid('11'), public.fz_tid('a1'), public.fz_tid('b1'), 'active', null),
  (public.fz_tid('12'), public.fz_tid('c1'), public.fz_tid('d1'), 'pending', null),
  (public.fz_tid('13'), public.fz_tid('e1'), public.fz_tid('91'), 'closed', now());
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status) values
  (public.fz_tid('21'), public.fz_tid('11'), 2026, 3, '2026-03-01', '2026-03-31', 'open'),
  (public.fz_tid('22'), public.fz_tid('11'), 2026, 4, '2026-04-01', '2026-04-30', 'settled'),
  (public.fz_tid('23'), public.fz_tid('11'), 2026, 5, '2026-05-01', '2026-05-31', 'open'),
  (public.fz_tid('24'), public.fz_tid('12'), 2026, 2, '2026-02-01', '2026-02-28', 'open'),
  (public.fz_tid('25'), public.fz_tid('13'), 2026, 1, '2026-01-01', '2026-01-31', 'open');

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_list_periods', 'fz_create_period')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  2, 'the 2 period RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname in ('fz_list_periods', 'fz_create_period')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no period function has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_list_periods', 'fz_create_period')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no period RPC takes a caller identity parameter');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_periods'),
  1, 'finanzapp_periods has exactly one policy (select as an active member)');
select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_periods'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['created_at', 'end_date', 'household_id', 'id', 'month', 'start_date', 'status', 'year'],
  'authenticated has column-level SELECT on every period column');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_periods', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_periods', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_periods (RPC only)');
select ok(not has_any_column_privilege('anon', 'public.finanzapp_periods', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_periods', 'delete'),
  'anon has no privilege on finanzapp_periods');
select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_periods'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_periods for anon, authenticated or PUBLIC');

-- ---------------------------------------------------------------------------------------------
-- Anon and unauthenticated callers.
-- ---------------------------------------------------------------------------------------------
set local role anon;
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('11')), '42501', null, 'anon cannot call fz_list_periods');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 6) $$, public.fz_tid('11')), '42501', null, 'anon cannot call fz_create_period');
select throws_ok($$ select count(*) from public.finanzapp_periods $$, '42501', null, 'anon cannot read finanzapp_periods');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('11')), 'FZ401', 'Tu sesión expiró. Inicia sesión de nuevo',
  'no session: fz_list_periods raises FZ401');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 6) $$, public.fz_tid('11')), 'FZ401', null,
  'no session: fz_create_period raises FZ401');
reset role;
select is(public.fz_test_prows(public.fz_tid('11')), 3, 'nothing was written without a session');

-- ---------------------------------------------------------------------------------------------
-- List: both active members see the household periods, newest first (Go: ORDER BY year DESC, month DESC).
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
insert into fz_res select 'l1', public.fz_list_periods(public.fz_tid('11'));
select is(public.fz_test_labels((select v from fz_res where k = 'l1')), '2026-05,2026-04,2026-03', 'A lists the 3 periods newest first');
select is((select array_agg(k order by k) from jsonb_object_keys((select v -> 0 from fz_res where k = 'l1')) k),
  array['created_at', 'end_date', 'household_id', 'id', 'month', 'start_date', 'status', 'year'],
  'the period JSON carries exactly the keys Period.fromJson reads (plus created_at)');
select is((select v -> 0 ->> 'start_date' from fz_res where k = 'l1') || '/' || (select v -> 0 ->> 'end_date' from fz_res where k = 'l1'),
  '2026-05-01T00:00:00Z/2026-05-31T00:00:00Z', 'dates use the Go list format (date at 00:00:00Z)');
select is((select v -> 1 ->> 'status' from fz_res where k = 'l1'), 'settled', 'the settled period is listed with its status');
select is((select v -> 0 ->> 'household_id' from fz_res where k = 'l1'), public.fz_tid('11')::text, 'periods carry their household id');
select is((select v -> 0 ->> 'id' from fz_res where k = 'l1'), public.fz_tid('23')::text, 'periods carry their id');
select is(public.fz_test_pvisible(public.fz_tid('11')), 3, 'A sees the 3 rows through the policy');
select is(public.fz_test_pvisible(public.fz_tid('12')) + public.fz_test_pvisible(public.fz_tid('13')), 0,
  'A sees no period of the pending or the closed household');

select public.fz_test_as(public.fz_tid('b1'));
select is(public.fz_test_labels(public.fz_list_periods(public.fz_tid('11'))), '2026-05,2026-04,2026-03', 'B (partner) lists the same periods');
select is(public.fz_test_pvisible(public.fz_tid('11')), 3, 'B sees the 3 rows through the policy');

-- ---------------------------------------------------------------------------------------------
-- Denial: outsider, pending parties, closed household, nonexistent id (one uniform FZ403, nothing leaks).
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('f1'));
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('11')), 'FZ403', 'No tienes acceso a este hogar',
  'O (outsider) cannot list periods');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 6) $$, public.fz_tid('11')), 'FZ403', 'No tienes acceso a este hogar',
  'O (outsider) cannot create periods');
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('99')), 'FZ403', 'No tienes acceso a este hogar',
  'a nonexistent household answers the same FZ403 (no existence leak)');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 6) $$, public.fz_tid('99')), 'FZ403', 'No tienes acceso a este hogar',
  'creating in a nonexistent household answers the same FZ403');
select is(public.fz_test_pvisible(public.fz_tid('11')), 0, 'O sees no period row through the policy');

select public.fz_test_as(public.fz_tid('c1'));
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('12')), 'FZ403', null, 'C (requester of a PENDING household) cannot list its periods');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 6) $$, public.fz_tid('12')), 'FZ403', null, 'C cannot create a period in a PENDING household');
select is(public.fz_test_pvisible(public.fz_tid('12')), 0, 'C sees no period of the pending household through the policy');
select public.fz_test_as(public.fz_tid('d1'));
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('12')), 'FZ403', null, 'D (pending invitee) cannot list periods');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 6) $$, public.fz_tid('12')), 'FZ403', null, 'D cannot create a period');
select is(public.fz_test_pvisible(public.fz_tid('12')), 0, 'D sees no period of the pending household through the policy');

select public.fz_test_as(public.fz_tid('e1'));
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('13')), 'FZ403', null, 'E (admin of a CLOSED household) cannot list periods');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 6) $$, public.fz_tid('13')), 'FZ403', null, 'E cannot create a period in a CLOSED household');
select is(public.fz_test_pvisible(public.fz_tid('13')), 0, 'E sees no period of the closed household through the policy');
select public.fz_test_as(public.fz_tid('91'));
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('13')), 'FZ403', null, 'G (partner of a CLOSED household) cannot list periods');

-- A member of another household cannot reach H1.
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('13')), 'FZ403', null, 'A cannot list the periods of another household');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 6) $$, public.fz_tid('13')), 'FZ403', null, 'A cannot create a period in another household');
reset role;
select is(public.fz_test_prows(public.fz_tid('11')) + public.fz_test_prows(public.fz_tid('12')) + public.fz_test_prows(public.fz_tid('13')), 5,
  'all denied attempts created no period row');
set local role authenticated;

-- ---------------------------------------------------------------------------------------------
-- Create: Bogota calendar month dates, idempotent find-or-create.
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('a1'));
insert into fz_res select 'c1', public.fz_create_period(public.fz_tid('11'), 2026, 6);
select is((select v ->> 'status' from fz_res where k = 'c1'), 'open', 'a new period is open');
select is((select v ->> 'start_date' from fz_res where k = 'c1') || '/' || (select v ->> 'end_date' from fz_res where k = 'c1'),
  '2026-06-01T00:00:00Z/2026-06-30T00:00:00Z', 'June: first and last day of the month');
select is((select (v ->> 'year') || '-' || (v ->> 'month') || '/' || (v ->> 'household_id') from fz_res where k = 'c1'),
  '2026-6/' || public.fz_tid('11')::text, 'the response carries year, month and household');
select is(public.fz_test_labels(public.fz_list_periods(public.fz_tid('11'))), '2026-06,2026-05,2026-04,2026-03', 'the new period shows up first in the list');
select is(public.fz_test_pvisible(public.fz_tid('11')), 4, 'the new row is visible through the policy');

-- Idempotent: B (partner) asks for the same month and gets the same row; nothing duplicates.
select public.fz_test_as(public.fz_tid('b1'));
insert into fz_res select 'c2', public.fz_create_period(public.fz_tid('11'), 2026, 6);
select is((select v ->> 'id' from fz_res where k = 'c2'), (select v ->> 'id' from fz_res where k = 'c1'),
  'creating an existing month returns the same period (idempotent find-or-create; Go answered 409)');
reset role;
select is(public.fz_test_prows(public.fz_tid('11')), 4, 'still exactly one row for the month');
set local role authenticated;

-- An existing SETTLED period is returned untouched (creating is not a mutation of it).
select public.fz_test_as(public.fz_tid('a1'));
select is((public.fz_create_period(public.fz_tid('11'), 2026, 4) ->> 'status') || '/' || (public.fz_create_period(public.fz_tid('11'), 2026, 4) ->> 'id'),
  'settled/' || public.fz_tid('22')::text, 'a settled period is returned as it is, not reopened or duplicated');

-- Month lengths on the calendar: leap February, non-leap February, December and year boundaries.
select is((public.fz_create_period(public.fz_tid('11'), 2028, 2) ->> 'end_date'), '2028-02-29T00:00:00Z', 'leap February ends on the 29th');
select is((public.fz_create_period(public.fz_tid('11'), 2027, 2) ->> 'end_date'), '2027-02-28T00:00:00Z', 'non-leap February ends on the 28th');
select is((public.fz_create_period(public.fz_tid('11'), 2026, 12) ->> 'start_date') || '/' || (public.fz_create_period(public.fz_tid('11'), 2026, 12) ->> 'end_date'),
  '2026-12-01T00:00:00Z/2026-12-31T00:00:00Z', 'December spans the whole month');
select is((public.fz_create_period(public.fz_tid('11'), 1900, 1) ->> 'start_date'), '1900-01-01T00:00:00Z', 'lower year bound 1900 is accepted');
select is((public.fz_create_period(public.fz_tid('11'), 2200, 12) ->> 'end_date'), '2200-12-31T00:00:00Z', 'upper year bound 2200 is accepted');

-- Validation (Go accepted anything and stored it): FZ400, nothing written.
reset role;
select is(public.fz_test_prows(public.fz_tid('11')), 9, 'baseline before the validation attempts (3 fixtures + 6 created)');
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 0) $$, public.fz_tid('11')), 'FZ400', 'El mes debe estar entre 1 y 12', 'month 0 is rejected');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, 13) $$, public.fz_tid('11')), 'FZ400', 'El mes debe estar entre 1 y 12', 'month 13 is rejected');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, -1) $$, public.fz_tid('11')), 'FZ400', null, 'a negative month is rejected');
select throws_ok(format($$ select public.fz_create_period('%s', 2026, null) $$, public.fz_tid('11')), 'FZ400', null, 'a null month is rejected');
select throws_ok(format($$ select public.fz_create_period('%s', 1899, 6) $$, public.fz_tid('11')), 'FZ400', 'El año debe estar entre 1900 y 2200', 'year 1899 is rejected');
select throws_ok(format($$ select public.fz_create_period('%s', 2201, 6) $$, public.fz_tid('11')), 'FZ400', 'El año debe estar entre 1900 y 2200', 'year 2201 is rejected');
select throws_ok(format($$ select public.fz_create_period('%s', null, 6) $$, public.fz_tid('11')), 'FZ400', null, 'a null year is rejected');
select throws_ok($$ select public.fz_create_period(null, 2026, 6) $$, 'FZ403', null, 'a null household is denied like any unknown household');
select throws_ok($$ select public.fz_list_periods(null) $$, 'FZ403', null, 'listing a null household is denied');
reset role;
select is(public.fz_test_prows(public.fz_tid('11')), 9, 'rejected attempts created no row');
set local role authenticated;

-- ---------------------------------------------------------------------------------------------
-- Direct DML is not possible for a client, even as an active member.
-- ---------------------------------------------------------------------------------------------
select throws_ok(format($$ insert into public.finanzapp_periods (household_id, year, month, start_date, end_date) values ('%s', 2030, 1, '2030-01-01', '2030-01-31') $$, public.fz_tid('11')),
  '42501', null, 'a member cannot insert a period directly');
select throws_ok(format($$ update public.finanzapp_periods set status = 'open' where id = '%s' $$, public.fz_tid('22')),
  '42501', null, 'a member cannot reopen a settled period directly');
select throws_ok(format($$ delete from public.finanzapp_periods where id = '%s' $$, public.fz_tid('21')),
  '42501', null, 'a member cannot delete a period directly');

-- ---------------------------------------------------------------------------------------------
-- Compatibility with the transaction path (fz_tx_period_for): the same Bogota month resolves to the same row.
-- ---------------------------------------------------------------------------------------------
reset role;
select is(public.fz_tx_period_for(public.fz_tid('11'), '2026-06-15T12:00:00Z'), (select (v ->> 'id')::uuid from fz_res where k = 'c1'),
  'a transaction in June resolves to the period fz_create_period made');
insert into fz_res select 'p7', to_jsonb(public.fz_tx_period_for(public.fz_tid('11'), '2026-08-01T04:30:00Z')::text);
select is(public.fz_tx_period_for(public.fz_tid('11'), '2026-07-31T12:00:00Z')::text, (select v #>> '{}' from fz_res where k = 'p7'),
  '2026-08-01 04:30 UTC (= 2026-07-31 23:30 Bogota) resolves to July: period created by the transaction path');
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_create_period(public.fz_tid('11'), 2026, 7) ->> 'id', (select v #>> '{}' from fz_res where k = 'p7'),
  'fz_create_period returns the July period the transaction path created');
reset role;
select is((select count(*)::int from public.finanzapp_periods where household_id = public.fz_tid('11') and year = 2026 and month = 7), 1,
  'creating July after the transaction path made it yields a single row');
set local role authenticated;

-- ---------------------------------------------------------------------------------------------
-- Removed member: access disappears immediately; the admin keeps theirs; closing ends everything.
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, public.fz_tid('11'), public.fz_tid('b1')), 'A removes B');
select public.fz_test_as(public.fz_tid('b1'));
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('11')), 'FZ403', 'No tienes acceso a este hogar', 'B (removed) cannot list periods');
select throws_ok(format($$ select public.fz_create_period('%s', 2031, 1) $$, public.fz_tid('11')), 'FZ403', null, 'B (removed) cannot create periods');
select is(public.fz_test_pvisible(public.fz_tid('11')), 0, 'B (removed) sees no period row, immediately');
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_create_period('%s', 2031, 1) $$, public.fz_tid('11')), 'A (still active) can create a period');
select lives_ok(format($$ select public.fz_close_household('%s') $$, public.fz_tid('11')), 'A closes the household');
select throws_ok(format($$ select public.fz_list_periods('%s') $$, public.fz_tid('11')), 'FZ403', null, 'after closing, A cannot list periods');
select throws_ok(format($$ select public.fz_create_period('%s', 2031, 2) $$, public.fz_tid('11')), 'FZ403', null, 'after closing, A cannot create periods');
select is(public.fz_test_pvisible(public.fz_tid('11')), 0, 'after closing, A sees no period row');
reset role;
select ok(public.fz_test_prows(public.fz_tid('11')) >= 10, 'closing and removing deleted no period row (history is kept)');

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
