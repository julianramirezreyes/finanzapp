-- FinanzApp legacy function search_path pin (C9.a slice 1 part 1; spec RLS-4, RLS-5).
--
-- check_single_active_household() (migrations 000 and 028) references finanzapp_households without a schema. Fired
-- from a SECURITY DEFINER RPC with search_path = '' (the fz_* convention) it fails with "relation does not exist"
-- (42P01) instead of raising FZ409, so the single-active-household rule (RLS-4) could not be enforced through the
-- household RPCs added in 047. It was found without any function-level search_path in production and in the repo.
-- This migration only sets a function-level search_path; the body is NOT touched, so the Go API (default Supabase
-- search_path "$user", public, extensions) resolves exactly the same objects as before. Same pin as 041 and 043:
-- the function uses only public tables and pg_catalog built-ins, `extensions` is kept for parity with the other
-- legacy pins and pg_temp is explicitly last.
--
-- The function stays SECURITY INVOKER and a trigger function (its EXECUTE grants are not changed; revoked by 027).
-- sync_household_snapshot (also unpinned and not SECURITY DEFINER) gets the same treatment in the snapshots slice.
--
-- Guarded with to_regprocedure and idempotent (ALTER FUNCTION ... SET is a plain overwrite). Down file in
-- supabase/rollback/.

set lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.check_single_active_household()') is not null then
    alter function public.check_single_active_household() set search_path = public, extensions, pg_temp;
  end if;
end
$$;
