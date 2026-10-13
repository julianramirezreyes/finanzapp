-- pgTAP: vault policies, grants and RPCs (C5.a part 1; spec RLS-2, RLS-5, RPC-7, RPC-13, SDA-7; design D5/D6).
-- Ports finanzapp-backend vault_service.go: create / update / delete (409 when the card has movements) / archive /
-- settle (forgiveness row, idempotent) / debt summary. Covers owner-only reads, no direct client writes, IDOR on every
-- operation, the deleted_at ownership fix (an archived card can no longer be deleted by id), double settle,
-- debt numbers consistent with fz_pay_credit_card (debt 500k, pay 200k -> 300k), the Bogota month boundary of the debt
-- summary, anon denial and the SECURITY DEFINER catalog discipline.
begin;
select plan(162);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000013' || s)::uuid $$;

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
create function public.fz_test_vault_exists(p_id uuid) returns boolean
language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.finanzapp_account_vault where id = p_id) $$;
create function public.fz_test_vault_archived(p_id uuid) returns boolean
language sql stable security definer set search_path = '' as
$$ select (select deleted_at is not null from public.finanzapp_account_vault where id = p_id) $$;
create function public.fz_test_vault_title(p_id uuid) returns text
language sql stable security definer set search_path = '' as
$$ select title from public.finanzapp_account_vault where id = p_id $$;
grant execute on function public.fz_tid(text), public.fz_test_debt(uuid), public.fz_test_acc(uuid),
  public.fz_test_cnt(uuid), public.fz_test_vault_exists(uuid), public.fz_test_vault_archived(uuid),
  public.fz_test_vault_title(uuid) to authenticated;

-- Fixtures. A owns a2 (cash 1M), a3 (credit); B owns b2.
insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-vault-a@example.test', 'Vault A'),
  (public.fz_tid('b1'), 'fz-vault-b@example.test', 'Vault B');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A cash', 'cash', 1000000, 1),
  (public.fz_tid('a3'), public.fz_tid('a1'), 'A credit', 'credit', 0, 2),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B credit', 'credit', 0, 1);
insert into public.finanzapp_account_vault (id, account_id, title, data, is_card, created_at, updated_at, deleted_at) values
  (public.fz_tid('e1'), public.fz_tid('a3'), 'Visa A',
     '{"card_type":"credit","cutoff_days":[5,20],"installments":12,"holder":"A"}', true, '2026-01-05', '2026-01-05', null),
  (public.fz_tid('e2'), public.fz_tid('a3'), 'No movements', '{"card_type":"credit"}', true, '2026-01-04', '2026-01-04', null),
  (public.fz_tid('e3'), public.fz_tid('a3'), 'Debit', '{"card_type":"debit"}', true, '2026-01-03', '2026-01-03', null),
  (public.fz_tid('e4'), public.fz_tid('a3'), 'Archived', '{"card_type":"credit"}', true, '2026-01-02', '2026-01-02', '2026-02-01'),
  (public.fz_tid('e5'), public.fz_tid('b2'), 'B card', '{"card_type":"credit"}', true, '2026-01-05', '2026-01-05', null),
  (public.fz_tid('e6'), public.fz_tid('a3'), 'Passport', '{"number":"X123"}', false, '2026-01-01', '2026-01-01', null),
  (public.fz_tid('e7'), public.fz_tid('a3'), 'Month card', '{"card_type":"credit"}', true, '2026-01-06', '2026-01-06', null),
  (public.fz_tid('e8'), public.fz_tid('a3'), 'Overpaid', '{"card_type":"credit","installments":3.9,"cutoff_days":[15.7,"x",31]}', true, '2026-01-07', '2026-01-07', null);

