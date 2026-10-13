-- pgTAP: budget reorder with optimistic concurrency (C4.a part 2; spec RPC-3, RPC-13, RLS-3; design D6).
-- Ports finanzapp-backend budget_service.go ReorderBudgets (personal and household variants, migration 026
-- ordering) behind fz_reorder_budgets(household, items).
-- Covers every RPC-3 scenario: stale reorder (FZ409, nothing written), partial batch, duplicate id and order,
-- another user's budget (FZ403), unknown id, archived budgets excluded from the required batch, household
-- non-member / pending / removed, validation before any write, first-error-wins ordering like Go, repeat of a
-- stale payload, and the SECURITY DEFINER discipline. The real two-session concurrency check (row locks) is a
-- manual psql run recorded in the migration runbook: pgTAP is single-session.
begin;
select plan(63);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000011' || s)::uuid $$;
-- One batch item; a NULL expected order omits the key (as a client that forgot it).
create function public.fz_test_item(p_id uuid, p_order integer, p_expected integer) returns jsonb language sql immutable as
$$ select case when p_expected is null then jsonb_build_object('id', p_id, 'order', p_order)
               else jsonb_build_object('id', p_id, 'order', p_order, 'expected_order', p_expected) end $$;
-- Current "name:order" list of a scope, active rows only, in order.
create function public.fz_test_state(p_household uuid, p_user uuid) returns text language sql stable as
$$ select coalesce(string_agg(category || ':' || display_order, ',' order by display_order, category), '')
     from public.finanzapp_budgets
    where is_archived = false
      and case when p_household is null then user_id = p_user and household_id is null else household_id = p_household end $$;
grant execute on function public.fz_tid(text), public.fz_test_item(uuid, integer, integer),
  public.fz_test_state(uuid, uuid) to authenticated;

-- Fixtures. A and B: active household H1. C outsider. C and D: PENDING household H2. E and F: CLOSED household H3.
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-ord-a@example.test', 'Order A'),
  (public.fz_tid('b1'), 'fz-ord-b@example.test', 'Order B'),
  (public.fz_tid('c1'), 'fz-ord-c@example.test', 'Order C'),
  (public.fz_tid('d1'), 'fz-ord-d@example.test', 'Order D'),
  (public.fz_tid('e1'), 'fz-ord-e@example.test', 'Order E'),
  (public.fz_tid('f1'), 'fz-ord-f@example.test', 'Order F');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('c0'), public.fz_tid('a1'), public.fz_tid('b1'), 'active'),
  (public.fz_tid('c2'), public.fz_tid('c1'), public.fz_tid('d1'), 'pending'),
  (public.fz_tid('c3'), public.fz_tid('e1'), public.fz_tid('f1'), 'closed');
insert into public.finanzapp_budgets (id, user_id, household_id, category, amount, period, display_order, is_archived) values
  -- A personal: p1 p2 p3 active, pa archived.
  (public.fz_tid('01'), public.fz_tid('a1'), null, 'p1', 10, 'monthly', 0, false),
  (public.fz_tid('02'), public.fz_tid('a1'), null, 'p2', 10, 'monthly', 1, false),
  (public.fz_tid('03'), public.fz_tid('a1'), null, 'p3', 10, 'monthly', 2, false),
  (public.fz_tid('0a'), public.fz_tid('a1'), null, 'pa', 10, 'monthly', 7, true),
  -- B personal.
  (public.fz_tid('0b'), public.fz_tid('b1'), null, 'bp', 10, 'monthly', 0, false),
  -- Household H1: h1 h2 h3 active, ha archived.
  (public.fz_tid('11'), public.fz_tid('a1'), public.fz_tid('c0'), 'h1', 10, 'monthly', 0, false),
  (public.fz_tid('12'), public.fz_tid('b1'), public.fz_tid('c0'), 'h2', 10, 'monthly', 1, false),
  (public.fz_tid('13'), public.fz_tid('a1'), public.fz_tid('c0'), 'h3', 10, 'monthly', 2, false),
  (public.fz_tid('1a'), public.fz_tid('a1'), public.fz_tid('c0'), 'ha', 10, 'monthly', 9, true),
  -- Pending household H2 and closed household H3 budgets.
  (public.fz_tid('21'), public.fz_tid('c1'), public.fz_tid('c2'), 'x2', 10, 'monthly', 0, false),
  (public.fz_tid('31'), public.fz_tid('e1'), public.fz_tid('c3'), 'x3', 10, 'monthly', 0, false);

