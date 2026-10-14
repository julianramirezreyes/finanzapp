-- pgTAP: household membership lifecycle (C9.a slice 1; spec RLS-3, RLS-4, RLS-5, RPC-8, HH-1; design D5/D6).
-- Ports finanzapp-backend household_service.go + household_handler.go behind fz_get_my_household,
-- fz_request_household, fz_accept_household, fz_invite_household_member, fz_remove_household_member and
-- fz_close_household, and adds the SELECT policy + column grants on finanzapp_households (RPC-only writes).
--
-- Users: A (requester/admin), B (invitee), C (outsider / second invitee), D (requester of H2, later active elsewhere),
-- E (requester of a second pending request to A, owner of the orphan/closed fixtures), G (partner of D elsewhere).
-- Covers: request (pending visible to both parties, unknown email, blank, self, duplicate pending either direction,
-- requester already active), accept (invitee only: stranger and requester denied, not-pending denied, double
-- accept, single-active-household FZ409 from either side), remove (A removes B, B leaves, admin cannot leave,
-- outsider denied, what remains), invite (admin only, full, unknown, self, closed, active-elsewhere, status-dependent
-- semantics), close (admin only, active only, releases the rule), outsider / pending / removed / closed access to
-- household data through the existing RLS policies, cross-household isolation, spoofed identity impossible, direct
-- DML denied, anon and unauthenticated denial, and the SECURITY DEFINER catalog discipline.
begin;
select plan(124);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000021' || s)::uuid $$;
create function public.fz_test_as(p_user uuid) returns void language sql as
$$ select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', p_user), true) $$;
-- status/user_a/user_b/closed flag of a household (superuser view, for assertions).
create function public.fz_test_hh(p_id uuid) returns text
language sql stable security definer set search_path = '' as
$$ select h.status || '/' || h.user_a_id || '/' || coalesce(h.user_b_id::text, 'null') || '/' || (h.closed_at is not null)
     from public.finanzapp_households h where h.id = p_id $$;
create function public.fz_test_hh_count() returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_households $$;
-- Households of the caller visible through the policy.
create function public.fz_test_visible(p_id uuid) returns integer language sql stable as
$$ select count(*)::int from public.finanzapp_households where id = p_id $$;
create function public.fz_test_budgets(p_hh uuid) returns integer language sql stable as
$$ select count(*)::int from public.finanzapp_budgets where household_id = p_hh $$;
create function public.fz_test_txs(p_hh uuid) returns integer language sql stable as
$$ select count(*)::int from public.finanzapp_transactions where household_id = p_hh $$;
grant execute on function public.fz_tid(text), public.fz_test_as(uuid), public.fz_test_hh(uuid), public.fz_test_hh_count(),
  public.fz_test_visible(uuid), public.fz_test_budgets(uuid), public.fz_test_txs(uuid) to authenticated, anon;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-hh-a@example.test', 'Hh A'),
  (public.fz_tid('b1'), 'fz-hh-b@example.test', 'Hh B'),
  (public.fz_tid('c1'), 'fz-hh-c@example.test', 'Hh C'),
  (public.fz_tid('d1'), 'fz-hh-d@example.test', 'Hh D'),
  (public.fz_tid('e1'), 'fz-hh-e@example.test', 'Hh E'),
  (public.fz_tid('91'), 'fz-hh-g@example.test', 'Hh G');
insert into public.finanzapp_accounts (id, user_id, name, type, balance, display_order) values
  (public.fz_tid('a2'), public.fz_tid('a1'), 'A cash', 'cash', 100, 1),
  (public.fz_tid('b2'), public.fz_tid('b1'), 'B cash', 'cash', 200, 1);
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context) values
  (public.fz_tid('b3'), public.fz_tid('b2'), 5, 'expense', 'Food', 'B personal', '2026-02-01T12:00:00Z', 'personal');

