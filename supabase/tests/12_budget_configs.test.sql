-- pgTAP: budget waterfall configuration (C4.a part 3; spec RPC-4, RLS-2, RLS-3, RLS-5, SDA-6; design D5/D6).
-- Ports finanzapp-backend budget_config_service.go + budget_config_handler.go behind fz_get_budget_config and
-- fz_upsert_budget_config.
-- Go parity decisions pinned here: the waterfall percentages are REJECTED (never clamped) unless they sum to exactly
-- 100 (Go: errors.New("percentages must sum to 100")); individual percentages and custom_split_a/b are NOT range
-- checked at save time (Go stores them as sent, the settlement clamps custom_split_a to 0..1 later), except for
-- values numeric(5,4) cannot hold, which are FZ400 instead of a raw overflow.
-- Covers: SELECT policy and column grants (RPC-only writes), personal and household get/upsert (insert then update of
-- ONE row), validation, spoofed identity, household active member vs outsider / pending / removed (AUTHORIZATION
-- DELTA: Go had no membership check), anon denial and SECURITY DEFINER discipline.
begin;
select plan(76);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000012' || s)::uuid $$;
grant execute on function public.fz_tid(text) to authenticated;

-- Fixtures. A and B: active household H1. C outsider. C and D: PENDING household H2. E and F: CLOSED household H3.
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-cfg-a@example.test', 'Config A'),
  (public.fz_tid('b1'), 'fz-cfg-b@example.test', 'Config B'),
  (public.fz_tid('c1'), 'fz-cfg-c@example.test', 'Config C'),
  (public.fz_tid('d1'), 'fz-cfg-d@example.test', 'Config D'),
  (public.fz_tid('e1'), 'fz-cfg-e@example.test', 'Config E'),
  (public.fz_tid('f1'), 'fz-cfg-f@example.test', 'Config F');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('c0'), public.fz_tid('a1'), public.fz_tid('b1'), 'active'),
  (public.fz_tid('c2'), public.fz_tid('c1'), public.fz_tid('d1'), 'pending'),
  (public.fz_tid('c3'), public.fz_tid('e1'), public.fz_tid('f1'), 'closed');

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_budget_configs'),
  1, 'finanzapp_budget_configs has exactly one policy (select own personal or household as active member)');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_budget_configs'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['custom_split_a', 'custom_split_b', 'household_id', 'id', 'income_a', 'income_b', 'pct_expense',
        'pct_investment', 'pct_personal', 'pct_savings', 'personal_income', 'split_method', 'updated_at', 'user_id'],
  'authenticated has column-level SELECT on every config column');

select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_budget_configs', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_budget_configs', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_budget_configs (RPC only)');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_budget_configs', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_budget_configs', 'delete'),
  'anon has no privilege on finanzapp_budget_configs');

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_budget_configs'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_budget_configs for anon, authenticated or PUBLIC');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_get_budget_config', 'fz_upsert_budget_config')
              and p.prosecdef and p.proconfig @> array['search_path=""']),
  2, 'the two config RPCs are SECURITY DEFINER with search_path pinned to empty');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_get_budget_config', 'fz_upsert_budget_config')
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  2, 'the config RPCs are executable by authenticated and not by anon');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_get_budget_config', 'fz_upsert_budget_config', 'fz_budget_config_to_json')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'config RPCs and the JSON helper have no PUBLIC execute');

select ok(not has_function_privilege('authenticated', 'public.fz_budget_config_to_json(public.finanzapp_budget_configs)', 'execute'),
  'the JSON helper is internal: authenticated cannot execute it');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_get_budget_config', 'fz_upsert_budget_config')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no config RPC takes a caller identity parameter (identity only from auth.uid())');

-- ---------------------------------------------------------------------------------------------
-- Personal config as A.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}', true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

select ok(public.fz_get_budget_config('personal') is null, 'no personal config yet: the RPC returns NULL (the repository maps it to an empty config)');
select ok(public.fz_get_budget_config('anything-else') is null, 'any type other than household means personal (Go parity)');

insert into fz_res select 'p1', public.fz_upsert_budget_config(
  '{"income_a":0,"income_b":0,"personal_income":3000000,"pct_expense":50,"pct_savings":30,"pct_investment":20,
    "split_method":"proportional","custom_split_a":0.5,"custom_split_b":0.5}');
