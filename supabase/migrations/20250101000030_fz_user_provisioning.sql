-- FinanzApp user provisioning and profile access (C1.a; spec RPC-12, AUTH-1, AUTH-4; design D5/D6).
--
-- Replaces the Go JIT middleware (INSERT INTO finanzapp_users ... ON CONFLICT DO NOTHING) with the database:
--   1. fz_ensure_current_user()       (idempotent JIT provisioning, called once per sign-in by the app)
--   2. fz_shares_household_with(uuid) + finanzapp_users read policy (own row + household partner)
--   3. finanzapp_users column grants: SELECT (id, email, full_name, created_at), UPDATE (full_name) only
--
-- DECISION: JIT-only provisioning, on sign-in. The production database (project BDJR) is shared with other
-- apps (ramirx_*, mercapp_*, planning_web_*), and FinanzApp must not provision, copy or touch data of users
-- who never used it. Therefore this migration deliberately has:
--   - NO trigger on auth.users (signups of other apps are not affected in any way), and
--   - NO bulk backfill of auth.users into finanzapp_users.
-- This is parity with the Go middleware, which created the row on the first authenticated request.
-- Users who already used FinanzApp through Go already have a finanzapp_users row; users who never used it
-- get one on their first sign-in through fz_ensure_current_user().
--
-- fz_ensure_current_user() rules: FZ401 without a session, FZ404 when the auth user does not exist or has no
-- email, FZ409 when the email already belongs to another profile id (finanzapp_users.email is UNIQUE and id
-- is not an FK to auth.users). full_name is stored as '' (not NULL) when absent: the Go API scans it into a
-- non-null string and would return 500 for a NULL while it is still serving traffic.
--
-- Idempotent (CREATE OR REPLACE, DROP ... IF EXISTS, ON CONFLICT DO NOTHING). Touches fz_* functions, the two
-- finanzapp_users policies and finanzapp_users column grants only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Ensure the caller has a profile row ----------------------------------------------------------------
create or replace function public.fz_ensure_current_user()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_name text;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select u.email, coalesce(u.raw_user_meta_data ->> 'full_name', '')
    into v_email, v_name
    from auth.users u
   where u.id = v_uid;
  if not found or nullif(btrim(coalesce(v_email, '')), '') is null then
    raise exception using errcode = 'FZ404', message = 'No se encontró tu usuario';
  end if;

  insert into public.finanzapp_users (id, email, full_name)
  values (v_uid, v_email, v_name)
  on conflict do nothing;

  -- The insert is skipped when the email already belongs to another profile id: surface it instead of
  -- leaving the user without a row (every FK in the app would fail later).
  if not exists (select 1 from public.finanzapp_users f where f.id = v_uid) then
    raise exception using errcode = 'FZ409',
      message = 'Tu correo ya está asociado a otro perfil. Contacta al soporte';
  end if;
end
$$;

revoke all on function public.fz_ensure_current_user() from public, anon;
grant execute on function public.fz_ensure_current_user() to authenticated;

-- 2. Partner visibility + policies ------------------------------------------------------------------------
-- The caller and p_user_id are the two parties of a pending or active household. SECURITY DEFINER because
-- finanzapp_households has RLS (no policy yet) and a policy subquery would otherwise see nothing.
create or replace function public.fz_shares_household_with(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select exists (
      select 1 from public.finanzapp_households h
       where p_user_id is not null
         and h.status in ('pending', 'active')
         and ((h.user_a_id = (select auth.uid()) and h.user_b_id = p_user_id)
           or (h.user_b_id = (select auth.uid()) and h.user_a_id = p_user_id))
    )
  ), false)
$$;

revoke all on function public.fz_shares_household_with(uuid) from public, anon;
grant execute on function public.fz_shares_household_with(uuid) to authenticated;

drop policy if exists fz_users_select_own_or_partner on public.finanzapp_users;
create policy fz_users_select_own_or_partner on public.finanzapp_users
  for select to authenticated
  using (id = (select auth.uid()) or public.fz_shares_household_with(id));

drop policy if exists fz_users_update_own on public.finanzapp_users;
create policy fz_users_update_own on public.finanzapp_users
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- 3. Column-level grants -------------------------------------------------------------------------------
-- Column level on purpose: production may hold extra columns (e.g. a legacy password_hash) that must never
-- be readable, and column grants keep the table-level "no grants for anon/authenticated" guards intact.
grant select (id, email, full_name, created_at) on public.finanzapp_users to authenticated;
grant update (full_name) on public.finanzapp_users to authenticated;
