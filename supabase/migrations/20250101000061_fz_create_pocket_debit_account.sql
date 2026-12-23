-- FinanzApp 061: creating a pocket / investment with an initial balance debits
-- the account's available balance (atomic). Replaces the Go-parity quirk of
-- 032 (create with initial balance did NOT debit the account), which made
-- money appear from nothing once the pocket was later deleted or withdrawn.
-- User decision 2026-12-23: creating a pocket or investment with an initial
-- amount must always deduct it from the account.
--
--   * fz_create_pocket(account_id, name, initial_balance):
--       - locks the caller's live account row (FOR UPDATE) before checking;
--       - rejects a negative initial balance (FZ400);
--       - rejects an empty/blank name (FZ400);
--       - if initial balance > 0 and the account holds less: FZ400
--         'Saldo insuficiente en la cuenta' (same message as fz_pocket_deposit);
--       - otherwise inserts the pocket and debits the account in the same
--         transaction. initial balance 0 (or null) leaves the account as is.
--   * SECURITY DEFINER, search_path = '', caller only from auth.uid().
--   * Only future creations change: existing pockets and balances are untouched.
--
-- Idempotent (CREATE OR REPLACE, re-runnable grants). The down file is in
-- supabase/rollback/ (restores the 032 definition).

set lock_timeout = '5s';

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
  v_initial numeric;
  v_account_balance numeric;
  v_pocket public.finanzapp_pockets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_name is null or btrim(p_name) = '' then
    raise exception using errcode = 'FZ400', message = 'El nombre del bolsillo es obligatorio';
  end if;
  v_initial := coalesce(p_initial_balance, 0);
  if v_initial < 0 then
    raise exception using errcode = 'FZ400', message = 'El saldo inicial no puede ser negativo';
  end if;

  -- Lock the account row so the sufficiency check and the debit are atomic
  -- with concurrent deposits/withdrawals/transactions on the same account.
  select a.balance into v_account_balance
    from public.finanzapp_accounts a
   where a.id = p_account_id and a.user_id = v_uid and a.deleted_at is null
     for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Cuenta no encontrada';
  end if;

  if v_initial > 0 then
    if v_account_balance < v_initial then
      raise exception using errcode = 'FZ400', message = 'Saldo insuficiente en la cuenta';
    end if;
    update public.finanzapp_accounts a
       set balance = a.balance - v_initial
     where a.id = p_account_id;
  end if;

  insert into public.finanzapp_pockets (account_id, name, balance, created_at, updated_at)
  values (p_account_id, p_name, v_initial, now() at time zone 'UTC', now() at time zone 'UTC')
  returning * into v_pocket;

  return public.fz_pocket_to_json(v_pocket);
end
$$;

revoke all on function public.fz_create_pocket(uuid, text, numeric) from public, anon;
grant execute on function public.fz_create_pocket(uuid, text, numeric) to authenticated;
