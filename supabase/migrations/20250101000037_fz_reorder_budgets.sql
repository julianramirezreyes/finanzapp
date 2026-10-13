-- FinanzApp budget reorder with optimistic concurrency (C4.a part 2; spec RPC-3, RPC-13; design D6). Ports
-- finanzapp-backend budget_service.go ReorderBudgets (reorderPersonalBudgets / reorderHouseholdBudgets, migration 026
-- ordering) behind fz_reorder_budgets(household, items). Requires 036 (finanzapp_budgets grants) and 029
-- (fz_is_active_member).
--
--   fz_reorder_budgets(p_household_id uuid, p_items jsonb) returns void
--     p_household_id NULL  -> the caller's personal budgets
--     p_household_id set   -> that household's budgets, caller must be an ACTIVE member
--     p_items              -> [{"id": uuid, "order": int, "expected_order": int}, ...]
--
-- Semantics (Go parity, first problem in item order wins; NOTHING is written unless the whole batch is valid):
--   * batch must be a non-empty JSON array and contain EVERY non-archived budget in scope (count equality);
--   * every item needs id, order and expected_order, 0 <= order < batch size, unique ids and unique orders;
--   * an id outside the scope: personal -> FZ403 when the budget exists (someone else's, a household budget or an
--     archived own one), FZ400 when unknown; household -> FZ403 when it belongs to another household or to none,
--     FZ400 when unknown or archived;
--   * any expected_order different from the stored display_order -> FZ409 (stale state; the Flutter mapper turns it
--     into ConflictFailure and the UI refetches);
--   * on success every display_order is written in one statement, atomically.
-- Codes: FZ400 validation, FZ401 no session, FZ403 forbidden, FZ409 conflict. Messages are Spanish user text.
--
-- Concurrency: the user row (personal) or household row (household) is locked FOR UPDATE first and then the scope's
-- budget rows in (display_order, id) order, exactly like Go, so concurrent reorders serialize (the second sees the
-- committed orders and gets FZ409 when its expected_order is stale) and the Go API serializes against this RPC
-- during the transition. Advisory locks are NOT used for that reason.
--
-- Deviations from Go (documented, tiny): membership of a household is checked BEFORE the batch is inspected and BEFORE
-- the household row is locked, so a non-member can neither probe validation nor hold the lock (Go answered 400 for an
-- empty batch even to an outsider); an item without "order" is FZ400 (Go decoded it as 0), a non-integer or
-- out-of-range order is FZ400 (Go failed the JSON decode with 400).
--
-- Idempotent (CREATE OR REPLACE, re-runnable grants). Touches fz_* functions only. The down file is in
-- supabase/rollback/.

set lock_timeout = '5s';

