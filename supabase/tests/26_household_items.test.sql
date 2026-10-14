-- pgTAP: household snapshot items (C9.a slice 4; spec RPC-2, RPC-10, RPC-13, RLS-3, RLS-5, HH-1; design D5/D6).
-- Ports finanzapp-backend household_snapshot_service.go UpdateItem / DeleteItem + period_guard.go itemPeriodIsClosed +
-- authz.go ownsHouseholdItem (PUT/DELETE /household-items/{id}) behind fz_update_household_item and
-- fz_delete_household_item.
--
-- Go rules covered: the amount must be > 0 (checked before anything else); ANY active member of the item's household
-- may edit or delete ANY item of it (the item -> snapshot -> household chain, no per-owner rule); update changes only
-- amount, description and is_excluded; neither call recomputes the snapshot totals (the next sync does); a
-- settled / locked period (found by the snapshot natural key) rejects both with FZ423; a snapshot without a period is
-- editable. Secure additions (deltas): numeric(15,2) range, uniform FZ403.
--
-- Users: A (admin of H1) and B (partner of H1, removed at the end), C and D (second active household H2),
-- E and G (pending household H3), X and Z (closed household H4), O (outsider).
begin;
select plan(80);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000026' || s)::uuid $$;
create function public.fz_test_as(p_user uuid) returns void language sql as
$$ select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', p_user), true) $$;
-- One item as a string: amount|description|excluded|type|owner|category|date.
create function public.fz_test_item(p_id uuid) returns text language sql stable security definer set search_path = '' as
$$ select trim_scale(i.amount) || '|' || coalesce(i.description, '~') || '|' || i.is_excluded || '|' || i.type || '|'
          || coalesce(case when i.user_id = public.fz_tid('a1') then 'A' when i.user_id = public.fz_tid('b1') then 'B' end, '?')
          || '|' || coalesce(i.category, '~') || '|' || to_char(i.date at time zone 'UTC', 'YYYY-MM-DD')
     from public.finanzapp_household_items i where i.id = p_id $$;
create function public.fz_test_exists(p_id uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.finanzapp_household_items i where i.id = p_id) $$;
create function public.fz_test_snap(p_id uuid) returns text language sql stable security definer set search_path = '' as
$$ select s.status || ' a=' || trim_scale(s.total_income_a) || ' b=' || trim_scale(s.total_income_b)
       || ' exp=' || trim_scale(s.total_expenses) || ' bal=' || trim_scale(s.balance)
     from public.finanzapp_household_snapshots s where s.id = p_id $$;
create function public.fz_test_pstatus(p_id uuid) returns text language sql stable security definer set search_path = '' as
$$ select p.status from public.finanzapp_periods p where p.id = p_id $$;
grant execute on function public.fz_tid(text), public.fz_test_as(uuid), public.fz_test_item(uuid), public.fz_test_exists(uuid),
  public.fz_test_snap(uuid), public.fz_test_pstatus(uuid) to authenticated, anon;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-it-a@example.test', 'It A'),
  (public.fz_tid('b1'), 'fz-it-b@example.test', 'It B'),
  (public.fz_tid('c1'), 'fz-it-c@example.test', 'It C'),
  (public.fz_tid('d1'), 'fz-it-d@example.test', 'It D'),
  (public.fz_tid('e1'), 'fz-it-e@example.test', 'It E'),
  (public.fz_tid('91'), 'fz-it-g@example.test', 'It G'),
  (public.fz_tid('f1'), 'fz-it-o@example.test', 'It O'),
  (public.fz_tid('c2'), 'fz-it-x@example.test', 'It X'),
  (public.fz_tid('c3'), 'fz-it-z@example.test', 'It Z');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status, closed_at) values
  (public.fz_tid('11'), public.fz_tid('a1'), public.fz_tid('b1'), 'active', null),
  (public.fz_tid('12'), public.fz_tid('c1'), public.fz_tid('d1'), 'active', null),
  (public.fz_tid('13'), public.fz_tid('e1'), public.fz_tid('91'), 'pending', null),
  (public.fz_tid('14'), public.fz_tid('c2'), public.fz_tid('c3'), 'closed', now());
