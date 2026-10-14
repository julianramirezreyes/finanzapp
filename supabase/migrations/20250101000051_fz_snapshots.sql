-- FinanzApp household snapshots: policies, column grants and RPCs (C9.a slice 4; spec RPC-2, RPC-10, RPC-13, RPC-14,
-- RLS-3, HH-1; design D5/D6). Ports finanzapp-backend household_snapshot_service.go + period_guard.go +
-- household_snapshot_handler.go (POST /households/{h}/sync, POST /households/{h}/clear, GET /households/{h}/snapshot).
-- The item edit/delete RPCs (PUT/DELETE /household-items/{id}) are in 052. Requires 027, 029 (fz_is_active_member),
-- 047 (households), 048 (periods) and 050 (search_path pin on the legacy sync function).
--
--   1. finanzapp_household_snapshots / finanzapp_household_items: one SELECT policy each (ACTIVE member of the
--      household; items through their snapshot) and COLUMN-level SELECT grants. NO client INSERT/UPDATE/DELETE.
--   2. RPCs (SECURITY DEFINER, search_path = '', caller ONLY from auth.uid(), EXECUTE authenticated only):
--        fz_sync_household_snapshot(p_household_id, p_year, p_month) -> uuid
--        fz_clear_household_snapshot(p_household_id, p_year, p_month) -> void
--        fz_get_household_snapshot(p_household_id, p_year, p_month)  -> {snapshot: {...}, items: [...]}
--      The household is a parameter because the Go routes carry it (there is no period id to derive it from). The
--      internal helpers fz_snapshot_assert_open / fz_household_snapshot_json are not executable by any API role.
--
-- GO SEMANTICS (ported exactly)
--   * Sync: the caller must be an ACTIVE member; the period with the same natural key (household_id, year, month) must
--     not be settled or locked (no period at all = allowed); then the UNCHANGED legacy function
--     sync_household_snapshot runs: upsert of the snapshot, insert of the items that are not copied yet (income and
--     expense only; household transactions plus incomes of either member; category = budget category when there is
--     one), totals recomputed over the non-excluded items. Existing items are never updated (edits and exclusions
--     survive), items deleted by hand are copied again (their transaction still exists). Sync does not create a
--     period and never changes a status. Returns the snapshot id (Go: {"id": ...}).
--   * Clear: active member; period not settled / locked; the snapshot must exist; its items are deleted, its totals are
--     zeroed and its status goes back to 'open'.
--   * Get: active member; {snapshot, items} with the items newest first. Reading is never guarded by the period.
--   * The guard is the PERIOD status found by the natural key, never the snapshot's own status (Go parity).
--
-- THE TIME ZONE QUIRK (kept on purpose): the legacy function builds its month window with make_timestamptz(year,
-- month, 1, 0, 0, 0) in the SESSION time zone and ends it one second before the next month. In production the session
-- zone is UTC, so the window is the UTC month, NOT America/Bogota (periods and transactions use Bogota months: a
-- transaction at 2026-05-31 20:00 Bogota is in the May period but in the JUNE snapshot window). The wrapper pins
-- TimeZone = 'UTC' (function-level SET, like 042) so the RPC never depends on the caller's session and the app keeps
-- exactly the previous behavior. Fixing it needs a product decision (and a new function); see the runbook.
--
-- LOCKING (no deadlocks with fz_toggle_settlement of 049): every RPC takes the locks in the order household row FOR
-- SHARE -> period row FOR SHARE -> snapshot / item rows. The settlement toggle takes household FOR SHARE -> period FOR
-- UPDATE and never locks snapshot rows, so a sync waits for a running settle (and then sees the period settled and
-- raises FZ423) and a settle waits for a running sync (and then reads the synced numbers). When no period existed at
-- the start, sync re-checks after writing, so a period created and settled in between aborts the sync.
--
-- INTENTIONAL DELTAS vs Go (secure behavior where Go had no check; listed in docs/migration-runbook.md)
--   1. Year 1900..2200 and month 1..12 are validated (FZ400); Go sent anything to SQL (500 on month 13) and only
--      rejected zeros on get / clear.
--   2. Clear of a month without a snapshot raises FZ404 (Go: 500 "sql: no rows").
--   3. Concurrency: household FOR SHARE + period FOR SHARE locks (Go checked the status, then wrote, without locks).
--   4. Uniform denial: non-member, other household, pending, closed, removed and nonexistent household answer the same
--      FZ403 (Go: 403 for the first ones too, but a nonexistent household reached the same path).
--   5. Error vocabulary: stable FZ codes with Spanish messages instead of Go's plain-text bodies.
--   6. Get of a month without a snapshot raises FZ404 (Go: 404 for ANY error, including 500s); the Dart repository
--      maps it to NotFoundFailure as before.
--   7. Items are returned with ISO timestamps in UTC; ties on the date are ordered by creation and id (deterministic).
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_household_snapshots,
-- finanzapp_household_items and fz_* functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_household_snapshots_select on public.finanzapp_household_snapshots;
create policy fz_household_snapshots_select on public.finanzapp_household_snapshots
  for select to authenticated
  using (public.fz_is_active_member(household_id));

