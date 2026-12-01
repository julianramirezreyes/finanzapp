-- pgTAP: a dollar purchase keeps the typed amount and the TRM, and stores
-- the pesos. A later edit back to pesos clears the dollar fields.
begin;
select plan(8);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000031' || s)::uuid $$;
grant execute on function public.fz_tid(text) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-usd-a@example.test', 'Usd A');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000031a1","role":"authenticated"}', true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'usd', public.fz_create_trade_purchase(
  '{"name":"Audifonos","cost":0,"purchased_on":"2026-11-03","currency":"USD","amount_usd":18.04,"fx_rate":4000}'::jsonb);
select is((select v ->> 'currency' from fz_res where k = 'usd'), 'USD', 'the product is stored in dollars');
select is((select (v ->> 'amount_usd')::numeric from fz_res where k = 'usd'), 18.04::numeric, 'the typed dollars are kept');
select is((select (v ->> 'fx_rate')::numeric from fz_res where k = 'usd'), 4000::numeric, 'the TRM is kept');
select is((select (v ->> 'cost')::numeric from fz_res where k = 'usd'), 72160::numeric, 'the pesos are the dollars times the TRM');

select throws_ok(
  $$ select public.fz_create_trade_purchase(
       '{"name":"Sin tasa","cost":10,"purchased_on":"2026-11-03","currency":"USD"}'::jsonb) $$,
  'FZ400', null, 'dollars without a TRM are rejected');

insert into fz_res select 'cop', public.fz_update_trade_item(
  (select (v ->> 'id')::uuid from fz_res where k = 'usd'),
  '{"name":"Audifonos","cost":80000,"purchased_on":"2026-11-03","description":"","currency":"COP"}'::jsonb);
select is((select v ->> 'currency' from fz_res where k = 'cop'), 'COP', 'editing back to pesos clears the currency');
select is((select v -> 'amount_usd' from fz_res where k = 'cop'), 'null'::jsonb, 'the dollar amount is cleared');
select is((select (v ->> 'cost')::numeric from fz_res where k = 'cop'), 80000::numeric, 'the peso cost is the one typed');

select * from finish();
rollback;
