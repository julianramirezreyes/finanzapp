-- FinanzApp period settlement: policy, column grants and RPCs (C9.a slice 3; spec RPC-1, RPC-2, RPC-13, RPC-14,
-- RLS-3, HH-1; design D5/D6). Ports finanzapp-backend settlement_service.go + settlement_row.go +
-- settlement_handler.go (POST /households/{h}/periods/{p}/settle toggle, GET .../settlement).
-- Requires 027, 029 (fz_is_active_member), 047 (households) and 048 (finanzapp_periods policy + grants: the
-- settlements policy reads periods as the invoking role).
--
--   1. finanzapp_settlements: one SELECT policy (ACTIVE member of the period's household) and COLUMN-level SELECT
--      grants. NO client INSERT/UPDATE/DELETE.
--   2. RPCs (SECURITY DEFINER, search_path = '', caller ONLY from auth.uid(), EXECUTE authenticated only):
--        fz_toggle_settlement(p_period_id), fz_get_settlement(p_period_id)
--      The household is derived from the PERIOD (the Go route carried both ids and rejected a mismatch; with only the
--      period there is nothing to mismatch). Internal helpers fz_settlement_compute / fz_settlement_row_json are not
--      executable by any API role.
--
-- GO ALGORITHM (ported exactly)
--   * Toggle: caller must be an ACTIVE member of the period's household BEFORE any mutation. If the period is
--     'settled' it is REOPENED (status open + the frozen row deleted, one transaction) and the live preview over
--     the current data is returned; otherwise it is SETTLED (status settled + UPSERT of the frozen row on period_id,
--     one transaction) and the computed settlement is returned. Any active member may settle or reopen.
--   * Computation, read from the snapshot items of the period's (household, year, month) with is_excluded = false:
--       incomeA/B  = sum of type 'income' items per payer (user_a / user_b); other payers and NULL payers are ignored
--       paidA/B    = sum of type 'expense' items per payer; total = paidA + paidB
--       proportionA: config.split_method 'equal' -> 0.5; 'custom' -> clamp(custom_split_a, 0, 1);
--                    'proportional', any other value or NO config row -> incomeA / (incomeA + incomeB), 0.5 when the
--                    sum is 0 (025 default is 'proportional'); proportionB = 1 - proportionA
--       shareA = round(total * proportionA, 2); shareB = round(total - shareA, 2)   (half away from zero)
--       diffA = paidA - shareA; diffB = paidB - shareB
--       diffA > 0.005 -> creditor A, debtor B, amount diffA; elif diffB > 0.005 -> creditor B, debtor A, amount diffB;
--       else amount 0 and no debtor / creditor
--   * Frozen row: total_income_a/b = incomes, total_household_expenses = total, proportion_a/b, responsibility_a/b =
--     shares, paid_a/b, delta_a/b = diffs, debtor/creditor, amount_due, status 'pending'. Proportions are stored with
--     the column's 4 decimals (check_proportions_sum accepts the rounding), so a READ of a settled period returns
--     the stored 4-decimal proportions while the settle/preview responses carry the unrounded ones (same as Go).
--   * Read: a SETTLED period returns its frozen row (later changes to the snapshot do not alter it); a settled period
--     with no row (legacy) and any other status return a live preview.
--   * The snapshot is read AS IT IS: nothing is synced and its staleness is not checked (Go never did). A period with
--     no snapshot settles at zero. sync_household_snapshot is NOT used here (slice 4).
--   * JSON: Go's domain.Settlement without the always-zero `id` and `created_at` fields: period_id, total_amount,
--     share_a, share_b, paid_by_a, paid_by_b, diff_a, diff_b, debtor_id, creditor_id (null when balanced), balance,
--     proportion_a, proportion_b. Exactly what Settlement.fromJson reads.
--
-- INTENTIONAL DELTAS vs Go (secure behavior where Go had no check; listed in docs/migration-runbook.md)
--   1. A 'locked' period is neither settled nor reopened: FZ423 (Go treated 'locked' as "not settled" and turned it
--      into 'settled', and the next toggle into 'open', i.e. it bypassed the lock).
--   2. Concurrency: the household row is locked FOR SHARE and the period row FOR UPDATE, so concurrent toggles serialize
--      (each one flips the state, exactly like two sequential Go calls) and a concurrent remove / close waits. Go read
--      the status, then wrote, with no lock (two toggles could both freeze).
--   3. Exact decimal arithmetic (numeric) instead of float64. Identical on every fixture of the spec; differs only on
--      half-cent ties that float64 misrepresents (Go: round(1.15 * 0.5, 2) = 0.57 because 1.15 is 1.14999...; here 0.58).
--   4. Uniform denial: non-member, wrong household, pending / closed household and nonexistent period all answer the
--      same FZ403 (Go: 403 for the first ones, 500 "period not found" for a missing id).
--   5. Error vocabulary: stable FZ codes with Spanish messages instead of Go's plain-text bodies.
--   6. Response omits Go's always-zero `id` and `created_at` (the Dart DTO never read them).
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_settlements,
-- finanzapp_periods (status only, via the RPC) and fz_* functions. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_settlements_select on public.finanzapp_settlements;
create policy fz_settlements_select on public.finanzapp_settlements
  for select to authenticated
  using (exists (
    select 1 from public.finanzapp_periods p
     where p.id = finanzapp_settlements.period_id and public.fz_is_active_member(p.household_id)
  ));

grant select (id, period_id, total_income_a, total_income_b, total_household_expenses, proportion_a, proportion_b,
              responsibility_a, responsibility_b, paid_a, paid_b, delta_a, delta_b, debtor_user_id, creditor_user_id,
              amount_due, status, created_at)
  on public.finanzapp_settlements to authenticated;

-- 2. Internal helpers -----------------------------------------------------------------------------------------
-- Go CalculateSettlement + the incomes, from the CURRENT snapshot items. No caller check: only the DEFINER RPCs
-- below call it (EXECUTE revoked from every API role).
create or replace function public.fz_settlement_compute(p_period_id uuid)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  v_p public.finanzapp_periods%rowtype;
  v_h public.finanzapp_households%rowtype;
  v_method text;
  v_custom numeric;
  v_inc_a numeric;
  v_inc_b numeric;
  v_paid_a numeric;
  v_paid_b numeric;
  v_pa numeric;
  v_total numeric;
  v_share_a numeric;
  v_share_b numeric;
  v_diff_a numeric;
  v_diff_b numeric;
  v_debtor uuid;
  v_creditor uuid;
  v_amount numeric;
begin
  select * into v_p from public.finanzapp_periods p where p.id = p_period_id;
  select * into v_h from public.finanzapp_households h where h.id = v_p.household_id;

  -- One config row per household (unique_household_config); none = proportional.
  select c.split_method, c.custom_split_a into v_method, v_custom
    from public.finanzapp_budget_configs c where c.household_id = v_p.household_id;

  select coalesce(sum(i.amount) filter (where i.type = 'income' and i.user_id = v_h.user_a_id), 0),
         coalesce(sum(i.amount) filter (where i.type = 'income' and i.user_id = v_h.user_b_id), 0),
         coalesce(sum(i.amount) filter (where i.type = 'expense' and i.user_id = v_h.user_a_id), 0),
         coalesce(sum(i.amount) filter (where i.type = 'expense' and i.user_id = v_h.user_b_id), 0)
    into v_inc_a, v_inc_b, v_paid_a, v_paid_b
    from public.finanzapp_household_items i
    join public.finanzapp_household_snapshots s on s.id = i.snapshot_id
   where s.household_id = v_p.household_id and s.year = v_p.year and s.month = v_p.month
     and i.is_excluded = false;

  if v_method = 'equal' then
    v_pa := 0.5;
  elsif v_method = 'custom' then
    v_pa := least(1, greatest(0, coalesce(v_custom, 0.5)));
  elsif v_inc_a + v_inc_b = 0 then
    v_pa := 0.5;
  else
    v_pa := v_inc_a / (v_inc_a + v_inc_b);
  end if;

  v_total := v_paid_a + v_paid_b;
  v_share_a := round(v_total * v_pa, 2);
  v_share_b := round(v_total - v_share_a, 2);
  v_diff_a := v_paid_a - v_share_a;
  v_diff_b := v_paid_b - v_share_b;

  if v_diff_a > 0.005 then
    v_creditor := v_h.user_a_id;
    v_debtor := v_h.user_b_id;
    v_amount := v_diff_a;
  elsif v_diff_b > 0.005 then
    v_creditor := v_h.user_b_id;
    v_debtor := v_h.user_a_id;
    v_amount := v_diff_b;
  else
    v_amount := 0;
  end if;

  return jsonb_build_object(
    'period_id', p_period_id,
    'total_amount', v_total,
    'share_a', v_share_a,
    'share_b', v_share_b,
    'paid_by_a', v_paid_a,
    'paid_by_b', v_paid_b,
    'diff_a', v_diff_a,
    'diff_b', v_diff_b,
    'debtor_id', v_debtor,
    'creditor_id', v_creditor,
    'balance', v_amount,
    'proportion_a', trim_scale(v_pa),
    'proportion_b', trim_scale(1 - v_pa),
    'income_a', v_inc_a,
    'income_b', v_inc_b);
end
$$;

-- Go rowToSettlement: the frozen row as the settlement JSON.
create or replace function public.fz_settlement_row_json(s public.finanzapp_settlements)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'period_id', s.period_id,
    'total_amount', s.total_household_expenses,
    'share_a', s.responsibility_a,
    'share_b', s.responsibility_b,
    'paid_by_a', s.paid_a,
    'paid_by_b', s.paid_b,
    'diff_a', s.delta_a,
    'diff_b', s.delta_b,
    'debtor_id', s.debtor_user_id,
    'creditor_id', s.creditor_user_id,
    'balance', s.amount_due,
    'proportion_a', s.proportion_a,
    'proportion_b', s.proportion_b)
