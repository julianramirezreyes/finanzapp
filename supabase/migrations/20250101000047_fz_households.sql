-- FinanzApp household membership: policy, column grants and lifecycle RPCs (C9.a slice 1; spec RLS-3, RLS-4, RLS-5,
-- RPC-8, HH-1; design D5/D6). Ports finanzapp-backend household_service.go + household_handler.go.
-- Requires 027 (RLS enabled, no grants), 029 (fz_is_household_party), 030 (finanzapp_users policies) and 046.
--
--   1. finanzapp_households: one SELECT policy (a PARTY of the household, any status, via fz_is_household_party) and
--      COLUMN-level SELECT grants. NO client INSERT/UPDATE/DELETE. Periods, snapshots, settlements and budgets keep
--      their own policies, which rely on fz_is_active_member (ACTIVE only): a pending invitee sees the invitation
--      row but never the household data; a removed or closed-household member sees no data at all.
--   2. RPCs (SECURITY DEFINER, search_path = '', caller ONLY from auth.uid(), EXECUTE authenticated only):
--        fz_get_my_household, fz_request_household, fz_accept_household, fz_invite_household_member,
--        fz_remove_household_member, fz_close_household
--      plus the internal fz_household_json (EXECUTE revoked from every API role; used only by the RPCs above).
--
-- GO PARITY (kept on purpose)
--   * GET /households/me: the user's ACTIVE household, else the most recent PENDING one (closed ones are never
--     returned); household JSON with both emails; no household -> null (Go answered 404, the Dart impl maps it to null).
--   * Removing a member sets user_b_id = NULL and leaves status and every other row untouched (A removes B, B leaves);
--     closing sets status = 'closed' + closed_at and detaches nobody. Periods, snapshots, settlements, budgets and
--     transactions are NOT touched by either: access simply disappears because the policies require ACTIVE membership.
--   * Invite attaches the user directly (UPDATE user_b_id) to a household whose slot is empty. On an ACTIVE household
--     the invitee becomes a member WITHOUT an accept step (Go behavior; flagged for a product decision); on a PENDING
--     one the invitee stays pending and must accept.
--   * The user lookup by email is exact (case-sensitive) on finanzapp_users, and an unknown email is distinguishable
--     from a known one (FZ404 vs success), exactly the oracle Go had.
--
-- INTENTIONAL DELTAS vs Go (secure behavior where Go had no check)
--   1. Accept: only the INVITEE (user_b) may accept. Go let either party accept, including the requester accepting their
--      own request.
--   2. Request: rejected with FZ409 when the requester is already an ACTIVE member of a household (Go created the
--      pending row and failed later at accept). The invitee's state is NOT checked at request time (no leak); the rule
--      surfaces at accept.
--   3. Request: rejected with FZ409 when a pending household already exists between the same two users in either
--      direction (Go allowed unlimited duplicate pending rows). A blank email is FZ400.
--   4. Remove / invite on a CLOSED household: rejected with FZ409 (Go allowed both). Invite on a closed household is the
--      only invite case Go let through that mutates history.
--   5. Non-members (and nonexistent ids) get the same FZ403 for accept, invite, remove and close, so ids cannot be
--      probed (Go: 500 for a missing id, a different message for a stranger).
--   6. Error contract: stable FZ codes with Spanish messages instead of Go's English plain-text 400/500 bodies.
--   7. The single-active-household trigger message is English and its body is frozen (046 md5 guard); the RPCs catch
--      its FZ409 and re-raise it in Spanish with the same code. The message does not say WHICH user is busy elsewhere
--      (Go's text had the same ambiguity).
--
-- Concurrency: every mutating RPC locks the household row (FOR UPDATE) before reading it, so two accepts/removes/closes
-- serialize; request locks the requester's profile row to serialize their own duplicate checks.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_households and fz_*
-- functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_households_select_party on public.finanzapp_households;
create policy fz_households_select_party on public.finanzapp_households
  for select to authenticated
  using (public.fz_is_household_party(id));

grant select (id, user_a_id, user_b_id, status, created_at, closed_at)
  on public.finanzapp_households to authenticated;

-- 2. Internal JSON builder ------------------------------------------------------------------------------------
-- Go's domain.Household JSON (+ both emails). Not an API: no caller check, EXECUTE revoked from API roles below.
create or replace function public.fz_household_json(p_id uuid)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
           'id', h.id,
           'user_a_id', h.user_a_id,
           'user_b_id', h.user_b_id,
           'user_a_email', ua.email,
           'user_b_email', ub.email,
           'status', h.status,
           'created_at', h.created_at)
         || case when h.closed_at is not null then jsonb_build_object('closed_at', h.closed_at) else '{}'::jsonb end
    from public.finanzapp_households h
    join public.finanzapp_users ua on ua.id = h.user_a_id
    left join public.finanzapp_users ub on ub.id = h.user_b_id
   where h.id = p_id
