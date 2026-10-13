-- pgTAP: budget access and CRUD RPCs (C4.a part 1; spec RLS-2, RLS-3, RLS-5, RPC-13, SDA-6; design D5/D6).
-- Ports finanzapp-backend budget_service.go CreateBudget, GetBudgets, UpdateBudget and DeleteBudget behind
-- fz_create_budget, fz_list_budgets, fz_update_budget and fz_delete_budget.
-- Covers: the SELECT policy and column grants on finanzapp_budgets (RPC-only writes), personal and household
-- creation (display_order rules, quota math, defaults, validation, spoofed identity), the list with computed
-- current_amount, update and delete authorization (owner for personal, ACTIVE member for household: AUTHORIZATION
-- DELTA vs Go, which accepted pending/closed households and the creator of a household budget), the delete
-- unlinking of transactions and recurring payments, atomic rollback, anon denial and SECURITY DEFINER discipline.
begin;
select plan(129);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000010' || s)::uuid $$;
create function public.fz_test_rows(p_sql text) returns integer
language plpgsql as $$
declare n integer;
begin
  execute p_sql;
  get diagnostics n = row_count;
  return n;
end $$;
-- Names of the budgets of a json array, in order.
create function public.fz_test_names(p jsonb) returns text language sql immutable as
$$ select coalesce(string_agg(e ->> 'category', ',' order by n), '')
     from jsonb_array_elements(p) with ordinality as x(e, n) $$;
-- current_amount of the budget with the given category inside a json array.
create function public.fz_test_current(p jsonb, p_category text) returns numeric language sql immutable as
$$ select (e ->> 'current_amount')::numeric from jsonb_array_elements(p) e where e ->> 'category' = p_category $$;
grant execute on function public.fz_tid(text), public.fz_test_rows(text), public.fz_test_names(jsonb),
  public.fz_test_current(jsonb, text) to authenticated;

-- Fixtures. A and B: active household H1. C and D: PENDING household H2 (C is also an outsider for H1).
-- E and F: CLOSED household H3 (a removed member). G: unrelated.
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-bud-a@example.test', 'Budget A'),
  (public.fz_tid('b1'), 'fz-bud-b@example.test', 'Budget B'),
  (public.fz_tid('c1'), 'fz-bud-c@example.test', 'Budget C'),
  (public.fz_tid('d1'), 'fz-bud-d@example.test', 'Budget D'),
  (public.fz_tid('e1'), 'fz-bud-e@example.test', 'Budget E'),
  (public.fz_tid('f1'), 'fz-bud-f@example.test', 'Budget F'),
  (public.fz_tid('91'), 'fz-bud-g@example.test', 'Budget G');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active'),
  (public.fz_tid('f2'), public.fz_tid('c1'), public.fz_tid('d1'), 'pending'),
  (public.fz_tid('f3'), public.fz_tid('e1'), public.fz_tid('f1'), 'closed');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A cash', 'cash', 0, 1),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B cash', 'cash', 0, 1);

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_budgets'),
  1, 'finanzapp_budgets has exactly one policy (select own personal or household as active member)');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_budgets'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['amount', 'category', 'color', 'created_at', 'display_order', 'household_id', 'icon', 'id',
        'is_archived', 'is_recurrent', 'monthly_quota', 'months', 'period', 'target_amount', 'target_date',
        'type', 'user_id'],
  'authenticated has column-level SELECT on the budget columns (not current_amount or order_index)');

select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_budgets', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_budgets', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_budgets (RPC only)');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_budgets', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_budgets', 'delete'),
  'anon has no privilege on finanzapp_budgets');

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_budgets'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_budgets for anon, authenticated or PUBLIC');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_budgets', 'fz_create_budget', 'fz_update_budget', 'fz_delete_budget',
                                'fz_budget_to_json')
              and p.prosecdef is not true),
  1, 'only the pure JSON helper is not SECURITY DEFINER');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_budgets', 'fz_create_budget', 'fz_update_budget', 'fz_delete_budget')
              and p.prosecdef and p.proconfig @> array['search_path=""']),
  4, 'the four budget RPCs are SECURITY DEFINER with search_path pinned to empty');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_budgets', 'fz_create_budget', 'fz_update_budget', 'fz_delete_budget')
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  4, 'the budget RPCs are executable by authenticated and not by anon');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_list_budgets', 'fz_create_budget', 'fz_update_budget', 'fz_delete_budget',
                                'fz_budget_to_json')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'budget RPCs and the JSON helper have no PUBLIC execute');