-- Snapshots: S1 H1 May (no period), S2 H1 July (settled period), S3 H1 September (locked period),
-- S4 H1 August (open period), S5 H2 May (no period), S6 H3 May (pending), S7 H4 May (closed).
insert into public.finanzapp_periods (id, household_id, year, month, start_date, end_date, status) values
  (public.fz_tid('71'), public.fz_tid('11'), 2026, 7, '2026-07-01', '2026-07-31', 'settled'),
  (public.fz_tid('72'), public.fz_tid('11'), 2026, 9, '2026-09-01', '2026-09-30', 'locked'),
  (public.fz_tid('73'), public.fz_tid('11'), 2026, 8, '2026-08-01', '2026-08-31', 'open'),
  (public.fz_tid('74'), public.fz_tid('12'), 2026, 5, '2026-05-01', '2026-05-31', 'settled');
insert into public.finanzapp_household_snapshots (id, household_id, year, month, status, total_income_a, total_income_b, total_expenses, balance) values
  (public.fz_tid('81'), public.fz_tid('11'), 2026, 5, 'open', 3000, 1000, 1000, 3000),
  (public.fz_tid('82'), public.fz_tid('11'), 2026, 7, 'settled', 0, 0, 40, -40),
  (public.fz_tid('83'), public.fz_tid('11'), 2026, 9, 'open', 0, 0, 50, -50),
  (public.fz_tid('84'), public.fz_tid('11'), 2026, 8, 'open', 3000, 1000, 1000, 3000),
  (public.fz_tid('85'), public.fz_tid('12'), 2026, 5, 'open', 0, 0, 60, -60),
  (public.fz_tid('86'), public.fz_tid('13'), 2026, 5, 'open', 0, 0, 70, -70),
  (public.fz_tid('87'), public.fz_tid('14'), 2026, 5, 'open', 0, 0, 80, -80);
insert into public.finanzapp_household_items (id, snapshot_id, user_id, amount, type, description, category, date) values
  (public.fz_tid('a0'), public.fz_tid('81'), public.fz_tid('a1'), 3000, 'income',  'salary A',  'Salary', '2026-05-02 12:00:00+00'),
  (public.fz_tid('a9'), public.fz_tid('81'), public.fz_tid('b1'), 1000, 'income',  'salary B',  'Salary', '2026-05-03 12:00:00+00'),
  (public.fz_tid('b0'), public.fz_tid('81'), public.fz_tid('a1'),  600, 'expense', 'market A',  'Food',   '2026-05-10 12:00:00+00'),
  (public.fz_tid('b9'), public.fz_tid('81'), public.fz_tid('b1'),  400, 'expense', 'rent B',    'Rent',   '2026-05-11 12:00:00+00'),
  (public.fz_tid('c0'), public.fz_tid('81'), public.fz_tid('b1'),   10, 'expense', 'extra B',   'Misc',   '2026-05-12 12:00:00+00'),
  (public.fz_tid('c9'), public.fz_tid('81'), public.fz_tid('a1'),   20, 'expense', 'extra A',   null,     '2026-05-13 12:00:00+00'),
  (public.fz_tid('d0'), public.fz_tid('82'), public.fz_tid('a1'),   40, 'expense', 'july item', 'Seed',   '2026-07-05 12:00:00+00'),
  (public.fz_tid('d9'), public.fz_tid('83'), public.fz_tid('a1'),   50, 'expense', 'sept item', 'Seed',   '2026-09-05 12:00:00+00'),
  (public.fz_tid('e0'), public.fz_tid('84'), public.fz_tid('a1'), 3000, 'income',  'aug A inc', 'Salary', '2026-08-02 12:00:00+00'),
  (public.fz_tid('e9'), public.fz_tid('84'), public.fz_tid('b1'), 1000, 'income',  'aug B inc', 'Salary', '2026-08-03 12:00:00+00'),
  (public.fz_tid('e1'), public.fz_tid('84'), public.fz_tid('a1'),  400, 'expense', 'aug A exp', 'Food',   '2026-08-05 12:00:00+00'),
  (public.fz_tid('e2'), public.fz_tid('84'), public.fz_tid('b1'),  600, 'expense', 'aug B exp', 'Rent',   '2026-08-06 12:00:00+00'),
  (public.fz_tid('f0'), public.fz_tid('85'), public.fz_tid('c1'),   60, 'expense', 'h2 item',   'Seed',   '2026-05-05 12:00:00+00'),
  (public.fz_tid('f9'), public.fz_tid('86'), public.fz_tid('e1'),   70, 'expense', 'h3 item',   'Seed',   '2026-05-05 12:00:00+00'),
  (public.fz_tid('fa'), public.fz_tid('87'), public.fz_tid('c2'),   80, 'expense', 'h4 item',   'Seed',   '2026-05-05 12:00:00+00');

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_update_household_item', 'fz_delete_household_item')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  2, 'the 2 item RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname in ('fz_update_household_item', 'fz_delete_household_item')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no item RPC has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_update_household_item', 'fz_delete_household_item')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%' or arg ilike '%household%')),
  0, 'no item RPC takes a caller identity or household parameter (the item alone decides)');