create temp table fz_ids (k text primary key, id uuid);
create temp table fz_res (k text primary key, v jsonb);
grant all on fz_ids, fz_res to authenticated;

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_get_my_household', 'fz_request_household', 'fz_accept_household',
                                'fz_invite_household_member', 'fz_remove_household_member', 'fz_close_household')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  6, 'the 6 household RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public'
              and p.proname in ('fz_get_my_household', 'fz_request_household', 'fz_accept_household',
                                'fz_invite_household_member', 'fz_remove_household_member', 'fz_close_household')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no household function has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_get_my_household', 'fz_request_household', 'fz_accept_household',
                                'fz_invite_household_member', 'fz_remove_household_member', 'fz_close_household')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%' or arg ilike '%requester%')),
  0, 'no household RPC takes a caller identity parameter (remove takes the TARGET member id only)');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_households'),
  1, 'finanzapp_households has exactly one policy (select as a party of the household)');
select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_households'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['closed_at', 'created_at', 'id', 'status', 'user_a_id', 'user_b_id'],
  'authenticated has column-level SELECT on every household column');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_households', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_households', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_households (RPC only)');
select ok(not has_any_column_privilege('anon', 'public.finanzapp_households', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_households', 'delete'),
  'anon has no privilege on finanzapp_households');
select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_households'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_households for anon, authenticated or PUBLIC');

-- ---------------------------------------------------------------------------------------------
-- Anon and unauthenticated callers.
-- ---------------------------------------------------------------------------------------------
set local role anon;
select throws_ok($$ select public.fz_get_my_household() $$, '42501', null, 'anon cannot call fz_get_my_household');
select throws_ok($$ select public.fz_request_household('x@example.test') $$, '42501', null, 'anon cannot call fz_request_household');
select throws_ok(format($$ select public.fz_accept_household('%s') $$, public.fz_tid('f1')), '42501', null, 'anon cannot call fz_accept_household');
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'x@example.test') $$, public.fz_tid('f1')), '42501', null,
  'anon cannot call fz_invite_household_member');
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, public.fz_tid('f1'), public.fz_tid('a1')), '42501', null,
  'anon cannot call fz_remove_household_member');
select throws_ok(format($$ select public.fz_close_household('%s') $$, public.fz_tid('f1')), '42501', null, 'anon cannot call fz_close_household');
select throws_ok($$ select count(*) from public.finanzapp_households $$, '42501', null, 'anon cannot read finanzapp_households');
reset role;

-- A role without a user (no sub claim): every RPC raises FZ401 and nothing is written.
set local role authenticated;
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok($$ select public.fz_get_my_household() $$, 'FZ401', 'Tu sesión expiró. Inicia sesión de nuevo', 'no session: fz_get_my_household raises FZ401');
select throws_ok($$ select public.fz_request_household('fz-hh-b@example.test') $$, 'FZ401', null, 'no session: fz_request_household raises FZ401');
select throws_ok(format($$ select public.fz_accept_household('%s') $$, public.fz_tid('f1')), 'FZ401', null, 'no session: fz_accept_household raises FZ401');
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'x@example.test') $$, public.fz_tid('f1')), 'FZ401', null,
  'no session: fz_invite_household_member raises FZ401');
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, public.fz_tid('f1'), public.fz_tid('a1')), 'FZ401', null,
  'no session: fz_remove_household_member raises FZ401');
select throws_ok(format($$ select public.fz_close_household('%s') $$, public.fz_tid('f1')), 'FZ401', null, 'no session: fz_close_household raises FZ401');
select is(public.fz_test_hh_count(), 0, 'nothing was written without a session');

-- ---------------------------------------------------------------------------------------------
-- Request: A invites B by email.
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('a1'));
select ok(public.fz_get_my_household() is null, 'A has no household yet (null, not an error)');
select throws_ok($$ select public.fz_request_household('nobody@example.test') $$, 'FZ404', 'No existe un usuario con ese correo',
  'request to an unknown email raises FZ404');
