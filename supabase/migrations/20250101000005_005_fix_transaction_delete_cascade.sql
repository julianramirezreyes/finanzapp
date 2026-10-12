-- Fix: When a transaction is deleted, remove its corresponding household item (if period is open)
-- This prevents Foreign Key violation (500 Internal Server Error) on transaction deletion.

ALTER TABLE finanzapp_household_items
DROP CONSTRAINT finanzapp_household_items_original_transaction_id_fkey,
ADD CONSTRAINT finanzapp_household_items_original_transaction_id_fkey
    FOREIGN KEY (original_transaction_id)
    REFERENCES finanzapp_transactions(id)
    ON DELETE CASCADE;
