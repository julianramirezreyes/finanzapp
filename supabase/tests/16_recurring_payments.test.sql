-- pgTAP: recurring payments policy, grants and RPCs (C6.a part 2; spec RLS-2, RLS-5, SDA-6, SDA-7, RPC-11, RPC-13,
-- RPC-14). Ports finanzapp-backend automation_service.go + automation_handler.go and the legacy SQL function
-- execute_recurring_payment (migrations 008/019). Covers: owner-only SELECT policy, no direct client writes, IDOR on
-- execute / update / delete / list, create validation and spoofing, pending definition (Bogota day), execution
-- (one expense transaction, due-date dating from 019, balance trigger, next-date advance across month ends, caught-up
-- payments, household period of the DUE month, settled period => FZ423 with full rollback), the not-due outcome,
-- idempotency, anon denial and the SECURITY DEFINER catalog discipline.
begin;
select plan(129);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000016' || s)::uuid $$;
create function public.fz_test_today() returns date language sql stable as
$$ select (now() at time zone 'America/Bogota')::date $$;
create function public.fz_test_rp(p_id uuid) returns text
language sql stable security definer set search_path = '' as
$$ select user_id || '|' || account_id || '|' || amount || '|' || frequency || '|' || next_execution_date || '|'
          || is_active || '|' || start_date || '|' || context || '|' || coalesce(household_id::text, '-') || '|'
          || coalesce(budget_id::text, '-') || '|' || category || '|' || coalesce(description, '~') || '|'
          || (last_executed_at is not null)
     from public.finanzapp_recurring_payments where id = p_id $$;
create function public.fz_test_txn(p_id uuid) returns text
language sql stable security definer set search_path = '' as
$$ select account_id || '|' || amount || '|' || type || '|' || category || '|' || description || '|'
          || (date at time zone 'UTC') || '|' || context || '|' || coalesce(household_id::text, '-') || '|'
          || (period_id is not null) || '|' || coalesce(budget_id::text, '-')
     from public.finanzapp_transactions where id = p_id $$;
create function public.fz_test_tx_count(p_account uuid) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_transactions where account_id = p_account $$;
create function public.fz_test_balance(p_account uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select balance from public.finanzapp_accounts where id = p_account $$;
create function public.fz_test_rp_count(p_user uuid) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_recurring_payments where user_id = p_user $$;
create function public.fz_test_period_of(p_household uuid, p_year int, p_month int) returns text
language sql stable security definer set search_path = '' as
$$ select id::text || '|' || status from public.finanzapp_periods
    where household_id = p_household and year = p_year and month = p_month $$;
create function public.fz_test_period_count(p_household uuid) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_periods where household_id = p_household $$;
create function public.fz_test_tx_period(p_tx uuid) returns text
language sql stable security definer set search_path = '' as
$$ select p.year || '-' || p.month from public.finanzapp_transactions t
     join public.finanzapp_periods p on p.id = t.period_id where t.id = p_tx $$;
grant execute on function public.fz_test_tx_period(uuid) to authenticated;
grant execute on function public.fz_tid(text), public.fz_test_today(), public.fz_test_rp(uuid), public.fz_test_txn(uuid),
  public.fz_test_tx_count(uuid), public.fz_test_balance(uuid), public.fz_test_rp_count(uuid),
  public.fz_test_period_of(uuid, int, int), public.fz_test_period_count(uuid) to authenticated, anon;

-- Fixtures (superuser). A = main caller, B = other user, C = outsider with no payments, D = pending-list user.
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-rp-a@example.test', 'RP A'),
  (public.fz_tid('b1'), 'fz-rp-b@example.test', 'RP B'),
  (public.fz_tid('c1'), 'fz-rp-c@example.test', 'RP C'),
  (public.fz_tid('d1'), 'fz-rp-d@example.test', 'RP D');
insert into public.finanzapp_accounts (id, user_id, name, type, balance) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A cash', 'cash', 1000000),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B cash', 'cash', 500000),
  (public.fz_tid('d2'), public.fz_tid('d1'), 'D cash', 'cash', 100000);
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active'),
  (public.fz_tid('f2'), public.fz_tid('a1'), public.fz_tid('c1'), 'pending'),
  (public.fz_tid('f3'), public.fz_tid('c1'), public.fz_tid('d1'), 'active');
insert into public.finanzapp_budgets (id, user_id, category, amount, period, household_id) values
  (public.fz_tid('e1'), public.fz_tid('a1'), 'Suscripciones', 100000, 'monthly', null),
  (public.fz_tid('e2'), public.fz_tid('b1'), 'Secreto de B', 100000, 'monthly', null),
  (public.fz_tid('e3'), public.fz_tid('a1'), 'Casa', 100000, 'monthly', public.fz_tid('f1'));
-- A closed (settled) household period: February 2026.
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status) values
  (public.fz_tid('c2'), public.fz_tid('f1'), 2026, 2, '2026-02-01', '2026-02-28', 'settled');