select is((select v ->> 'user_id' from fz_res where k = 'p1'), public.fz_tid('a1')::text, 'a personal config belongs to the caller');
select is((select v -> 'household_id' from fz_res where k = 'p1'), 'null'::jsonb, 'a personal config has no household');
select is((select (v ->> 'personal_income')::numeric from fz_res where k = 'p1'), 3000000::numeric, 'personal_income is stored');
select is((select (v ->> 'pct_expense')::int || '/' || (v ->> 'pct_savings') || '/' || (v ->> 'pct_investment') from fz_res where k = 'p1'),
  '50/30/20', 'the waterfall percentages are stored');
select is((select v ->> 'split_method' from fz_res where k = 'p1'), 'proportional', 'split_method is stored');
select is((select (v ->> 'custom_split_a')::numeric from fz_res where k = 'p1'), 0.5::numeric, 'custom_split_a is stored');
select ok((select v ? 'id' and v ? 'updated_at' and v ? 'income_a' and v ? 'income_b' and v ? 'custom_split_b' from fz_res where k = 'p1'),
  'the json carries the Go BudgetConfig keys');

select is((select public.fz_get_budget_config('personal') ->> 'id'), (select v ->> 'id' from fz_res where k = 'p1'),
  'fz_get_budget_config returns the saved personal config');

-- Update path: same row, new values. The client-sent id is ignored.
insert into fz_res select 'p2', public.fz_upsert_budget_config(
  '{"id":"00000000-0000-0000-0000-00000000dead","personal_income":4000000,"pct_expense":60,"pct_savings":20,
    "pct_investment":20,"split_method":"equal","custom_split_a":0.5,"custom_split_b":0.5}');
select is((select v ->> 'id' from fz_res where k = 'p2'), (select v ->> 'id' from fz_res where k = 'p1'),
  'a second save updates the same row (a client id is ignored)');
select is((select v ->> 'split_method' || '/' || (v ->> 'pct_expense') || '/' || (v ->> 'personal_income') from fz_res where k = 'p2'),
  'equal/60/4000000.00', 'the update persisted the new values');
select is((select count(*)::int from public.finanzapp_budget_configs where user_id = public.fz_tid('a1')), 1,
  'there is exactly one personal config per user');

-- Waterfall validation: REJECT, never clamp (Go parity).
select throws_ok($$ select public.fz_upsert_budget_config('{"pct_expense":50,"pct_savings":30,"pct_investment":30,"split_method":"equal"}') $$,
  'FZ400', null, 'percentages summing to 110 are rejected with FZ400');
select throws_ok($$ select public.fz_upsert_budget_config('{"pct_expense":40,"pct_savings":30,"pct_investment":20,"split_method":"equal"}') $$,
  'FZ400', null, 'percentages summing to 90 are rejected with FZ400');
select throws_ok($$ select public.fz_upsert_budget_config('{"split_method":"equal"}') $$, 'FZ400', null,
  'missing percentages (sum 0) are rejected with FZ400');
select throws_ok($$ select public.fz_upsert_budget_config('{"pct_expense":50.5,"pct_savings":29.5,"pct_investment":20,"split_method":"equal"}') $$,
  'FZ400', null, 'fractional percentages are rejected with FZ400 (Go decodes them into ints)');
select is((select pct_expense from public.finanzapp_budget_configs where user_id = public.fz_tid('a1')), 60,
  'rejected saves leave the stored config unchanged');
select lives_ok($$ select public.fz_upsert_budget_config('{"pct_expense":-10,"pct_savings":60,"pct_investment":50,"split_method":"equal"}') $$,
  'Go parity: only the SUM is validated, so (-10, 60, 50) is accepted');

-- split_method and custom split values.
select throws_ok($$ select public.fz_upsert_budget_config('{"pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"weighted"}') $$,
  'FZ400', null, 'an unknown split_method is rejected with FZ400');
select throws_ok($$ select public.fz_upsert_budget_config('{"pct_expense":50,"pct_savings":30,"pct_investment":20}') $$,
  'FZ400', null, 'a missing split_method is rejected with FZ400 (Go: empty string fails the CHECK)');
insert into fz_res select 'c14', public.fz_upsert_budget_config(
  '{"pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"custom","custom_split_a":1.4,"custom_split_b":-0.4}');
select is((select (v ->> 'custom_split_a')::numeric || '/' || (v ->> 'custom_split_b') from fz_res where k = 'c14'),
  '1.4000/-0.4000', 'Go parity: an out-of-range custom split is stored as sent (the settlement clamps it, RPC-1)');
select throws_ok($$ select public.fz_upsert_budget_config('{"pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"custom","custom_split_a":10}') $$,
  'FZ400', null, 'a custom split numeric(5,4) cannot hold is FZ400 (Go: raw 500)');
insert into fz_res select 'omitted', public.fz_upsert_budget_config(
  '{"pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"proportional"}');
