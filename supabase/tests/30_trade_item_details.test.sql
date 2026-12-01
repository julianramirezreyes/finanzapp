-- pgTAP: product description and later investments. The purchase cost stays
-- put; an investment is stored beside it. Another user cannot touch either.
begin;
select plan(23);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000030' || s)::uuid $$;
grant execute on function public.fz_tid(text) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-detail-a@example.test', 'Detail A'),
  (public.fz_tid('b1'), 'fz-detail-b@example.test', 'Detail B');

select ok((select c.relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relname = 'finanzapp_trade_investments'),
  'finanzapp_trade_investments has RLS enabled');

select is((select count(*)::int from pg_policies
            where schemaname = 'public' and tablename = 'finanzapp_trade_investments'),
  1, 'one SELECT policy on investments');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_trade_investments'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['amount', 'created_at', 'id', 'invested_on', 'note', 'trade_item_id', 'user_id'],
  'authenticated has column-level SELECT on investments');

select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_trade_investments', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_trade_investments', 'delete'),
  'authenticated cannot write investments');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_trade_investments', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_trade_investments', 'delete'),
  'anon has no privilege on investments');

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_trade_investments'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on investments');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_update_trade_item', 'fz_add_trade_investment', 'fz_delete_trade_investment')
              and p.prosecdef and p.proconfig @> array['search_path=""']),
  3, 'the detail RPCs are SECURITY DEFINER with search_path pinned');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_update_trade_item', 'fz_add_trade_investment', 'fz_delete_trade_investment')
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  3, 'the detail RPCs are executable by authenticated only');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000030a1","role":"authenticated"}', true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'buy', public.fz_create_trade_purchase(
  '{"name":"PC","cost":3000000,"purchased_on":"2024-10-20"}'::jsonb);
select is((select v ->> 'description' from fz_res where k = 'buy'), '', 'a new product has an empty description');

insert into fz_res select 'edit', public.fz_update_trade_item(
  (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
  '{"name":" PC gamer ","cost":3000000,"purchased_on":"2024-10-20","description":"MSI GS75"}'::jsonb);
select is((select v ->> 'name' from fz_res where k = 'edit'), 'PC gamer', 'the name is trimmed');
select is((select v ->> 'description' from fz_res where k = 'edit'), 'MSI GS75', 'the description is stored');

insert into fz_res select 'fan', public.fz_add_trade_investment(
  (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
  '{"note":" Ventiladores ","amount":80000,"invested_on":"2026-11-03"}'::jsonb);
select is((select v -> 'investments' -> 0 ->> 'note' from fz_res where k = 'fan'), 'Ventiladores', 'the investment note is trimmed');
select is((select (v -> 'investments' -> 0 ->> 'amount')::numeric from fz_res where k = 'fan'), 80000::numeric, 'the investment amount is stored');
select is((select (v ->> 'cost')::numeric from fz_res where k = 'fan'), 3000000::numeric, 'the purchase cost is not replaced by the investment');

select throws_ok(
  $$ select public.fz_update_trade_item(
       (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
       jsonb_build_object('name', 'PC', 'cost', 1, 'purchased_on', '2024-10-20', 'description', repeat('x', 2001))) $$,
  'FZ400', null, 'a description over 2000 characters is rejected');
select throws_ok(
  $$ select public.fz_add_trade_investment(
       (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
       '{"note":"  ","amount":10,"invested_on":"2026-11-03"}'::jsonb) $$,
  'FZ400', null, 'a blank investment note is rejected');
select throws_ok(
  $$ select public.fz_add_trade_investment(
       (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
       '{"note":"Pasta","amount":0,"invested_on":"2026-11-03"}'::jsonb) $$,
  'FZ400', null, 'a zero investment is rejected');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000030b1","role":"authenticated"}', true);
select throws_ok(
  $$ select public.fz_add_trade_investment(
       (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
       '{"note":"Ajeno","amount":10,"invested_on":"2026-11-03"}'::jsonb) $$,
  'FZ404', null, 'another user cannot add an investment');
select is((select count(*)::int from public.finanzapp_trade_investments), 0,
  'RLS hides the investment from the other user');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000030a1","role":"authenticated"}', true);
select public.fz_delete_trade_investment((select (v -> 'investments' -> 0 ->> 'id')::uuid from fz_res where k = 'fan'));
insert into fz_res select 'after', public.fz_list_trade_items();
select is((select jsonb_array_length(v -> 0 -> 'investments') from fz_res where k = 'after'), 0,
  'deleting the investment leaves the product');

insert into fz_res select 'fan2', public.fz_add_trade_investment(
  (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
  '{"note":"Ventiladores","amount":80000,"invested_on":"2026-11-03"}'::jsonb);
select public.fz_delete_trade_item((select (v ->> 'id')::uuid from fz_res where k = 'buy'));
select is((select count(*)::int from public.finanzapp_trade_investments), 0,
  'deleting the product removes its investments');

reset role;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_update_trade_item(gen_random_uuid(), '{}'::jsonb) $$, 'FZ401', null, 'no session is FZ401');

reset role;
set local role anon;
select throws_ok($$ select public.fz_add_trade_investment(gen_random_uuid(), '{}'::jsonb) $$, '42501', null, 'anon cannot add an investment');

select * from finish();
rollback;
