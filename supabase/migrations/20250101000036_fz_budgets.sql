-- FinanzApp budgets: RLS policy, column grants and CRUD RPCs (C4.a part 1; spec RLS-2, RLS-3, RLS-5, RPC-13,
-- SDA-6; design D5/D6). Ports finanzapp-backend budget_service.go CreateBudget, GetBudgets, UpdateBudget and
-- DeleteBudget and the handlers' validation. Requires 029 (fz_is_active_member).
--
--   1. finanzapp_budgets: SELECT policy (own personal budgets, or household budgets as an ACTIVE member) and
--      COLUMN-level SELECT grants. No INSERT, UPDATE or DELETE privilege of any kind: every write is an RPC.
--      current_amount and order_index are NOT granted: current_amount is a stale column (Go computes it on read),
--      order_index is a legacy column; use fz_list_budgets.
--   2. Internal helpers (not executable by clients): fz_budget_to_json, fz_budget_payload.
--   3. RPCs (all SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only):
--        fz_list_budgets(household), fz_create_budget(p), fz_update_budget(id, p), fz_delete_budget(id)
--
-- DECISIONS
--   * fz_list_budgets is not in the C4.a task list, but the Go GET /budgets computes current_amount from the
--     transactions (eligible-consumption SQL ported verbatim from 035 / Go), so the Supabase repository cannot
--     read budgets from the table alone. It is DEFINER because a household budget sums the rows of BOTH members
--     and a partner's accounts and transactions are not readable by the caller.
--   * Go has no archive endpoint: DeleteBudget is a hard delete that first unlinks the budget from transactions
--     and recurring payments (R1). fz_delete_budget does exactly that, atomically. is_archived is only honored on
--     reads (archived budgets are hidden from the list and from reorder), as in Go.
--   * Row locks, not advisory locks, serialize budget writes: Go locks the finanzapp_users row (personal) or the
--     finanzapp_households row (household) FOR UPDATE, and the same rows are locked here so the Go API and the
--     RPCs also serialize against each other during the transition.
--   * Missing, foreign and non-authorized budgets are indistinguishable on update/delete (FZ404), so existence
--     never leaks. Creation/listing in a household the caller is not an ACTIVE member of is FZ403.
--   * Go parity kept on purpose: personal display_order = MAX over ALL own personal rows (archived included) + 1,
--     household display_order = MAX over non-archived household rows + 1; months <= 0 becomes 1; quota is the full
--     amount when recurrent, else amount / months (rounded to cents); an unparseable target_date is ignored; update
--     never changes household_id, owner, display_order or is_archived and writes every other field from the payload
--     (an absent target_amount/target_date/icon/color clears it; type and period are required).
--
-- AUTHORIZATION DELTAS vs Go (need user acceptance before the production apply):
--   * Update and delete require OWNERSHIP of a personal budget or ACTIVE membership of the budget's household.
--     Go accepted a household in ANY status (pending, closed) and also the budget's creator regardless of
--     membership (user_id = caller), so a removed member could still edit or delete the household's budgets.
--   * Delete of a missing, foreign or unauthorized budget raises FZ404 (Go answered 200 and, worse, unlinked the
--     transactions and recurring payments of a budget the caller did not own BEFORE checking ownership).
--   * Listing a household's budgets requires ACTIVE membership (Go had no check).
--   * Stricter input: a missing/invalid period or type is FZ400 (Go: 400 through the CHECK constraint), amounts
--     beyond numeric(15,2) are FZ400 (Go: 500).
--
-- Known quirk kept (existing trigger, same through Go): deleting a budget that still has a transaction in a settled
-- or locked period fails with FZ423, because check_period_locked rejects ANY update of such a transaction.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_budgets grants/policy
-- and fz_* functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Policy and grants --------------------------------------------------------------------------------------
drop policy if exists fz_budgets_select on public.finanzapp_budgets;
create policy fz_budgets_select on public.finanzapp_budgets
  for select to authenticated
  using (
    (household_id is null and user_id = (select auth.uid()))
    or (household_id is not null and public.fz_is_active_member(household_id))
  );

grant select (id, user_id, household_id, category, amount, period, type, target_amount, target_date, icon, color,
              is_archived, months, is_recurrent, monthly_quota, display_order, created_at)
  on public.finanzapp_budgets to authenticated;

-- 2. Internal helpers ---------------------------------------------------------------------------------------
-- Go json shape (domain.Budget): the amount column is exposed as limit_amount. p_current is the computed
-- consumption (Go computes it on read; the stored column is stale).
create or replace function public.fz_budget_to_json(b public.finanzapp_budgets, p_current numeric)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', b.id,
    'user_id', b.user_id,
    'household_id', b.household_id,
    'category', b.category,
    'type', b.type,
    'target_amount', b.target_amount,
    'current_amount', coalesce(p_current, 0),
    'target_date', b.target_date,
    'icon', b.icon,
    'color', b.color,
    'is_archived', coalesce(b.is_archived, false),
    'limit_amount', b.amount,
    'period', b.period,
    'months', coalesce(b.months, 1),
    'is_recurrent', coalesce(b.is_recurrent, false),
    'monthly_quota', coalesce(b.monthly_quota, 0),
    'display_order', coalesce(b.display_order, 0),
    'created_at', b.created_at
  )
