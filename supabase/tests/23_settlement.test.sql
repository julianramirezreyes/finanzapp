-- pgTAP: period settlement (C9.a slice 3; spec RPC-1, RPC-2, RPC-13, RPC-14, RLS-3, RLS-5, HH-1; design D5/D6).
-- Ports finanzapp-backend settlement_service.go + settlement_row.go + settlement_handler.go
-- (POST /periods/{p}/settle toggle, GET /periods/{p}/settlement) behind fz_toggle_settlement and fz_get_settlement,
-- and adds the SELECT policy + column grants on finanzapp_settlements (RPC-only writes).
--
-- Users: A (admin of H1) and B (partner of H1, removed at the end), C and D (second active household H2),
-- E and G (pending household H3), X and Z (closed household H4), O (outsider).
-- Money fixtures (spec RPC-1, exact): proportional 3,000,000 / 1,000,000 incomes with expenses 400,000 / 600,000 ->
-- amount due 350,000; equal 50/50; custom 1.4 clamps to 1; zero income 0.5; rounding 100.01 -> 50.01 / 50.00;
-- balanced -> no debtor or creditor; excluded items ignored; reopen restores; atomicity (a failure mid-way leaves the
-- period open / settled exactly as it was). Also: Go quirks (settled period returns the FROZEN row, legacy settled
-- without a row returns a preview, missing snapshot settles at zero, proportions stored with 4 decimals), toggle
-- semantics (second call reopens), locked period (FZ423), cross-household and cross-user isolation, outsider / pending /
-- closed / removed / nonexistent denial with one uniform FZ403, policy and column grants, no direct DML, anon and
-- unauthenticated denial, no identity parameter, SECURITY DEFINER catalog discipline.
begin;
select plan(109);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000023' || s)::uuid $$;
create function public.fz_test_as(p_user uuid) returns void language sql as
$$ select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', p_user), true) $$;

-- Period of H1 for (year, month), created open with a snapshot and its items (superuser fixture helper).
-- Amounts <= 0 are skipped, so a scenario lists only what exists.
create function public.fz_test_seed(p_year int, p_month int, a_inc numeric, b_inc numeric, a_exp numeric, b_exp numeric)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_p uuid; v_s uuid;
begin
  insert into public.finanzapp_periods (household_id, year, month, start_date, end_date, status)
  values (public.fz_tid('11'), p_year, p_month, make_date(p_year, p_month, 1), (make_date(p_year, p_month, 1) + interval '1 month - 1 day')::date, 'open')
  returning id into v_p;
  insert into public.finanzapp_household_snapshots (household_id, year, month) values (public.fz_tid('11'), p_year, p_month)
  returning id into v_s;
  if a_inc > 0 then insert into public.finanzapp_household_items (snapshot_id, user_id, amount, type, date) values (v_s, public.fz_tid('a1'), a_inc, 'income', now()); end if;
  if b_inc > 0 then insert into public.finanzapp_household_items (snapshot_id, user_id, amount, type, date) values (v_s, public.fz_tid('b1'), b_inc, 'income', now()); end if;
  if a_exp > 0 then insert into public.finanzapp_household_items (snapshot_id, user_id, amount, type, date) values (v_s, public.fz_tid('a1'), a_exp, 'expense', now()); end if;
  if b_exp > 0 then insert into public.finanzapp_household_items (snapshot_id, user_id, amount, type, date) values (v_s, public.fz_tid('b1'), b_exp, 'expense', now()); end if;
  return v_p;
end $$;
-- Extra item in the snapshot of (year, month) of H1: user tag a1/b1/f1/null, type, amount, excluded flag.
create function public.fz_test_item(p_year int, p_month int, p_user uuid, p_type text, p_amount numeric, p_excluded boolean)
returns void language sql security definer set search_path = '' as $$
  insert into public.finanzapp_household_items (snapshot_id, user_id, amount, type, date, is_excluded)
  select s.id, p_user, p_amount, p_type, now(), p_excluded from public.finanzapp_household_snapshots s
   where s.household_id = public.fz_tid('11') and s.year = p_year and s.month = p_month $$;
-- Budget config of H1: method + custom split (null method deletes the row = "no config").
create function public.fz_test_cfg(p_method text, p_custom numeric) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.finanzapp_budget_configs where household_id = public.fz_tid('11');
  if p_method is not null then
    insert into public.finanzapp_budget_configs (household_id, split_method, custom_split_a) values (public.fz_tid('11'), p_method, p_custom);
  end if;
