-- FinanzApp recurring payments (automation): policy, column grants and RPCs (C6.a part 2; spec RLS-2, RLS-5, SDA-6,
-- SDA-7, RPC-11, RPC-13, RPC-14; design D5/D6). Ports finanzapp-backend automation_service.go + automation_handler.go
-- and wraps the legacy SQL function execute_recurring_payment (migrations 008/019). Requires 029 (authz helpers),
-- 033 (fz_tx_period_for, FZ423 period guard) and 041 (search_path pin on the legacy function).
--
--   1. finanzapp_recurring_payments: SELECT policy (own rows) and COLUMN-level SELECT grants. NO client
--      INSERT/UPDATE/DELETE: every write goes through an RPC (the accounts/vault pattern). The checks a WITH CHECK
--      policy would make (owned account, active household member, accessible budget) run inside the RPCs instead.
--   2. Internal helpers (not callable by clients): fz_recurring_payment_to_json, fz_recurring_payment_input
--   3. RPCs (SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only):
--        fz_pending_recurring_payments(), fz_execute_recurring_payment(uuid), fz_create_recurring_payment(jsonb),
--        fz_update_recurring_payment(uuid, jsonb), fz_delete_recurring_payment(uuid)
--      The list of all payments (Go GET /automation/payments) is a plain PostgREST select on the table, ordered by
--      next_execution_date, which the policy and grants above allow.
--
-- DECISIONS
--   * fz_execute_recurring_payment is a thin wrapper: it locks the payment, authorizes, checks "is it due" against the
--     America/Bogota day, makes sure the household period of the DUE month exists (race-safe find-or-create) and then
--     calls the UNCHANGED legacy function. The legacy function keeps EXECUTE revoked from clients (027); only this
--     DEFINER wrapper reaches it. Transaction dating, category/budget resolution and the next-date arithmetic are the
--     legacy ones (migration 019), so Go and the RPC produce identical rows.
--   * The wrapper pins the session TimeZone to UTC (function-level SET) so the generated transaction date, which the
--     legacy function derives by casting a DATE to timestamptz, does not depend on the caller's session. UTC is what
--     the Go path produced (Supabase default). See the runbook: that date lands on the previous Bogota day.
--   * Pending uses the Bogota calendar day (RPC-14); Go compared against CURRENT_DATE of the database session (UTC).
--   * Missing, foreign or not-owned payment => FZ403 for execute, update and delete (Go: 500 "not found or
--     unauthorized"; spec: forbidden). One code for both, so a caller cannot probe which ids exist.
--   * Create forces is_active = true and next_execution_date = start_date and ignores id, user_id, created_at,
--     last_executed_at and next_date from the payload (Go parity). Update is a full replace (Go parity): next_date and
--     is_active are taken from the payload.
--
-- INTENTIONAL DELTAS vs the Go API (listed in docs/migration-runbook.md; they need user acceptance before prod):
--   * Create/update verify the referenced account belongs to the caller (FZ404), the household is an ACTIVE
--     membership (FZ403) and the budget is the caller's personal budget or one of an active household (FZ403). Go
--     checked none of this, so a user could point a payment at another user's account and have it charged there.
--   * Execute re-verifies those references at run time, so payments created through Go before this migration that
--     point at a foreign account/budget/household cannot be run (FZ403) and are only editable.
--   * Pending is computed on the Bogota day instead of the database session day.
--   * Not-due, inactive and validation failures are typed errors (FZ409 / FZ400) with Spanish messages. Go answered
--     500 with English text for not-due/inactive/unauthorized and ran no validation on amount, frequency or dates
--     (a non-positive amount only failed later, at execution time).
--   * Update normalizes an empty context to personal and requires household_id for the household context (Go
--     stored an empty context that then failed at execution).
--   * Execute returns the id of the created transaction (Go: empty 200); delete of a missing id is FZ403 (Go: 500).
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_recurring_payments and
-- fz_* functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_recurring_payments_select_own on public.finanzapp_recurring_payments;
create policy fz_recurring_payments_select_own on public.finanzapp_recurring_payments
  for select to authenticated
  using (user_id = (select auth.uid()));

-- Column level on purpose (keeps the table-level "no grants" guards 00/01 green). No write privilege at all.
grant select (id, user_id, account_id, category, description, amount, frequency, start_date, next_execution_date,
              last_executed_at, is_auto_confirm, is_active, created_at, context, household_id, budget_id)
  on public.finanzapp_recurring_payments to authenticated;

-- 2. Internal helpers -----------------------------------------------------------------------------------------
-- JSON shaped like the Go RecurringPayment struct: next_date (not next_execution_date) and RFC 3339 midnight-UTC
-- dates, because Go marshalled DATE columns as time.Time.
create or replace function public.fz_recurring_payment_to_json(r public.finanzapp_recurring_payments)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', r.id,
    'user_id', r.user_id,
    'account_id', r.account_id,
    'context', r.context,
    'household_id', r.household_id,
    'budget_id', r.budget_id,
    'category', r.category,
    'description', r.description,
    'amount', r.amount,
    'frequency', r.frequency,
    'start_date', to_char(r.start_date, 'YYYY-MM-DD"T00:00:00Z"'),
    'next_date', to_char(r.next_execution_date, 'YYYY-MM-DD"T00:00:00Z"'),
    'last_executed_at', r.last_executed_at,
    'is_auto_confirm', coalesce(r.is_auto_confirm, false),
    'is_active', coalesce(r.is_active, false),
    'created_at', r.created_at
  )
