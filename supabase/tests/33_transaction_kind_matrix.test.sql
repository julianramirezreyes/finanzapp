-- pgTAP: kind matrix for movements, exactly as the Flutter form sends them. For each kind (normal expense, income,
-- transfer, card purchase, card payment, "No afectar saldo", household expense, household card purchase) the
-- balance effect and the derived card debt are asserted through the REAL functions for create, update and delete.
-- Also pins: (a) the edit payload the form sends for a canonical card payment is accepted and moves cash and debt
-- once; (b) a plain 'GastoGeneral' expense (what the old form fell back to) lowers cash but NOT the debt; (c) the
-- server ignores the client's exclude_from_balance / paid_with_credit_card on update (INV-2), so the form locks them.
begin;
select plan(56);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000033' || s)::uuid $$;
create function public.fz_test_bal(p_id uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select balance from public.finanzapp_accounts where id = p_id $$;
-- Card debt exactly as the app shows it (fz_vault_debt_summary), 0 when the card has no row.
create function public.fz_test_debt() returns numeric
language sql stable security definer set search_path = '' as
$$ select coalesce((public.fz_vault_debt_summary(public.fz_tid('a4')) -> 0 ->> 'total_debt')::numeric, 0) $$;
-- The payload the form sends (create): base expense on A cash, overridable.
create function public.fz_tp(o jsonb default '{}') returns jsonb language sql immutable as
$$ select (jsonb_build_object('account_id', public.fz_tid('a2'), 'amount', 1000, 'type', 'expense',
  'category', 'General', 'description', 'm', 'date', '2026-11-10T15:00:00Z', 'context', 'personal') || o) $$;
-- The payload the form sends on edit: Transaction.toJson minus id/user_id, including the nulls.
create function public.fz_te(o jsonb default '{}') returns jsonb language sql immutable as
$$ select (jsonb_build_object('account_id', public.fz_tid('a2'), 'amount', 1000, 'type', 'expense',
  'category', 'General', 'description', 'm', 'date', '2026-11-10T15:00:00Z', 'context', 'personal',
  'household_id', null, 'budget_id', null, 'destination_account_id', null, 'pocket_id', null,
  'exclude_from_balance', false, 'paid_with_credit_card', false, 'vault_card_id', null, 'installments', 1,
  'credit_card_account_id', null) || o) $$;
grant execute on function public.fz_tid(text), public.fz_test_bal(uuid), public.fz_test_debt(),
  public.fz_tp(jsonb), public.fz_te(jsonb) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-mx-a@example.test', 'Mx A'),
  (public.fz_tid('b1'), 'fz-mx-b@example.test', 'Mx B');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A cash', 'cash', 1000000, 1),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A savings', 'savings', 500000, 2),
  (public.fz_tid('a4'), public.fz_tid('a1'), 'A credit', 'credit', 0, 3);
insert into public.finanzapp_account_vault (id, account_id, title, data, is_card, deleted_at) values
  (public.fz_tid('e1'), public.fz_tid('a4'), 'A card', '{"card_type":"credit"}', true, null);
insert into public.finanzapp_budgets (id, user_id, category, amount, period) values
  (public.fz_tid('ba'), public.fz_tid('a1'), 'A budget', 500, 'monthly');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

-- 1. Normal expense: create, update (amount, then account), delete.
insert into fz_res select 'x', public.fz_create_transaction(public.fz_tp());
select is(public.fz_test_bal(public.fz_tid('a2')), 999000::numeric, 'expense create: cash 1,000,000 -> 999,000');
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te('{"amount":1500}')) $$, (select v ->> 'id' from fz_res where k = 'x')),
  'expense update (form payload) is accepted');
select is(public.fz_test_bal(public.fz_tid('a2')), 998500::numeric, 'expense update: amount 1,500 -> cash 998,500');
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te(jsonb_build_object('amount',1500,'account_id',public.fz_tid('a3')))) $$, (select v ->> 'id' from fz_res where k = 'x')),
  'expense update moving to another account is accepted');
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'expense account change: old account restored');
select is(public.fz_test_bal(public.fz_tid('a3')), 498500::numeric, 'expense account change: new account charged');
select lives_ok(format($$ select public.fz_delete_transaction(%L::uuid) $$, (select v ->> 'id' from fz_res where k = 'x')), 'expense delete');
select is(public.fz_test_bal(public.fz_tid('a3')), 500000::numeric, 'expense delete: balance restored');
select is(public.fz_test_debt(), 0::numeric, 'expense never touches card debt');

