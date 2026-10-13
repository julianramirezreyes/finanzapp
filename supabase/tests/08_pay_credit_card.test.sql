-- pgTAP: fz_pay_credit_card (C3.a part 2; spec RPC-6, RPC-13, SDA-6, RLS-2, RLS-5). Ports finanzapp-backend
-- transaction_service.go PayCreditCard. A payment is ONE expense row (category 'Pago Tarjeta', keyed to the vault
-- card, not a card purchase): the balance trigger lowers the source account and the derived debt
-- (charges - payments) drops, each exactly once. Covers the spec numbers (debt 500k, pay 200k -> debt 300k, source
-- 1M -> 800k), Go validation/ownership parity, overpayment parity, spoofed user_id, cross-user isolation,
-- integration with update/delete, anon denial and the SECURITY DEFINER catalog discipline.
begin;
select plan(56);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000008' || s)::uuid $$;

-- Derived card debt exactly as Go computes it (vault_service.go): charges - payments, unclamped.
create function public.fz_test_debt(p_card uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select coalesce((select sum(amount) from public.finanzapp_transactions
                     where vault_card_id = p_card and type = 'expense' and paid_with_credit_card = true), 0)
        - coalesce((select sum(amount) from public.finanzapp_transactions
                     where vault_card_id = p_card and type = 'expense' and category = 'Pago Tarjeta'
                       and paid_with_credit_card = false), 0) $$;
create function public.fz_test_acc(p_id uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select balance from public.finanzapp_accounts where id = p_id $$;
create function public.fz_test_cnt(p_card uuid) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_transactions where vault_card_id = p_card $$;
grant execute on function public.fz_tid(text), public.fz_test_debt(uuid), public.fz_test_acc(uuid), public.fz_test_cnt(uuid)
  to authenticated;

-- Fixtures: A pays with source 1M (a2) and a 20M account (a3); the card lives on A credit account (a4).
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-pay-a@example.test', 'Pay A'),
  (public.fz_tid('b1'), 'fz-pay-b@example.test', 'Pay B');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A source', 'cash', 1000000, 1),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A big', 'cash', 20000000, 2),
  (public.fz_tid('a4'), public.fz_tid('a1'), 'A credit', 'credit', 0, 3),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B cash', 'cash', 5000, 1);
insert into public.finanzapp_account_vault (id, account_id, title, data, is_card, deleted_at) values
  (public.fz_tid('e1'), public.fz_tid('a4'), 'A card', '{"card_type":"credit"}', true, null),
  (public.fz_tid('e2'), public.fz_tid('a4'), 'A archived card', '{"card_type":"credit"}', true, now()),
  (public.fz_tid('e3'), public.fz_tid('b2'), 'B card', '{"card_type":"credit"}', true, null);

-- Catalog (superuser).
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'fz_pay_credit_card'
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  1, 'fz_pay_credit_card is SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname = 'fz_pay_credit_card' and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'fz_pay_credit_card has no PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'fz_pay_credit_card'
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'fz_pay_credit_card takes no caller identity parameter');

-- A builds a card debt of 500,000 with a card purchase (does not move cash).
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

select lives_ok(format($$ select public.fz_create_transaction(jsonb_build_object('account_id','%s','amount',500000,'type','expense',
  'category','Compras','description','tv','date','2026-05-10T15:00:00Z','context','personal','paid_with_credit_card',true,
  'vault_card_id','%s','installments',12)) $$, public.fz_tid('a2'), public.fz_tid('e1')),
  'A charges 500,000 to the card');
select is(public.fz_test_debt(public.fz_tid('e1')), 500000::numeric, 'card debt is 500,000');
select is(public.fz_test_acc(public.fz_tid('a2')), 1000000::numeric, 'the card charge did not touch the source account (1,000,000)');

-- Spec RPC-6 partial payment.
insert into fz_res select 'pay1', public.fz_pay_credit_card(jsonb_build_object(
  'vault_card_id', public.fz_tid('e1'), 'amount', 200000, 'account_id', public.fz_tid('a2'),
  'date', '2026-05-11T15:00:00Z', 'description', 'Pago Tarjeta de Crédito'));
