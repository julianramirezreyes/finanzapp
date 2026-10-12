-- Migration: Vault and Ordering

-- 1. Add display_order to accounts
ALTER TABLE finanzapp_accounts 
ADD COLUMN IF NOT EXISTS display_order INTEGER DEFAULT 0;

-- 2. Add display_order to budgets
ALTER TABLE finanzapp_budgets 
ADD COLUMN IF NOT EXISTS display_order INTEGER DEFAULT 0;

-- 3. Create Account Vault Table
CREATE TABLE IF NOT EXISTS finanzapp_account_vault (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    account_id UUID NOT NULL REFERENCES finanzapp_accounts(id) ON DELETE CASCADE,
    title TEXT NOT NULL, -- e.g. "Debit Card", "Netflix Subscription"
    data JSONB NOT NULL, -- { "number": "...", "cvv": "...", "expiry": "..." }
    is_card BOOLEAN DEFAULT FALSE, -- To toggle UI specific to cards
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Index for faster retrieval by account
CREATE INDEX IF NOT EXISTS idx_vault_account_id ON finanzapp_account_vault(account_id);