-- Month-boundary movements (superuser, excluded from balances so only the derived debt is exercised).
-- e7: charge 100 at the first instant of the Bogota month (counts), charge 40 one second before (old), payment 30
-- inside the month, payment 10 the day before. total = 140 - 40 = 100, month = 100 - 30 = 70.
-- e8: charge 10 old, payment 50 this month. Both totals clamp at 0.
insert into public.finanzapp_transactions
  (account_id, amount, type, category, description, date, context, vault_card_id, paid_with_credit_card, exclude_from_balance) values
  (public.fz_tid('a3'), 100, 'expense', 'Compras', 'c1', public.fz_bogota_month_start(now()), 'personal', public.fz_tid('e7'), true, true),
  (public.fz_tid('a3'), 40, 'expense', 'Compras', 'c2', public.fz_bogota_month_start(now()) - interval '1 second', 'personal', public.fz_tid('e7'), true, true),
  (public.fz_tid('a3'), 30, 'expense', 'Pago Tarjeta', 'p1', public.fz_bogota_month_start(now()) + interval '1 hour', 'personal', public.fz_tid('e7'), false, true),
  (public.fz_tid('a3'), 10, 'expense', 'Pago Tarjeta', 'p2', public.fz_bogota_month_start(now()) - interval '1 day', 'personal', public.fz_tid('e7'), false, true),
  (public.fz_tid('a3'), 10, 'expense', 'Compras', 'c3', public.fz_bogota_month_start(now()) - interval '2 days', 'personal', public.fz_tid('e8'), true, true),
  (public.fz_tid('a3'), 50, 'expense', 'Pago Tarjeta', 'p3', public.fz_bogota_month_start(now()) + interval '2 hours', 'personal', public.fz_tid('e8'), false, true);

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_vault_item', 'fz_update_vault_item', 'fz_delete_vault_item',
                                'fz_archive_vault_item', 'fz_settle_vault_card', 'fz_vault_debt_summary')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  6, 'the 6 vault RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname like 'fz\_%vault%' and p.proname not like 'fz\_test\_%' and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no vault function has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_vault_item', 'fz_update_vault_item', 'fz_delete_vault_item',
                                'fz_archive_vault_item', 'fz_settle_vault_card', 'fz_vault_debt_summary')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no vault RPC takes a caller identity parameter');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'fz_vault_days_until_cutoff'
              and not p.prosecdef and p.provolatile = 'i' and p.proconfig @> array['search_path=""']),
  1, 'fz_vault_days_until_cutoff is a pure IMMUTABLE INVOKER helper with search_path pinned');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_account_vault'),
  1, 'finanzapp_account_vault has exactly one policy (select own live items)');
select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_account_vault'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['account_id', 'card_type', 'created_at', 'data', 'deleted_at', 'id', 'is_card', 'title', 'updated_at'],
  'authenticated has column-level SELECT on every vault column');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_account_vault', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_account_vault', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_account_vault (RPC only)');
select ok(not has_any_column_privilege('anon', 'public.finanzapp_account_vault', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_account_vault', 'delete'),
  'anon has no privilege on finanzapp_account_vault');
select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_account_vault'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_account_vault for anon, authenticated or PUBLIC');

-- ---------------------------------------------------------------------------------------------
-- Pure helper: days until the next cutoff on the Bogota calendar (Go GetVaultDebtSummary, array order kept).
-- ---------------------------------------------------------------------------------------------
select is(public.fz_vault_days_until_cutoff('2026-05-10T17:00:00Z', array[5, 20]), 10, 'day 10, cutoffs [5,20] -> 10 days (to the 20th)');
select is(public.fz_vault_days_until_cutoff('2026-05-10T17:00:00Z', array[20, 5]), 10, 'cutoffs [20,5] -> first greater in order is 20 -> 10 days');
select is(public.fz_vault_days_until_cutoff('2026-05-10T17:00:00Z', array[5]), 26, 'day 10, cutoff [5] -> (31-10)+5 = 26');
select is(public.fz_vault_days_until_cutoff('2026-05-25T17:00:00Z', array[5, 20]), 11, 'day 25, [5,20] -> (31-25)+5 = 11');
select is(public.fz_vault_days_until_cutoff('2026-05-25T17:00:00Z', array[20, 5]), 26, 'day 25, [20,5] -> (31-25)+cutoffs[0]=20 -> 26 (Go order quirk)');
select is(public.fz_vault_days_until_cutoff('2026-05-10T17:00:00Z', array[10]), 31, 'cutoff equal to today is not "greater" -> (31-10)+10 = 31');
select is(public.fz_vault_days_until_cutoff('2026-02-27T17:00:00Z', array[10]), 11, 'February (28 days): (28-27)+10 = 11');
select is(public.fz_vault_days_until_cutoff('2026-06-01T03:00:00Z', array[5]), 5, 'Bogota boundary: 2026-06-01 03:00Z is May 31 22:00 -> (31-31)+5 = 5');
select is(public.fz_vault_days_until_cutoff('2026-05-10T17:00:00Z', '{}'::int[]), 0, 'no cutoffs -> 0');
select is(public.fz_vault_days_until_cutoff('2026-05-10T17:00:00Z', null), 0, 'null cutoffs -> 0');

