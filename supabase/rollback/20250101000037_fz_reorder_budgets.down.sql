-- Reverts 20250101000037_fz_reorder_budgets. Manual use only (never auto-run), after a backup.
-- Removes the reorder RPC. Budget rows and their display_order values are data and are NOT touched.

set lock_timeout = '5s';

drop function if exists public.fz_reorder_budgets(uuid, jsonb);