select throws_ok($$ select public.fz_request_household('   ') $$, 'FZ400', 'El correo es obligatorio', 'request with a blank email raises FZ400');
select throws_ok($$ select public.fz_request_household(null) $$, 'FZ400', null, 'request with a null email raises FZ400');
select throws_ok($$ select public.fz_request_household('fz-hh-a@example.test') $$, 'FZ400', 'No puedes crear un hogar contigo mismo',
  'request to yourself raises FZ400');
select is(public.fz_test_hh_count(), 0, 'rejected requests created no household');

insert into fz_res select 'r1', public.fz_request_household('fz-hh-b@example.test');
insert into fz_ids select 'h1', (v ->> 'id')::uuid from fz_res where k = 'r1';
select is((select v ->> 'status' from fz_res where k = 'r1'), 'pending', 'the request creates a pending household');
select is(public.fz_test_hh((select id from fz_ids where k = 'h1')),
  format('pending/%s/%s/false', public.fz_tid('a1'), public.fz_tid('b1')),
  'the requester is user_a (auth.uid()) and the invitee is user_b; nothing is closed');
select is((select v ->> 'user_a_email' from fz_res where k = 'r1') || '/' || (select v ->> 'user_b_email' from fz_res where k = 'r1'),
  'fz-hh-a@example.test/fz-hh-b@example.test', 'the response carries both emails');
select throws_ok($$ select public.fz_request_household('fz-hh-b@example.test') $$, 'FZ409',
  'Ya existe una invitación pendiente con este usuario', 'a second pending request to the same user raises FZ409');
select is(public.fz_test_hh_count(), 1, 'the duplicate request created no row');

select is(public.fz_get_my_household() ->> 'id', (select id::text from fz_ids where k = 'h1'), 'A sees the pending household');
select is(public.fz_get_my_household() ->> 'status', 'pending', 'A sees it as pending');
select is(public.fz_test_visible((select id from fz_ids where k = 'h1')), 1, 'A sees the pending row through the policy');

-- B: sees the invitation, cannot duplicate it in the other direction.
select public.fz_test_as(public.fz_tid('b1'));
select is(public.fz_get_my_household() ->> 'id', (select id::text from fz_ids where k = 'h1'), 'B (invitee) sees the pending household');
select is(public.fz_get_my_household() ->> 'user_a_email', 'fz-hh-a@example.test', 'B sees the requester email');
select is(public.fz_test_visible((select id from fz_ids where k = 'h1')), 1, 'B sees the pending row through the policy');
select throws_ok($$ select public.fz_request_household('fz-hh-a@example.test') $$, 'FZ409',
  'Ya existe una invitación pendiente con este usuario', 'a request in the opposite direction while one is pending raises FZ409');

-- C: outsider sees nothing and cannot act.
select public.fz_test_as(public.fz_tid('c1'));
select ok(public.fz_get_my_household() is null, 'C (outsider) has no household');
select is(public.fz_test_visible((select id from fz_ids where k = 'h1')), 0, 'C does not see the pending row');
select throws_ok(format($$ select public.fz_accept_household('%s') $$, (select id from fz_ids where k = 'h1')), 'FZ403',
  'No tienes acceso a este hogar', 'a stranger cannot accept an invitation');
select throws_ok(format($$ select public.fz_accept_household('%s') $$, public.fz_tid('99')), 'FZ403',
  'No tienes acceso a este hogar', 'accepting a nonexistent household raises the same FZ403 (no existence leak)');
select is(public.fz_test_hh((select id from fz_ids where k = 'h1')), format('pending/%s/%s/false', public.fz_tid('a1'), public.fz_tid('b1')),
  'the household is unchanged after the stranger attempts');

-- Accept: the requester cannot accept their own request (AUTHORIZATION DELTA vs Go); the invitee can.
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_accept_household('%s') $$, (select id from fz_ids where k = 'h1')), 'FZ403',
  'Solo la persona invitada puede aceptar la invitación', 'the requester cannot accept their own request');
