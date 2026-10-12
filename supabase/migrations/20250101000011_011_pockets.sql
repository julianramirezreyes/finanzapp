-- Migration: Pockets (Bolsillos) + Card Types + Internal Transfers
-- Date: 2026-03-26
-- Description: Add pockets support, card types for vault, and internal transfer flag for DIAN

-- 1. Create pockets table (sub-accounts within an account)
CREATE TABLE IF NOT EXISTS finanzapp_pockets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES finanzapp_accounts(id) ON DELETE CASCADE,
    name VARCHAR(255) NOT NULL,
    balance DECIMAL(15,2) NOT NULL DEFAULT 0,
    created_at TIMESTAMP NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMP NOT NULL DEFAULT NOW()
);

-- 2. Add card_type to vault items (区分 debit/credit)
ALTER TABLE finanzapp_account_vault 
ADD COLUMN IF NOT EXISTS card_type VARCHAR(20);

-- 3. Add is_internal_transfer to transactions (for DIAN - exclude internal movements)
ALTER TABLE finanzapp_transactions 
ADD COLUMN IF NOT EXISTS is_internal_transfer BOOLEAN DEFAULT FALSE;

-- 4. Add index for faster pocket queries
CREATE INDEX IF NOT EXISTS idx_pockets_account_id 
ON finanzapp_pockets(account_id);

-- 5. Add index for internal transfer queries
CREATE INDEX IF NOT EXISTS idx_transactions_internal_transfer 
ON finanzapp_transactions(is_internal_transfer) 
WHERE is_internal_transfer = TRUE;