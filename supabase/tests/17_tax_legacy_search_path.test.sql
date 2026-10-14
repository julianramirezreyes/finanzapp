-- pgTAP: pins search_path on the legacy function calculate_tax_status (C7.a part 1; spec RLS-5, RPC-11).
-- The function (migrations 022-024) references finanzapp_* tables without a schema, so it failed with "relation does
-- not exist" when called from a SECURITY DEFINER RPC whose search_path is empty (the fz_* convention). Migration 043
-- only sets a function-level search_path (metadata); the body must stay byte-identical because Go keeps calling the
-- same function until the cutover is finished, and it must stay unreachable for API roles (revoked by 027): the only
-- client path is the fz_tax_aggregates wrapper added in 044.
begin;
select plan(10);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000017' || s)::uuid $$;

-- A DEFINER function with an empty search_path, exactly the context the C7 wrapper runs in.
create function public.fz_test_tax(p_user uuid, p_year int) returns numeric
language plpgsql security definer set search_path = '' as
$$ begin return (select gross_income from public.calculate_tax_status(p_user, p_year)); end $$;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-taxlegacy-a@example.test', 'Tax legacy A');
insert into public.finanzapp_accounts (id, user_id, name, type, balance) values
  (public.fz_tid('c1'), public.fz_tid('a1'), 'A cash', 'cash', 1000);
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context) values
  (public.fz_tid('d1'), public.fz_tid('c1'), 250, 'income', 'Pay', 'legacy income', '2026-03-05T12:00:00Z', 'personal');

-- Catalog: pinned, body untouched, still not callable by API roles.
select is((select p.proconfig from pg_proc p where p.oid = to_regprocedure('public.calculate_tax_status(uuid,integer)')),
  array['search_path=public, extensions, pg_temp'],
  'calculate_tax_status pins search_path to public, extensions, pg_temp');
select is((select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('public.calculate_tax_status(uuid,integer)')),
  'b0ad59e684edea1a87ad71996878dafd', 'the function body is unchanged (metadata only)');
select ok(not p.prosecdef, 'the function is still SECURITY INVOKER')
  from pg_proc p where p.oid = to_regprocedure('public.calculate_tax_status(uuid,integer)');
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'public']) r
            where has_function_privilege(r, 'public.calculate_tax_status(uuid,integer)', 'execute')),
  0, 'calculate_tax_status is still not executable by anon, authenticated or PUBLIC');
select is((select pg_get_function_result(p.oid) from pg_proc p where p.oid = to_regprocedure('public.calculate_tax_status(uuid,integer)')),
  'TABLE(year integer, gross_income numeric, gross_assets numeric, cc_consumption numeric, total_purchases numeric, total_consignments numeric)',
  'the result columns are unchanged');

-- Behaviour from a DEFINER function with search_path = '' (the C7 wrapper context).
select is(public.fz_test_tax(public.fz_tid('a1'), 2026), 250::numeric,
  'the legacy function resolves its tables from an empty search_path context');

-- Direct calls under other search paths. pgTAP functions are not visible under an empty path, so the results are
-- captured first and asserted after the path is restored.
create temp table fz_res (k text primary key, v numeric);
set local search_path = '';
insert into pg_temp.fz_res select 'empty', gross_income from public.calculate_tax_status(public.fz_tid('a1'), 2026);
-- Go path: default Supabase search_path.
set local search_path = '"$user", public, extensions';
insert into pg_temp.fz_res select 'go', gross_income from public.calculate_tax_status(public.fz_tid('a1'), 2026);
reset search_path;
select is((select v from fz_res where k = 'empty'), 250::numeric, 'direct call under search_path = empty works');
select is((select v from fz_res where k = 'go'), 250::numeric, 'direct call under the default search_path (Go) still works');

-- API roles still cannot call it, whoever they claim to be.
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
select throws_ok(format($$ select * from public.calculate_tax_status('%s', 2026) $$, public.fz_tid('a1')), '42501', null,
  'authenticated cannot call calculate_tax_status directly');
reset role;
set local role anon;
select throws_ok(format($$ select * from public.calculate_tax_status('%s', 2026) $$, public.fz_tid('a1')), '42501', null,
  'anon cannot call calculate_tax_status directly');
reset role;

select * from finish();
rollback;
