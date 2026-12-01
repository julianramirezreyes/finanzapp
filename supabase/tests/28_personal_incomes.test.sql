-- pgTAP: named personal incomes outside the household.
-- Covers RLS and column grants (RPC-only writes), list/replace for the caller,
-- order, replacement (not append), atomic rollback, spoofed user_id ignored,
-- validation, cross-user invisibility, anon denial and SECURITY DEFINER.
begin;
select plan(30);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000028' || s)::uuid $$;
grant execute on function public.fz_tid(text) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-inc-a@example.test', 'Income A'),
  (public.fz_tid('b1'), 'fz-inc-b@example.test', 'Income B');

select ok((select c.relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relname = 'finanzapp_personal_incomes'),
  'finanzapp_personal_incomes has RLS enabled');

select is((select count(*)::int from pg_policies
            where schemaname = 'public' and tablename = 'finanzapp_personal_incomes'),
  1, 'one SELECT policy (own rows only)');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_personal_incomes'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['amount', 'created_at', 'display_order', 'id', 'name', 'user_id'],
  'authenticated has column-level SELECT on the income columns');

select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_personal_incomes', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_personal_incomes', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE (RPC only)');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_personal_incomes', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_personal_incomes', 'delete'),
  'anon has no privilege on finanzapp_personal_incomes');

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_personal_incomes'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants for anon, authenticated or PUBLIC');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_personal_incomes', 'fz_replace_personal_incomes')
              and p.prosecdef and p.proconfig @> array['search_path=""']),
  2, 'both income RPCs are SECURITY DEFINER with search_path pinned to empty');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_personal_incomes', 'fz_replace_personal_incomes')
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  2, 'both income RPCs are executable by authenticated and not by anon');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_list_personal_incomes', 'fz_replace_personal_incomes')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'income RPCs have no PUBLIC execute');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000028a1","role":"authenticated"}', true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'empty', public.fz_list_personal_incomes();
select is((select v from fz_res where k = 'empty'), '[]'::jsonb, 'a caller with no rows gets an empty list');

insert into fz_res select 'two', public.fz_replace_personal_incomes(
  '[{"name":" Negocio ","amount":800000},{"name":"Trabajo extra","amount":200000.5}]'::jsonb);
select is((select string_agg(e ->> 'name', ',' order by ordinality)
             from jsonb_array_elements((select v from fz_res where k = 'two')) with ordinality as x(e, ordinality)),
  'Negocio,Trabajo extra', 'names are trimmed and kept in the order sent');
select is((select (e ->> 'amount')::numeric from jsonb_array_elements((select v from fz_res where k = 'two')) e
            where e ->> 'name' = 'Negocio'),
  800000::numeric, 'the first amount is stored');
select is((select (e ->> 'display_order')::int from jsonb_array_elements((select v from fz_res where k = 'two')) e
            where e ->> 'name' = 'Trabajo extra'),
  1, 'display_order follows the list position');

insert into fz_res select 'listed', public.fz_list_personal_incomes();
select is((select jsonb_array_length(v) from fz_res where k = 'listed'), 2, 'list returns the rows just stored');

insert into fz_res select 'one', public.fz_replace_personal_incomes(
  '[{"name":"Solo","amount":10,"user_id":"00000000-0000-0000-0000-0000000028b1"}]'::jsonb);
select is((select v -> 0 ->> 'name' from fz_res where k = 'one'), 'Solo',
  'replace overwrites the previous list instead of appending');
select is((select jsonb_array_length(v) from fz_res where k = 'one'), 1, 'the previous two rows are gone');

reset role;
select is((select count(*)::int from public.finanzapp_personal_incomes
            where user_id = public.fz_tid('b1')),
  0, 'a user_id inside the payload is ignored');
select is((select count(*)::int from public.finanzapp_personal_incomes
            where user_id = public.fz_tid('a1')),
  1, 'the stored row belongs to the caller');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000028a1","role":"authenticated"}', true);
set local role authenticated;

select throws_ok(
  $$ select public.fz_replace_personal_incomes('[{"name":"Bien","amount":5},{"name":"Mal","amount":-1}]'::jsonb) $$,
  'FZ400', null, 'a negative amount is rejected');
select is((select v -> 0 ->> 'name' from fz_res where k = 'one'), 'Solo',
  'a rejected replace rolls back and leaves the previous list');

insert into fz_res select 'after_reject', public.fz_list_personal_incomes();
select is((select v -> 0 ->> 'name' from fz_res where k = 'after_reject'), 'Solo',
  'list still shows the row from before the rejected replace');

select throws_ok(
  $$ select public.fz_replace_personal_incomes('[{"name":"   ","amount":5}]'::jsonb) $$,
  'FZ400', null, 'a blank name is rejected');
select throws_ok(
  $$ select public.fz_replace_personal_incomes('{"name":"X","amount":1}'::jsonb) $$,
  'FZ400', null, 'a JSON object instead of a list is rejected');
select throws_ok(
  $$ select public.fz_replace_personal_incomes('[{"name":"X","amount":10000000000000}]'::jsonb) $$,
  'FZ400', null, 'an amount the column cannot hold is rejected');

insert into fz_res select 'cleared', public.fz_replace_personal_incomes('[]'::jsonb);
select is((select v from fz_res where k = 'cleared'), '[]'::jsonb, 'an empty list clears the caller rows');

reset role;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000028a1","role":"authenticated"}', true);
set local role authenticated;
insert into fz_res select 'kept', public.fz_replace_personal_incomes('[{"name":"Negocio","amount":800000}]'::jsonb);

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000028b1","role":"authenticated"}', true);
insert into fz_res select 'other', public.fz_list_personal_incomes();
select is((select v from fz_res where k = 'other'), '[]'::jsonb,
  'another user does not see these incomes');
select is((select count(*)::int from public.finanzapp_personal_incomes), 0,
  'RLS hides the other user rows from a direct select');

select throws_ok(
  $$ insert into public.finanzapp_personal_incomes (user_id, name, amount)
     values ('00000000-0000-0000-0000-0000000028b1', 'Hack', 1) $$,
  '42501', null, 'authenticated cannot insert into the table');

reset role;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_list_personal_incomes() $$, 'FZ401', null,
  'no session is FZ401');

reset role;
set local role anon;
select throws_ok($$ select public.fz_list_personal_incomes() $$, '42501', null,
  'anon cannot execute the list RPC');

select * from finish();
rollback;
