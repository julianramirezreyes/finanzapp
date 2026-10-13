-- pgTAP: user provisioning and finanzapp_users access (C1.a; spec RPC-12, AUTH-1, AUTH-4, RLS-2).
-- Decision: JIT-only provisioning (parity with the Go middleware). No trigger on auth.users and no backfill,
-- because project BDJR is shared with other apps. Covers: absence of trigger/backfill, fz_ensure_current_user,
-- finanzapp_users read policy (own + partner) and the column-level grants.
begin;
select plan(44);

-- Fixed ids: a5/a6/a8 plain auth users, e1/e2 email collision, c5 ensure user, d1..d5 access fixtures
-- (d1-d2 active household, d1-d3 pending, d4-d1 closed, d5 outsider).
-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_handle_new_user', 'fz_backfill_finanzapp_users')),
  0, 'no trigger function and no backfill function exist (JIT-only decision)');

select is((select count(*)::int from pg_trigger t
            where t.tgrelid = 'auth.users'::regclass and t.tgname = 'fz_on_auth_user_created'),
  0, 'trigger fz_on_auth_user_created does not exist on auth.users');

select is((select count(*)::int from pg_trigger t join pg_proc p on p.oid = t.tgfoid
                                      join pg_namespace n on n.oid = p.pronamespace
            where t.tgrelid = 'auth.users'::regclass and not t.tgisinternal
              and n.nspname = 'public' and p.proname like 'fz\_%'),
  0, 'no FinanzApp trigger of any kind on auth.users');

select ok(has_function_privilege('authenticated', 'public.fz_ensure_current_user()', 'execute')
          and not has_function_privilege('anon', 'public.fz_ensure_current_user()', 'execute')
          and not has_function_privilege('public', 'public.fz_ensure_current_user()', 'execute'),
  'fz_ensure_current_user is executable by authenticated only');

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = 'fz_ensure_current_user'
              and p.prosecdef and p.proconfig @> array['search_path=""']),
  1, 'fz_ensure_current_user is SECURITY DEFINER with search_path pinned to empty');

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

select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_users'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_users for anon, authenticated or PUBLIC');

select is((select count(*)::int from pg_policies
            where schemaname = 'public' and tablename = 'finanzapp_users'),
  2, 'finanzapp_users has exactly the two policies (select own/partner, update own)');

-- ---------------------------------------------------------------------------------------------
-- No provisioning on signup: creating an auth user (any app) creates no finanzapp_users row.
-- ---------------------------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a5', 'fz-prov-signup@example.test', '{"full_name":"Sofia Signup"}');
select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a5'),
  0, 'an auth signup creates no finanzapp_users row (no trigger)');

select lives_ok($$ insert into auth.users (id, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a8', '{}') $$,
  'signup without an email is untouched by FinanzApp');

-- ---------------------------------------------------------------------------------------------
-- fz_ensure_current_user: idempotent JIT provisioning on sign-in (Go middleware parity).
-- ---------------------------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000c5', 'fz-prov-ensure@example.test', '{"full_name":"Ensure Me"}'),
  ('00000000-0000-0000-0000-0000000000a6', 'fz-prov-noname@example.test', '{}');

select is((select count(*)::int from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000c5'),
  0, 'ensure user has no row before the call');

-- Email already owned by another profile id (finanzapp_users.email is UNIQUE, id is not an FK to auth.users).
insert into public.finanzapp_users (id, email, full_name) values
  ('00000000-0000-0000-0000-0000000000e1', 'fz-prov-collide@example.test', 'Original Owner');
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000e2', 'fz-prov-collide@example.test', '{"full_name":"Other Id"}');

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
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a6","role":"authenticated"}', true);
set local role authenticated;
select lives_ok($$ select public.fz_ensure_current_user() $$, 'ensure succeeds for a user without full_name');
reset role;
select is((select full_name from public.finanzapp_users where id = '00000000-0000-0000-0000-0000000000a6'),
  '', 'ensure stores the empty string when full_name is absent (Go scans it into a non-null string)');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a8","role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.fz_ensure_current_user() $$, 'FZ404', null,
  'ensure for an auth user without an email raises FZ404');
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
-- No trigger: profiles for the access fixtures are created explicitly.
insert into public.finanzapp_users (id, email, full_name)
  select id, email, raw_user_meta_data ->> 'full_name' from auth.users
   where id::text like '00000000-0000-0000-0000-0000000000d%';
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

select * from finish();
rollback;