select ok(not has_function_privilege('authenticated', 'public.fz_budget_to_json(public.finanzapp_budgets, numeric)', 'execute'),
  'the JSON helper is internal: authenticated cannot execute it');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_budgets', 'fz_create_budget', 'fz_update_budget', 'fz_delete_budget')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no budget RPC takes a caller identity parameter (identity only from auth.uid())');

-- ---------------------------------------------------------------------------------------------
-- fz_create_budget as A (personal).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'min', public.fz_create_budget('{"category":"Comida","amount":500000,"period":"monthly"}');
select is((select v ->> 'category' from fz_res where k = 'min'), 'Comida', 'the created budget json carries the category');
select is((select v ->> 'type' from fz_res where k = 'min'), 'expense', 'type defaults to expense');
select is((select (v ->> 'months')::int from fz_res where k = 'min'), 1, 'months defaults to 1');
select is((select (v ->> 'limit_amount')::numeric from fz_res where k = 'min'), 500000::numeric,
  'amount is returned as limit_amount (Go json shape)');
select is((select (v ->> 'monthly_quota')::numeric from fz_res where k = 'min'), 500000::numeric,
  'non-recurrent quota = amount / months (1 month)');
select is((select (v ->> 'display_order')::int from fz_res where k = 'min'), 0, 'the first personal budget gets display_order 0');
select is((select v ->> 'user_id' from fz_res where k = 'min'), public.fz_tid('a1')::text,
  'the owner is the caller, never a parameter');
select is((select (v ->> 'is_archived')::boolean from fz_res where k = 'min'), false, 'new budgets are not archived');
select is((select (v ->> 'current_amount')::numeric from fz_res where k = 'min'), 0::numeric, 'new budgets have current_amount 0');
select is((select v -> 'household_id' from fz_res where k = 'min'), 'null'::jsonb, 'personal budgets have a null household_id');

insert into fz_res select 'rec', public.fz_create_budget(
  '{"category":"Arriendo","amount":900,"period":"monthly","months":3,"is_recurrent":true}');
select is((select (v ->> 'monthly_quota')::numeric from fz_res where k = 'rec'), 900::numeric,
  'recurrent budgets use the full amount as monthly quota');
select is((select (v ->> 'display_order')::int from fz_res where k = 'rec'), 1, 'the second personal budget gets display_order 1');

insert into fz_res select 'goal', public.fz_create_budget(
  '{"category":"Viaje","amount":300,"period":"yearly","months":3,"type":"saving","target_amount":1000,
    "target_date":"2026-12-31","icon":"plane","color":"#fff"}');
select is((select (v ->> 'monthly_quota')::numeric from fz_res where k = 'goal'), 100::numeric,
  'non-recurrent quota = amount / months (300 / 3)');
select is((select v ->> 'type' || '/' || (v ->> 'target_amount') || '/' || (v ->> 'icon') || '/' || (v ->> 'color')
            from fz_res where k = 'goal'),
  'saving/1000.00/plane/#fff', 'goal fields are stored (type, target_amount, icon, color)');
select is((select substr(v ->> 'target_date', 1, 10) from fz_res where k = 'goal'), '2026-12-31', 'the target date is stored');

insert into fz_res select 'rounded', public.fz_create_budget('{"category":"Tercios","amount":100,"period":"monthly","months":3}');
select is((select (v ->> 'monthly_quota')::numeric from fz_res where k = 'rounded'), 33.33::numeric,
  'the quota is rounded to cents (100 / 3)');

insert into fz_res select 'zeromonths', public.fz_create_budget('{"category":"Cero","amount":10,"period":"monthly","months":0}');
select is((select (v ->> 'months')::int from fz_res where k = 'zeromonths'), 1, 'months <= 0 becomes 1 (Go parity)');
insert into fz_res select 'negmonths', public.fz_create_budget('{"category":"Neg","amount":10,"period":"monthly","months":-4}');
select is((select (v ->> 'months')::int from fz_res where k = 'negmonths'), 1, 'negative months become 1 (Go parity)');

insert into fz_res select 'baddate', public.fz_create_budget(
  '{"category":"FechaMala","amount":10,"period":"monthly","target_date":"not-a-date"}');
select is((select v -> 'target_date' from fz_res where k = 'baddate'), 'null'::jsonb,
  'an unparseable target_date is ignored (Go parity)');

insert into fz_res select 'spoof', public.fz_create_budget(
  format('{"category":"Spoof","amount":10,"period":"monthly","user_id":"%s"}', public.fz_tid('b1'))::jsonb);