select is((select (v ->> 'custom_split_a')::numeric || '/' || (v ->> 'custom_split_b') || '/' || (v ->> 'income_a') from fz_res where k = 'omitted'),
  '0.0000/0.0000/0.00', 'omitted numeric fields are stored as zero (Go zero values)');
select is((select v ->> 'pct_personal' from fz_res where k = 'omitted'), '0',
  'an omitted personal percentage is stored as zero, so 50/30/20 still sums to 100');
select throws_ok($$ select public.fz_upsert_budget_config('{"pct_expense":40,"pct_savings":20,"pct_investment":20,"pct_personal":10,"split_method":"equal"}') $$,
  'FZ400', null, 'four percentages summing to 90 are rejected with FZ400');
insert into fz_res select 'personal_share', public.fz_upsert_budget_config(
  '{"pct_expense":40,"pct_savings":20,"pct_investment":20,"pct_personal":20,"split_method":"equal"}');
select is((select (v ->> 'pct_expense') || '/' || (v ->> 'pct_savings') || '/' || (v ->> 'pct_investment') || '/' || (v ->> 'pct_personal') from fz_res where k = 'personal_share'),
  '40/20/20/20', 'reserving a personal share is stored when the four percentages sum to 100');
select throws_ok($$ select public.fz_upsert_budget_config('{"pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"equal","income_a":1000000000000000}') $$,
  'FZ400', null, 'an income beyond numeric(15,2) is FZ400');
select throws_ok($$ select public.fz_upsert_budget_config('[1]') $$, 'FZ400', null, 'a non-object payload is FZ400');
select throws_ok($$ select public.fz_upsert_budget_config(null) $$, 'FZ400', null, 'a null payload is FZ400');

-- Identity: Go answered 403 for another user's user_id; the caller's own id is fine; household rows never keep one.
select throws_ok(format($$ select public.fz_upsert_budget_config('{"user_id":"%s","pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"equal"}') $$,
    public.fz_tid('b1')), 'FZ403', null, 'a user_id of another user is rejected with FZ403 (Go parity)');
select lives_ok(format($$ select public.fz_upsert_budget_config('{"user_id":"%s","pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"equal"}') $$,
    public.fz_tid('a1')), 'the caller own user_id in the payload is accepted');
select is((select count(*)::int from public.finanzapp_budget_configs where user_id = public.fz_tid('b1')), 0,
  'nothing was written for B');

-- ---------------------------------------------------------------------------------------------
-- Household config.
-- ---------------------------------------------------------------------------------------------
select ok(public.fz_get_budget_config('household', public.fz_tid('c0')) is null, 'no household config yet: NULL');
select throws_ok($$ select public.fz_get_budget_config('household') $$, 'FZ400', null,
  'a household config request without household_id is FZ400 (Go 400)');

insert into fz_res select 'h1', public.fz_upsert_budget_config(
  format('{"household_id":"%s","income_a":3000000,"income_b":1000000,"pct_expense":50,"pct_savings":30,"pct_investment":20,
          "split_method":"custom","custom_split_a":0.6,"custom_split_b":0.4}', public.fz_tid('c0'))::jsonb);
select is((select v ->> 'household_id' from fz_res where k = 'h1'), public.fz_tid('c0')::text, 'the household config is linked to H1');
select is((select v -> 'user_id' from fz_res where k = 'h1'), 'null'::jsonb, 'a household config never keeps a user_id');
select is((select (v ->> 'income_a')::numeric || '/' || (v ->> 'income_b') || '/' || (v ->> 'custom_split_a') from fz_res where k = 'h1'),
  '3000000.00/1000000.00/0.6000', 'incomes and the custom split are stored');
select isnt((select v ->> 'id' from fz_res where k = 'h1'), (select v ->> 'id' from fz_res where k = 'p1'),
  'the household config is a different row than the personal one');
select is((select public.fz_get_budget_config('household', public.fz_tid('c0')) ->> 'split_method'), 'custom',
  'fz_get_budget_config returns the household config to an active member');
select is((select public.fz_get_budget_config('personal', public.fz_tid('c0')) ->> 'user_id'), public.fz_tid('a1')::text,
  'type personal ignores household_id and returns the caller personal config');

-- The active partner saves the same household config (one row, updated).
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012b1","role":"authenticated"}', true);
select ok(public.fz_get_budget_config('personal') is null, 'B has no personal config (A personal config is not visible)');
select is((select public.fz_get_budget_config('household', public.fz_tid('c0')) ->> 'id'), (select v ->> 'id' from fz_res where k = 'h1'),
  'the active partner reads the household config');
insert into fz_res select 'h2', public.fz_upsert_budget_config(
  format('{"household_id":"%s","income_a":3000000,"income_b":1500000,"pct_expense":40,"pct_savings":40,"pct_investment":20,
          "split_method":"proportional","custom_split_a":0.5,"custom_split_b":0.5}', public.fz_tid('c0'))::jsonb);
select is((select v ->> 'id' from fz_res where k = 'h2'), (select v ->> 'id' from fz_res where k = 'h1'),
  'the active partner updates the SAME household row');
select is((select count(*)::int from public.finanzapp_budget_configs where household_id = public.fz_tid('c0')), 1,
  'there is exactly one config per household');

-- Direct SELECT policy as B and write denial.
select is((select count(*)::int from public.finanzapp_budget_configs), 1,
  'B sees only the household config (never the personal config of A)');
select throws_ok($$ insert into public.finanzapp_budget_configs (user_id) values ('00000000-0000-0000-0000-0000000012b1') $$,
  '42501', null, 'B cannot insert configs directly');
select throws_ok($$ update public.finanzapp_budget_configs set pct_expense = 100 $$, '42501', null,
  'B cannot update configs directly');
select throws_ok($$ delete from public.finanzapp_budget_configs $$, '42501', null, 'B cannot delete configs directly');

-- Non-members: outsider, pending, removed, nonexistent household (AUTHORIZATION DELTA vs Go).
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012c1","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_budget_configs), 0, 'an outsider sees no config row');
select throws_ok(format($$ select public.fz_get_budget_config('household', %L) $$, public.fz_tid('c0')), 'FZ403', null,
  'DELTA: an outsider cannot read the household config (Go had no membership check)');
