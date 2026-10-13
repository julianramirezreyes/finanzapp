-- FinanzApp budget waterfall configuration: RLS policy, column grants and RPCs (C4.a part 3; spec RPC-4, RLS-2, RLS-3,
-- RLS-5, SDA-6; design D5/D6). Ports finanzapp-backend budget_config_service.go and budget_config_handler.go.
-- Requires 029 (fz_is_active_member).
--
--   1. finanzapp_budget_configs: SELECT policy (own personal config, or a household config as an ACTIVE member) and
--      COLUMN-level SELECT grants. No INSERT, UPDATE or DELETE privilege: every write is an RPC.
--   2. fz_get_budget_config(p_type, p_household_id) -> jsonb or NULL when no config exists yet
--   3. fz_upsert_budget_config(p jsonb) -> jsonb (the saved row, Go domain.BudgetConfig keys)
--      Both SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only.
--
-- WATERFALL VALIDATION (decided by reading the Go source, not clamped): Go validates ONLY that
-- pct_expense + pct_savings + pct_investment == 100 and REJECTS otherwise (errors.New("percentages must sum to 100")).
-- It does not check individual percentages (a set like -10/60/50 is accepted) and does not validate or clamp
-- custom_split_a/b at save time: they are stored as sent and the settlement clamps custom_split_a to 0..1 later
-- (spec RPC-1). The RPC keeps exactly that, with FZ400 instead of Go's 500, plus FZ400 for values the column types
-- cannot hold (numeric(5,4) splits at |x| >= 10, numeric(15,2) incomes at |x| >= 1e13, a fractional or
-- out-of-range percentage) and for a missing/unknown split_method (Go: empty string fails the CHECK constraint).
-- Spec RPC-4 allows either rejecting or clamping "exactly as Go does"; Go neither rejects nor clamps a custom split
-- on save, so neither does the RPC (stricter save-time validation of custom_split_a to 0..1 is a product decision
-- left to the user; see the runbook).
--
-- Semantics (Go parity unless noted):
--   * get: type 'household' needs household_id (FZ400) and, DELTA, ACTIVE membership (FZ403); any other type is the
--     caller's personal config. No row -> NULL (Go: 404, which the Http repository turned into an empty config).
--   * upsert: a user_id in the payload that is not the caller is FZ403 (Go 403); the owner is always the caller.
--     household_id absent -> personal config (user_id = caller); present -> household config (user_id stays NULL,
--     DELTA: Go kept a payload user_id on household rows) and the caller must be an ACTIVE member (DELTA: Go had no
--     membership check). The percentage sum is checked BEFORE membership, like Go. A client-sent id is ignored.
--     One INSERT ... ON CONFLICT per scope (unique_user_config / unique_household_config) makes first-save races safe,
--     replacing Go's racy SELECT-then-INSERT. Omitted numeric fields are stored as zero (Go zero values).
--
-- AUTHORIZATION DELTAS vs Go (need user acceptance before the production apply): reading and writing a household's
-- config requires ACTIVE membership; household rows never keep a user_id; the personal config lookup ignores a row
-- that also has a household_id.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_budget_configs
-- grants/policy and fz_* functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Policy and grants --------------------------------------------------------------------------------------
drop policy if exists fz_budget_configs_select on public.finanzapp_budget_configs;
create policy fz_budget_configs_select on public.finanzapp_budget_configs
  for select to authenticated
  using (
    (household_id is null and user_id = (select auth.uid()))
    or (household_id is not null and public.fz_is_active_member(household_id))
  );

grant select (id, household_id, user_id, income_a, income_b, personal_income, pct_expense, pct_savings, pct_investment,
              split_method, custom_split_a, custom_split_b, updated_at)
  on public.finanzapp_budget_configs to authenticated;

-- 2. Internal helper ----------------------------------------------------------------------------------------
-- Go json shape (domain.BudgetConfig). Not callable by clients; the DEFINER RPCs run as owner.
create or replace function public.fz_budget_config_to_json(c public.finanzapp_budget_configs)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', c.id,
    'household_id', c.household_id,
    'user_id', c.user_id,
    'income_a', coalesce(c.income_a, 0),
    'income_b', coalesce(c.income_b, 0),
    'personal_income', coalesce(c.personal_income, 0),
    'pct_expense', coalesce(c.pct_expense, 0),
    'pct_savings', coalesce(c.pct_savings, 0),
    'pct_investment', coalesce(c.pct_investment, 0),
    'split_method', c.split_method,
    'custom_split_a', coalesce(c.custom_split_a, 0),
    'custom_split_b', coalesce(c.custom_split_b, 0),
    'updated_at', c.updated_at
  )
$$;