end $$;
create function public.fz_test_pid(p_year int, p_month int) returns uuid language sql stable security definer set search_path = '' as
$$ select p.id from public.finanzapp_periods p where p.household_id = public.fz_tid('11') and p.year = p_year and p.month = p_month $$;
create function public.fz_test_status(p_period uuid) returns text language sql stable security definer set search_path = '' as
$$ select p.status from public.finanzapp_periods p where p.id = p_period $$;
create function public.fz_test_rows(p_period uuid) returns integer language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_settlements s where s.period_id = p_period $$;
-- Stored frozen row as one string (superuser view).
create function public.fz_test_row(p_period uuid) returns text language sql stable security definer set search_path = '' as
$$ select 'inc=' || trim_scale(s.total_income_a) || '/' || trim_scale(s.total_income_b) || ' total=' || trim_scale(s.total_household_expenses)
       || ' prop=' || s.proportion_a || '/' || s.proportion_b || ' resp=' || trim_scale(s.responsibility_a) || '/' || trim_scale(s.responsibility_b)
       || ' paid=' || trim_scale(s.paid_a) || '/' || trim_scale(s.paid_b) || ' delta=' || trim_scale(s.delta_a) || '/' || trim_scale(s.delta_b)
       || ' debtor=' || coalesce(case when s.debtor_user_id = public.fz_tid('a1') then 'A' when s.debtor_user_id = public.fz_tid('b1') then 'B' end, '-')
       || ' creditor=' || coalesce(case when s.creditor_user_id = public.fz_tid('a1') then 'A' when s.creditor_user_id = public.fz_tid('b1') then 'B' end, '-')
       || ' due=' || trim_scale(s.amount_due) || ' status=' || s.status
     from public.finanzapp_settlements s where s.period_id = p_period $$;
-- A settlement JSON as one compact string.
create function public.fz_test_fmt(j jsonb) returns text language sql immutable as
$$ select 'T=' || trim_scale((j ->> 'total_amount')::numeric)
       || ' S=' || trim_scale((j ->> 'share_a')::numeric) || '/' || trim_scale((j ->> 'share_b')::numeric)
       || ' P=' || trim_scale((j ->> 'paid_by_a')::numeric) || '/' || trim_scale((j ->> 'paid_by_b')::numeric)
       || ' D=' || trim_scale((j ->> 'diff_a')::numeric) || '/' || trim_scale((j ->> 'diff_b')::numeric)
       || ' debtor=' || coalesce(case j ->> 'debtor_id' when public.fz_tid('a1')::text then 'A' when public.fz_tid('b1')::text then 'B' end, '-')
       || ' creditor=' || coalesce(case j ->> 'creditor_id' when public.fz_tid('a1')::text then 'A' when public.fz_tid('b1')::text then 'B' end, '-')
       || ' due=' || trim_scale((j ->> 'balance')::numeric)
       || ' prop=' || trim_scale((j ->> 'proportion_a')::numeric) || '/' || trim_scale((j ->> 'proportion_b')::numeric) $$;
grant execute on function public.fz_tid(text), public.fz_test_as(uuid), public.fz_test_status(uuid), public.fz_test_fmt(jsonb),
  public.fz_test_rows(uuid), public.fz_test_row(uuid), public.fz_test_pid(int, int) to authenticated, anon;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-se-a@example.test', 'Se A'),
  (public.fz_tid('b1'), 'fz-se-b@example.test', 'Se B'),
  (public.fz_tid('c1'), 'fz-se-c@example.test', 'Se C'),
  (public.fz_tid('d1'), 'fz-se-d@example.test', 'Se D'),
  (public.fz_tid('e1'), 'fz-se-e@example.test', 'Se E'),
  (public.fz_tid('91'), 'fz-se-g@example.test', 'Se G'),
  (public.fz_tid('f1'), 'fz-se-o@example.test', 'Se O'),
  (public.fz_tid('c2'), 'fz-se-x@example.test', 'Se X'),
  (public.fz_tid('c3'), 'fz-se-z@example.test', 'Se Z');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status, closed_at) values
  (public.fz_tid('11'), public.fz_tid('a1'), public.fz_tid('b1'), 'active', null),
  (public.fz_tid('12'), public.fz_tid('c1'), public.fz_tid('d1'), 'active', null),
  (public.fz_tid('13'), public.fz_tid('e1'), public.fz_tid('91'), 'pending', null),
  (public.fz_tid('14'), public.fz_tid('c2'), public.fz_tid('c3'), 'closed', now());
-- H2 / H3 / H4 each have a period (H2 also a settled one with a frozen row) to prove isolation.
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status) values
  (public.fz_tid('31'), public.fz_tid('12'), 2026, 1, '2026-01-01', '2026-01-31', 'open'),
  (public.fz_tid('32'), public.fz_tid('13'), 2026, 1, '2026-01-01', '2026-01-31', 'open'),
  (public.fz_tid('33'), public.fz_tid('14'), 2026, 1, '2026-01-01', '2026-01-31', 'open');

