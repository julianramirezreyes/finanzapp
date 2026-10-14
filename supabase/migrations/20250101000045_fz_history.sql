-- FinanzApp history RPCs (C8.a; spec RPC-14, RLS-2, RLS-5; design D4/D6).
-- Ports finanzapp-backend transaction_service.go GetPersonalHistory and GetYearlySummary (GET /history/personal and
-- GET /history/yearly-summary) behind two RPCs. Requires 033 (fz_transaction_to_json).
--
--   fz_personal_history(p_month, p_year) -> jsonb   the Go PersonalHistorySummary: 7 aggregates + count + the rows
--   fz_yearly_summary(p_year)            -> jsonb   the Go YearlySummary: 7 aggregates
--
-- Both are SECURITY DEFINER, search_path = '', caller only from auth.uid() (there is NO user parameter), EXECUTE
-- authenticated only. They add no table access: finanzapp_transactions keeps its single SELECT policy and column grants,
-- the client still has no write privilege of any kind.
--
-- GO SEMANTICS PORTED VERBATIM (read from the Go SQL and the Go aggregation loops)
--   * Rows: transactions of accounts OWNED by the caller (a.user_id = auth.uid()), soft-deleted accounts included,
--     any context. Rows of a household partner are never part of it (Go joined through accounts.user_id only). The
--     membership status of the household is not looked at: the caller's own rows stay in their own history after the
--     household is closed or they are removed (Go parity; the caller owns the account).
--   * Window: the America/Bogota calendar month (personal) or year (yearly) of transactions.date. The Go predicate was
--     EXTRACT(YEAR/MONTH FROM date AT TIME ZONE 'America/Bogota'); it is expressed here as a half-open instant range
--     [first instant of the period in Bogota, first instant of the next one), which is the same set of rows (UTC-5, no
--     DST) and can use the date index.
--   * Personal history aggregation: income adds to total_income and movements (no flag is looked at on income, the
--     internal-transfer flag is not a filter anywhere); an expense counts ONLY when it is not paid_with_credit_card and
--     not exclude_from_balance, and then adds to total_expense, movements and expense_personal / expense_household by
--     context; a transfer adds 2 x amount to movements only; balance = total_income - total_expense; count = every row
--     of the month (including rows the expense figures leave out); transactions = every row, newest first.
--   * Yearly aggregation: income adds to total_income and personal_income / household_income by context; an expense
--     counts under the same two flags as above into total_expense and personal_expense / household_expense; transfers
--     are ignored; balance = total_income - total_expense.
--   * Row shape: the same 20-field Go domain.Transaction JSON as the transaction RPCs (fz_transaction_to_json).
--   * No pagination or limit, exactly as Go: the whole month is returned.
--
-- DELTAS vs the Go API (listed in docs/migration-runbook.md; they need user acceptance before the production apply):
--   * Month / year omitted (NULL) default to the current month / year in America/Bogota. Go defaulted to the server
--     clock (UTC on Render), which differs only during the last five hours of a Bogota month / year.
--   * Validation: month must be 1..12 and year 1900..2200 (FZ400, Spanish message). Go accepted any integer and answered
--     200 with an empty result, and silently ignored an unparsable value.
--   * Errors: FZ401 without a session (Go: 401 from the middleware). Go answered 500 "Failed to fetch history: ..." with
--     the SQL error text; here no SQL text is exposed.
--   * Tie-break: rows with the same date are ordered by created_at then id (Go ordered by date only: undefined order).
--   * Amounts are summed as exact numeric (Go summed float64 values); the difference is below one cent.
--   * One statement-consistent snapshot instead of two passes (rows then Go-side loop).
--
-- Idempotent (CREATE OR REPLACE, re-runnable grants). Touches fz_* functions only. The down file is in
-- supabase/rollback/.

set lock_timeout = '5s';

