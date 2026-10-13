-- FinanzApp accounts: RLS policies, column grants and RPCs (C2.a part 1; spec RLS-2, RLS-5, RPC-12/13/14, SDA-7;
-- design D5/D6). Ports finanzapp-backend account_service.go + account_handler.go.
--
--   0. Pin search_path on the six transaction trigger functions (see below)
--   1. Pure Bogota helpers: fz_bogota_month_start(timestamptz), fz_days_until_cutoff(timestamptz, int)
--   2. finanzapp_accounts: cutoff_day range constraint (NOT VALID, enforced for new/updated rows only),
--      SELECT/UPDATE policies for the owner, COLUMN-level grants (no INSERT, no DELETE, no balance writes)
--   3. RPCs (all SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only):
--        fz_create_account, fz_delete_account (soft delete), fz_reorder_accounts, fz_account_debt_summary
--
-- DECISIONS
--   * No household partner access to accounts: the Go endpoints are strictly user_id scoped and design D5 states
--     a partner never sees accounts. Only the owner reads/edits their rows.
--   * SELECT policy is `user_id = auth.uid()` (soft-deleted rows stay readable to the owner for history); the
--     client filters deleted_at IS NULL explicitly, like Go. UPDATE additionally requires deleted_at IS NULL.
--   * fz_account_debt_summary is SECURITY DEFINER (design D6 said INVOKER): authenticated has no SELECT policy on
--     finanzapp_transactions until C3, so an INVOKER function could not read the card expenses. It checks
--     ownership itself.
--   * Missing, foreign and soft-deleted accounts are indistinguishable (FZ404), so existence never leaks.
--   * Go parity quirks kept on purpose: debt summary field cutoff_day is always 0; a negative credit initial
--     balance becomes a positive balance; reorder ignores expected_order and silently ignores unknown/foreign ids.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, guarded constraint, re-runnable grants). Touches
-- finanzapp_accounts and fz_* functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 0. Trigger functions invoked from DEFINER RPCs ------------------------------------------------------------
-- The fz_* RPCs run with search_path = '' and the transaction triggers (balance, audit, period lock, transfer
-- ownership, household membership/coherence) reference tables WITHOUT a schema, so they fail with
-- "relation ... does not exist" when fired from an RPC (found while writing the Initial Balance insert).
-- A function-level SET overrides the caller's search_path. Metadata only: bodies are NOT changed, the Go API is
-- unaffected (it already resolves to public). Guarded so a missing function never aborts the migration.
do $$
declare
  v_sig text;
begin
  foreach v_sig in array array[
    'public.update_account_balance()', 'public.audit_transaction_changes()',
    'public.check_period_locked()', 'public.check_transfer_ownership()',
    'public.check_household_membership()', 'public.check_period_household_coherence()'
  ] loop
    if to_regprocedure(v_sig) is not null then
      execute format('alter function %s set search_path = public, pg_temp', v_sig);
    end if;
  end loop;
end
$$;

-- 1. Bogota helpers ----------------------------------------------------------------------------------------
-- First instant of the Bogota calendar month that contains p_now (UTC-5, no DST).
create or replace function public.fz_bogota_month_start(p_now timestamptz)
returns timestamptz
language sql
stable
set search_path = ''
as $$
  select date_trunc('month', p_now at time zone 'America/Bogota') at time zone 'America/Bogota'
$$;

-- Days from p_now until the next monthly statement cutoff, on the Bogota calendar (Go daysUntilCutoff).
create or replace function public.fz_days_until_cutoff(p_now timestamptz, p_cutoff_day integer)
returns integer
language sql
stable
set search_path = ''
as $$
  select case
           when t.d < p_cutoff_day then p_cutoff_day - t.d
           else (t.last_day - t.d) + p_cutoff_day
         end
    from (select extract(day from n)::integer as d,
                 extract(day from (date_trunc('month', n) + interval '1 month' - interval '1 day'))::integer as last_day
            from (select p_now at time zone 'America/Bogota' as n) x) t
$$;

revoke all on function public.fz_bogota_month_start(timestamptz) from public, anon;
grant execute on function public.fz_bogota_month_start(timestamptz) to authenticated;
revoke all on function public.fz_days_until_cutoff(timestamptz, integer) from public, anon;
grant execute on function public.fz_days_until_cutoff(timestamptz, integer) to authenticated;

