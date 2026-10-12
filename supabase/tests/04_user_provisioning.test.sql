-- pgTAP: user provisioning and finanzapp_users access (C1.a; spec RPC-12, AUTH-1, AUTH-4, RLS-2).
-- Covers: auth.users trigger (defensive, never raises), idempotent backfill, fz_ensure_current_user,
-- finanzapp_users read policy (own + partner) and the column-level grants.
begin;
select plan(56);

-- Fixed ids: S* signups, L legacy row, E1/E2 email collision, G* legacy auth users, H ensure user,
-- A/B/P/X/C access fixtures (A-B active household, A-P pending, A-X closed, C outsider).
-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'fz_handle_new_user'
              and p.prosecdef and p.prorettype = 'trigger'::regtype
              and p.proconfig @> array['search_path=""']),
  1, 'fz_handle_new_user exists: SECURITY DEFINER, returns trigger, search_path pinned to empty');

select is((select count(*)::int from pg_trigger t
            where t.tgrelid = 'auth.users'::regclass and t.tgname = 'fz_on_auth_user_created'
              and not t.tgisinternal and t.tgenabled = 'O'
              and (t.tgtype & 1) = 1      -- FOR EACH ROW
              and (t.tgtype & 2) = 0      -- AFTER (not BEFORE)
              and (t.tgtype & 4) <> 0),   -- INSERT
  1, 'trigger fz_on_auth_user_created is an enabled AFTER INSERT row trigger on auth.users');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_handle_new_user', 'fz_backfill_finanzapp_users')
              and (has_function_privilege('anon', p.oid, 'execute')
                or has_function_privilege('authenticated', p.oid, 'execute')
                or has_function_privilege('public', p.oid, 'execute'))),
  0, 'trigger function and backfill are not executable by anon, authenticated or PUBLIC');

select ok(has_function_privilege('authenticated', 'public.fz_ensure_current_user()', 'execute')
          and not has_function_privilege('anon', 'public.fz_ensure_current_user()', 'execute')
          and not has_function_privilege('public', 'public.fz_ensure_current_user()', 'execute'),
  'fz_ensure_current_user is executable by authenticated only');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_users'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['created_at', 'email', 'full_name', 'id'],
  'authenticated has column-level SELECT on exactly the four profile columns');

select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_users'
              and grantee = 'authenticated' and privilege_type = 'UPDATE'),
  array['full_name'],
  'authenticated has column-level UPDATE on full_name only');

select ok(not has_any_column_privilege('anon', 'public.finanzapp_users', 'select,insert,update,references'),
  'anon has no privilege (table or column level) on finanzapp_users');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'fz_shares_household_with'
              and p.prosecdef and p.provolatile = 's' and p.proconfig @> array['search_path=""']),
  1, 'fz_shares_household_with is SECURITY DEFINER, STABLE, search_path pinned');

-- ---------------------------------------------------------------------------------------------
-- Trigger behavior: a signup provisions exactly one finanzapp_users row.
-- ---------------------------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a5', 'fz-prov-signup@example.test', '{"full_name":"Sofia Signup"}');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a5'),
  1, 'new signup creates exactly one finanzapp_users row');
select is((select email from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a5'),
  'fz-prov-signup@example.test', 'provisioned row carries the auth email');
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a5'),
  'Sofia Signup', 'provisioned row carries full_name from raw_user_meta_data');

insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a6', 'fz-prov-noname@example.test', '{}');
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a6'),
  '', 'signup without full_name stores the empty string (Go scans full_name into a non-null string)');

-- An existing row (e.g. created earlier by the Go JIT middleware) is neither duplicated nor overwritten.
insert into public.finanzapp_users (id, email, full_name) values
  ('00000000-0000-0000-0000-0000000000a7', 'fz-prov-legacy@example.test', 'Legacy Name');
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a7', 'fz-prov-legacy@example.test', '{"full_name":"New Name"}');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a7'),
  1, 'existing row is not duplicated by the trigger');
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a7'),
  'Legacy Name', 'existing row is not overwritten by the trigger');

-- Email collision with a different id (finanzapp_users.email is UNIQUE, id is not an FK to auth.users):
-- the signup must still succeed and the original row stays untouched.
insert into public.finanzapp_users (id, email, full_name) values
  ('00000000-0000-0000-0000-0000000000e1', 'fz-prov-collide@example.test', 'Original Owner');