-- 2. Income.
insert into fz_res select 'i', public.fz_create_transaction(public.fz_tp('{"type":"income","amount":2000,"category":"Salario"}'));
select is(public.fz_test_bal(public.fz_tid('a2')), 1002000::numeric, 'income create: cash +2,000');
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te('{"type":"income","amount":3000,"category":"Salario"}')) $$, (select v ->> 'id' from fz_res where k = 'i')), 'income update');
select is(public.fz_test_bal(public.fz_tid('a2')), 1003000::numeric, 'income update: 3,000 total');
select lives_ok(format($$ select public.fz_delete_transaction(%L::uuid) $$, (select v ->> 'id' from fz_res where k = 'i')), 'income delete');
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'income delete: balance restored');

-- 3. Transfer a2 -> a3.
insert into fz_res select 't', public.fz_create_transaction(public.fz_tp(jsonb_build_object('type','transfer','amount',10000,
  'category','Transferencia','destination_account_id',public.fz_tid('a3'))));
select is(public.fz_test_bal(public.fz_tid('a2')), 990000::numeric, 'transfer create: source -10,000');
select is(public.fz_test_bal(public.fz_tid('a3')), 510000::numeric, 'transfer create: destination +10,000');
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te(jsonb_build_object('type','transfer','amount',4000,
  'category','Transferencia','destination_account_id',public.fz_tid('a3')))) $$, (select v ->> 'id' from fz_res where k = 't')), 'transfer update');
select is(public.fz_test_bal(public.fz_tid('a2')) || '/' || public.fz_test_bal(public.fz_tid('a3')), '996000.00/504000.00', 'transfer update: both sides re-balanced');
select lives_ok(format($$ select public.fz_delete_transaction(%L::uuid) $$, (select v ->> 'id' from fz_res where k = 't')), 'transfer delete');
select is(public.fz_test_bal(public.fz_tid('a2')) || '/' || public.fz_test_bal(public.fz_tid('a3')), '1000000.00/500000.00', 'transfer delete: both sides restored');

-- 4. Card purchase (vault card): cash untouched, debt up; update and delete move only the debt.
insert into fz_res select 'c', public.fz_create_transaction(public.fz_tp(jsonb_build_object('amount',50000,'category','Compras',
  'paid_with_credit_card',true,'exclude_from_balance',true,'vault_card_id',public.fz_tid('e1'),'installments',3)));
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'card purchase create: cash untouched');
select is(public.fz_test_debt(), 50000::numeric, 'card purchase create: debt 50,000');
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te(jsonb_build_object('amount',60000,'category','Compras',
  'paid_with_credit_card',true,'exclude_from_balance',true,'vault_card_id',public.fz_tid('e1'),'installments',3))) $$, (select v ->> 'id' from fz_res where k = 'c')), 'card purchase update');
select is(public.fz_test_debt(), 60000::numeric, 'card purchase update: debt 60,000');
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'card purchase update: cash untouched');
-- INV-2: the client cannot flip the flags on update (the form locks those switches).
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te(jsonb_build_object('amount',60000,'category','Compras',
  'paid_with_credit_card',false,'exclude_from_balance',false,'vault_card_id',public.fz_tid('e1')))) $$, (select v ->> 'id' from fz_res where k = 'c')),
  'card purchase update with flipped flags is accepted but flags are ignored');
select is(public.fz_test_debt() || '/' || public.fz_test_bal(public.fz_tid('a2')), '60000.00/1000000.00', 'flags stayed: still a card purchase, cash untouched');

-- 5. Card payment: the canonical RPC (dialog AND form toggle use it).
insert into fz_res select 'p', public.fz_pay_credit_card(jsonb_build_object('vault_card_id',public.fz_tid('e1'),'amount',20000,
  'account_id',public.fz_tid('a2'),'date','2026-11-11T15:00:00Z','description','Pago Tarjeta de Crédito'));
select is(public.fz_test_bal(public.fz_tid('a2')), 980000::numeric, 'payment create: cash -20,000');
select is(public.fz_test_debt(), 40000::numeric, 'payment create: debt 60,000 -> 40,000');
-- The exact payload the form sends when editing that payment (budget null, flags false, card kept).
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te(jsonb_build_object('amount',25000,'category','Pago Tarjeta',
  'description','editado','date','2026-11-12T15:00:00Z','vault_card_id',public.fz_tid('e1')))) $$, (select v ->> 'id' from fz_res where k = 'p')),
  'payment update with the form payload is accepted');
select is(public.fz_test_bal(public.fz_tid('a2')), 975000::numeric, 'payment update: cash re-balanced once (975,000)');
select is(public.fz_test_debt(), 35000::numeric, 'payment update: debt 35,000');
-- The form always sends a null budget for a payment; a budget is refused by the server.
select throws_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te(jsonb_build_object('amount',25000,'category','Pago Tarjeta',
  'vault_card_id',public.fz_tid('e1'),'budget_id',public.fz_tid('ba')))) $$, (select v ->> 'id' from fz_res where k = 'p')),
  'FZ400', 'Un pago de tarjeta no puede tener presupuesto', 'a payment cannot carry a budget (the form never sends one)');
