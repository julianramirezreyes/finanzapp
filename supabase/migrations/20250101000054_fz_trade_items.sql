-- Buy/sell ledger for the caller's own resale business. A row is a product:
-- bought (cost, purchased_on) and, once sold, sold_on + sale_price. Cost may
-- be 0 so a piece of a combo can be sold on its own. This ledger does not
-- touch accounts, transactions or the household.
--
--   1. finanzapp_trade_items: RLS, no table privileges for anon/authenticated,
--      column-level SELECT for the owner. Writes are RPC only.
--   2. fz_list_trade_items, fz_create_trade_purchase, fz_sell_trade_item,
--      fz_create_trade_sale, fz_delete_trade_item.
--      SECURITY DEFINER, search_path = '', caller only from auth.uid().
--
-- Idempotent. The down file is in supabase/rollback/.

set lock_timeout = '5s';

create table if not exists public.finanzapp_trade_items (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.finanzapp_users (id) on delete cascade,
  name text not null,
  cost numeric(15, 2) not null,
  purchased_on date not null,
  sold_on date,
  sale_price numeric(15, 2),
  created_at timestamptz not null default now(),
  constraint finanzapp_trade_items_name_len check (char_length(btrim(name)) between 1 and 80),
  constraint finanzapp_trade_items_cost_nonneg check (cost >= 0),
  constraint finanzapp_trade_items_sale_nonneg check (sale_price is null or sale_price >= 0),
  constraint finanzapp_trade_items_sale_pair check (
    (sold_on is null and sale_price is null) or (sold_on is not null and sale_price is not null)
  )
);

create index if not exists finanzapp_trade_items_user_idx
  on public.finanzapp_trade_items (user_id, purchased_on desc, created_at desc);

alter table public.finanzapp_trade_items enable row level security;

revoke all on table public.finanzapp_trade_items from anon, authenticated;

drop policy if exists fz_trade_items_select on public.finanzapp_trade_items;
create policy fz_trade_items_select on public.finanzapp_trade_items
  for select to authenticated
  using (user_id = (select auth.uid()));

grant select (id, user_id, name, cost, purchased_on, sold_on, sale_price, created_at)
  on public.finanzapp_trade_items to authenticated;

create or replace function public.fz_trade_item_to_json(i public.finanzapp_trade_items)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'id', i.id,
    'name', i.name,
    'cost', i.cost,
    'purchased_on', i.purchased_on,
    'sold_on', i.sold_on,
    'sale_price', i.sale_price
  )
$$;

create or replace function public.fz_trade_read_item(p jsonb, p_require_sale boolean)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_name text;
  v_cost numeric;
  v_purchased date;
  v_sold date;
  v_price numeric;
  v_purchased_text text;
  v_sold_text text;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos del producto inválidos';
  end if;
  begin
    v_name := btrim(coalesce(p ->> 'name', ''));
    v_cost := nullif(p ->> 'cost', '')::numeric;
    v_purchased_text := nullif(p ->> 'purchased_on', '');
    v_sold_text := nullif(p ->> 'sold_on', '');
    v_price := nullif(p ->> 'sale_price', '')::numeric;
    v_purchased := v_purchased_text::date;
    v_sold := v_sold_text::date;
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos del producto inválidos';
  end;

  if p_require_sale then
    if v_name = '' or char_length(v_name) > 80 then
      raise exception using errcode = 'FZ400', message = 'Ponle un nombre al producto';
    end if;
    if v_cost is null then
      raise exception using errcode = 'FZ400', message = 'El costo es obligatorio';
    end if;
  end if;

  if v_name = '' or char_length(v_name) > 80 then
    raise exception using errcode = 'FZ400', message = 'Ponle un nombre al producto';
  end if;
  if v_cost is null or v_cost = 'NaN'::numeric or v_cost < 0 or v_cost >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'El costo tiene que ser cero o mayor';
  end if;
  if not p_require_sale and v_purchased is null then
    raise exception using errcode = 'FZ400', message = 'Elige la fecha de compra';
  end if;
  if p_require_sale and v_sold is null then
    raise exception using errcode = 'FZ400', message = 'Elige la fecha de venta';
  end if;
  if p_require_sale and (v_price is null or v_price = 'NaN'::numeric or v_price < 0 or v_price >= 10000000000000) then
    raise exception using errcode = 'FZ400', message = 'El precio de venta tiene que ser cero o mayor';
  end if;

  return jsonb_build_object(
    'name', v_name,
    'cost', v_cost,
    'purchased_on', v_purchased,
    'sold_on', v_sold,
    'sale_price', v_price
  );
end
$$;

create or replace function public.fz_list_trade_items()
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

  select coalesce(jsonb_agg(public.fz_trade_item_to_json(i)
           order by (i.sold_on is not null), i.purchased_on desc, i.created_at desc), '[]'::jsonb)
    into v_result
    from public.finanzapp_trade_items i
   where i.user_id = v_uid;

  return v_result;
end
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

create or replace function public.fz_sell_trade_item(p_id uuid, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_trade_items%rowtype;
  v_sold date;
  v_price numeric;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos de la venta inválidos';
  end if;
  begin
    v_sold := nullif(p ->> 'sold_on', '')::date;
    v_price := nullif(p ->> 'sale_price', '')::numeric;
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos de la venta inválidos';
  end;
  if v_sold is null then
    raise exception using errcode = 'FZ400', message = 'Elige la fecha de venta';
  end if;
  if v_price is null or v_price = 'NaN'::numeric or v_price < 0 or v_price >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'El precio de venta tiene que ser cero o mayor';
  end if;

  select * into v_row from public.finanzapp_trade_items where id = p_id for update;
  if not found or v_row.user_id <> v_uid then
    raise exception using errcode = 'FZ404', message = 'Producto no encontrado';
  end if;
  if v_row.sold_on is not null then
    raise exception using errcode = 'FZ409', message = 'Este producto ya se vendió';
  end if;

  update public.finanzapp_trade_items
     set sold_on = v_sold, sale_price = v_price
   where id = p_id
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

create or replace function public.fz_delete_trade_item(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_trade_items%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select * into v_row from public.finanzapp_trade_items where id = p_id for update;
  if not found or v_row.user_id <> v_uid then
    raise exception using errcode = 'FZ404', message = 'Producto no encontrado';
  end if;

  delete from public.finanzapp_trade_items where id = p_id;
end
$$;

revoke all on function public.fz_trade_item_to_json(public.finanzapp_trade_items) from public, anon, authenticated;
revoke all on function public.fz_trade_read_item(jsonb, boolean) from public, anon, authenticated;

revoke all on function public.fz_list_trade_items() from public, anon;
grant execute on function public.fz_list_trade_items() to authenticated;
revoke all on function public.fz_create_trade_purchase(jsonb) from public, anon;
grant execute on function public.fz_create_trade_purchase(jsonb) to authenticated;
revoke all on function public.fz_sell_trade_item(uuid, jsonb) from public, anon;
grant execute on function public.fz_sell_trade_item(uuid, jsonb) to authenticated;
revoke all on function public.fz_create_trade_sale(jsonb) from public, anon;
grant execute on function public.fz_create_trade_sale(jsonb) to authenticated;
revoke all on function public.fz_delete_trade_item(uuid) from public, anon;
grant execute on function public.fz_delete_trade_item(uuid) to authenticated;
