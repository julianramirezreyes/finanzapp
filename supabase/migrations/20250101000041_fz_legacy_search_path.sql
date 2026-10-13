-- FinanzApp legacy function search_path pin (C6.a part 1; spec RLS-5, RPC-11).
--
-- execute_recurring_payment (migrations 008/019) references finanzapp_* tables without a schema and calls
-- uuid_generate_v4() (installed in the "extensions" schema on Supabase). Called from a SECURITY DEFINER RPC with
-- search_path = '' (the fz_* convention) it fails with "relation does not exist". This migration only sets a
-- function-level search_path; the body is NOT touched, so the Go API (which calls the same function with the
-- default Supabase search_path "$user", public, extensions) resolves exactly the same objects as before.
--
-- Scope: execute_recurring_payment only. calculate_tax_status (C7) and sync_household_snapshot (C9) get the same
-- treatment in their own phases. The function stays SECURITY INVOKER and its EXECUTE grants are not changed
-- (revoked from PUBLIC/anon/authenticated by 027): the only client path to it is the fz_ wrapper added in 042.
--
-- Guarded with to_regprocedure and idempotent (ALTER FUNCTION ... SET is a plain overwrite). Down file in
-- supabase/rollback/.

set lock_timeout = '5s';

do $$
begin
  if to_regprocedure('public.execute_recurring_payment(uuid)') is not null then
    alter function public.execute_recurring_payment(uuid) set search_path = public, extensions, pg_temp;
  end if;
end
$$;
