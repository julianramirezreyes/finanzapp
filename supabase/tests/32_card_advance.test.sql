-- pgTAP: a recurring payment can be charged to a credit card, and a transfer
-- from a credit card is a cash advance. The destination bank receives the
-- amount. The card account is not debited. The same amount is debt.
begin;
select plan(20);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000032' || s)::uuid $$;
grant execute on function public.fz_tid(text) to authenticated;

create function public.fz_test_acc(p_id uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select balance from public.finanzapp_accounts where id = p_id $$;
create function public.fz_test_debt(p_account uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select coalesce((public.fz_vault_debt_summary(p_account) -> 0 ->> 'total_debt')::numeric, 0) $$;
create function public.fz_test_card_tx(p_id uuid) returns text
language sql stable security definer set search_path = '' as
$$ select paid_with_credit_card::text || '/' || vault_card_id::text
     from public.finanzapp_transactions where id = p_id $$;
grant execute on function public.fz_test_acc(uuid), public.fz_test_debt(uuid),
  public.fz_test_card_tx(uuid) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-adv-a@example.test', 'Adv A'),
  (public.fz_tid('b1'), 'fz-adv-b@example.test', 'Adv B');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A bank', 'cash', 1000, 1),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A other', 'cash', 500, 2),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B bank', 'cash', 100, 1);
insert into public.finanzapp_account_vault (id, account_id, title, data, is_card, deleted_at) values
  (public.fz_tid('e1'), public.fz_tid('a2'), 'A visa', '{"card_type":"credit"}', true, null),
  (public.fz_tid('e2'), public.fz_tid('a2'), 'A debit', '{"card_type":"debit"}', true, null),
  (public.fz_tid('e3'), public.fz_tid('b2'), 'B visa', '{"card_type":"credit"}', true, null);

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

-- Advance into the other bank: only that bank grows, and the card owes 200.
insert into fz_res select 'adv', public.fz_create_transaction(jsonb_build_object(
  'account_id', public.fz_tid('a2'),
  'destination_account_id', public.fz_tid('a3'),
  'vault_card_id', public.fz_tid('e1'),
  'amount', 200,
  'type', 'transfer',
  'category', 'Transferencia',
  'description', 'Avance',
  'date', '2026-05-10T15:00:00Z',
  'context', 'personal'));
select is(public.fz_test_acc(public.fz_tid('a2')), 1000::numeric, 'an advance does not debit the card account');
select is(public.fz_test_acc(public.fz_tid('a3')), 700::numeric, 'an advance credits the destination with the full amount');
select is(public.fz_test_debt(public.fz_tid('a2')), 200::numeric, 'the advance is debt on the card');
select is((select (v ->> 'vault_card_id') || '/' || (v ->> 'paid_with_credit_card') || '/' || (v ->> 'is_internal_transfer')
             from fz_res where k = 'adv'),
  public.fz_tid('e1')::text || '/false/false', 'the advance keeps the card and is not an internal transfer');

-- The same bank can receive its own card's advance.
insert into fz_res select 'same', public.fz_create_transaction(jsonb_build_object(
  'account_id', public.fz_tid('a2'),
  'destination_account_id', public.fz_tid('a2'),
  'vault_card_id', public.fz_tid('e1'),
  'amount', 50,
  'type', 'transfer',
  'category', 'Transferencia',
  'description', 'Avance mismo banco',
  'date', '2026-05-10T15:00:00Z',
  'context', 'personal'));
select is(public.fz_test_acc(public.fz_tid('a2')), 1050::numeric, 'an advance into the same bank credits it once');
select is(public.fz_test_debt(public.fz_tid('a2')), 250::numeric, 'both advances add up as debt');

-- A normal transfer still moves both balances and does not add debt.
insert into fz_res select 'move', public.fz_create_transaction(jsonb_build_object(
  'account_id', public.fz_tid('a2'),
  'destination_account_id', public.fz_tid('a3'),
  'amount', 100,
  'type', 'transfer',
  'category', 'Transferencia',
  'description', 'Normal',
  'date', '2026-05-10T15:00:00Z',
  'context', 'personal'));
select is(public.fz_test_acc(public.fz_tid('a2')), 950::numeric, 'a normal transfer debits the source');
select is(public.fz_test_acc(public.fz_tid('a3')), 800::numeric, 'a normal transfer credits the destination');
select is(public.fz_test_debt(public.fz_tid('a2')), 250::numeric, 'a normal transfer is not card debt');

select public.fz_delete_transaction((select (v ->> 'id')::uuid from fz_res where k = 'same'));
select is(public.fz_test_acc(public.fz_tid('a2')), 900::numeric, 'deleting an advance removes only the deposit');
select is(public.fz_test_debt(public.fz_tid('a2')), 200::numeric, 'deleting an advance removes its debt');

select public.fz_update_transaction(
  (select (v ->> 'id')::uuid from fz_res where k = 'adv'),
  jsonb_build_object(
    'account_id', public.fz_tid('a2'),
    'destination_account_id', public.fz_tid('a3'),
    'vault_card_id', public.fz_tid('e1'),
    'amount', 80,
    'type', 'transfer',
    'category', 'Transferencia',
    'description', 'Avance',
    'date', '2026-05-10T15:00:00Z',
    'context', 'personal'));
select is(public.fz_test_acc(public.fz_tid('a3')), 680::numeric, 'changing the advance amount only moves the destination');
select is(public.fz_test_acc(public.fz_tid('a2')), 900::numeric, 'changing the advance does not touch the card account');
select is(public.fz_test_debt(public.fz_tid('a2')), 80::numeric, 'the debt follows the new advance amount');

-- Recurring bill on the card: the bank balance stays, the debt grows.
insert into fz_res select 'rp', public.fz_create_recurring_payment(jsonb_build_object(
  'account_id', public.fz_tid('a2'),
  'vault_card_id', public.fz_tid('e1'),
  'amount', 30,
  'category', 'subs',
  'description', 'Netflix tarjeta',
  'frequency', 'monthly',
  'context', 'personal',
  'start_date', to_char((now() at time zone 'America/Bogota')::date, 'YYYY-MM-DD'),
  'is_active', true));
insert into fz_res select 'run', to_jsonb(public.fz_execute_recurring_payment((select (v ->> 'id')::uuid from fz_res where k = 'rp')));
select is(public.fz_test_acc(public.fz_tid('a2')), 900::numeric, 'a card recurring payment does not debit the bank');
select is(public.fz_test_debt(public.fz_tid('a2')), 110::numeric, 'a card recurring payment becomes debt');
select is(public.fz_test_card_tx((select (v #>> '{}')::uuid from fz_res where k = 'run')),
  'true/' || public.fz_tid('e1')::text, 'the generated expense is paid with that card');

select throws_ok(
  $$ select public.fz_create_transaction(jsonb_build_object(
       'account_id', public.fz_tid('a2'),
       'destination_account_id', public.fz_tid('a2'),
       'amount', 10, 'type', 'transfer', 'category', 'Transferencia',
       'description', 'Misma', 'date', '2026-05-10T15:00:00Z', 'context', 'personal')) $$,
  'FZ400', null, 'a normal transfer still cannot use the same account twice');
select throws_ok(
  $$ select public.fz_create_transaction(jsonb_build_object(
       'account_id', public.fz_tid('a2'),
       'destination_account_id', public.fz_tid('a3'),
       'vault_card_id', public.fz_tid('e3'),
       'amount', 10, 'type', 'transfer', 'category', 'Transferencia',
       'description', 'Ajena', 'date', '2026-05-10T15:00:00Z', 'context', 'personal')) $$,
  'FZ403', null, 'another user''s card cannot fund an advance');
select throws_ok(
  $$ select public.fz_create_transaction(jsonb_build_object(
       'account_id', public.fz_tid('a2'),
       'destination_account_id', public.fz_tid('a3'),
       'vault_card_id', public.fz_tid('e2'),
       'amount', 10, 'type', 'transfer', 'category', 'Transferencia',
       'description', 'Debito', 'date', '2026-05-10T15:00:00Z', 'context', 'personal')) $$,
  'FZ403', null, 'a debit card cannot fund an advance');

select * from finish();
rollback;
