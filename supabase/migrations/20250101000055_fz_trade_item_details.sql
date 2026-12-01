-- Description and later investments on a buy/sell product. An investment is
-- money added after the purchase (replacement fans, a new part). It does not
-- touch accounts. The purchase cost stays as stored; the app adds investments
-- on top when it shows what was paid.
--
--   1. description on finanzapp_trade_items.
--   2. finanzapp_trade_investments: RLS, no table privileges, column SELECT.
--   3. fz_update_trade_item, fz_add_trade_investment, fz_delete_trade_investment.
--      SECURITY DEFINER, search_path = '', caller only from auth.uid().
--
-- Idempotent. The down file is in supabase/rollback/.

set lock_timeout = '5s';

alter table public.finanzapp_trade_items
  add column if not exists description text not null default '';

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'finanzapp_trade_items_description_len'
  ) then
    alter table public.finanzapp_trade_items
      add constraint finanzapp_trade_items_description_len
      check (char_length(description) <= 2000);
  end if;
end $$;

grant select (description) on public.finanzapp_trade_items to authenticated;

create table if not exists public.finanzapp_trade_investments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.finanzapp_users (id) on delete cascade,
  trade_item_id uuid not null references public.finanzapp_trade_items (id) on delete cascade,
  note text not null,
  amount numeric(15, 2) not null,
  invested_on date not null,
  created_at timestamptz not null default now(),
  constraint finanzapp_trade_investments_note_len check (char_length(btrim(note)) between 1 and 80),
  constraint finanzapp_trade_investments_amount_pos check (amount > 0)
);

create index if not exists finanzapp_trade_investments_item_idx
  on public.finanzapp_trade_investments (trade_item_id, invested_on, created_at);

alter table public.finanzapp_trade_investments enable row level security;

revoke all on table public.finanzapp_trade_investments from anon, authenticated;

drop policy if exists fz_trade_investments_select on public.finanzapp_trade_investments;
create policy fz_trade_investments_select on public.finanzapp_trade_investments
  for select to authenticated
  using (user_id = (select auth.uid()));

grant select (id, user_id, trade_item_id, note, amount, invested_on, created_at)
  on public.finanzapp_trade_investments to authenticated;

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

create or replace function public.fz_add_trade_investment(p_id uuid, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_trade_items%rowtype;
  v_note text;
  v_amount numeric;
  v_date date;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos de la inversión inválidos';
  end if;
  begin
    v_note := btrim(coalesce(p ->> 'note', ''));
    v_amount := nullif(p ->> 'amount', '')::numeric;
    v_date := nullif(p ->> 'invested_on', '')::date;
  exception when others then
    raise exception using errcode = 'FZ400', message = 'Datos de la inversión inválidos';
  end;
  if v_note = '' or char_length(v_note) > 80 then
    raise exception using errcode = 'FZ400', message = 'Ponle un nombre a la inversión';
  end if;
  if v_amount is null or v_amount = 'NaN'::numeric or v_amount <= 0 or v_amount >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'El costo de la inversión tiene que ser mayor a cero';
  end if;
  if v_date is null then
    raise exception using errcode = 'FZ400', message = 'Elige la fecha de la inversión';
  end if;

  select * into v_row from public.finanzapp_trade_items where id = p_id for update;
  if not found or v_row.user_id <> v_uid then
    raise exception using errcode = 'FZ404', message = 'Producto no encontrado';
  end if;

  insert into public.finanzapp_trade_investments (user_id, trade_item_id, note, amount, invested_on)
  values (v_uid, p_id, v_note, v_amount, v_date);

  select * into v_row from public.finanzapp_trade_items where id = p_id;
  return public.fz_trade_item_to_json(v_row);
end
$$;

create or replace function public.fz_delete_trade_investment(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_trade_investments%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select * into v_row from public.finanzapp_trade_investments where id = p_id for update;
  if not found or v_row.user_id <> v_uid then
    raise exception using errcode = 'FZ404', message = 'Inversión no encontrada';
  end if;

  delete from public.finanzapp_trade_investments where id = p_id;
end
$$;

revoke all on function public.fz_trade_item_to_json(public.finanzapp_trade_items) from public, anon, authenticated;

revoke all on function public.fz_update_trade_item(uuid, jsonb) from public, anon;
grant execute on function public.fz_update_trade_item(uuid, jsonb) to authenticated;
revoke all on function public.fz_add_trade_investment(uuid, jsonb) from public, anon;
grant execute on function public.fz_add_trade_investment(uuid, jsonb) to authenticated;
revoke all on function public.fz_delete_trade_investment(uuid) from public, anon;
grant execute on function public.fz_delete_trade_investment(uuid) to authenticated;