-- H1 scenarios (one period each).
select public.fz_test_cfg('proportional', 0.5);
select public.fz_test_seed(2026, 1, 3000000, 1000000, 400000, 600000);   -- S1 proportional 0.75
select public.fz_test_seed(2026, 2, 10000000, 1, 100, 0);                 -- S2 equal (incomes irrelevant)
select public.fz_test_seed(2026, 3, 1, 1, 100, 100);                      -- S3 custom 1.4
select public.fz_test_seed(2026, 4, 0, 0, 50, 30);                        -- S4 zero income, proportional
select public.fz_test_seed(2026, 5, 0, 0, 50, 30);                        -- S5 zero income, no config
select public.fz_test_seed(2026, 6, 1, 1, 100.01, 0);                     -- S6 rounding
select public.fz_test_seed(2026, 7, 1, 1, 50, 50);                        -- S7 balanced
select public.fz_test_seed(2026, 8, 1000000, 1000000, 100, 0);            -- S8 excluded items
select public.fz_test_item(2026, 8, public.fz_tid('b1'), 'income', 8000000, true);
select public.fz_test_item(2026, 8, public.fz_tid('a1'), 'expense', 900, true);
select public.fz_test_item(2026, 8, public.fz_tid('f1'), 'expense', 777, false);   -- a non-member payer
select public.fz_test_item(2026, 8, null, 'expense', 555, false);                  -- no payer
select public.fz_test_item(2026, 8, public.fz_tid('f1'), 'income', 5000000, false);
select public.fz_test_seed(2026, 10, 1000000, 2000000, 100, 0);          -- S10 one third
select public.fz_test_seed(2026, 11, 1, 1, 10, 10);                       -- S11 locked
select public.fz_test_seed(2026, 12, 1, 1, 10, 10);                       -- S12 legacy settled without row
select public.fz_test_seed(2027, 1, 1, 1, 100, 0);                        -- atomic settle
select public.fz_test_seed(2027, 2, 1, 1, 100, 0);                        -- atomic reopen
select public.fz_test_seed(2027, 3, 1, 1, 0.01, 0);                       -- tiny total
select public.fz_test_seed(2027, 4, 1, 1, 100, 0);                        -- custom 0.6
select public.fz_test_seed(2027, 5, 1, 1, 100, 0);                        -- custom -0.3
select public.fz_test_seed(2027, 6, 1, 1, 0.03, 0);                       -- three cents under equal: the 0.01 diff is above the 0.005 threshold
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status) values
  (public.fz_tid('34'), public.fz_tid('11'), 2026, 9, '2026-09-01', '2026-09-30', 'open');   -- S9 no snapshot at all
update public.finanzapp_periods set status = 'locked' where id = public.fz_test_pid(2026, 11);
update public.finanzapp_periods set status = 'settled' where id = public.fz_test_pid(2026, 12);

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_toggle_settlement', 'fz_get_settlement')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  2, 'the 2 settlement RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname in ('fz_toggle_settlement', 'fz_get_settlement', 'fz_settlement_compute', 'fz_settlement_row_json')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no settlement function has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_settlement_compute', 'fz_settlement_row_json')
              and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))),
  0, 'the internal settlement helpers are not executable by any API role');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_toggle_settlement', 'fz_get_settlement')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%' or arg ilike '%household%')),
  0, 'no settlement RPC takes a caller identity or household parameter (the period alone decides)');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_settlements'),
  1, 'finanzapp_settlements has exactly one policy (select as an active member of the period household)');
select is((select count(*)::int from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_settlements'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  (select count(*)::int from information_schema.columns where table_schema = 'public' and table_name = 'finanzapp_settlements'),
  'authenticated has column-level SELECT on every settlement column');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_settlements', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_settlements', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_settlements (RPC only)');
select ok(not has_any_column_privilege('anon', 'public.finanzapp_settlements', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_settlements', 'delete'),
  'anon has no privilege on finanzapp_settlements');
select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_settlements'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_settlements for anon, authenticated or PUBLIC');

-- ---------------------------------------------------------------------------------------------
-- Anon and unauthenticated callers.
-- ---------------------------------------------------------------------------------------------
set local role anon;
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 1)), '42501', null, 'anon cannot call fz_toggle_settlement');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_test_pid(2026, 1)), '42501', null, 'anon cannot call fz_get_settlement');
select throws_ok($$ select count(*) from public.finanzapp_settlements $$, '42501', null, 'anon cannot read finanzapp_settlements');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 1)), 'FZ401', 'Tu sesión expiró. Inicia sesión de nuevo',
  'no session: fz_toggle_settlement raises FZ401');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_test_pid(2026, 1)), 'FZ401', null, 'no session: fz_get_settlement raises FZ401');
reset role;
select is(public.fz_test_status(public.fz_test_pid(2026, 1)) || '/' || public.fz_test_rows(public.fz_test_pid(2026, 1)), 'open/0', 'nothing changed without a session');