$$;

-- Parses and validates a create/update payload (Go CreateBudgetRequest + validateBudgetAmounts). Returns a
-- normalized jsonb; raises FZ400. Amounts are validated BEFORE anything else, like Go.
create or replace function public.fz_budget_payload(p jsonb, p_for_create boolean)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_category text;
  v_amount numeric;
  v_period text;
  v_type text;
  v_target numeric;
  v_date date;
  v_date_text text;
  v_icon text;
  v_color text;
  v_months integer;
  v_recurrent boolean;
  v_household uuid;
  v_quota numeric;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos del presupuesto inválidos';
  end if;

  begin
    v_category := coalesce(p ->> 'category', '');
    v_amount := coalesce(nullif(p ->> 'amount', '')::numeric, 0);
    v_period := p ->> 'period';
    v_type := nullif(p ->> 'type', '');
    v_target := nullif(p ->> 'target_amount', '')::numeric;
    v_date_text := nullif(p ->> 'target_date', '');
    v_icon := p ->> 'icon';
    v_color := p ->> 'color';
    v_months := coalesce(nullif(p ->> 'months', '')::integer, 0);
    v_recurrent := coalesce(nullif(p ->> 'is_recurrent', '')::boolean, false);
    v_household := nullif(p ->> 'household_id', '')::uuid;
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos del presupuesto inválidos';
  end;

  if v_amount = 'NaN'::numeric or v_amount < 0 then
    raise exception using errcode = 'FZ400', message = 'El monto del presupuesto no puede ser negativo';
  end if;
  if v_target is not null and (v_target = 'NaN'::numeric or v_target < 0) then
    raise exception using errcode = 'FZ400', message = 'El monto objetivo no puede ser negativo';
  end if;
  if v_amount >= 10000000000000 or coalesce(v_target, 0) >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'El monto del presupuesto es demasiado grande';
  end if;
  if v_period is null or v_period not in ('monthly', 'yearly') then
    raise exception using errcode = 'FZ400', message = 'Periodo del presupuesto inválido';
  end if;
  if v_type is null and p_for_create then
    v_type := 'expense';
  end if;
  if v_type is null or v_type not in ('expense', 'saving', 'investment') then
    raise exception using errcode = 'FZ400', message = 'Tipo de presupuesto inválido';
  end if;

  -- Go parses YYYY-MM-DD only and silently ignores anything else.
  if v_date_text ~ '^\d{4}-\d{2}-\d{2}$' then
    begin
      v_date := v_date_text::date;
    exception when others then
      v_date := null;
    end;
  end if;

  if v_months <= 0 then
    v_months := 1;
  end if;
  v_quota := case when v_recurrent then v_amount else round(v_amount / v_months, 2) end;

  return jsonb_build_object(
    'category', v_category,
    'amount', v_amount,
    'period', v_period,
    'type', v_type,
    'target_amount', v_target,
    'target_date', v_date,
    'icon', v_icon,
    'color', v_color,
    'months', v_months,
    'is_recurrent', v_recurrent,
    'monthly_quota', v_quota,
    'household_id', v_household
  );
end
$$;

