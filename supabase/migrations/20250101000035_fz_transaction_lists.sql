-- FinanzApp transaction list RPCs (C3.a part 3; spec RLS-2, RLS-3, RPC-14, SDA-7; design D6). Ports
-- finanzapp-backend transaction_service.go GetTransactions, GetBudgetHistory, GetHouseholdTransactions and the
-- GET /transactions handler routing. Requires 033 (fz_transaction_to_json) and 029 (fz_is_active_member).
--
--   fz_list_transactions(account, start, end, budget, limit) -> jsonb array   personal list; a budget id routes to
--                                                                              the budget history (Go handler)
--   fz_budget_history(budget, limit) -> jsonb array                            per-goal movements (Go GetBudgetHistory)
--   fz_list_household_transactions(household) -> jsonb array                   household list, fixed limit 100
--
-- All SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only. They are DEFINER
-- (design said INVOKER) because budgets and households have no client policy yet, and every filter below is explicit
-- ("RLS is the ceiling, not the filter"). Results are JSON arrays shaped like Go domain.Transaction (20 fields), newest
-- first. Ordering adds created_at and id as tie-breakers so pages are deterministic (Go only ordered by date).
--
-- Go parity: limit clamp is the handler's parseLimit (absent, null or <= 0 => 50; above 500 => 500). When a budget id is
-- given, ALL other filters are ignored. The personal list only returns rows of accounts owned by the caller (a
-- household partner's rows are readable through the table policy but are NOT part of this list). The eligible-consumption
-- predicate and the recurrent-budget month rule are ported verbatim from the Go SQL (not from its stale comment: card
-- purchases with paid_with_credit_card = true are NOT excluded). A foreign or unknown budget yields [] (no leak, no 403).
--
-- AUTHORIZATION DELTAS vs Go (need user acceptance before the production apply):
--   * fz_list_household_transactions requires ACTIVE household membership (FZ403 otherwise). Go's GET
--     /households/{h}/transactions had NO membership check: any authenticated caller could read any household's
--     transactions.
--   * fz_budget_history grants household access only to ACTIVE members (Go accepted any household status), and a
--     household budget only lists rows whose account owner is a member (unchanged).
--
-- Idempotent (CREATE OR REPLACE, re-runnable grants). Touches fz_* functions only. The down file is in
-- supabase/rollback/.

set lock_timeout = '5s';

-- Per-goal movements. Ownership is the goal's: the budget belongs to the caller OR to a household where the caller is
-- an active member.
create or replace function public.fz_budget_history(p_budget_id uuid, p_limit integer default 50)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_limit integer := case when p_limit is null or p_limit <= 0 then 50 when p_limit > 500 then 500 else p_limit end;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select coalesce(jsonb_agg(public.fz_transaction_to_json(x) order by x.date desc, x.created_at desc, x.id desc), '[]'::jsonb)
    into v_result
    from (
      select t.*
        from public.finanzapp_transactions t
        join public.finanzapp_budgets b on b.id = t.budget_id
        join public.finanzapp_accounts a on a.id = t.account_id
       where t.budget_id = p_budget_id
         and (b.user_id = v_uid
              or (b.household_id is not null and public.fz_is_active_member(b.household_id)))
         and (
           t.type = 'expense'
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
         )
         and (
           b.is_recurrent = false
           or (
             extract(year from (t.date at time zone 'America/Bogota')) = extract(year from (now() at time zone 'America/Bogota'))
             and extract(month from (t.date at time zone 'America/Bogota')) = extract(month from (now() at time zone 'America/Bogota'))
           )
         )
       order by t.date desc, t.created_at desc, t.id desc
       limit v_limit
    ) x;

  return v_result;
end
$$;

-- Personal list (Go GetTransactions). A budget id switches to the budget history and ignores every other filter.
create or replace function public.fz_list_transactions(
  p_account_id uuid default null,
  p_start timestamptz default null,
  p_end timestamptz default null,
  p_budget_id uuid default null,
  p_limit integer default 50
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_limit integer := case when p_limit is null or p_limit <= 0 then 50 when p_limit > 500 then 500 else p_limit end;
  v_result jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  if p_budget_id is not null then
    return public.fz_budget_history(p_budget_id, v_limit);
  end if;

  select coalesce(jsonb_agg(public.fz_transaction_to_json(x) order by x.date desc, x.created_at desc, x.id desc), '[]'::jsonb)
    into v_result
    from (
      select t.*
        from public.finanzapp_transactions t
        join public.finanzapp_accounts a on a.id = t.account_id
       where a.user_id = v_uid
         and (p_account_id is null or t.account_id = p_account_id)
         and (p_start is null or t.date >= p_start)
         and (p_end is null or t.date <= p_end)
       order by t.date desc, t.created_at desc, t.id desc
       limit v_limit
    ) x;

  return v_result;
end
$$;

-- Household list (Go GetHouseholdTransactions, fixed limit 100). Active membership is REQUIRED here (delta vs Go).
create or replace function public.fz_list_household_transactions(p_household_id uuid)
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
  if p_household_id is null or not public.fz_is_active_member(p_household_id) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  select coalesce(jsonb_agg(public.fz_transaction_to_json(x) order by x.date desc, x.created_at desc, x.id desc), '[]'::jsonb)
    into v_result
    from (
      select t.*
        from public.finanzapp_transactions t
       where t.household_id = p_household_id
       order by t.date desc, t.created_at desc, t.id desc
       limit 100
    ) x;

  return v_result;
end
$$;

revoke all on function public.fz_budget_history(uuid, integer) from public, anon;
grant execute on function public.fz_budget_history(uuid, integer) to authenticated;
revoke all on function public.fz_list_transactions(uuid, timestamptz, timestamptz, uuid, integer) from public, anon;
grant execute on function public.fz_list_transactions(uuid, timestamptz, timestamptz, uuid, integer) to authenticated;
revoke all on function public.fz_list_household_transactions(uuid) from public, anon;
grant execute on function public.fz_list_household_transactions(uuid) to authenticated;
