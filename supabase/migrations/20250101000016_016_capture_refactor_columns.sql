-- 016 Capture: refactor columns and objects that historically lived ONLY in the
-- db/sql/refactor_* dumps, db/sql/tax_schema.sql, and one-off cmd/migrate_*
-- programs (assets, order_index) — never in a numbered migration. Capturing them
-- here makes a fresh database reproducible from the numbered set alone.
--
-- Every statement is idempotent (ADD COLUMN IF NOT EXISTS / CREATE TABLE IF NOT
-- EXISTS / ON CONFLICT DO NOTHING) so that an existing production database, which
-- already has these objects, is unaffected when this version runs or is
-- baselined. The runner wraps this file in one transaction: NO BEGIN/COMMIT/
-- ROLLBACK and no non-transactional statement.

-- Budgets: goal/customization columns (from db/sql/refactor_schema.sql).
ALTER TABLE finanzapp_budgets
    ADD COLUMN IF NOT EXISTS type TEXT CHECK (type IN ('expense', 'saving', 'investment')) DEFAULT 'expense',
    ADD COLUMN IF NOT EXISTS target_amount NUMERIC(15, 2),
    ADD COLUMN IF NOT EXISTS current_amount NUMERIC(15, 2) DEFAULT 0,
    ADD COLUMN IF NOT EXISTS target_date DATE,
    ADD COLUMN IF NOT EXISTS icon TEXT,
    ADD COLUMN IF NOT EXISTS color TEXT,
    ADD COLUMN IF NOT EXISTS is_archived BOOLEAN DEFAULT FALSE;

-- Budgets: goals-and-fixed-expenses columns (from db/sql/refactor_schema_v2.sql).
ALTER TABLE finanzapp_budgets
    ADD COLUMN IF NOT EXISTS months INT DEFAULT 1,
    ADD COLUMN IF NOT EXISTS is_recurrent BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS monthly_quota NUMERIC(15, 2) DEFAULT 0;

-- Budgets: household linkage (from db/sql/refactor_schema_v2_1.sql).
ALTER TABLE finanzapp_budgets
    ADD COLUMN IF NOT EXISTS household_id UUID REFERENCES finanzapp_households(id);

-- Budgets: display ordering (from cmd/migrate_order).
ALTER TABLE finanzapp_budgets
    ADD COLUMN IF NOT EXISTS order_index INT DEFAULT 0;

-- Transactions: strong link to budgets/goals (from db/sql/refactor_schema.sql).
ALTER TABLE finanzapp_transactions
    ADD COLUMN IF NOT EXISTS budget_id UUID REFERENCES finanzapp_budgets(id);

-- Transactions: link to a pocket (Bolsillo) for transfers. This column EXISTS in
-- production but was created by NO dump or numbered migration: the application
-- INSERTs it (internal/application/services/transaction_service.go) and maps it
-- (internal/domain/models.go, db:"pocket_id" on a *uuid.UUID, hence nullable), so
-- it must be present in prod for those writes to succeed. Inference: app uses it
-- => prod has it. It was added by hand at some point and never tracked, which is
-- itself evidence the legacy dumps are incomplete versus the real prod catalog.
-- Captured here (after migration 011 creates finanzapp_pockets) so the schema is
-- reproducible from the numbered set alone. IF NOT EXISTS keeps it a safe no-op on
-- a baselined production database that already has the column.
ALTER TABLE finanzapp_transactions
    ADD COLUMN IF NOT EXISTS pocket_id UUID REFERENCES finanzapp_pockets(id);

-- Transactions: partial index on pocket_id. Like the column above, this index
-- EXISTS in the real production catalog (captured from pg_dump --schema-only) but
-- was created by NO dump or numbered migration. It is partial (WHERE pocket_id IS
-- NOT NULL) so it only indexes the transfer rows that carry a pocket, keeping it
-- small while accelerating pocket-filtered lookups. CREATE INDEX IF NOT EXISTS
-- keeps it a safe no-op on a baselined production database that already has it.
CREATE INDEX IF NOT EXISTS idx_transactions_pocket_id
    ON finanzapp_transactions (pocket_id)
    WHERE pocket_id IS NOT NULL;

-- Accounts: net-worth inclusion flag (from cmd/migrate_assets).
ALTER TABLE finanzapp_accounts
    ADD COLUMN IF NOT EXISTS include_in_net_worth BOOLEAN DEFAULT TRUE;

-- Assets table (from cmd/migrate_assets); calculate_tax_status sums taxable
-- assets from here, so it is part of the reproducible schema.
CREATE TABLE IF NOT EXISTS finanzapp_assets (
    id UUID PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES finanzapp_users(id),
    name VARCHAR(255) NOT NULL,
    value DECIMAL(15, 2) NOT NULL DEFAULT 0,
    type VARCHAR(50) NOT NULL,
    is_taxable BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Tax thresholds table + reference rows (from db/sql/tax_schema.sql). Seeds use
-- ON CONFLICT DO NOTHING so re-running never duplicates or overwrites.
CREATE TABLE IF NOT EXISTS finanzapp_tax_thresholds (
    year INT PRIMARY KEY,
    uvt_value NUMERIC(15, 2) NOT NULL,
    gross_income_uvt NUMERIC(15, 2) NOT NULL,
    gross_assets_uvt NUMERIC(15, 2) NOT NULL,
    cc_consumption_uvt NUMERIC(15, 2) NOT NULL,
    total_purchases_uvt NUMERIC(15, 2) NOT NULL,
    total_transfers_uvt NUMERIC(15, 2) NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

INSERT INTO finanzapp_tax_thresholds (year, uvt_value, gross_income_uvt, gross_assets_uvt, cc_consumption_uvt, total_purchases_uvt, total_transfers_uvt)
VALUES
    (2024, 47065, 1400, 4500, 1400, 1400, 1400),
    (2025, 49799, 1400, 4500, 1400, 1400, 1400)
ON CONFLICT (year) DO NOTHING;

-- DELIBERATELY NOT CAPTURED: finanzapp_accounts.is_tax_cc.
-- It appears only in db/setup_local_db.sql (a local-dev convenience script), has
-- ZERO references in the Go codebase, and exists in no other dump or numbered
-- migration. Adding it here would CREATE divergence by inventing a column the
-- real production catalog may not have. Before PR4 deletes the dumps, confirm
-- against a pg_dump --schema-only of the REAL production database whether
-- is_tax_cc exists in prod: if it does (live usage we missed), capture it like
-- pocket_id; if it does not, it is a dead local-dev artifact and stays out.
