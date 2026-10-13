-- pgTAP: assets policy, grants and RPCs (C5.a part 2; spec RLS-2, RLS-5, SDA-6, RPC-13). Ports finanzapp-backend
-- asset_service.go: create / update validate value >= 0 before touching the table, update and delete are scoped to
-- the caller and are silent no-ops on a missing or foreign id (Go parity). Covers the owner-only SELECT policy,
-- no direct client writes, IDOR on update and delete, spoofed user_id impossible (no identity parameter), input
-- bounds that Go left to the database, anon denial and the SECURITY DEFINER catalog discipline.
begin;
select plan(69);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000014' || s)::uuid $$;
create function public.fz_test_asset(p_id uuid) returns text
language sql stable security definer set search_path = '' as
$$ select name || '/' || value || '/' || type || '/' || is_taxable || '/' || user_id
     from public.finanzapp_assets where id = p_id $$;
create function public.fz_test_asset_count(p_user uuid) returns integer
language sql stable security definer set search_path = '' as
$$ select count(*)::int from public.finanzapp_assets where user_id = p_user $$;
grant execute on function public.fz_tid(text), public.fz_test_asset(uuid), public.fz_test_asset_count(uuid) to authenticated;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-asset-a@example.test', 'Asset A'),
  (public.fz_tid('b1'), 'fz-asset-b@example.test', 'Asset B');
insert into public.finanzapp_assets (id, user_id, name, value, type, is_taxable, created_at, updated_at) values
  (public.fz_tid('e1'), public.fz_tid('a1'), 'Car', 50000000, 'vehicle', true, '2026-01-01', '2026-01-01'),
  (public.fz_tid('e2'), public.fz_tid('a1'), 'Flat', 300000000, 'real_estate', false, '2026-01-02', '2026-01-02'),
  (public.fz_tid('e3'), public.fz_tid('b1'), 'B bike', 1000000, 'vehicle', true, '2026-01-01', '2026-01-01');

-- ---------------------------------------------------------------------------------------------
-- Catalog and privilege checks (superuser).
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_create_asset', 'fz_update_asset', 'fz_delete_asset')
              and p.prosecdef and p.proconfig @> array['search_path=""']
              and has_function_privilege('authenticated', p.oid, 'execute')
              and not has_function_privilege('anon', p.oid, 'execute')),
  3, 'the 3 asset RPCs are SECURITY DEFINER, search_path pinned, executable by authenticated and not anon');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where n.nspname = 'public' and p.proname in ('fz_create_asset', 'fz_update_asset', 'fz_delete_asset')
              and a.grantee = 0 and a.privilege_type = 'EXECUTE'),
  0, 'no asset function has PUBLIC execute');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_create_asset', 'fz_update_asset', 'fz_delete_asset')
              and exists (select 1 from unnest(coalesce(p.proargnames, '{}')) as arg
                           where arg ilike '%user%' or arg ilike '%uid%' or arg ilike '%owner%')),
  0, 'no asset RPC takes a caller identity parameter');
select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_assets'),
  1, 'finanzapp_assets has exactly one policy (select own)');
select is((select array_agg(column_name::text order by column_name)
             from information_schema.column_privileges
            where table_schema = 'public' and table_name = 'finanzapp_assets'
              and grantee = 'authenticated' and privilege_type = 'SELECT'),
  array['created_at', 'id', 'is_taxable', 'name', 'type', 'updated_at', 'user_id', 'value'],
  'authenticated has column-level SELECT on every asset column');
select ok(not has_any_column_privilege('authenticated', 'public.finanzapp_assets', 'insert,update')
          and not has_table_privilege('authenticated', 'public.finanzapp_assets', 'delete'),
  'authenticated has no INSERT, UPDATE or DELETE on finanzapp_assets (RPC only)');
select ok(not has_any_column_privilege('anon', 'public.finanzapp_assets', 'select,insert,update,references')
          and not has_table_privilege('anon', 'public.finanzapp_assets', 'delete'),
  'anon has no privilege on finanzapp_assets');
select is((select count(*)::int from information_schema.table_privileges
            where table_schema = 'public' and table_name = 'finanzapp_assets'
              and grantee in ('anon', 'authenticated', 'PUBLIC')),
  0, 'no table-level grants on finanzapp_assets for anon, authenticated or PUBLIC');

-- ---------------------------------------------------------------------------------------------
-- Act as A: create.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
set local role authenticated;
create temp table fz_res (k text primary key, v jsonb);
grant all on fz_res to authenticated;

insert into fz_res select 'c1', public.fz_create_asset('Laptop', 4500000.5, 'other', true);
select is((select v ->> 'name' || '/' || (v ->> 'value') || '/' || (v ->> 'type') || '/' || (v ->> 'is_taxable') from fz_res where k = 'c1'),
  'Laptop/4500000.50/other/true', 'create returns the stored asset');
select is((select v ->> 'user_id' from fz_res where k = 'c1'), public.fz_tid('a1')::text, 'the owner is the caller (auth.uid())');
select ok((select v ? 'id' and v ? 'created_at' and v ? 'updated_at' from fz_res where k = 'c1'), 'create returns id and timestamps');
select is(public.fz_test_asset((select (v ->> 'id')::uuid from fz_res where k = 'c1')),
  'Laptop/4500000.50/other/true/' || public.fz_tid('a1'), 'the row was written for the caller');
