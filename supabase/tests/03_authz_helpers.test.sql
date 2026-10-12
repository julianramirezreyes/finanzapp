-- pgTAP: authorization helper functions used by RLS policies (T7.2, spec RLS-5).
begin;
select plan(27);

-- Fixtures (superuser). A = owner/admin, B = partner, C = pending invitee, D = outsider.
insert into public.finanzapp_users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'fz-h-a@example.test'),
  ('00000000-0000-0000-0000-0000000000b1', 'fz-h-b@example.test'),
  ('00000000-0000-0000-0000-0000000000c1', 'fz-h-c@example.test'),
  ('00000000-0000-0000-0000-0000000000d1', 'fz-h-d@example.test'),
  ('00000000-0000-0000-0000-0000000000e1', 'fz-h-e@example.test');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  ('00000000-0000-0000-0000-000000000a10', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'active'),
  ('00000000-0000-0000-0000-000000000c10', '00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000d1', 'pending'),
  ('00000000-0000-0000-0000-000000000e10', '00000000-0000-0000-0000-0000000000e1', null, 'pending');
insert into public.finanzapp_accounts (id, user_id, name, type) values
  ('00000000-0000-0000-0000-000000000a20', '00000000-0000-0000-0000-0000000000a1', 'A cash', 'cash');
insert into public.finanzapp_account_vault (id, account_id, title, data, deleted_at) values
  ('00000000-0000-0000-0000-000000000a30', '00000000-0000-0000-0000-000000000a20', 'live', '{}', null),
  ('00000000-0000-0000-0000-000000000a31', '00000000-0000-0000-0000-000000000a20', 'archived', '{}', now());

-- Catalog / hardening (RLS-5), before switching roles.
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('fz_is_active_member', 'fz_is_household_party', 'fz_owns_account', 'fz_owns_vault_item')),
  4, 'the 4 authz helpers exist');
-- RLS-5: every SECURITY DEFINER fz_* function pins search_path; the four helpers are also STABLE.
-- (Later fz_* migrations add volatile RPCs and trigger functions, so STABLE is checked per helper.)
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname like 'fz\_%'
              and ((p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false))
                or (p.proname in ('fz_is_active_member', 'fz_is_household_party', 'fz_owns_account', 'fz_owns_vault_item')
                    and not (p.prosecdef and p.provolatile = 's')))),
  0, 'every SECURITY DEFINER fz_* function has search_path pinned to empty; the 4 helpers are DEFINER and STABLE');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname like 'fz\_%'
              and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('public', p.oid, 'execute'))),
  0, 'no fz_* function is executable by anon or PUBLIC');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in ('fz_is_active_member', 'fz_is_household_party', 'fz_owns_account', 'fz_owns_vault_item')
              and has_function_privilege('authenticated', p.oid, 'execute')),
  4, 'authenticated can execute the 4 helpers');

-- Act as A.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);
set local role authenticated;

select ok(public.fz_is_active_member('00000000-0000-0000-0000-000000000a10'), 'A is active member of own active household');
select ok(not public.fz_is_active_member('00000000-0000-0000-0000-000000000c10'), 'A is not a member of a foreign household');
select ok(not public.fz_is_active_member(null), 'NULL household id is never a member');
select ok(not public.fz_is_active_member(gen_random_uuid()), 'unknown household id is never a member');
select ok(public.fz_is_household_party('00000000-0000-0000-0000-000000000a10'), 'A is a party of own household');
select ok(not public.fz_is_household_party('00000000-0000-0000-0000-000000000c10'), 'A is not a party of a foreign household');
select ok(public.fz_owns_account('00000000-0000-0000-0000-000000000a20'), 'A owns own account');
select ok(not public.fz_owns_account(null), 'NULL account id is never owned');
select ok(public.fz_owns_vault_item('00000000-0000-0000-0000-000000000a30'), 'A owns own live vault item');
select ok(not public.fz_owns_vault_item('00000000-0000-0000-0000-000000000a31'), 'deleted vault item is not owned');

-- Act as B (active partner): member but not the owner of A's account / vault.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000b1","role":"authenticated"}', true);
select ok(public.fz_is_active_member('00000000-0000-0000-0000-000000000a10'), 'B (user_b) is active member');
select ok(not public.fz_owns_account('00000000-0000-0000-0000-000000000a20'), 'partner does not own the other account');
select ok(not public.fz_owns_vault_item('00000000-0000-0000-0000-000000000a30'), 'partner does not own the other vault item');

-- Act as D (invitee of a pending household): party yes, active member no.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000d1","role":"authenticated"}', true);
select ok(not public.fz_is_active_member('00000000-0000-0000-0000-000000000c10'), 'pending member is not an active member');
select ok(public.fz_is_household_party('00000000-0000-0000-0000-000000000c10'), 'pending invitee is a household party');

-- Act as C (admin of the pending household): still not an active member.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000c1","role":"authenticated"}', true);
select ok(not public.fz_is_active_member('00000000-0000-0000-0000-000000000c10'), 'admin of a pending household is not an active member');

-- NULL user_b: an unrelated user never matches via the NULL slot.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}', true);
select ok(not public.fz_is_household_party('00000000-0000-0000-0000-000000000e10'), 'NULL user_b slot does not match another user');

-- Authenticated role without a subject (no uid): everything false.
select set_config('request.jwt.claims', '{"role":"authenticated"}', true);
select ok(not public.fz_is_active_member('00000000-0000-0000-0000-000000000a10'), 'no uid: not a member');
select ok(not public.fz_owns_account('00000000-0000-0000-0000-000000000a20'), 'no uid: owns nothing');

-- anon is denied at the privilege level.
reset role;
set local role anon;
select throws_ok($$ select public.fz_owns_account('00000000-0000-0000-0000-000000000a20') $$, '42501', null, 'anon cannot call fz_owns_account');
select throws_ok($$ select public.fz_is_active_member('00000000-0000-0000-0000-000000000a10') $$, '42501', null, 'anon cannot call fz_is_active_member');
select throws_ok($$ select public.fz_is_household_party('00000000-0000-0000-0000-000000000a10') $$, '42501', null, 'anon cannot call fz_is_household_party');
select throws_ok($$ select public.fz_owns_vault_item('00000000-0000-0000-0000-000000000a30') $$, '42501', null, 'anon cannot call fz_owns_vault_item');
reset role;

select * from finish();
rollback;