select lives_ok($$ insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000e2', 'fz-prov-collide@example.test', '{"full_name":"Other Id"}') $$,
  'signup with an email already used by another finanzapp_users id does not fail');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000e2'),
  0, 'colliding signup gets no row (ON CONFLICT DO NOTHING without target)');
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000e1'),
  'Original Owner', 'the original owner of the email is untouched');

-- A user without an email (e.g. another app's phone/anonymous signup) never fails and gets no row.
select lives_ok($$ insert into auth.users (id, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a8', '{}') $$,
  'signup without an email does not fail');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a8'),
  0, 'signup without an email creates no finanzapp_users row');

-- ---------------------------------------------------------------------------------------------
-- Backfill of auth users that predate the trigger. Idempotent.
-- ---------------------------------------------------------------------------------------------
-- Legacy users are simulated by dropping the row the trigger just created (auth.users is not ours to ALTER).
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000b5', 'fz-prov-g1@example.test', '{"full_name":"Legacy G1"}'),
  ('00000000-0000-0000-0000-0000000000b6', 'fz-prov-g2@example.test', '{}');
delete from public.finanzapp_users
 where id in ('00000000-0000-0000-0000-0000000000b5', '00000000-0000-0000-0000-0000000000b6');

select is((select count(*)::int from public.finanzapp_users
            where id in ('00000000-0000-0000-0000-0000000000b5', '00000000-0000-0000-0000-0000000000b6')),
  0, 'legacy auth users have no row before the backfill (no provisioning ran for them)');
select is(public.fz_backfill_finanzapp_users(), 2,
  'backfill inserts exactly the two missing users (email collision and email-less users are skipped)');
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000b5'),
  'Legacy G1', 'backfilled row carries full_name from raw_user_meta_data');
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000b6'),
  '', 'backfilled row without a name stores the empty string');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a8'),
  0, 'backfill skips users without an email');
select is(public.fz_backfill_finanzapp_users(), 0, 'running the backfill again inserts nothing (idempotent)');
select is((select count(*)::int from public.finanzapp_users
            where id in ('00000000-0000-0000-0000-0000000000b5', '00000000-0000-0000-0000-0000000000b6')),
  2, 'backfilled users are not duplicated by the second run');

-- ---------------------------------------------------------------------------------------------
-- fz_ensure_current_user: idempotent JIT fallback (Go middleware parity).
-- ---------------------------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000c5', 'fz-prov-ensure@example.test', '{"full_name":"Ensure Me"}');
delete from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000c5';

select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000c5'),
  0, 'ensure user has no row before the call');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000c5","role":"authenticated"}', true);
set local role authenticated;
select lives_ok($$ select public.fz_ensure_current_user() $$, 'authenticated user can ensure their own row');
reset role;
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000c5'),
  'Ensure Me', 'ensure creates the row from auth.users (name from metadata)');

update public.finanzapp_users set full_name = 'Changed' where id = '00000000-0000-0000-0000-0000000000c5';
set local role authenticated;
select lives_ok($$ select public.fz_ensure_current_user() $$, 'a second ensure call succeeds (idempotent)');
reset role;
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000c5'),
  'Changed', 'ensure does not overwrite an existing row');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000c5'),
  1, 'still exactly one row after repeated ensure calls');

select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_ensure_current_user() $$, 'FZ401', null, 'ensure without a session raises FZ401');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000ff","role":"authenticated"}', true);
select throws_ok($$ select public.fz_ensure_current_user() $$, 'FZ404', null,
  'ensure for a uid that has no auth.users row raises FZ404');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000e2","role":"authenticated"}', true);
select throws_ok($$ select public.fz_ensure_current_user() $$, 'FZ409', null,
  'ensure raises FZ409 when the email already belongs to another profile id');

reset role;
set local role anon;
select throws_ok($$ select public.fz_ensure_current_user() $$, '42501', null, 'anon cannot execute fz_ensure_current_user');
reset role;

