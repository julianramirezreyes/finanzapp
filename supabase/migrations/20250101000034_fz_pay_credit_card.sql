-- FinanzApp credit card payment RPC (C3.a part 2; spec RPC-6, RPC-13, SDA-6; design D6). Ports
-- finanzapp-backend transaction_service.go PayCreditCard. Requires 033 (fz_transaction_to_json) and 029
-- (fz_owns_account / fz_owns_vault_item).
--
--   fz_pay_credit_card(jsonb) -> jsonb   SECURITY DEFINER, search_path = '', identity only from auth.uid(),
--                                        EXECUTE authenticated only
--
-- A payment is ONE personal expense row: category 'Pago Tarjeta', vault_card_id = the card, not a card purchase,
-- not excluded. The balance trigger (017) subtracts the cash from the paying account and the derived card debt
-- (sum of card purchases - sum of payments) drops, each effect exactly once, with no twin row. The RPC never
-- touches a balance itself.
--
-- Payload keys: vault_card_id, amount, account_id, date, description. Unknown keys (user_id, credit_card_account_id,
-- anything else) are never read; credit_card_account_id is deprecated and never written (Go ignored it).
--
-- Validation order and errors follow Go: missing card id (FZ400), amount <= 0 or > 10,000,000 (FZ400), paying
-- account or card not owned by the caller (FZ403; an archived or missing card counts as not owned).
--
-- Go parity kept on purpose: there is no overpayment guard (the raw derived debt can go negative; readers clamp it
-- at 0), no check that the paying account has enough balance, and the card is not required to be a credit card.
-- Delta: a missing date is rejected (FZ400); Go stored year 0001.
--
-- Idempotent (CREATE OR REPLACE, re-runnable grants). Touches fz_* functions only. The down file is in
-- supabase/rollback/.

set lock_timeout = '5s';

create or replace function public.fz_pay_credit_card(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_card uuid;
  v_amount numeric;
  v_account uuid;
  v_date timestamptz;
  v_description text;
  v_row public.finanzapp_transactions%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos del pago inválidos';
  end if;

  begin
    v_card := nullif(p ->> 'vault_card_id', '')::uuid;
    v_amount := nullif(p ->> 'amount', '')::numeric;
    v_account := nullif(p ->> 'account_id', '')::uuid;
    v_date := nullif(p ->> 'date', '')::timestamptz;
    v_description := coalesce(p ->> 'description', '');
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos del pago inválidos';
  end;

  if v_card is null then
    raise exception using errcode = 'FZ400', message = 'vault_card_id es obligatorio';
  end if;
  if v_amount is null or v_amount <= 0 then
    raise exception using errcode = 'FZ400', message = 'El monto debe ser mayor a cero';
  end if;
  if v_amount > 10000000 then
    raise exception using errcode = 'FZ400', message = 'El monto excede el máximo permitido';
  end if;
  if v_date is null then
    raise exception using errcode = 'FZ400', message = 'La fecha es obligatoria';
  end if;

  -- IDOR guard: both the paying account and the card must belong to the caller.
  if v_account is null or not exists (
       select 1 from public.finanzapp_accounts a where a.id = v_account and a.user_id = v_uid) then
    raise exception using errcode = 'FZ403', message = 'La cuenta o la tarjeta no pertenece al usuario';
  end if;
  if not public.fz_owns_vault_item(v_card) then
    raise exception using errcode = 'FZ403', message = 'La cuenta o la tarjeta no pertenece al usuario';
  end if;

  if v_description = '' then
    v_description := 'Pago Tarjeta';
  end if;

  insert into public.finanzapp_transactions
    (account_id, amount, type, category, description, date, context, vault_card_id,
     paid_with_credit_card, exclude_from_balance)
  values
    (v_account, v_amount, 'expense', 'Pago Tarjeta', v_description, v_date, 'personal', v_card, false, false)
  returning * into v_row;

  return public.fz_transaction_to_json(v_row);
end
$$;

revoke all on function public.fz_pay_credit_card(jsonb) from public, anon;
grant execute on function public.fz_pay_credit_card(jsonb) to authenticated;