insert into public.finanzapp_recurring_payments
  (id, user_id, account_id, category, description, amount, frequency, start_date, next_execution_date, is_active, context, household_id, budget_id) values
  -- A: executable scenarios
  (public.fz_tid('01'), public.fz_tid('a1'), public.fz_tid('a2'), 'subs', 'Netflix', 50000, 'monthly', '2026-01-01', public.fz_test_today() - 5, true, 'personal', null, null),
  (public.fz_tid('02'), public.fz_tid('a1'), public.fz_tid('a2'), 'ignored', null, 20000, 'monthly', '2026-01-01', public.fz_test_today() - 2, true, 'personal', null, public.fz_tid('e1')),
  (public.fz_tid('03'), public.fz_tid('a1'), public.fz_tid('a2'), 'gym', 'Gym', 1000, 'weekly', '2026-01-01', public.fz_test_today() - 1, true, 'personal', null, null),
  (public.fz_tid('04'), public.fz_tid('a1'), public.fz_tid('a2'), 'tax', 'Leap yearly', 10, 'yearly', '2024-02-29', '2024-02-29', true, 'personal', null, null),
  (public.fz_tid('05'), public.fz_tid('a1'), public.fz_tid('a2'), 'ends', 'Jan 31 2026', 10, 'monthly', '2026-01-31', '2026-01-31', true, 'personal', null, null),
  (public.fz_tid('06'), public.fz_tid('a1'), public.fz_tid('a2'), 'ends', 'Jan 31 2024', 10, 'monthly', '2024-01-31', '2024-01-31', true, 'personal', null, null),
  (public.fz_tid('07'), public.fz_tid('a1'), public.fz_tid('a2'), 'ends', 'Mar 31 2026', 10, 'monthly', '2026-03-31', '2026-03-31', true, 'personal', null, null),
  (public.fz_tid('08'), public.fz_tid('a1'), public.fz_tid('a2'), 'late', 'Caught up', 1, 'monthly', '2026-01-01', public.fz_test_today() - 100, true, 'personal', null, null),
  (public.fz_tid('09'), public.fz_tid('a1'), public.fz_tid('a2'), 'later', 'Not due', 5, 'monthly', '2026-01-01', public.fz_test_today() + 1, true, 'personal', null, null),
  (public.fz_tid('10'), public.fz_tid('a1'), public.fz_tid('a2'), 'off', 'Inactive', 5, 'monthly', '2026-01-01', public.fz_test_today() - 1, false, 'personal', null, null),
  (public.fz_tid('11'), public.fz_tid('a1'), public.fz_tid('b2'), 'hole', 'On B account', 7, 'monthly', '2026-01-01', public.fz_test_today() - 1, true, 'personal', null, null),
  (public.fz_tid('12'), public.fz_tid('a1'), public.fz_tid('a2'), 'home', 'Household rent', 3000, 'monthly', '2026-03-15', '2026-03-15', true, 'household', public.fz_tid('f1'), public.fz_tid('e3')),
  (public.fz_tid('13'), public.fz_tid('a1'), public.fz_tid('a2'), 'home', 'Pending household', 3, 'monthly', '2026-03-15', '2026-03-15', true, 'household', public.fz_tid('f2'), null),
  (public.fz_tid('14'), public.fz_tid('a1'), public.fz_tid('a2'), 'home', 'Settled month', 4, 'monthly', '2026-02-10', '2026-02-10', true, 'household', public.fz_tid('f1'), null),
  (public.fz_tid('15'), public.fz_tid('a1'), public.fz_tid('a2'), 'spy', 'Foreign budget', 6, 'monthly', '2026-01-01', public.fz_test_today() - 1, true, 'personal', null, public.fz_tid('e2')),
  (public.fz_tid('16'), public.fz_tid('a1'), public.fz_tid('a2'), 'today', 'Due today', 8, 'monthly', '2026-01-01', public.fz_test_today(), true, 'personal', null, null),
  (public.fz_tid('17'), public.fz_tid('a1'), public.fz_tid('a2'), 'tz', 'Timezone check', 9, 'monthly', '2026-06-01', '2026-06-01', true, 'personal', null, null),
  (public.fz_tid('18'), public.fz_tid('a1'), public.fz_tid('a2'), 'upd', 'To update', 11, 'monthly', '2026-01-01', public.fz_test_today() + 10, true, 'personal', null, null),
  (public.fz_tid('19'), public.fz_tid('a1'), public.fz_tid('a2'), 'del', 'To delete', 12, 'monthly', '2026-01-01', public.fz_test_today() + 10, true, 'personal', null, null),
  -- B: the IDOR target
  (public.fz_tid('b3'), public.fz_tid('b1'), public.fz_tid('b2'), 'b-sub', 'B private', 777, 'monthly', '2026-01-01', public.fz_test_today() - 3, true, 'personal', null, null),
  -- D: pending list fixtures
  (public.fz_tid('d3'), public.fz_tid('d1'), public.fz_tid('d2'), 'p', 'D due -3', 1, 'monthly', '2026-01-01', public.fz_test_today() - 3, true, 'personal', null, null),
  (public.fz_tid('d4'), public.fz_tid('d1'), public.fz_tid('d2'), 'p', 'D due today', 1, 'monthly', '2026-01-01', public.fz_test_today(), true, 'personal', null, null),
  (public.fz_tid('d5'), public.fz_tid('d1'), public.fz_tid('d2'), 'p', 'D tomorrow', 1, 'monthly', '2026-01-01', public.fz_test_today() + 1, true, 'personal', null, null),
  (public.fz_tid('d6'), public.fz_tid('d1'), public.fz_tid('d2'), 'p', 'D inactive', 1, 'monthly', '2026-01-01', public.fz_test_today() - 9, false, 'personal', null, null);

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_pending_recurring_payments', 'fz_execute_recurring_payment',
                                'fz_create_recurring_payment', 'fz_update_recurring_payment', 'fz_delete_recurring_payment')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  5, 'the 5 recurring payment RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_pending_recurring_payments', 'fz_execute_recurring_payment', 'fz_create_recurring_payment',
                                'fz_update_recurring_payment', 'fz_delete_recurring_payment', 'fz_recurring_payment_to_json')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no recurring payment function has PUBLIC execute');