-- ---------------------------------------------------------------------------------------------
-- Anon and unauthenticated callers.
-- ---------------------------------------------------------------------------------------------
set local role anon;
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('b0')), '42501', null, 'anon cannot call fz_update_household_item');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('b0')), '42501', null, 'anon cannot call fz_delete_household_item');
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('b0')), 'FZ401', 'Tu sesión expiró. Inicia sesión de nuevo', 'no session: update raises FZ401');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('b0')), 'FZ401', null, 'no session: delete raises FZ401');
reset role;
select is(public.fz_test_item(public.fz_tid('b0')), '600|market A|false|expense|A|Food|2026-05-10', 'nothing changed without a session');

-- ---------------------------------------------------------------------------------------------
-- Denial: outsider, other household, pending, closed, nonexistent (one uniform FZ403, nothing changes).
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('f1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('b0')), 'FZ403', 'No tienes acceso a este elemento', 'O (outsider) cannot update');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('b0')), 'FZ403', 'No tienes acceso a este elemento', 'O (outsider) cannot delete');
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('99')), 'FZ403', 'No tienes acceso a este elemento', 'a nonexistent item answers the same FZ403');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('99')), 'FZ403', 'No tienes acceso a este elemento', 'deleting a nonexistent item answers the same FZ403');
select throws_ok($$ select public.fz_update_household_item(null, 5, 'x', false) $$, 'FZ403', null, 'a null item is denied like any unknown one');
select throws_ok($$ select public.fz_delete_household_item(null) $$, 'FZ403', null, 'deleting a null item is denied');
-- C (member of ANOTHER active household) cannot touch H1, nor can A touch H2.
select public.fz_test_as(public.fz_tid('c1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('b0')), 'FZ403', null, 'C (other household) cannot update an item of H1');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('b0')), 'FZ403', null, 'C (other household) cannot delete an item of H1');
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('f0')), 'FZ403', null, 'A cannot update an item of H2');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('f0')), 'FZ403', null, 'A cannot delete an item of H2');
-- E / G: PENDING household. X / Z: CLOSED household.
select public.fz_test_as(public.fz_tid('e1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('f9')), 'FZ403', null, 'E (pending household) cannot update');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('f9')), 'FZ403', null, 'E (pending household) cannot delete');
select public.fz_test_as(public.fz_tid('c2'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('fa')), 'FZ403', null, 'X (closed household) cannot update');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('fa')), 'FZ403', null, 'X (closed household) cannot delete');
reset role;
select is(public.fz_test_item(public.fz_tid('b0')) || ' ' || public.fz_test_item(public.fz_tid('f0')) || ' ' || public.fz_test_item(public.fz_tid('f9')) || ' ' || public.fz_test_item(public.fz_tid('fa')),
  '600|market A|false|expense|A|Food|2026-05-10 60|h2 item|false|expense|?|Seed|2026-05-05 70|h3 item|false|expense|?|Seed|2026-05-05 80|h4 item|false|expense|?|Seed|2026-05-05',
  'no denied call changed anything');

