-- Reverts 20250101000060_fz_user_preferences. Manual use only (never auto-run), after a backup.
-- Drops the quick-access RPCs and the preferences table. The app keeps working
-- with its local copy (the sync call fails and is ignored).

set lock_timeout = '5s';

drop function if exists public.fz_set_quick_access(jsonb);
drop function if exists public.fz_get_quick_access();
drop table if exists public.finanzapp_user_preferences;