select ok(not has_function_privilege('authenticated', to_regprocedure('public.fz_recurring_payment_to_json(public.finanzapp_recurring_payments)'), 'execute')
          and not has_function_privilege('anon', to_regprocedure('public.fz_recurring_payment_to_json(public.finanzapp_recurring_payments)'), 'execute'),
  'the internal JSON helper is not callable by clients');
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'public']) r
            where has_function_privilege(r, 'public.execute_recurring_payment(uuid)', 'execute')),
  0, 'the legacy execute_recurring_payment stays revoked from anon, authenticated and PUBLIC');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_pending_recurring_payments', 'fz_execute_recurring_payment', 'fz_create_recurring_payment',
                                'fz_update_recurring_payment', 'fz_delete_recurring_payment')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no recurring payment RPC takes a caller identity parameter');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_recurring_payments'),
  1, 'finanzapp_recurring_payments has exactly one policy (select own)');
select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_recurring_payments'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['account_id', 'amount', 'budget_id', 'category', 'context', 'created_at', 'description', 'frequency', 'household_id',
        'id', 'is_active', 'is_auto_confirm', 'last_executed_at', 'next_execution_date', 'start_date', 'user_id',
        'vault_card_id'],
  'authenticated has column-level SELECT on every recurring payment column');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_recurring_payments', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_recurring_payments', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_recurring_payments (RPC only)');
select ok(not has_any_column_privilege('anon', 'public.finanzapp_recurring_payments', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_recurring_payments', 'delete'),
  'anon has no privilege on finanzapp_recurring_payments');
select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_recurring_payments'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_recurring_payments for anon, authenticated or PUBLIC');

-- ---------------------------------------------------------------------------------------------
-- Not authenticated: every RPC raises FZ401 and nothing changes.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

select throws_ok($$ select public.fz_pending_recurring_payments() $$, 'FZ401', null, 'pending without a session raises FZ401');
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('01')), 'FZ401', null, 'execute without a session raises FZ401');
select throws_ok($$ select public.fz_create_recurring_payment('{}'::jsonb) $$, 'FZ401', null, 'create without a session raises FZ401');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{}'::jsonb) $$, public.fz_tid('01')), 'FZ401', null, 'update without a session raises FZ401');
select throws_ok(format($$ select public.fz_delete_recurring_payment('%s') $$, public.fz_tid('01')), 'FZ401', null, 'delete without a session raises FZ401');

-- ---------------------------------------------------------------------------------------------
-- Reads and direct writes as A.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);

select is((select count(*)::int from public.finanzapp_recurring_payments), 19, 'A reads exactly their 19 recurring payments');
select is((select count(*)::int from public.finanzapp_recurring_payments where user_id = public.fz_tid('b1')), 0, 'A reading B payments by user_id gets zero rows');
select is((select count(*)::int from public.finanzapp_recurring_payments where id = public.fz_tid('b3')), 0, 'A cannot read the B payment by id');
select throws_ok(format($$ insert into public.finanzapp_recurring_payments (user_id, account_id, category, amount, start_date, next_execution_date)
                          values ('%s', '%s', 'x', 1, current_date, current_date) $$, public.fz_tid('a1'), public.fz_tid('a2')),
  '42501', null, 'direct INSERT is denied');
select throws_ok(format($$ update public.finanzapp_recurring_payments set amount = 1 where id = '%s' $$, public.fz_tid('01')),
  '42501', null, 'direct UPDATE is denied');
select throws_ok(format($$ delete from public.finanzapp_recurring_payments where id = '%s' $$, public.fz_tid('01')),
  '42501', null, 'direct DELETE is denied');
