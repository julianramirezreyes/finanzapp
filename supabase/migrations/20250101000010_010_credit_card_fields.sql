-- Migration: Add credit card fields
-- Date: 2026-03-26
-- Description: Add CutoffDay to accounts and CreditCardAccountID to transactions

-- 1. Add CutoffDay to accounts table (for credit card accounts)
ALTER TABLE finanzapp_accounts 
ADD COLUMN IF NOT EXISTS cutoff_day INT;

-- 2. Add CreditCardAccountID to transactions table (FK to accounts)
ALTER TABLE finanzapp_transactions 
ADD COLUMN IF NOT EXISTS credit_card_account_id UUID REFERENCES finanzapp_accounts(id);

-- 3. Add index for faster debt queries
CREATE INDEX IF NOT EXISTS idx_transactions_credit_card 
ON finanzapp_transactions(credit_card_account_id, date);

-- 4. Migration: Copy existing paid_with_credit_card=true to credit_card_account_id
-- This assumes user has at least one credit account. Run manually or via script.
-- UPDATE finanzapp_transactions t
-- SET credit_card_account_id = (
--     SELECT a.id FROM finanzapp_accounts a 
--     WHERE a.user_id = (SELECT user_id FROM finanzapp_accounts WHERE id = t.account_id)
--     AND a.type = 'credit'
--     LIMIT 1
-- )
-- WHERE t.paid_with_credit_card = true;