-- ---------------------------------------------------------------------------------------------
-- Catalog.
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'fz_reorder_budgets'
              and p.prosecdef and p.proconfig @> array['search_path=""']),
  1, 'fz_reorder_budgets is SECURITY DEFINER with search_path pinned to empty');
select ok(has_function_privilege('authenticated', 'public.fz_reorder_budgets(uuid, jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.fz_reorder_budgets(uuid, jsonb)', 'execute'),
  'fz_reorder_budgets is executable by authenticated and not by anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname = 'fz_reorder_budgets'
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'fz_reorder_budgets has no PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'fz_reorder_budgets'
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'fz_reorder_budgets takes no caller identity parameter (identity only from auth.uid())');

-- ---------------------------------------------------------------------------------------------
-- Personal reorder as A.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000011a1","role":"authenticated"}', true);
set local role authenticated;

select is(public.fz_test_state(null, public.fz_tid('a1')), 'p1:0,p2:1,p3:2', 'initial personal order of A');

-- Device 2 reorders successfully to p3, p1, p2.
select lives_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 2),
                      public.fz_test_item(public.fz_tid('01'), 1, 0),
                      public.fz_test_item(public.fz_tid('02'), 2, 1))::text),
  'a valid personal reorder succeeds');
select is(public.fz_test_state(null, public.fz_tid('a1')), 'p3:0,p1:1,p2:2', 'the new personal order is persisted');

-- Stale reorder: device 1 still has the old expected orders.
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('01'), 0, 0),
                      public.fz_test_item(public.fz_tid('02'), 1, 1),
                      public.fz_test_item(public.fz_tid('03'), 2, 2))::text),
  'FZ409', null, 'a stale expected_order raises FZ409 (the conflict code mapped to ConflictFailure)');
select is(public.fz_test_state(null, public.fz_tid('a1')), 'p3:0,p1:1,p2:2', 'a stale reorder writes NOTHING');

-- Repeating the very payload that just succeeded is now stale (a double submit).
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 2),
                      public.fz_test_item(public.fz_tid('01'), 1, 0),
                      public.fz_test_item(public.fz_tid('02'), 2, 1))::text),
  'FZ409', null, 'replaying an already applied payload conflicts (expected_order moved)');

-- A no-op reorder (same order, correct expected) is accepted.
select lives_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('02'), 2, 2))::text),
  'a reorder that keeps the current order is accepted');

-- Partial batch: 2 of 3.
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1))::text),
  'FZ400', null, 'a partial batch (2 of 3) raises FZ400');
-- Empty and non-array payloads.
select throws_ok($$ select public.fz_reorder_budgets(null, '[]'::jsonb) $$, 'FZ400', null, 'an empty batch raises FZ400');
select throws_ok($$ select public.fz_reorder_budgets(null, null) $$, 'FZ400', null, 'a null batch raises FZ400');
select throws_ok($$ select public.fz_reorder_budgets(null, '{"id":"x"}'::jsonb) $$, 'FZ400', null,
  'a non-array batch raises FZ400');
-- Duplicate order.
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('02'), 1, 2))::text),
  'FZ400', null, 'two items with order 1 raise FZ400');
-- Duplicate id.
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('01'), 2, 1))::text),
  'FZ400', null, 'a repeated budget id raises FZ400');
-- Out-of-range / negative / missing / malformed.
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('02'), 3, 2))::text),
  'FZ400', null, 'an order >= batch size raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('02'), -1, 2))::text),
  'FZ400', null, 'a negative order raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('02'), 2, null))::text),
  'FZ400', null, 'a missing expected_order raises FZ400 (every item must carry it)');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(jsonb_build_object('id', public.fz_tid('03'), 'expected_order', 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('02'), 2, 2))::text),
  'FZ400', null, 'a missing order raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      jsonb_build_object('id', 'not-a-uuid', 'order', 2, 'expected_order', 2))::text),
  'FZ400', null, 'a malformed id raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      jsonb_build_object('id', public.fz_tid('02'), 'order', 1.5, 'expected_order', 2))::text),
  'FZ400', null, 'a fractional order raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      jsonb_build_object('id', public.fz_tid('02'), 'order', 99999999999, 'expected_order', 2))::text),
  'FZ400', null, 'an order beyond integer range raises FZ400 (not a raw cast error)');