select is(public.fz_test_rp(public.fz_tid('01')),
  public.fz_tid('a1') || '|' || public.fz_tid('a2') || '|50000.00|monthly|' || (public.fz_test_today() - 5) || '|true|2026-01-01|personal|-|-|subs|Netflix|false',
  'the payment is unchanged after the denied writes');

-- ---------------------------------------------------------------------------------------------
-- Pending (as D): Bogota day, active only, ordered, owner only.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('d1')), true);
insert into fz_res select 'pending_d', public.fz_pending_recurring_payments();
select is((select jsonb_typeof(v) from fz_res where k = 'pending_d'), 'array', 'pending returns a JSON array');
select is((select array_agg(e ->> 'description' order by ord) from fz_res, jsonb_array_elements(v) with ordinality as t(e, ord) where k = 'pending_d'),
  array['D due -3', 'D due today'], 'pending lists the active payments due on or before the Bogota day, oldest first (not tomorrow, not inactive)');
select ok((select (v -> 0) ?& array['id', 'user_id', 'account_id', 'context', 'household_id', 'budget_id', 'category', 'description',
                                   'amount', 'frequency', 'start_date', 'next_date', 'last_executed_at', 'is_auto_confirm',
                                   'is_active', 'created_at'] from fz_res where k = 'pending_d'),
  'pending elements carry the Go JSON keys (next_date, not next_execution_date)');
select is((select (v -> 0 ->> 'next_date') || '/' || (v -> 0 ->> 'start_date') || '/' || (v -> 0 ->> 'amount') || '/' || (v -> 0 ->> 'user_id')
             from fz_res where k = 'pending_d'),
  (public.fz_test_today() - 3)::text || 'T00:00:00Z/2026-01-01T00:00:00Z/1.00/' || public.fz_tid('d1'),
  'dates are RFC 3339 midnight UTC like Go, amount is a number, user_id is the caller');
select is((select count(*)::int from fz_res, jsonb_array_elements(v) e where k = 'pending_d' and (e ->> 'user_id') <> public.fz_tid('d1')::text),
  0, 'pending never contains another user payment');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('c1')), true);
select is(public.fz_pending_recurring_payments(), '[]'::jsonb, 'a user without payments gets an empty array (not null)');

-- ---------------------------------------------------------------------------------------------
-- Create (as A).
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
insert into fz_res select 'c1', public.fz_create_recurring_payment(format(
  '{"account_id":"%s","category":"internet","description":"Fibra","amount":89900.5,"frequency":"monthly","start_date":"2026-03-31T23:00:00Z","next_date":"2030-01-01T00:00:00Z","is_auto_confirm":true,"is_active":false,"user_id":"%s","id":"%s","created_at":"2000-01-01T00:00:00Z"}',
  public.fz_tid('a2'), public.fz_tid('b1'), public.fz_tid('b3'))::jsonb);
select is((select (v ->> 'user_id') from fz_res where k = 'c1'), public.fz_tid('a1')::text, 'the owner is the caller; a spoofed user_id is ignored');
select isnt((select (v ->> 'id') from fz_res where k = 'c1'), public.fz_tid('b3')::text, 'a spoofed id is ignored');
select is((select (v ->> 'is_active') || '/' || (v ->> 'context') || '/' || (v ->> 'is_auto_confirm') from fz_res where k = 'c1'),
  'true/personal/true', 'create forces is_active = true (Go) and defaults the context to personal');
select is((select (v ->> 'start_date') || '/' || (v ->> 'next_date') from fz_res where k = 'c1'),
  '2026-03-31T00:00:00Z/2026-03-31T00:00:00Z',
  'start_date is the UTC calendar date of the timestamp and next_date starts at start_date (the sent next_date is ignored, Go)');
select is(public.fz_test_rp((select (v ->> 'id')::uuid from fz_res where k = 'c1')),
  public.fz_tid('a1') || '|' || public.fz_tid('a2') || '|89900.50|monthly|2026-03-31|true|2026-03-31|personal|-|-|internet|Fibra|false',
  'the row was stored for the caller');
select ok((select v ? 'created_at' and (v ->> 'created_at') > '2020-01-01' from fz_res where k = 'c1'), 'created_at is set by the server, not the payload');
select is((select (public.fz_create_recurring_payment(format('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05"}', public.fz_tid('a2'))::jsonb) ->> 'next_date')),
  '2026-04-05T00:00:00Z', 'a plain YYYY-MM-DD date is accepted and description defaults to an empty string');
select is((select (public.fz_create_recurring_payment(format('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","context":""}', public.fz_tid('a2'))::jsonb) ->> 'context')),
  'personal', 'an empty context means personal');
insert into fz_res select 'c_h', public.fz_create_recurring_payment(format(
  '{"account_id":"%s","category":"home","amount":10,"frequency":"yearly","start_date":"2026-05-01","context":"household","household_id":"%s","budget_id":"%s"}',
  public.fz_tid('a2'), public.fz_tid('f1'), public.fz_tid('e3'))::jsonb);
