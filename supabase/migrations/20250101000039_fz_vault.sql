-- FinanzApp vault: policies, column grants and RPCs (C5.a part 1; spec RLS-2, RLS-5, RPC-7, RPC-13, SDA-7;
-- design D5/D6). Ports finanzapp-backend vault_service.go + vault_handler.go. Requires 029 (fz_owns_account,
-- fz_owns_vault_item), 031 (fz_bogota_month_start) and 033/034 (the transactions that define card debt).
--
--   1. finanzapp_account_vault: SELECT policy (live items of accounts the caller owns) and COLUMN-level SELECT
--      grants. NO client INSERT/UPDATE/DELETE: every write goes through an RPC (the accounts pattern).
--   2. fz_vault_days_until_cutoff(timestamptz, int[]): pure Bogota helper ported from Go GetVaultDebtSummary.
--   3. RPCs (SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only):
--        fz_create_vault_item, fz_update_vault_item, fz_delete_vault_item, fz_archive_vault_item,
--        fz_settle_vault_card, fz_vault_debt_summary
--
-- DECISIONS
--   * Design D5 listed direct INSERT/UPDATE for the vault; this follows the accounts pattern instead (RPC writes,
--     column-level SELECT only): the payload is secret (number, cvv) and a single write path keeps one place to
--     validate and to audit.
--   * The list is a direct SELECT (RLS is the ceiling, the client still filters account_id and deleted_at). The
--     policy hides archived rows, so an archived card (and its payload) is unreachable from the client. A foreign
--     account yields zero rows instead of Go's 403 (no existence leak).
--   * Missing, foreign and archived items are indistinguishable (FZ403), as in Go (ErrVaultItemForbidden), so the
--     existence of a card or of its movements never leaks to another user.
--   * Delete locks the card row FOR UPDATE, then checks movements. A concurrent insert of a movement for the card
--     takes FOR KEY SHARE through the vault_card_id foreign key, which conflicts with that lock: either the delete
--     sees the committed movement (FZ412) or the insert fails on the foreign key after the delete committed (23503).
--     History is never destroyed. This replaces Go's SERIALIZABLE transaction.
--   * Settle locks the same row, so two settles serialize and the second finds debt <= 0 (returns 0, writes nothing).
--
-- INTENTIONAL DELTAS vs Go (need user acceptance before the prod apply, see docs/migration-runbook.md)
--   1. An archived card can no longer be deleted by id (Go's delete ownership check ignored deleted_at): FZ403.
--   2. Reading the vault of an account that is not yours returns an empty list (Go: 403).
--   3. data is validated as JSON and a null title is rejected with FZ400 (Go: 500 from the database).
--   4. The debt summary returns [] (not null) when there are no credit cards and [] for missing cutoffs.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_account_vault and
-- fz_* functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_vault_select_own on public.finanzapp_account_vault;
create policy fz_vault_select_own on public.finanzapp_account_vault
  for select to authenticated
  using (deleted_at is null and public.fz_owns_account(account_id));

-- Column level on purpose (keeps the table-level "no grants" guards 00/01 green). No write privilege at all.
grant select (id, account_id, title, data, is_card, card_type, created_at, updated_at, deleted_at)
  on public.finanzapp_account_vault to authenticated;

-- 2. Pure helper ----------------------------------------------------------------------------------------------
-- Days from p_now until the next statement cutoff on the Bogota calendar, exactly as Go: the first cutoff in ARRAY
-- ORDER that is strictly greater than today, else (days left in this month) + the FIRST array element.
create or replace function public.fz_vault_days_until_cutoff(p_now timestamptz, p_cutoff_days integer[])
returns integer
language sql
immutable
set search_path = ''
as $$
  select case
           when coalesce(cardinality(p_cutoff_days), 0) = 0 then 0
           else coalesce(
                  (select u.c - x.d
                     from unnest(p_cutoff_days) with ordinality as u(c, o)
                    where u.c > x.d
                    order by u.o
                    limit 1),
                  (x.last_day - x.d) + (select u.c from unnest(p_cutoff_days) with ordinality as u(c, o) where u.o = 1))
         end
    from (select extract(day from n)::integer as d,
                 extract(day from (date_trunc('month', n) + interval '1 month' - interval '1 day'))::integer as last_day
            from (select p_now at time zone 'America/Bogota' as n) y) x
$$;

revoke all on function public.fz_vault_days_until_cutoff(timestamptz, integer[]) from public, anon;
grant execute on function public.fz_vault_days_until_cutoff(timestamptz, integer[]) to authenticated;

-- 3. RPCs -----------------------------------------------------------------------------------------------------
-- Creates a vault item under an account the caller owns. Returns the Go VaultItem JSON (data as a string).
create or replace function public.fz_create_vault_item(
  p_account_id uuid,
  p_title text,
  p_data text,
  p_is_card boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_data jsonb;
  v_row public.finanzapp_account_vault%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  -- Ownership gate FIRST: on denial nothing is validated or written (Go INV-1).
  if p_account_id is null or not public.fz_owns_account(p_account_id) then
    raise exception using errcode = 'FZ403', message = 'La cuenta no pertenece al usuario';
  end if;
  if p_title is null then
    raise exception using errcode = 'FZ400', message = 'El título es obligatorio';
  end if;
  begin
    v_data := nullif(p_data, '')::jsonb;
  exception when others then
    v_data := null;
  end;
  if v_data is null then
    raise exception using errcode = 'FZ400', message = 'Los datos del elemento no son un JSON válido';
  end if;

  insert into public.finanzapp_account_vault (account_id, title, data, is_card)
  values (p_account_id, p_title, v_data, coalesce(p_is_card, false))
  returning * into v_row;

  return jsonb_strip_nulls(jsonb_build_object(
    'id', v_row.id, 'account_id', v_row.account_id, 'title', v_row.title, 'data', v_row.data::text,
    'is_card', v_row.is_card, 'card_type', v_row.card_type,
    'created_at', v_row.created_at, 'updated_at', v_row.updated_at));
end
$$;

-- Updates title, data and is_card of a live item the caller owns (never moves it to another account).
create or replace function public.fz_update_vault_item(
  p_item_id uuid,
  p_title text,
  p_data text,
  p_is_card boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_data jsonb;
  v_row public.finanzapp_account_vault%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_item_id is null or not public.fz_owns_vault_item(p_item_id) then
    raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
  end if;
  if p_title is null then
    raise exception using errcode = 'FZ400', message = 'El título es obligatorio';
  end if;
  begin
    v_data := nullif(p_data, '')::jsonb;
  exception when others then
    v_data := null;
  end;
  if v_data is null then
    raise exception using errcode = 'FZ400', message = 'Los datos del elemento no son un JSON válido';
  end if;

  -- Ownership is re-checked inside the UPDATE so an archive that commits in between cannot be bypassed.
  update public.finanzapp_account_vault v
     set title = p_title, data = v_data, is_card = coalesce(p_is_card, false), updated_at = now()
    from public.finanzapp_accounts a
   where v.id = p_item_id and a.id = v.account_id and a.user_id = v_uid and v.deleted_at is null
  returning v.* into v_row;
  if not found then
    raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
  end if;

  return jsonb_strip_nulls(jsonb_build_object(
    'id', v_row.id, 'account_id', v_row.account_id, 'title', v_row.title, 'data', v_row.data::text,
    'is_card', v_row.is_card, 'card_type', v_row.card_type,
    'created_at', v_row.created_at, 'updated_at', v_row.updated_at));
end
$$;

-- Hard-deletes a live item the caller owns, only when no transaction references it.
create or replace function public.fz_delete_vault_item(p_item_id uuid)
returns void
language plpgsql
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

  -- Ownership through the account, live items only, and the row lock that serializes against settle and against
  -- concurrent movements (their foreign key takes FOR KEY SHARE on this row).
  select v.id into v_id
    from public.finanzapp_account_vault v
    join public.finanzapp_accounts a on a.id = v.account_id
   where v.id = p_item_id and a.user_id = v_uid and v.deleted_at is null
     for update of v;
  if not found then
    raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
  end if;

  if exists (select 1 from public.finanzapp_transactions t where t.vault_card_id = v_id) then
    raise exception using errcode = 'FZ412', message = 'No puedes eliminar una tarjeta con movimientos asociados';
  end if;

  delete from public.finanzapp_account_vault where id = v_id;
end
$$;

-- Soft-deletes (archives) a live item the caller owns; its transactions stay.
create or replace function public.fz_archive_vault_item(p_item_id uuid)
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

  update public.finanzapp_account_vault v
     set deleted_at = now()
    from public.finanzapp_accounts a
   where v.id = p_item_id and v.account_id = a.id and a.user_id = v_uid and v.deleted_at is null;
  if not found then
    raise exception using errcode = 'FZ403', message = 'La tarjeta no pertenece al usuario';
  end if;
end
$$;

-- Drives the card's derived debt (card purchases - payments, both keyed by vault_card_id) to zero with ONE
-- forgiveness payment that moves no cash (exclude_from_balance). The amount is always recomputed here. Idempotent:
-- with no debt it writes nothing and returns 0. Returns the settled amount.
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

  select coalesce(sum(t.amount) filter (where t.type = 'expense' and t.paid_with_credit_card = true), 0),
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

-- Debt per live credit card (data.card_type = 'credit') of an account the caller owns, newest card first.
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
               coalesce(sum(t.amount) filter (where t.type = 'expense' and t.paid_with_credit_card = true), 0) as charges,
               coalesce(sum(t.amount) filter (where t.type = 'expense' and t.category = 'Pago Tarjeta'
                                                and t.paid_with_credit_card = false), 0) as payments,
               coalesce(sum(t.amount) filter (where t.type = 'expense' and t.paid_with_credit_card = true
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

revoke all on function public.fz_create_vault_item(uuid, text, text, boolean) from public, anon;
revoke all on function public.fz_update_vault_item(uuid, text, text, boolean) from public, anon;
revoke all on function public.fz_delete_vault_item(uuid) from public, anon;
revoke all on function public.fz_archive_vault_item(uuid) from public, anon;
revoke all on function public.fz_settle_vault_card(uuid) from public, anon;
revoke all on function public.fz_vault_debt_summary(uuid) from public, anon;
grant execute on function public.fz_create_vault_item(uuid, text, text, boolean) to authenticated;
grant execute on function public.fz_update_vault_item(uuid, text, text, boolean) to authenticated;
grant execute on function public.fz_delete_vault_item(uuid) to authenticated;
grant execute on function public.fz_archive_vault_item(uuid) to authenticated;
grant execute on function public.fz_settle_vault_card(uuid) to authenticated;
grant execute on function public.fz_vault_debt_summary(uuid) to authenticated;