drop policy if exists fz_household_items_select on public.finanzapp_household_items;
create policy fz_household_items_select on public.finanzapp_household_items
  for select to authenticated
  using (exists (
    select 1 from public.finanzapp_household_snapshots s
     where s.id = finanzapp_household_items.snapshot_id and public.fz_is_active_member(s.household_id)
  ));

grant select (id, household_id, year, month, status, total_income_a, total_income_b, total_expenses, balance,
              created_at, updated_at)
  on public.finanzapp_household_snapshots to authenticated;
grant select (id, snapshot_id, original_transaction_id, user_id, amount, type, description, category, date,
              is_excluded, created_at)
  on public.finanzapp_household_items to authenticated;

-- 2. Internal helpers -----------------------------------------------------------------------------------------
-- Go snapshotPeriodStatus + isPeriodClosed: locks the period with the snapshot's natural key FOR SHARE (when there is
-- one) and raises FZ423 if it is settled or locked. No period = nothing to settle = allowed. Internal: no caller
-- check, EXECUTE revoked from every API role below.
create or replace function public.fz_snapshot_assert_open(p_household_id uuid, p_year integer, p_month integer)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_status text;
begin
  select p.status into v_status
    from public.finanzapp_periods p
   where p.household_id = p_household_id and p.year = p_year and p.month = p_month
     for share;
  if v_status in ('settled', 'locked') then
    raise exception using errcode = 'FZ423', message = 'El periodo está liquidado y no admite cambios';
  end if;
end
$$;