-- 3. RPCs ---------------------------------------------------------------------------------------------------
-- Lists the caller's personal budgets, or a household's budgets as an ACTIVE member (Go GetBudgets). Archived
-- budgets are hidden. current_amount is the eligible consumption (verbatim from the Go SQL); recurrent budgets
-- only count the current America/Bogota month, goals accumulate all-time.
create or replace function public.fz_list_budgets(p_household_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_household_id is not null and not public.fz_is_active_member(p_household_id) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  select coalesce(jsonb_agg(public.fz_budget_to_json(b, s.total) order by b.display_order, b.category, b.id), '[]'::jsonb)
    into v_result
    from public.finanzapp_budgets b
    left join lateral (
      select sum(t.amount) as total
        from public.finanzapp_transactions t
        join public.finanzapp_accounts a on a.id = t.account_id
       where t.budget_id = b.id
         and t.type = 'expense'
         and t.is_internal_transfer = false
         and not (t.type = 'expense' and t.category = 'Pago Tarjeta' and t.paid_with_credit_card = false
                  and t.vault_card_id is not null)
         and (
           (b.household_id is null and t.context = 'personal' and t.household_id is null and a.user_id = b.user_id)
           or
           (b.household_id is not null and exists (
              select 1 from public.finanzapp_households h
               where h.id = b.household_id and (h.user_a_id = a.user_id or h.user_b_id = a.user_id)))
         )
         and (
           b.is_recurrent = false
           or (
             extract(year from (t.date at time zone 'America/Bogota')) = extract(year from (now() at time zone 'America/Bogota'))
             and extract(month from (t.date at time zone 'America/Bogota')) = extract(month from (now() at time zone 'America/Bogota'))
           )
         )
    ) s on true
   where b.is_archived = false
     and case when p_household_id is null
              then b.user_id = v_uid and b.household_id is null
              else b.household_id = p_household_id end;

  return v_result;
end
$$;

-- Creates a personal budget, or a household budget when household_id is present and the caller is an ACTIVE member.
create or replace function public.fz_create_budget(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_in jsonb;
  v_household uuid;
  v_order integer;
  v_row public.finanzapp_budgets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  v_in := public.fz_budget_payload(p, true);
  v_household := (v_in ->> 'household_id')::uuid;

  if v_household is null then
    perform 1 from public.finanzapp_users where id = v_uid for update;
    if not found then
      raise exception using errcode = 'FZ404', message = 'Usuario no encontrado';
    end if;
    select coalesce(max(display_order), -1) + 1 into v_order
      from public.finanzapp_budgets where user_id = v_uid and household_id is null;
  else
    -- Check before locking so a non-member can never hold the household row lock.
    if not public.fz_is_active_member(v_household) then
      raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
    end if;
    perform 1 from public.finanzapp_households where id = v_household for update;
    if not found or not public.fz_is_active_member(v_household) then
      raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
    end if;
    select coalesce(max(display_order), -1) + 1 into v_order
      from public.finanzapp_budgets where household_id = v_household and is_archived = false;
  end if;

  insert into public.finanzapp_budgets (
    user_id, household_id, category, amount, period, type, target_amount, current_amount, target_date, icon, color,
    is_archived, months, is_recurrent, monthly_quota, display_order
  ) values (
    v_uid, v_household, v_in ->> 'category', (v_in ->> 'amount')::numeric, v_in ->> 'period', v_in ->> 'type',
    (v_in ->> 'target_amount')::numeric, 0, (v_in ->> 'target_date')::date, v_in ->> 'icon', v_in ->> 'color',
    false, (v_in ->> 'months')::integer, (v_in ->> 'is_recurrent')::boolean, (v_in ->> 'monthly_quota')::numeric,
    v_order
  )
  returning * into v_row;

  return public.fz_budget_to_json(v_row, 0);
end
$$;

-- Updates the Go SET list (category, amount, period, type, target, date, icon, color, months, recurrence, quota).
-- Allowed for the owner of a personal budget or an ACTIVE member of the budget's household; anything else FZ404.
create or replace function public.fz_update_budget(p_id uuid, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_in jsonb;
  v_row public.finanzapp_budgets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  v_in := public.fz_budget_payload(p, false);

  select * into v_row from public.finanzapp_budgets where id = p_id for update;
  if not found
     or not ((v_row.household_id is null and v_row.user_id = v_uid)
             or (v_row.household_id is not null and public.fz_is_active_member(v_row.household_id))) then
    raise exception using errcode = 'FZ404', message = 'Presupuesto no encontrado';
  end if;

  update public.finanzapp_budgets set
    category = v_in ->> 'category',
    amount = (v_in ->> 'amount')::numeric,
    period = v_in ->> 'period',
    type = v_in ->> 'type',
    target_amount = (v_in ->> 'target_amount')::numeric,
    target_date = (v_in ->> 'target_date')::date,
    icon = v_in ->> 'icon',
    color = v_in ->> 'color',
    months = (v_in ->> 'months')::integer,
    is_recurrent = (v_in ->> 'is_recurrent')::boolean,
    monthly_quota = (v_in ->> 'monthly_quota')::numeric
  where id = p_id
  returning * into v_row;

  return public.fz_budget_to_json(v_row, 0);
end
$$;

-- Deletes a budget after unlinking its transactions and recurring payments (Go DeleteBudget), in one transaction.
-- Authorization is checked BEFORE any unlink (Go unlinked first).
create or replace function public.fz_delete_budget(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_budgets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select * into v_row from public.finanzapp_budgets where id = p_id for update;
  if not found
     or not ((v_row.household_id is null and v_row.user_id = v_uid)
             or (v_row.household_id is not null and public.fz_is_active_member(v_row.household_id))) then
    raise exception using errcode = 'FZ404', message = 'Presupuesto no encontrado';
  end if;

  update public.finanzapp_transactions set budget_id = null where budget_id = p_id;
  update public.finanzapp_recurring_payments set budget_id = null where budget_id = p_id;
  delete from public.finanzapp_budgets where id = p_id;
end
$$;

-- 4. Privileges ---------------------------------------------------------------------------------------------
revoke all on function public.fz_budget_to_json(public.finanzapp_budgets, numeric) from public, anon, authenticated;
revoke all on function public.fz_budget_payload(jsonb, boolean) from public, anon, authenticated;
revoke all on function public.fz_list_budgets(uuid) from public, anon;
grant execute on function public.fz_list_budgets(uuid) to authenticated;
revoke all on function public.fz_create_budget(jsonb) from public, anon;
grant execute on function public.fz_create_budget(jsonb) to authenticated;
revoke all on function public.fz_update_budget(uuid, jsonb) from public, anon;
grant execute on function public.fz_update_budget(uuid, jsonb) to authenticated;
revoke all on function public.fz_delete_budget(uuid) from public, anon;
grant execute on function public.fz_delete_budget(uuid) to authenticated;