select is((select split_part(public.fz_test_hh((select id from fz_ids where k = 'h1')), '/', 1)), 'pending', 'still pending after the requester attempt');

select public.fz_test_as(public.fz_tid('b1'));
select lives_ok(format($$ select public.fz_accept_household('%s') $$, (select id from fz_ids where k = 'h1')), 'the invitee accepts');
select is(public.fz_test_hh((select id from fz_ids where k = 'h1')), format('active/%s/%s/false', public.fz_tid('a1'), public.fz_tid('b1')),
  'the household is active with both members');
select throws_ok(format($$ select public.fz_accept_household('%s') $$, (select id from fz_ids where k = 'h1')), 'FZ409',
  'El hogar no está pendiente', 'a second accept is denied (Go: household is not pending)');
select is(public.fz_get_my_household() ->> 'status', 'active', 'B sees the active household');

-- Direct DML on the table is not possible for the client, even as an active member.
select throws_ok(format($$ update public.finanzapp_households set status = 'closed' where id = '%s' $$, (select id from fz_ids where k = 'h1')),
  '42501', null, 'a member cannot update a household directly');
select throws_ok(format($$ insert into public.finanzapp_households (user_a_id, status) values ('%s', 'active') $$, public.fz_tid('b1')),
  '42501', null, 'a client cannot insert a household directly');
select throws_ok(format($$ delete from public.finanzapp_households where id = '%s' $$, (select id from fz_ids where k = 'h1')),
  '42501', null, 'a client cannot delete a household directly');

-- ---------------------------------------------------------------------------------------------
-- Household data: the existing policies rely on ACTIVE membership only.
-- ---------------------------------------------------------------------------------------------
reset role;
insert into public.finanzapp_budgets (id, user_id, household_id, category, amount, period, display_order, is_archived)
  select public.fz_tid('b4'), public.fz_tid('a1'), id, 'Casa', 1000, 'monthly', 0, false from fz_ids where k = 'h1';
insert into public.finanzapp_transactions (id, account_id, amount, type, category, description, date, context, household_id)
  select public.fz_tid('b5'), public.fz_tid('a2'), 7, 'expense', 'Home', 'shared', '2026-02-02T12:00:00Z', 'household', id from fz_ids where k = 'h1';
set local role authenticated;

select public.fz_test_as(public.fz_tid('a1'));
select is(public.fz_test_budgets((select id from fz_ids where k = 'h1')) || '/' || public.fz_test_txs((select id from fz_ids where k = 'h1')), '1/1',
  'A (active member) sees the household budget and transaction');
select public.fz_test_as(public.fz_tid('b1'));
select is(public.fz_test_budgets((select id from fz_ids where k = 'h1')) || '/' || public.fz_test_txs((select id from fz_ids where k = 'h1')), '1/1',
  'B (active member) sees the household budget and transaction');
select public.fz_test_as(public.fz_tid('c1'));
select is(public.fz_test_budgets((select id from fz_ids where k = 'h1')) || '/' || public.fz_test_txs((select id from fz_ids where k = 'h1')), '0/0',
  'C (outsider) sees no household budget or transaction');

-- ---------------------------------------------------------------------------------------------
-- Pending household H2 (D invites C): the invitee sees the invitation, never its data.
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('d1'));
insert into fz_res select 'r2', public.fz_request_household('fz-hh-c@example.test');
insert into fz_ids select 'h2', (v ->> 'id')::uuid from fz_res where k = 'r2';
reset role;
insert into public.finanzapp_budgets (id, user_id, household_id, category, amount, period, display_order, is_archived)
  select public.fz_tid('b6'), public.fz_tid('d1'), id, 'Pending home', 500, 'monthly', 0, false from fz_ids where k = 'h2';
set local role authenticated;