-- Go domain.HouseholdSnapshot JSON from a snapshot row (timestamps ISO in UTC).
create or replace function public.fz_household_snapshot_json(s public.finanzapp_household_snapshots)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', s.id,
    'household_id', s.household_id,
    'year', s.year,
    'month', s.month,
    'status', s.status,
    'total_income_a', s.total_income_a,
    'total_income_b', s.total_income_b,
    'total_expenses', s.total_expenses,
    'balance', s.balance,
    'created_at', to_char(s.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'updated_at', to_char(s.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
$$;

-- 3. RPCs -----------------------------------------------------------------------------------------------------
-- Sync: the unchanged legacy function behind membership and the period guard, in one transaction.
create or replace function public.fz_sync_household_snapshot(p_household_id uuid, p_year integer, p_month integer)
returns uuid
language plpgsql
security definer
set search_path = ''
set timezone = 'UTC'
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_year is null or p_year < 1900 or p_year > 2200 then
    raise exception using errcode = 'FZ400', message = 'El año debe estar entre 1900 y 2200';
  end if;
  if p_month is null or p_month < 1 or p_month > 12 then
    raise exception using errcode = 'FZ400', message = 'El mes debe estar entre 1 y 12';
  end if;

  -- Active membership with a share lock on the household, so a concurrent remove / close serializes with this call.
  perform 1 from public.finanzapp_households h
   where h.id = p_household_id and h.status = 'active' and (h.user_a_id = v_uid or h.user_b_id = v_uid)
     for share;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  perform public.fz_snapshot_assert_open(p_household_id, p_year, p_month);

  v_id := public.sync_household_snapshot(p_household_id, p_year, p_month);

  -- A period that appeared (and was settled) while this call was running aborts it.
  perform public.fz_snapshot_assert_open(p_household_id, p_year, p_month);
  return v_id;
end
$$;

-- Clear: delete the items, zero the totals, status back to open. The snapshot must exist.
create or replace function public.fz_clear_household_snapshot(p_household_id uuid, p_year integer, p_month integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_snapshot uuid;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_year is null or p_year < 1900 or p_year > 2200 then
    raise exception using errcode = 'FZ400', message = 'El año debe estar entre 1900 y 2200';
  end if;
  if p_month is null or p_month < 1 or p_month > 12 then
    raise exception using errcode = 'FZ400', message = 'El mes debe estar entre 1 y 12';
  end if;

  perform 1 from public.finanzapp_households h
   where h.id = p_household_id and h.status = 'active' and (h.user_a_id = v_uid or h.user_b_id = v_uid)
     for share;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  perform public.fz_snapshot_assert_open(p_household_id, p_year, p_month);

  select s.id into v_snapshot from public.finanzapp_household_snapshots s
   where s.household_id = p_household_id and s.year = p_year and s.month = p_month
     for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'No hay snapshot para este mes';
  end if;

  delete from public.finanzapp_household_items where snapshot_id = v_snapshot;
  update public.finanzapp_household_snapshots
     set status = 'open', total_income_a = 0, total_income_b = 0, total_expenses = 0, balance = 0, updated_at = now()
   where id = v_snapshot;
end
$$;

-- Get: {snapshot, items} (items newest first). Read only (STABLE): no lock, never guarded by the period.
create or replace function public.fz_get_household_snapshot(p_household_id uuid, p_year integer, p_month integer)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_snapshot public.finanzapp_household_snapshots%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_year is null or p_year < 1900 or p_year > 2200 then
    raise exception using errcode = 'FZ400', message = 'El año debe estar entre 1900 y 2200';
  end if;
  if p_month is null or p_month < 1 or p_month > 12 then
    raise exception using errcode = 'FZ400', message = 'El mes debe estar entre 1 y 12';
  end if;

  if not exists (select 1 from public.finanzapp_households h
                  where h.id = p_household_id and h.status = 'active' and (h.user_a_id = v_uid or h.user_b_id = v_uid)) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  select * into v_snapshot from public.finanzapp_household_snapshots s
   where s.household_id = p_household_id and s.year = p_year and s.month = p_month;
  if not found then
    raise exception using errcode = 'FZ404', message = 'No hay snapshot para este mes';
  end if;

  return jsonb_build_object(
    'snapshot', public.fz_household_snapshot_json(v_snapshot),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', i.id,
               'snapshot_id', i.snapshot_id,
               'original_transaction_id', i.original_transaction_id,
               'user_id', i.user_id,
               'amount', i.amount,
               'type', i.type,
               'description', i.description,
               'category', i.category,
               'date', to_char(i.date at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
               'is_excluded', i.is_excluded,
               'created_at', to_char(i.created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))
             order by i.date desc, i.created_at desc, i.id desc)
        from public.finanzapp_household_items i where i.snapshot_id = v_snapshot.id
    ), '[]'::jsonb));
end
$$;

revoke all on function public.fz_snapshot_assert_open(uuid, integer, integer) from public, anon, authenticated;
revoke all on function public.fz_household_snapshot_json(public.finanzapp_household_snapshots) from public, anon, authenticated;
revoke all on function public.fz_sync_household_snapshot(uuid, integer, integer) from public, anon;
revoke all on function public.fz_clear_household_snapshot(uuid, integer, integer) from public, anon;
revoke all on function public.fz_get_household_snapshot(uuid, integer, integer) from public, anon;
grant execute on function public.fz_sync_household_snapshot(uuid, integer, integer) to authenticated;
grant execute on function public.fz_clear_household_snapshot(uuid, integer, integer) to authenticated;
grant execute on function public.fz_get_household_snapshot(uuid, integer, integer) to authenticated;