$$;

-- 3. RPCs -----------------------------------------------------------------------------------------------------
-- Toggle: open -> settled (freeze) or settled -> open (reopen), atomically. Active members only.
create or replace function public.fz_toggle_settlement(p_period_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_p public.finanzapp_periods%rowtype;
  v_calc jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  -- Membership first, through the period's household, with a share lock on the household so remove / close
  -- serialize with this call. Nonexistent, foreign, pending and closed all look the same.
  perform 1 from public.finanzapp_households h
    join public.finanzapp_periods p on p.household_id = h.id
   where p.id = p_period_id and h.status = 'active' and (h.user_a_id = v_uid or h.user_b_id = v_uid)
     for share of h;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este periodo';
  end if;

  -- Concurrent toggles serialize here and each sees the status the previous one committed.
  select * into v_p from public.finanzapp_periods p where p.id = p_period_id for update;

  if v_p.status = 'locked' then
    raise exception using errcode = 'FZ423', message = 'El periodo está bloqueado; no se puede liquidar ni reabrir';
  end if;

  if v_p.status = 'settled' then
    update public.finanzapp_periods set status = 'open' where id = p_period_id;
    delete from public.finanzapp_settlements where period_id = p_period_id;
    return public.fz_settlement_compute(p_period_id) - 'income_a' - 'income_b';
  end if;

  v_calc := public.fz_settlement_compute(p_period_id);

  update public.finanzapp_periods set status = 'settled' where id = p_period_id;

  insert into public.finanzapp_settlements (
    period_id, total_income_a, total_income_b, total_household_expenses, proportion_a, proportion_b,
    responsibility_a, responsibility_b, paid_a, paid_b, delta_a, delta_b, debtor_user_id, creditor_user_id,
    amount_due, status)
  values (
    p_period_id, (v_calc ->> 'income_a')::numeric, (v_calc ->> 'income_b')::numeric, (v_calc ->> 'total_amount')::numeric,
    (v_calc ->> 'proportion_a')::numeric, (v_calc ->> 'proportion_b')::numeric,
    (v_calc ->> 'share_a')::numeric, (v_calc ->> 'share_b')::numeric,
    (v_calc ->> 'paid_by_a')::numeric, (v_calc ->> 'paid_by_b')::numeric,
    (v_calc ->> 'diff_a')::numeric, (v_calc ->> 'diff_b')::numeric,
    (v_calc ->> 'debtor_id')::uuid, (v_calc ->> 'creditor_id')::uuid,
    (v_calc ->> 'balance')::numeric, 'pending')
  on conflict (period_id) do update set
    total_income_a = excluded.total_income_a,
    total_income_b = excluded.total_income_b,
    total_household_expenses = excluded.total_household_expenses,
    proportion_a = excluded.proportion_a,
    proportion_b = excluded.proportion_b,
    responsibility_a = excluded.responsibility_a,
    responsibility_b = excluded.responsibility_b,
    paid_a = excluded.paid_a,
    paid_b = excluded.paid_b,
    delta_a = excluded.delta_a,
    delta_b = excluded.delta_b,
    debtor_user_id = excluded.debtor_user_id,
    creditor_user_id = excluded.creditor_user_id,
    amount_due = excluded.amount_due,
    status = excluded.status;

  return v_calc - 'income_a' - 'income_b';
end
$$;

-- Settlement of a period: the FROZEN row when settled, otherwise a live preview. Active members only.
create or replace function public.fz_get_settlement(p_period_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_status text;
  v_row public.finanzapp_settlements%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select p.status into v_status
    from public.finanzapp_periods p
    join public.finanzapp_households h on h.id = p.household_id
   where p.id = p_period_id and h.status = 'active' and (h.user_a_id = v_uid or h.user_b_id = v_uid);
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este periodo';
  end if;

  if v_status = 'settled' then
    select * into v_row from public.finanzapp_settlements s where s.period_id = p_period_id;
    if found then
      return public.fz_settlement_row_json(v_row);
    end if;
    -- Legacy settled period with no frozen row: fall through to a preview, like Go.
  end if;

  return public.fz_settlement_compute(p_period_id) - 'income_a' - 'income_b';
end
$$;

revoke all on function public.fz_settlement_compute(uuid) from public, anon, authenticated;
revoke all on function public.fz_settlement_row_json(public.finanzapp_settlements) from public, anon, authenticated;
revoke all on function public.fz_toggle_settlement(uuid) from public, anon;
revoke all on function public.fz_get_settlement(uuid) from public, anon;
grant execute on function public.fz_toggle_settlement(uuid) to authenticated;
grant execute on function public.fz_get_settlement(uuid) to authenticated;