-- ---------------------------------------------------------------------------------------------
-- Act as A: create.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'create1', public.fz_create_vault_item(public.fz_tid('a3'), 'Mastercard', '{"card_type":"credit","number":"4111"}', true);
select is((select v ->> 'title' from fz_res where k = 'create1'), 'Mastercard', 'create returns the title');
select is((select v ->> 'account_id' from fz_res where k = 'create1'), public.fz_tid('a3')::text, 'create returns the account id');
select is((select v ->> 'is_card' from fz_res where k = 'create1'), 'true', 'create returns is_card');
select is((select jsonb_typeof(v -> 'data') from fz_res where k = 'create1'), 'string', 'create returns data as a JSON string (Go shape)');
select ok((select (v ->> 'data')::jsonb = '{"card_type":"credit","number":"4111"}'::jsonb from fz_res where k = 'create1'),
  'the returned data string is the stored JSON');
select ok((select not (v ? 'card_type') and v ? 'created_at' and v ? 'updated_at' and v ? 'id' from fz_res where k = 'create1'),
  'create omits a null card_type and returns id and timestamps');
select is((select count(*)::int from public.finanzapp_account_vault where id = (select (v ->> 'id')::uuid from fz_res where k = 'create1')
             and account_id = public.fz_tid('a3')), 1, 'the row was written under the account');
select is(public.fz_test_vault_title(public.fz_tid('e1')), 'Visa A', 'sanity: fixture card exists');

select throws_ok(format($$ select public.fz_create_vault_item('%s', 'Intruder', '{}', true) $$, public.fz_tid('b2')),
  'FZ403', null, 'creating under another user account raises FZ403');
select is((select count(*)::int from public.finanzapp_account_vault where title = 'Intruder'), 0, 'no row was written for the intruder');
select throws_ok(format($$ select public.fz_create_vault_item('%s', 'Ghost', '{}', true) $$, public.fz_tid('99')),
  'FZ403', null, 'creating under a missing account raises FZ403 (existence not leaked)');
select throws_ok(format($$ select public.fz_create_vault_item('%s', null, '{}', true) $$, public.fz_tid('a3')),
  'FZ400', null, 'a null title raises FZ400');
select throws_ok(format($$ select public.fz_create_vault_item('%s', 'Bad', 'not json', true) $$, public.fz_tid('a3')),
  'FZ400', null, 'invalid JSON data raises FZ400');
select throws_ok(format($$ select public.fz_create_vault_item('%s', 'Empty', '', true) $$, public.fz_tid('a3')),
  'FZ400', null, 'empty data raises FZ400');
select throws_ok(format($$ select public.fz_create_vault_item('%s', 'Null', null, true) $$, public.fz_tid('a3')),
  'FZ400', null, 'null data raises FZ400');
select is((select count(*)::int from public.finanzapp_account_vault where title in ('Bad', 'Empty', 'Null')), 0, 'rejected creates wrote nothing');
select lives_ok(format($$ select public.fz_create_vault_item('%s', 'Note', '{"secret":"abc"}', null) $$, public.fz_tid('a3')),
  'a null is_card is accepted as false');
select is((select is_card from public.finanzapp_account_vault where title = 'Note'), false, 'null is_card is stored as false');

-- ---------------------------------------------------------------------------------------------
-- Reads: owner only, live items only, no direct client writes.
-- ---------------------------------------------------------------------------------------------
select is((select array_agg(title order by title) from public.finanzapp_account_vault where deleted_at is null),
  array['Debit', 'Mastercard', 'Month card', 'No movements', 'Note', 'Overpaid', 'Passport', 'Visa A']::text[],
  'A reads exactly their live items (no archived, none of B)');
