-- 000 Baseline schema: the foundation a fresh database starts from.
--
-- The numbered migrations 001..015 are incremental ALTERs that ASSUME a
-- pre-existing base schema; historically that base lived only in the db/sql
-- dumps (schema.sql, refactor/automation dumps) and was applied by hand. This
-- migration absorbs that base so the schema is reproducible from the numbered
-- set alone.
--
-- It is fully idempotent (CREATE TABLE IF NOT EXISTS, CREATE OR REPLACE
-- FUNCTION, guarded triggers) so that baselining an existing production database
-- at this version is a safe no-op. The runner wraps this file in one
-- transaction, so it contains NO BEGIN/COMMIT/ROLLBACK and no statement that
-- cannot run inside a transaction block.

-- Extensions (uuid_generate_v4 / gen_random_uuid used by later objects).
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Users
CREATE TABLE IF NOT EXISTS finanzapp_users (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    email TEXT UNIQUE NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    full_name TEXT
);

-- Households
CREATE TABLE IF NOT EXISTS finanzapp_households (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_a_id UUID REFERENCES finanzapp_users(id) NOT NULL,
    user_b_id UUID REFERENCES finanzapp_users(id),
    status TEXT CHECK (status IN ('pending', 'active', 'closed')) DEFAULT 'pending',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    closed_at TIMESTAMP WITH TIME ZONE,

    CONSTRAINT check_users_different CHECK (user_a_id <> user_b_id)
);

-- Accounts
CREATE TABLE IF NOT EXISTS finanzapp_accounts (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID REFERENCES finanzapp_users(id) NOT NULL,
    name TEXT NOT NULL,
    type TEXT CHECK (type IN ('cash', 'savings', 'credit', 'investment')),
    balance NUMERIC(15, 2) DEFAULT 0.00,
    currency TEXT DEFAULT 'USD',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Periods
CREATE TABLE IF NOT EXISTS finanzapp_periods (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    household_id UUID REFERENCES finanzapp_households(id) NOT NULL,
    year INT NOT NULL,
    month INT NOT NULL,
    start_date DATE NOT NULL,
    end_date DATE NOT NULL,
    status TEXT CHECK (status IN ('open', 'settled', 'locked')) DEFAULT 'open',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),

    CONSTRAINT unique_period_per_household UNIQUE (household_id, year, month)
);

-- Transactions. exclude_from_balance is included here (not in a later capture)
-- because migration 007 references it; on a fresh apply 007 (v7) runs long
-- before the refactor capture (v16), so the column must already exist.
CREATE TABLE IF NOT EXISTS finanzapp_transactions (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    account_id UUID REFERENCES finanzapp_accounts(id) NOT NULL,

    amount NUMERIC(15, 2) NOT NULL,
    CONSTRAINT check_amount_positive CHECK (amount > 0),

    type TEXT CHECK (type IN ('income', 'expense', 'transfer')) NOT NULL,
    category TEXT NOT NULL,
    description TEXT,
    date TIMESTAMP WITH TIME ZONE NOT NULL,

    context TEXT CHECK (context IN ('personal', 'household')) NOT NULL DEFAULT 'personal',
    household_id UUID REFERENCES finanzapp_households(id),

    period_id UUID REFERENCES finanzapp_periods(id),

    destination_account_id UUID REFERENCES finanzapp_accounts(id),

    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),

    exclude_from_balance BOOLEAN DEFAULT FALSE,

    CONSTRAINT check_household_context CHECK (
        (context = 'personal') OR
        (context = 'household' AND household_id IS NOT NULL)
    ),
    CONSTRAINT check_transfer_destination CHECK (
        (type != 'transfer') OR (type = 'transfer' AND destination_account_id IS NOT NULL)
    ),
    CONSTRAINT check_transfer_self CHECK (
        account_id <> destination_account_id
    )
);

