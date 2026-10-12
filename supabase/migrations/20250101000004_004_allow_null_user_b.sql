-- Allow households to have only one member (pending replacement or dissolution)
ALTER TABLE finanzapp_households ALTER COLUMN user_b_id DROP NOT NULL;
