-- Migration: Ensure Household Snapshot Sync (tables + unique constraint + function)

-- Required extensions (idempotent)
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Snapshots header
CREATE TABLE IF NOT EXISTS finanzapp_household_snapshots (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    household_id UUID REFERENCES finanzapp_households(id) NOT NULL,
    year INT NOT NULL,
    month INT NOT NULL,
    status TEXT CHECK (status IN ('open', 'locked', 'settled')) DEFAULT 'open',

    total_income_a NUMERIC(15, 2) DEFAULT 0,
    total_income_b NUMERIC(15, 2) DEFAULT 0,
    total_expenses NUMERIC(15, 2) DEFAULT 0,
    balance NUMERIC(15, 2) DEFAULT 0,

    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Unique index required for ON CONFLICT in sync function
-- (Postgres does not support ADD CONSTRAINT IF NOT EXISTS in many versions)
CREATE UNIQUE INDEX IF NOT EXISTS idx_finanzapp_household_snapshots_household_year_month
ON finanzapp_household_snapshots (household_id, year, month);

-- Items copy
CREATE TABLE IF NOT EXISTS finanzapp_household_items (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    snapshot_id UUID REFERENCES finanzapp_household_snapshots(id) NOT NULL,
    original_transaction_id UUID REFERENCES finanzapp_transactions(id),

    user_id UUID REFERENCES finanzapp_users(id),
    amount NUMERIC(15, 2) NOT NULL,
    type TEXT CHECK (type IN ('income', 'expense')) NOT NULL,
    description TEXT,
    category TEXT,
    date TIMESTAMP WITH TIME ZONE NOT NULL,

    is_excluded BOOLEAN DEFAULT FALSE,

    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE OR REPLACE FUNCTION sync_household_snapshot(p_household_id UUID, p_year INT, p_month INT)
RETURNS UUID AS $$
DECLARE
    v_snapshot_id UUID;
    v_start_date TIMESTAMP WITH TIME ZONE := make_timestamptz(p_year, p_month, 1, 0, 0, 0);
    v_end_date TIMESTAMP WITH TIME ZONE := v_start_date + INTERVAL '1 month' - INTERVAL '1 second';
BEGIN
    -- 1. Get or Create Snapshot
    INSERT INTO finanzapp_household_snapshots (household_id, year, month)
    VALUES (p_household_id, p_year, p_month)
    ON CONFLICT (household_id, year, month) DO UPDATE
    SET updated_at = NOW()
    RETURNING id INTO v_snapshot_id;

    -- 2. Merge items (insert if not already copied)
    INSERT INTO finanzapp_household_items (
        snapshot_id, original_transaction_id, user_id, amount, type, description, category, date
    )
    SELECT
        v_snapshot_id, t.id, a.user_id, t.amount, t.type, t.description,
        COALESCE(b.category, t.category),
        t.date
    FROM finanzapp_transactions t
    JOIN finanzapp_accounts a ON t.account_id = a.id
    LEFT JOIN finanzapp_budgets b ON t.budget_id = b.id
    WHERE
      t.type IN ('income', 'expense')
      AND
      t.date BETWEEN v_start_date AND v_end_date
      AND (
          t.household_id = p_household_id
          OR
          (
              t.type = 'income'
              AND a.user_id IN (
                  SELECT user_a_id FROM finanzapp_households WHERE id = p_household_id
                  UNION
                  SELECT user_b_id FROM finanzapp_households WHERE id = p_household_id
              )
          )
      )
      AND NOT EXISTS (
          SELECT 1 FROM finanzapp_household_items existing
          WHERE existing.snapshot_id = v_snapshot_id
            AND existing.original_transaction_id = t.id
      );

    -- 3. Recalculate totals
    WITH sums AS (
        SELECT
            COALESCE(SUM(amount) FILTER (WHERE type = 'income' AND user_id = (SELECT user_a_id FROM finanzapp_households WHERE id = p_household_id)), 0) as inc_a,
            COALESCE(SUM(amount) FILTER (WHERE type = 'income' AND user_id = (SELECT user_b_id FROM finanzapp_households WHERE id = p_household_id)), 0) as inc_b,
            COALESCE(SUM(amount) FILTER (WHERE type = 'expense'), 0) as exp
        FROM finanzapp_household_items
        WHERE snapshot_id = v_snapshot_id AND is_excluded = FALSE
    )
    UPDATE finanzapp_household_snapshots
    SET
        total_income_a = (SELECT inc_a FROM sums),
        total_income_b = (SELECT inc_b FROM sums),
        total_expenses = (SELECT exp FROM sums),
        balance = ((SELECT inc_a FROM sums) + (SELECT inc_b FROM sums)) - (SELECT exp FROM sums),
        updated_at = NOW()
    WHERE id = v_snapshot_id;

    RETURN v_snapshot_id;
END;
$$ LANGUAGE plpgsql;
