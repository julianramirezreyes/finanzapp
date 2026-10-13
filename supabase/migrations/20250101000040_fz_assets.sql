-- FinanzApp assets: policy, column grants and RPCs (C5.a part 2; spec RLS-2, RLS-5, SDA-6, RPC-13; design D5/D6).
-- Ports finanzapp-backend asset_service.go + asset_handler.go. Requires 027 (RLS enabled, no grants).
--
--   1. finanzapp_assets: SELECT policy (own rows) and COLUMN-level SELECT grants. NO client INSERT/UPDATE/DELETE.
--   2. RPCs (SECURITY DEFINER, search_path = '', caller only from auth.uid(), EXECUTE authenticated only):
--        fz_create_asset, fz_update_asset, fz_delete_asset
--
-- DECISIONS
--   * Design D5 listed full direct CRUD; the accounts pattern is used instead (RPC writes, column-level SELECT
--     only). The table has no default for id (Go generated it), and the value rule (>= 0) must run before any write.
--   * Go parity kept on purpose: update and delete are scoped `WHERE id AND user_id` and are SILENT no-ops on a
--     missing or foreign id. fz_update_asset returns null when no row matched; fz_delete_asset returns nothing.
--     Nothing is written or revealed for another user's asset. Hardening to FZ404 is a one-line change if wanted.
--   * Go validated only `value >= 0`. Bounds that Go left to the database (name > 255, type > 50, value outside
--     numeric(15,2), NaN, null name/type) now raise FZ400 instead of an unmapped 500.
--   * The owner is always auth.uid(): there is no user parameter, so a spoofed user_id cannot exist.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants). Touches finanzapp_assets and fz_*
-- functions only. The down file is in supabase/rollback/.

set lock_timeout = '5s';

-- 1. Table rules ----------------------------------------------------------------------------------------------
drop policy if exists fz_assets_select_own on public.finanzapp_assets;
create policy fz_assets_select_own on public.finanzapp_assets
  for select to authenticated
  using (user_id = (select auth.uid()));

grant select (id, user_id, name, value, type, is_taxable, created_at, updated_at)
  on public.finanzapp_assets to authenticated;

-- 2. RPCs -----------------------------------------------------------------------------------------------------
create or replace function public.fz_create_asset(
  p_name text,
  p_value numeric,
  p_type text,
  p_is_taxable boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_assets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_value is null or p_value = 'NaN'::numeric then
    raise exception using errcode = 'FZ400', message = 'El valor del activo es obligatorio';
  end if;
  if p_value < 0 then
    raise exception using errcode = 'FZ400', message = 'El valor del activo no puede ser negativo';
  end if;
  if p_value >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'El valor del activo excede el máximo permitido';
  end if;
  if p_name is null or p_type is null then
    raise exception using errcode = 'FZ400', message = 'El nombre y el tipo del activo son obligatorios';
  end if;
  if char_length(p_name) > 255 or char_length(p_type) > 50 then
    raise exception using errcode = 'FZ400', message = 'El nombre o el tipo del activo es demasiado largo';
  end if;

  insert into public.finanzapp_assets (id, user_id, name, value, type, is_taxable)
  values (gen_random_uuid(), v_uid, p_name, p_value, p_type, coalesce(p_is_taxable, false))
  returning * into v_row;

  return to_jsonb(v_row);
end
$$;

-- Updates an asset of the caller. Returns the updated row, or null when no asset of the caller has that id.
create or replace function public.fz_update_asset(
  p_id uuid,
  p_name text,
  p_value numeric,
  p_type text,
  p_is_taxable boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.finanzapp_assets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_value is null or p_value = 'NaN'::numeric then
    raise exception using errcode = 'FZ400', message = 'El valor del activo es obligatorio';
  end if;
  if p_value < 0 then
    raise exception using errcode = 'FZ400', message = 'El valor del activo no puede ser negativo';
  end if;
  if p_value >= 10000000000000 then
    raise exception using errcode = 'FZ400', message = 'El valor del activo excede el máximo permitido';
  end if;
  if p_name is null or p_type is null then
    raise exception using errcode = 'FZ400', message = 'El nombre y el tipo del activo son obligatorios';
  end if;
  if char_length(p_name) > 255 or char_length(p_type) > 50 then
    raise exception using errcode = 'FZ400', message = 'El nombre o el tipo del activo es demasiado largo';
  end if;

  update public.finanzapp_assets
     set name = p_name, value = p_value, type = p_type, is_taxable = coalesce(p_is_taxable, false), updated_at = now()
   where id = p_id and user_id = v_uid
  returning * into v_row;
  if not found then
    return null;
  end if;

  return to_jsonb(v_row);
end
$$;

-- Deletes an asset of the caller; a missing or foreign id is a silent no-op (Go parity).
create or replace function public.fz_delete_asset(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  delete from public.finanzapp_assets where id = p_id and user_id = v_uid;
end
$$;

revoke all on function public.fz_create_asset(text, numeric, text, boolean) from public, anon;
revoke all on function public.fz_update_asset(uuid, text, numeric, text, boolean) from public, anon;
revoke all on function public.fz_delete_asset(uuid) from public, anon;
grant execute on function public.fz_create_asset(text, numeric, text, boolean) to authenticated;
grant execute on function public.fz_update_asset(uuid, text, numeric, text, boolean) to authenticated;
grant execute on function public.fz_delete_asset(uuid) to authenticated;