-- ---------------------------------------------------------------------------------------------
-- Validation: the amount must be strictly positive and fit numeric(15,2) (checked first, as in Go).
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 0, 'x', false) $$, public.fz_tid('b0')), 'FZ400', 'El monto debe ser mayor que cero', 'amount 0 is rejected');
select throws_ok(format($$ select public.fz_update_household_item('%s', -5, 'x', false) $$, public.fz_tid('b0')), 'FZ400', null, 'a negative amount is rejected');
select throws_ok(format($$ select public.fz_update_household_item('%s', null, 'x', false) $$, public.fz_tid('b0')), 'FZ400', null, 'a null amount is rejected (Go decoded it as 0)');
select throws_ok(format($$ select public.fz_update_household_item('%s', 10000000000000, 'x', false) $$, public.fz_tid('b0')), 'FZ400', 'El monto es demasiado grande', 'an amount beyond numeric(15,2) is rejected (Go: 500)');
select public.fz_test_as(public.fz_tid('f1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 0, 'x', false) $$, public.fz_tid('b0')), 'FZ400', null, 'validation comes first, like Go: an outsider with amount 0 also gets FZ400');
reset role;
select is(public.fz_test_item(public.fz_tid('b0')), '600|market A|false|expense|A|Food|2026-05-10', 'rejected amounts changed nothing');

-- ---------------------------------------------------------------------------------------------
-- Update: any active member, only amount / description / is_excluded, totals untouched.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_update_household_item('%s', 650.5, 'market A edited', true) $$, public.fz_tid('b0')), 'A edits their own item');
reset role;
select is(public.fz_test_item(public.fz_tid('b0')), '650.5|market A edited|true|expense|A|Food|2026-05-10',
  'amount, description and exclusion changed; type, owner, category and date did not');
select is((select original_transaction_id is null and snapshot_id = public.fz_tid('81') from public.finanzapp_household_items where id = public.fz_tid('b0')), true,
  'snapshot_id and original_transaction_id are untouched');
select is(public.fz_test_snap(public.fz_tid('81')), 'open a=3000 b=1000 exp=1000 bal=3000', 'the snapshot totals are NOT recomputed by an edit (legacy: the next sync does)');
set local role authenticated;
select public.fz_test_as(public.fz_tid('b1'));
select lives_ok(format($$ select public.fz_update_household_item('%s', 700, 'edited by the partner', false) $$, public.fz_tid('b0')), 'B (partner) edits A''s item (Go: any active member)');
select lives_ok(format($$ select public.fz_update_household_item('%s', 10.126, '', false) $$, public.fz_tid('c0')), 'B edits their own item with an empty description');
select lives_ok(format($$ select public.fz_update_household_item('%s', 5, null, null) $$, public.fz_tid('c9')), 'a null description and a null flag take Go''s zero values');
reset role;
select is(public.fz_test_item(public.fz_tid('b0')), '700|edited by the partner|false|expense|A|Food|2026-05-10', 'the partner''s edit is stored');
select is(public.fz_test_item(public.fz_tid('c0')), '10.13||false|expense|B|Misc|2026-05-12', 'amounts are rounded to 2 decimals; an empty description stays empty');
select is(public.fz_test_item(public.fz_tid('c9')), '5||false|expense|A|~|2026-05-13', 'null description -> empty string, null flag -> false (Go zero values)');
-- A re-sync recomputes the totals from the edited items.
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_update_household_item('%s', 1, 'excluded income', true) $$, public.fz_tid('a9')), 'A excludes B''s income');
select lives_ok(format($$ select public.fz_sync_household_snapshot('%s', 2026, 5) $$, public.fz_tid('11')), 'A syncs May');
reset role;
select is(public.fz_test_snap(public.fz_tid('81')), 'open a=3000 b=0 exp=1115.13 bal=1884.87',
  'the next sync recomputes the totals over the NON-excluded edited items (700 + 400 + 10.13 + 5)');

