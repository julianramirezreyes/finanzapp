-- Household waterfall gains a fourth share: pct_personal. It is the percentage of EACH
-- person's own income that stays for their personal budget. It is not household spend.
-- Existing 50/30/20 rows stay valid because the column defaults to 0 and an omitted
-- pct_personal still counts as 0, so expense + savings + investment + personal = 100.
--
-- Requires 038 (fz_upsert_budget_config, fz_budget_config_to_json). Idempotent.

set lock_timeout = '5s';

alter table public.finanzapp_budget_configs
  add column if not exists pct_personal integer not null default 0;

grant select (pct_personal) on public.finanzapp_budget_configs to authenticated;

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
    'pct_personal', coalesce(c.pct_personal, 0),
    'split_method', c.split_method,
    'custom_split_a', coalesce(c.custom_split_a, 0),
    'custom_split_b', coalesce(c.custom_split_b, 0),
    'updated_at', c.updated_at
  )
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
  v_pct_personal integer;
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
    v_pct_personal := coalesce(nullif(p ->> 'pct_personal', '')::integer, 0);
    v_method := p ->> 'split_method';
    v_split_a := coalesce(nullif(p ->> 'custom_split_a', '')::numeric, 0);
    v_split_b := coalesce(nullif(p ->> 'custom_split_b', '')::numeric, 0);
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos de la configuración inválidos';
  end;

  if v_user is not null and v_user <> v_uid then
    raise exception using errcode = 'FZ403', message = 'No puedes modificar la configuración de otro usuario';
  end if;

  -- Reject (never clamp) unless the four percentages sum to exactly 100.
  -- An omitted personal share is 0, so a previous 50/30/20 payload still passes.
  if v_pct_expense::bigint + v_pct_savings + v_pct_investment + v_pct_personal <> 100 then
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
      household_id, user_id, income_a, income_b, personal_income,
      pct_expense, pct_savings, pct_investment, pct_personal,
      split_method, custom_split_a, custom_split_b, updated_at
    ) values (
      null, v_uid, v_income_a, v_income_b, v_personal,
      v_pct_expense, v_pct_savings, v_pct_investment, v_pct_personal,
      v_method, v_split_a, v_split_b, now()
    )
    on conflict on constraint unique_user_config do update set
      income_a = excluded.income_a, income_b = excluded.income_b, personal_income = excluded.personal_income,
      pct_expense = excluded.pct_expense, pct_savings = excluded.pct_savings,
      pct_investment = excluded.pct_investment, pct_personal = excluded.pct_personal,
      split_method = excluded.split_method, custom_split_a = excluded.custom_split_a,
      custom_split_b = excluded.custom_split_b, updated_at = excluded.updated_at
    returning * into v_row;
  else
    insert into public.finanzapp_budget_configs (
      household_id, user_id, income_a, income_b, personal_income,
      pct_expense, pct_savings, pct_investment, pct_personal,
      split_method, custom_split_a, custom_split_b, updated_at
    ) values (
      v_household, null, v_income_a, v_income_b, v_personal,
      v_pct_expense, v_pct_savings, v_pct_investment, v_pct_personal,
      v_method, v_split_a, v_split_b, now()
    )
    on conflict on constraint unique_household_config do update set
      income_a = excluded.income_a, income_b = excluded.income_b, personal_income = excluded.personal_income,
      pct_expense = excluded.pct_expense, pct_savings = excluded.pct_savings,
      pct_investment = excluded.pct_investment, pct_personal = excluded.pct_personal,
      split_method = excluded.split_method, custom_split_a = excluded.custom_split_a,
      custom_split_b = excluded.custom_split_b, updated_at = excluded.updated_at
    returning * into v_row;
  end if;

  return public.fz_budget_config_to_json(v_row);
end
$$;

revoke all on function public.fz_budget_config_to_json(public.finanzapp_budget_configs) from public, anon, authenticated;
revoke all on function public.fz_upsert_budget_config(jsonb) from public, anon;
grant execute on function public.fz_upsert_budget_config(jsonb) to authenticated;