-- ---------------------------------------------------------------------------------------------
-- Denial: outsider, other household, pending, closed, nonexistent (one uniform FZ403, nothing changes).
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('f1'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 1)), 'FZ403', 'No tienes acceso a este periodo', 'O (outsider) cannot settle');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_test_pid(2026, 1)), 'FZ403', 'No tienes acceso a este periodo', 'O (outsider) cannot read a settlement');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_tid('99')), 'FZ403', 'No tienes acceso a este periodo',
  'a nonexistent period answers the same FZ403 (no existence leak)');
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_tid('99')), 'FZ403', 'No tienes acceso a este periodo', 'settling a nonexistent period answers the same FZ403');
select throws_ok($$ select public.fz_toggle_settlement(null) $$, 'FZ403', null, 'a null period is denied like any unknown period');
select throws_ok($$ select public.fz_get_settlement(null) $$, 'FZ403', null, 'reading a null period is denied');

-- C (member of ANOTHER active household) cannot touch H1's period, nor can A touch H2's.
select public.fz_test_as(public.fz_tid('c1'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 1)), 'FZ403', null, 'C (other household) cannot settle a period of H1');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_test_pid(2026, 1)), 'FZ403', null, 'C (other household) cannot read a settlement of H1');
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_tid('31')), 'FZ403', null, 'A cannot settle a period of H2');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_tid('31')), 'FZ403', null, 'A cannot read a settlement of H2');
-- E / G: PENDING household. X / Z: CLOSED household.
select public.fz_test_as(public.fz_tid('e1'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_tid('32')), 'FZ403', null, 'E (requester of a PENDING household) cannot settle');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_tid('32')), 'FZ403', null, 'E cannot read a PENDING household settlement');
select public.fz_test_as(public.fz_tid('91'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_tid('32')), 'FZ403', null, 'G (pending invitee) cannot settle');
select public.fz_test_as(public.fz_tid('c2'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_tid('33')), 'FZ403', null, 'X (admin of a CLOSED household) cannot settle');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_tid('33')), 'FZ403', null, 'X cannot read a CLOSED household settlement');
select public.fz_test_as(public.fz_tid('c3'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_tid('33')), 'FZ403', null, 'Z (partner of a CLOSED household) cannot settle');
reset role;
select is((select count(*)::int from public.finanzapp_settlements), 0, 'all denied attempts wrote no settlement');
select is((select count(*)::int from public.finanzapp_periods where status = 'settled'), 1, 'and settled no period (only the legacy fixture is settled)');
set local role authenticated;

-- ---------------------------------------------------------------------------------------------
-- S1 spec fixture: proportional, incomes 3,000,000 / 1,000,000, expenses 400,000 / 600,000.
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('a1'));
insert into fz_res select 'p1', public.fz_get_settlement(public.fz_test_pid(2026, 1));
select is(public.fz_test_fmt((select v from fz_res where k = 'p1')),
  'T=1000000 S=750000/250000 P=400000/600000 D=-350000/350000 debtor=A creditor=B due=350000 prop=0.75/0.25',
  'S1 preview: shareA 750,000, shareB 250,000, diffA -350,000, diffB +350,000, creditor B, debtor A, amount due 350,000');
select is((select array_agg(k order by k) from jsonb_object_keys((select v from fz_res where k = 'p1')) k),
  array['balance', 'creditor_id', 'debtor_id', 'diff_a', 'diff_b', 'paid_by_a', 'paid_by_b', 'period_id', 'proportion_a', 'proportion_b',
        'share_a', 'share_b', 'total_amount'],
  'the settlement JSON carries the keys of Go domain.Settlement that Settlement.fromJson reads');
select is((select v ->> 'period_id' from fz_res where k = 'p1'), public.fz_test_pid(2026, 1)::text, 'the settlement carries its period id');
select is((select v ->> 'debtor_id' from fz_res where k = 'p1'), public.fz_tid('a1')::text, 'debtor_id is the user id of A');
select is(public.fz_test_status(public.fz_test_pid(2026, 1)) || '/' || public.fz_test_rows(public.fz_test_pid(2026, 1)), 'open/0', 'a preview changes nothing');

insert into fz_res select 's1', public.fz_toggle_settlement(public.fz_test_pid(2026, 1));
select is(public.fz_test_fmt((select v from fz_res where k = 's1')),
  'T=1000000 S=750000/250000 P=400000/600000 D=-350000/350000 debtor=A creditor=B due=350000 prop=0.75/0.25',
  'S1 settle returns the same numbers');
select is(public.fz_test_status(public.fz_test_pid(2026, 1)) || '/' || public.fz_test_rows(public.fz_test_pid(2026, 1)), 'settled/1', 'S1 settled: status settled and the frozen row exists');
reset role;
select is(public.fz_test_row(public.fz_test_pid(2026, 1)),
  'inc=3000000/1000000 total=1000000 prop=0.7500/0.2500 resp=750000/250000 paid=400000/600000 delta=-350000/350000 debtor=A creditor=B due=350000 status=pending',
  'S1 frozen row: incomes, proportions, responsibilities, paid, deltas, debtor/creditor, amount due, status pending');
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));

