-- FinanzApp authorization helpers for RLS policies and fz_* RPCs (T7.2, design D5).
-- Port of finanzapp-backend services/authz.go (isHouseholdMember, ownsAccount, ownsVaultItem).
-- SECURITY DEFINER so policies on one table can consult another without recursive RLS;
-- STABLE; search_path pinned to '' (every reference is schema-qualified); caller identity
-- comes only from auth.uid(). EXECUTE: authenticated only (anon and PUBLIC revoked).
-- Idempotent (CREATE OR REPLACE + explicit REVOKE/GRANT). Touches fz_* objects only.

set lock_timeout = '5s';

-- Active member of an ACTIVE household (pending/closed grant nothing; NULL user_b never matches).
create or replace function public.fz_is_active_member(p_household_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select exists (
      select 1 from public.finanzapp_households h
       where h.id = p_household_id
         and h.status = 'active'
         and (h.user_a_id = (select auth.uid()) or h.user_b_id = (select auth.uid()))
    )
  ), false)
$$;

-- User is user_a or user_b of the household in any status (lets an invitee see a pending invite).
create or replace function public.fz_is_household_party(p_household_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select exists (
      select 1 from public.finanzapp_households h
       where h.id = p_household_id
         and (h.user_a_id = (select auth.uid()) or h.user_b_id = (select auth.uid()))
    )
  ), false)
$$;

-- The account belongs to the caller.
create or replace function public.fz_owns_account(p_account_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select exists (
      select 1 from public.finanzapp_accounts a
       where a.id = p_account_id
         and a.user_id = (select auth.uid())
    )
  ), false)
$$;

-- The live (not soft-deleted) vault item belongs, via its account, to the caller.
create or replace function public.fz_owns_vault_item(p_item_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select exists (
      select 1 from public.finanzapp_account_vault v
        join public.finanzapp_accounts a on a.id = v.account_id
       where v.id = p_item_id
         and v.deleted_at is null
         and a.user_id = (select auth.uid())
    )
  ), false)
$$;

revoke all on function public.fz_is_active_member(uuid) from public, anon;
revoke all on function public.fz_is_household_party(uuid) from public, anon;
revoke all on function public.fz_owns_account(uuid) from public, anon;
revoke all on function public.fz_owns_vault_item(uuid) from public, anon;
grant execute on function public.fz_is_active_member(uuid) to authenticated;
grant execute on function public.fz_is_household_party(uuid) to authenticated;
grant execute on function public.fz_owns_account(uuid) to authenticated;
grant execute on function public.fz_owns_vault_item(uuid) to authenticated;
