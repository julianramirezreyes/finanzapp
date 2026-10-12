-- 020 Make finanzapp_transactions.description NOT NULL.
--
-- domain.Transaction.Description is a Go string, but the column was nullable, so
-- a row with a NULL description crashed every `SELECT t.*` read path with
-- "converting NULL to string is unsupported" (GetTransactions, GetPersonalHistory,
-- and the new per-budget history screen all hit it). Backfill existing NULLs to ''
-- and enforce NOT NULL with a '' default so reads are always safe.
--
-- The runner wraps this file in one transaction: NO BEGIN/COMMIT/ROLLBACK.

UPDATE finanzapp_transactions SET description = '' WHERE description IS NULL;
ALTER TABLE finanzapp_transactions ALTER COLUMN description SET DEFAULT '';
ALTER TABLE finanzapp_transactions ALTER COLUMN description SET NOT NULL;
