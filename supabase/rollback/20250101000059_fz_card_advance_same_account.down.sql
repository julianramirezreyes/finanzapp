-- Reverts 20250101000059_fz_card_advance_same_account. Manual use only, after a backup.
-- Restores the original check. It FAILS if same-account card advances already exist
-- (account_id = destination_account_id): delete or move those rows first.

set lock_timeout = '5s';

alter table public.finanzapp_transactions drop constraint if exists check_transfer_self;

alter table public.finanzapp_transactions add constraint check_transfer_self
  check (account_id <> destination_account_id);
