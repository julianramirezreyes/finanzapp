-- pgTAP: pins search_path on the legacy function execute_recurring_payment (C6.a part 1; spec RLS-5, RPC-11).
-- The function uses unqualified table names and uuid_generate_v4() (extensions schema), so it failed with
-- "relation does not exist" when called from a SECURITY DEFINER RPC whose search_path is empty. Migration 041
-- only sets a function-level search_path (metadata); the body must stay byte-identical because Go keeps calling
-- the same function until the cutover is finished. calculate_tax_status and sync_household_snapshot get the same
-- treatment in their own phases (C7, C9) and are deliberately not asserted here.
begin;
select plan(12);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000015' || s)::uuid $$;

-- A DEFINER function with an empty search_path, exactly the context the C6 wrapper runs in.
create function public.fz_test_exec(p_id uuid) returns uuid
language plpgsql security definer set search_path = '' as
$$ begin return public.execute_recurring_payment(p_id); end $$;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-legacy-a@example.test', 'Legacy A'),
  (public.fz_tid('b1'), 'fz-legacy-b@example.test', 'Legacy B');
insert into public.finanzapp_accounts (id, user_id, name, type, balance) values
  (public.fz_tid('c1'), public.fz_tid('a1'), 'A cash', 'cash', 1000000);
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('d1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active');
insert into public.finanzapp_recurring_payments
  (id, user_id, account_id, category, description, amount, frequency, start_date, next_execution_date, context, household_id) values
  (public.fz_tid('e1'), public.fz_tid('a1'), public.fz_tid('c1'), 'rent', 'Personal', 100, 'monthly', current_date - 3, current_date - 3, 'personal', null),
  (public.fz_tid('e2'), public.fz_tid('a1'), public.fz_tid('c1'), 'rent', 'Household', 200, 'monthly', current_date - 3, current_date - 3, 'household', public.fz_tid('d1')),
  (public.fz_tid('e3'), public.fz_tid('a1'), public.fz_tid('c1'), 'rent', 'Direct', 300, 'weekly', current_date - 3, current_date - 3, 'personal', null),
  (public.fz_tid('e4'), public.fz_tid('a1'), public.fz_tid('c1'), 'rent', 'Go path', 400, 'yearly', current_date - 3, current_date - 3, 'personal', null);

-- Catalog: pinned, body untouched, still not callable by API roles.
select is((select p.proconfig from pg_proc p where p.oid = to_regprocedure('public.execute_recurring_payment(uuid)')),
  array['search_path=public, extensions, pg_temp'],
  'execute_recurring_payment pins search_path to public, extensions, pg_temp');
select is((select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('public.execute_recurring_payment(uuid)')),
  '79e661bababe71b01b078bc255386703', 'the function body is unchanged (metadata only)');
select ok(not p.prosecdef, 'the function is still SECURITY INVOKER')
  from pg_proc p where p.oid = to_regprocedure('public.execute_recurring_payment(uuid)');
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'public']) r
            where has_function_privilege(r, 'public.execute_recurring_payment(uuid)', 'execute')),
  0, 'execute_recurring_payment is still not executable by anon, authenticated or PUBLIC');

-- Behaviour from a DEFINER function with search_path = '' (the C6 wrapper context).
select isnt(public.fz_test_exec(public.fz_tid('e1')), null, 'a personal payment executes from an empty search_path context');
select is((select count(*)::int from public.finanzapp_transactions
            where account_id = public.fz_tid('c1') and description = 'Personal' and amount = 100 and type = 'expense'),
  1, 'exactly one expense transaction was created');
select is((select next_execution_date from public.finanzapp_recurring_payments where id = public.fz_tid('e1')),
  (current_date - 3 + interval '1 month')::date, 'the next execution date advanced one month');
select is((select balance from public.finanzapp_accounts where id = public.fz_tid('c1')), 999900.00::numeric,
  'the balance trigger fired through the empty search_path context');

-- Household path: creates the due-month period with uuid_generate_v4 (extensions schema).
select isnt(public.fz_test_exec(public.fz_tid('e2')), null, 'a household payment executes and creates its period (uuid_generate_v4 resolves)');
select is((select count(*)::int from public.finanzapp_periods p
            where p.household_id = public.fz_tid('d1')
              and p.year = extract(year from current_date - 3)::int and p.month = extract(month from current_date - 3)::int),
  1, 'the due-month period exists exactly once');

-- Direct calls under other search paths. pgTAP functions are not visible under an empty path, so the results are
-- captured first and asserted after the path is restored.
create temp table fz_res (k text primary key, v uuid);
set local search_path = '';
insert into pg_temp.fz_res values ('empty', public.execute_recurring_payment(public.fz_tid('e3')));
-- Go path: default Supabase search_path.
set local search_path = '"$user", public, extensions';
insert into pg_temp.fz_res values ('go', public.execute_recurring_payment(public.fz_tid('e4')));
reset search_path;
select isnt((select v from fz_res where k = 'empty'), null::uuid, 'direct call under search_path = empty works');
select isnt((select v from fz_res where k = 'go'), null::uuid, 'direct call under the default search_path (Go) still works');

select * from finish();
rollback;
