-- Reverts 20250101000034_fz_pay_credit_card. Manual use only (never auto-run), after a backup.
-- Removes the credit card payment RPC. Payment transactions already written are data and are NOT touched.

set lock_timeout = '5s';

drop function if exists public.fz_pay_credit_card(jsonb);