-- 2. Table rules ----------------------------------------------------------------------------------------------
-- Go validates cutoff_day in 1..31 in the handler; direct client updates need the same rule in the database.
-- NOT VALID: no scan of existing rows (safe on the shared production table), enforced on every new write.
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.finanzapp_accounts'::regclass
                    and conname = 'fz_accounts_cutoff_day_range') then
    alter table public.finanzapp_accounts
      add constraint fz_accounts_cutoff_day_range
      check (cutoff_day is null or cutoff_day between 1 and 31) not valid;
  end if;
end
$$;

drop policy if exists fz_accounts_select_own on public.finanzapp_accounts;
create policy fz_accounts_select_own on public.finanzapp_accounts
  for select to authenticated
  using (user_id = (select auth.uid()));

drop policy if exists fz_accounts_update_own on public.finanzapp_accounts;
create policy fz_accounts_update_own on public.finanzapp_accounts
  for update to authenticated
  using (user_id = (select auth.uid()) and deleted_at is null)
  with check (user_id = (select auth.uid()) and deleted_at is null);

-- Column level on purpose (keeps the table-level "no grants" guards 00/01 green). balance, display_order,
-- user_id and deleted_at are never writable directly: only the RPCs and the balance trigger change them.
grant select (id, user_id, name, type, balance, currency, include_in_net_worth, created_at, deleted_at,
              display_order, cutoff_day)
  on public.finanzapp_accounts to authenticated;
grant update (name, type, currency, include_in_net_worth, cutoff_day)
  on public.finanzapp_accounts to authenticated;

