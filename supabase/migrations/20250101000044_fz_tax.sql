-- FinanzApp tax: policies, column grants and RPCs (C7.a part 2; spec RLS-2, RLS-5, RPC-11, RPC-12; design D4/D5/D6).
-- Ports the database half of finanzapp-backend tax_service.go + tax_handler.go. Requires 027 (RLS enabled, no grants)
-- and 043 (calculate_tax_status pinned so it can run under the empty search_path of a DEFINER function).
--
--   1. finanzapp_user_tax_settings: SELECT policy (own rows) + COLUMN-level SELECT grants. NO client writes.
--      finanzapp_tax_thresholds: SELECT policy for authenticated (shared reference data) + COLUMN-level SELECT grants.
--      Nobody writes thresholds through the API.
--   2. RPCs (SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only):
--        fz_tax_aggregates(p_year)           one atomic snapshot: calculate_tax_status(auth.uid(), year) + movements +
--                                            the threshold row (Go fallback when the year is not seeded) + custom UVT
--        fz_set_user_uvt(p_year, p_uvt_value) upsert of the caller's custom UVT for a year, validated
--
-- WHERE THE COMPUTATION LIVES (design D4 rule, decided in C7.a after reading tax_service.go fully)
--   SQL (needs the caller's rows, atomicity, authorization): the legacy aggregates, the "movements" sums (they read
--   transactions, Go ran them as three extra queries), the threshold lookup with its hard-coded fallback and the custom
--   UVT lookup, all inside ONE statement-consistent call keyed by auth.uid().
--   Dart (pure presentation math over those numbers, unit-testable with flutter test): limit = uvt x threshold_uvt,
--   percentage, is_exceeded (value >= limit), should_declare, the five category names and the custom-UVT
--   recalculation. There is therefore no fz_get_tax_status: the status DTO is assembled client-side from the snapshot.
--
-- DECISIONS
--   * movements keeps Go's window: [Jan 1 00:00 Bogota, next Jan 1 00:00 Bogota) (Go: BETWEEN start AND end - 1us) and
--     its filters: internal transfers excluded, exclude_from_balance NOT excluded, transfers counted twice. The legacy
--     calculate_tax_status ends at Dec 31 23:59:59 Bogota, so a row in the last fractional second of the year is
--     outside its aggregates but inside movements (existing Go behaviour, kept; body untouched).
--   * gross_assets is a point-in-time sum over ALL the caller's accounts, soft-deleted ones included (legacy function).
--   * The year must be in 1900..2200 (Go accepted any int and failed with a 500 for years make_timestamptz rejects).
--   * A custom UVT is stored as numeric(12,2); a value that rounds to 0.00, NaN, null, <= 0 or beyond the column range
--     is FZ400 (Go only rejected <= 0 and answered 500 on overflow). A caller without a finanzapp_users row gets FZ404
--     on set (Go JIT-inserted the user in its middleware; here fz_ensure_current_user runs on sign-in).
--   * The owner is always auth.uid(): there is no user parameter, so a spoofed user_id cannot exist.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches the two tax tables and fz_*
-- functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_user_tax_settings_select_own on public.finanzapp_user_tax_settings;
create policy fz_user_tax_settings_select_own on public.finanzapp_user_tax_settings
  for select to authenticated
  using (user_id = (select auth.uid()));

grant select (id, user_id, year, uvt_value, created_at, updated_at)
  on public.finanzapp_user_tax_settings to authenticated;

drop policy if exists fz_tax_thresholds_select on public.finanzapp_tax_thresholds;
create policy fz_tax_thresholds_select on public.finanzapp_tax_thresholds
  for select to authenticated
  using (true);

grant select (year, uvt_value, gross_income_uvt, gross_assets_uvt, cc_consumption_uvt, total_purchases_uvt,
              total_transfers_uvt, created_at)
  on public.finanzapp_tax_thresholds to authenticated;