select is((select v ->> 'user_id' from fz_res where k = 'spoof'), public.fz_tid('a1')::text,
  'a user_id in the payload is ignored (SDA-6)');

-- Validation (FZ400) leaves no row behind. 8 personal budgets exist so far.
select is((select count(*)::int from public.finanzapp_budgets where user_id = public.fz_tid('a1')), 8,
  'A has 8 personal budgets before the validation cases');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":-1,"period":"monthly"}') $$, 'FZ400', null,
  'a negative amount is rejected with FZ400');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly","target_amount":-5}') $$,
  'FZ400', null, 'a negative target amount is rejected with FZ400');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"weekly"}') $$, 'FZ400', null,
  'an invalid period is rejected with FZ400');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":1}') $$, 'FZ400', null,
  'a missing period is rejected with FZ400');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly","type":"loan"}') $$,
  'FZ400', null, 'an invalid type is rejected with FZ400');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":"abc","period":"monthly"}') $$, 'FZ400', null,
  'a non-numeric amount is rejected with FZ400');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":1000000000000000,"period":"monthly"}') $$,
  'FZ400', null, 'an amount beyond numeric(15,2) is rejected with FZ400 (not a raw overflow)');
select throws_ok($$ select public.fz_create_budget('[1]') $$, 'FZ400', null, 'a non-object payload is rejected with FZ400');
select throws_ok($$ select public.fz_create_budget(null) $$, 'FZ400', null, 'a null payload is rejected with FZ400');
select is((select count(*)::int from public.finanzapp_budgets where user_id = public.fz_tid('a1')), 8,
  'rejected creations leave no budget behind');

-- Personal display_order = MAX over ALL own personal rows (archived included, Go parity) + 1.
reset role;
insert into public.finanzapp_budgets (id, user_id, category, amount, period, display_order, is_archived) values
  (public.fz_tid('ac'), public.fz_tid('a1'), 'Archivado', 10, 'monthly', 20, true);
set local role authenticated;
insert into fz_res select 'after_archived', public.fz_create_budget('{"category":"Despues","amount":1,"period":"monthly"}');
select is((select (v ->> 'display_order')::int from fz_res where k = 'after_archived'), 21,
  'personal display_order is MAX + 1 and includes archived rows (Go parity)');

-- ---------------------------------------------------------------------------------------------
-- Household creation.
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'h1', public.fz_create_budget(
  format('{"category":"Casa","amount":1000,"period":"monthly","household_id":"%s"}', public.fz_tid('f1'))::jsonb);
select is((select v ->> 'household_id' from fz_res where k = 'h1'), public.fz_tid('f1')::text, 'the household budget is linked to H1');
select is((select v ->> 'user_id' from fz_res where k = 'h1'), public.fz_tid('a1')::text, 'the creator is recorded as user_id');
select is((select (v ->> 'display_order')::int from fz_res where k = 'h1'), 0, 'the first household budget gets display_order 0');
insert into fz_res select 'h2', public.fz_create_budget(
  format('{"category":"Mercado","amount":2000,"period":"monthly","household_id":"%s"}', public.fz_tid('f1'))::jsonb);
select is((select (v ->> 'display_order')::int from fz_res where k = 'h2'), 1, 'the second household budget gets display_order 1');

reset role;
insert into public.finanzapp_budgets (id, user_id, household_id, category, amount, period, display_order, is_archived) values
  (public.fz_tid('ad'), public.fz_tid('a1'), public.fz_tid('f1'), 'Casa vieja', 10, 'monthly', 50, true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010b1","role":"authenticated"}', true);
set local role authenticated;
insert into fz_res select 'h3', public.fz_create_budget(
  format('{"category":"Servicios","amount":300,"period":"monthly","household_id":"%s"}', public.fz_tid('f1'))::jsonb);
select is((select (v ->> 'display_order')::int from fz_res where k = 'h3'), 2,
  'household display_order ignores archived rows (MAX over active + 1) and an active partner can create');
select is((select v ->> 'user_id' from fz_res where k = 'h3'), public.fz_tid('b1')::text, 'B is recorded as the creator');

-- Non-members: outsider C, pending D, removed E, nonexistent household.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010c1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly","household_id":"%s"}') $$,
    public.fz_tid('f1')), 'FZ403', null, 'an outsider cannot create a budget in H1');