select is(public.fz_test_debt(public.fz_tid('e1')), 300000::numeric, 'pay 200,000: debt becomes 300,000');
select is(public.fz_test_acc(public.fz_tid('a2')), 800000::numeric, 'pay 200,000: source account becomes 800,000');
select is(public.fz_test_cnt(public.fz_tid('e1')), 2, 'one charge + exactly one payment row (no twin row)');
select is((select v ->> 'type' || '/' || (v ->> 'category') || '/' || (v ->> 'context') from fz_res where k = 'pay1'),
  'expense/Pago Tarjeta/personal', 'the payment is a personal expense categorised Pago Tarjeta');
select is((select v ->> 'paid_with_credit_card' || '/' || (v ->> 'exclude_from_balance') || '/' || (v ->> 'is_internal_transfer')
             from fz_res where k = 'pay1'), 'false/false/false', 'the payment is not a card purchase and not excluded');
select is((select v ->> 'vault_card_id' || '/' || (v ->> 'account_id') from fz_res where k = 'pay1'),
  public.fz_tid('e1')::text || '/' || public.fz_tid('a2')::text, 'the payment is keyed to the card and the paying account');
select is((select v ->> 'description' from fz_res where k = 'pay1'), 'Pago Tarjeta de Crédito', 'the description is kept');
select is((select v ->> 'credit_card_account_id' from fz_res where k = 'pay1'), null, 'the deprecated credit_card_account_id is never written');
select is((select v ->> 'installments' from fz_res where k = 'pay1'), '1', 'installments default to 1');

-- Empty or missing description defaults to "Pago Tarjeta" (Go).
select is(public.fz_pay_credit_card(jsonb_build_object('vault_card_id', public.fz_tid('e1'), 'amount', 100000,
  'account_id', public.fz_tid('a2'), 'date', '2026-05-12T15:00:00Z')) ->> 'description',
  'Pago Tarjeta', 'a missing description defaults to Pago Tarjeta');
select is(public.fz_pay_credit_card(jsonb_build_object('vault_card_id', public.fz_tid('e1'), 'amount', 100000,
  'account_id', public.fz_tid('a2'), 'date', '2026-05-12T15:00:00Z', 'description', '')) ->> 'description',
  'Pago Tarjeta', 'an empty description defaults to Pago Tarjeta');
select is(public.fz_test_debt(public.fz_tid('e1')), 100000::numeric, 'debt is 100,000 after 200k + 100k + 100k');
select is(public.fz_test_acc(public.fz_tid('a2')), 600000::numeric, 'source account is 600,000');

-- Go parity: no overpayment guard and no source-balance guard (debt goes negative, cash goes down).
select lives_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',150000,'account_id','%s','date','2026-05-13T15:00:00Z')) $$,
                       public.fz_tid('e1'), public.fz_tid('a2')), 'paying more than the debt is accepted (Go parity)');
select is(public.fz_test_debt(public.fz_tid('e1')), -50000::numeric, 'the raw derived debt is -50,000 (readers clamp at 0)');
select is(public.fz_test_acc(public.fz_tid('a2')), 450000::numeric, 'source account is 450,000');

-- Amount bounds (Go: > 0 and <= 10,000,000).
select lives_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',10000000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                       public.fz_tid('e1'), public.fz_tid('a3')), 'exactly 10,000,000 is accepted');
select is(public.fz_test_acc(public.fz_tid('a3')), 10000000::numeric, 'the 20M account paid 10M');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',10000000.01,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('a3')), 'FZ400', null, 'above 10,000,000 raises FZ400');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',0,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('a3')), 'FZ400', null, 'amount 0 raises FZ400');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',-1,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('a3')), 'FZ400', null, 'a negative amount raises FZ400');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('a3')), 'FZ400', null, 'a missing amount raises FZ400');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount','abc','account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('a3')), 'FZ400', null, 'a non numeric amount raises FZ400');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('a3')), 'FZ400', null, 'a missing vault_card_id raises FZ400 (ErrPayCreditCardMissingVaultCard)');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s')) $$,
                        public.fz_tid('e1'), public.fz_tid('a3')), 'FZ400', null, 'a missing date raises FZ400');