-- Settlements
CREATE TABLE IF NOT EXISTS finanzapp_settlements (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    period_id UUID REFERENCES finanzapp_periods(id) NOT NULL UNIQUE,

    total_income_a NUMERIC(15, 2) NOT NULL,
    total_income_b NUMERIC(15, 2) NOT NULL,
    total_household_expenses NUMERIC(15, 2) NOT NULL,

    proportion_a NUMERIC(5, 4) NOT NULL,
    proportion_b NUMERIC(5, 4) NOT NULL,

    responsibility_a NUMERIC(15, 2) NOT NULL,
    responsibility_b NUMERIC(15, 2) NOT NULL,

    paid_a NUMERIC(15, 2) NOT NULL,
    paid_b NUMERIC(15, 2) NOT NULL,

    delta_a NUMERIC(15, 2) NOT NULL,
    delta_b NUMERIC(15, 2) NOT NULL,

    debtor_user_id UUID REFERENCES finanzapp_users(id),
    creditor_user_id UUID REFERENCES finanzapp_users(id),
    amount_due NUMERIC(15, 2) NOT NULL CHECK (amount_due >= 0),

    status TEXT CHECK (status IN ('pending', 'paid', 'confirmed')) DEFAULT 'pending',
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),

    CONSTRAINT check_proportions_sum CHECK (
        (proportion_a + proportion_b) BETWEEN 0.9999 AND 1.0001
    ),
    CONSTRAINT check_debtor_creditor_different CHECK (
        (debtor_user_id IS NULL AND creditor_user_id IS NULL) OR
        (debtor_user_id <> creditor_user_id)
    )
);

-- Budgets (base shape; goal/recurrence columns are added by the 016 capture).
CREATE TABLE IF NOT EXISTS finanzapp_budgets (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID REFERENCES finanzapp_users(id) NOT NULL,
    category TEXT NOT NULL,
    amount NUMERIC(15, 2) NOT NULL,
    period TEXT CHECK (period IN ('monthly', 'yearly')),
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Budget configs base table. Migration 003 ALTERs this (split_method) before the
-- refactor capture runs, so its base shape must exist in the baseline.
CREATE TABLE IF NOT EXISTS finanzapp_budget_configs (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    household_id UUID REFERENCES finanzapp_households(id),
    user_id UUID REFERENCES finanzapp_users(id),
    income_a NUMERIC(15, 2) DEFAULT 0,
    income_b NUMERIC(15, 2) DEFAULT 0,
    personal_income NUMERIC(15, 2) DEFAULT 0,
    pct_expense INT DEFAULT 50,
    pct_savings INT DEFAULT 30,
    pct_investment INT DEFAULT 20,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    CONSTRAINT unique_household_config UNIQUE (household_id),
    CONSTRAINT unique_user_config UNIQUE (user_id)
);

-- Household snapshots. Migration 015 re-creates these idempotently, but migration
-- 005 ALTERs finanzapp_household_items (re-points its original_transaction_id FK
-- to ON DELETE CASCADE) at v5, long before v15, so the tables must already exist.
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
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),

    -- Table-level UNIQUE matching db/sql/refactor_schema.sql (auto-named _key).
    UNIQUE (household_id, year, month)
);

-- Named unique index matching migration 015 (idempotent re-create there).
CREATE UNIQUE INDEX IF NOT EXISTS idx_finanzapp_household_snapshots_household_year_month
ON finanzapp_household_snapshots (household_id, year, month);

-- The original_transaction_id FK is defined inline so it gets the auto-generated
-- name finanzapp_household_items_original_transaction_id_fkey that migration 005
-- drops and re-adds with ON DELETE CASCADE.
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