select throws_ok(format($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly","household_id":"%s"}') $$,
    public.fz_tid('f2')), 'FZ403', null, 'a member of a PENDING household cannot create a budget there');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010d1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly","household_id":"%s"}') $$,
    public.fz_tid('f2')), 'FZ403', null, 'the pending invitee cannot create a budget there either');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010e1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly","household_id":"%s"}') $$,
    public.fz_tid('f3')), 'FZ403', null, 'a member of a CLOSED household cannot create a budget there');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly","household_id":"00000000-0000-0000-0000-00000000dead"}') $$,
  'FZ403', null, 'a nonexistent household is forbidden (no existence leak)');

reset role;
select is((select count(*)::int from public.finanzapp_budgets where category = 'X'), 0,
  'forbidden creations leave no budget behind');

-- ---------------------------------------------------------------------------------------------
-- fz_list_budgets.
-- ---------------------------------------------------------------------------------------------
-- Fixtures for current_amount (superuser): A cash a2, B cash b2.
-- Comida (accumulative personal): 100 expense counts; income, internal transfer and card payment do not.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, budget_id,
                                           is_internal_transfer) values
  (public.fz_tid('11'), public.fz_tid('a2'), 100, 'expense', 'Food', 'e1', '2026-01-05T12:00:00Z', 'personal',
     (select (v ->> 'id')::uuid from fz_res where k = 'min'), false),
  (public.fz_tid('12'), public.fz_tid('a2'), 40, 'income', 'Pay', 'income', '2026-01-06T12:00:00Z', 'personal',
     (select (v ->> 'id')::uuid from fz_res where k = 'min'), false),
  (public.fz_tid('13'), public.fz_tid('a2'), 30, 'expense', 'Food', 'internal', '2026-01-07T12:00:00Z', 'personal',
     (select (v ->> 'id')::uuid from fz_res where k = 'min'), true);
-- Arriendo (recurrent personal): only the current Bogota month counts.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, budget_id) values
  (public.fz_tid('21'), public.fz_tid('a2'), 5, 'expense', 'Rent', 'month start', public.fz_bogota_month_start(now()),
     'personal', (select (v ->> 'id')::uuid from fz_res where k = 'rec')),
  (public.fz_tid('22'), public.fz_tid('a2'), 6, 'expense', 'Rent', 'prev month',
     public.fz_bogota_month_start(now()) - interval '1 second', 'personal', (select (v ->> 'id')::uuid from fz_res where k = 'rec'));
-- Casa (household H1): rows of BOTH members count.
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id, budget_id) values
  (public.fz_tid('31'), public.fz_tid('a2'), 1, 'expense', 'Home', 'A', '2026-02-01T12:00:00Z', 'household',
     public.fz_tid('f1'), (select (v ->> 'id')::uuid from fz_res where k = 'h1')),
  (public.fz_tid('32'), public.fz_tid('b2'), 2, 'expense', 'Home', 'B', '2026-02-02T12:00:00Z', 'household',
     public.fz_tid('f1'), (select (v ->> 'id')::uuid from fz_res where k = 'h1'));

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
set local role authenticated;
insert into fz_res select 'list_a', public.fz_list_budgets();
select is(public.fz_test_names((select v from fz_res where k = 'list_a')),
  'Comida,Arriendo,Viaje,Tercios,Cero,Neg,FechaMala,Spoof,Despues',
  'the personal list is ordered by display_order and hides archived and household budgets');
select is((select string_agg(e ->> 'display_order', ',' order by n)
             from fz_res, jsonb_array_elements(v) with ordinality as x(e, n) where k = 'list_a'),
  '0,1,2,3,4,5,6,7,21', 'the personal list carries the stored display_order values');
select is(public.fz_test_current((select v from fz_res where k = 'list_a'), 'Comida'), 100::numeric,
  'current_amount sums eligible expenses only (income and internal transfers are ignored)');
select is(public.fz_test_current((select v from fz_res where k = 'list_a'), 'Arriendo'), 5::numeric,
  'recurrent budgets only count the current Bogota month');
select is(public.fz_test_current((select v from fz_res where k = 'list_a'), 'Viaje'), 0::numeric,
  'budgets without movements have current_amount 0');
select is((select count(*)::int from jsonb_array_elements((select v from fz_res where k = 'list_a')) e
            where e ->> 'category' in ('Casa', 'Archivado')),
  0, 'household and archived budgets are not part of the personal list');
select is((select count(*)::int from jsonb_array_elements((select v from fz_res where k = 'list_a')) e
            where e ? 'limit_amount' and e ? 'is_recurrent' and e ? 'monthly_quota' and e ? 'display_order'),
  9, 'every element carries the Go json keys the Flutter model reads');

