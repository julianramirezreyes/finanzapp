-- FinanzApp pockets: RLS policies, column grants and RPCs (C2.a part 2; spec RLS-2, RLS-5, RPC-5, RPC-13;
-- design D5/D6). Ports finanzapp-backend pocket_service.go + pocket_handler.go. Requires 031 (accounts).
--
--   1. finanzapp_pockets: SELECT/UPDATE policies for the owner (through a live, non-deleted account), COLUMN-level
--      grants (SELECT all columns, UPDATE name only; no INSERT, no DELETE, no balance writes)
--   2. RPCs (SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only):
--        fz_create_pocket, fz_pocket_deposit, fz_pocket_withdraw, fz_delete_pocket
--
-- DECISIONS
--   * No household partner access to pockets (same rule as accounts).
--   * A pocket is visible/operable only while its account is owned by the caller AND not soft-deleted (Go
--     GetPocket/GetPocketsByAccount filter deleted_at IS NULL). Missing, foreign and soft-deleted-account pockets
--     are indistinguishable: FZ404 'Bolsillo no encontrado'.
--   * Deposit/withdraw/delete lock the account row first and the pocket row second (one lock order everywhere),
--     re-reading the balances under the lock so the sufficiency checks are not a TOCTOU (Go parity).
--   * Errors: FZ401 no session, FZ400 non-positive amount / insufficient funds (Go answered 400), FZ404 not found.
--   * Go parity kept on purpose: creating a pocket with an initial balance does NOT debit the account (Go
--     CreatePocket never touched it), so the money in the pocket is additional to the account balance and
--     deleting the pocket later credits it to the account. Product semantics pending a user decision.
--   * Renaming through the direct UPDATE (grant on name only) does not bump updated_at (Go did).
--   * Deleting a pocket still referenced by transactions (pocket_id FK) fails with 23503 and rolls back the
--     account credit atomically (Go failed too, with a 500).
--   * Timestamps: pockets.created_at/updated_at are `timestamp` (no zone) holding UTC wall time (Go on Render).
--     The RPCs write UTC explicitly and return them as timestamptz so the JSON carries an offset.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_pockets and fz_*
-- functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_pockets_select_own on public.finanzapp_pockets;
create policy fz_pockets_select_own on public.finanzapp_pockets
  for select to authenticated
  using (exists (select 1 from public.finanzapp_accounts a
                  where a.id = account_id and a.user_id = (select auth.uid()) and a.deleted_at is null));

drop policy if exists fz_pockets_update_own on public.finanzapp_pockets;
create policy fz_pockets_update_own on public.finanzapp_pockets
  for update to authenticated
  using (exists (select 1 from public.finanzapp_accounts a
                  where a.id = account_id and a.user_id = (select auth.uid()) and a.deleted_at is null))
  with check (exists (select 1 from public.finanzapp_accounts a
                       where a.id = account_id and a.user_id = (select auth.uid()) and a.deleted_at is null));

grant select (id, account_id, name, balance, created_at, updated_at) on public.finanzapp_pockets to authenticated;
grant update (name) on public.finanzapp_pockets to authenticated;

-- 2. RPCs -----------------------------------------------------------------------------------------------------
-- Internal: Go pocket JSON (timestamps as timestamptz). Not callable by clients; the DEFINER RPCs run as owner.
create or replace function public.fz_pocket_to_json(p public.finanzapp_pockets)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p.id,
    'account_id', p.account_id,
    'name', p.name,
    'balance', p.balance,
    'created_at', p.created_at at time zone 'UTC',
    'updated_at', p.updated_at at time zone 'UTC'
  )
$$;