-- Recurring payments base table. Migration 008 ALTERs this (context/household_id/
-- budget_id) before the refactor capture runs, so its base shape must exist here.
CREATE TABLE IF NOT EXISTS finanzapp_recurring_payments (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    user_id UUID REFERENCES finanzapp_users(id) NOT NULL,
    account_id UUID REFERENCES finanzapp_accounts(id) NOT NULL,
    category TEXT NOT NULL,
    description TEXT,
    amount NUMERIC(15, 2) NOT NULL,
    frequency TEXT CHECK (frequency IN ('monthly', 'weekly', 'yearly')) NOT NULL DEFAULT 'monthly',
    start_date DATE NOT NULL,
    next_execution_date DATE NOT NULL,
    last_executed_at TIMESTAMP WITH TIME ZONE,
    is_auto_confirm BOOLEAN DEFAULT FALSE,
    is_active BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- ==========================================
-- Base triggers and functions
-- ==========================================

-- 1. Single active household per user
CREATE OR REPLACE FUNCTION check_single_active_household()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.status = 'active' THEN
        IF EXISTS (
            SELECT 1 FROM finanzapp_households
            WHERE status = 'active'
            AND id <> NEW.id
            AND (user_a_id = NEW.user_a_id OR user_b_id = NEW.user_a_id OR user_a_id = NEW.user_b_id OR user_b_id = NEW.user_b_id)
        ) THEN
            RAISE EXCEPTION 'User is already part of another active household.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_single_active_household ON finanzapp_households;
CREATE TRIGGER trigger_single_active_household
BEFORE INSERT OR UPDATE ON finanzapp_households
FOR EACH ROW EXECUTE FUNCTION check_single_active_household();

-- 2. Prevent modifications to locked/settled periods
CREATE OR REPLACE FUNCTION check_period_locked()
RETURNS TRIGGER AS $$
DECLARE
    txn_period_status TEXT;
BEGIN
    IF (TG_OP = 'INSERT' AND NEW.period_id IS NOT NULL) OR
       (TG_OP = 'UPDATE' AND (OLD.period_id IS DISTINCT FROM NEW.period_id OR NEW.period_id IS NOT NULL)) THEN

        SELECT status INTO txn_period_status FROM finanzapp_periods WHERE id = NEW.period_id;

        IF txn_period_status IN ('settled', 'locked') THEN
            RAISE EXCEPTION 'Cannot modify transactions in a settled or locked period.';
        END IF;
    END IF;

    IF TG_OP = 'DELETE' THEN
        IF OLD.period_id IS NOT NULL THEN
            SELECT status INTO txn_period_status FROM finanzapp_periods WHERE id = OLD.period_id;
            IF txn_period_status IN ('settled', 'locked') THEN
                RAISE EXCEPTION 'Cannot delete transactions in a settled or locked period.';
            END IF;
        END IF;
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_check_period_locked ON finanzapp_transactions;
CREATE TRIGGER trigger_check_period_locked
BEFORE INSERT OR UPDATE OR DELETE ON finanzapp_transactions
FOR EACH ROW EXECUTE FUNCTION check_period_locked();

-- 3. Maintain account balance (base v1 body; superseded by migration 017).
CREATE OR REPLACE FUNCTION update_account_balance()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.type = 'income' THEN
            UPDATE finanzapp_accounts SET balance = balance + NEW.amount WHERE id = NEW.account_id;
        ELSE
            UPDATE finanzapp_accounts SET balance = balance - NEW.amount WHERE id = NEW.account_id;
            IF NEW.type = 'transfer' AND NEW.destination_account_id IS NOT NULL THEN
                UPDATE finanzapp_accounts SET balance = balance + NEW.amount WHERE id = NEW.destination_account_id;
            END IF;
        END IF;
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        IF OLD.type = 'income' THEN
            UPDATE finanzapp_accounts SET balance = balance - OLD.amount WHERE id = OLD.account_id;
        ELSE
            UPDATE finanzapp_accounts SET balance = balance + OLD.amount WHERE id = OLD.account_id;
            IF OLD.type = 'transfer' AND OLD.destination_account_id IS NOT NULL THEN
                UPDATE finanzapp_accounts SET balance = balance - OLD.amount WHERE id = OLD.destination_account_id;
            END IF;
        END IF;
        RETURN OLD;
    ELSIF TG_OP = 'UPDATE' THEN
        IF OLD.type = 'income' THEN
            UPDATE finanzapp_accounts SET balance = balance - OLD.amount WHERE id = OLD.account_id;
        ELSE
            UPDATE finanzapp_accounts SET balance = balance + OLD.amount WHERE id = OLD.account_id;
            IF OLD.type = 'transfer' AND OLD.destination_account_id IS NOT NULL THEN
                UPDATE finanzapp_accounts SET balance = balance - OLD.amount WHERE id = OLD.destination_account_id;
            END IF;
        END IF;

        IF NEW.type = 'income' THEN
            UPDATE finanzapp_accounts SET balance = balance + NEW.amount WHERE id = NEW.account_id;
        ELSE
            UPDATE finanzapp_accounts SET balance = balance - NEW.amount WHERE id = NEW.account_id;
            IF NEW.type = 'transfer' AND NEW.destination_account_id IS NOT NULL THEN
                UPDATE finanzapp_accounts SET balance = balance + NEW.amount WHERE id = NEW.destination_account_id;
            END IF;
        END IF;
        RETURN NEW;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_update_balance ON finanzapp_transactions;
CREATE TRIGGER trigger_update_balance
AFTER INSERT OR UPDATE OR DELETE ON finanzapp_transactions
FOR EACH ROW EXECUTE FUNCTION update_account_balance();

-- 4. Validate transfer ownership
CREATE OR REPLACE FUNCTION check_transfer_ownership()
RETURNS TRIGGER AS $$
DECLARE
    origin_user_id UUID;
    dest_user_id UUID;
BEGIN
    IF NEW.type = 'transfer' THEN
        SELECT user_id INTO origin_user_id FROM finanzapp_accounts WHERE id = NEW.account_id;
        SELECT user_id INTO dest_user_id FROM finanzapp_accounts WHERE id = NEW.destination_account_id;

        IF origin_user_id <> dest_user_id THEN
            RAISE EXCEPTION 'Personal transfers must be between accounts of the same user.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_check_transfer_ownership ON finanzapp_transactions;
CREATE TRIGGER trigger_check_transfer_ownership
BEFORE INSERT OR UPDATE ON finanzapp_transactions
FOR EACH ROW EXECUTE FUNCTION check_transfer_ownership();

-- 5. Household membership validation
CREATE OR REPLACE FUNCTION check_household_membership()
RETURNS TRIGGER AS $$
DECLARE
    acc_user_id UUID;
    household_user_a UUID;
    household_user_b UUID;
BEGIN
    IF NEW.context = 'household' THEN
        SELECT user_id INTO acc_user_id
        FROM finanzapp_accounts
        WHERE id = NEW.account_id;

        SELECT user_a_id, user_b_id
        INTO household_user_a, household_user_b
        FROM finanzapp_households
        WHERE id = NEW.household_id;

        IF acc_user_id IS NULL THEN
            RAISE EXCEPTION 'Account does not exist.';
        END IF;

        IF acc_user_id <> household_user_a
           AND acc_user_id <> household_user_b THEN
            RAISE EXCEPTION 'Account owner is not a member of this household.';
        END IF;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_check_household_membership ON finanzapp_transactions;
CREATE TRIGGER trigger_check_household_membership
BEFORE INSERT OR UPDATE ON finanzapp_transactions
FOR EACH ROW EXECUTE FUNCTION check_household_membership();

-- 6. Period coherence
CREATE OR REPLACE FUNCTION check_period_household_coherence()
RETURNS TRIGGER AS $$
DECLARE
    period_household UUID;
BEGIN
    IF NEW.period_id IS NOT NULL THEN
        SELECT household_id
        INTO period_household
        FROM finanzapp_periods
        WHERE id = NEW.period_id;

        IF period_household IS NULL THEN
            RAISE EXCEPTION 'Referenced period does not exist.';
        END IF;

        IF NEW.household_id IS NULL THEN
            RAISE EXCEPTION 'Transaction linked to a period must reference the household of that period.';
        END IF;

        IF period_household <> NEW.household_id THEN
            RAISE EXCEPTION 'Period does not belong to the specified household.';
        END IF;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trigger_check_period_household_coherence ON finanzapp_transactions;
CREATE TRIGGER trigger_check_period_household_coherence
BEFORE INSERT OR UPDATE ON finanzapp_transactions
FOR EACH ROW EXECUTE FUNCTION check_period_household_coherence();

-- Base indexes
CREATE INDEX IF NOT EXISTS idx_transactions_account ON finanzapp_transactions(account_id);
CREATE INDEX IF NOT EXISTS idx_transactions_household ON finanzapp_transactions(household_id);
CREATE INDEX IF NOT EXISTS idx_transactions_period ON finanzapp_transactions(period_id);
CREATE INDEX IF NOT EXISTS idx_transactions_date ON finanzapp_transactions(date);
CREATE INDEX IF NOT EXISTS idx_periods_household_year_month ON finanzapp_periods(household_id, year, month);
CREATE INDEX IF NOT EXISTS idx_transactions_household_period ON finanzapp_transactions(household_id, period_id);