-- ---------------------------------------------------------------------------------------------
-- Delete: any active member, hard delete, totals untouched.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('b1'));
select lives_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('a0')), 'B deletes A''s income item');
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('b9')), 'A deletes B''s expense item');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('b9')), 'FZ403', 'No tienes acceso a este elemento', 'deleting it again answers FZ403 (it no longer exists)');
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('b9')), 'FZ403', null, 'updating a deleted item answers FZ403');
reset role;
select is(public.fz_test_exists(public.fz_tid('a0')) or public.fz_test_exists(public.fz_tid('b9')), false, 'both items are gone');
select is(public.fz_test_exists(public.fz_tid('b0')) and public.fz_test_exists(public.fz_tid('c0')), true, 'other items of the snapshot are untouched');
select is(public.fz_test_snap(public.fz_tid('81')), 'open a=3000 b=0 exp=1115.13 bal=1884.87', 'deleting does not recompute the totals either');

-- ---------------------------------------------------------------------------------------------
-- Guard: settled and locked periods (FZ423); open period and no period allow; another household does not matter.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('d0')), 'FZ423', 'El periodo está liquidado y no admite cambios', 'update in a settled period is rejected');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('d0')), 'FZ423', 'El periodo está liquidado y no admite cambios', 'delete in a settled period is rejected');
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('d9')), 'FZ423', null, 'update in a locked period is rejected');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('d9')), 'FZ423', null, 'delete in a locked period is rejected');
select public.fz_test_as(public.fz_tid('b1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('d0')), 'FZ423', null, 'it blocks BOTH members');
reset role;
select is(public.fz_test_item(public.fz_tid('d0')) || ' ' || public.fz_test_item(public.fz_tid('d9')),
  '40|july item|false|expense|A|Seed|2026-07-05 50|sept item|false|expense|A|Seed|2026-09-05', 'items of settled / locked periods are unchanged');
-- Reopen July: the same calls work. The settled period of H2 (May) did not matter for H1's May snapshot (edited above).
update public.finanzapp_periods set status = 'open' where id = public.fz_tid('71');
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_update_household_item('%s', 45, 'july edited', false) $$, public.fz_tid('d0')), 'after reopening, update works');
select lives_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('d0')), 'after reopening, delete works');
reset role;
select is(public.fz_test_exists(public.fz_tid('d0')), false, 'and the item is gone');
update public.finanzapp_periods set status = 'locked' where id = public.fz_tid('73');
set local role authenticated;
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('e1')), 'FZ423', null, 'a period locked later blocks edits at once');
reset role;
update public.finanzapp_periods set status = 'open' where id = public.fz_tid('73');

-- ---------------------------------------------------------------------------------------------
-- Settlement interaction (August): an edit before settling is used by the settlement; after settling it is denied.
-- ---------------------------------------------------------------------------------------------
create temp table fz_res (k text primary key, v text);
grant all on fz_res to authenticated;
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_update_household_item('%s', 500, 'aug B exp edited', false) $$, public.fz_tid('e2')), 'A edits B''s August expense 600 -> 500');
insert into fz_res select 'settle', public.fz_toggle_settlement(public.fz_tid('73'))::text;
reset role;
select is((select (v::jsonb ->> 'paid_by_b')::numeric || '/' || (v::jsonb ->> 'balance')::numeric from fz_res where k = 'settle'), '500.00/275.00',
  'settling uses the edited numbers (A paid 400, B paid 500, shares 675 / 225, amount due 275)');
