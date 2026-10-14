-- pgTAP: pins search_path on the legacy trigger function check_single_active_household (C9.a slice 1; spec RLS-4,
-- RLS-5). The function (migrations 000/028) references finanzapp_households without a schema, so it only works when
-- `public` is on the search_path of whoever fires the trigger. Production and the repo had it without any
-- function-level search_path. Migration 046 only sets the setting (metadata); the body must stay byte-identical
-- because the Go API keeps writing households until the cutover is finished. The FZ409 behavior (RLS-4) must keep
-- working both from Go's default search_path and from the SECURITY DEFINER RPCs added in 047 (search_path = '').
begin;
select plan(9);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000020' || s)::uuid $$;

create function public.fz_test_go_path(p_sql text) returns text
language plpgsql set search_path = "$user", public, extensions as
$$ begin execute p_sql; return 'ok'; exception when others then return sqlstate; end $$;
create function public.fz_test_empty_path(p_sql text) returns text
language plpgsql set search_path = '' as
$$ begin execute p_sql; return 'ok'; exception when others then return sqlstate; end $$;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-hhpath-a@example.test', 'Path A'),
  (public.fz_tid('b1'), 'fz-hhpath-b@example.test', 'Path B'),
  (public.fz_tid('c1'), 'fz-hhpath-c@example.test', 'Path C');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active'),
  (public.fz_tid('f2'), public.fz_tid('c1'), public.fz_tid('a1'), 'pending');

-- Catalog: pinned, body untouched, still a trigger function nobody can call directly.
select is((select p.proconfig from pg_proc p where p.oid = to_regprocedure('public.check_single_active_household()')),
  array['search_path=public, extensions, pg_temp'],
  'check_single_active_household pins search_path to public, extensions, pg_temp');
select is((select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('public.check_single_active_household()')),
  'd7c58306547b2c35251bc2465647b95e', 'the function body is unchanged (metadata only)');
select ok(not p.prosecdef, 'the function is still SECURITY INVOKER')
  from pg_proc p where p.oid = to_regprocedure('public.check_single_active_household()');
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'public']) r
            where has_function_privilege(r, 'public.check_single_active_household()', 'execute')),
  0, 'check_single_active_household is not executable by anon, authenticated or PUBLIC');
select is((select count(*)::int from pg_trigger t
            where t.tgrelid = 'public.finanzapp_households'::regclass and not t.tgisinternal
              and t.tgname = 'trigger_single_active_household'),
  1, 'the trigger is still bound to finanzapp_households');

-- Behavior (FZ409) from the default Supabase search_path (the Go context) and from an empty one (the context of
-- the SECURITY DEFINER fz_* RPCs). The helpers return the SQLSTATE of the statement, or 'ok'.
select is(public.fz_test_go_path(format($$ update public.finanzapp_households set status = 'active' where id = '%s' $$, public.fz_tid('f2'))),
  'FZ409', 'accepting a second active household raises FZ409 under the default search_path');
select is(public.fz_test_empty_path(format($$ update public.finanzapp_households set status = 'active' where id = '%s' $$, public.fz_tid('f2'))),
  'FZ409', 'accepting a second active household raises FZ409 under an empty search_path');

-- Closing the first household releases the rule.
update public.finanzapp_households set status = 'closed', closed_at = now() where id = public.fz_tid('f1');
select is(public.fz_test_empty_path(format($$ update public.finanzapp_households set status = 'active' where id = '%s' $$, public.fz_tid('f2'))),
  'ok', 'after the other household is closed, the second one can become active (empty search_path)');
select is((select status from public.finanzapp_households where id = public.fz_tid('f2')), 'active',
  'the household is active after the rule is released');

select * from finish();
rollback;
