-- FinanzApp household periods: policy, column grants and RPCs (C9.a slice 2; spec RLS-3, RPC-9, RPC-14, HH-1;
-- design D5/D6). Ports finanzapp-backend period_service.go + period_handler.go
-- (GET /households/{h}/periods, POST /households/{h}/periods).
-- Requires 027 (RLS enabled, no grants), 029 (fz_is_active_member) and 047 (household lifecycle).
--
--   1. finanzapp_periods: one SELECT policy (ACTIVE member of the period's household, via fz_is_active_member) and
--      COLUMN-level SELECT grants. NO client INSERT/UPDATE/DELETE. A pending invitee, a removed member and both
--      members of a closed household see nothing.
--   2. RPCs (SECURITY DEFINER, search_path = '', caller ONLY from auth.uid(), EXECUTE authenticated only):
--        fz_list_periods(p_household_id), fz_create_period(p_household_id, p_year, p_month)
--
-- GO PARITY (kept on purpose)
--   * List: every period of the household ordered year DESC, month DESC; an empty household answers [].
--   * Create: the period covers the calendar month: start_date = first day, end_date = last day (Go built the dates at
--     00:00 America/Bogota and stored them as date). The same row shape as the transaction path (fz_tx_period_for),
--     so a period created here and one created by the first household transaction of that month are the same row.
--   * Both require an ACTIVE membership of the household; pending, closed, removed and strangers get nothing.
--   * The JSON is Go's domain.Period; dates use the format Go's list endpoint produced for a date column
--     ('YYYY-MM-DDT00:00:00Z').
--
-- INTENTIONAL DELTAS vs Go (secure behavior where Go had no check; listed in docs/migration-runbook.md)
--   1. Create is an idempotent find-or-create: an existing (household, year, month) returns that row (any status,
--      untouched). Go answered HTTP 409 on the unique violation. Race-safe through INSERT ... ON CONFLICT DO NOTHING on
--      the existing UNIQUE (household_id, year, month) + re-select.
--   2. Validation: year 1900..2200 and month 1..12, else FZ400 (Go stored anything, e.g. month 0 or 13).
--   3. Error vocabulary: stable FZ codes with Spanish messages instead of Go's plain-text bodies (stranger and
--      nonexistent household are both FZ403, as in Go, where the membership query was false for both).
--   4. Concurrency: create locks the household row FOR SHARE so a concurrent remove / close (FOR UPDATE) serializes
--      with it; Go checked membership and wrote without a lock. List is STABLE and takes no lock (read only).
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_periods and fz_*
-- functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_periods_select on public.finanzapp_periods;
create policy fz_periods_select on public.finanzapp_periods
  for select to authenticated
  using (public.fz_is_active_member(household_id));

grant select (id, household_id, year, month, start_date, end_date, status, created_at)
  on public.finanzapp_periods to authenticated;

-- 2. RPCs -----------------------------------------------------------------------------------------------------
-- Go domain.Period JSON from a period row. Internal: no caller check, EXECUTE revoked from API roles below.
create or replace function public.fz_period_json(p public.finanzapp_periods)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p.id,
    'household_id', p.household_id,
    'year', p.year,
    'month', p.month,
    'start_date', to_char(p.start_date, 'YYYY-MM-DD"T00:00:00Z"'),
    'end_date', to_char(p.end_date, 'YYYY-MM-DD"T00:00:00Z"'),
    'status', p.status,
    'created_at', p.created_at)
$$;

-- Periods of the household, newest first. Active members only.
create or replace function public.fz_list_periods(p_household_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if not exists (
    select 1 from public.finanzapp_households h
     where h.id = p_household_id and h.status = 'active'
       and (h.user_a_id = v_uid or h.user_b_id = v_uid)
  ) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  return coalesce((
    select jsonb_agg(public.fz_period_json(p) order by p.year desc, p.month desc)
      from public.finanzapp_periods p
     where p.household_id = p_household_id
  ), '[]'::jsonb);
end
$$;

-- Finds or creates the period of (household, year, month) and returns it. Active members only.
create or replace function public.fz_create_period(p_household_id uuid, p_year integer, p_month integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_first date;
  v_row public.finanzapp_periods%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  -- Membership first (and a share lock on the household so remove / close serialize with this call), so a stranger
  -- learns nothing from the validation messages below.
  perform 1 from public.finanzapp_households h
   where h.id = p_household_id and h.status = 'active'
     and (h.user_a_id = v_uid or h.user_b_id = v_uid)
     for share;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  if p_year is null or p_year < 1900 or p_year > 2200 then
    raise exception using errcode = 'FZ400', message = 'El año debe estar entre 1900 y 2200';
  end if;
  if p_month is null or p_month < 1 or p_month > 12 then
    raise exception using errcode = 'FZ400', message = 'El mes debe estar entre 1 y 12';
  end if;

  v_first := make_date(p_year, p_month, 1);

  -- Race-safe: concurrent creators of the same month end up with one row (the loser's insert waits on the unique
  -- index, does nothing, and the re-select below sees the winner's committed row).
  insert into public.finanzapp_periods (household_id, year, month, start_date, end_date, status)
  values (p_household_id, p_year, p_month, v_first, (v_first + interval '1 month - 1 day')::date, 'open')
  on conflict (household_id, year, month) do nothing;

  select * into v_row from public.finanzapp_periods p
   where p.household_id = p_household_id and p.year = p_year and p.month = p_month;
  return public.fz_period_json(v_row);
end
$$;

revoke all on function public.fz_period_json(public.finanzapp_periods) from public, anon, authenticated;
revoke all on function public.fz_list_periods(uuid) from public, anon;
revoke all on function public.fz_create_period(uuid, integer, integer) from public, anon;
grant execute on function public.fz_list_periods(uuid) to authenticated;
grant execute on function public.fz_create_period(uuid, integer, integer) to authenticated;
