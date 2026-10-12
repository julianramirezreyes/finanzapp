-- Migration: Add Split Method to Budget Config
ALTER TABLE finanzapp_budget_configs
ADD COLUMN IF NOT EXISTS split_method TEXT CHECK (split_method IN ('equal', 'proportional', 'custom')) DEFAULT 'equal',
ADD COLUMN IF NOT EXISTS custom_split_a NUMERIC(5,4) DEFAULT 0.5000,
ADD COLUMN IF NOT EXISTS custom_split_b NUMERIC(5,4) DEFAULT 0.5000;