select is((select (public.fz_create_asset('No flag', 1, 'other') ->> 'is_taxable')), 'false', 'is_taxable defaults to false when omitted (Go: absent bool)');
select is((select (public.fz_create_asset('Zero', 0, 'other', true) ->> 'value')), '0.00', 'value 0 is allowed (value >= 0)');
select is((select (public.fz_create_asset('', 1, '', true) ->> 'name')), '', 'empty name and type are accepted (Go does not validate them)');

select throws_ok($$ select public.fz_create_asset('Neg', -1, 'other', true) $$, 'FZ400', null, 'a negative value raises FZ400');
select throws_ok($$ select public.fz_create_asset('Neg', -0.01, 'other', true) $$, 'FZ400', null, 'a tiny negative value raises FZ400');
select throws_ok($$ select public.fz_create_asset('Nul', null, 'other', true) $$, 'FZ400', null, 'a null value raises FZ400');
select throws_ok($$ select public.fz_create_asset(null, 1, 'other', true) $$, 'FZ400', null, 'a null name raises FZ400');
select throws_ok($$ select public.fz_create_asset('X', 1, null, true) $$, 'FZ400', null, 'a null type raises FZ400');
select throws_ok(format($$ select public.fz_create_asset('%s', 1, 'other', true) $$, repeat('x', 256)), 'FZ400', null, 'a 256 char name raises FZ400');
select lives_ok(format($$ select public.fz_create_asset('%s', 1, 'other', true) $$, repeat('x', 255)), 'a 255 char name is accepted');
select throws_ok(format($$ select public.fz_create_asset('X', 1, '%s', true) $$, repeat('t', 51)), 'FZ400', null, 'a 51 char type raises FZ400');
select throws_ok($$ select public.fz_create_asset('Big', 10000000000000, 'other', true) $$, 'FZ400', null, 'a value of 10^13 (overflow of numeric(15,2)) raises FZ400');
select lives_ok($$ select public.fz_create_asset('Max', 9999999999999.99, 'other', true) $$, 'the largest storable value is accepted');
select throws_ok($$ select public.fz_create_asset('NaN', 'NaN'::numeric, 'other', true) $$, 'FZ400', null, 'NaN raises FZ400');
select is(public.fz_test_asset_count(public.fz_tid('a1')), 2 + 6, 'rejected creates wrote nothing (2 fixtures + Laptop, No flag, Zero, empty, 255 chars, Max)');

-- ---------------------------------------------------------------------------------------------
-- Reads: owner only, no direct client writes.
-- ---------------------------------------------------------------------------------------------
select is((select count(*)::int from public.finanzapp_assets), 8, 'A reads exactly their 8 assets');
select is((select count(*)::int from public.finanzapp_assets where user_id = public.fz_tid('b1')), 0, 'A reading B assets by user_id gets zero rows');
select is((select count(*)::int from public.finanzapp_assets where id = public.fz_tid('e3')), 0, 'A cannot read B asset by id');
select is((select array_agg(name::text order by created_at desc, name) from public.finanzapp_assets where name in ('Car', 'Flat')),
  array['Flat', 'Car']::text[], 'created_at DESC ordering is available to the client');
select throws_ok(format($$ insert into public.finanzapp_assets (id, user_id, name, value, type) values (gen_random_uuid(), '%s', 'Direct', 1, 'other') $$,
                        public.fz_tid('a1')), '42501', null, 'direct INSERT is denied');
select throws_ok(format($$ update public.finanzapp_assets set value = 1 where id = '%s' $$, public.fz_tid('e1')),
  '42501', null, 'direct UPDATE is denied');
select throws_ok(format($$ delete from public.finanzapp_assets where id = '%s' $$, public.fz_tid('e1')),
  '42501', null, 'direct DELETE is denied');
select is(public.fz_test_asset(public.fz_tid('e1')), 'Car/50000000.00/vehicle/true/' || public.fz_tid('a1'), 'the asset is unchanged after the denied writes');

-- ---------------------------------------------------------------------------------------------
-- Update.
-- ---------------------------------------------------------------------------------------------
insert into fz_res select 'u1', public.fz_update_asset(public.fz_tid('e1'), 'Car 2', 45000000, 'vehicle', false);
select is((select v ->> 'name' || '/' || (v ->> 'value') || '/' || (v ->> 'is_taxable') from fz_res where k = 'u1'),
  'Car 2/45000000.00/false', 'update returns the new values');
select is(public.fz_test_asset(public.fz_tid('e1')), 'Car 2/45000000.00/vehicle/false/' || public.fz_tid('a1'), 'update stored all fields and kept the owner');
select ok((select updated_at > '2026-01-01'::timestamptz and created_at = '2026-01-01'::timestamptz
             from public.finanzapp_assets where id = public.fz_tid('e1')), 'updated_at moved forward and created_at is untouched');
