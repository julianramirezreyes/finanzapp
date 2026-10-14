-- pgTAP: complete household policy / grant matrix (C9.a slice 5; spec RLS-1, RLS-3, RLS-5; design D5, D7).
-- Catalog guard for everything a client (anon, authenticated) can still reach on the household tables, checked against
-- the production audit facts (2026-10-13): RLS enabled and NOT forced on every table (the Go API connects with the
-- owner role and must keep bypassing it, D7), no table-level grants for anon / authenticated / PUBLIC, exactly the
-- intended policies (one SELECT policy for authenticated per table, none on the audit log), exactly the intended
-- COLUMN-level SELECT grants, no client INSERT / UPDATE / DELETE / REFERENCES anywhere, the household RPC surface
-- executable by authenticated only, the internal helpers and the legacy functions executable by nobody, and the
-- behavior of the matrix for an active member, an outsider, a pending invitee and a closed household member.
-- It fails if a future migration widens any of this (add the new table / policy here on purpose).
--
-- Known and reported, NOT changed here: finanzapp_household_snapshots carries the legacy unique index
-- idx_finanzapp_household_snapshots_household_year_month in addition to the unique constraint
-- finanzapp_household_snapshots_household_id_year_month_key on the same columns (production has both too).
begin;
select plan(52);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000027' || s)::uuid $$;
create function public.fz_test_as(p_user uuid) returns void language sql as
$$ select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', p_user), true) $$;
grant execute on function public.fz_tid(text), public.fz_test_as(uuid) to authenticated, anon;

-- The six household tables and, for each, the exact column-level SELECT grant expected for authenticated.
create temp table fz_matrix (tbl text primary key, cols text[] not null, policy text);
insert into fz_matrix values
  ('finanzapp_households', array['closed_at', 'created_at', 'id', 'status', 'user_a_id', 'user_b_id'], 'fz_households_select_party'),
  ('finanzapp_periods', array['created_at', 'end_date', 'household_id', 'id', 'month', 'start_date', 'status', 'year'], 'fz_periods_select'),
  ('finanzapp_settlements', array['amount_due', 'created_at', 'creditor_user_id', 'debtor_user_id', 'delta_a', 'delta_b', 'id', 'paid_a', 'paid_b',
     'period_id', 'proportion_a', 'proportion_b', 'responsibility_a', 'responsibility_b', 'status', 'total_household_expenses',
     'total_income_a', 'total_income_b'], 'fz_settlements_select'),
  ('finanzapp_household_snapshots', array['balance', 'created_at', 'household_id', 'id', 'month', 'status', 'total_expenses', 'total_income_a',
     'total_income_b', 'updated_at', 'year'], 'fz_household_snapshots_select'),
  ('finanzapp_household_items', array['amount', 'category', 'created_at', 'date', 'description', 'id', 'is_excluded', 'original_transaction_id',
     'snapshot_id', 'type', 'user_id'], 'fz_household_items_select'),
  ('finanzapp_transaction_audit_log', array[]::text[], null);

-- RLS everywhere, never forced (Go's owner role bypasses it).
select is((select count(*)::int from fz_matrix m join pg_class c on c.relname = m.tbl and c.relnamespace = 'public'::regnamespace where c.relrowsecurity),
  6, 'RLS is enabled on the 6 household tables');
select is((select count(*)::int from fz_matrix m join pg_class c on c.relname = m.tbl and c.relnamespace = 'public'::regnamespace where c.relforcerowsecurity),
  0, 'RLS is not FORCED on any of them (design D7: the Go owner role keeps working)');
select is((select count(*)::int from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
             and c.relname like 'finanzapp\_%' and not c.relrowsecurity),
  0, 'no finanzapp_ table at all has RLS disabled');

-- Policies: exactly one SELECT policy for authenticated per table, none on the audit log.
select is((select count(*)::int from pg_policies p join fz_matrix m on m.tbl = p.tablename where p.schemaname = 'public'),
  5, 'exactly 5 policies exist on the household tables (one per table, none on the audit log)');
select is((select count(*)::int from pg_policies p join fz_matrix m on m.tbl = p.tablename and m.policy = p.policyname
            where p.schemaname = 'public' and p.cmd = 'SELECT' and p.roles = '{authenticated}' and p.permissive = 'PERMISSIVE'),
  5, 'each one is the expected permissive SELECT policy for the authenticated role only');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_transaction_audit_log'),
  0, 'the audit log has no policy at all');