select public.fz_test_as(public.fz_tid('c1'));
select is(public.fz_test_visible((select id from fz_ids where k = 'h2')) || '/' || public.fz_test_budgets((select id from fz_ids where k = 'h2')), '1/0',
  'C (pending invitee) sees the invitation row but none of the household budgets');
select public.fz_test_as(public.fz_tid('d1'));
select is(public.fz_test_visible((select id from fz_ids where k = 'h2')) || '/' || public.fz_test_budgets((select id from fz_ids where k = 'h2')), '1/0',
  'D (requester of a pending household) sees the row but none of the household budgets');

-- ---------------------------------------------------------------------------------------------
-- Single active household (RLS-4): FZ409 through the RPCs, Spanish message, nothing changes.
-- ---------------------------------------------------------------------------------------------
-- E invites A (E is free, A is already active in H1): allowed at request time (no leak of A's state) ...
select public.fz_test_as(public.fz_tid('e1'));
insert into fz_res select 'r3', public.fz_request_household('fz-hh-a@example.test');
insert into fz_ids select 'h3', (v ->> 'id')::uuid from fz_res where k = 'r3';
select is(public.fz_test_hh((select id from fz_ids where k = 'h3')), format('pending/%s/%s/false', public.fz_tid('e1'), public.fz_tid('a1')),
  'a request to a user who is active elsewhere is accepted as pending');
-- ... and fails when A tries to accept it.
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_accept_household('%s') $$, (select id from fz_ids where k = 'h3')), 'FZ409',
  'Uno de los integrantes ya pertenece a otro hogar activo', 'A (active in H1) cannot accept a second household: FZ409 in Spanish');
select is(public.fz_test_hh((select id from fz_ids where k = 'h3')), format('pending/%s/%s/false', public.fz_tid('e1'), public.fz_tid('a1')),
  'the second household stays pending after the failed accept');
select is(public.fz_get_my_household() ->> 'id', (select id::text from fz_ids where k = 'h1'),
  'A with an active and a pending household sees the ACTIVE one');
select is(public.fz_test_visible((select id from fz_ids where k = 'h1')) + public.fz_test_visible((select id from fz_ids where k = 'h3')), 2,
  'A sees both rows (party of both) through the policy');
select throws_ok($$ select public.fz_request_household('fz-hh-d@example.test') $$, 'FZ409', 'Ya perteneces a un hogar activo',
  'A cannot request a new household while active in one (DELTA vs Go, which failed later at accept)');
select public.fz_test_as(public.fz_tid('b1'));
select throws_ok($$ select public.fz_request_household('fz-hh-d@example.test') $$, 'FZ409', 'Ya perteneces a un hogar activo',
  'B cannot request a new household while active in one');

-- D becomes active elsewhere (fixture), then C cannot accept D's pending invitation: the REQUESTER is the busy one.
reset role;
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f4'), public.fz_tid('d1'), public.fz_tid('91'), 'active');
set local role authenticated;
select public.fz_test_as(public.fz_tid('c1'));
select throws_ok(format($$ select public.fz_accept_household('%s') $$, (select id from fz_ids where k = 'h2')), 'FZ409',
  'Uno de los integrantes ya pertenece a otro hogar activo', 'C cannot accept when the requester D is already active elsewhere');
select is(split_part(public.fz_test_hh((select id from fz_ids where k = 'h2')), '/', 1), 'pending', 'H2 stays pending');

-- ---------------------------------------------------------------------------------------------
-- Remove member (Go: A removes B, B leaves; the household and its status remain).
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('c1'));
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, (select id from fz_ids where k = 'h1'), public.fz_tid('b1')),
  'FZ403', 'No tienes acceso a este hogar', 'an outsider cannot remove a member');
