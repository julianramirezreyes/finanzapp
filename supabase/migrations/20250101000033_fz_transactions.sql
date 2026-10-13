-- FinanzApp transactions: SELECT policy, column grants and create/update/delete RPCs (C3.a part 1; spec RLS-2,
-- RLS-3, RLS-5, RPC-2, RPC-9, RPC-13, RPC-14, SDA-6; design D5/D6). Ports finanzapp-backend transaction_service.go
-- (CreateTransaction, UpdateTransaction, DeleteTransaction) and the period guards. Requires 028 (FZ423) and 029
-- (authz helpers).
--
--   1. finanzapp_transactions: one SELECT policy (owned account OR active household member), COLUMN-level SELECT
--      grants, no INSERT/UPDATE/DELETE privilege of any kind (every write goes through an RPC)
--   2. Internal helpers (not callable by clients): fz_transaction_to_json, fz_tx_period_for
--   3. RPCs (SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only):
--        fz_create_transaction(jsonb), fz_update_transaction(uuid, jsonb), fz_delete_transaction(uuid)
--
-- DECISIONS
--   * The balance trigger (017) stays the single source of truth for balances: the RPCs only write transaction
--     rows and never compute or update an account balance. The six trigger functions already pin their
--     search_path (031), so they work when fired from these DEFINER functions.
--   * Identity comes only from auth.uid(). The payload is untrusted: unknown keys (user_id, id, period_id,
--     is_internal_transfer, created_at ...) are never read. A spoofed user_id therefore has no effect: the owner
--     of a transaction is the owner of its account, and the account must belong to the caller.
--   * Missing or foreign source account => FZ404 (indistinguishable, like accounts). Foreign transfer destination,
--     vault card, budget, legacy credit card account => FZ403. Foreign or missing pocket => FZ404.
--   * Period resolution (household context) uses the America/Bogota calendar month of the transaction date, with
--     find-or-create (INSERT ... ON CONFLICT DO NOTHING + re-select, so concurrent first transactions yield a
--     single row), and rejects a settled/locked period with FZ423 BEFORE writing. Update checks the OLD period
--     first and then the TARGET period.
--   * Reads of "the owner" on update/delete: only the owner of the account may edit or delete (Go parity). A
--     household partner can read household transactions (policy) but not change them.
--
-- INTENTIONAL DELTAS vs the Go API (listed in docs/migration-runbook.md; they need user acceptance before prod):
--   * Writing a household transaction (or attaching any household_id) requires ACTIVE household membership (RLS-3,
--     RPC-9). Go only relied on the account owner being user_a/user_b of the household (any status).
--   * Period month is computed in America/Bogota (spec RPC-9/RPC-14). Go used the month of the request date in
--     the request's own location (Flutter sends UTC).
--   * Update resolves the target period with find-or-create (spec RPC-9). Go only reused an EXISTING target
--     period and otherwise kept the old one.
--   * Referenced ids are ownership-checked: budget (own or active household), pocket (own account), legacy
--     credit_card_account_id (own account), transfer destination (own account, any type). Go relied on FKs only.
--     On update, a reference is only re-validated when it CHANGES, so editing a purchase of an archived card works.
--   * installments: omitted/null on create is 1; omitted/null on update keeps the stored value (Go stored 0).
--
-- Go parity quirks kept on purpose: creating a transaction never changes a pocket balance; deleting an income
-- subtracts it from its pocket and deleting an expense adds it back (transfers untouched); update never writes
-- context; an empty context on update means "unchanged"; soft-deleted source accounts still accept transactions.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_transactions and
-- fz_* functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_transactions_select on public.finanzapp_transactions;
create policy fz_transactions_select on public.finanzapp_transactions
  for select to authenticated
  using (
    public.fz_owns_account(account_id)
    or (context = 'household' and public.fz_is_active_member(household_id))
  );

-- Column level on purpose (keeps the table-level "no grants" guards 00/01 green). No write privilege at all.
grant select (id, account_id, amount, type, category, description, date, context, household_id, period_id,
              destination_account_id, created_at, exclude_from_balance, paid_with_credit_card,
              credit_card_account_id, is_internal_transfer, vault_card_id, installments, budget_id, pocket_id)
  on public.finanzapp_transactions to authenticated;

