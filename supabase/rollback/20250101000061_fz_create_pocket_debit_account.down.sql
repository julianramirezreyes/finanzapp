-- Reverts 20250101000061_fz_create_pocket_debit_account. Manual use only (never auto-run), after a backup.
-- Restores the 032 definition of fz_create_pocket: creating a pocket with an
-- initial balance does NOT debit the account (Go parity). Data is not touched;
-- pockets created while 061 was live already debited the account, so after the
-- rollback deleting them still credits the account back.

set lock_timeout = '5s';

create or replace function public.fz_create_pocket(
  p_account_id uuid,
  p_name text,
  p_initial_balance numeric default 0
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_pocket public.finanzapp_pockets%rowtype;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  if p_name is null then
    raise exception using errcode = 'FZ400', message = 'El nombre del bolsillo es obligatorio';
  end if;
  if not exists (select 1 from public.finanzapp_accounts a
                  where a.id = p_account_id and a.user_id = v_uid and a.deleted_at is null) then
    raise exception using errcode = 'FZ404', message = 'Cuenta no encontrada';
  end if;

  insert into public.finanzapp_pockets (account_id, name, balance, created_at, updated_at)
  values (p_account_id, p_name, coalesce(p_initial_balance, 0), now() at time zone 'UTC', now() at time zone 'UTC')
  returning * into v_pocket;

  return public.fz_pocket_to_json(v_pocket);
end
$$;

revoke all on function public.fz_create_pocket(uuid, text, numeric) from public, anon;
grant execute on function public.fz_create_pocket(uuid, text, numeric) to authenticated;