select throws_ok(format($$ select public.fz_upsert_budget_config('{"household_id":"%s","pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"equal"}') $$,
    public.fz_tid('c0')), 'FZ403', null, 'DELTA: an outsider cannot write the household config');
select throws_ok(format($$ select public.fz_upsert_budget_config('{"household_id":"%s","pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"equal"}') $$,
    public.fz_tid('c2')), 'FZ403', null, 'a member of a PENDING household cannot write its config');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012d1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_get_budget_config('household', %L) $$, public.fz_tid('c2')), 'FZ403', null,
  'a pending invitee cannot read the pending household config');
select is((select count(*)::int from public.finanzapp_budget_configs), 0, 'a pending invitee sees no config row');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012e1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_upsert_budget_config('{"household_id":"%s","pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"equal"}') $$,
    public.fz_tid('c3')), 'FZ403', null, 'a member of a CLOSED household cannot write its config');
select throws_ok($$ select public.fz_upsert_budget_config('{"household_id":"00000000-0000-0000-0000-00000000dead","pct_expense":50,"pct_savings":30,"pct_investment":20,"split_method":"equal"}') $$,
  'FZ403', null, 'a nonexistent household is forbidden (no existence leak)');
reset role;
select is((select count(*)::int from public.finanzapp_budget_configs where household_id <> public.fz_tid('c0')), 0,
  'forbidden saves wrote nothing');
select is((select pct_expense from public.finanzapp_budget_configs where household_id = public.fz_tid('c0')), 40,
  'the household config still holds the last active-member save');

-- Direct SELECT policy as A: own personal config plus the household one.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012a1","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.finanzapp_budget_configs), 2, 'A sees the personal config and the household config');

-- The percentage check comes before the household membership check (Go order): an outsider with bad percentages gets FZ400.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000012c1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_upsert_budget_config('{"household_id":"%s","pct_expense":1,"pct_savings":1,"pct_investment":1,"split_method":"equal"}') $$,
    public.fz_tid('c0')), 'FZ400', null, 'percentages are validated before membership, like Go');

-- ---------------------------------------------------------------------------------------------
-- No session and anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok($$ select public.fz_get_budget_config('personal') $$, 'FZ401', null, 'fz_get_budget_config without a uid raises FZ401');
select throws_ok($$ select public.fz_upsert_budget_config('{}') $$, 'FZ401', null, 'fz_upsert_budget_config without a uid raises FZ401');
reset role;
set local role anon;
select throws_ok($$ select public.fz_get_budget_config('personal') $$, '42501', null, 'anon cannot call fz_get_budget_config');
select throws_ok($$ select public.fz_upsert_budget_config('{}') $$, '42501', null, 'anon cannot call fz_upsert_budget_config');
select throws_ok($$ select count(*) from public.finanzapp_budget_configs $$, '42501', null, 'anon cannot read finanzapp_budget_configs');
reset role;

select * from finish();
rollback;
