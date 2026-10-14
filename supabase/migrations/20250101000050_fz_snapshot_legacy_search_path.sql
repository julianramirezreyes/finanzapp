-- FinanzApp legacy function search_path pin (C9.a slice 4 part 1; spec RLS-5, RPC-10).
--
-- sync_household_snapshot(uuid, int, int) (migration 015) references finanzapp_* tables without a schema. Called from
-- a SECURITY DEFINER RPC with search_path = '' (the fz_* convention) it fails with "relation does not exist" (42P01),
-- so the snapshot wrapper added in 051 could not call it. It was found without any function-level search_path in
-- production and in the repo (drift audit 2026-10-13). This migration ONLY sets a function-level search_path; the body
-- is NOT touched (md5 of prosrc asserted by pgTAP 24), so the Go API (default Supabase search_path) resolves exactly the
-- same objects as before. Same pin as 041, 043 and 046: public tables and pg_catalog built-ins only, `extensions` kept
-- for parity with the other legacy pins and pg_temp explicitly last.
--
-- It does NOT pin a time zone on purpose: the function builds its month window with make_timestamptz(year, month, 1,
-- 0, 0, 0) in the SESSION time zone (UTC in production, NOT America/Bogota). That quirk is kept for exact parity with
-- how the app behaved before; the 051 wrapper pins TimeZone = 'UTC' so the RPC never depends on the caller's session.
--
-- The function stays SECURITY INVOKER (EXECUTE already revoked from public, anon and authenticated by 027).
-- Guarded with to_regprocedure and idempotent (ALTER FUNCTION ... SET is a plain overwrite). Down file in
-- supabase/rollback/.

set lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.sync_household_snapshot(uuid,integer,integer)') is not null then
    alter function public.sync_household_snapshot(uuid, integer, integer) set search_path = public, extensions, pg_temp;
  end if;
end
$$;