select is(public.fz_test_state(null, public.fz_tid('a1')), 'p3:0,p1:1,p2:2', 'every validation failure left the order unchanged');

-- Unknown id, another user's budget, a household budget and an archived own budget in a personal batch.
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item('00000000-0000-0000-0000-00000000dead', 2, 2))::text),
  'FZ400', null, 'an unknown budget id raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('0b'), 2, 0))::text),
  'FZ403', null, 'a budget of another user raises FZ403');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('11'), 2, 0))::text),
  'FZ403', null, 'a household budget inside a personal batch raises FZ403');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('03'), 0, 0),
                      public.fz_test_item(public.fz_tid('01'), 1, 1),
                      public.fz_test_item(public.fz_tid('0a'), 2, 7))::text),
  'FZ403', null, 'an archived own budget cannot replace an active one in the batch (Go parity: FZ403)');

-- Archived budgets are excluded from the required batch and keep their order.
select lives_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('02'), 0, 2),
                      public.fz_test_item(public.fz_tid('03'), 1, 0),
                      public.fz_test_item(public.fz_tid('01'), 2, 1))::text),
  'the batch of exactly the 3 active budgets succeeds although an archived one exists');
select is(public.fz_test_state(null, public.fz_tid('a1')), 'p2:0,p3:1,p1:2', 'the new order is p2, p3, p1');
reset role;
select is((select display_order from public.finanzapp_budgets where id = public.fz_tid('0a')), 7,
  'the archived budget keeps its display_order');
select is((select display_order from public.finanzapp_budgets where id = public.fz_tid('0b')), 0,
  'the budget of B is untouched by the reorder of A');
set local role authenticated;

-- Whole payload validated before any write: the stale item is first, the duplicate order later. Go returns the
-- FIRST problem in item order (conflict), and nothing is written either way.
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('02'), 0, 0),
                      public.fz_test_item(public.fz_tid('03'), 1, 1),
                      public.fz_test_item(public.fz_tid('01'), 1, 2))::text),
  'FZ400', null, 'a valid prefix followed by a duplicate order raises FZ400');
select is(public.fz_test_state(null, public.fz_tid('a1')), 'p2:0,p3:1,p1:2', 'atomic: no partial write from the valid prefix');
select throws_ok(format($$ select public.fz_reorder_budgets(null, %L::jsonb) $$,
    jsonb_build_array(public.fz_test_item(public.fz_tid('02'), 0, 9),
                      public.fz_test_item(public.fz_tid('03'), 1, 1),
                      public.fz_test_item(public.fz_tid('01'), 1, 2))::text),
  'FZ409', null, 'first error wins like Go: a stale item before a duplicate order is a conflict');

-- ---------------------------------------------------------------------------------------------
-- Household reorder.
-- ---------------------------------------------------------------------------------------------
select is(public.fz_test_state(public.fz_tid('c0'), null), 'h1:0,h2:1,h3:2', 'initial household order');

select lives_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('13'), 0, 2),
                      public.fz_test_item(public.fz_tid('11'), 1, 0),
                      public.fz_test_item(public.fz_tid('12'), 2, 1))::text),
  'an active member reorders the household budgets (A)');
select is(public.fz_test_state(public.fz_tid('c0'), null), 'h3:0,h1:1,h2:2', 'the household order is persisted');
reset role;
select is((select display_order from public.finanzapp_budgets where id = public.fz_tid('1a')), 9,
  'the archived household budget keeps its display_order');
select is((select count(*)::int from public.finanzapp_budgets where household_id is null
              and user_id = public.fz_tid('a1') and display_order in (0, 1, 2) and category in ('p1', 'p2', 'p3')),
  3, 'the personal budgets of A are not part of a household reorder');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000011b1","role":"authenticated"}', true);
set local role authenticated;

-- A is now stale versus B: B reorders first, then A's old payload conflicts.
select lives_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 2),
                      public.fz_test_item(public.fz_tid('13'), 1, 0),
                      public.fz_test_item(public.fz_tid('11'), 2, 1))::text),
  'the active partner (B) reorders the household budgets too');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000011a1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('13'), 0, 0),
                      public.fz_test_item(public.fz_tid('11'), 1, 1),
                      public.fz_test_item(public.fz_tid('12'), 2, 2))::text),
  'FZ409', null, 'two devices: the second household reorder with stale expected orders conflicts');
