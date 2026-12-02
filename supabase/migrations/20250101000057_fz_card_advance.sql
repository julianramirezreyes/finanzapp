-- A credit card can pay a recurring bill, and a normal transfer from a credit
-- card is a cash advance: the destination bank receives the amount and the
-- same amount becomes debt on the card. No fee.
--
-- The legacy execute_recurring_payment body stays byte-identical (test 15).
-- The wrapper marks the new expense as paid with the card so the balance
-- trigger gives the debit back.
--
-- Idempotent. The down file is in supabase/rollback/.

set lock_timeout = '5s';

alter table public.finanzapp_recurring_payments
  add column if not exists vault_card_id uuid references public.finanzapp_account_vault(id);

grant select (vault_card_id) on public.finanzapp_recurring_payments to authenticated;

-- Live credit card of the caller, sitting on the given account.
create or replace function public.fz_caller_credit_card(p_card uuid, p_account uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_card is not null and p_account is not null and exists (
    select 1
      from public.finanzapp_account_vault v
      join public.finanzapp_accounts a on a.id = v.account_id
     where v.id = p_card
       and a.id = p_account
       and a.user_id = auth.uid()
       and v.deleted_at is null
       and v.is_card
       and jsonb_typeof(v.data) = 'object'
       and v.data ->> 'card_type' = 'credit'
  )
$$;

revoke all on function public.fz_caller_credit_card(uuid, uuid) from public, anon, authenticated;

create or replace function public.update_account_balance()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
    -- Cash advance: a transfer tied to a credit card (no pocket). The destination
    -- bank receives the money. The card account is not debited; the debt is the
    -- transfer itself. Checked before the paid-with-card skip so the deposit lands.
    if tg_op = 'INSERT' then
        if new.type = 'transfer' and new.vault_card_id is not null and new.pocket_id is null then
            if new.destination_account_id is not null then
                update finanzapp_accounts set balance = balance + new.amount where id = new.destination_account_id;
            end if;
            return new;
        end if;

        if new.exclude_from_balance = true or new.paid_with_credit_card = true then
            return new;
        end if;

        if new.type = 'income' then
            update finanzapp_accounts set balance = balance + new.amount where id = new.account_id;
        else
            update finanzapp_accounts set balance = balance - new.amount where id = new.account_id;

            if new.type = 'transfer' and new.destination_account_id is not null then
                update finanzapp_accounts set balance = balance + new.amount where id = new.destination_account_id;
            end if;
        end if;
        return new;

    elsif tg_op = 'DELETE' then
        if old.type = 'transfer' and old.vault_card_id is not null and old.pocket_id is null then
            if old.destination_account_id is not null then
                update finanzapp_accounts set balance = balance - old.amount where id = old.destination_account_id;
            end if;
            return old;
        end if;

        if old.exclude_from_balance = true or old.paid_with_credit_card = true then
            return old;
        end if;

        if old.type = 'income' then
            update finanzapp_accounts set balance = balance - old.amount where id = old.account_id;
        else
            update finanzapp_accounts set balance = balance + old.amount where id = old.account_id;

            if old.type = 'transfer' and old.destination_account_id is not null then
                update finanzapp_accounts set balance = balance - old.amount where id = old.destination_account_id;
            end if;
        end if;
        return old;

    elsif tg_op = 'UPDATE' then
        if old.type = 'transfer' and old.vault_card_id is not null and old.pocket_id is null then
            if old.destination_account_id is not null then
                update finanzapp_accounts set balance = balance - old.amount where id = old.destination_account_id;
            end if;
        elsif old.exclude_from_balance = false and old.paid_with_credit_card = false then
            if old.type = 'income' then
                update finanzapp_accounts set balance = balance - old.amount where id = old.account_id;
            else
                update finanzapp_accounts set balance = balance + old.amount where id = old.account_id;

                if old.type = 'transfer' and old.destination_account_id is not null then
                    update finanzapp_accounts set balance = balance - old.amount where id = old.destination_account_id;
                end if;
            end if;
        end if;

        if new.type = 'transfer' and new.vault_card_id is not null and new.pocket_id is null then
            if new.destination_account_id is not null then
                update finanzapp_accounts set balance = balance + new.amount where id = new.destination_account_id;
            end if;
        elsif new.exclude_from_balance = false and new.paid_with_credit_card = false then
            if new.type = 'income' then
                update finanzapp_accounts set balance = balance + new.amount where id = new.account_id;
            else
                update finanzapp_accounts set balance = balance - new.amount where id = new.account_id;

                if new.type = 'transfer' and new.destination_account_id is not null then
                    update finanzapp_accounts set balance = balance + new.amount where id = new.destination_account_id;
                end if;
            end if;
        end if;

        return new;
    end if;

    return null;
end;
$$;

alter function public.update_account_balance() set search_path = public, pg_temp;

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
    -- A cash advance may land in the same bank that holds the card.
    if v_dest = v_account_id and v_vault is null then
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
  -- Transfer from a credit card: the amount becomes debt and the destination
  -- receives it. The pocket is cleared so it is not an internal move.
  if v_type = 'transfer' and v_vault is not null then
    if not public.fz_caller_credit_card(v_vault, v_account_id) then
      raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
    end if;
    v_pocket := null;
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
  if v_type = 'transfer' and v_dest is not null and v_dest = v_account_id and v_vault is null then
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
  if v_type = 'transfer' and v_vault is not null then
    if not public.fz_caller_credit_card(v_vault, v_account_id) then
      raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
    end if;
    v_pocket := null;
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

create or replace function public.fz_settle_vault_card(p_item_id uuid)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_account uuid;
  v_charges numeric;
  v_payments numeric;
  v_debt numeric;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  -- Ownership + lock the card: two concurrent settles serialize here and the second re-reads debt <= 0.
  select v.account_id into v_account
    from public.finanzapp_account_vault v
    join public.finanzapp_accounts a on a.id = v.account_id
   where v.id = p_item_id and a.user_id = v_uid and v.deleted_at is null
     for update of v;
  if not found then
    raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
  end if;

  select coalesce(sum(t.amount) filter (where (t.type = 'expense' and t.paid_with_credit_card = true) or (t.type = 'transfer' and t.pocket_id is null)), 0),
         coalesce(sum(t.amount) filter (where t.type = 'expense' and t.category = 'Pago Tarjeta'
                                          and t.paid_with_credit_card = false), 0)
    into v_charges, v_payments
    from public.finanzapp_transactions t
   where t.vault_card_id = p_item_id;

  v_debt := v_charges - v_payments;
  if v_debt <= 0 then
    return 0;
  end if;

  insert into public.finanzapp_transactions
    (account_id, amount, type, category, description, date, context, vault_card_id,
     paid_with_credit_card, exclude_from_balance)
  values
    (v_account, v_debt, 'expense', 'Pago Tarjeta', 'Saldo de deuda (perdón)', now(), 'personal', p_item_id,
     false, true);

  return v_debt;
end
$$;

create or replace function public.fz_vault_debt_summary(p_account_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_now timestamptz := now();
  v_month_start timestamptz;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_account_id is null or not exists (
       select 1 from public.finanzapp_accounts a where a.id = p_account_id and a.user_id = v_uid) then
    raise exception using errcode = 'FZ403', message = 'La cuenta no pertenece al usuario';
  end if;

  v_month_start := public.fz_bogota_month_start(v_now);

  return coalesce((
    select jsonb_agg(
             jsonb_build_object(
               'vault_card_id', r.id,
               'card_title', r.title,
               'total_debt', greatest(r.charges - r.payments, 0),
               'month_debt', greatest(r.month_charges - r.month_payments, 0),
               'cutoff_days', to_jsonb(r.cutoff_days),
               'days_until_cutoff', public.fz_vault_days_until_cutoff(v_now, r.cutoff_days),
               'installments', r.installments)
             order by r.created_at desc, r.id)
      from (
        select c.id, c.title, c.created_at,
               coalesce(sum(t.amount) filter (where (t.type = 'expense' and t.paid_with_credit_card = true) or (t.type = 'transfer' and t.pocket_id is null)), 0) as charges,
               coalesce(sum(t.amount) filter (where t.type = 'expense' and t.category = 'Pago Tarjeta'
                                                and t.paid_with_credit_card = false), 0) as payments,
               coalesce(sum(t.amount) filter (where ((t.type = 'expense' and t.paid_with_credit_card = true) or (t.type = 'transfer' and t.pocket_id is null))
                                                and t.date >= v_month_start), 0) as month_charges,
               coalesce(sum(t.amount) filter (where t.type = 'expense' and t.category = 'Pago Tarjeta'
                                                and t.paid_with_credit_card = false
                                                and t.date >= v_month_start), 0) as month_payments,
               -- Go: numbers only, truncated toward zero, array order kept; anything else is skipped.
               coalesce((select array_agg(trunc(x.e::numeric)::integer order by x.o)
                           from jsonb_array_elements(
                                  case when jsonb_typeof(c.data -> 'cutoff_days') = 'array'
                                       then c.data -> 'cutoff_days' else '[]'::jsonb end) with ordinality as x(e, o)
                          where jsonb_typeof(x.e) = 'number' and abs(x.e::numeric) < 2000000000),
                        '{}'::integer[]) as cutoff_days,
               case when jsonb_typeof(c.data -> 'installments') = 'number'
                         and abs((c.data -> 'installments')::numeric) < 2000000000
                    then trunc((c.data -> 'installments')::numeric)::integer else 1 end as installments
          from public.finanzapp_account_vault c
          left join public.finanzapp_transactions t on t.vault_card_id = c.id
         where c.account_id = p_account_id and c.deleted_at is null and c.is_card
           and jsonb_typeof(c.data) = 'object'
           and jsonb_typeof(c.data -> 'card_type') = 'string' and c.data ->> 'card_type' = 'credit'
         group by c.id, c.title, c.created_at, c.data
      ) r
  ), '[]'::jsonb);
end
$$;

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
    'vault_card_id', r.vault_card_id,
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
    v_row.vault_card_id := nullif(p ->> 'vault_card_id', '')::uuid;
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
  if v_row.vault_card_id is not null
     and not public.fz_caller_credit_card(v_row.vault_card_id, v_row.account_id) then
    raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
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
  -- A card payment must not lower the bank. The insert already debited it;
  -- marking the row paid_with_credit_card makes the balance trigger give it back
  -- and the debt summary counts the expense.
  if v_pay.vault_card_id is not null then
    if not public.fz_caller_credit_card(v_pay.vault_card_id, v_pay.account_id) then
      raise exception using errcode = 'FZ403', message = 'La tarjeta del pago recurrente no pertenece al usuario';
    end if;
    update public.finanzapp_transactions
       set paid_with_credit_card = true,
           vault_card_id = v_pay.vault_card_id
     where id = v_tx;
  end if;
  return v_tx;
end
$$;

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
     start_date, next_execution_date, is_auto_confirm, is_active, vault_card_id)
  values
    (gen_random_uuid(), v_uid, v_in.account_id, v_in.context, v_in.household_id, v_in.budget_id, v_in.category,
     v_in.description, v_in.amount, v_in.frequency, v_in.start_date, v_in.start_date, v_in.is_auto_confirm, true,
     v_in.vault_card_id)
  returning * into v_row;

  return public.fz_recurring_payment_to_json(v_row);
end
$$;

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
         is_active = v_in.is_active, vault_card_id = v_in.vault_card_id
   where id = p_id and user_id = v_uid
  returning * into v_row;

  return public.fz_recurring_payment_to_json(v_row);
end
$$;