select throws_ok(format($$ select public.fz_update_asset('%s', 'Car 3', -5, 'vehicle', true) $$, public.fz_tid('e1')),
  'FZ400', null, 'update with a negative value raises FZ400');
select throws_ok(format($$ select public.fz_update_asset('%s', null, 5, 'vehicle', true) $$, public.fz_tid('e1')),
  'FZ400', null, 'update with a null name raises FZ400');
select is(public.fz_test_asset(public.fz_tid('e1')), 'Car 2/45000000.00/vehicle/false/' || public.fz_tid('a1'), 'rejected updates left the asset unchanged');
select lives_ok(format($$ select public.fz_update_asset('%s', 'Zero', 0, 'vehicle', true) $$, public.fz_tid('e1')), 'update to value 0 is allowed');

-- IDOR: Go scopes the UPDATE to the caller, so a foreign or missing id is a silent no-op.
select is(public.fz_update_asset(public.fz_tid('e3'), 'Stolen', 1, 'other', true), null, 'updating B asset returns null (no row matched)');
select is(public.fz_test_asset(public.fz_tid('e3')), 'B bike/1000000.00/vehicle/true/' || public.fz_tid('b1'), 'B asset is unchanged');
select is(public.fz_update_asset(public.fz_tid('99'), 'Ghost', 1, 'other', true), null, 'updating a missing asset returns null');
select is(public.fz_update_asset(null, 'Ghost', 1, 'other', true), null, 'updating a null id returns null');

-- ---------------------------------------------------------------------------------------------
-- Delete.
-- ---------------------------------------------------------------------------------------------
select lives_ok(format($$ select public.fz_delete_asset('%s') $$, public.fz_tid('e2')), 'A deletes their asset');
select is(public.fz_test_asset(public.fz_tid('e2')), null, 'the asset is gone');
select lives_ok(format($$ select public.fz_delete_asset('%s') $$, public.fz_tid('e2')), 'deleting it again is a silent no-op (Go parity)');
select lives_ok(format($$ select public.fz_delete_asset('%s') $$, public.fz_tid('e3')), 'deleting B asset does not raise (Go parity)');
select is(public.fz_test_asset(public.fz_tid('e3')), 'B bike/1000000.00/vehicle/true/' || public.fz_tid('b1'), 'B asset still exists');
select lives_ok($$ select public.fz_delete_asset(null) $$, 'deleting a null id is a silent no-op');
select is(public.fz_test_asset_count(public.fz_tid('a1')), 7, 'only the targeted asset was deleted');

-- ---------------------------------------------------------------------------------------------
-- Act as B: nothing of A is readable or modifiable.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('b1')), true);
select is((select array_agg(name::text) from public.finanzapp_assets), array['B bike']::text[], 'B reads only their own asset');
select is(public.fz_update_asset(public.fz_tid('e1'), 'Hijack', 1, 'other', true), null, 'B cannot update A asset');
select lives_ok(format($$ select public.fz_delete_asset('%s') $$, public.fz_tid('e1')), 'B delete of A asset is a no-op');
select is(public.fz_create_asset('B new', 5, 'other', true) ->> 'user_id', public.fz_tid('b1')::text, 'B creates under their own identity');
select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', public.fz_tid('a1')), true);
select is(public.fz_test_asset(public.fz_tid('e1')), 'Zero/0.00/vehicle/true/' || public.fz_tid('a1'), 'A asset is unchanged by B (still the last A update)');
select is(public.fz_test_asset_count(public.fz_tid('a1')), 7, 'A still has 7 assets after the B attempts');

-- ---------------------------------------------------------------------------------------------
-- No session and anon.
-- ---------------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select throws_ok($$ select public.fz_create_asset('X', 1, 'other', true) $$, 'FZ401', null, 'create without a session raises FZ401');
select throws_ok(format($$ select public.fz_update_asset('%s', 'X', 1, 'other', true) $$, public.fz_tid('e1')), 'FZ401', null, 'update without a session raises FZ401');
select throws_ok(format($$ select public.fz_delete_asset('%s') $$, public.fz_tid('e1')), 'FZ401', null, 'delete without a session raises FZ401');
select is((select count(*)::int from public.finanzapp_assets), 0, 'a session without a sub reads zero assets');

reset role;
set local role anon;
select throws_ok($$ select public.fz_create_asset('X', 1, 'other', true) $$, '42501', null, 'anon cannot create');
select throws_ok(format($$ select public.fz_update_asset('%s', 'X', 1, 'other', true) $$, public.fz_tid('e1')), '42501', null, 'anon cannot update');
select throws_ok(format($$ select public.fz_delete_asset('%s') $$, public.fz_tid('e1')), '42501', null, 'anon cannot delete');
select throws_ok($$ select id from public.finanzapp_assets $$, '42501', null, 'anon cannot select finanzapp_assets');
select throws_ok($$ delete from public.finanzapp_assets $$, '42501', null, 'anon cannot delete finanzapp_assets');
reset role;

select is((select count(*)::int from pg_policies where schemaname = 'public' and tablename = 'finanzapp_assets'),
  1, 'policies are still exactly one at the end of the run');

select * from finish();
rollback;