$$;

-- Parses and validates a create/update payload and checks every reference against the caller. Returns a row with
-- only the writable columns filled. Order: shape/value validation (FZ400) first, then references (FZ404/FZ403).
create or replace function public.fz_recurring_payment_input(p jsonb, p_for_update boolean)
returns public.finanzapp_recurring_payments
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_recurring_payments;
  v_start text;
  v_next text;
  v_amount numeric;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos del pago recurrente inválidos';
  end if;

  begin
    v_row.account_id := nullif(p ->> 'account_id', '')::uuid;
    v_amount := nullif(p ->> 'amount', '')::numeric;
    v_row.category := p ->> 'category';
    v_row.description := coalesce(p ->> 'description', '');
    v_row.frequency := p ->> 'frequency';
    v_row.context := coalesce(nullif(p ->> 'context', ''), 'personal');
    v_row.household_id := nullif(p ->> 'household_id', '')::uuid;
    v_row.budget_id := nullif(p ->> 'budget_id', '')::uuid;
    v_row.is_auto_confirm := coalesce(nullif(p ->> 'is_auto_confirm', '')::boolean, false);
    v_row.is_active := coalesce(nullif(p ->> 'is_active', '')::boolean, false);
    -- Go decoded an RFC 3339 time.Time into a DATE column: the UTC calendar date of the instant. A bare
    -- YYYY-MM-DD is accepted as is.
    v_start := nullif(p ->> 'start_date', '');
    v_next := nullif(p ->> 'next_date', '');
    if v_start is not null then
      v_row.start_date := case when v_start ~ '^\d{4}-\d{2}-\d{2}$' then v_start::date
                               else (v_start::timestamptz at time zone 'UTC')::date end;
    end if;
    if v_next is not null then
      v_row.next_execution_date := case when v_next ~ '^\d{4}-\d{2}-\d{2}$' then v_next::date
                                        else (v_next::timestamptz at time zone 'UTC')::date end;
    end if;
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos del pago recurrente inválidos';
  end;

  if v_amount is null or v_amount = 'NaN'::numeric then
    raise exception using errcode = 'FZ400', message = 'El monto es obligatorio';
  end if;
  v_amount := round(v_amount, 2);
  if v_amount <= 0 then
    raise exception using errcode = 'FZ400', message = 'El monto debe ser mayor a cero';
  end if;
  if v_amount >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'El monto excede el máximo permitido';
  end if;
  v_row.amount := v_amount;
  if v_row.category is null then
    raise exception using errcode = 'FZ400', message = 'La categoría es obligatoria';
  end if;
  if v_row.frequency is null or v_row.frequency not in ('monthly', 'weekly', 'yearly') then
    raise exception using errcode = 'FZ400', message = 'La frecuencia debe ser mensual, semanal o anual';
  end if;
  if v_row.context not in ('personal', 'household') then
    raise exception using errcode = 'FZ400', message = 'Contexto del pago recurrente inválido';
  end if;
  if v_row.context = 'household' and v_row.household_id is null then
    raise exception using errcode = 'FZ400', message = 'El pago de hogar requiere household_id';
  end if;
  if v_row.start_date is null then
    raise exception using errcode = 'FZ400', message = 'La fecha de inicio es obligatoria';
  end if;
  if p_for_update and v_row.next_execution_date is null then
    raise exception using errcode = 'FZ400', message = 'La próxima fecha de ejecución es obligatoria';
  end if;

  if v_row.account_id is null or not public.fz_owns_account(v_row.account_id) then
    raise exception using errcode = 'FZ404', message = 'Cuenta no encontrada';
  end if;
  if v_row.household_id is not null and not public.fz_is_active_member(v_row.household_id) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;
  if v_row.budget_id is not null and not exists (
       select 1 from public.finanzapp_budgets b
        where b.id = v_row.budget_id
          and ((b.household_id is null and b.user_id = v_uid)
               or (b.household_id is not null and public.fz_is_active_member(b.household_id)))) then
    raise exception using errcode = 'FZ403', message = 'El presupuesto no pertenece al usuario';
  end if;

  return v_row;
