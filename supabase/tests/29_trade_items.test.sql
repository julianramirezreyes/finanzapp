-- pgTAP: personal buy/sell ledger. RLS, RPC-only writes, purchase, sell,
-- sale created already sold (cost 0), totals stay per caller, and a second
-- sell of the same product is rejected.
begin;
select plan(28);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000029' || s)::uuid $$;
grant execute on function public.fz_tid(text) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-trade-a@example.test', 'Trade A'),
  (public.fz_tid('b1'), 'fz-trade-b@example.test', 'Trade B');

select ok((select c.relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relname = 'finanzapp_trade_items'),
  'finanzapp_trade_items has RLS enabled');

select is((select count(*)::int from pg_policies
            where schemaname = 'public' and tablename = 'finanzapp_trade_items'),
  1, 'one SELECT policy');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_trade_items'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['amount_usd', 'cost', 'created_at', 'currency', 'description', 'fx_rate', 'id', 'name', 'purchased_on', 'sale_price', 'sold_on', 'user_id'],
  'authenticated has column-level SELECT');

select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_trade_items', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_trade_items', 'delete'),
  'authenticated cannot write the table');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_trade_items', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_trade_items', 'delete'),
  'anon has no privilege');

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_trade_items'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_trade_items', 'fz_create_trade_purchase', 'fz_sell_trade_item',
                                'fz_create_trade_sale', 'fz_delete_trade_item')
              and p.prosecdef and p.proconfig @> array['search_path=""']),
  5, 'the five trade RPCs are SECURITY DEFINER with search_path pinned');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_list_trade_items', 'fz_create_trade_purchase', 'fz_sell_trade_item',
                                'fz_create_trade_sale', 'fz_delete_trade_item')
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  5, 'the five trade RPCs are executable by authenticated only');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000029a1","role":"authenticated"}', true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'empty', public.fz_list_trade_items();
select is((select v from fz_res where k = 'empty'), '[]'::jsonb, 'a caller with no products gets an empty list');

insert into fz_res select 'buy', public.fz_create_trade_purchase(
  '{"name":" Xbox Series ","cost":2900000,"purchased_on":"2026-11-03"}'::jsonb);
select is((select v ->> 'name' from fz_res where k = 'buy'), 'Xbox Series', 'the purchase name is trimmed');
select is((select (v ->> 'cost')::numeric from fz_res where k = 'buy'), 2900000::numeric, 'the purchase cost is stored');
select is((select v ->> 'purchased_on' from fz_res where k = 'buy'), '2026-11-03', 'the purchase date is the one sent');
select is((select v -> 'sold_on' from fz_res where k = 'buy'), 'null'::jsonb, 'a purchase is not sold yet');

insert into fz_res select 'sell', public.fz_sell_trade_item(
  (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
  '{"sold_on":"2026-11-10","sale_price":3200000}'::jsonb);
select is((select v ->> 'sold_on' from fz_res where k = 'sell'), '2026-11-10', 'the sale date is stored');
select is((select (v ->> 'sale_price')::numeric from fz_res where k = 'sell'), 3200000::numeric, 'the sale price is stored');

select throws_ok(
  $$ select public.fz_sell_trade_item(
       (select (v ->> 'id')::uuid from fz_res where k = 'buy'),
       '{"sold_on":"2026-11-11","sale_price":1}'::jsonb) $$,
  'FZ409', null, 'selling a product twice is rejected');

insert into fz_res select 'piece', public.fz_create_trade_sale(
  '{"name":"Consola","cost":0,"sold_on":"2026-11-03","sale_price":2400000}'::jsonb);
select is((select (v ->> 'cost')::numeric from fz_res where k = 'piece'), 0::numeric, 'a sale can have cost 0');
select is((select v ->> 'purchased_on' from fz_res where k = 'piece'),
          (select v ->> 'sold_on' from fz_res where k = 'piece'),
  'a product created from the sale uses the sale date as its purchase date');

select throws_ok(
  $$ select public.fz_create_trade_purchase('{"name":"X","cost":-1,"purchased_on":"2026-11-03"}'::jsonb) $$,
  'FZ400', null, 'a negative cost is rejected');
select throws_ok(
  $$ select public.fz_create_trade_sale('{"name":"  ","cost":0,"sold_on":"2026-11-03","sale_price":10}'::jsonb) $$,
  'FZ400', null, 'a blank name is rejected');

insert into fz_res select 'listed', public.fz_list_trade_items();
select is((select jsonb_array_length(v) from fz_res where k = 'listed'), 2, 'the caller lists both products');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000029b1","role":"authenticated"}', true);
insert into fz_res select 'other', public.fz_list_trade_items();
select is((select v from fz_res where k = 'other'), '[]'::jsonb, 'another user does not see these products');
select throws_ok(
  $$ select public.fz_sell_trade_item(
       (select (v ->> 'id')::uuid from fz_res where k = 'piece'),
       '{"sold_on":"2026-11-03","sale_price":1}'::jsonb) $$,
  'FZ404', null, 'another user cannot sell this product');
select is((select count(*)::int from public.finanzapp_trade_items), 0,
  'RLS hides the other user rows from a direct select');
select throws_ok(
  $$ insert into public.finanzapp_trade_items (user_id, name, cost, purchased_on)
     values ('00000000-0000-0000-0000-0000000029b1', 'Hack', 1, '2026-11-03') $$,
  '42501', null, 'authenticated cannot insert into the table');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000029a1","role":"authenticated"}', true);
select public.fz_delete_trade_item((select (v ->> 'id')::uuid from fz_res where k = 'piece'));
insert into fz_res select 'after_delete', public.fz_list_trade_items();
select is((select jsonb_array_length(v) from fz_res where k = 'after_delete'), 1,
  'delete removes only the chosen product');

reset role;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_list_trade_items() $$, 'FZ401', null, 'no session is FZ401');

reset role;
set local role anon;
select throws_ok($$ select public.fz_list_trade_items() $$, '42501', null, 'anon cannot execute the list RPC');

select * from finish();
rollback;