insert into fz_res select 'list_h_a', public.fz_list_budgets(public.fz_tid('f1'));
select is(public.fz_test_names((select v from fz_res where k = 'list_h_a')), 'Casa,Mercado,Servicios',
  'the household list returns the active household budgets in order (archived hidden)');
select is(public.fz_test_current((select v from fz_res where k = 'list_h_a'), 'Casa'), 3::numeric,
  'household current_amount sums the rows of both members');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010b1","role":"authenticated"}', true);
insert into fz_res select 'list_h_b', public.fz_list_budgets(public.fz_tid('f1'));
select is(public.fz_test_names((select v from fz_res where k = 'list_h_b')), 'Casa,Mercado,Servicios',
  'the active partner lists the same household budgets');
insert into fz_res select 'list_b', public.fz_list_budgets();
select is((select jsonb_array_length(v) from fz_res where k = 'list_b'), 0,
  'B personal list never shows A personal budgets');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010c1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_list_budgets(%L) $$, public.fz_tid('f1')), 'FZ403', null,
  'an outsider cannot list household budgets');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010d1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_list_budgets(%L) $$, public.fz_tid('f2')), 'FZ403', null,
  'a pending invitee cannot list the pending household budgets');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010e1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_list_budgets(%L) $$, public.fz_tid('f3')), 'FZ403', null,
  'a member of a closed household cannot list its budgets');

-- ---------------------------------------------------------------------------------------------
-- SELECT policy (direct reads) and write denial.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_budgets), 14,
  'A sees own personal budgets (9 active + 1 archived) and the 4 household rows of H1 (3 active + 1 archived)');
select is((select count(*)::int from public.finanzapp_budgets where user_id = public.fz_tid('b1')), 1,
  'A sees B household budget (member visibility) but no personal budget of B');
select is((select count(*)::int from public.finanzapp_budgets where household_id is null and user_id <> public.fz_tid('a1')),
  0, 'A never sees a personal budget of another user');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010c1","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_budgets), 0, 'an outsider sees no budget row');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010d1","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_budgets), 0, 'a pending invitee sees no budget row');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
select throws_ok($$ select current_amount from public.finanzapp_budgets limit 1 $$, '42501', null,
  'current_amount is not readable directly (stale column; use fz_list_budgets)');
select throws_ok($$ select order_index from public.finanzapp_budgets limit 1 $$, '42501', null,
  'order_index is not readable directly');
select throws_ok($$ insert into public.finanzapp_budgets (user_id, category, amount, period)
                     values ('00000000-0000-0000-0000-0000000010a1', 'Direct', 1, 'monthly') $$,
  '42501', null, 'A cannot insert budgets directly');
select throws_ok($$ update public.finanzapp_budgets set amount = 1 where user_id = '00000000-0000-0000-0000-0000000010a1' $$,
  '42501', null, 'A cannot update budgets directly');
select throws_ok($$ delete from public.finanzapp_budgets where user_id = '00000000-0000-0000-0000-0000000010a1' $$,
  '42501', null, 'A cannot delete budgets directly');

-- ---------------------------------------------------------------------------------------------
-- fz_update_budget.
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'upd', public.fz_update_budget((select (v ->> 'id')::uuid from fz_res where k = 'goal'),
  '{"category":"Viaje 2","amount":600,"period":"monthly","type":"investment","months":2,"is_recurrent":false,
    "target_amount":5000,"target_date":"2027-01-15","icon":"i2","color":"#000"}');
select is((select v ->> 'category' || '/' || (v ->> 'type') || '/' || (v ->> 'period') from fz_res where k = 'upd'),
  'Viaje 2/investment/monthly', 'update changes category, type and period');
select is((select (v ->> 'monthly_quota')::numeric from fz_res where k = 'upd'), 300::numeric,
  'update recomputes the quota (600 / 2)');
reset role;
select is((select amount from public.finanzapp_budgets where id = (select (v ->> 'id')::uuid from fz_res where k = 'goal')),
  600::numeric, 'update persisted the new amount');
select is((select target_amount || '/' || target_date::text || '/' || icon || '/' || color
             from public.finanzapp_budgets where id = (select (v ->> 'id')::uuid from fz_res where k = 'goal')),
  '5000.00/2027-01-15/i2/#000', 'update persisted target and presentation fields');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
set local role authenticated;