select public.fz_test_as(public.fz_tid('b1'));
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, (select id from fz_ids where k = 'h1'), public.fz_tid('a1')),
  'FZ403', 'Acción no autorizada', 'a member cannot remove the admin');
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, (select id from fz_ids where k = 'h1'), public.fz_tid('a1')),
  'FZ400', 'El administrador no puede salir del hogar; ciérralo en su lugar', 'the admin cannot leave');
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, (select id from fz_ids where k = 'h1'), public.fz_tid('c1')),
  'FZ403', 'Acción no autorizada', 'the admin cannot remove somebody who is not a member');
select is(public.fz_test_hh((select id from fz_ids where k = 'h1')), format('active/%s/%s/false', public.fz_tid('a1'), public.fz_tid('b1')),
  'rejected removals changed nothing');

select lives_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, (select id from fz_ids where k = 'h1'), public.fz_tid('b1')),
  'A removes B');
select is(public.fz_test_hh((select id from fz_ids where k = 'h1')), format('active/%s/null/false', public.fz_tid('a1')),
  'the household stays active with user_b empty (Go parity)');
select is(public.fz_test_budgets((select id from fz_ids where k = 'h1')) || '/' || public.fz_test_txs((select id from fz_ids where k = 'h1')), '1/1',
  'A keeps the household data (nothing is deleted on removal)');
select public.fz_test_as(public.fz_tid('b1'));
select ok(public.fz_get_my_household() is null, 'B (removed) has no household');
select is(public.fz_test_visible((select id from fz_ids where k = 'h1')), 0, 'B no longer sees the household row');
select is(public.fz_test_budgets((select id from fz_ids where k = 'h1')) || '/' || public.fz_test_txs((select id from fz_ids where k = 'h1')), '0/0',
  'B (removed) sees no household budget or transaction, immediately');
select is((select count(*)::int from public.finanzapp_accounts where id = public.fz_tid('b2')) +
          (select count(*)::int from public.finanzapp_transactions where id = public.fz_tid('b3')), 2,
  'B keeps their personal account and transaction');
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, (select id from fz_ids where k = 'h1'), public.fz_tid('b1')),
  'FZ403', 'No tienes acceso a este hogar', 'B cannot leave again (no longer a member)');
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-b@example.test') $$, (select id from fz_ids where k = 'h1')),
  'FZ403', 'No tienes acceso a este hogar', 'a removed member cannot invite');
select throws_ok(format($$ select public.fz_close_household('%s') $$, (select id from fz_ids where k = 'h1')),
  'FZ403', null, 'a removed member cannot close');

-- ---------------------------------------------------------------------------------------------
-- Invite (Go: admin only, household must have a free slot; the user is attached directly).
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'nobody@example.test') $$, (select id from fz_ids where k = 'h1')),
  'FZ404', 'No existe un usuario con ese correo', 'invite of an unknown email raises FZ404');
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-a@example.test') $$, (select id from fz_ids where k = 'h1')),
  'FZ400', 'No puedes invitarte a ti mismo', 'the admin cannot invite themself');
select throws_ok(format($$ select public.fz_invite_household_member('%s', '') $$, (select id from fz_ids where k = 'h1')),
  'FZ400', 'El correo es obligatorio', 'invite with a blank email raises FZ400');
-- D is active in H4: the trigger rule surfaces through the RPC, nothing changes.
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-d@example.test') $$, (select id from fz_ids where k = 'h1')),
  'FZ409', 'Uno de los integrantes ya pertenece a otro hogar activo', 'inviting a user who is active elsewhere raises FZ409');
select is(public.fz_test_hh((select id from fz_ids where k = 'h1')), format('active/%s/null/false', public.fz_tid('a1')), 'the slot is still empty after the failures');
select lives_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-b@example.test') $$, (select id from fz_ids where k = 'h1')),
  'A invites B back into the active household');
select is(public.fz_test_hh((select id from fz_ids where k = 'h1')), format('active/%s/%s/false', public.fz_tid('a1'), public.fz_tid('b1')),
  'on an ACTIVE household the invited user becomes a member directly (Go parity, no accept step)');
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-c@example.test') $$, (select id from fz_ids where k = 'h1')),
  'FZ409', 'El hogar ya está completo', 'inviting into a full household raises FZ409');
