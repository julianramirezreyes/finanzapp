-- A credit card cash advance (transfer with vault_card_id and no pocket, see 057) may
-- land on the same account that owns the card. The baseline table constraint
-- check_transfer_self rejected every transfer with account_id = destination_account_id
-- (SQLSTATE 23514), so 057 only worked for advances into a different account.
--
-- New rule: same account is allowed only for a card advance. A NULL destination still
-- passes (the comparison is NULL), ordinary same-account transfers and same-account
-- transfers tied to a pocket are still rejected. Existing rows already satisfy the
-- stricter old check, so ADD CONSTRAINT validation passes.
--
-- Idempotent. The down file is in supabase/rollback/.

set lock_timeout = '5s';

alter table public.finanzapp_transactions drop constraint if exists check_transfer_self;

alter table public.finanzapp_transactions add constraint check_transfer_self
  check (account_id <> destination_account_id
         or (vault_card_id is not null and pocket_id is null));
