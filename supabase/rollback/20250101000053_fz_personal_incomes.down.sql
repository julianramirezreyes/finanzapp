-- Reverts 20250101000053_fz_personal_incomes. Manual use only (never auto-run), after a backup.
-- Drops the personal-income RPCs and the table. Household data is not touched.

set lock_timeout = '5s';

drop function if exists public.fz_replace_personal_incomes(jsonb);
drop function if exists public.fz_list_personal_incomes();
drop table if exists public.finanzapp_personal_incomes;