select is((select (v ->> 'context') || '/' || (v ->> 'household_id') || '/' || (v ->> 'budget_id') from fz_res where k = 'c_h'),
  'household/' || public.fz_tid('f1') || '/' || public.fz_tid('e3'), 'a household payment with an active household and a household budget is created');
select lives_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","budget_id":"%s"}'::jsonb) $$,
  public.fz_tid('a2'), public.fz_tid('e1')), 'a payment linked to an own personal budget is created');

-- Create validation: nothing is written.
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":0,"frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'amount 0 raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":-5,"frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'a negative amount raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'a missing amount raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"daily","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'an unknown frequency raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'a missing start_date raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"not a date"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'an invalid start_date raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","amount":1,"frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'a missing category raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","context":"business"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'an unknown context raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","context":"household"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'a household payment without household_id raises FZ400 (Go: 400)');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":0.004,"frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'an amount that rounds to zero raises FZ400');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":10000000000000,"frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('a2')),
  'FZ400', null, 'an amount beyond numeric(15,2) raises FZ400');
select is((select (public.fz_create_recurring_payment(format('{"account_id":"%s","category":"c","amount":0.30000000000000004,"frequency":"weekly","start_date":"2026-04-05"}', public.fz_tid('a2'))::jsonb) ->> 'amount')),
  '0.30', 'float noise from the client is rounded to 2 decimals, not rejected');
select throws_ok($$ select public.fz_create_recurring_payment('[]'::jsonb) $$, 'FZ400', null, 'a non-object payload raises FZ400');
select throws_ok($$ select public.fz_create_recurring_payment(null) $$, 'FZ400', null, 'a null payload raises FZ400');
-- IDOR on references.
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('b2')),
  'FZ404', null, 'a payment on the account of another user raises FZ404 (IDOR)');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$, public.fz_tid('99')),
  'FZ404', null, 'a payment on a missing account raises FZ404');
select throws_ok($$ select public.fz_create_recurring_payment('{"category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05"}'::jsonb) $$,
  'FZ404', null, 'a payment without an account raises FZ404');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","budget_id":"%s"}'::jsonb) $$, public.fz_tid('a2'), public.fz_tid('e2')),
  'FZ403', null, 'linking the budget of another user raises FZ403');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","budget_id":"%s"}'::jsonb) $$, public.fz_tid('a2'), public.fz_tid('99')),
  'FZ403', null, 'linking a missing budget raises FZ403');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","context":"household","household_id":"%s"}'::jsonb) $$, public.fz_tid('a2'), public.fz_tid('f2')),
  'FZ403', null, 'a pending (not active) household raises FZ403');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","context":"household","household_id":"%s"}'::jsonb) $$, public.fz_tid('a2'), public.fz_tid('f3')),
  'FZ403', null, 'a household of other users raises FZ403');
select throws_ok(format($$ select public.fz_create_recurring_payment('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2026-04-05","household_id":"%s"}'::jsonb) $$, public.fz_tid('a2'), public.fz_tid('f3')),
  'FZ403', null, 'a household_id on a personal payment is membership checked too');
select is(public.fz_test_rp_count(public.fz_tid('a1')), 19 + 6, 'rejected creates wrote nothing (19 fixtures + 6 created)');
select is(public.fz_test_rp_count(public.fz_tid('b1')), 1, 'B still has only their own payment (nothing created on their behalf)');

