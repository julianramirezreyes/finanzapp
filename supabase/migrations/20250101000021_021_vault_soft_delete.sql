-- 021 Soft-delete (archive) for vault cards.
--
-- Lets the user remove a credit card from the vault WITHOUT destroying its
-- transaction history (the vault_card_id FK is ON DELETE NO ACTION, and movements
-- must be preserved for DIAN). "Deleting" a card becomes setting deleted_at; the
-- reads filter `deleted_at IS NULL` so an archived card drops out of the vault list
-- AND the debt rollups. Mirrors the soft-delete pattern of migration 009 (accounts).
--
-- The runner wraps this file in one transaction: NO BEGIN/COMMIT/ROLLBACK.

ALTER TABLE finanzapp_account_vault
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMP WITH TIME ZONE;

CREATE INDEX IF NOT EXISTS idx_account_vault_active
    ON finanzapp_account_vault (account_id)
    WHERE deleted_at IS NULL;