select public.fz_test_as(public.fz_tid('b1'));
select is(public.fz_test_budgets((select id from fz_ids where k = 'h1')) || '/' || public.fz_test_txs((select id from fz_ids where k = 'h1')), '1/1',
  'B sees the household data again as a member');
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-c@example.test') $$, (select id from fz_ids where k = 'h1')),
  'FZ403', 'Solo el administrador puede invitar miembros', 'a non-admin member cannot invite');
select public.fz_test_as(public.fz_tid('c1'));
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-c@example.test') $$, (select id from fz_ids where k = 'h1')),
  'FZ403', 'No tienes acceso a este hogar', 'an outsider cannot invite');

-- Status-dependent semantics: a PENDING household with an empty slot keeps the invitee pending; a CLOSED one refuses.
reset role;
insert into public.finanzapp_households (id, user_a_id, user_b_id, status, created_at) values
  (public.fz_tid('f5'), public.fz_tid('e1'), null, 'pending', now() + interval '1 hour'),
  (public.fz_tid('f6'), public.fz_tid('e1'), null, 'closed', now() - interval '1 hour');
set local role authenticated;
select public.fz_test_as(public.fz_tid('e1'));
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-c@example.test') $$, public.fz_tid('f6')),
  'FZ409', 'El hogar está cerrado', 'inviting into a closed household raises FZ409 (DELTA vs Go)');
select lives_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-c@example.test') $$, public.fz_tid('f5')),
  'E re-invites into an orphan pending household');
select is(public.fz_test_hh(public.fz_tid('f5')), format('pending/%s/%s/false', public.fz_tid('e1'), public.fz_tid('c1')),
  'on a PENDING household the invitee stays pending (needs accept)');
select is(public.fz_get_my_household() ->> 'id', public.fz_tid('f5')::text,
  'E sees the most recent pending household (Go: ORDER BY created_at DESC)');
select public.fz_test_as(public.fz_tid('c1'));
select is((select count(*)::int from public.finanzapp_households where id = public.fz_tid('f5')), 1, 'C sees the invitation row');
select is(public.fz_get_my_household() ->> 'id', public.fz_tid('f5')::text, 'C sees the newest pending invitation');

-- ---------------------------------------------------------------------------------------------
-- Cross-household isolation: A (member of H1) has no power over H2 (D/C) or the fixtures.
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('a1'));
select throws_ok(format($$ select public.fz_accept_household('%s') $$, (select id from fz_ids where k = 'h2')), 'FZ403', null, 'A cannot accept H2');
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, (select id from fz_ids where k = 'h2'), public.fz_tid('c1')),
  'FZ403', null, 'A cannot remove from H2');
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-e@example.test') $$, (select id from fz_ids where k = 'h2')),
  'FZ403', null, 'A cannot invite into H2');
select throws_ok(format($$ select public.fz_close_household('%s') $$, public.fz_tid('f4')), 'FZ403', null, 'A cannot close H4');
select is(public.fz_test_visible((select id from fz_ids where k = 'h2')) + public.fz_test_visible(public.fz_tid('f4')) + public.fz_test_budgets((select id from fz_ids where k = 'h2')),
  0, 'A sees nothing of H2 or H4');
select is(split_part(public.fz_test_hh((select id from fz_ids where k = 'h2')), '/', 1) || '/' || split_part(public.fz_test_hh(public.fz_tid('f4')), '/', 1),
  'pending/active', 'the other households are unchanged');

-- ---------------------------------------------------------------------------------------------
-- Close (Go: admin only, active only, status closed + closed_at, nothing detached).
-- ---------------------------------------------------------------------------------------------
select public.fz_test_as(public.fz_tid('b1'));
select throws_ok(format($$ select public.fz_close_household('%s') $$, (select id from fz_ids where k = 'h1')), 'FZ403',
  'Solo el administrador puede cerrar el hogar', 'a non-admin member cannot close the household');
