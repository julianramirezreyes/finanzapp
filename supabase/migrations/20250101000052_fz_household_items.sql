-- FinanzApp household snapshot items: edit and delete RPCs (C9.a slice 4; spec RPC-2, RPC-10, RPC-13, RLS-3, HH-1;
-- design D5/D6). Ports finanzapp-backend household_snapshot_service.go UpdateItem / DeleteItem + period_guard.go
-- itemPeriodIsClosed + authz.go ownsHouseholdItem (PUT /household-items/{id}, DELETE /household-items/{id}).
-- Requires 047 (households), 048 (periods) and 051 (fz_snapshot_assert_open; the snapshot / item policies and grants).
--
--   fz_update_household_item(p_item_id, p_amount, p_description, p_is_excluded) -> void
--   fz_delete_household_item(p_item_id)                                         -> void
--   SECURITY DEFINER, search_path = '', caller ONLY from auth.uid(), EXECUTE authenticated only. The household is
--   derived from the item through item -> snapshot -> household (the Go route carried only the item id).
--
-- GO SEMANTICS (ported exactly)
--   * Update: the amount must be > 0 (checked FIRST, before any lookup, so even an outsider gets the validation
--     error); then the caller must be an ACTIVE member of the item's household (any active member may edit any item:
--     there is no per-owner rule in Go, and the spec's "ownership where Go required it" therefore does not apply);
--     then the snapshot's period (natural key household, year, month) must not be settled / locked; then amount,
--     description and is_excluded are overwritten. Nothing else changes (type, owner, category, date, links).
--     A null description is stored as '' and a null is_excluded as false (Go decoded missing fields to zero values).
--   * Delete: same membership and period guard, then a hard delete.
--   * Neither call recomputes the snapshot totals; the next sync does (the settlement reads the items directly).
--   * The guard is the PERIOD status, never the snapshot's own status; a snapshot without a period is editable.
--
-- LOCKING (see 051): household row FOR SHARE -> period row FOR SHARE -> item row FOR UPDATE. The settlement toggle
-- (049) locks household FOR SHARE -> period FOR UPDATE and never locks items, so there is no lock cycle: an edit
-- waits for a running settle (then FZ423), a settle waits for a running edit (then settles the edited numbers).
--
-- INTENTIONAL DELTAS vs Go (secure behavior where Go had no check; listed in docs/migration-runbook.md)
--   1. Amounts that do not fit numeric(15,2) are FZ400 (Go: 500).
--   2. Concurrency: the three locks above (Go checked, then wrote, without locks).
--   3. Uniform denial: non-member, other household, pending, closed, removed, deleted and nonexistent item all answer
--      the same FZ403 (Go: 403 for the membership ones; the nonexistent item was the same 403).
--   4. Error vocabulary: stable FZ codes with Spanish messages instead of Go's plain-text bodies.
--
-- Idempotent (CREATE OR REPLACE, re-runnable grants). Touches finanzapp_household_items rows only through the RPCs.
-- The down file is in supabase/rollback/.

set lock_timeout = '5s';

create or replace function public.fz_update_household_item(
  p_item_id uuid, p_amount numeric, p_description text, p_is_excluded boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid;
  v_year integer;
  v_month integer;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;
  -- Go validated the amount before touching the database. numeric(15,2) holds up to 9999999999999.99.
  if p_amount is null or p_amount <= 0 then
    raise exception using errcode = 'FZ400', message = 'El monto debe ser mayor que cero';
  end if;
  if p_amount >= 9999999999999.995 then
    raise exception using errcode = 'FZ400', message = 'El monto es demasiado grande';
  end if;

  select s.household_id, s.year, s.month into v_household, v_year, v_month
    from public.finanzapp_household_items i
    join public.finanzapp_household_snapshots s on s.id = i.snapshot_id
   where i.id = p_item_id;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este elemento';
  end if;

  perform 1 from public.finanzapp_households h
   where h.id = v_household and h.status = 'active' and (h.user_a_id = v_uid or h.user_b_id = v_uid)
     for share;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este elemento';
  end if;

  perform public.fz_snapshot_assert_open(v_household, v_year, v_month);

  -- The item may have been deleted while this call waited for the locks above.
  perform 1 from public.finanzapp_household_items i where i.id = p_item_id for update;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este elemento';
  end if;

  update public.finanzapp_household_items
     set amount = p_amount, description = coalesce(p_description, ''), is_excluded = coalesce(p_is_excluded, false)
   where id = p_item_id;
end
$$;

create or replace function public.fz_delete_household_item(p_item_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_household uuid;
  v_year integer;
  v_month integer;
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  select s.household_id, s.year, s.month into v_household, v_year, v_month
    from public.finanzapp_household_items i
    join public.finanzapp_household_snapshots s on s.id = i.snapshot_id
   where i.id = p_item_id;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este elemento';
  end if;

  perform 1 from public.finanzapp_households h
   where h.id = v_household and h.status = 'active' and (h.user_a_id = v_uid or h.user_b_id = v_uid)
     for share;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este elemento';
  end if;

  perform public.fz_snapshot_assert_open(v_household, v_year, v_month);

  perform 1 from public.finanzapp_household_items i where i.id = p_item_id for update;
  if not found then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este elemento';
  end if;

  delete from public.finanzapp_household_items where id = p_item_id;
end
$$;

revoke all on function public.fz_update_household_item(uuid, numeric, text, boolean) from public, anon;
revoke all on function public.fz_delete_household_item(uuid) from public, anon;
grant execute on function public.fz_update_household_item(uuid, numeric, text, boolean) to authenticated;
grant execute on function public.fz_delete_household_item(uuid) to authenticated;