select is((select count(*)::int from pg_policies p join fz_matrix m on m.tbl = p.tablename
            where p.schemaname = 'public' and (p.roles && array['anon', 'public']::name[] or p.qual is null)),
  0, 'no household policy applies to anon or PUBLIC and none is unconditional');

-- Table-level grants: none for anon, authenticated or PUBLIC (only column-level SELECT, below).
select is((select count(*)::int from information_schema.table_privileges tp join fz_matrix m on m.tbl = tp.table_name
            where tp.table_schema = 'public' and tp.grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level privilege for anon, authenticated or PUBLIC on any household table');
-- Column-level: exactly the intended SELECT columns for authenticated, nothing else for anyone.
select is((select count(*)::int from fz_matrix m
            where coalesce((select array_agg(cp.column_name::text order by cp.column_name) from information_schema.column_privileges cp
                             where cp.table_schema = 'public' and cp.table_name = m.tbl and cp.grantee = 'authenticated' and cp.privilege_type = 'SELECT'),
                           array[]::text[]) <> m.cols),
  0, 'authenticated has SELECT on exactly the intended columns of every household table');
select is((select count(*)::int from information_schema.column_privileges cp join fz_matrix m on m.tbl = cp.table_name
            where cp.table_schema = 'public' and cp.grantee in ('anon', 'authenticated', 'PUBLIC')
              and cp.privilege_type in ('INSERT', 'UPDATE', 'REFERENCES')),
  0, 'no INSERT, UPDATE or REFERENCES column privilege for any client role');
select is((select count(*)::int from information_schema.column_privileges cp join fz_matrix m on m.tbl = cp.table_name
            where cp.table_schema = 'public' and cp.grantee in ('anon', 'PUBLIC')),
  0, 'anon and PUBLIC have no column privilege at all');
select is((select count(*)::int from information_schema.column_privileges cp
            where cp.table_schema = 'public' and cp.table_name = 'finanzapp_transaction_audit_log' and cp.grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'the audit log is unreachable for every client role');
select is((select count(*)::int from fz_matrix m cross join (values ('delete'), ('truncate'), ('trigger'), ('references')) v(p)
            where has_table_privilege('authenticated', format('public.%I', m.tbl), v.p) or has_table_privilege('anon', format('public.%I', m.tbl), v.p)),
  0, 'no DELETE, TRUNCATE, TRIGGER or REFERENCES for authenticated or anon');

-- The reported duplicate index (information, not a failure): at least one unique index covers (household_id, year, month).
select cmp_ok((select count(*)::int from pg_index i where i.indrelid = 'public.finanzapp_household_snapshots'::regclass and i.indisunique
                  and (select array_agg(a.attname::text order by k.ord) from unnest(i.indkey) with ordinality k(attnum, ord)
                         join pg_attribute a on a.attrelid = i.indrelid and a.attnum = k.attnum) = array['household_id', 'year', 'month']),
  '>=', 1, 'the (household_id, year, month) natural key is unique (production also keeps a duplicate unique index on it: reported, see runbook)');
select cmp_ok((select count(*)::int from pg_index i where i.indrelid = 'public.finanzapp_periods'::regclass and i.indisunique
                  and (select array_agg(a.attname::text order by k.ord) from unnest(i.indkey) with ordinality k(attnum, ord)
                         join pg_attribute a on a.attrelid = i.indrelid and a.attnum = k.attnum) = array['household_id', 'year', 'month']),
  '>=', 1, 'the period natural key (household_id, year, month) is unique');

-- Functions: the household RPC surface (authenticated yes, anon and PUBLIC no), SECURITY DEFINER with an empty path.
create temp table fz_rpcs (sig text primary key);
insert into fz_rpcs values
  ('public.fz_get_my_household()'), ('public.fz_request_household(text)'), ('public.fz_accept_household(uuid)'),
  ('public.fz_invite_household_member(uuid,text)'), ('public.fz_remove_household_member(uuid,uuid)'), ('public.fz_close_household(uuid)'),
  ('public.fz_list_periods(uuid)'), ('public.fz_create_period(uuid,integer,integer)'),
  ('public.fz_toggle_settlement(uuid)'), ('public.fz_get_settlement(uuid)'),
  ('public.fz_sync_household_snapshot(uuid,integer,integer)'), ('public.fz_clear_household_snapshot(uuid,integer,integer)'),
  ('public.fz_get_household_snapshot(uuid,integer,integer)'), ('public.fz_update_household_item(uuid,numeric,text,boolean)'),
  ('public.fz_delete_household_item(uuid)');
select is((select count(*)::int from fz_rpcs where to_regprocedure(sig) is not null), 15, 'all 15 household RPCs exist');
select is((select count(*)::int from fz_rpcs where has_function_privilege('authenticated', sig, 'execute')), 15, 'all 15 are executable by authenticated');
select is((select count(*)::int from fz_rpcs where has_function_privilege('anon', sig, 'execute')), 0, 'none is executable by anon');
select is((select count(*)::int from fz_rpcs r join pg_proc p on p.oid = to_regprocedure(r.sig)
            cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a where a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'none is executable by PUBLIC');
select is((select count(*)::int from fz_rpcs r join pg_proc p on p.oid = to_regprocedure(r.sig)
            where p.prosecdef and p.proconfig @> array['search_path=""']),
  15, 'all 15 are SECURITY DEFINER with an empty search_path');
select is((select count(*)::int from fz_rpcs r join pg_proc p on p.oid = to_regprocedure(r.sig)
            where exists (select 1 from unnest(coalesce(p.proargnames, '{}')) arg where arg ilike '%uid%' or arg ilike '%owner%' or arg ilike '%caller%')),
  0, 'none takes a caller identity parameter (identity only from auth.uid())');
-- Internal helpers and legacy functions: nobody (API roles) can call them.
select is((select count(*)::int from (values ('public.fz_household_json(uuid)'), ('public.fz_period_json(public.finanzapp_periods)'),
              ('public.fz_settlement_compute(uuid)'), ('public.fz_settlement_row_json(public.finanzapp_settlements)'),
              ('public.fz_snapshot_assert_open(uuid,integer,integer)'), ('public.fz_household_snapshot_json(public.finanzapp_household_snapshots)'),
              ('public.fz_tx_period_for(uuid,timestamp with time zone)')) v(sig)
            where to_regprocedure(v.sig) is null or has_function_privilege('authenticated', v.sig, 'execute') or has_function_privilege('anon', v.sig, 'execute')),
  0, 'the 7 internal household helpers exist and no API role can execute them');
select is((select count(*)::int from (values ('public.sync_household_snapshot(uuid,integer,integer)'), ('public.check_single_active_household()')) v(sig)
            where to_regprocedure(v.sig) is null or has_function_privilege('authenticated', v.sig, 'execute') or has_function_privilege('anon', v.sig, 'execute')
               or has_function_privilege('public', v.sig, 'execute')),
  0, 'the legacy household functions are not executable by authenticated, anon or PUBLIC');

-- Behavior of the matrix. H1 active (A, B), H2 active (C, D), H3 pending (E, G), H4 closed (X, Z), O outsider.
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-mx-a@example.test', 'Mx A'), (public.fz_tid('b1'), 'fz-mx-b@example.test', 'Mx B'),
  (public.fz_tid('c1'), 'fz-mx-c@example.test', 'Mx C'), (public.fz_tid('d1'), 'fz-mx-d@example.test', 'Mx D'),
  (public.fz_tid('e1'), 'fz-mx-e@example.test', 'Mx E'), (public.fz_tid('91'), 'fz-mx-g@example.test', 'Mx G'),
  (public.fz_tid('f1'), 'fz-mx-o@example.test', 'Mx O'),
  (public.fz_tid('c2'), 'fz-mx-x@example.test', 'Mx X'), (public.fz_tid('c3'), 'fz-mx-z@example.test', 'Mx Z');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status, closed_at) values
  (public.fz_tid('11'), public.fz_tid('a1'), public.fz_tid('b1'), 'active', null),
  (public.fz_tid('12'), public.fz_tid('c1'), public.fz_tid('d1'), 'active', null),
  (public.fz_tid('13'), public.fz_tid('e1'), public.fz_tid('91'), 'pending', null),
  (public.fz_tid('14'), public.fz_tid('c2'), public.fz_tid('c3'), 'closed', now());
-- One period, snapshot, item and settlement in every household.
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status)
  select public.fz_tid('2' || right(h::text, 1)), h, 2026, 1, '2026-01-01', '2026-01-31', 'settled'
    from (values (public.fz_tid('11')), (public.fz_tid('12')), (public.fz_tid('13')), (public.fz_tid('14'))) v(h);
insert into public.finanzapp_household_snapshots (id, household_id, year, month)
  select public.fz_tid('3' || right(h::text, 1)), h, 2026, 1
    from (values (public.fz_tid('11')), (public.fz_tid('12')), (public.fz_tid('13')), (public.fz_tid('14'))) v(h);
insert into public.finanzapp_household_items (id, snapshot_id, amount, type, date)
  select public.fz_tid('4' || right(s::text, 1)), s, 10, 'expense', now()
    from (values (public.fz_tid('31')), (public.fz_tid('32')), (public.fz_tid('33')), (public.fz_tid('34'))) v(s);
insert into public.finanzapp_settlements (id, period_id, total_income_a, total_income_b, total_household_expenses, proportion_a, proportion_b,
    responsibility_a, responsibility_b, paid_a, paid_b, delta_a, delta_b, amount_due, status)
  select public.fz_tid('5' || right(p::text, 1)), p, 0, 0, 0, 0.5, 0.5, 0, 0, 0, 0, 0, 0, 0, 'pending'
    from (values (public.fz_tid('21')), (public.fz_tid('22')), (public.fz_tid('23')), (public.fz_tid('24'))) v(p);
insert into public.finanzapp_transaction_audit_log (transaction_id, action, new_data) values (public.fz_tid('99'), 'INSERT', '{}');

create function public.fz_test_rows() returns text language sql stable as
$$ select (select count(*) from public.finanzapp_households) || '/' || (select count(*) from public.finanzapp_periods) || '/'
       || (select count(*) from public.finanzapp_settlements) || '/' || (select count(*) from public.finanzapp_household_snapshots) || '/'
       || (select count(*) from public.finanzapp_household_items) $$;
grant execute on function public.fz_test_rows() to authenticated;

set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_rows(), '1/1/1/1/1', 'A (active member of H1) sees exactly one row of each of the five household tables');
select is((select count(*)::int from public.finanzapp_households where id = public.fz_tid('11')), 1, 'and it is the row of H1');
select public.fz_test_as(public.fz_tid('b1'));
select is(public.fz_test_rows(), '1/1/1/1/1', 'B (the partner) sees the same');
select public.fz_test_as(public.fz_tid('c1'));
select is((select count(*)::int from public.finanzapp_households where id = public.fz_tid('11')), 0, 'C (another household) does not see H1');
select public.fz_test_as(public.fz_tid('f1'));
select is(public.fz_test_rows(), '0/0/0/0/0', 'O (outsider) sees nothing');
select public.fz_test_as(public.fz_tid('91'));
select is(public.fz_test_rows(), '1/0/0/0/0', 'G (invited into the pending H3) sees the household row but no period, settlement, snapshot or item');
select public.fz_test_as(public.fz_tid('c3'));
select is(public.fz_test_rows(), '1/0/0/0/0', 'Z (closed household) sees the household row (history for its parties, policy 047) but no period, settlement, snapshot or item');
-- No client write on any of the five tables, for anybody.
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok($$ insert into public.finanzapp_households (user_a_id, user_b_id) values (gen_random_uuid(), gen_random_uuid()) $$, '42501', null, 'insert into households denied');
select throws_ok($$ update public.finanzapp_households set status = 'closed' $$, '42501', null, 'update of households denied');
select throws_ok($$ delete from public.finanzapp_households $$, '42501', null, 'delete from households denied');
select throws_ok($$ insert into public.finanzapp_periods (household_id, year, month, start_date, end_date) values (gen_random_uuid(), 2030, 1, '2030-01-01', '2030-01-31') $$, '42501', null, 'insert into periods denied');
select throws_ok($$ update public.finanzapp_periods set status = 'open' $$, '42501', null, 'update of periods denied');
select throws_ok($$ delete from public.finanzapp_periods $$, '42501', null, 'delete from periods denied');
select throws_ok($$ insert into public.finanzapp_settlements (period_id) values (gen_random_uuid()) $$, '42501', null, 'insert into settlements denied');
select throws_ok($$ update public.finanzapp_settlements set amount_due = 0 $$, '42501', null, 'update of settlements denied');
select throws_ok($$ delete from public.finanzapp_settlements $$, '42501', null, 'delete from settlements denied');
select throws_ok($$ update public.finanzapp_household_snapshots set balance = 0 $$, '42501', null, 'update of snapshots denied');
select throws_ok($$ update public.finanzapp_household_items set amount = 1 $$, '42501', null, 'update of items denied');
select throws_ok($$ select count(*) from public.finanzapp_transaction_audit_log $$, '42501', null, 'the audit log cannot be read');
select throws_ok($$ insert into public.finanzapp_transaction_audit_log (transaction_id, action) values (gen_random_uuid(), 'INSERT') $$, '42501', null, 'the audit log cannot be written');
reset role;
-- Anon.
set local role anon;
select throws_ok($$ select count(*) from public.finanzapp_households $$, '42501', null, 'anon cannot read households');
select throws_ok($$ select count(*) from public.finanzapp_periods $$, '42501', null, 'anon cannot read periods');
select throws_ok($$ select count(*) from public.finanzapp_settlements $$, '42501', null, 'anon cannot read settlements');
select throws_ok($$ select count(*) from public.finanzapp_household_snapshots $$, '42501', null, 'anon cannot read snapshots');
select throws_ok($$ select count(*) from public.finanzapp_household_items $$, '42501', null, 'anon cannot read items');
select throws_ok($$ select count(*) from public.finanzapp_transaction_audit_log $$, '42501', null, 'anon cannot read the audit log');
reset role;
select is(public.fz_test_rows(), '4/4/4/4/4', 'nothing was changed by any of the denied statements (superuser view)');

-- The whole fz_ surface (RLS-5).
select is((select count(*)::int from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
             and p.proname not like 'fz\_test\_%' and p.proname <> 'fz_tid'
             and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false)),
  0, 'every SECURITY DEFINER fz_ function pins search_path to empty');
select is((select count(*)::int from pg_proc p cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
              and p.proname not like 'fz\_test\_%' and p.proname <> 'fz_tid' and a.grantee in (0, (select oid from pg_roles where rolname = 'anon'))),
  0, 'no fz_ function has PUBLIC or anon execute');

select * from finish();
rollback;