-- 2. RPCs -----------------------------------------------------------------------------------------------------
-- One consistent snapshot of everything the Dart status evaluation needs. Numbers are returned as JSON numbers.
create or replace function public.fz_tax_aggregates(p_year integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_start timestamptz;
  v_end timestamptz;
  v_agg record;
  v_thr public.finanzapp_tax_thresholds%rowtype;
  v_thresholds jsonb;
  v_income numeric;
  v_expense numeric;
  v_transfer numeric;
  v_custom numeric;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_year is null or p_year < 1900 or p_year > 2200 then
    raise exception using errcode = 'FZ400', message = 'El año debe estar entre 1900 y 2200';
  end if;

  -- Legacy aggregates (also the Bogota fiscal-year window of migration 023).
  select * into v_agg from public.calculate_tax_status(v_uid, p_year);

  -- Movements: Go window [start, next start) in America/Bogota.
  v_start := make_timestamptz(p_year, 1, 1, 0, 0, 0, 'America/Bogota');
  v_end := make_timestamptz(p_year + 1, 1, 1, 0, 0, 0, 'America/Bogota');
  select coalesce(sum(t.amount) filter (where t.type = 'income'), 0),
         coalesce(sum(t.amount) filter (where t.type = 'expense'), 0),
         coalesce(sum(t.amount) filter (where t.type = 'transfer'), 0)
    into v_income, v_expense, v_transfer
    from public.finanzapp_transactions t
    join public.finanzapp_accounts a on a.id = t.account_id
   where a.user_id = v_uid
     and t.date >= v_start and t.date < v_end
     and coalesce(t.is_internal_transfer, false) = false;

  -- Thresholds: the seeded row, or the Go hard-coded fallback (2025 estimate) when the year is not seeded.
  select * into v_thr from public.finanzapp_tax_thresholds where year = p_year;
  if found then
    v_thresholds := jsonb_build_object(
      'uvt_value', v_thr.uvt_value,
      'gross_income_uvt', v_thr.gross_income_uvt,
      'gross_assets_uvt', v_thr.gross_assets_uvt,
      'cc_consumption_uvt', v_thr.cc_consumption_uvt,
      'total_purchases_uvt', v_thr.total_purchases_uvt,
      'total_transfers_uvt', v_thr.total_transfers_uvt);
  else
    v_thresholds := jsonb_build_object(
      'uvt_value', 49799,
      'gross_income_uvt', 1400,
      'gross_assets_uvt', 4500,
      'cc_consumption_uvt', 1400,
      'total_purchases_uvt', 1400,
      'total_transfers_uvt', 1400);
  end if;

  select s.uvt_value into v_custom
    from public.finanzapp_user_tax_settings s
   where s.user_id = v_uid and s.year = p_year;

  return jsonb_build_object(
    'year', p_year,
    'gross_income', v_agg.gross_income,
    'gross_assets', v_agg.gross_assets,
    'cc_consumption', v_agg.cc_consumption,
    'total_purchases', v_agg.total_purchases,
    'total_consignments', v_agg.total_consignments,
    'movements', v_income + v_expense + v_transfer * 2,
    'thresholds', v_thresholds,
    'custom_uvt_value', v_custom);
end
$$;

-- Upserts the caller's custom UVT for a year. Returns {year, uvt_value} as stored.
create or replace function public.fz_set_user_uvt(p_year integer, p_uvt_value numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_value numeric;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_year is null or p_year < 1900 or p_year > 2200 then
    raise exception using errcode = 'FZ400', message = 'El año debe estar entre 1900 y 2200';
  end if;
  if p_uvt_value is null or p_uvt_value = 'NaN'::numeric or p_uvt_value <= 0 then
    raise exception using errcode = 'FZ400', message = 'El valor de la UVT debe ser positivo';
  end if;
  v_value := round(p_uvt_value, 2);
  if v_value <= 0 then
    raise exception using errcode = 'FZ400', message = 'El valor de la UVT debe ser positivo';
  end if;
  if v_value >= 10000000000 then
    raise exception using errcode = 'FZ400', message = 'El valor de la UVT excede el máximo permitido';
  end if;
  if not exists (select 1 from public.finanzapp_users u where u.id = v_uid) then
    raise exception using errcode = 'FZ404', message = 'Tu perfil aún no está disponible. Intenta de nuevo';
  end if;

  insert into public.finanzapp_user_tax_settings (user_id, year, uvt_value, created_at, updated_at)
  values (v_uid, p_year, v_value, now(), now())
  on conflict (user_id, year)
  do update set uvt_value = excluded.uvt_value, updated_at = now();

  return jsonb_build_object('year', p_year, 'uvt_value', v_value);
end
$$;

revoke all on function public.fz_tax_aggregates(integer) from public, anon;
revoke all on function public.fz_set_user_uvt(integer, numeric) from public, anon;
grant execute on function public.fz_tax_aggregates(integer) to authenticated;
grant execute on function public.fz_set_user_uvt(integer, numeric) to authenticated;