-- 3. RPCs -----------------------------------------------------------------------------------------------------
-- Creates an account. Credit: initial balance is DEBT stored as a negative balance, no transaction. Other
-- types: an "Initial Balance" income transaction (the balance trigger applies it) when the amount is > 0.
create or replace function public.fz_create_account(
  p_name text,
  p_type text,
  p_currency text default 'USD',
  p_initial_balance numeric default 0,
  p_include_in_net_worth boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_initial numeric := coalesce(p_initial_balance, 0);
  v_start numeric := 0;
  v_order integer;
  v_id uuid;
  v_acc public.finanzapp_accounts%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_name is null then
    raise exception using errcode = 'FZ400', message = 'El nombre de la cuenta es obligatorio';
  end if;
  if p_type is null or p_type not in ('cash', 'savings', 'credit', 'investment') then
    raise exception using errcode = 'FZ400', message = 'Tipo de cuenta inválido';
  end if;
  if p_type <> 'credit' and v_initial < 0 then
    raise exception using errcode = 'FZ400', message = 'El saldo inicial no puede ser negativo';
  end if;
  if not exists (select 1 from public.finanzapp_users u where u.id = v_uid) then
    raise exception using errcode = 'FZ404', message = 'No se encontró tu perfil';
  end if;

  -- Serializes concurrent create/reorder for the same user (display_order = MAX + 1 must not race).
  perform pg_advisory_xact_lock(hashtextextended('fz_accounts:' || v_uid::text, 0));

  if p_type = 'credit' then
    v_start := -v_initial;
  end if;

  select coalesce(max(a.display_order), 0) + 1 into v_order
    from public.finanzapp_accounts a
   where a.user_id = v_uid and a.deleted_at is null;

  insert into public.finanzapp_accounts
    (user_id, name, type, balance, currency, include_in_net_worth, display_order)
  values
    (v_uid, p_name, p_type, v_start, coalesce(p_currency, 'USD'), coalesce(p_include_in_net_worth, true), v_order)
  returning id into v_id;

  if p_type <> 'credit' and v_initial > 0 then
    insert into public.finanzapp_transactions
      (account_id, amount, type, category, description, date, context)
    values
      (v_id, v_initial, 'income', 'Initial Balance', 'Initial Balance', now(), 'personal');
  end if;

  select * into v_acc from public.finanzapp_accounts a where a.id = v_id;
  return jsonb_strip_nulls(jsonb_build_object(
    'id', v_acc.id,
    'user_id', v_acc.user_id,
    'name', v_acc.name,
    'type', v_acc.type,
    'balance', v_acc.balance,
    'currency', v_acc.currency,
    'include_in_net_worth', v_acc.include_in_net_worth,
    'created_at', v_acc.created_at,
    'display_order', v_acc.display_order,
    'cutoff_day', v_acc.cutoff_day
  ));
end
$$;

-- Soft delete (Go DeleteAccount): only the caller's active account; anything else is FZ404.
create or replace function public.fz_delete_account(p_account_id uuid)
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

  update public.finanzapp_accounts a
     set deleted_at = now()
   where a.id = p_account_id and a.user_id = v_uid and a.deleted_at is null;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Cuenta no encontrada';
  end if;
end
$$;

-- Persists display_order for [{id, order[, expected_order]}] atomically (Go ReorderAccounts). The payload is
-- validated completely before any write. expected_order is ignored and unknown/foreign ids are skipped, like Go.
-- When an id repeats, the last occurrence wins (Go applies the items sequentially).
create or replace function public.fz_reorder_accounts(p_items jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_item jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception using errcode = 'FZ400', message = 'Datos de orden inválidos';
  end if;

  for v_item in select e.value from jsonb_array_elements(p_items) as e loop
    begin
      if jsonb_typeof(v_item) <> 'object' or coalesce(jsonb_typeof(v_item -> 'order'), '') <> 'number' then
        raise exception 'invalid item';
      end if;
      perform (v_item ->> 'id')::uuid, (v_item ->> 'order')::integer;
    exception when others then
      raise exception using errcode = 'FZ400', message = 'Datos de orden inválidos';
    end;
  end loop;

  perform pg_advisory_xact_lock(hashtextextended('fz_accounts:' || v_uid::text, 0));

  update public.finanzapp_accounts a
     set display_order = i.ord
    from (select distinct on (x.id) x.id, x.ord
            from (select (e.value ->> 'id')::uuid as id,
                         (e.value ->> 'order')::integer as ord,
                         e.n
                    from jsonb_array_elements(p_items) with ordinality as e(value, n)) x
           order by x.id, x.n desc) i
   where a.id = i.id and a.user_id = v_uid;
end
$$;

-- Debt of a credit account (Go GetDebtSummary): total = every expense charged to the card; month = from the
-- first instant of the current Bogota month (inclusive, no upper bound). cutoff_day is always 0 (Go parity).
create or replace function public.fz_account_debt_summary(p_account_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_acc public.finanzapp_accounts%rowtype;
  v_total numeric;
  v_month numeric;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select * into v_acc
    from public.finanzapp_accounts a
   where a.id = p_account_id and a.user_id = v_uid and a.deleted_at is null;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Cuenta no encontrada';
  end if;
  if v_acc.type <> 'credit' then
    raise exception using errcode = 'FZ400', message = 'La cuenta no es una tarjeta de crédito';
  end if;

  select coalesce(sum(t.amount), 0) into v_total
    from public.finanzapp_transactions t
   where t.credit_card_account_id = p_account_id and t.type = 'expense';

  select coalesce(sum(t.amount), 0) into v_month
    from public.finanzapp_transactions t
   where t.credit_card_account_id = p_account_id and t.type = 'expense'
     and t.date >= public.fz_bogota_month_start(now());

  return jsonb_build_object(
    'total_debt', v_total,
    'month_debt', v_month,
    'cutoff_day', 0,
    'days_until_cutoff',
      case when v_acc.cutoff_day is null then 0
           else public.fz_days_until_cutoff(now(), v_acc.cutoff_day) end
  );
end
$$;

revoke all on function public.fz_create_account(text, text, text, numeric, boolean) from public, anon;
grant execute on function public.fz_create_account(text, text, text, numeric, boolean) to authenticated;
revoke all on function public.fz_delete_account(uuid) from public, anon;
grant execute on function public.fz_delete_account(uuid) to authenticated;
revoke all on function public.fz_reorder_accounts(jsonb) from public, anon;
grant execute on function public.fz_reorder_accounts(jsonb) to authenticated;
revoke all on function public.fz_account_debt_summary(uuid) from public, anon;
grant execute on function public.fz_account_debt_summary(uuid) to authenticated;