create or replace function public.fz_reorder_budgets(p_household_id uuid, p_items jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_n integer;
  v_count integer;
  v_item jsonb;
  v_ok boolean;
  v_id uuid;
  v_order integer;
  v_expected integer;
  v_current integer;
  v_budget_household uuid;
  v_budget_archived boolean;
  v_ids uuid[] := '{}';
  v_orders integer[] := '{}';
begin
  if v_uid is null then
    raise exception using errcode = 'FZ401', message = 'Tu sesión expiró. Inicia sesión de nuevo';
  end if;

  -- Household scope: active membership first (no lock, no inspection for non-members).
  if p_household_id is not null and not public.fz_is_active_member(p_household_id) then
    raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception using errcode = 'FZ400', message = 'El lote de reordenamiento es obligatorio';
  end if;
  v_n := jsonb_array_length(p_items);

  -- Structural pass over the WHOLE payload (the Go JSON decode): types only, no database access.
  for v_item in select value from jsonb_array_elements(p_items) loop
    v_ok := false;
    begin
      v_ok := jsonb_typeof(v_item) = 'object'
        and (v_item ->> 'id')::uuid is not null
        and jsonb_typeof(v_item -> 'order') = 'number'
        and (v_item ->> 'order')::numeric = trunc((v_item ->> 'order')::numeric)
        and abs((v_item ->> 'order')::numeric) < 2147483647
        and (v_item -> 'expected_order' is null
             or jsonb_typeof(v_item -> 'expected_order') = 'null'
             or (jsonb_typeof(v_item -> 'expected_order') = 'number'
                 and (v_item ->> 'expected_order')::numeric = trunc((v_item ->> 'expected_order')::numeric)
                 and abs((v_item ->> 'expected_order')::numeric) < 2147483647));
    exception when others then
      v_ok := false;
    end;
    if not coalesce(v_ok, false) then
      raise exception using errcode = 'FZ400', message = 'Elemento de reordenamiento inválido';
    end if;
  end loop;

  -- Serialize: scope owner row first, then the scope's budget rows (Go lock order).
  if p_household_id is null then
    perform 1 from public.finanzapp_users where id = v_uid for update;
    select count(*) into v_count from (
      select id from public.finanzapp_budgets
       where user_id = v_uid and household_id is null and is_archived = false
       order by display_order, id for update
    ) locked;
  else
    perform 1 from public.finanzapp_households where id = p_household_id for update;
    if not found or not public.fz_is_active_member(p_household_id) then
      raise exception using errcode = 'FZ403', message = 'No tienes acceso a este hogar';
    end if;
    select count(*) into v_count from (
      select id from public.finanzapp_budgets
       where household_id = p_household_id and is_archived = false
       order by display_order, id for update
    ) locked;
  end if;

  if v_count <> v_n then
    raise exception using errcode = 'FZ400', message = 'El lote debe incluir todos los presupuestos activos';
  end if;

  -- Semantic pass in item order: the first problem wins, nothing has been written yet.
  for v_item in select value from jsonb_array_elements(p_items) with ordinality order by ordinality loop
    v_id := (v_item ->> 'id')::uuid;
    v_order := (v_item ->> 'order')::numeric::integer;
    v_expected := case when jsonb_typeof(v_item -> 'expected_order') = 'number'
                       then (v_item ->> 'expected_order')::numeric::integer end;

    if v_expected is null or v_order < 0 or v_order >= v_n then
      raise exception using errcode = 'FZ400', message = 'Elemento de reordenamiento inválido';
    end if;

    v_current := null;
    if p_household_id is null then
      select coalesce(display_order, 0) into v_current from public.finanzapp_budgets
       where id = v_id and user_id = v_uid and household_id is null and is_archived = false;
      if not found then
        if exists (select 1 from public.finanzapp_budgets where id = v_id) then
          raise exception using errcode = 'FZ403', message = 'No tienes acceso a este presupuesto';
        end if;
        raise exception using errcode = 'FZ400', message = 'Presupuesto desconocido';
      end if;
    else
      select coalesce(display_order, 0) into v_current from public.finanzapp_budgets
       where id = v_id and household_id = p_household_id and is_archived = false;
      if not found then
        select household_id, is_archived into v_budget_household, v_budget_archived
          from public.finanzapp_budgets where id = v_id;
        if not found then
          raise exception using errcode = 'FZ400', message = 'Presupuesto desconocido';
        end if;
        if v_budget_household is null or v_budget_household <> p_household_id then
          raise exception using errcode = 'FZ403', message = 'No tienes acceso a este presupuesto';
        end if;
        raise exception using errcode = 'FZ400', message = 'Presupuesto archivado en el lote';
      end if;
    end if;

    if v_id = any (v_ids) then
      raise exception using errcode = 'FZ400', message = 'Presupuesto repetido en el lote';
    end if;
    if v_order = any (v_orders) then
      raise exception using errcode = 'FZ400', message = 'Orden repetido en el lote';
    end if;
    if v_expected <> v_current then
      raise exception using errcode = 'FZ409',
        message = 'El orden de los presupuestos cambió. Recarga e intenta de nuevo';
    end if;

    v_ids := v_ids || v_id;
    v_orders := v_orders || v_order;
  end loop;

  update public.finanzapp_budgets b
     set display_order = u.new_order
    from unnest(v_ids, v_orders) as u(id, new_order)
   where b.id = u.id;
end
$$;

revoke all on function public.fz_reorder_budgets(uuid, jsonb) from public, anon;
grant execute on function public.fz_reorder_budgets(uuid, jsonb) to authenticated;