-- Fields outside the Go SET list are never changed by an update.
select lives_ok(format($$ select public.fz_update_budget(%L, %L::jsonb) $$,
    (select v ->> 'id' from fz_res where k = 'min'),
    format('{"category":"Comida","amount":500000,"period":"monthly","type":"expense","household_id":"%s","display_order":99,"user_id":"%s","is_archived":true}',
           public.fz_tid('f1'), public.fz_tid('b1'))),
  'an update carrying household_id, display_order, user_id and is_archived succeeds');
reset role;
select ok((select household_id is null and user_id = public.fz_tid('a1') and display_order = 0 and is_archived = false
             from public.finanzapp_budgets where id = (select (v ->> 'id')::uuid from fz_res where k = 'min')),
  'household_id, owner, display_order and archive flag are untouched by an update');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
set local role authenticated;

-- Validation leaves the row unchanged.
select throws_ok(format($$ select public.fz_update_budget(%L, '{"category":"Z","amount":-5,"period":"monthly","type":"expense"}') $$,
    (select v ->> 'id' from fz_res where k = 'min')), 'FZ400', null, 'a negative amount is rejected on update');
select throws_ok(format($$ select public.fz_update_budget(%L, '{"category":"Z","amount":5,"period":"monthly"}') $$,
    (select v ->> 'id' from fz_res where k = 'min')), 'FZ400', null, 'a missing type is rejected on update (Go: empty type fails the check)');
select throws_ok(format($$ select public.fz_update_budget(%L, '{"category":"Z","amount":5,"period":"daily","type":"expense"}') $$,
    (select v ->> 'id' from fz_res where k = 'min')), 'FZ400', null, 'an invalid period is rejected on update');
select throws_ok(format($$ select public.fz_update_budget(%L, '{"category":"Z","amount":5,"period":"monthly","type":"expense","target_amount":-1}') $$,
    (select v ->> 'id' from fz_res where k = 'min')), 'FZ400', null, 'a negative target amount is rejected on update');
select throws_ok(format($$ select public.fz_update_budget(%L, null) $$, (select v ->> 'id' from fz_res where k = 'min')),
  'FZ400', null, 'a null payload is rejected on update');
reset role;
select is((select category from public.finanzapp_budgets where id = (select (v ->> 'id')::uuid from fz_res where k = 'min')),
  'Comida', 'rejected updates leave the budget unchanged');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
set local role authenticated;

-- Archived budgets can still be edited (Go parity); unknown ids are FZ404.
select lives_ok($$ select public.fz_update_budget('00000000-0000-0000-0000-0000000010ac',
  '{"category":"Archivado 2","amount":11,"period":"monthly","type":"expense"}') $$,
  'an archived own budget can be updated (Go parity)');
select throws_ok($$ select public.fz_update_budget('00000000-0000-0000-0000-00000000dead',
  '{"category":"Z","amount":1,"period":"monthly","type":"expense"}') $$, 'FZ404', null, 'updating an unknown budget raises FZ404');

-- Authorization: foreign personal budget (B creates one first).
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010b1","role":"authenticated"}', true);
insert into fz_res select 'b_personal', public.fz_create_budget('{"category":"B privado","amount":70,"period":"monthly"}');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_update_budget(%L, '{"category":"Hacked","amount":1,"period":"monthly","type":"expense"}') $$,
    (select v ->> 'id' from fz_res where k = 'b_personal')), 'FZ404', null,
  'A cannot update the personal budget of B (the active household partner), FZ404 like a missing budget');

-- Household budgets: any ACTIVE member may update (A edits B budget, B edits A budget).
select lives_ok(format($$ select public.fz_update_budget(%L, '{"category":"Servicios A","amount":310,"period":"monthly","type":"expense"}') $$,
    (select v ->> 'id' from fz_res where k = 'h3')), 'A (active member) updates the household budget created by B');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010b1","role":"authenticated"}', true);
select lives_ok(format($$ select public.fz_update_budget(%L, '{"category":"Casa B","amount":1100,"period":"monthly","type":"expense"}') $$,
    (select v ->> 'id' from fz_res where k = 'h1')), 'B (active member) updates the household budget created by A');

-- AUTHORIZATION DELTA: outsider, pending member and the CREATOR of a budget in a pending/closed household are denied.
reset role;
insert into public.finanzapp_budgets (id, user_id, household_id, category, amount, period, display_order) values
  (public.fz_tid('b2'), public.fz_tid('c1'), public.fz_tid('f2'), 'Pendiente', 10, 'monthly', 0),
  (public.fz_tid('b3'), public.fz_tid('e1'), public.fz_tid('f3'), 'Cerrado', 10, 'monthly', 0);
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010c1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_update_budget(%L, '{"category":"Z","amount":1,"period":"monthly","type":"expense"}') $$,
    (select v ->> 'id' from fz_res where k = 'h1')), 'FZ404', null, 'an outsider cannot update an H1 budget');
