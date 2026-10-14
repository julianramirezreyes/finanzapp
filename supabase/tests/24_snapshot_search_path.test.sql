-- pgTAP: pins search_path on the legacy function sync_household_snapshot (C9.a slice 4; spec RLS-5, RPC-10).
-- The function (migration 015) references public tables without a schema, so it only works when `public` is on the
-- search_path of its caller, and it was found without any function-level search_path in production and in the repo.
-- Migration 050 only sets the setting (metadata); the body must stay byte-identical because the Go API keeps syncing
-- snapshots through it until the cutover is finished. Its month window comes from the SESSION time zone (make_timestamptz
-- without a zone): the pin must NOT change that (parity), so the time zone is left alone here and pinned by the wrapper.
begin;
select plan(8);

create function public.fz_tid(s text) returns uuid language sql immutable as
$$ select ('00000000-0000-0000-0000-0000000024' || s)::uuid $$;
create function public.fz_test_empty_path(p_sql text) returns text
language plpgsql set search_path = '' as
$$ begin execute p_sql; return 'ok'; exception when others then return sqlstate; end $$;

insert into public.finanzapp_users (id, email, full_name) values
  (public.fz_tid('a1'), 'fz-snpath-a@example.test', 'Path A'),
  (public.fz_tid('b1'), 'fz-snpath-b@example.test', 'Path B');
insert into public.finanzapp_households (id, user_a_id, user_b_id, status) values
  (public.fz_tid('f1'), public.fz_tid('a1'), public.fz_tid('b1'), 'active');

select is((select p.proconfig from pg_proc p where p.oid = to_regprocedure('public.sync_household_snapshot(uuid,integer,integer)')),
  array['search_path=public, extensions, pg_temp'],
  'sync_household_snapshot pins search_path to public, extensions, pg_temp (and nothing else: no time zone)');
select is((select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('public.sync_household_snapshot(uuid,integer,integer)')),
  '388e93a827bdfa84c3def38485133f5c', 'the function body is unchanged (metadata only)');
select ok(not p.prosecdef, 'the function is still SECURITY INVOKER')
  from pg_proc p where p.oid = to_regprocedure('public.sync_household_snapshot(uuid,integer,integer)');
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'public']) r
            where has_function_privilege(r, 'public.sync_household_snapshot(uuid,integer,integer)', 'execute')),
  0, 'sync_household_snapshot is not executable by anon, authenticated or PUBLIC');

-- Behavior: it now works from an empty search_path (the context of the SECURITY DEFINER fz_* RPCs) and keeps working
-- from the default one.
select is(public.fz_test_empty_path(format($$ select public.sync_household_snapshot('%s', 2026, 3) $$, public.fz_tid('f1'))),
  'ok', 'the function runs under an empty caller search_path');
select is((select count(*)::int from public.finanzapp_household_snapshots where household_id = public.fz_tid('f1') and year = 2026 and month = 3),
  1, 'and it created the snapshot');
select is((select md5(p.prosrc) = '388e93a827bdfa84c3def38485133f5c' and p.proconfig @> array['search_path=public, extensions, pg_temp']
           from pg_proc p where p.oid = to_regprocedure('public.sync_household_snapshot(uuid,integer,integer)')),
  true, 'the pin and the original body hold together');
-- The month window follows the session time zone, exactly as before the pin (UTC in production).
set local timezone = 'America/Bogota';
select is((select public.sync_household_snapshot(public.fz_tid('f1'), 2026, 3) is not null), true,
  'the function still accepts any session time zone (the window quirk is unchanged and handled by the wrapper)');

select * from finish();
rollback;