-- 2. Internal helpers -------------------------------------------------------------------------------------------
-- Go transaction JSON (domain.Transaction). Not callable by clients; the DEFINER RPCs run as owner.
create or replace function public.fz_transaction_to_json(t public.finanzapp_transactions)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', t.id,
    'account_id', t.account_id,
    'amount', t.amount,
    'type', t.type,
    'category', t.category,
    'description', t.description,
    'date', t.date,
    'context', t.context,
    'household_id', t.household_id,
    'period_id', t.period_id,
    'budget_id', t.budget_id,
    'destination_account_id', t.destination_account_id,
    'pocket_id', t.pocket_id,
    'exclude_from_balance', coalesce(t.exclude_from_balance, false),
    'paid_with_credit_card', coalesce(t.paid_with_credit_card, false),
    'credit_card_account_id', t.credit_card_account_id,
    'vault_card_id', t.vault_card_id,
    'installments', coalesce(t.installments, 1),
    'is_internal_transfer', coalesce(t.is_internal_transfer, false),
    'created_at', t.created_at
  )
$$;

-- Period of the Bogota calendar month of p_date for the household: find it or create it (open), then reject a
-- settled/locked one with FZ423. Concurrent first transactions: ON CONFLICT DO NOTHING + re-select returns the
-- row the other session created (READ COMMITTED sees it after the unique-index wait), so a single row exists.
create or replace function public.fz_tx_period_for(p_household_id uuid, p_date timestamptz)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_local timestamp := p_date at time zone 'America/Bogota';
  v_year integer := extract(year from v_local)::integer;
  v_month integer := extract(month from v_local)::integer;
  v_first date := make_date(extract(year from v_local)::integer, extract(month from v_local)::integer, 1);
  v_id uuid;
  v_status text;
begin
  select p.id, p.status into v_id, v_status
    from public.finanzapp_periods p
   where p.household_id = p_household_id and p.year = v_year and p.month = v_month;

  if not found then
    insert into public.finanzapp_periods (household_id, year, month, start_date, end_date, status)
    values (p_household_id, v_year, v_month, v_first, (v_first + interval '1 month - 1 day')::date, 'open')
    on conflict (household_id, year, month) do nothing;

    select p.id, p.status into v_id, v_status
      from public.finanzapp_periods p
     where p.household_id = p_household_id and p.year = v_year and p.month = v_month;
  end if;

  if v_status in ('settled', 'locked') then
    raise exception using errcode = 'FZ423',
      message = 'El periodo está liquidado o bloqueado; no se pueden modificar sus transacciones';
  end if;
  return v_id;
end
$$;

