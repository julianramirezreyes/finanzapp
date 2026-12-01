-- A product can be bought in dollars. The typed dollars and the TRM of that
-- day are stored. cost stays in pesos, so the inventory and the profit do
-- not move when the dollar changes later.
--
-- Idempotent. The down file is in supabase/rollback/.

set lock_timeout = '5s';

alter table public.finanzapp_trade_items
  add column if not exists currency text not null default 'COP';

alter table public.finanzapp_trade_items
  add column if not exists amount_usd numeric(15, 4);

alter table public.finanzapp_trade_items
  add column if not exists fx_rate numeric(15, 4);

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'finanzapp_trade_items_currency'
  ) then
    alter table public.finanzapp_trade_items
      add constraint finanzapp_trade_items_currency
      check (currency in ('COP', 'USD'));
  end if;
  if not exists (
    select 1 from pg_constraint where conname = 'finanzapp_trade_items_money'
  ) then
    alter table public.finanzapp_trade_items
      add constraint finanzapp_trade_items_money
      check (
        (currency = 'COP' and amount_usd is null and fx_rate is null)
        or (
          currency = 'USD'
          and amount_usd is not null
          and amount_usd >= 0
          and fx_rate is not null
          and fx_rate > 0
        )
      );
  end if;
end $$;

grant select (currency, amount_usd, fx_rate)
  on public.finanzapp_trade_items to authenticated;

create or replace function public.fz_trade_money(p jsonb, p_cost numeric)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_currency text;
  v_usd numeric;
  v_rate numeric;
begin
  v_currency := upper(btrim(coalesce(p ->> 'currency', 'COP')));
  if v_currency = '' then
    v_currency := 'COP';
  end if;
  if v_currency not in ('COP', 'USD') then
    raise exception using errcode = 'FZ400', message = 'La moneda tiene que ser pesos o dólares';
  end if;
  if v_currency = 'COP' then
    return jsonb_build_object(
      'currency', 'COP',
      'cost', p_cost,
      'amount_usd', null,
      'fx_rate', null
    );
  end if;

  begin
    v_usd := nullif(p ->> 'amount_usd', '')::numeric;
    v_rate := nullif(p ->> 'fx_rate', '')::numeric;
  exception when others then
    raise exception using errcode = 'FZ400', message = 'El dólar o la TRM no son válidos';
  end;
  if v_usd is null or v_usd = 'NaN'::numeric or v_usd < 0 or v_usd >= 10000000000000
     or v_rate is null or v_rate = 'NaN'::numeric or v_rate <= 0 or v_rate >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'Pon la TRM y el valor en dólares';
  end if;

  return jsonb_build_object(
    'currency', 'USD',
    'cost', round(v_usd * v_rate, 2),
    'amount_usd', v_usd,
    'fx_rate', v_rate
  );
end
$$;

create or replace function public.fz_trade_item_to_json(i public.finanzapp_trade_items)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', i.id,
    'name', i.name,
    'cost', i.cost,
    'purchased_on', i.purchased_on,
    'sold_on', i.sold_on,
    'sale_price', i.sale_price,
    'description', i.description,
    'currency', i.currency,
    'amount_usd', i.amount_usd,
    'fx_rate', i.fx_rate,
    'investments', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', v.id,
          'note', v.note,
          'amount', v.amount,
          'invested_on', v.invested_on
        )
        order by v.invested_on, v.created_at
      )
      from public.finanzapp_trade_investments v
      where v.trade_item_id = i.id
    ), '[]'::jsonb)
  )
$$;

