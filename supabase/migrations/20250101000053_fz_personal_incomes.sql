-- Named personal incomes that stay outside the household (businesses, side
-- jobs, personal deals). The personal plan is "disponible para presupuesto
-- personal" plus the sum of these rows. The household split does not see them.
--
--   1. finanzapp_personal_incomes: RLS, no table privileges for anon/authenticated,
--      column-level SELECT for the owner. No INSERT/UPDATE/DELETE: writes are RPC.
--   2. fz_list_personal_incomes() and fz_replace_personal_incomes(jsonb)
--      SECURITY DEFINER, search_path = '', caller only from auth.uid().
--      replace deletes the caller's rows and inserts the given list, in order,
--      in one transaction (an invalid item rolls the delete back).
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants).
-- The down file is in supabase/rollback/.

set lock_timeout = '5s';

create table if not exists public.finanzapp_personal_incomes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.finanzapp_users (id) on delete cascade,
  name text not null,
  amount numeric(15, 2) not null,
  display_order integer not null default 0,
  created_at timestamptz not null default now(),
  constraint finanzapp_personal_incomes_name_len check (char_length(btrim(name)) between 1 and 80),
  constraint finanzapp_personal_incomes_amount_nonneg check (amount >= 0)
);

create index if not exists finanzapp_personal_incomes_user_idx
  on public.finanzapp_personal_incomes (user_id, display_order);

alter table public.finanzapp_personal_incomes enable row level security;

revoke all on table public.finanzapp_personal_incomes from anon, authenticated;

drop policy if exists fz_personal_incomes_select on public.finanzapp_personal_incomes;
create policy fz_personal_incomes_select on public.finanzapp_personal_incomes
  for select to authenticated
  using (user_id = (select auth.uid()));

grant select (id, user_id, name, amount, display_order, created_at)
  on public.finanzapp_personal_incomes to authenticated;

create or replace function public.fz_list_personal_incomes()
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

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', i.id,
           'name', i.name,
           'amount', i.amount,
           'display_order', i.display_order
         ) order by i.display_order, i.id), '[]'::jsonb)
    into v_result
    from public.finanzapp_personal_incomes i
   where i.user_id = v_uid;

  return v_result;
end
$$;

create or replace function public.fz_replace_personal_incomes(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_item jsonb;
  v_name text;
  v_amount numeric;
  v_order integer := 0;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'array' then
    raise exception using errcode = 'FZ400', message = 'Los ingresos tienen que ir en una lista';
  end if;
  if jsonb_array_length(p) > 30 then
    raise exception using errcode = 'FZ400', message = 'Puedes registrar hasta 30 ingresos';
  end if;

  perform 1 from public.finanzapp_users where id = v_uid for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Usuario no encontrado';
  end if;

  -- Validated before any write would be nicer, but a throw below rolls this
  -- delete back: the function is one transaction.
  delete from public.finanzapp_personal_incomes where user_id = v_uid;

  for v_item in select value from jsonb_array_elements(p)
  loop
    if v_item is null or jsonb_typeof(v_item) <> 'object' then
      raise exception using errcode = 'FZ400', message = 'Datos del ingreso inválidos';
    end if;
    begin
      v_name := btrim(coalesce(v_item ->> 'name', ''));
      v_amount := coalesce(nullif(v_item ->> 'amount', '')::numeric, 0);
    exception when others then
      raise exception using errcode = 'FZ400', message = 'Datos del ingreso inválidos';
    end;
    if v_name = '' or char_length(v_name) > 80 then
      raise exception using errcode = 'FZ400', message = 'Ponle un nombre a cada ingreso';
    end if;
    if v_amount = 'NaN'::numeric or v_amount < 0 then
      raise exception using errcode = 'FZ400', message = 'El valor del ingreso no puede ser negativo';
    end if;
    if v_amount >= 10000000000000 then
      raise exception using errcode = 'FZ400', message = 'El valor del ingreso es demasiado grande';
    end if;

    insert into public.finanzapp_personal_incomes (user_id, name, amount, display_order)
    values (v_uid, v_name, v_amount, v_order);
    v_order := v_order + 1;
  end loop;

  return public.fz_list_personal_incomes();
end
$$;

revoke all on function public.fz_list_personal_incomes() from public, anon;
grant execute on function public.fz_list_personal_incomes() to authenticated;
revoke all on function public.fz_replace_personal_incomes(jsonb) from public, anon;
grant execute on function public.fz_replace_personal_incomes(jsonb) to authenticated;
