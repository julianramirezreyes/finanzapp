-- Future budget configurations default to proportional settlement shares.
-- Existing explicit equal/custom values remain untouched.
ALTER TABLE finanzapp_budget_configs
ALTER COLUMN split_method SET DEFAULT 'proportional';
