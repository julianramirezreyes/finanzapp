-- Migration 012: Add vault_card_id to transactions for debt tracking from vault cards
-- This enables tracking debt per credit card stored in vault

ALTER TABLE finanzapp_transactions 
ADD COLUMN IF NOT EXISTS vault_card_id UUID REFERENCES finanzapp_account_vault(id);

-- Index for faster debt queries
CREATE INDEX IF NOT EXISTS idx_transactions_vault_card_id 
ON finanzapp_transactions(vault_card_id) 
WHERE vault_card_id IS NOT NULL;