select is((select count(*)::int from public.finanzapp_account_vault where title = 'Archived'), 0, 'the policy hides A archived card');
select is((select count(*)::int from public.finanzapp_account_vault where account_id = public.fz_tid('b2')), 0,
  'A reading B account vault gets zero rows');
select is((select count(*)::int from public.finanzapp_account_vault where id = public.fz_tid('e5')), 0, 'A cannot read B card by id');
select is((select data ->> 'holder' from public.finanzapp_account_vault where id = public.fz_tid('e1')), 'A', 'A reads their card payload');
select is((select array_agg(title order by created_at desc, id) from public.finanzapp_account_vault
            where account_id = public.fz_tid('a3') and deleted_at is null and title in ('Visa A', 'No movements', 'Debit', 'Passport')),
  array['Visa A', 'No movements', 'Debit', 'Passport']::text[], 'created_at DESC ordering is available to the client');

select throws_ok(format($$ insert into public.finanzapp_account_vault (account_id, title, data) values ('%s', 'Direct', '{}') $$, public.fz_tid('a3')),
  '42501', null, 'direct INSERT is denied');
select throws_ok(format($$ update public.finanzapp_account_vault set title = 'Hacked' where id = '%s' $$, public.fz_tid('e1')),
  '42501', null, 'direct UPDATE is denied');
select throws_ok(format($$ delete from public.finanzapp_account_vault where id = '%s' $$, public.fz_tid('e2')),
  '42501', null, 'direct DELETE is denied');
select is(public.fz_test_vault_title(public.fz_tid('e1')), 'Visa A', 'the card is unchanged after the denied direct writes');
select is(public.fz_test_vault_exists(public.fz_tid('e2')), true, 'the card still exists after the denied direct delete');

-- ---------------------------------------------------------------------------------------------
-- Update.
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'upd1', public.fz_update_vault_item(public.fz_tid('e6'), 'Passport 2', '{"number":"Y999"}', false);
select is((select v ->> 'title' from fz_res where k = 'upd1'), 'Passport 2', 'update returns the new title');
select is((select v ->> 'account_id' from fz_res where k = 'upd1'), public.fz_tid('a3')::text, 'update keeps the account');
select is(public.fz_test_vault_title(public.fz_tid('e6')), 'Passport 2', 'the title was stored');
select is((select data ->> 'number' from public.finanzapp_account_vault where id = public.fz_tid('e6')), 'Y999', 'the data was stored');
select ok((select updated_at > '2026-01-01'::timestamptz and created_at = '2026-01-01'::timestamptz
             from public.finanzapp_account_vault where id = public.fz_tid('e6')), 'updated_at moved forward and created_at is untouched');
select lives_ok(format($$ select public.fz_update_vault_item('%s', 'Passport 3', '{"number":"Z"}', true) $$, public.fz_tid('e6')),
  'update can flip is_card');
select is((select is_card from public.finanzapp_account_vault where id = public.fz_tid('e6')), true, 'is_card was stored');
select throws_ok(format($$ select public.fz_update_vault_item('%s', 'x', 'not json', true) $$, public.fz_tid('e6')),
  'FZ400', null, 'update with invalid JSON raises FZ400');
select throws_ok(format($$ select public.fz_update_vault_item('%s', null, '{}', true) $$, public.fz_tid('e6')),
  'FZ400', null, 'update with a null title raises FZ400');
select is(public.fz_test_vault_title(public.fz_tid('e6')), 'Passport 3', 'rejected updates left the item unchanged');
select throws_ok(format($$ select public.fz_update_vault_item('%s', 'Stolen', '{}', true) $$, public.fz_tid('e5')),
  'FZ403', null, 'updating B card raises FZ403');
select is(public.fz_test_vault_title(public.fz_tid('e5')), 'B card', 'B card is unchanged');
select throws_ok(format($$ select public.fz_update_vault_item('%s', 'Zombie', '{}', true) $$, public.fz_tid('e4')),
  'FZ403', null, 'updating an archived card raises FZ403 (Go ownsVaultItem parity)');
