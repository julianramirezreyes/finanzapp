-- Reverts 20250101000056_fz_trade_usd. Manual use only, after a backup.
-- Restores the product JSON and the writers so they no longer read the
-- dollar columns, then drops those columns.

set lock_timeout = '5s';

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
  insert into public.finanzapp_trade_items (user_id, name, cost, purchased_on)
  values (v_uid, v_in ->> 'name', (v_in ->> 'cost')::numeric, (v_in ->> 'purchased_on')::date)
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
  insert into public.finanzapp_trade_items (user_id, name, cost, purchased_on, sold_on, sale_price)
  values (
    v_uid,
    v_in ->> 'name',
    (v_in ->> 'cost')::numeric,
    (v_in ->> 'sold_on')::date,
    (v_in ->> 'sold_on')::date,
    (v_in ->> 'sale_price')::numeric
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
         sold_on = case when v_row.sold_on is null then null else v_sold end,
         sale_price = case when v_row.sold_on is null then null else v_price end
   where id = p_id
  returning * into v_row;

  return public.fz_trade_item_to_json(v_row);
end
$$;

drop function if exists public.fz_trade_money(jsonb, numeric);

alter table public.finanzapp_trade_items
  drop constraint if exists finanzapp_trade_items_money;

alter table public.finanzapp_trade_items
  drop constraint if exists finanzapp_trade_items_currency;

alter table public.finanzapp_trade_items
  drop column if exists fx_rate;

alter table public.finanzapp_trade_items
  drop column if exists amount_usd;

alter table public.finanzapp_trade_items
  drop column if exists currency;
