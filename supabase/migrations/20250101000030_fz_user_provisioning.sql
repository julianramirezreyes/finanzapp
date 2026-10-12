-- FinanzApp user provisioning and profile access (C1.a; spec RPC-12, AUTH-1, AUTH-4; design D5/D6).
--
-- Replaces the Go JIT middleware (INSERT INTO finanzapp_users ... ON CONFLICT DO NOTHING) with the database:
--   1. fz_handle_new_user() + trigger fz_on_auth_user_created on auth.users  (provision on signup)
--   2. fz_backfill_finanzapp_users()  (idempotent; run once here for auth users that predate the trigger)
--   3. fz_ensure_current_user()       (idempotent JIT fallback the app calls once per sign-in)
--   4. fz_shares_household_with(uuid) + finanzapp_users read policy (own row + household partner)
--   5. finanzapp_users column grants: SELECT (id, email, full_name, created_at), UPDATE (full_name) only
--
-- SHARED DATABASE WARNING (project BDJR also hosts ramirx_*, mercapp_*, planning_web_*):
--   The trigger fires for EVERY signup in auth.users, including other apps' users. Tradeoff chosen:
--   provision all users with an email (a finanzapp_users row is two text columns, inert under RLS, and it
--   matches Go, which provisioned any valid JWT holder; the cutover check "auth users without a row = 0"
--   stays meaningful). The alternative (act only for signups carrying a FinanzApp marker in
--   raw_user_meta_data) would leave pre-marker and non-app signups to the ensure fallback only; not chosen.
--   Safety rules for the trigger: it NEVER raises (inner exception block turns any failure into a WARNING),
--   it skips users without an email, and it uses ON CONFLICT DO NOTHING WITHOUT a conflict target because
--   finanzapp_users.id is not an FK to auth.users and email is UNIQUE (an email already used by another id
--   must not fail the signup). A skipped user is picked up later by fz_ensure_current_user().
--   full_name is stored as '' (not NULL) when absent: the Go API scans it into a non-null string and would
--   return 500 for a NULL while it is still serving traffic.
--
-- Idempotent (CREATE OR REPLACE, DROP ... IF EXISTS, ON CONFLICT DO NOTHING). Touches fz_* objects, the
-- fz_on_auth_user_created trigger and public.finanzapp_users only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Trigger function ---------------------------------------------------------------------------------
create or replace function public.fz_handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  begin
    if nullif(btrim(coalesce(new.email, '')), '') is not null then
      insert into public.finanzapp_users (id, email, full_name)
      values (new.id, new.email, coalesce(new.raw_user_meta_data ->> 'full_name', ''))
      on conflict do nothing;
    end if;
  exception when others then
    -- Never block a signup (possibly another app's). The user is provisioned later by fz_ensure_current_user.
    raise warning 'fz_handle_new_user skipped user %: % (SQLSTATE %)', new.id, sqlerrm, sqlstate;
  end;
  return new;
end
$$;

revoke all on function public.fz_handle_new_user() from public, anon, authenticated;

drop trigger if exists fz_on_auth_user_created on auth.users;
create trigger fz_on_auth_user_created
  after insert on auth.users
  for each row execute function public.fz_handle_new_user();

-- 2. Backfill -----------------------------------------------------------------------------------------
-- Auth users without a finanzapp_users row (and with an email). Rows whose email already belongs to a
-- different finanzapp_users id are skipped (ON CONFLICT DO NOTHING) and must be reviewed by hand.
create or replace function public.fz_backfill_finanzapp_users()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  insert into public.finanzapp_users (id, email, full_name, created_at)
  select u.id, u.email, coalesce(u.raw_user_meta_data ->> 'full_name', ''), u.created_at
    from auth.users u
   where nullif(btrim(coalesce(u.email, '')), '') is not null
     and not exists (select 1 from public.finanzapp_users f where f.id = u.id)
  on conflict do nothing;
  get diagnostics v_count = row_count;
  return v_count;
end
$$;

revoke all on function public.fz_backfill_finanzapp_users() from public, anon, authenticated;

select public.fz_backfill_finanzapp_users();

-- 3. Ensure the caller has a profile row ----------------------------------------------------------------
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

-- 4. Partner visibility + policies ------------------------------------------------------------------------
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

-- 5. Column-level grants -------------------------------------------------------------------------------
-- Column level on purpose: production may hold extra columns (e.g. a legacy password_hash) that must never
-- be readable, and column grants keep the table-level "no grants for anon/authenticated" guards intact.
grant select (id, email, full_name, created_at) on public.finanzapp_users to authenticated;
grant update (full_name) on public.finanzapp_users to authenticated;