select throws_ok(format($$ select public.fz_update_vault_item('%s', 'Ghost', '{}', true) $$, public.fz_tid('99')),
  'FZ403', null, 'updating a missing item raises FZ403');

-- ---------------------------------------------------------------------------------------------
-- Debt: spec RPC-6 numbers through fz_pay_credit_card, then the summary.
-- ---------------------------------------------------------------------------------------------
select lives_ok(format($$ select public.fz_create_transaction(jsonb_build_object('account_id','%s','amount',500000,'type','expense',
  'category','Compras','description','tv','date',to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),'context','personal',
  'paid_with_credit_card',true,'vault_card_id','%s','installments',12)) $$, public.fz_tid('a2'), public.fz_tid('e1')),
  'A charges 500,000 to the card');
select is(public.fz_test_debt(public.fz_tid('e1')), 500000::numeric, 'card debt is 500,000');

-- A card with movements cannot be deleted (FZ412) and nothing is lost.
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e1')),
  'FZ412', null, 'deleting a card with movements raises FZ412');
select is(public.fz_test_vault_exists(public.fz_tid('e1')), true, 'the card with movements still exists');
select is(public.fz_test_cnt(public.fz_tid('e1')), 1, 'its movement is intact');

select lives_ok(format($$ select public.fz_pay_credit_card(jsonb_build_object('vault_card_id','%s','amount',200000,'account_id','%s',
  'date',to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))) $$, public.fz_tid('e1'), public.fz_tid('a2')),
  'A pays 200,000 from the cash account');
select is(public.fz_test_debt(public.fz_tid('e1')), 300000::numeric, 'debt becomes 300,000');

insert into fz_res select 'debt1', public.fz_vault_debt_summary(public.fz_tid('a3'));
select is((select jsonb_typeof(v) from fz_res where k = 'debt1'), 'array', 'the summary is a JSON array');
select is((select jsonb_array_length(v) from fz_res where k = 'debt1'), 5,
  'only live credit cards: Mastercard, Month card, No movements, Overpaid, Visa A (not debit, note, archived or B)');
select is((select array_agg(e ->> 'card_title' order by (e ->> 'card_title')) from fz_res, jsonb_array_elements(v) e where k = 'debt1'),
  array['Mastercard', 'Month card', 'No movements', 'Overpaid', 'Visa A']::text[], 'the summary lists the expected cards');
select is((select e ->> 'card_title' from fz_res, jsonb_array_elements(v) with ordinality t(e, o) where k = 'debt1' and o = 1),
  'Mastercard', 'the summary is ordered by created_at DESC (newest card first)');