select public.fz_test_as(public.fz_tid('c1'));
select throws_ok(format($$ select public.fz_close_household('%s') $$, (select id from fz_ids where k = 'h1')), 'FZ403',
  'Solo el administrador puede cerrar el hogar', 'an outsider cannot close the household (Go: same 403)');
select throws_ok(format($$ select public.fz_close_household('%s') $$, public.fz_tid('99')), 'FZ403',
  'Solo el administrador puede cerrar el hogar', 'closing a nonexistent household raises the same FZ403');
select public.fz_test_as(public.fz_tid('e1'));
select throws_ok(format($$ select public.fz_close_household('%s') $$, (select id from fz_ids where k = 'h3')), 'FZ409',
  'El hogar no está activo', 'a pending household cannot be closed');
select is(split_part(public.fz_test_hh((select id from fz_ids where k = 'h1')), '/', 1), 'active', 'H1 is still active after the rejected closes');

select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_close_household('%s') $$, (select id from fz_ids where k = 'h1')), 'A closes the household');
select is(public.fz_test_hh((select id from fz_ids where k = 'h1')), format('closed/%s/%s/true', public.fz_tid('a1'), public.fz_tid('b1')),
  'status closed, closed_at set, members NOT detached');
select throws_ok(format($$ select public.fz_close_household('%s') $$, (select id from fz_ids where k = 'h1')), 'FZ409',
  'El hogar no está activo', 'closing twice is denied');
select throws_ok(format($$ select public.fz_remove_household_member('%s', '%s') $$, (select id from fz_ids where k = 'h1'), public.fz_tid('b1')),
  'FZ409', 'El hogar está cerrado', 'members cannot be removed from a closed household (DELTA vs Go)');
select throws_ok(format($$ select public.fz_invite_household_member('%s', 'fz-hh-c@example.test') $$, (select id from fz_ids where k = 'h1')),
  'FZ409', null, 'a closed household refuses invitations');
select is(public.fz_test_budgets((select id from fz_ids where k = 'h1')) || '/' || public.fz_test_txs((select id from fz_ids where k = 'h1')), '0/1',
  'A (closed household) loses the household budget; the transaction stays visible only through owning its account');
select is(public.fz_test_visible((select id from fz_ids where k = 'h1')), 1, 'A still sees the closed household row (history) as a former party');
select is(public.fz_get_my_household() ->> 'id', (select id::text from fz_ids where k = 'h3'),
  'after the close A sees the pending invitation, not the closed household (Go excludes closed)');
select public.fz_test_as(public.fz_tid('b1'));
select is(public.fz_test_budgets((select id from fz_ids where k = 'h1')) || '/' || public.fz_test_txs((select id from fz_ids where k = 'h1')), '0/0',
  'B (closed household) sees no household budget or transaction');
select ok(public.fz_get_my_household() is null, 'B has no household after the close');

-- The close released the rule: A can now accept the pending invitation from E.
select public.fz_test_as(public.fz_tid('a1'));
select lives_ok(format($$ select public.fz_accept_household('%s') $$, (select id from fz_ids where k = 'h3')),
  'after closing H1, A can accept the pending household H3');
select is(public.fz_test_hh((select id from fz_ids where k = 'h3')), format('active/%s/%s/false', public.fz_tid('e1'), public.fz_tid('a1')),
  'H3 is active with E and A');

-- Spoofed identity: the only identity is the JWT. Acting as A with the ids of other users inside the payload creates
-- rows owned by A, never by the ids supplied.
select public.fz_test_as(public.fz_tid('b1'));
insert into fz_res select 'r4', public.fz_request_household('fz-hh-c@example.test');
select is((select v ->> 'user_a_id' from fz_res where k = 'r4'), public.fz_tid('b1')::text, 'the new household is owned by the caller (auth.uid())');

select * from finish();
rollback;