-- 3. RPCs ---------------------------------------------------------------------------------------------------
create or replace function public.fz_get_budget_config(p_type text, p_household_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_budget_configs%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  if p_type = 'household' then
    if p_household_id is null then
      raise exception using errcode = 'FZ400', message = 'household_id es obligatorio para la configuración del hogar';
    end if;
    if not public.fz_is_active_member(p_household_id) then
      raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
    end if;
    select * into v_row from public.finanzapp_budget_configs where household_id = p_household_id;
  else
    select * into v_row from public.finanzapp_budget_configs where user_id = v_uid and household_id is null;
  end if;

  if not found then
    return null;
  end if;
  return public.fz_budget_config_to_json(v_row);
end
$$;

create or replace function public.fz_upsert_budget_config(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid;
  v_user uuid;
  v_income_a numeric;
  v_income_b numeric;
  v_personal numeric;
  v_pct_expense integer;
  v_pct_savings integer;
  v_pct_investment integer;
  v_method text;
  v_split_a numeric;
  v_split_b numeric;
  v_row public.finanzapp_budget_configs%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos de la configuración inválidos';
  end if;

  begin
    v_household := nullif(p ->> 'household_id', '')::uuid;
    v_user := nullif(p ->> 'user_id', '')::uuid;
    v_income_a := coalesce(nullif(p ->> 'income_a', '')::numeric, 0);
    v_income_b := coalesce(nullif(p ->> 'income_b', '')::numeric, 0);
    v_personal := coalesce(nullif(p ->> 'personal_income', '')::numeric, 0);
    v_pct_expense := coalesce(nullif(p ->> 'pct_expense', '')::integer, 0);
    v_pct_savings := coalesce(nullif(p ->> 'pct_savings', '')::integer, 0);
    v_pct_investment := coalesce(nullif(p ->> 'pct_investment', '')::integer, 0);
    v_method := p ->> 'split_method';
    v_split_a := coalesce(nullif(p ->> 'custom_split_a', '')::numeric, 0);
    v_split_b := coalesce(nullif(p ->> 'custom_split_b', '')::numeric, 0);
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos de la configuración inválidos';
  end;

  -- Go handler: a user_id that is not the caller is forbidden.
  if v_user is not null and v_user <> v_uid then
    raise exception using errcode = 'FZ403', message = 'No puedes modificar la configuración de otro usuario';
  end if;

  -- Waterfall: reject (never clamp) unless the three percentages sum to exactly 100 (Go service).
  if v_pct_expense::bigint + v_pct_savings + v_pct_investment <> 100 then
    raise exception using errcode = 'FZ400', message = 'Los porcentajes deben sumar 100';
  end if;

  if v_household is not null and not public.fz_is_active_member(v_household) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  if v_method is null or v_method not in ('equal', 'proportional', 'custom') then
    raise exception using errcode = 'FZ400', message = 'Método de división inválido';
  end if;
  if v_income_a = 'NaN'::numeric or v_income_b = 'NaN'::numeric or v_personal = 'NaN'::numeric
     or v_split_a = 'NaN'::numeric or v_split_b = 'NaN'::numeric
     or abs(v_income_a) >= 10000000000000 or abs(v_income_b) >= 10000000000000
     or abs(v_personal) >= 10000000000000 or abs(v_split_a) >= 10 or abs(v_split_b) >= 10 then
    raise exception using errcode = 'FZ400', message = 'Valores de la configuración fuera de rango';
  end if;

  if v_household is null then
    insert into public.finanzapp_budget_configs (
      household_id, user_id, income_a, income_b, personal_income, pct_expense, pct_savings, pct_investment,
      split_method, custom_split_a, custom_split_b, updated_at
    ) values (
      null, v_uid, v_income_a, v_income_b, v_personal, v_pct_expense, v_pct_savings, v_pct_investment,
      v_method, v_split_a, v_split_b, now()
    )
    on conflict on constraint unique_user_config do update set
      income_a = excluded.income_a, income_b = excluded.income_b, personal_income = excluded.personal_income,
      pct_expense = excluded.pct_expense, pct_savings = excluded.pct_savings, pct_investment = excluded.pct_investment,
      split_method = excluded.split_method, custom_split_a = excluded.custom_split_a,
      custom_split_b = excluded.custom_split_b, updated_at = excluded.updated_at
    returning * into v_row;
  else
    insert into public.finanzapp_budget_configs (
      household_id, user_id, income_a, income_b, personal_income, pct_expense, pct_savings, pct_investment,
      split_method, custom_split_a, custom_split_b, updated_at
    ) values (
      v_household, null, v_income_a, v_income_b, v_personal, v_pct_expense, v_pct_savings, v_pct_investment,
      v_method, v_split_a, v_split_b, now()
    )
    on conflict on constraint unique_household_config do update set
      income_a = excluded.income_a, income_b = excluded.income_b, personal_income = excluded.personal_income,
      pct_expense = excluded.pct_expense, pct_savings = excluded.pct_savings, pct_investment = excluded.pct_investment,
      split_method = excluded.split_method, custom_split_a = excluded.custom_split_a,
      custom_split_b = excluded.custom_split_b, updated_at = excluded.updated_at
    returning * into v_row;
  end if;

  return public.fz_budget_config_to_json(v_row);
end
$$;

-- 4. Privileges ---------------------------------------------------------------------------------------------
revoke all on function public.fz_budget_config_to_json(public.finanzapp_budget_configs) from public, anon, authenticated;
revoke all on function public.fz_get_budget_config(text, uuid) from public, anon;
grant execute on function public.fz_get_budget_config(text, uuid) to authenticated;
revoke all on function public.fz_upsert_budget_config(jsonb) from public, anon;
grant execute on function public.fz_upsert_budget_config(jsonb) to authenticated;