select is((select (e ->> 'total_debt')::numeric from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Visa A'),
  300000::numeric, 'Visa A: total debt matches fz_pay_credit_card (500k - 200k = 300k)');
select is((select (e ->> 'month_debt')::numeric from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Visa A'),
  300000::numeric, 'Visa A: month debt is 300k (charge and payment are in this Bogota month)');
select is((select e -> 'cutoff_days' from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Visa A'),
  '[5, 20]'::jsonb, 'Visa A: cutoff_days preserve the stored order');
select is((select (e ->> 'days_until_cutoff')::int from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Visa A'),
  public.fz_vault_days_until_cutoff(now(), array[5, 20]), 'Visa A: days_until_cutoff comes from the Bogota helper');
select is((select (e ->> 'installments')::int from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Visa A'),
  12, 'Visa A: installments 12');
select is((select e ->> 'vault_card_id' from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Visa A'),
  public.fz_tid('e1')::text, 'Visa A: vault_card_id');
select is((select (e ->> 'total_debt')::numeric || '/' || (e ->> 'month_debt')::numeric
             from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Month card'),
  '100.00/70.00', 'Month card: total 100, month 70 (boundary instant counts, one second before does not)');
select is((select (e ->> 'total_debt')::numeric || '/' || (e ->> 'month_debt')::numeric
             from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Overpaid'),
  '0/0', 'Overpaid: total and month debt clamp at 0');
select is((select e -> 'cutoff_days' from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Overpaid'),
  '[15, 31]'::jsonb, 'Overpaid: cutoff_days truncate numbers and skip non numbers');
select is((select (e ->> 'installments')::int from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Overpaid'),
  3, 'Overpaid: installments 3.9 truncates to 3');
select is((select e -> 'cutoff_days' || to_jsonb((e ->> 'days_until_cutoff')::int) || to_jsonb((e ->> 'installments')::int)
             from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'No movements'),
  '[0, 1]'::jsonb, 'No movements: no cutoffs -> [] + 0 days + installments default 1');
select is((select (e ->> 'total_debt')::numeric from fz_res, jsonb_array_elements(v) e where k = 'debt1' and e ->> 'card_title' = 'Mastercard'),
  0::numeric, 'Mastercard: no movements -> debt 0');
select throws_ok(format($$ select public.fz_vault_debt_summary('%s') $$, public.fz_tid('b2')),
  'FZ403', null, 'the debt summary of another user account raises FZ403');
select throws_ok(format($$ select public.fz_vault_debt_summary('%s') $$, public.fz_tid('99')),
  'FZ403', null, 'the debt summary of a missing account raises FZ403 (existence not leaked)');

-- ---------------------------------------------------------------------------------------------
-- Settle: forgiveness row, no cash moved, idempotent.
-- ---------------------------------------------------------------------------------------------
select is(public.fz_test_acc(public.fz_tid('a2')), 800000::numeric, 'before settle: cash account is 800,000');
select is(public.fz_settle_vault_card(public.fz_tid('e1')), 300000::numeric, 'settle returns the current debt (300,000)');
select is(public.fz_test_debt(public.fz_tid('e1')), 0::numeric, 'the derived debt is now 0');
select is(public.fz_test_cnt(public.fz_tid('e1')), 3, 'charge + payment + exactly one forgiveness row');
select is(public.fz_test_acc(public.fz_tid('a2')), 800000::numeric, 'settle moved no cash (cash account still 800,000)');
select is(public.fz_test_acc(public.fz_tid('a3')), 0::numeric, 'settle left the card account balance untouched');
select is((select t.amount::text || '/' || t.type || '/' || t.category || '/' || t.paid_with_credit_card::text || '/'
                  || t.exclude_from_balance::text || '/' || t.context || '/' || t.description
             from public.finanzapp_transactions t
            where t.vault_card_id = public.fz_tid('e1') and t.exclude_from_balance),
  '300000.00/expense/Pago Tarjeta/false/true/personal/Saldo de deuda (perdón)', 'the forgiveness row has the Go shape');
select is((select t.account_id from public.finanzapp_transactions t
            where t.vault_card_id = public.fz_tid('e1') and t.exclude_from_balance),
  public.fz_tid('a3'), 'the forgiveness row is booked on the card owner account');
select ok((select t.date between now() - interval '1 minute' and now() + interval '1 minute'
             from public.finanzapp_transactions t where t.vault_card_id = public.fz_tid('e1') and t.exclude_from_balance),
  'the forgiveness row is dated now');

-- Double settle is idempotent.
select is(public.fz_settle_vault_card(public.fz_tid('e1')), 0::numeric, 'the second settle returns 0');
select is(public.fz_test_cnt(public.fz_tid('e1')), 3, 'the second settle wrote nothing');
select is(public.fz_settle_vault_card(public.fz_tid('e2')), 0::numeric, 'settling a card without debt returns 0');
select is(public.fz_test_cnt(public.fz_tid('e2')), 0, 'and writes nothing');
select is(public.fz_settle_vault_card(public.fz_tid('e8')), 0::numeric, 'settling an overpaid card (negative raw debt) returns 0');
select is(public.fz_test_cnt(public.fz_tid('e8')), 2, 'and writes nothing (still the two fixture rows)');
select is(public.fz_settle_vault_card(public.fz_tid('e7')), 100::numeric, 'settling Month card forgives its derived debt (100)');
select is(public.fz_test_debt(public.fz_tid('e7')), 0::numeric, 'Month card debt is 0 after settle');

-- After settling, the summary shows zero debt and the card still has movements.
select is((select (e ->> 'total_debt')::numeric from jsonb_array_elements(public.fz_vault_debt_summary(public.fz_tid('a3'))) e
            where e ->> 'card_title' = 'Visa A'), 0::numeric, 'the summary shows Visa A debt 0 after settle');
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e1')),
  'FZ412', null, 'a settled card still has movements (the forgiveness row): delete raises FZ412');

-- Settle IDOR and archived.
select throws_ok(format($$ select public.fz_settle_vault_card('%s') $$, public.fz_tid('e5')),
  'FZ403', null, 'settling B card raises FZ403');
select throws_ok(format($$ select public.fz_settle_vault_card('%s') $$, public.fz_tid('e4')),
  'FZ403', null, 'settling an archived card raises FZ403');
select throws_ok(format($$ select public.fz_settle_vault_card('%s') $$, public.fz_tid('99')),
  'FZ403', null, 'settling a missing card raises FZ403');
select throws_ok($$ select public.fz_settle_vault_card(null) $$, 'FZ403', null, 'settling a null id raises FZ403');

-- ---------------------------------------------------------------------------------------------
-- Archive.
-- ---------------------------------------------------------------------------------------------
select lives_ok(format($$ select public.fz_archive_vault_item('%s') $$, public.fz_tid('e1')),
  'a card with movements can be archived');
select is(public.fz_test_vault_archived(public.fz_tid('e1')), true, 'deleted_at was set');
select is(public.fz_test_cnt(public.fz_tid('e1')), 3, 'the archived card keeps its movements');
select is((select count(*)::int from public.finanzapp_account_vault where id = public.fz_tid('e1')), 0, 'the archived card disappears from the client list');
select is((select count(*)::int from jsonb_array_elements(public.fz_vault_debt_summary(public.fz_tid('a3'))) e where e ->> 'card_title' = 'Visa A'),
  0, 'the archived card disappears from the debt summary');
select throws_ok(format($$ select public.fz_archive_vault_item('%s') $$, public.fz_tid('e1')),
  'FZ403', null, 'archiving an already archived card raises FZ403');
select throws_ok(format($$ select public.fz_archive_vault_item('%s') $$, public.fz_tid('e5')),
  'FZ403', null, 'archiving B card raises FZ403');
select is(public.fz_test_vault_archived(public.fz_tid('e5')), false, 'B card is not archived');
select throws_ok(format($$ select public.fz_archive_vault_item('%s') $$, public.fz_tid('99')),
  'FZ403', null, 'archiving a missing card raises FZ403');
select throws_ok($$ select public.fz_archive_vault_item(null) $$, 'FZ403', null, 'archiving a null id raises FZ403');

-- ---------------------------------------------------------------------------------------------
-- Delete: without movements, archived (deleted_at ownership fix), IDOR.
-- ---------------------------------------------------------------------------------------------
select lives_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e2')), 'a card without movements is deleted');
select is(public.fz_test_vault_exists(public.fz_tid('e2')), false, 'the row is gone');
select lives_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e3')), 'a debit card without movements is deleted');
select lives_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e6')), 'a non card item is deleted');

select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e4')),
  'FZ403', null, 'DELTA: an archived card can no longer be deleted by id (FZ403)');
select is(public.fz_test_vault_exists(public.fz_tid('e4')), true, 'the archived card still exists');
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e1')),
  'FZ403', null, 'an archived card with movements raises FZ403 (not FZ412): ownership is checked first');
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e5')),
  'FZ403', null, 'deleting B card raises FZ403');
select is(public.fz_test_vault_exists(public.fz_tid('e5')), true, 'B card still exists');
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('99')),
  'FZ403', null, 'deleting a missing card raises FZ403 (existence not leaked)');
select throws_ok($$ select public.fz_delete_vault_item(null) $$, 'FZ403', null, 'deleting a null id raises FZ403');

-- Atomicity: the FZ412 path leaves everything intact (Month card has movements).
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e7')), 'FZ412', null, 'Month card has movements: FZ412');
select is(public.fz_test_cnt(public.fz_tid('e7')), 5, 'Month card movements are intact after the rejected delete');

-- ---------------------------------------------------------------------------------------------
-- Act as B: nothing of A is readable or modifiable.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);

select is((select array_agg(title) from public.finanzapp_account_vault), array['B card']::text[], 'B reads only their own card');
select is((select count(*)::int from public.finanzapp_account_vault where account_id = public.fz_tid('a3')), 0, 'B reads nothing of A account vault');
select throws_ok(format($$ select public.fz_create_vault_item('%s', 'Intruder', '{}', true) $$, public.fz_tid('a3')),
  'FZ403', null, 'B cannot create under A account');
select throws_ok(format($$ select public.fz_update_vault_item('%s', 'Hacked', '{}', true) $$, public.fz_tid('e7')),
  'FZ403', null, 'B cannot update A card');
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e7')),
  'FZ403', null, 'B cannot delete A card (FZ403, not FZ412: existence of movements is not leaked)');
select throws_ok(format($$ select public.fz_archive_vault_item('%s') $$, public.fz_tid('e7')),
  'FZ403', null, 'B cannot archive A card');
select throws_ok(format($$ select public.fz_settle_vault_card('%s') $$, public.fz_tid('e7')),
  'FZ403', null, 'B cannot settle A card');
select throws_ok(format($$ select public.fz_vault_debt_summary('%s') $$, public.fz_tid('a3')),
  'FZ403', null, 'B cannot read A debt summary');
select is(jsonb_array_length(public.fz_vault_debt_summary(public.fz_tid('b2'))), 1, 'B own summary lists their credit card');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
select is(public.fz_test_vault_title(public.fz_tid('e7')), 'Month card', 'A card is unchanged after the B attempts');
select is(public.fz_test_vault_archived(public.fz_tid('e7')), false, 'A card is not archived by B');
select is(public.fz_test_debt(public.fz_tid('e7')), 0::numeric, 'A card debt (settled earlier) is unchanged by B');
select is(public.fz_test_cnt(public.fz_tid('e7')), 5, 'B settle attempt wrote no row on A card');

-- ---------------------------------------------------------------------------------------------
-- No session and anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_create_vault_item('%s', 'X', '{}', true) $$, public.fz_tid('a3')), 'FZ401', null, 'create without a session raises FZ401');
select throws_ok(format($$ select public.fz_update_vault_item('%s', 'X', '{}', true) $$, public.fz_tid('e7')), 'FZ401', null, 'update without a session raises FZ401');
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e7')), 'FZ401', null, 'delete without a session raises FZ401');
select throws_ok(format($$ select public.fz_archive_vault_item('%s') $$, public.fz_tid('e7')), 'FZ401', null, 'archive without a session raises FZ401');
select throws_ok(format($$ select public.fz_settle_vault_card('%s') $$, public.fz_tid('e7')), 'FZ401', null, 'settle without a session raises FZ401');
select throws_ok(format($$ select public.fz_vault_debt_summary('%s') $$, public.fz_tid('a3')), 'FZ401', null, 'debt summary without a session raises FZ401');
select is((select count(*)::int from public.finanzapp_account_vault), 0, 'a session without a sub reads zero vault rows');