$$;

-- 3. RPCs -----------------------------------------------------------------------------------------------------
-- The caller's household: the ACTIVE one, else the most recent PENDING one, else null.
create or replace function public.fz_get_my_household()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select h.id into v_id
    from public.finanzapp_households h
   where (h.user_a_id = v_uid or h.user_b_id = v_uid)
     and h.status in ('active', 'pending')
   order by (h.status = 'active') desc, h.created_at desc, h.id
   limit 1;
  if v_id is null then
    return null;
  end if;
  return public.fz_household_json(v_id);
end
$$;

-- Creates a PENDING household with the caller as user_a and the user with that email as user_b.
create or replace function public.fz_request_household(p_email text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_target uuid;
  v_id uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if nullif(btrim(coalesce(p_email, '')), '') is null then
    raise exception using errcode = 'FZ400', message = 'El correo es obligatorio';
  end if;

  -- Serializes this requester's concurrent requests (duplicate checks below).
  perform 1 from public.finanzapp_users u where u.id = v_uid for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'No se encontró tu usuario';
  end if;

  select u.id into v_target from public.finanzapp_users u where u.email = p_email;
  if v_target is null then
    raise exception using errcode = 'FZ404', message = 'No existe un usuario con ese correo';
  end if;
  if v_target = v_uid then
    raise exception using errcode = 'FZ400', message = 'No puedes crear un hogar contigo mismo';
  end if;

  if exists (
    select 1 from public.finanzapp_households h
     where h.status = 'active' and (h.user_a_id = v_uid or h.user_b_id = v_uid)
  ) then
    raise exception using errcode = 'FZ409', message = 'Ya perteneces a un hogar activo';
  end if;
  if exists (
    select 1 from public.finanzapp_households h
     where h.status = 'pending'
       and ((h.user_a_id = v_uid and h.user_b_id = v_target) or (h.user_a_id = v_target and h.user_b_id = v_uid))
  ) then
    raise exception using errcode = 'FZ409', message = 'Ya existe una invitación pendiente con este usuario';
  end if;

  insert into public.finanzapp_households (user_a_id, user_b_id, status)
  values (v_uid, v_target, 'pending')
  returning id into v_id;

  return public.fz_household_json(v_id);
end
$$;

-- The invitee (user_b) accepts a PENDING household. The single-active-household trigger (FZ409) decides if either
-- user is already active elsewhere; its English message is re-raised in Spanish.
create or replace function public.fz_accept_household(p_household_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_h public.finanzapp_households%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select * into v_h from public.finanzapp_households h where h.id = p_household_id for update;
  if not found or (v_h.user_a_id <> v_uid and v_h.user_b_id is distinct from v_uid) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;
  if v_h.user_a_id = v_uid then
    raise exception using errcode = 'FZ403', message = 'Solo la persona invitada puede aceptar la invitación';
  end if;
  if v_h.status <> 'pending' then
    raise exception using errcode = 'FZ409', message = 'El hogar no está pendiente';
  end if;

  begin
    update public.finanzapp_households set status = 'active' where id = v_h.id;
  exception when sqlstate 'FZ409' then
    raise exception using errcode = 'FZ409', message = 'Uno de los integrantes ya pertenece a otro hogar activo';
  end;
end
$$;

-- The admin (user_a) attaches a user, by email, to the empty slot of a pending or active household.
create or replace function public.fz_invite_household_member(p_household_id uuid, p_email text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_h public.finanzapp_households%rowtype;
  v_target uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select * into v_h from public.finanzapp_households h where h.id = p_household_id for update;
  if not found or (v_h.user_a_id <> v_uid and v_h.user_b_id is distinct from v_uid) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;
  if v_h.user_a_id <> v_uid then
    raise exception using errcode = 'FZ403', message = 'Solo el administrador puede invitar miembros';
  end if;
  if v_h.status = 'closed' then
    raise exception using errcode = 'FZ409', message = 'El hogar está cerrado';
  end if;
  if v_h.user_b_id is not null then
    raise exception using errcode = 'FZ409', message = 'El hogar ya está completo';
  end if;
  if nullif(btrim(coalesce(p_email, '')), '') is null then
    raise exception using errcode = 'FZ400', message = 'El correo es obligatorio';
  end if;

  select u.id into v_target from public.finanzapp_users u where u.email = p_email;
  if v_target is null then
    raise exception using errcode = 'FZ404', message = 'No existe un usuario con ese correo';
  end if;
  if v_target = v_uid then
    raise exception using errcode = 'FZ400', message = 'No puedes invitarte a ti mismo';
  end if;

  begin
    update public.finanzapp_households set user_b_id = v_target where id = v_h.id;
  exception when sqlstate 'FZ409' then
    raise exception using errcode = 'FZ409', message = 'Uno de los integrantes ya pertenece a otro hogar activo';
  end;
end
$$;

-- A removes B, or B leaves: user_b_id becomes NULL, status and every other row stay as they are. The admin cannot
-- leave (close the household instead). p_member_id is the TARGET, never the caller.
create or replace function public.fz_remove_household_member(p_household_id uuid, p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_h public.finanzapp_households%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select * into v_h from public.finanzapp_households h where h.id = p_household_id for update;
  if not found or (v_h.user_a_id <> v_uid and v_h.user_b_id is distinct from v_uid) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;
  if v_h.status = 'closed' then
    raise exception using errcode = 'FZ409', message = 'El hogar está cerrado';
  end if;

  if v_h.user_a_id = v_uid then
    if p_member_id = v_h.user_a_id then
      raise exception using errcode = 'FZ400', message = 'El administrador no puede salir del hogar; ciérralo en su lugar';
    end if;
    if v_h.user_b_id is null or p_member_id is distinct from v_h.user_b_id then
      raise exception using errcode = 'FZ403', message = 'Acción no autorizada';
    end if;
  elsif p_member_id is distinct from v_uid then
    raise exception using errcode = 'FZ403', message = 'Acción no autorizada';
  end if;

  update public.finanzapp_households set user_b_id = null where id = v_h.id;
end
$$;

-- The admin closes an ACTIVE household: status closed + closed_at, nobody is detached.
create or replace function public.fz_close_household(p_household_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_h public.finanzapp_households%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select * into v_h from public.finanzapp_households h where h.id = p_household_id for update;
  if not found or v_h.user_a_id <> v_uid then
    raise exception using errcode = 'FZ403', message = 'Solo el administrador puede cerrar el hogar';
  end if;
  if v_h.status <> 'active' then
    raise exception using errcode = 'FZ409', message = 'El hogar no está activo';
  end if;

  update public.finanzapp_households set status = 'closed', closed_at = now() where id = v_h.id;
end
$$;

revoke all on function public.fz_household_json(uuid) from public, anon, authenticated;
revoke all on function public.fz_get_my_household() from public, anon;
revoke all on function public.fz_request_household(text) from public, anon;
revoke all on function public.fz_accept_household(uuid) from public, anon;
revoke all on function public.fz_invite_household_member(uuid, text) from public, anon;
revoke all on function public.fz_remove_household_member(uuid, uuid) from public, anon;
revoke all on function public.fz_close_household(uuid) from public, anon;
grant execute on function public.fz_get_my_household() to authenticated;
grant execute on function public.fz_request_household(text) to authenticated;
grant execute on function public.fz_accept_household(uuid) to authenticated;
grant execute on function public.fz_invite_household_member(uuid, text) to authenticated;
grant execute on function public.fz_remove_household_member(uuid, uuid) to authenticated;
grant execute on function public.fz_close_household(uuid) to authenticated;