-- ---------------------------------------------------------------------------------------------
-- finanzapp_users policies: own row + partner row, column-limited update.
-- A-B active household, A-P pending, A-X closed, C unrelated.
-- ---------------------------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000d1', 'fz-prov-a@example.test', '{"full_name":"User A"}'),
  ('00000000-0000-0000-0000-0000000000d2', 'fz-prov-b@example.test', '{"full_name":"User B"}'),
  ('00000000-0000-0000-0000-0000000000d3', 'fz-prov-p@example.test', '{"full_name":"User P"}'),
  ('00000000-0000-0000-0000-0000000000d4', 'fz-prov-x@example.test', '{"full_name":"User X"}'),
  ('00000000-0000-0000-0000-0000000000d5', 'fz-prov-c@example.test', '{"full_name":"User C"}');
insert into public.finanzapp_households (user_a_id, user_b_id, status) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000d2', 'active'),
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000d3', 'pending'),
  ('00000000-0000-0000-0000-0000000000d4', '00000000-0000-0000-0000-0000000000d1', 'closed');

-- SECURITY INVOKER helper (rolled back with the test): runs the UPDATE as the calling role, returns affected rows.
create function public.fz_test_rename(p_id uuid, p_name text) returns integer
language plpgsql as $$
declare n integer;
begin
  update public.finanzapp_users set full_name = p_name where id = p_id;
  get diagnostics n = row_count;
  return n;
end $$;
grant execute on function public.fz_test_rename(uuid, text) to authenticated;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000d1","role":"authenticated"}', true);
set local role authenticated;

select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000d1'),
  1, 'A reads their own profile');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000d5'),
  0, 'A cannot read an unrelated user profile (AUTH-4)');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000d2'),
  1, 'A reads the active household partner profile');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000d3'),
  1, 'A reads the pending invitee profile');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000d4'),
  0, 'A cannot read a profile that only shares a closed household');
select is((select count(*)::int from public.finanzapp_users), 3,
  'A sees exactly self, partner and pending invitee among all rows (no other profile leaks)');
select ok(not public.fz_shares_household_with(null), 'fz_shares_household_with(null) is false');

select is(public.fz_test_rename('00000000-0000-0000-0000-0000000000d1', 'A Renamed'),
  1, 'A updates their own full_name');
select is(public.fz_test_rename('00000000-0000-0000-0000-0000000000d2', 'Hacked'),
  0, 'A cannot update the partner profile (0 rows, RLS)');
select throws_ok($$ update public.finanzapp_users set email = 'x@example.test'
                     where id = '00000000-0000-0000-0000-0000000000d1' $$,
  '42501', null, 'A cannot update email (no column grant)');
select throws_ok($$ update public.finanzapp_users set id = gen_random_uuid()
                     where id = '00000000-0000-0000-0000-0000000000d1' $$,
  '42501', null, 'A cannot update id (no column grant)');
select throws_ok($$ insert into public.finanzapp_users (id, email) values (gen_random_uuid(), 'fz-prov-ins@example.test') $$,
  '42501', null, 'authenticated cannot insert profiles directly');
select throws_ok($$ delete from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000d1' $$,
  '42501', null, 'authenticated cannot delete profiles');

-- B sees A (symmetric partner access) and did not get renamed.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000d2","role":"authenticated"}', true);
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000d1'),
  'A Renamed', 'B reads the partner profile (symmetric)');
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000d2'),
  'User B', 'B profile was not touched by A');

-- C (outsider) sees only themselves.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000d5","role":"authenticated"}', true);
select is((select count(*)::int from public.finanzapp_users), 1, 'an unrelated user sees only their own profile');

-- anon is denied.
reset role;
set local role anon;
select throws_ok($$ select id from public.finanzapp_users $$, '42501', null, 'anon cannot select finanzapp_users');
select throws_ok($$ update public.finanzapp_users set full_name = 'x' $$, '42501', null, 'anon cannot update finanzapp_users');
reset role;

-- ---------------------------------------------------------------------------------------------
-- Failure path: the trigger must never raise, even when the insert itself fails.
-- A CHECK constraint that rejects one email simulates a broken finanzapp_users definition.
-- ---------------------------------------------------------------------------------------------
alter table public.finanzapp_users
  add constraint fz_prov_test_boom check (email <> 'fz-prov-boom@example.test');
select lives_ok($$ insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000f1', 'fz-prov-boom@example.test', '{}') $$,
  'trigger swallows an insert failure: another app signup can never be broken by it');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000f1'),
  0, 'the failed provisioning left no partial row');
alter table public.finanzapp_users drop constraint fz_prov_test_boom;

select * from finish();
rollback;