-- ---------------------------------------------------------------------------------------------
-- Execute (as A): one expense transaction dated on the DUE date, balance trigger, next date advance.
-- ---------------------------------------------------------------------------------------------
select public.fz_test_balance(public.fz_tid('a2')) as bal0 \gset
insert into fz_res select 'x1', to_jsonb(public.fz_execute_recurring_payment(public.fz_tid('01')));
select isnt((select v from fz_res where k = 'x1'), null::jsonb, 'execute returns the id of the created transaction');
select is(public.fz_test_txn(((select v from fz_res where k = 'x1') #>> '{}')::uuid),
  public.fz_tid('a2') || '|50000.00|expense|subs|Netflix|' || (public.fz_test_today() - 5) || ' 00:00:00|personal|-|false|-',
  'the transaction has the payment fields, type expense, context personal and is dated on the DUE date (migration 019)');
select is(public.fz_test_tx_count(public.fz_tid('a2')), 1, 'exactly one transaction exists after one execution');
select is(:bal0::numeric - public.fz_test_balance(public.fz_tid('a2')), 50000.00::numeric, 'the balance trigger debited the account by the amount');
select is(public.fz_test_rp(public.fz_tid('01')),
  public.fz_tid('a1') || '|' || public.fz_tid('a2') || '|50000.00|monthly|' || (public.fz_test_today() - 5 + interval '1 month')::date || '|true|2026-01-01|personal|-|-|subs|Netflix|true',
  'next_execution_date advanced one month and last_executed_at is set');
-- Description fallback and budget category/linkage.
insert into fz_res select 'x2', to_jsonb(public.fz_execute_recurring_payment(public.fz_tid('02')));
select is(public.fz_test_txn(((select v from fz_res where k = 'x2') #>> '{}')::uuid),
  public.fz_tid('a2') || '|20000.00|expense|Suscripciones|Pago Automático|' || (public.fz_test_today() - 2) || ' 00:00:00|personal|-|false|' || public.fz_tid('e1'),
  'a null description becomes "Pago Automático"; a linked budget replaces the category and is set on the transaction');
-- Frequencies and month ends (Go parity: plain interval arithmetic, the day of month drifts).
select public.fz_execute_recurring_payment(public.fz_tid('03'));
select is((select next_execution_date from public.finanzapp_recurring_payments where id = public.fz_tid('03')), public.fz_test_today() - 1 + 7,
  'weekly advances 7 days');
select public.fz_execute_recurring_payment(public.fz_tid('04'));
select is((select next_execution_date from public.finanzapp_recurring_payments where id = public.fz_tid('04')), '2025-02-28'::date,
  'yearly from Feb 29 2024 lands on Feb 28 2025');
select public.fz_execute_recurring_payment(public.fz_tid('05'));
select is((select next_execution_date from public.finanzapp_recurring_payments where id = public.fz_tid('05')), '2026-02-28'::date,
  'monthly from Jan 31 2026 lands on Feb 28 2026');
select public.fz_execute_recurring_payment(public.fz_tid('06'));
select is((select next_execution_date from public.finanzapp_recurring_payments where id = public.fz_tid('06')), '2024-02-29'::date,
  'monthly from Jan 31 2024 lands on Feb 29 2024 (leap year)');
select public.fz_execute_recurring_payment(public.fz_tid('07'));
select is((select next_execution_date from public.finanzapp_recurring_payments where id = public.fz_tid('07')), '2026-04-30'::date,
  'monthly from Mar 31 2026 lands on Apr 30 2026');
select public.fz_execute_recurring_payment(public.fz_tid('07'));
select is((select next_execution_date from public.finanzapp_recurring_payments where id = public.fz_tid('07')), '2026-05-30'::date,
  'the next run from Apr 30 lands on May 30: the day of month drifts exactly like Go');
-- Caught up: one execution advances one step only; the payment is still pending afterwards.
select public.fz_execute_recurring_payment(public.fz_tid('08'));
select is((select next_execution_date from public.finanzapp_recurring_payments where id = public.fz_tid('08')),
  (public.fz_test_today() - 100 + interval '1 month')::date, 'a payment overdue by months advances one step per execution');
select is(public.fz_test_tx_count(public.fz_tid('a2')), 9, 'each execution created exactly one transaction (1 + 8 more so far)');
select lives_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('08')), 'the caught-up payment can be executed again while still due');
-- Timezone independence: the session timezone does not change the transaction date.
set local timezone = 'America/Bogota';
insert into fz_res select 'x17', to_jsonb(public.fz_execute_recurring_payment(public.fz_tid('17')));
reset timezone;
select is(public.fz_test_txn(((select v from fz_res where k = 'x17') #>> '{}')::uuid),
  public.fz_tid('a2') || '|9.00|expense|tz|Timezone check|2026-06-01 00:00:00|personal|-|false|-',
  'the transaction date does not depend on the session timezone (midnight UTC of the due date, Go parity)');

-- Not due: same outcome as Go (error, nothing written).
select public.fz_test_balance(public.fz_tid('a2')) as bal1 \gset
select public.fz_test_tx_count(public.fz_tid('a2')) as tx1 \gset
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('09')), 'FZ409', null, 'a payment due tomorrow (Bogota) raises FZ409');
select throws_like(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('09')), '%' || (public.fz_test_today() + 1)::text || '%',
  'the not-due message carries the next execution date');
select is(public.fz_test_rp(public.fz_tid('09')),
  public.fz_tid('a1') || '|' || public.fz_tid('a2') || '|5.00|monthly|' || (public.fz_test_today() + 1) || '|true|2026-01-01|personal|-|-|later|Not due|false',
  'a not-due payment is unchanged (next date, last_executed_at)');
select is(public.fz_test_tx_count(public.fz_tid('a2')) || '/' || public.fz_test_balance(public.fz_tid('a2')), :tx1 || '/' || :bal1,
  'no transaction and no balance change after the not-due attempt');
-- Idempotency: due today executes once; the second call is not due.
select lives_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('16')), 'a payment due today executes');
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('16')), 'FZ409', null, 'the same payment cannot run twice for the same due date');
-- Inactive.
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('10')), 'FZ409', null, 'an inactive payment raises FZ409');
select is(public.fz_test_rp(public.fz_tid('10')),
  public.fz_tid('a1') || '|' || public.fz_tid('a2') || '|5.00|monthly|' || (public.fz_test_today() - 1) || '|false|2026-01-01|personal|-|-|off|Inactive|false',
  'an inactive payment is unchanged');