-- 3. RPCs -----------------------------------------------------------------------------------------------------
-- Creates a transaction for the caller (Go CreateTransaction). Payload keys: account_id, amount, type, category,
-- description, date, context, household_id, budget_id, destination_account_id, pocket_id, exclude_from_balance,
-- paid_with_credit_card, credit_card_account_id, vault_card_id, installments.
create or replace function public.fz_create_transaction(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_account_id uuid;
  v_amount numeric;
  v_type text;
  v_category text;
  v_description text;
  v_date timestamptz;
  v_context text;
  v_household_id uuid;
  v_budget_id uuid;
  v_dest uuid;
  v_pocket uuid;
  v_exclude boolean;
  v_paid_cc boolean;
  v_cc_account uuid;
  v_vault uuid;
  v_installments integer;
  v_period uuid;
  v_row public.finanzapp_transactions%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos de la transacción inválidos';
  end if;

  begin
    v_account_id := nullif(p ->> 'account_id', '')::uuid;
    v_amount := nullif(p ->> 'amount', '')::numeric;
    v_type := p ->> 'type';
    v_category := coalesce(p ->> 'category', '');
    v_description := coalesce(p ->> 'description', '');
    v_date := nullif(p ->> 'date', '')::timestamptz;
    v_context := p ->> 'context';
    v_household_id := nullif(p ->> 'household_id', '')::uuid;
    v_budget_id := nullif(p ->> 'budget_id', '')::uuid;
    v_dest := nullif(p ->> 'destination_account_id', '')::uuid;
    v_pocket := nullif(p ->> 'pocket_id', '')::uuid;
    v_exclude := coalesce(nullif(p ->> 'exclude_from_balance', '')::boolean, false);
    v_paid_cc := coalesce(nullif(p ->> 'paid_with_credit_card', '')::boolean, false);
    v_cc_account := nullif(p ->> 'credit_card_account_id', '')::uuid;
    v_vault := nullif(p ->> 'vault_card_id', '')::uuid;
    v_installments := coalesce(nullif(p ->> 'installments', '')::integer, 1);
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos de la transacción inválidos';
  end;

  if v_amount is null or v_amount <= 0 then
    raise exception using errcode = 'FZ400', message = 'El monto debe ser mayor a cero';
  end if;
  if v_type is null or v_type not in ('income', 'expense', 'transfer') then
    raise exception using errcode = 'FZ400', message = 'Tipo de transacción inválido';
  end if;
  if v_context is null or v_context not in ('personal', 'household') then
    raise exception using errcode = 'FZ400', message = 'Contexto de transacción inválido';
  end if;
  if v_date is null then
    raise exception using errcode = 'FZ400', message = 'La fecha es obligatoria';
  end if;

  if v_account_id is null or not exists (
       select 1 from public.finanzapp_accounts a where a.id = v_account_id and a.user_id = v_uid) then
    raise exception using errcode = 'FZ404', message = 'Cuenta no encontrada';
  end if;

  if v_type = 'transfer' and v_dest is null then
    raise exception using errcode = 'FZ400', message = 'La transferencia requiere una cuenta destino';
  end if;
  if v_dest is not null then
    if v_dest = v_account_id then
      raise exception using errcode = 'FZ400', message = 'La cuenta origen y la cuenta destino deben ser distintas';
    end if;
    if not exists (select 1 from public.finanzapp_accounts a where a.id = v_dest and a.user_id = v_uid) then
      raise exception using errcode = 'FZ403',
        message = 'Las transferencias deben ser entre cuentas del mismo usuario';
    end if;
  end if;

  if v_vault is not null and not public.fz_owns_vault_item(v_vault) then
    raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
  end if;
  if v_cc_account is not null and not public.fz_owns_account(v_cc_account) then
    raise exception using errcode = 'FZ403', message = 'La cuenta de crédito no pertenece al usuario';
  end if;
  if v_budget_id is not null and not exists (
       select 1 from public.finanzapp_budgets b
        where b.id = v_budget_id
          and (b.user_id = v_uid or (b.household_id is not null and public.fz_is_active_member(b.household_id)))) then
    raise exception using errcode = 'FZ403', message = 'El presupuesto no pertenece al usuario';
  end if;
  if v_pocket is not null and not exists (
       select 1 from public.finanzapp_pockets k
         join public.finanzapp_accounts a on a.id = k.account_id
        where k.id = v_pocket and a.user_id = v_uid) then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;

  if v_context = 'household' and v_household_id is null then
    raise exception using errcode = 'FZ400', message = 'La transacción de hogar requiere household_id';
  end if;
  if v_household_id is not null and not public.fz_is_active_member(v_household_id) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;
  if v_context = 'household' then
    v_period := public.fz_tx_period_for(v_household_id, v_date);
  end if;

  insert into public.finanzapp_transactions
    (account_id, amount, type, category, description, date, context, household_id, period_id,
     destination_account_id, pocket_id, budget_id, exclude_from_balance, paid_with_credit_card,
     credit_card_account_id, vault_card_id, installments, is_internal_transfer)
  values
    (v_account_id, v_amount, v_type, v_category, v_description, v_date, v_context, v_household_id, v_period,
     v_dest, v_pocket, v_budget_id, v_exclude, v_paid_cc,
     v_cc_account, v_vault, v_installments, (v_type = 'transfer' and v_pocket is not null))
  returning * into v_row;

  return public.fz_transaction_to_json(v_row);
end
$$;

-- Updates a transaction of the caller (Go UpdateTransaction). exclude_from_balance, paid_with_credit_card,
-- is_internal_transfer and period_id are never taken from the client; context is never written.
create or replace function public.fz_update_transaction(p_id uuid, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_old public.finanzapp_transactions%rowtype;
  v_account_id uuid;
  v_amount numeric;
  v_type text;
  v_category text;
  v_description text;
  v_date timestamptz;
  v_context text;
  v_household_id uuid;
  v_budget_id uuid;
  v_dest uuid;
  v_pocket uuid;
  v_cc_account uuid;
  v_vault uuid;
  v_installments integer;
  v_exclude boolean;
  v_paid_cc boolean;
  v_period uuid;
  v_status text;
  v_row public.finanzapp_transactions%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos de la transacción inválidos';
  end if;

  begin
    v_account_id := nullif(p ->> 'account_id', '')::uuid;
    v_amount := nullif(p ->> 'amount', '')::numeric;
    v_type := p ->> 'type';
    v_category := coalesce(p ->> 'category', '');
    v_description := coalesce(p ->> 'description', '');
    v_date := nullif(p ->> 'date', '')::timestamptz;
    v_context := coalesce(p ->> 'context', '');
    v_household_id := nullif(p ->> 'household_id', '')::uuid;
    v_budget_id := nullif(p ->> 'budget_id', '')::uuid;
    v_dest := nullif(p ->> 'destination_account_id', '')::uuid;
    v_pocket := nullif(p ->> 'pocket_id', '')::uuid;
    v_cc_account := nullif(p ->> 'credit_card_account_id', '')::uuid;
    v_vault := nullif(p ->> 'vault_card_id', '')::uuid;
    v_installments := nullif(p ->> 'installments', '')::integer;
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos de la transacción inválidos';
  end;

  if v_amount is null or v_amount <= 0 then
    raise exception using errcode = 'FZ400', message = 'El monto debe ser mayor a cero';
  end if;
  if v_type is null or v_type not in ('income', 'expense', 'transfer') then
    raise exception using errcode = 'FZ400', message = 'Tipo de transacción inválido';
  end if;
  -- An omitted/empty context means "leave unchanged" (the UPDATE never writes it); only an explicit bad value fails.
  if v_context <> '' and v_context not in ('personal', 'household') then
    raise exception using errcode = 'FZ400', message = 'Contexto de transacción inválido';
  end if;
  if v_date is null then
    raise exception using errcode = 'FZ400', message = 'La fecha es obligatoria';
  end if;
  if v_type = 'transfer' and v_dest is not null and v_dest = v_account_id then
    raise exception using errcode = 'FZ400', message = 'La cuenta origen y la cuenta destino deben ser distintas';
  end if;

  -- Owner of the account only (Go GetTransactionByID); the row is locked so the merge below reads committed state.
  select t.* into v_old
    from public.finanzapp_transactions t
    join public.finanzapp_accounts a on a.id = t.account_id
   where t.id = p_id and a.user_id = v_uid
     for update of t;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Transacción no encontrada';
  end if;

  -- OLD period check (the trigger only sees the NEW period).
  if v_old.period_id is not null then
    select pr.status into v_status from public.finanzapp_periods pr where pr.id = v_old.period_id;
    if v_status in ('settled', 'locked') then
      raise exception using errcode = 'FZ423',
        message = 'El periodo está liquidado o bloqueado; no se pueden modificar sus transacciones';
    end if;
  end if;

  -- TARGET period: Bogota month of the new date, find-or-create, FZ423 when closed (active households only; a
  -- member who left keeps the old period so their own rows stay editable).
  v_period := v_old.period_id;
  if v_old.context = 'household' and v_old.household_id is not null
     and public.fz_is_active_member(v_old.household_id) then
    v_period := public.fz_tx_period_for(v_old.household_id, v_date);
  end if;

  if v_account_id is null or (v_account_id is distinct from v_old.account_id and not exists (
       select 1 from public.finanzapp_accounts a where a.id = v_account_id and a.user_id = v_uid)) then
    raise exception using errcode = 'FZ404', message = 'Cuenta no encontrada';
  end if;
  if v_dest is not null and v_dest is distinct from v_old.destination_account_id and not exists (
       select 1 from public.finanzapp_accounts a where a.id = v_dest and a.user_id = v_uid) then
    raise exception using errcode = 'FZ403', message = 'Las transferencias deben ser entre cuentas del mismo usuario';
  end if;
  if v_type = 'transfer' and v_dest is null then
    raise exception using errcode = 'FZ400', message = 'La transferencia requiere una cuenta destino';
  end if;
  if v_vault is not null and v_vault is distinct from v_old.vault_card_id and not public.fz_owns_vault_item(v_vault) then
    raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
  end if;
  if v_cc_account is not null and v_cc_account is distinct from v_old.credit_card_account_id
     and not public.fz_owns_account(v_cc_account) then
    raise exception using errcode = 'FZ403', message = 'La cuenta de crédito no pertenece al usuario';
  end if;
  if v_budget_id is not null and v_budget_id is distinct from v_old.budget_id and not exists (
       select 1 from public.finanzapp_budgets b
        where b.id = v_budget_id
          and (b.user_id = v_uid or (b.household_id is not null and public.fz_is_active_member(b.household_id)))) then
    raise exception using errcode = 'FZ403', message = 'El presupuesto no pertenece al usuario';
  end if;
  if v_pocket is not null and v_pocket is distinct from v_old.pocket_id and not exists (
       select 1 from public.finanzapp_pockets k
         join public.finanzapp_accounts a on a.id = k.account_id
        where k.id = v_pocket and a.user_id = v_uid) then
    raise exception using errcode = 'FZ404', message = 'Bolsillo no encontrado';
  end if;
  if v_household_id is not null and v_household_id is distinct from v_old.household_id
     and not public.fz_is_active_member(v_household_id) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  -- Balance classification is not governed by the client (INV-2).
  v_exclude := v_old.exclude_from_balance;
  v_paid_cc := v_old.paid_with_credit_card;

  if v_old.type = 'expense' and v_old.category = 'Pago Tarjeta'
     and not coalesce(v_old.paid_with_credit_card, false) and v_old.vault_card_id is not null then
    -- Canonical card payment: its identity is fixed.
    if v_budget_id is not null then
      raise exception using errcode = 'FZ400', message = 'Un pago de tarjeta no puede tener presupuesto';
    end if;
    v_type := v_old.type;
    v_category := v_old.category;
    v_household_id := v_old.household_id;
    v_vault := v_old.vault_card_id;
    v_cc_account := v_old.credit_card_account_id;
    v_paid_cc := false;
    v_installments := 1;
    v_budget_id := null;
  elsif coalesce(v_old.paid_with_credit_card, false) then
    v_vault := coalesce(v_vault, v_old.vault_card_id);
    v_cc_account := coalesce(v_cc_account, v_old.credit_card_account_id);
    if v_installments is null or v_installments <= 0 then
      v_installments := v_old.installments;
    end if;
    v_budget_id := coalesce(v_budget_id, v_old.budget_id);
  else
    v_installments := coalesce(v_installments, v_old.installments);
  end if;

  if v_old.context = 'household' and v_household_id is null then
    raise exception using errcode = 'FZ400', message = 'La transacción de hogar requiere household_id';
  end if;

  update public.finanzapp_transactions t
     set amount = v_amount,
         description = v_description,
         category = v_category,
         date = v_date,
         type = v_type,
         account_id = v_account_id,
         household_id = v_household_id,
         period_id = v_period,
         budget_id = v_budget_id,
         destination_account_id = v_dest,
         pocket_id = v_pocket,
         exclude_from_balance = v_exclude,
         paid_with_credit_card = v_paid_cc,
         vault_card_id = v_vault,
         installments = v_installments,
         credit_card_account_id = v_cc_account,
         is_internal_transfer = (v_type = 'transfer' and v_pocket is not null)
   where t.id = p_id
  returning * into v_row;

  return public.fz_transaction_to_json(v_row);
end
$$;

-- Deletes a transaction of the caller (Go DeleteTransaction). The account balance is reverted by the DELETE
-- trigger; the linked pocket is reverted here in the same transaction (income subtracts, expense adds back).
create or replace function public.fz_delete_transaction(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_old public.finanzapp_transactions%rowtype;
  v_status text;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select t.* into v_old
    from public.finanzapp_transactions t
    join public.finanzapp_accounts a on a.id = t.account_id
   where t.id = p_id and a.user_id = v_uid
     for update of t;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Transacción no encontrada';
  end if;

  if v_old.period_id is not null then
    select pr.status into v_status from public.finanzapp_periods pr where pr.id = v_old.period_id;
    if v_status in ('settled', 'locked') then
      raise exception using errcode = 'FZ423',
        message = 'El periodo está liquidado o bloqueado; no se pueden modificar sus transacciones';
    end if;
  end if;

  if v_old.pocket_id is not null and v_old.type in ('income', 'expense') then
    -- Same lock order as the pocket RPCs: account first, pocket second.
    perform 1 from public.finanzapp_accounts a where a.id = v_old.account_id for update;
    if v_old.type = 'income' then
      update public.finanzapp_pockets k set balance = k.balance - v_old.amount
       where k.id = v_old.pocket_id and k.account_id = v_old.account_id;
    else
      update public.finanzapp_pockets k set balance = k.balance + v_old.amount
       where k.id = v_old.pocket_id and k.account_id = v_old.account_id;
    end if;
  end if;

  delete from public.finanzapp_transactions t where t.id = p_id;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Transacción no encontrada';
  end if;
end
$$;

revoke all on function public.fz_transaction_to_json(public.finanzapp_transactions) from public, anon, authenticated;
revoke all on function public.fz_tx_period_for(uuid, timestamptz) from public, anon, authenticated;
revoke all on function public.fz_create_transaction(jsonb) from public, anon;
grant execute on function public.fz_create_transaction(jsonb) to authenticated;
revoke all on function public.fz_update_transaction(uuid, jsonb) from public, anon;
grant execute on function public.fz_update_transaction(uuid, jsonb) to authenticated;
revoke all on function public.fz_delete_transaction(uuid) from public, anon;
grant execute on function public.fz_delete_transaction(uuid) to authenticated;
