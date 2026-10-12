-- Migration 013: Add installments to transactions
-- Date: 2026-03-26
-- Description: Track number of installments for credit card purchases

ALTER TABLE finanzapp_transactions 
ADD COLUMN IF NOT EXISTS installments INT DEFAULT 1;