-- IDOR on execute.
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('b3')), 'FZ403', null, 'executing the payment of another user raises FZ403');
select is(public.fz_test_rp(public.fz_tid('b3')),
  public.fz_tid('b1') || '|' || public.fz_tid('b2') || '|777.00|monthly|' || (public.fz_test_today() - 3) || '|true|2026-01-01|personal|-|-|b-sub|B private|false',
  'the payment of B is unchanged');
select is(public.fz_test_tx_count(public.fz_tid('b2')), 0, 'no transaction was created on the account of B');
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('99')), 'FZ403', null, 'executing a missing payment raises FZ403 (indistinguishable from a foreign one)');
select throws_ok($$ select public.fz_execute_recurring_payment(null) $$, 'FZ403', null, 'executing a null id raises FZ403');
-- Legacy hole: an own payment that points at the account of another user must not execute.
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('11')), 'FZ403', null, 'an own payment on a foreign account cannot be executed');
select is(public.fz_test_balance(public.fz_tid('b2')), 500000.00::numeric, 'the balance of B is untouched');
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('15')), 'FZ403', null, 'an own payment linked to a foreign budget cannot be executed');

-- Household payments: the period of the DUE month, membership, settled period.
select public.fz_test_period_count(public.fz_tid('f1')) as per0 \gset
insert into fz_res select 'x12', to_jsonb(public.fz_execute_recurring_payment(public.fz_tid('12')));
select is(public.fz_test_txn(((select v from fz_res where k = 'x12') #>> '{}')::uuid),
  public.fz_tid('a2') || '|3000.00|expense|Casa|Household rent|2026-03-15 00:00:00|household|' || public.fz_tid('f1') || '|true|' || public.fz_tid('e3'),
  'a household payment creates a household transaction linked to a period');
select is((select split_part(public.fz_test_period_of(public.fz_tid('f1'), 2026, 3), '|', 2)), 'open', 'the period of the due month (March 2026) was created open');
select is(public.fz_test_period_count(public.fz_tid('f1')), :per0 + 1, 'exactly one period was created');
select is(public.fz_test_tx_period(((select v from fz_res where k = 'x12') #>> '{}')::uuid), '2026-3',
  'the transaction points at the March 2026 period, not the current month');
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('13')), 'FZ403', null, 'a household payment of a pending household raises FZ403');
select public.fz_test_balance(public.fz_tid('a2')) as bal2 \gset
select public.fz_test_tx_count(public.fz_tid('a2')) as tx2 \gset
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('14')), 'FZ423', null, 'a household payment due in a settled period raises FZ423');
select is(public.fz_test_rp(public.fz_tid('14')),
  public.fz_tid('a1') || '|' || public.fz_tid('a2') || '|4.00|monthly|2026-02-10|true|2026-02-10|household|' || public.fz_tid('f1') || '|-|home|Settled month|false',
  'atomic rollback: the settled-period payment kept its next date and has no last_executed_at');
select is(public.fz_test_tx_count(public.fz_tid('a2')) || '/' || public.fz_test_balance(public.fz_tid('a2')), :tx2 || '/' || :bal2,
  'atomic rollback: no transaction and no balance change');

-- ---------------------------------------------------------------------------------------------
-- Update (as A).
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'u1', public.fz_update_recurring_payment(public.fz_tid('18'), format(
  '{"account_id":"%s","category":"upd2","description":"Updated","amount":12.5,"frequency":"yearly","start_date":"2027-01-01T05:00:00Z","next_date":"2027-06-30T05:00:00Z","is_auto_confirm":true,"is_active":false,"context":"personal","user_id":"%s"}',
  public.fz_tid('a2'), public.fz_tid('b1'))::jsonb);
select is((select (v ->> 'category') || '/' || (v ->> 'description') || '/' || (v ->> 'amount') || '/' || (v ->> 'frequency') || '/' || (v ->> 'next_date') || '/' || (v ->> 'is_active')
             from fz_res where k = 'u1'),
  'upd2/Updated/12.50/yearly/2027-06-30T00:00:00Z/false', 'update returns the new values (a full replace, next_date from the payload, is_active honoured)');
select is(public.fz_test_rp(public.fz_tid('18')),
  public.fz_tid('a1') || '|' || public.fz_tid('a2') || '|12.50|yearly|2027-06-30|false|2027-01-01|personal|-|-|upd2|Updated|false',
  'update stored all fields and kept the owner (a spoofed user_id is ignored)');
select is((select (v ->> 'created_at') is not null from fz_res where k = 'u1'), true, 'update returns created_at');
select is((select (public.fz_update_recurring_payment(public.fz_tid('18'), format('{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2027-01-01","next_date":"2027-01-01","context":""}', public.fz_tid('a2'))::jsonb) ->> 'context')),
  'personal', 'an empty context on update means personal (Go stored an empty string that would fail at execution)');