select throws_ok($$ select public.fz_update_budget('00000000-0000-0000-0000-0000000010b2',
  '{"category":"Z","amount":1,"period":"monthly","type":"expense"}') $$, 'FZ404', null,
  'DELTA: the creator of a budget in a PENDING household can no longer update it (Go allowed it via user_id)');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010d1","role":"authenticated"}', true);
select throws_ok($$ select public.fz_update_budget('00000000-0000-0000-0000-0000000010b2',
  '{"category":"Z","amount":1,"period":"monthly","type":"expense"}') $$, 'FZ404', null,
  'DELTA: a pending member cannot update a household budget (Go accepted any household status)');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010e1","role":"authenticated"}', true);
select throws_ok($$ select public.fz_update_budget('00000000-0000-0000-0000-0000000010b3',
  '{"category":"Z","amount":1,"period":"monthly","type":"expense"}') $$, 'FZ404', null,
  'DELTA: the creator of a budget in a CLOSED household can no longer update it');
reset role;
select is((select string_agg(category, ',' order by category) from public.finanzapp_budgets
            where id in (public.fz_tid('b2'), public.fz_tid('b3'))),
  'Cerrado,Pendiente', 'denied updates left the pending/closed household budgets untouched');
select is((select category from public.finanzapp_budgets where id = (select (v ->> 'id')::uuid from fz_res where k = 'b_personal')),
  'B privado', 'the personal budget of B is untouched by A');

-- ---------------------------------------------------------------------------------------------
-- fz_delete_budget.
-- ---------------------------------------------------------------------------------------------
-- Fixtures: a recurring payment linked to Comida; transactions 11-13 are already linked to Comida.
insert into public.finanzapp_recurring_payments (id, user_id, account_id, category, description, amount, frequency,
                                                 start_date, next_execution_date, budget_id) values
  (public.fz_tid('c9'), public.fz_tid('a1'), public.fz_tid('a2'), 'Food', 'sub', 10, 'monthly', '2026-01-01', '2026-02-01',
     (select (v ->> 'id')::uuid from fz_res where k = 'min'));
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
set local role authenticated;

-- A cannot delete B personal budget and the transactions of B stay linked (Go unlinked before checking ownership).
reset role;
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, budget_id) values
  (public.fz_tid('41'), public.fz_tid('b2'), 9, 'expense', 'Food', 'b linked', '2026-03-01T12:00:00Z', 'personal',
     (select (v ->> 'id')::uuid from fz_res where k = 'b_personal'));
set local role authenticated;
select throws_ok(format($$ select public.fz_delete_budget(%L) $$, (select v ->> 'id' from fz_res where k = 'b_personal')),
  'FZ404', null, 'A cannot delete the personal budget of B (FZ404)');
reset role;
select is((select budget_id is not null from public.finanzapp_transactions where id = public.fz_tid('41')), true,
  'a denied delete does NOT unlink the transactions of the owner (closes the Go gap)');
select is((select count(*)::int from public.finanzapp_budgets where id = (select (v ->> 'id')::uuid from fz_res where k = 'b_personal')),
  1, 'the budget of B still exists');
set local role authenticated;

-- Outsider / pending / closed cannot delete household budgets.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010c1","role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_delete_budget(%L) $$, (select v ->> 'id' from fz_res where k = 'h2')),
  'FZ404', null, 'an outsider cannot delete an H1 budget');
select throws_ok($$ select public.fz_delete_budget('00000000-0000-0000-0000-0000000010b2') $$, 'FZ404', null,
  'DELTA: the creator of a budget in a pending household cannot delete it');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010e1","role":"authenticated"}', true);
select throws_ok($$ select public.fz_delete_budget('00000000-0000-0000-0000-0000000010b3') $$, 'FZ404', null,
  'DELTA: the creator of a budget in a closed household cannot delete it');

-- Owner deletes: transactions and recurring payments are unlinked, the budget is gone.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
select lives_ok(format($$ select public.fz_delete_budget(%L) $$, (select v ->> 'id' from fz_res where k = 'min')),
  'A deletes an own budget that has transactions and a recurring payment');
reset role;
select is((select count(*)::int from public.finanzapp_budgets where id = (select (v ->> 'id')::uuid from fz_res where k = 'min')),
  0, 'the budget row is physically deleted (Go has no archive endpoint)');
