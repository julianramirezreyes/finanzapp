-- FinanzApp legacy function search_path pin (C7.a part 1; spec RLS-5, RPC-11).
--
-- calculate_tax_status (migrations 022-024) references finanzapp_* tables without a schema. Called from a SECURITY
-- DEFINER RPC with search_path = '' (the fz_* convention) it fails with "relation does not exist". This migration only
-- sets a function-level search_path; the body is NOT touched, so the Go API (which calls the same function with the
-- default Supabase search_path "$user", public, extensions) resolves exactly the same objects as before. Same pin as
-- execute_recurring_payment (041): the function uses only public tables and pg_catalog built-ins, `extensions` is kept
-- for parity with the other legacy pin and pg_temp is explicitly last.
--
-- The function stays SECURITY INVOKER and its EXECUTE grants are not changed (revoked from PUBLIC/anon/authenticated by
-- 027): the only client path to it is the fz_tax_aggregates wrapper added in 044. sync_household_snapshot (C9) gets the
-- same treatment in its own phase.
--
-- Guarded with to_regprocedure and idempotent (ALTER FUNCTION ... SET is a plain overwrite). Down file in
-- supabase/rollback/.

set lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.calculate_tax_status(uuid,integer)') is not null then
    alter function public.calculate_tax_status(uuid, integer) set search_path = public, extensions, pg_temp;
  end if;
end
$$;