-- A settled period returns the FROZEN row even if the snapshot changes afterwards (spec "read settled").
reset role;
select public.fz_test_item(2026, 1, public.fz_tid('a1'), 'expense', 1000, false);
set local role authenticated;
select public.fz_test_as(public.fz_tid('b1'));
select is(public.fz_test_fmt(public.fz_get_settlement(public.fz_test_pid(2026, 1))),
  'T=1000000 S=750000/250000 P=400000/600000 D=-350000/350000 debtor=A creditor=B due=350000 prop=0.75/0.25',
  'S1 read after the snapshot changed: B (partner) still sees the frozen values');
-- Policy: both members see the frozen row, nobody else.
select is((select count(*)::int from public.finanzapp_settlements), 1, 'B sees the frozen row through the policy');
select public.fz_test_as(public.fz_tid('a1'));
select is((select count(*)::int from public.finanzapp_settlements), 1, 'A sees the frozen row through the policy');
select is((select amount_due from public.finanzapp_settlements where period_id = public.fz_test_pid(2026, 1)), 350000.00, 'the policy exposes the stored amount due');
select public.fz_test_as(public.fz_tid('c1'));
select is((select count(*)::int from public.finanzapp_settlements), 0, 'C (other household) sees no settlement row');
select public.fz_test_as(public.fz_tid('f1'));
select is((select count(*)::int from public.finanzapp_settlements), 0, 'O (outsider) sees no settlement row');

-- Direct DML is not possible even for an active member.
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ delete from public.finanzapp_settlements where period_id = '%s' $$, public.fz_test_pid(2026, 1)), '42501', null, 'a member cannot delete a frozen row directly');
select throws_ok(format($$ update public.finanzapp_settlements set amount_due = 0 where period_id = '%s' $$, public.fz_test_pid(2026, 1)), '42501', null, 'a member cannot edit a frozen row directly');
select throws_ok(format($$ insert into public.finanzapp_settlements (period_id, total_income_a, total_income_b, total_household_expenses, proportion_a, proportion_b,
  responsibility_a, responsibility_b, paid_a, paid_b, delta_a, delta_b, amount_due) values ('%s', 0, 0, 0, 0.5, 0.5, 0, 0, 0, 0, 0, 0, 0) $$, public.fz_test_pid(2026, 3)),
  '42501', null, 'a member cannot insert a settlement directly');
select throws_ok(format($$ update public.finanzapp_periods set status = 'open' where id = '%s' $$, public.fz_test_pid(2026, 1)), '42501', null,
  'a member cannot reopen a period directly');

-- Reopen by the PARTNER (Go: any active member toggles), then the live preview over the changed snapshot.
select public.fz_test_as(public.fz_tid('b1'));
insert into fz_res select 'r1', public.fz_toggle_settlement(public.fz_test_pid(2026, 1));
select is(public.fz_test_status(public.fz_test_pid(2026, 1)) || '/' || public.fz_test_rows(public.fz_test_pid(2026, 1)), 'open/0',
  'reopen: the period is open again and the frozen row is deleted');
select is(public.fz_test_fmt((select v from fz_res where k = 'r1')),
  'T=1001000 S=750750/250250 P=401000/600000 D=-349750/349750 debtor=A creditor=B due=349750 prop=0.75/0.25',
  'reopen returns the live preview over the CURRENT items (A paid 1,000 more)');
select is((select count(*)::int from public.finanzapp_settlements), 0, 'nobody sees a frozen row after the reopen');
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_get_settlement(public.fz_test_pid(2026, 1))), public.fz_test_fmt((select v from fz_res where k = 'r1')),
  'reading an open period gives the live preview');
-- Settle again: the row is rebuilt from the current data (one row, upsert semantics).
insert into fz_res select 's1b', public.fz_toggle_settlement(public.fz_test_pid(2026, 1));
select is(public.fz_test_status(public.fz_test_pid(2026, 1)) || '/' || public.fz_test_rows(public.fz_test_pid(2026, 1)), 'settled/1', 'settling again freezes a single row');
select is(public.fz_test_fmt(public.fz_get_settlement(public.fz_test_pid(2026, 1))),
  'T=1001000 S=750750/250250 P=401000/600000 D=-349750/349750 debtor=A creditor=B due=349750 prop=0.75/0.25',
  'the new frozen row holds the recomputed numbers');
-- Toggle semantics (Go): a second call is not "denied", it reopens; a third settles again.
select lives_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 1)), 'double toggle: the second call reopens (Go toggle semantics)');
select is(public.fz_test_status(public.fz_test_pid(2026, 1)) || '/' || public.fz_test_rows(public.fz_test_pid(2026, 1)), 'open/0', 'after two toggles the period is open with no row');