reset role;
set local role anon;
select throws_ok(format($$ select public.fz_create_vault_item('%s', 'X', '{}', true) $$, public.fz_tid('a3')), '42501', null, 'anon cannot create');
select throws_ok(format($$ select public.fz_update_vault_item('%s', 'X', '{}', true) $$, public.fz_tid('e7')), '42501', null, 'anon cannot update');
select throws_ok(format($$ select public.fz_delete_vault_item('%s') $$, public.fz_tid('e7')), '42501', null, 'anon cannot delete');
select throws_ok(format($$ select public.fz_archive_vault_item('%s') $$, public.fz_tid('e7')), '42501', null, 'anon cannot archive');
select throws_ok(format($$ select public.fz_settle_vault_card('%s') $$, public.fz_tid('e7')), '42501', null, 'anon cannot settle');
select throws_ok(format($$ select public.fz_vault_debt_summary('%s') $$, public.fz_tid('a3')), '42501', null, 'anon cannot read the debt summary');
select throws_ok($$ select id from public.finanzapp_account_vault $$, '42501', null, 'anon cannot select finanzapp_account_vault');
select throws_ok($$ delete from public.finanzapp_account_vault $$, '42501', null, 'anon cannot delete finanzapp_account_vault');
reset role;

select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_account_vault'),
  1, 'policies are still exactly one at the end of the run');

select * from finish();
rollback;