select throws_ok($$ select public.fz_pay_credit_card('[]'::jsonb) $$, 'FZ400', null, 'a non object payload raises FZ400');
select throws_ok($$ select public.fz_pay_credit_card(null) $$, 'FZ400', null, 'a null payload raises FZ400');
select is(public.fz_test_acc(public.fz_tid('a3')), 10000000::numeric, 'rejected payments did not move the 20M account');

-- Ownership (Go ErrPayCreditCardForbidden -> 403): paying account and card must both belong to the caller.
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('b2')), 'FZ403', null, 'paying from a foreign account raises FZ403');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e3'), public.fz_tid('a3')), 'FZ403', null, 'paying a foreign card raises FZ403');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e2'), public.fz_tid('a3')), 'FZ403', null, 'paying an archived card raises FZ403');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('99'), public.fz_tid('a3')), 'FZ403', null, 'paying a missing card raises FZ403');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('99')), 'FZ403', null, 'paying from a missing account raises FZ403');

-- Spoofed user_id is never read: the payment is booked on the caller account and B is untouched.
select lives_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z','user_id','%s')) $$,
                       public.fz_tid('e1'), public.fz_tid('a3'), public.fz_tid('b1')), 'a spoofed user_id in the payload is ignored');
select is(public.fz_test_acc(public.fz_tid('a3')), 9999000::numeric, 'the spoofed payload was charged to the caller account');
select is(public.fz_test_acc(public.fz_tid('b2')), 5000::numeric, 'B balance is untouched');
select is(public.fz_test_cnt(public.fz_tid('e3')), 0, 'no row references B card');

-- Visibility: the payment is a normal transaction of A; B cannot read it.
select ok((select count(*) from public.finanzapp_transactions where id = (select (v ->> 'id')::uuid from fz_res where k = 'pay1')) = 1,
  'A can read the payment through the SELECT policy');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
select is((select count(*)::int from public.finanzapp_transactions where vault_card_id = public.fz_tid('e1')), 0,
  'B cannot read A card transactions');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('a2')), 'FZ403', null, 'B cannot pay A card from A account');
select throws_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',1000,'account_id','%s','date','2026-05-14T15:00:00Z')) $$,
                        public.fz_tid('e1'), public.fz_tid('b2')), 'FZ403', null, 'B cannot pay A card even from B own account');
select is(public.fz_test_acc(public.fz_tid('b2')), 5000::numeric, 'B balance is still untouched');

-- Integration with update/delete: a real canonical payment keeps its identity and reverts cleanly.
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
select is(public.fz_update_transaction((select (v ->> 'id')::uuid from fz_res where k = 'pay1'), jsonb_build_object(
  'account_id', public.fz_tid('a2'), 'amount', 150000, 'type', 'income', 'category', 'Otro', 'description', 'edit',
  'date', '2026-05-11T15:00:00Z', 'context', 'personal', 'vault_card_id', null)) ->> 'category',
  'Pago Tarjeta', 'editing a real payment keeps category Pago Tarjeta');
select is(public.fz_test_acc(public.fz_tid('a2')), 500000::numeric, 'editing 200,000 -> 150,000 returns 50,000 to the source (450,000 + 50,000)');
select is(public.fz_test_debt(public.fz_tid('e1')), -10001000::numeric,
  'and the debt follows: -10,051,000 (after the 10M and 1,000 payments) + 50,000');
select lives_ok(format($$ select public.fz_delete_transaction('%s') $$, (select v ->> 'id' from fz_res where k = 'pay1')),
  'deleting the payment works');
select is(public.fz_test_acc(public.fz_tid('a2')), 650000::numeric, 'deleting the payment restores its 150,000 to the source');
select is(public.fz_test_debt(public.fz_tid('e1')), -9851000::numeric, 'deleting the payment raises the debt again (+150,000)');

-- No session identity and anon.
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok($$ select public.fz_pay_credit_card('{}'::jsonb) $$, 'FZ401', null, 'without auth.uid() the call raises FZ401');
reset role;
set local role anon;
select throws_ok($$ select public.fz_pay_credit_card('{}'::jsonb) $$, '42501', null, 'anon cannot call fz_pay_credit_card');
reset role;

select * from finish();
rollback;
