-- Reverts 20250101000045_fz_history. Manual use only (never auto-run), after a backup.
-- Drops the two history RPCs. No table, policy or grant was added by 045, so nothing else changes and no data is touched.
-- After this runs, personal history and yearly summary are again reachable only through the Go API.

set lock_timeout = '5s';

drop function if exists public.fz_yearly_summary(integer);
drop function if exists public.fz_personal_history(integer, integer);