end
$$;

-- 3. RPCs -----------------------------------------------------------------------------------------------------
-- Active payments due on or before today (America/Bogota), oldest first. Go GetPendingPayments.
create or replace function public.fz_pending_recurring_payments()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := (now() at time zone 'America/Bogota')::date;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  return coalesce((
    select jsonb_agg(public.fz_recurring_payment_to_json(r) order by r.next_execution_date, r.created_at, r.id)
      from public.finanzapp_recurring_payments r
     where r.user_id = v_uid and r.is_active is true and r.next_execution_date <= v_today
  ), '[]'::jsonb);
end
$$;

-- Runs one payment now: creates exactly one expense transaction dated on the DUE date and advances the next date,
-- atomically (one RPC call = one transaction). Returns the id of the new transaction.
create or replace function public.fz_execute_recurring_payment(p_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
set timezone = 'UTC'
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := (now() at time zone 'America/Bogota')::date;
  v_pay public.finanzapp_recurring_payments%rowtype;
  v_tx uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  -- The row lock serializes concurrent executions: the second caller re-reads the advanced next date.
  select * into v_pay from public.finanzapp_recurring_payments where id = p_id and user_id = v_uid for update;
  if not found then
    raise exception using errcode = 'FZ403', message = 'Pago recurrente no encontrado o sin acceso';
  end if;
  if not coalesce(v_pay.is_active, false) then
    raise exception using errcode = 'FZ409', message = 'El pago recurrente está inactivo';
  end if;
  if v_pay.next_execution_date > v_today then
    raise exception using errcode = 'FZ409',
      message = format('El pago aún no vence. Próxima ejecución: %s', v_pay.next_execution_date);
  end if;

  -- References are re-verified at run time (payments created through Go were never checked).
  if not public.fz_owns_account(v_pay.account_id) then
    raise exception using errcode = 'FZ403', message = 'La cuenta del pago recurrente no pertenece al usuario';
  end if;
  if v_pay.context = 'household' and v_pay.household_id is null then
    raise exception using errcode = 'FZ400', message = 'El pago de hogar requiere household_id';
  end if;
  if v_pay.household_id is not null and not public.fz_is_active_member(v_pay.household_id) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;
  if v_pay.budget_id is not null and not exists (
       select 1 from public.finanzapp_budgets b
        where b.id = v_pay.budget_id
          and ((b.household_id is null and b.user_id = v_uid)
               or (b.household_id is not null and public.fz_is_active_member(b.household_id)))) then
    raise exception using errcode = 'FZ403', message = 'El presupuesto no pertenece al usuario';
  end if;

  -- Household payments live in the period of the DUE month (migration 019). Find-or-create it here, race-safe,
  -- and reject a settled/locked period with FZ423 before anything is written.
  if v_pay.context = 'household' then
    perform public.fz_tx_period_for(v_pay.household_id, v_pay.next_execution_date::timestamp at time zone 'America/Bogota');
  end if;

  v_tx := public.execute_recurring_payment(p_id);
  return v_tx;
end
$$;

-- Creates a payment for the caller (Go CreateRecurringPayment): next date starts at start_date and it is active.
create or replace function public.fz_create_recurring_payment(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_in public.finanzapp_recurring_payments;
  v_row public.finanzapp_recurring_payments;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  v_in := public.fz_recurring_payment_input(p, false);

  insert into public.finanzapp_recurring_payments
    (id, user_id, account_id, context, household_id, budget_id, category, description, amount, frequency,
     start_date, next_execution_date, is_auto_confirm, is_active)
  values
    (gen_random_uuid(), v_uid, v_in.account_id, v_in.context, v_in.household_id, v_in.budget_id, v_in.category,
     v_in.description, v_in.amount, v_in.frequency, v_in.start_date, v_in.start_date, v_in.is_auto_confirm, true)
  returning * into v_row;

  return public.fz_recurring_payment_to_json(v_row);
end
$$;

-- Replaces every editable field of a payment of the caller (Go UpdateRecurringPayment).
create or replace function public.fz_update_recurring_payment(p_id uuid, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_in public.finanzapp_recurring_payments;
  v_row public.finanzapp_recurring_payments;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  -- Ownership first, so a foreign id never reaches payload validation.
  perform 1 from public.finanzapp_recurring_payments where id = p_id and user_id = v_uid for update;
  if not found then
    raise exception using errcode = 'FZ403', message = 'Pago recurrente no encontrado o sin acceso';
  end if;
  v_in := public.fz_recurring_payment_input(p, true);

  update public.finanzapp_recurring_payments
     set account_id = v_in.account_id, context = v_in.context, household_id = v_in.household_id,
         budget_id = v_in.budget_id, category = v_in.category, description = v_in.description,
         amount = v_in.amount, frequency = v_in.frequency, start_date = v_in.start_date,
         next_execution_date = v_in.next_execution_date, is_auto_confirm = v_in.is_auto_confirm,
         is_active = v_in.is_active
   where id = p_id and user_id = v_uid
  returning * into v_row;

  return public.fz_recurring_payment_to_json(v_row);
end
$$;

-- Deletes a payment of the caller. A missing or foreign id is FZ403.
create or replace function public.fz_delete_recurring_payment(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  delete from public.finanzapp_recurring_payments where id = p_id and user_id = v_uid;
  if not found then
    raise exception using errcode = 'FZ403', message = 'Pago recurrente no encontrado o sin acceso';
  end if;
end
$$;

revoke all on function public.fz_recurring_payment_to_json(public.finanzapp_recurring_payments) from public, anon, authenticated;
revoke all on function public.fz_recurring_payment_input(jsonb, boolean) from public, anon, authenticated;
revoke all on function public.fz_pending_recurring_payments() from public, anon;
revoke all on function public.fz_execute_recurring_payment(uuid) from public, anon;
revoke all on function public.fz_create_recurring_payment(jsonb) from public, anon;
revoke all on function public.fz_update_recurring_payment(uuid, jsonb) from public, anon;
revoke all on function public.fz_delete_recurring_payment(uuid) from public, anon;
grant execute on function public.fz_pending_recurring_payments() to authenticated;
grant execute on function public.fz_execute_recurring_payment(uuid) to authenticated;
grant execute on function public.fz_create_recurring_payment(jsonb) to authenticated;
grant execute on function public.fz_update_recurring_payment(uuid, jsonb) to authenticated;
grant execute on function public.fz_delete_recurring_payment(uuid) to authenticated;
