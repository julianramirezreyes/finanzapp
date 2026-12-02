-- pgTAP: migration 059 relaxes the table constraint check_transfer_self so a credit card
-- cash advance (transfer with vault_card_id and no pocket) can land on the account that
-- owns the card. Every other same-account transfer stays rejected (SQLSTATE 23514).
begin;
select plan(10);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000034' || s)::uuid $$;
create function public.fz_test_acc(p_id uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select balance from public.finanzapp_accounts where id = p_id $$;
create function public.fz_test_debt(p_account uuid) returns numeric
language sql stable security definer set search_path = '' as
$$ select coalesce((public.fz_vault_debt_summary(p_account) -> 0 ->> 'total_debt')::numeric, 0) $$;
grant execute on function public.fz_tid(text), public.fz_test_acc(uuid), public.fz_test_debt(uuid) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-same-a@example.test', 'Same A');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A bank', 'cash', 1000, 1),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A other', 'cash', 500, 2);
insert into public.finanzapp_account_vault (id, account_id, title, data, is_card, deleted_at) values
  (public.fz_tid('e1'), public.fz_tid('a2'), 'A visa', '{"card_type":"credit"}', true, null);
insert into public.finanzapp_pockets (id, account_id, name, balance) values
  (public.fz_tid('f1'), public.fz_tid('a2'), 'P1', 0);

-- Catalog: the constraint carries the card-advance escape hatch.
select ok(
  (select pg_get_constraintdef(oid) from pg_constraint
    where conname = 'check_transfer_self'
      and conrelid = 'public.finanzapp_transactions'::regclass) like '%vault_card_id IS NOT NULL%pocket_id IS NULL%',
  'check_transfer_self allows same account only for a card advance');

-- Table level (as the owner, bypassing the functions): the constraint itself decides.
select lives_ok($$ insert into public.finanzapp_transactions
  (account_id, destination_account_id, vault_card_id, amount, type, category, date, context)
  values (public.fz_tid('a2'), public.fz_tid('a2'), public.fz_tid('e1'), 10, 'transfer', 'Transferencia', now(), 'personal') $$,
  'same account with a card and no pocket is accepted');
select throws_ok($$ insert into public.finanzapp_transactions
  (account_id, destination_account_id, amount, type, category, date, context)
  values (public.fz_tid('a2'), public.fz_tid('a2'), 10, 'transfer', 'Transferencia', now(), 'personal') $$,
  '23514', null, 'same account without a card is still rejected');
select throws_ok($$ insert into public.finanzapp_transactions
  (account_id, destination_account_id, vault_card_id, pocket_id, amount, type, category, date, context)
  values (public.fz_tid('a2'), public.fz_tid('a2'), public.fz_tid('e1'), public.fz_tid('f1'), 10, 'transfer', 'Transferencia', now(), 'personal') $$,
  '23514', null, 'same account with a card and a pocket is still rejected');
select throws_ok($$ insert into public.finanzapp_transactions
  (account_id, destination_account_id, pocket_id, amount, type, category, date, context)
  values (public.fz_tid('a2'), public.fz_tid('a2'), public.fz_tid('f1'), 10, 'transfer', 'Transferencia', now(), 'personal') $$,
  '23514', null, 'same account with only a pocket is still rejected');
select lives_ok($$ insert into public.finanzapp_transactions
  (account_id, destination_account_id, amount, type, category, date, context)
  values (public.fz_tid('a2'), public.fz_tid('a3'), 10, 'transfer', 'Transferencia', now(), 'personal') $$,
  'a transfer between different accounts is unaffected');
select lives_ok($$ insert into public.finanzapp_transactions
  (account_id, destination_account_id, amount, type, category, date, context)
  values (public.fz_tid('a2'), null, 10, 'expense', 'General', now(), 'personal') $$,
  'a NULL destination is unaffected');

-- Through the real function, as the user: the advance into its own bank credits it once and adds debt.
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;

create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res values ('before', to_jsonb(public.fz_test_acc(public.fz_tid('a2'))));
insert into fz_res select 'adv', public.fz_create_transaction(jsonb_build_object(
  'account_id', public.fz_tid('a2'),
  'destination_account_id', public.fz_tid('a2'),
  'vault_card_id', public.fz_tid('e1'),
  'amount', 300,
  'type', 'transfer',
  'category', 'Transferencia',
  'description', 'Avance mismo banco',
  'date', '2026-05-10T15:00:00Z',
  'context', 'personal'));
select is(public.fz_test_acc(public.fz_tid('a2')) - (select (v #>> '{}')::numeric from fz_res where k = 'before'),
  300::numeric, 'the same-account advance credits the bank once and does not debit the card');
select is(public.fz_test_debt(public.fz_tid('a2')), 310::numeric,
  'the advance is card debt (10 more comes from the direct card row above)');

select throws_ok(
  $$ select public.fz_create_transaction(jsonb_build_object(
       'account_id', public.fz_tid('a2'),
       'destination_account_id', public.fz_tid('a2'),
       'amount', 10, 'type', 'transfer', 'category', 'Transferencia',
       'description', 'Misma', 'date', '2026-05-10T15:00:00Z', 'context', 'personal')) $$,
  'FZ400', null, 'the function still rejects a plain same-account transfer');

select * from finish();
rollback;
