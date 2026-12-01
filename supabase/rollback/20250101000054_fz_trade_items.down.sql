-- Reverts 20250101000054_fz_trade_items. Manual use only, after a backup.
-- Drops the buy/sell RPCs and the table. Accounts and the household are not touched.

set lock_timeout = '5s';

drop function if exists public.fz_delete_trade_item(uuid);
drop function if exists public.fz_create_trade_sale(jsonb);
drop function if exists public.fz_sell_trade_item(uuid, jsonb);
drop function if exists public.fz_create_trade_purchase(jsonb);
drop function if exists public.fz_list_trade_items();
drop function if exists public.fz_trade_read_item(jsonb, boolean);
drop function if exists public.fz_trade_item_to_json(public.finanzapp_trade_items);
drop table if exists public.finanzapp_trade_items;