-- Changing type/category/card on the payload cannot turn the payment into something else.
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te(jsonb_build_object('type','income','amount',25000,'category','Otra',
  'vault_card_id',null))) $$, (select v ->> 'id' from fz_res where k = 'p')), 'payment update with a forged type/category/card is accepted');
select is((select (v ->> 'category') || '/' || (v ->> 'type') from (select public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'p'), public.fz_te('{"amount":25000}')) as v) x),
  'Pago Tarjeta/expense', 'the payment keeps its category and type');
select is(public.fz_test_debt(), 35000::numeric, 'payment identity intact: debt still 35,000');
select lives_ok(format($$ select public.fz_delete_transaction(%L::uuid) $$, (select v ->> 'id' from fz_res where k = 'p')), 'payment delete');
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'payment delete: cash restored');
select is(public.fz_test_debt(), 60000::numeric, 'payment delete: debt back to 60,000');

-- 6. The old form fallback: a plain GastoGeneral expense lowers cash but does NOT reduce the card debt.
insert into fz_res select 'g', public.fz_create_transaction(public.fz_tp(jsonb_build_object('amount',20000,'category','GastoGeneral','description','Pago de deuda tarjeta')));
select is(public.fz_test_bal(public.fz_tid('a2')) || '/' || public.fz_test_debt(), '980000.00/60000.00',
  'a plain expense is NOT a card payment: cash drops, debt does not (why the form must never fall back)');
select lives_ok(format($$ select public.fz_delete_transaction(%L::uuid) $$, (select v ->> 'id' from fz_res where k = 'g')), 'cleanup plain expense');

-- 7. "No afectar saldo": recorded, no cash effect; flag survives an update that sends false.
insert into fz_res select 'n', public.fz_create_transaction(public.fz_tp('{"amount":7000,"exclude_from_balance":true}'));
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'exclude create: cash untouched');
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te('{"amount":9000,"exclude_from_balance":false}')) $$, (select v ->> 'id' from fz_res where k = 'n')), 'exclude update');
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'exclude update: still excluded (client flag ignored), cash untouched');
select lives_ok(format($$ select public.fz_delete_transaction(%L::uuid) $$, (select v ->> 'id' from fz_res where k = 'n')), 'exclude delete');
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'exclude delete: cash untouched');

-- 8. Household expense: hits cash like a personal one, carries the household.
insert into fz_res select 'h', public.fz_create_transaction(public.fz_tp(jsonb_build_object('amount',3000,'context','household','household_id',public.fz_tid('f1'))));
select is(public.fz_test_bal(public.fz_tid('a2')), 997000::numeric, 'household expense create: cash -3,000');
select is((select v ->> 'context' from fz_res where k = 'h'), 'household', 'household expense keeps context household');
select lives_ok(format($$ select public.fz_update_transaction(%L::uuid, public.fz_te(jsonb_build_object('amount',5000,'context','household','household_id',public.fz_tid('f1')))) $$, (select v ->> 'id' from fz_res where k = 'h')), 'household expense update');
select is(public.fz_test_bal(public.fz_tid('a2')), 995000::numeric, 'household expense update: cash -5,000');
select lives_ok(format($$ select public.fz_delete_transaction(%L::uuid) $$, (select v ->> 'id' from fz_res where k = 'h')), 'household expense delete');
select is(public.fz_test_bal(public.fz_tid('a2')), 1000000::numeric, 'household expense delete: cash restored');

-- 9. Household + card purchase (item 5: the form no longer locks the context): works end to end, debt counts.
insert into fz_res select 'hc', public.fz_create_transaction(public.fz_tp(jsonb_build_object('amount',30000,'context','household',
  'household_id',public.fz_tid('f1'),'paid_with_credit_card',true,'exclude_from_balance',true,'vault_card_id',public.fz_tid('e1'),'installments',1)));
select is((select (v ->> 'context') || '/' || (v ->> 'paid_with_credit_card') from fz_res where k = 'hc'), 'household/true', 'household card purchase keeps context and card flag');
select is(public.fz_test_bal(public.fz_tid('a2')) || '/' || public.fz_test_debt(), '1000000.00/90000.00', 'household card purchase: cash untouched, debt +30,000');
select lives_ok(format($$ select public.fz_delete_transaction(%L::uuid) $$, (select v ->> 'id' from fz_res where k = 'hc')), 'household card purchase delete');
select is(public.fz_test_debt(), 60000::numeric, 'household card purchase delete: debt back to 60,000');

select * from finish();
rollback;