select is(public.fz_test_pstatus(public.fz_tid('73')), 'settled', 'August is settled');
set local role authenticated;
select throws_ok(format($$ select public.fz_update_household_item('%s', 1, 'x', false) $$, public.fz_tid('e1')), 'FZ423', null, 'after settling, update is denied');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('e1')), 'FZ423', null, 'after settling, delete is denied');
select lives_ok(format($$ select public.fz_toggle_settlement('%s') $$, public.fz_tid('73')), 'A reopens August');
select lives_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('e1')), 'after reopening, delete works');
reset role;

-- ---------------------------------------------------------------------------------------------
-- Atomicity: a failure while writing leaves the row as it was.
-- ---------------------------------------------------------------------------------------------
create function public.fz_test_boom() returns trigger language plpgsql as $$ begin raise exception 'boom' using errcode = 'P0001'; end $$;
create trigger fz_test_boom_upd before update on public.finanzapp_household_items for each row execute function public.fz_test_boom();
create trigger fz_test_boom_del before delete on public.finanzapp_household_items for each row execute function public.fz_test_boom();
set local role authenticated;
select throws_ok(format($$ select public.fz_update_household_item('%s', 1, 'x', true) $$, public.fz_tid('c0')), 'P0001', 'boom', 'a failing write aborts the update');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('c0')), 'P0001', 'boom', 'a failing write aborts the delete');
reset role;
drop trigger fz_test_boom_upd on public.finanzapp_household_items;
drop trigger fz_test_boom_del on public.finanzapp_household_items;
select is(public.fz_test_item(public.fz_tid('c0')), '10.13||false|expense|B|Misc|2026-05-12', 'the item is exactly as before the failed calls');

-- ---------------------------------------------------------------------------------------------
-- Removed member and closed household: access disappears immediately, data stays.
-- ---------------------------------------------------------------------------------------------
set local role authenticated;
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, public.fz_tid('11'), public.fz_tid('b1')), 'A removes B');
select public.fz_test_as(public.fz_tid('b1'));
select throws_ok(format($$ select public.fz_update_household_item('%s', 5, 'x', false) $$, public.fz_tid('c0')), 'FZ403', null, 'B (removed) cannot update');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('c0')), 'FZ403', null, 'B (removed) cannot delete');
select is((select count(*)::int from public.finanzapp_household_items), 0, 'B (removed) sees no item, immediately');
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_update_household_item('%s', 11, 'still active', false) $$, public.fz_tid('c0')), 'A still edits');
select lives_ok(format($$ select public.fz_close_household('%s') $$, public.fz_tid('11')), 'A closes the household');
select throws_ok(format($$ select public.fz_update_household_item('%s', 12, 'closed', false) $$, public.fz_tid('c0')), 'FZ403', null, 'after closing, A cannot update');
select throws_ok(format($$ select public.fz_delete_household_item('%s') $$, public.fz_tid('c0')), 'FZ403', null, 'after closing, A cannot delete');
reset role;
select is(public.fz_test_item(public.fz_tid('c0')), '11|still active|false|expense|B|Misc|2026-05-12', 'history is kept: the item of a closed household stays as it was');

-- ---------------------------------------------------------------------------------------------
-- Catalog discipline across the whole fz_ surface (RLS-5).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
             and p.proname not like 'fz\_test\_%' and p.proname <> 'fz_tid'
             and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false)),
  0, 'every SECURITY DEFINER fz_ function pins search_path to empty');
select is((select count(*)::int from pg_proc p cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.pronamespace = 'public'::regnamespace and p.proname like 'fz\_%'
              and p.proname not like 'fz\_test\_%' and p.proname <> 'fz_tid' and a.grantee = 0),
  0, 'no fz_ function has PUBLIC execute');

select * from finish();
rollback;