-- ---------------------------------------------------------------------------------------------
-- S2 equal split: 50/50 regardless of incomes (A paid 100, B nothing).
-- ---------------------------------------------------------------------------------------------
reset role;
select public.fz_test_cfg('equal', 0.5);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2026, 2))),
  'T=100 S=50/50 P=100/0 D=50/-50 debtor=B creditor=A due=50 prop=0.5/0.5', 'S2 equal: shareA = shareB = 50, creditor A, debtor B, amount 50');
reset role;
select is(public.fz_test_row(public.fz_test_pid(2026, 2)),
  'inc=10000000/1 total=100 prop=0.5000/0.5000 resp=50/50 paid=100/0 delta=50/-50 debtor=B creditor=A due=50 status=pending', 'S2 frozen row');
set local role authenticated;

-- ---------------------------------------------------------------------------------------------
-- S3 custom: 1.4 clamps to 1 (A pays 100 and bears all of the expenses 200), 0.6 and -0.3 as well.
-- ---------------------------------------------------------------------------------------------
reset role;
select public.fz_test_cfg('custom', 1.4);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2026, 3))),
  'T=200 S=200/0 P=100/100 D=-100/100 debtor=A creditor=B due=100 prop=1/0', 'S3 custom 1.4: proportionA clamped to 1, shareA 200, shareB 0');
reset role;
select is(public.fz_test_row(public.fz_test_pid(2026, 3)),
  'inc=1/1 total=200 prop=1.0000/0.0000 resp=200/0 paid=100/100 delta=-100/100 debtor=A creditor=B due=100 status=pending', 'S3 frozen row stores 1 and 0');
select public.fz_test_cfg('custom', 0.6);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2027, 4))),
  'T=100 S=60/40 P=100/0 D=40/-40 debtor=B creditor=A due=40 prop=0.6/0.4', 'custom 0.6: shareA 60, shareB 40');
reset role;
select public.fz_test_cfg('custom', -0.3);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2027, 5))),
  'T=100 S=0/100 P=100/0 D=100/-100 debtor=B creditor=A due=100 prop=0/1', 'custom -0.3: proportionA clamped to 0');

-- ---------------------------------------------------------------------------------------------
-- S4 / S5 zero income on both sides -> proportionA 0.5 (with a proportional config and with no config at all).
-- ---------------------------------------------------------------------------------------------
reset role;
select public.fz_test_cfg('proportional', 0.9);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2026, 4))),
  'T=80 S=40/40 P=50/30 D=10/-10 debtor=B creditor=A due=10 prop=0.5/0.5', 'S4 proportional with zero income: proportionA 0.5 (custom_split_a is ignored)');
reset role;
select public.fz_test_cfg(null, null);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2026, 5))),
  'T=80 S=40/40 P=50/30 D=10/-10 debtor=B creditor=A due=10 prop=0.5/0.5', 'S5 no budget config and zero income: proportionA 0.5');
-- no config + incomes: derived from incomes (same as proportional).
reset role;
select public.fz_test_seed(2027, 7, 3000000, 1000000, 400000, 600000);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_get_settlement(public.fz_test_pid(2027, 7))),
  'T=1000000 S=750000/250000 P=400000/600000 D=-350000/350000 debtor=A creditor=B due=350000 prop=0.75/0.25', 'no config with incomes: proportional by default');

-- ---------------------------------------------------------------------------------------------
-- S6 rounding: total 100.01, proportionA 0.5 -> shareA 50.01 (half away from zero), shareB 50.00.
-- ---------------------------------------------------------------------------------------------
reset role;
select public.fz_test_cfg('equal', 0.5);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2026, 6))),
  'T=100.01 S=50.01/50 P=100.01/0 D=50/-50 debtor=B creditor=A due=50 prop=0.5/0.5', 'S6 rounding: shareA 50.01, shareB 50.00, they add up to the total');
reset role;
select is(public.fz_test_row(public.fz_test_pid(2026, 6)),
  'inc=1/1 total=100.01 prop=0.5000/0.5000 resp=50.01/50 paid=100.01/0 delta=50/-50 debtor=B creditor=A due=50 status=pending', 'S6 frozen row');
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
-- A cent total: shareA = round(0.005) = 0.01, shareB = 0, nobody owes anything.
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2027, 3))),
  'T=0.01 S=0.01/0 P=0.01/0 D=0/0 debtor=- creditor=- due=0 prop=0.5/0.5', 'a total of one cent rounds half up to 0.01 / 0 and is balanced');

-- Three cents under equal: shareA = round(0.015) = 0.02, shareB = 0.01, diffA = 0.01 > 0.005 -> A is the creditor.
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2027, 6))),
  'T=0.03 S=0.02/0.01 P=0.03/0 D=0.01/-0.01 debtor=B creditor=A due=0.01 prop=0.5/0.5', 'a difference of one cent is above the 0.005 threshold');

