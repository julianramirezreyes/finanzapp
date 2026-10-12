-- 018 Backfill the debt identity of historical credit-card payments.
--
-- HIGHEST-RISK MIGRATION IN THIS CHANGE. It rewrites real production payment rows
-- that represent ~$1.14M of derived debt. Read this header before touching it.
--
-- WHAT IT DOES
-- Before this change a credit-card payment was stored as an INCOME row with the
-- card id in credit_card_account_id and vault_card_id NULL. The unified model keys
-- BOTH charges and payments on vault_card_id and writes payments as EXPENSE rows
-- (so the 017 balance trigger subtracts cash and the payment query reduces debt).
-- This migration copies each legacy payment's card id from credit_card_account_id
-- into vault_card_id and retypes it income -> expense, so the new read derives the
-- SAME per-card debt the old read did (reconciliation = zero delta).
--
-- WHY THE TRIGGER IS DISABLED DURING THE UPDATE
-- The 017 trigger's UPDATE path reverts the OLD row effect then applies the NEW
-- one. Retyping a non-excluded income to an expense via UPDATE would therefore
-- move historical cash by ~2x the payment total. That is NOT this migration's job:
-- the backfill is DEBT-ONLY. We DISABLE trigger_update_balance for the UPDATE and
-- re-ENABLE it immediately after, so historical cash is left exactly as it was.
-- (Past cash was computed under the old direction; whether to reconcile it is a
-- separate, explicit decision — out of scope here. We do not silently double-
-- correct it.)
--
-- REVERSIBILITY
-- Real money demands a rollback path. Before updating, every touched row's
-- original (type, vault_card_id, credit_card_account_id) is recorded in
-- finanzapp_backfill_018_audit. Rollback:
--   UPDATE finanzapp_transactions t
--      SET type = a.old_type, vault_card_id = a.old_vault_card_id
--     FROM finanzapp_backfill_018_audit a
--    WHERE t.id = a.transaction_id;
-- credit_card_account_id is intentionally KEPT (not nulled): the column is
-- deprecated, not destroyed, and the audit row already preserves the original.
--
-- IDEMPOTENCY
-- The audit INSERT uses ON CONFLICT DO NOTHING and the UPDATE is guarded by
-- vault_card_id IS NULL plus an EXISTS check against the vault, so a second run
-- matches no rows and changes nothing.
--
-- The runner wraps this file in one transaction: NO BEGIN/COMMIT/ROLLBACK.

-- Audit table: one row per backfilled payment, capturing the pre-update state.
CREATE TABLE IF NOT EXISTS finanzapp_backfill_018_audit (
    transaction_id              UUID PRIMARY KEY,
    old_type                    TEXT,
    old_vault_card_id           UUID,
    old_credit_card_account_id  UUID,
    backfilled_at               TIMESTAMPTZ DEFAULT now()
);

-- Record the rows we are about to touch (only genuine vault-card payments).
INSERT INTO finanzapp_backfill_018_audit (
    transaction_id, old_type, old_vault_card_id, old_credit_card_account_id
)
SELECT t.id, 'income', t.vault_card_id, t.credit_card_account_id
FROM finanzapp_transactions t
WHERE t.category = 'Pago Tarjeta'
  AND t.type = 'income'
  AND t.vault_card_id IS NULL
  AND t.credit_card_account_id IS NOT NULL
  AND EXISTS (
      SELECT 1 FROM finanzapp_account_vault v WHERE v.id = t.credit_card_account_id
  )
ON CONFLICT (transaction_id) DO NOTHING;

-- Disable the balance trigger so the income -> expense retype does NOT move
-- historical cash (the UPDATE path would otherwise revert-then-apply = ~2x).
ALTER TABLE finanzapp_transactions DISABLE TRIGGER trigger_update_balance;

-- Copy the card identity and retype to expense so the new debt read reconciles
-- with the old one. Guards make this a no-op on re-run and skip non-vault ids.
UPDATE finanzapp_transactions
SET vault_card_id = credit_card_account_id,
    type = 'expense'
WHERE category = 'Pago Tarjeta'
  AND type = 'income'
  AND vault_card_id IS NULL
  AND credit_card_account_id IS NOT NULL
  AND EXISTS (
      SELECT 1 FROM finanzapp_account_vault v WHERE v.id = credit_card_account_id
  );

-- Re-enable the trigger so all subsequent writes behave normally.
ALTER TABLE finanzapp_transactions ENABLE TRIGGER trigger_update_balance;