create or replace function public.fz_create_trade_purchase(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_in jsonb;
  v_money jsonb;
  v_row public.finanzapp_trade_items%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  perform 1 from public.finanzapp_users where id = v_uid for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Usuario no encontrado';
  end if;

  v_in := public.fz_trade_read_item(p, false);
  v_money := public.fz_trade_money(p, (v_in ->> 'cost')::numeric);
  insert into public.finanzapp_trade_items (
    user_id, name, cost, purchased_on, currency, amount_usd, fx_rate
  )
  values (
    v_uid,
    v_in ->> 'name',
    (v_money ->> 'cost')::numeric,
    (v_in ->> 'purchased_on')::date,
    v_money ->> 'currency',
    nullif(v_money ->> 'amount_usd', '')::numeric,
    nullif(v_money ->> 'fx_rate', '')::numeric
  )
  returning * into v_row;

  return public.fz_trade_item_to_json(v_row);
end
$$;

create or replace function public.fz_create_trade_sale(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_in jsonb;
  v_money jsonb;
  v_row public.finanzapp_trade_items%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  perform 1 from public.finanzapp_users where id = v_uid for update;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Usuario no encontrado';
  end if;

  v_in := public.fz_trade_read_item(p, true);
  v_money := public.fz_trade_money(p, (v_in ->> 'cost')::numeric);
  insert into public.finanzapp_trade_items (
    user_id, name, cost, purchased_on, sold_on, sale_price, currency, amount_usd, fx_rate
  )
  values (
    v_uid,
    v_in ->> 'name',
    (v_money ->> 'cost')::numeric,
    (v_in ->> 'sold_on')::date,
    (v_in ->> 'sold_on')::date,
    (v_in ->> 'sale_price')::numeric,
    v_money ->> 'currency',
    nullif(v_money ->> 'amount_usd', '')::numeric,
    nullif(v_money ->> 'fx_rate', '')::numeric
  )
  returning * into v_row;

  return public.fz_trade_item_to_json(v_row);
end
$$;

create or replace function public.fz_update_trade_item(p_id uuid, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_trade_items%rowtype;
  v_name text;
  v_cost numeric;
  v_purchased date;
  v_description text;
  v_sold date;
  v_price numeric;
  v_money jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos del producto inválidos';
  end if;
  begin
    v_name := btrim(coalesce(p ->> 'name', ''));
    v_cost := nullif(p ->> 'cost', '')::numeric;
    v_purchased := nullif(p ->> 'purchased_on', '')::date;
    v_description := btrim(coalesce(p ->> 'description', ''));
    v_sold := nullif(p ->> 'sold_on', '')::date;
    v_price := nullif(p ->> 'sale_price', '')::numeric;
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos del producto inválidos';
  end;

  v_money := public.fz_trade_money(p, v_cost);
  v_cost := (v_money ->> 'cost')::numeric;

  if v_name = '' or char_length(v_name) > 80 then
    raise exception using errcode = 'FZ400', message = 'Ponle un nombre al producto';
  end if;
  if char_length(v_description) > 2000 then
    raise exception using errcode = 'FZ400', message = 'La descripción es muy larga';
  end if;
  if v_cost is null or v_cost = 'NaN'::numeric or v_cost < 0 or v_cost >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'El costo tiene que ser cero o mayor';
  end if;
  if v_purchased is null then
    raise exception using errcode = 'FZ400', message = 'Elige la fecha de compra';
  end if;

  select * into v_row from public.finanzapp_trade_items where id = p_id for update;
  if not found or v_row.user_id <> v_uid then
    raise exception using errcode = 'FZ404', message = 'Producto no encontrado';
  end if;

  if v_row.sold_on is not null then
    if v_sold is null then
      raise exception using errcode = 'FZ400', message = 'Elige la fecha de venta';
    end if;
    if v_price is null or v_price = 'NaN'::numeric or v_price < 0 or v_price >= 10000000000000 then
      raise exception using errcode = 'FZ400', message = 'El precio de venta tiene que ser cero o mayor';
    end if;
  end if;

  update public.finanzapp_trade_items
     set name = v_name,
         cost = v_cost,
         purchased_on = v_purchased,
         description = v_description,
         currency = v_money ->> 'currency',
         amount_usd = nullif(v_money ->> 'amount_usd', '')::numeric,
         fx_rate = nullif(v_money ->> 'fx_rate', '')::numeric,
         sold_on = case when v_row.sold_on is null then null else v_sold end,
         sale_price = case when v_row.sold_on is null then null else v_price end
   where id = p_id
  returning * into v_row;

  return public.fz_trade_item_to_json(v_row);
end
$$;

revoke all on function public.fz_trade_money(jsonb, numeric) from public, anon, authenticated;
revoke all on function public.fz_trade_item_to_json(public.finanzapp_trade_items) from public, anon, authenticated;

revoke all on function public.fz_create_trade_purchase(jsonb) from public, anon;
grant execute on function public.fz_create_trade_purchase(jsonb) to authenticated;
revoke all on function public.fz_create_trade_sale(jsonb) from public, anon;
grant execute on function public.fz_create_trade_sale(jsonb) to authenticated;
revoke all on function public.fz_update_trade_item(uuid, jsonb) from public, anon;
grant execute on function public.fz_update_trade_item(uuid, jsonb) to authenticated;
