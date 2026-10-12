-- Migration 014: User tax settings for custom UVT values
-- Allows users to override the default UVT value for tax calculations

CREATE TABLE IF NOT EXISTS finanzapp_user_tax_settings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES finanzapp_users(id) ON DELETE CASCADE,
    year INT NOT NULL,
    uvt_value DECIMAL(12,2) NOT NULL,
    created_at TIMESTAMP DEFAULT NOW(),
    updated_at TIMESTAMP DEFAULT NOW(),
    UNIQUE(user_id, year)
);

CREATE INDEX IF NOT EXISTS idx_user_tax_settings_user_year 
ON finanzapp_user_tax_settings(user_id, year);

COMMENT ON TABLE finanzapp_user_tax_settings IS 'Stores custom UVT values per user per year';
