-- Reverts 20250101000055_fz_trade_item_details. Manual use only, after a backup.

set lock_timeout = '5s';

drop function if exists public.fz_delete_trade_investment(uuid);
drop function if exists public.fz_add_trade_investment(uuid, jsonb);
drop function if exists public.fz_update_trade_item(uuid, jsonb);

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

revoke all on function public.fz_trade_item_to_json(public.finanzapp_trade_items) from public, anon, authenticated;

drop table if exists public.finanzapp_trade_investments;

alter table public.finanzapp_trade_items
  drop constraint if exists finanzapp_trade_items_description_len;

alter table public.finanzapp_trade_items
  drop column if exists description;
