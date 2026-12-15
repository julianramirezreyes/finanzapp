-- Per-user app preferences that must survive reinstalling the app or changing
-- phones. First use: the dashboard quick accesses ("Accesos rápidos"), which
-- until now lived only in SharedPreferences and were wiped on uninstall.
--
--   1. finanzapp_user_preferences: one row per user, RLS, no table privileges
--      for anon/authenticated, column-level SELECT for the owner. No
--      INSERT/UPDATE/DELETE: writes are RPC.
--      quick_access is {"v": 1, "enabled": [section ids], "known": [section ids]}.
--      Ids are the app's AppSection.id values; the server does not validate
--      them against a list so new app sections need no migration.
--   2. fz_get_quick_access() and fz_set_quick_access(jsonb)
--      SECURITY DEFINER, search_path = '', caller only from auth.uid().
--      get returns the stored object or null when the user never saved.
--      set validates the shape and upserts.
--
-- Idempotent (CREATE OR REPLACE, DROP POLICY IF EXISTS, re-runnable grants).
-- The down file is in supabase/rollback/.

set lock_timeout = '5s';

create table if not exists public.finanzapp_user_preferences (
  user_id uuid primary key references public.finanzapp_users (id) on delete cascade,
  quick_access jsonb,
  updated_at timestamptz not null default now(),
  constraint finanzapp_user_preferences_quick_access_object
    check (quick_access is null or jsonb_typeof(quick_access) = 'object')
);

alter table public.finanzapp_user_preferences enable row level security;

revoke all on table public.finanzapp_user_preferences from anon, authenticated;

drop policy if exists fz_user_preferences_select on public.finanzapp_user_preferences;
create policy fz_user_preferences_select on public.finanzapp_user_preferences
  for select to authenticated
  using (user_id = (select auth.uid()));

grant select (user_id, quick_access, updated_at)
  on public.finanzapp_user_preferences to authenticated;

create or replace function public.fz_get_quick_access()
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

  select p.quick_access
    into v_result
    from public.finanzapp_user_preferences p
   where p.user_id = v_uid;

  return v_result;
end
$$;

create or replace function public.fz_set_quick_access(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_key text;
  v_item jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception using errcode = 'FZ400', message = 'Datos de accesos inválidos';
  end if;
  if octet_length(p::text) > 4096 then
    raise exception using errcode = 'FZ400', message = 'Datos de accesos demasiado grandes';
  end if;

  foreach v_key in array array['enabled', 'known']
  loop
    if jsonb_typeof(p -> v_key) is distinct from 'array' then
      raise exception using errcode = 'FZ400', message = 'Datos de accesos inválidos';
    end if;
    if jsonb_array_length(p -> v_key) > 100 then
      raise exception using errcode = 'FZ400', message = 'Demasiados accesos';
    end if;
    for v_item in select value from jsonb_array_elements(p -> v_key)
    loop
      if jsonb_typeof(v_item) <> 'string' or char_length(v_item #>> '{}') not between 1 and 64 then
        raise exception using errcode = 'FZ400', message = 'Datos de accesos inválidos';
      end if;
    end loop;
  end loop;

  perform 1 from public.finanzapp_users where id = v_uid;
  if not found then
    raise exception using errcode = 'FZ404', message = 'Usuario no encontrado';
  end if;

  insert into public.finanzapp_user_preferences (user_id, quick_access, updated_at)
  values (v_uid, p, now())
  on conflict (user_id) do update
    set quick_access = excluded.quick_access,
        updated_at = excluded.updated_at;

  return p;
end
$$;

revoke all on function public.fz_get_quick_access() from public, anon;
grant execute on function public.fz_get_quick_access() to authenticated;
revoke all on function public.fz_set_quick_access(jsonb) from public, anon;
grant execute on function public.fz_set_quick_access(jsonb) to authenticated;