create or replace function public.fz_personal_history(p_month integer default null, p_year integer default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_now timestamp := now() at time zone 'America/Bogota';
  v_month integer;
  v_year integer;
  v_start timestamptz;
  v_end timestamptz;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  v_month := coalesce(p_month, extract(month from v_now)::integer);
  v_year := coalesce(p_year, extract(year from v_now)::integer);
  if v_month < 1 or v_month > 12 then
    raise exception using errcode = 'FZ400', message = 'El mes debe estar entre 1 y 12';
  end if;
  if v_year < 1900 or v_year > 2200 then
    raise exception using errcode = 'FZ400', message = 'El año debe estar entre 1900 y 2200';
  end if;

  v_start := make_timestamptz(v_year, v_month, 1, 0, 0, 0, 'America/Bogota');
  v_end := make_timestamptz(case when v_month = 12 then v_year + 1 else v_year end,
                            case when v_month = 12 then 1 else v_month + 1 end, 1, 0, 0, 0, 'America/Bogota');

  with rows as materialized (
    select t.*
      from public.finanzapp_transactions t
      join public.finanzapp_accounts a on a.id = t.account_id
     where a.user_id = v_uid
       and t.date >= v_start and t.date < v_end
  ), counted as (
    -- Expenses that moved real money: not a card purchase (debt) and not excluded from the balance.
    select r.* from rows r
     where r.type = 'expense'
       and not coalesce(r.paid_with_credit_card, false)
       and not coalesce(r.exclude_from_balance, false)
  ), sums as (
    select
      (select coalesce(sum(r.amount), 0) from rows r where r.type = 'income') as income,
      (select coalesce(sum(c.amount), 0) from counted c) as expense,
      (select coalesce(sum(c.amount) filter (where c.context = 'personal'), 0) from counted c) as expense_personal,
      (select coalesce(sum(c.amount) filter (where c.context = 'household'), 0) from counted c) as expense_household,
      (select coalesce(sum(r.amount), 0) from rows r where r.type = 'transfer') as transfer,
      (select count(*) from rows) as total_count,
      (select coalesce(jsonb_agg(public.fz_transaction_to_json(x) order by x.date desc, x.created_at desc, x.id desc), '[]'::jsonb)
         from rows x) as txs
  )
  select jsonb_build_object(
           'total_income', s.income,
           'total_expense', s.expense,
           'expense_personal', s.expense_personal,
           'expense_household', s.expense_household,
           'movements', s.income + s.expense + s.transfer * 2,
           'balance', s.income - s.expense,
           'count', s.total_count,
           'transactions', s.txs)
    into v_result
    from sums s;

  return v_result;
end
$$;

create or replace function public.fz_yearly_summary(p_year integer default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_year integer;
  v_start timestamptz;
  v_end timestamptz;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  v_year := coalesce(p_year, extract(year from now() at time zone 'America/Bogota')::integer);
  if v_year < 1900 or v_year > 2200 then
    raise exception using errcode = 'FZ400', message = 'El año debe estar entre 1900 y 2200';
  end if;

  v_start := make_timestamptz(v_year, 1, 1, 0, 0, 0, 'America/Bogota');
  v_end := make_timestamptz(v_year + 1, 1, 1, 0, 0, 0, 'America/Bogota');

  with rows as materialized (
    select t.type, t.amount, t.context, t.paid_with_credit_card, t.exclude_from_balance
      from public.finanzapp_transactions t
      join public.finanzapp_accounts a on a.id = t.account_id
     where a.user_id = v_uid
       and t.date >= v_start and t.date < v_end
  ), counted as (
    select r.* from rows r
     where r.type = 'expense'
       and not coalesce(r.paid_with_credit_card, false)
       and not coalesce(r.exclude_from_balance, false)
  ), sums as (
    select
      (select coalesce(sum(r.amount), 0) from rows r where r.type = 'income') as income,
      (select coalesce(sum(r.amount) filter (where r.context = 'personal'), 0) from rows r where r.type = 'income') as income_personal,
      (select coalesce(sum(r.amount) filter (where r.context = 'household'), 0) from rows r where r.type = 'income') as income_household,
      (select coalesce(sum(c.amount), 0) from counted c) as expense,
      (select coalesce(sum(c.amount) filter (where c.context = 'personal'), 0) from counted c) as expense_personal,
      (select coalesce(sum(c.amount) filter (where c.context = 'household'), 0) from counted c) as expense_household
  )
  select jsonb_build_object(
           'total_income', s.income,
           'total_expense', s.expense,
           'balance', s.income - s.expense,
           'personal_income', s.income_personal,
           'personal_expense', s.expense_personal,
           'household_income', s.income_household,
           'household_expense', s.expense_household)
    into v_result
    from sums s;

  return v_result;
end
$$;

revoke all on function public.fz_personal_history(integer, integer) from public, anon;
revoke all on function public.fz_yearly_summary(integer) from public, anon;
grant execute on function public.fz_personal_history(integer, integer) to authenticated;
grant execute on function public.fz_yearly_summary(integer) to authenticated;