select is((select count(*)::int from public.finanzapp_transactions where id in (public.fz_tid('11'), public.fz_tid('12'), public.fz_tid('13'))
                and budget_id is null),
  3, 'its transactions remain, unlinked (budget_id NULL)');
select is((select budget_id is null from public.finanzapp_recurring_payments where id = public.fz_tid('c9')), true,
  'its recurring payment remains, unlinked');
set local role authenticated;
select throws_ok(format($$ select public.fz_delete_budget(%L) $$, (select v ->> 'id' from fz_res where k = 'min')),
  'FZ404', null, 'deleting the same budget again raises FZ404');
select throws_ok($$ select public.fz_delete_budget('00000000-0000-0000-0000-00000000dead') $$, 'FZ404', null,
  'deleting an unknown budget raises FZ404');

-- An active member deletes a household budget created by the partner; its transactions are unlinked.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010b1","role":"authenticated"}', true);
select lives_ok(format($$ select public.fz_delete_budget(%L) $$, (select v ->> 'id' from fz_res where k = 'h1')),
  'B (active member) deletes the household budget created by A');
reset role;
select is((select count(*)::int from public.finanzapp_transactions where id in (public.fz_tid('31'), public.fz_tid('32'))
                and budget_id is null),
  2, 'the household transactions of both members were unlinked');

-- Atomic rollback: a linked transaction in a SETTLED period makes the unlink UPDATE raise FZ423 (existing
-- check_period_locked trigger, same as through Go); nothing is deleted or unlinked.
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status) values
  (public.fz_tid('e5'), public.fz_tid('f1'), 2030, 5, '2030-05-01', '2030-05-31', 'open');
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id,
                                           period_id, budget_id) values
  (public.fz_tid('51'), public.fz_tid('a2'), 3, 'expense', 'Home', 'open period', '2030-05-10T12:00:00Z', 'household',
     public.fz_tid('f1'), public.fz_tid('e5'), (select (v ->> 'id')::uuid from fz_res where k = 'h2')),
  (public.fz_tid('52'), public.fz_tid('a2'), 4, 'expense', 'Home', 'no period', '2030-05-11T12:00:00Z', 'personal',
     null, null, (select (v ->> 'id')::uuid from fz_res where k = 'h2'));
update public.finanzapp_periods set status = 'settled' where id = public.fz_tid('e5');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(format($$ select public.fz_delete_budget(%L) $$, (select v ->> 'id' from fz_res where k = 'h2')),
  'FZ423', null, 'a budget with a transaction in a settled period cannot be deleted (FZ423, Go parity)');
reset role;
select is((select count(*)::int from public.finanzapp_budgets where id = (select (v ->> 'id')::uuid from fz_res where k = 'h2')),
  1, 'atomic rollback: the budget still exists');
select is((select count(*)::int from public.finanzapp_transactions where id in (public.fz_tid('51'), public.fz_tid('52'))
                and budget_id is not null),
  2, 'atomic rollback: no transaction was unlinked');

-- ---------------------------------------------------------------------------------------------
-- No session and anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_list_budgets() $$, 'FZ401', null, 'fz_list_budgets without a uid raises FZ401');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly"}') $$, 'FZ401', null,
  'fz_create_budget without a uid raises FZ401');
select throws_ok($$ select public.fz_update_budget('00000000-0000-0000-0000-00000000dead', '{}') $$, 'FZ401', null,
  'fz_update_budget without a uid raises FZ401');
select throws_ok($$ select public.fz_delete_budget('00000000-0000-0000-0000-00000000dead') $$, 'FZ401', null,
  'fz_delete_budget without a uid raises FZ401');
reset role;
select is((select count(*)::int from public.finanzapp_budgets where category = 'X'), 0, 'no-session calls created nothing');

set local role anon;
select throws_ok($$ select public.fz_list_budgets() $$, '42501', null, 'anon cannot call fz_list_budgets');
select throws_ok($$ select public.fz_create_budget('{"category":"X","amount":1,"period":"monthly"}') $$, '42501', null,
  'anon cannot call fz_create_budget');
select throws_ok($$ select public.fz_update_budget('00000000-0000-0000-0000-00000000dead', '{}') $$, '42501', null,
  'anon cannot call fz_update_budget');
select throws_ok($$ select public.fz_delete_budget('00000000-0000-0000-0000-00000000dead') $$, '42501', null,
  'anon cannot call fz_delete_budget');
select throws_ok($$ select count(*) from public.finanzapp_budgets $$, '42501', null, 'anon cannot read finanzapp_budgets');
reset role;

select * from finish();
rollback;