-- ---------------------------------------------------------------------------------------------
-- S7 balanced: both diffs within the 0.005 threshold -> amount 0, no debtor or creditor (JSON null, stored NULL).
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 's7', public.fz_toggle_settlement(public.fz_test_pid(2026, 7));
select is(public.fz_test_fmt((select v from fz_res where k = 's7')), 'T=100 S=50/50 P=50/50 D=0/0 debtor=- creditor=- due=0 prop=0.5/0.5', 'S7 balanced: amount 0, no debtor, no creditor');
select ok((select v -> 'debtor_id' = 'null'::jsonb and v -> 'creditor_id' = 'null'::jsonb from fz_res where k = 's7'), 'balanced: debtor_id and creditor_id are JSON null');
reset role;
select is(public.fz_test_row(public.fz_test_pid(2026, 7)),
  'inc=1/1 total=100 prop=0.5000/0.5000 resp=50/50 paid=50/50 delta=0/0 debtor=- creditor=- due=0 status=pending', 'S7 frozen row has NULL debtor/creditor and amount 0');
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));

-- ---------------------------------------------------------------------------------------------
-- S8 excluded items and non-members are ignored: only A 1,000,000 / B 1,000,000 incomes and A 100 count.
-- ---------------------------------------------------------------------------------------------
reset role;
select public.fz_test_cfg('proportional', 0.5);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_fmt(public.fz_toggle_settlement(public.fz_test_pid(2026, 8))),
  'T=100 S=50/50 P=100/0 D=50/-50 debtor=B creditor=A due=50 prop=0.5/0.5',
  'S8 excluded items (B income 8,000,000, A expense 900) and items of a non-member or without payer are ignored');
reset role;
select is(public.fz_test_row(public.fz_test_pid(2026, 8)),
  'inc=1000000/1000000 total=100 prop=0.5000/0.5000 resp=50/50 paid=100/0 delta=50/-50 debtor=B creditor=A due=50 status=pending', 'S8 frozen incomes ignore excluded and foreign items');
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));

-- ---------------------------------------------------------------------------------------------
-- One third: unrounded proportion on settle/preview, 4-decimal proportions on the frozen read (Go parity).
-- ---------------------------------------------------------------------------------------------
reset role;
select public.fz_test_cfg('proportional', 0.5);
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
insert into fz_res select 's10', public.fz_toggle_settlement(public.fz_test_pid(2026, 10));
select is(public.fz_test_fmt((select v from fz_res where k = 's10')) like 'T=100 S=33.33/66.67 P=100/0 D=66.67/-66.67 debtor=B creditor=A due=66.67 prop=0.333333333333333333%/0.666666666666666666%', true,
  'S10 proportional 1/3: shares 33.33 / 66.67, amount 66.67, full-precision proportions on the settle response');
select ok(abs(((select v ->> 'proportion_a' from fz_res where k = 's10')::numeric) - 1.0 / 3) < 1e-15, 'proportion_a is 1/3 to better than 1e-15');
select is((public.fz_get_settlement(public.fz_test_pid(2026, 10)) ->> 'proportion_a') || '/' || (public.fz_get_settlement(public.fz_test_pid(2026, 10)) ->> 'proportion_b'),
  '0.3333/0.6667', 'the frozen read returns the stored 4-decimal proportions (Go reads the row back)');
reset role;
select is(public.fz_test_row(public.fz_test_pid(2026, 10)),
  'inc=1000000/2000000 total=100 prop=0.3333/0.6667 resp=33.33/66.67 paid=100/0 delta=66.67/-66.67 debtor=B creditor=A due=66.67 status=pending', 'S10 frozen row (proportions sum to 1.0000)');
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));

-- ---------------------------------------------------------------------------------------------
-- Snapshot edge cases (Go parity): no snapshot settles at zero; a settled period without a row reads as a preview.
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 's9', public.fz_toggle_settlement(public.fz_tid('34'));
select is(public.fz_test_fmt((select v from fz_res where k = 's9')), 'T=0 S=0/0 P=0/0 D=0/0 debtor=- creditor=- due=0 prop=0.5/0.5',
  'S9 period without a snapshot: settles at zero (no sync is performed, Go parity)');
select is(public.fz_test_status(public.fz_tid('34')) || '/' || public.fz_test_rows(public.fz_tid('34')), 'settled/1', 'S9 is settled with a frozen row of zeros');
select is(public.fz_test_fmt(public.fz_get_settlement(public.fz_test_pid(2026, 12))),
  'T=20 S=10/10 P=10/10 D=0/0 debtor=- creditor=- due=0 prop=0.5/0.5', 'S12 settled period WITHOUT a frozen row (legacy): falls through to a live preview');