-- Creates a pocket in the caller's live account. The initial balance is stored as given (Go parity, see header).
create or replace function public.fz_create_pocket(
  p_account_id uuid,
  p_name text,
  p_initial_balance numeric default 0
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_pocket public.finanzapp_pockets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_name is null then
    raise exception using errcode = 'FZ400', message = 'El nombre del bolsillo es obligatorio';
  end if;
  if not exists (select 1 from public.finanzapp_accounts a
                  where a.id = p_account_id and a.user_id = v_uid and a.deleted_at is null) then
    raise exception using errcode = 'FZ404', message = 'Cuenta no encontrada';
  end if;

  insert into public.finanzapp_pockets (account_id, name, balance, created_at, updated_at)
  values (p_account_id, p_name, coalesce(p_initial_balance, 0), now() at time zone 'UTC', now() at time zone 'UTC')
  returning * into v_pocket;

  return public.fz_pocket_to_json(v_pocket);
end
$$;

-- Moves p_amount from the account to the pocket (Go Deposit). The account must hold at least p_amount.
create or replace function public.fz_pocket_deposit(p_pocket_id uuid, p_amount numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_account_id uuid;
  v_account_balance numeric;
  v_pocket public.finanzapp_pockets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception using errcode = 'FZ400', message = 'El monto debe ser mayor que cero';
  end if;

  select p.account_id into v_account_id
    from public.finanzapp_pockets p
    join public.finanzapp_accounts a on a.id = p.account_id
   where p.id = p_pocket_id and a.user_id = v_uid and a.deleted_at is null;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;

  -- Lock order: account, then pocket. Balances are re-read under the locks.
  select a.balance into v_account_balance
    from public.finanzapp_accounts a
   where a.id = v_account_id and a.user_id = v_uid and a.deleted_at is null
     for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;
  select * into v_pocket from public.finanzapp_pockets p where p.id = p_pocket_id for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;

  if v_account_balance < p_amount then
    raise exception using errcode = 'FZ400', message = 'Saldo insuficiente en la cuenta';
  end if;

  update public.finanzapp_pockets p
     set balance = p.balance + p_amount, updated_at = now() at time zone 'UTC'
   where p.id = p_pocket_id
  returning * into v_pocket;
  update public.finanzapp_accounts a
     set balance = a.balance - p_amount
   where a.id = v_account_id;

  return public.fz_pocket_to_json(v_pocket);
end
$$;

-- Moves p_amount from the pocket back to the account (Go Withdraw). The pocket must hold at least p_amount.
create or replace function public.fz_pocket_withdraw(p_pocket_id uuid, p_amount numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_account_id uuid;
  v_pocket public.finanzapp_pockets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception using errcode = 'FZ400', message = 'El monto debe ser mayor que cero';
  end if;

  select p.account_id into v_account_id
    from public.finanzapp_pockets p
    join public.finanzapp_accounts a on a.id = p.account_id
   where p.id = p_pocket_id and a.user_id = v_uid and a.deleted_at is null;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;

  perform 1 from public.finanzapp_accounts a
   where a.id = v_account_id and a.user_id = v_uid and a.deleted_at is null
     for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;
  select * into v_pocket from public.finanzapp_pockets p where p.id = p_pocket_id for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;

  if v_pocket.balance < p_amount then
    raise exception using errcode = 'FZ400', message = 'Fondos insuficientes en el bolsillo';
  end if;

  update public.finanzapp_pockets p
     set balance = p.balance - p_amount, updated_at = now() at time zone 'UTC'
   where p.id = p_pocket_id
  returning * into v_pocket;
  update public.finanzapp_accounts a
     set balance = a.balance + p_amount
   where a.id = v_account_id;

  return public.fz_pocket_to_json(v_pocket);
end
$$;

-- Deletes a pocket, returning any reserved balance to its account first (Go DeletePocket).
create or replace function public.fz_delete_pocket(p_pocket_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_account_id uuid;
  v_pocket public.finanzapp_pockets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select p.account_id into v_account_id
    from public.finanzapp_pockets p
    join public.finanzapp_accounts a on a.id = p.account_id
   where p.id = p_pocket_id and a.user_id = v_uid and a.deleted_at is null;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;

  perform 1 from public.finanzapp_accounts a
   where a.id = v_account_id and a.user_id = v_uid and a.deleted_at is null
     for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;
  select * into v_pocket from public.finanzapp_pockets p where p.id = p_pocket_id for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;

  if v_pocket.balance <> 0 then
    update public.finanzapp_accounts a
       set balance = a.balance + v_pocket.balance
     where a.id = v_account_id;
  end if;
  delete from public.finanzapp_pockets p where p.id = p_pocket_id;
end
$$;

revoke all on function public.fz_pocket_to_json(public.finanzapp_pockets) from public, anon, authenticated;
revoke all on function public.fz_create_pocket(uuid, text, numeric) from public, anon;
grant execute on function public.fz_create_pocket(uuid, text, numeric) to authenticated;
revoke all on function public.fz_pocket_deposit(uuid, numeric) from public, anon;
grant execute on function public.fz_pocket_deposit(uuid, numeric) to authenticated;
revoke all on function public.fz_pocket_withdraw(uuid, numeric) from public, anon;
grant execute on function public.fz_pocket_withdraw(uuid, numeric) to authenticated;
revoke all on function public.fz_delete_pocket(uuid) from public, anon;
grant execute on function public.fz_delete_pocket(uuid) to authenticated;
