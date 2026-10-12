-- Add paid_with_credit_card flag to transactions and update balance/tax logic

-- 1) Add column
ALTER TABLE finanzapp_transactions
ADD COLUMN IF NOT EXISTS paid_with_credit_card BOOLEAN DEFAULT FALSE;

-- 2) Update trigger function to respect both exclusion flags
CREATE OR REPLACE FUNCTION update_account_balance()
RETURNS TRIGGER AS $$
BEGIN
    -- Handle Insert
    IF TG_OP = 'INSERT' THEN
        -- Check Exclusion Flags
        IF NEW.exclude_from_balance = TRUE OR NEW.paid_with_credit_card = TRUE THEN
            RETURN NEW;
        END IF;

        -- Basic rule: Income adds, Expense/Transfer subtracts
        IF NEW.type = 'income' THEN
            UPDATE finanzapp_accounts SET balance = balance + NEW.amount WHERE id = NEW.account_id;
        ELSE
            UPDATE finanzapp_accounts SET balance = balance - NEW.amount WHERE id = NEW.account_id;

            -- If transfer, credit destination
            IF NEW.type = 'transfer' AND NEW.destination_account_id IS NOT NULL THEN
                UPDATE finanzapp_accounts SET balance = balance + NEW.amount WHERE id = NEW.destination_account_id;
            END IF;
        END IF;
        RETURN NEW;

    -- Handle Delete
    ELSIF TG_OP = 'DELETE' THEN
        -- Check Exclusion Flags
        IF OLD.exclude_from_balance = TRUE OR OLD.paid_with_credit_card = TRUE THEN
            RETURN OLD;
        END IF;

        IF OLD.type = 'income' THEN
            UPDATE finanzapp_accounts SET balance = balance - OLD.amount WHERE id = OLD.account_id;
        ELSE
            UPDATE finanzapp_accounts SET balance = balance + OLD.amount WHERE id = OLD.account_id;

            IF OLD.type = 'transfer' AND OLD.destination_account_id IS NOT NULL THEN
                UPDATE finanzapp_accounts SET balance = balance - OLD.amount WHERE id = OLD.destination_account_id;
            END IF;
        END IF;
        RETURN OLD;

    -- Handle Update (Revert OLD, Apply NEW)
    ELSIF TG_OP = 'UPDATE' THEN
        -- Revert OLD (if not excluded)
        IF OLD.exclude_from_balance = FALSE AND OLD.paid_with_credit_card = FALSE THEN
            IF OLD.type = 'income' THEN
                UPDATE finanzapp_accounts SET balance = balance - OLD.amount WHERE id = OLD.account_id;
            ELSE
                UPDATE finanzapp_accounts SET balance = balance + OLD.amount WHERE id = OLD.account_id;

                IF OLD.type = 'transfer' AND OLD.destination_account_id IS NOT NULL THEN
                    UPDATE finanzapp_accounts SET balance = balance - OLD.amount WHERE id = OLD.destination_account_id;
                END IF;
            END IF;
        END IF;

        -- Apply NEW (if not excluded)
        IF NEW.exclude_from_balance = FALSE AND NEW.paid_with_credit_card = FALSE THEN
            IF NEW.type = 'income' THEN
                UPDATE finanzapp_accounts SET balance = balance + NEW.amount WHERE id = NEW.account_id;
            ELSE
                UPDATE finanzapp_accounts SET balance = balance - NEW.amount WHERE id = NEW.account_id;

                IF NEW.type = 'transfer' AND NEW.destination_account_id IS NOT NULL THEN
                    UPDATE finanzapp_accounts SET balance = balance + NEW.amount WHERE id = NEW.destination_account_id;
                END IF;
            END IF;
        END IF;

        RETURN NEW;
    END IF;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- 3) Update calculate_tax_status so 'Consumos TC' is driven by paid_with_credit_card
CREATE OR REPLACE FUNCTION calculate_tax_status(p_user_id UUID, p_year INT)
RETURNS TABLE (
    year INT,
    gross_income NUMERIC,
    gross_assets NUMERIC,
    cc_consumption NUMERIC,
    total_purchases NUMERIC,
    total_consignments NUMERIC
) AS $$
DECLARE
    v_start_date TIMESTAMP WITH TIME ZONE := make_timestamptz(p_year, 1, 1, 0, 0, 0);
    v_end_date TIMESTAMP WITH TIME ZONE := make_timestamptz(p_year, 12, 31, 23, 59, 59);
BEGIN
    RETURN QUERY
    SELECT 
        p_year,
        COALESCE((
            SELECT SUM(amount)
            FROM finanzapp_transactions t
            JOIN finanzapp_accounts a ON t.account_id = a.id
            WHERE a.user_id = p_user_id
              AND t.type = 'income'
              AND t.date BETWEEN v_start_date AND v_end_date
              AND COALESCE(t.is_internal_transfer, false) = false
        ), 0) AS gross_income,

        COALESCE((
            SELECT SUM(balance)
            FROM finanzapp_accounts
            WHERE user_id = p_user_id
        ), 0) AS gross_assets,

        COALESCE((
            SELECT SUM(t.amount)
            FROM finanzapp_transactions t
            JOIN finanzapp_accounts a ON t.account_id = a.id
            WHERE a.user_id = p_user_id
              AND t.type = 'expense'
              AND t.paid_with_credit_card = TRUE
              AND t.date BETWEEN v_start_date AND v_end_date
        ), 0) AS cc_consumption,

        COALESCE((
            SELECT SUM(t.amount)
            FROM finanzapp_transactions t
            JOIN finanzapp_accounts a ON t.account_id = a.id
            WHERE a.user_id = p_user_id
              AND t.type = 'expense'
              AND t.date BETWEEN v_start_date AND v_end_date
              AND COALESCE(t.is_internal_transfer, false) = false
        ), 0) AS total_purchases,

        COALESCE((
            SELECT SUM(t.amount)
            FROM finanzapp_transactions t
            JOIN finanzapp_accounts a ON t.account_id = a.id
            WHERE a.user_id = p_user_id
              AND t.type = 'income'
              AND t.date BETWEEN v_start_date AND v_end_date
              AND COALESCE(t.is_internal_transfer, false) = false
        ), 0) AS total_consignments;
END;
$$ LANGUAGE plpgsql;