select is(public.fz_test_rows(public.fz_test_pid(2026, 12)), 0, 'reading it did not create a row');
-- Reopening a settled period without a row works too.
select lives_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 12)), 'S12 legacy settled period can be reopened');
select is(public.fz_test_status(public.fz_test_pid(2026, 12)), 'open', 'S12 is open after the toggle');

-- ---------------------------------------------------------------------------------------------
-- Locked period (secure delta): neither settled nor reopened; preview still readable.
-- ---------------------------------------------------------------------------------------------
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 11)), 'FZ423',
  'El periodo está bloqueado; no se puede liquidar ni reabrir', 'a LOCKED period cannot be toggled (Go turned it into settled)');
select is(public.fz_test_status(public.fz_test_pid(2026, 11)) || '/' || public.fz_test_rows(public.fz_test_pid(2026, 11)), 'locked/0', 'the locked period is untouched');
select is(public.fz_test_fmt(public.fz_get_settlement(public.fz_test_pid(2026, 11))), 'T=20 S=10/10 P=10/10 D=0/0 debtor=- creditor=- due=0 prop=0.5/0.5',
  'a locked period still reads as a preview');

-- ---------------------------------------------------------------------------------------------
-- Atomicity: a failure after the status update leaves everything as it was.
-- ---------------------------------------------------------------------------------------------
reset role;
create function public.fz_test_boom() returns trigger language plpgsql as $$ begin raise exception 'boom' using errcode = 'P0001'; end $$;
create trigger fz_test_boom_ins before insert on public.finanzapp_settlements for each row execute function public.fz_test_boom();
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2027, 1)), 'P0001', 'boom', 'settle: the frozen-row insert fails');
select is(public.fz_test_status(public.fz_test_pid(2027, 1)) || '/' || public.fz_test_rows(public.fz_test_pid(2027, 1)), 'open/0',
  'atomicity: the period status stays open and no settlement row exists');
reset role;
drop trigger fz_test_boom_ins on public.finanzapp_settlements;
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2027, 2)), 'atomic reopen fixture: settle the period first');
reset role;
create trigger fz_test_boom_del before delete on public.finanzapp_settlements for each row execute function public.fz_test_boom();
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2027, 2)), 'P0001', 'boom', 'reopen: the frozen-row delete fails');
select is(public.fz_test_status(public.fz_test_pid(2027, 2)) || '/' || public.fz_test_rows(public.fz_test_pid(2027, 2)), 'settled/1',
  'atomicity: the period stays settled and the frozen row survives');
reset role;
drop trigger fz_test_boom_del on public.finanzapp_settlements;
set local role authenticated;

-- ---------------------------------------------------------------------------------------------
-- Interplay with the transaction guard (RPC-2): a SETTLED period rejects new household transactions (FZ423) and a
-- REOPENED one accepts them again.
-- ---------------------------------------------------------------------------------------------
reset role;
select throws_ok(format($$ select public.fz_tx_period_for('%s', '2026-02-15T12:00:00Z') $$, public.fz_tid('11')), 'FZ423', null,
  'February 2026 is settled: the transaction path rejects it with FZ423');
select lives_ok(format($$ select public.fz_tx_period_for('%s', '2026-01-15T12:00:00Z') $$, public.fz_tid('11')),
  'January 2026 was reopened: the transaction path accepts it again');
set local role authenticated;

-- ---------------------------------------------------------------------------------------------
-- Removed member and closed household: access disappears immediately, history stays.
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, public.fz_tid('11'), public.fz_tid('b1')), 'A removes B');
select public.fz_test_as(public.fz_tid('b1'));
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 2)), 'FZ403', 'No tienes acceso a este periodo', 'B (removed) cannot reopen');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_test_pid(2026, 2)), 'FZ403', null, 'B (removed) cannot read');
select is((select count(*)::int from public.finanzapp_settlements), 0, 'B (removed) sees no settlement row, immediately');
select public.fz_test_as(public.fz_tid('a1'));
select is((select count(*)::int from public.finanzapp_settlements) > 0, true, 'A still sees the frozen rows');
select lives_ok(format($$ select public.fz_close_household('%s') $$, public.fz_tid('11')), 'A closes the household');
select throws_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_test_pid(2026, 2)), 'FZ403', null, 'after closing, A cannot reopen');
select throws_ok(format($$ select public.fz_get_settlement('%s') $$, public.fz_test_pid(2026, 2)), 'FZ403', null, 'after closing, A cannot read');
select is((select count(*)::int from public.finanzapp_settlements), 0, 'after closing, A sees no settlement row');
reset role;
select is(public.fz_test_status(public.fz_test_pid(2026, 2)) || '/' || public.fz_test_rows(public.fz_test_pid(2026, 2)), 'settled/1', 'history is kept: the frozen row of a closed household stays');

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