-- Validation: rejected updates leave the row unchanged.
select public.fz_test_rp(public.fz_tid('18')) as rp18 \gset
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"c","amount":0,"frequency":"weekly","start_date":"2027-01-01","next_date":"2027-01-01"}'::jsonb) $$, public.fz_tid('18'), public.fz_tid('a2')),
  'FZ400', null, 'update with amount 0 raises FZ400');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"c","amount":1,"frequency":"hourly","start_date":"2027-01-01","next_date":"2027-01-01"}'::jsonb) $$, public.fz_tid('18'), public.fz_tid('a2')),
  'FZ400', null, 'update with an unknown frequency raises FZ400');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2027-01-01"}'::jsonb) $$, public.fz_tid('18'), public.fz_tid('a2')),
  'FZ400', null, 'update without next_date raises FZ400');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2027-01-01","next_date":"2027-01-01","context":"household"}'::jsonb) $$, public.fz_tid('18'), public.fz_tid('a2')),
  'FZ400', null, 'update to household without household_id raises FZ400');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2027-01-01","next_date":"2027-01-01"}'::jsonb) $$, public.fz_tid('18'), public.fz_tid('b2')),
  'FZ404', null, 'moving an own payment onto the account of another user raises FZ404 (IDOR)');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2027-01-01","next_date":"2027-01-01","budget_id":"%s"}'::jsonb) $$, public.fz_tid('18'), public.fz_tid('a2'), public.fz_tid('e2')),
  'FZ403', null, 'linking the budget of another user on update raises FZ403');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2027-01-01","next_date":"2027-01-01","context":"household","household_id":"%s"}'::jsonb) $$, public.fz_tid('18'), public.fz_tid('a2'), public.fz_tid('f2')),
  'FZ403', null, 'a pending household on update raises FZ403');
-- Restore the known state after the empty-context update, then assert nothing changed during the failures.
select is(public.fz_test_rp(public.fz_tid('18')), :'rp18', 'rejected updates left the payment unchanged');
-- IDOR on update.
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"hacked","amount":1,"frequency":"weekly","start_date":"2027-01-01","next_date":"2027-01-01"}'::jsonb) $$, public.fz_tid('b3'), public.fz_tid('a2')),
  'FZ403', null, 'updating the payment of another user raises FZ403');
select is(public.fz_test_rp(public.fz_tid('b3')),
  public.fz_tid('b1') || '|' || public.fz_tid('b2') || '|777.00|monthly|' || (public.fz_test_today() - 3) || '|true|2026-01-01|personal|-|-|b-sub|B private|false',
  'the payment of B is unchanged after the update attempt');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{"account_id":"%s","category":"c","amount":1,"frequency":"weekly","start_date":"2027-01-01","next_date":"2027-01-01"}'::jsonb) $$, public.fz_tid('99'), public.fz_tid('a2')),
  'FZ403', null, 'updating a missing payment raises FZ403');

-- ---------------------------------------------------------------------------------------------
-- Delete (as A).
-- ---------------------------------------------------------------------------------------------
select throws_ok(format($$ select public.fz_delete_recurring_payment('%s') $$, public.fz_tid('b3')), 'FZ403', null, 'deleting the payment of another user raises FZ403');
select is(public.fz_test_rp_count(public.fz_tid('b1')), 1, 'the payment of B still exists');
select throws_ok(format($$ select public.fz_delete_recurring_payment('%s') $$, public.fz_tid('99')), 'FZ403', null, 'deleting a missing payment raises FZ403 (Go: 500 not found)');
select throws_ok($$ select public.fz_delete_recurring_payment(null) $$, 'FZ403', null, 'deleting a null id raises FZ403');
select lives_ok(format($$ select public.fz_delete_recurring_payment('%s') $$, public.fz_tid('19')), 'A deletes their payment');
select is((select count(*)::int from public.finanzapp_recurring_payments where id = public.fz_tid('19')), 0, 'the payment is gone');

-- ---------------------------------------------------------------------------------------------
-- Anon is denied everywhere.
-- ---------------------------------------------------------------------------------------------
set local role anon;
select throws_ok($$ select public.fz_pending_recurring_payments() $$, '42501', null, 'anon cannot call fz_pending_recurring_payments');
select throws_ok(format($$ select public.fz_execute_recurring_payment('%s') $$, public.fz_tid('b3')), '42501', null, 'anon cannot call fz_execute_recurring_payment');
select throws_ok($$ select public.fz_create_recurring_payment('{}'::jsonb) $$, '42501', null, 'anon cannot call fz_create_recurring_payment');
select throws_ok(format($$ select public.fz_update_recurring_payment('%s', '{}'::jsonb) $$, public.fz_tid('b3')), '42501', null, 'anon cannot call fz_update_recurring_payment');
select throws_ok(format($$ select public.fz_delete_recurring_payment('%s') $$, public.fz_tid('b3')), '42501', null, 'anon cannot call fz_delete_recurring_payment');
select throws_ok($$ select count(*) from public.finanzapp_recurring_payments $$, '42501', null, 'anon cannot read the table');
reset role;

select * from finish();
rollback;