select is(public.fz_test_state(public.fz_tid('c0'), null), 'h2:0,h3:1,h1:2', 'the winning household order is kept');

-- Validation in the household path.
select throws_ok(format($$ select public.fz_reorder_budgets(%L, '[]'::jsonb) $$, public.fz_tid('c0')), 'FZ400', null,
  'an empty household batch raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 0),
                      public.fz_test_item(public.fz_tid('13'), 1, 1))::text),
  'FZ400', null, 'a partial household batch raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 0),
                      public.fz_test_item(public.fz_tid('13'), 1, 1),
                      public.fz_test_item(public.fz_tid('11'), 1, 2))::text),
  'FZ400', null, 'a duplicate household order raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 0),
                      public.fz_test_item(public.fz_tid('13'), 1, 1),
                      public.fz_test_item('00000000-0000-0000-0000-00000000dead', 2, 2))::text),
  'FZ400', null, 'an unknown id in a household batch raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 0),
                      public.fz_test_item(public.fz_tid('13'), 1, 1),
                      public.fz_test_item(public.fz_tid('1a'), 2, 9))::text),
  'FZ400', null, 'an archived household budget in the batch raises FZ400');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 0),
                      public.fz_test_item(public.fz_tid('13'), 1, 1),
                      public.fz_test_item(public.fz_tid('21'), 2, 0))::text),
  'FZ403', null, 'a budget of ANOTHER household in the batch raises FZ403');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 0),
                      public.fz_test_item(public.fz_tid('13'), 1, 1),
                      public.fz_test_item(public.fz_tid('02'), 2, 0))::text),
  'FZ403', null, 'a personal budget in a household batch raises FZ403');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 0),
                      public.fz_test_item(public.fz_tid('13'), 1, 1),
                      public.fz_test_item(public.fz_tid('11'), 2, null))::text),
  'FZ400', null, 'a missing expected_order in a household batch raises FZ400');
select is(public.fz_test_state(public.fz_tid('c0'), null), 'h2:0,h3:1,h1:2', 'every household validation failure left the order unchanged');

-- Non-members: outsider, pending, removed, nonexistent household.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000011c1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c0'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('12'), 0, 0),
                      public.fz_test_item(public.fz_tid('13'), 1, 1),
                      public.fz_test_item(public.fz_tid('11'), 2, 2))::text),
  'FZ403', null, 'an outsider cannot reorder H1 budgets');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c2'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('21'), 0, 0))::text),
  'FZ403', null, 'a member of a PENDING household cannot reorder its budgets');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000011d1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c2'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('21'), 0, 0))::text),
  'FZ403', null, 'the pending invitee cannot reorder either');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000011e1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_reorder_budgets(%L, %L::jsonb) $$, public.fz_tid('c3'),
    jsonb_build_array(public.fz_test_item(public.fz_tid('31'), 0, 0))::text),
  'FZ403', null, 'a member of a CLOSED household (removed) cannot reorder its budgets');
select throws_ok($$ select public.fz_reorder_budgets('00000000-0000-0000-0000-00000000dead',
  '[{"id":"00000000-0000-0000-0000-00000000dead","order":0,"expected_order":0}]'::jsonb) $$,
  'FZ403', null, 'a nonexistent household is forbidden (no existence leak)');
select throws_ok(format($$ select public.fz_reorder_budgets(%L, '[]'::jsonb) $$, public.fz_tid('c0')), 'FZ403', null,
  'membership is checked before the batch is inspected: an outsider gets FZ403 even for an empty batch');
reset role;
select is((select count(*)::int from public.finanzapp_budgets where id in (public.fz_tid('21'), public.fz_tid('31'))
              and display_order = 0),
  2, 'the pending and closed household budgets are untouched');
select is(public.fz_test_state(public.fz_tid('c0'), null), 'h2:0,h3:1,h1:2', 'non-members changed nothing in H1');

-- ---------------------------------------------------------------------------------------------
-- No session and anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_reorder_budgets(null, '[]'::jsonb) $$, 'FZ401', null, 'without a uid raises FZ401');
reset role;
set local role anon;
select throws_ok($$ select public.fz_reorder_budgets(null, '[]'::jsonb) $$, '42501', null, 'anon cannot call fz_reorder_budgets');
reset role;

select * from finish();
rollback;
