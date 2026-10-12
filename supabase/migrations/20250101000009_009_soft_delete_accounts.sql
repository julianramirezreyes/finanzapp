-- Migration: Soft delete accounts

ALTER TABLE finanzapp_accounts
ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMP WITH TIME ZONE;

CREATE INDEX IF NOT EXISTS idx_finanzapp_accounts_user_id_deleted_at
ON finanzapp_accounts(user_id, deleted_at);
