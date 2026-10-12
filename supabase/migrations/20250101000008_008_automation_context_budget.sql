-- Add context/budget linkage to recurring payments and ensure generated transactions respect it

-- 1) Extend recurring payments table
ALTER TABLE finanzapp_recurring_payments
ADD COLUMN IF NOT EXISTS context TEXT NOT NULL DEFAULT 'personal',
ADD COLUMN IF NOT EXISTS household_id UUID NULL,
ADD COLUMN IF NOT EXISTS budget_id UUID NULL;

-- 2) Update execute function to include context/household/budget and auto-assign/create period for household
CREATE OR REPLACE FUNCTION execute_recurring_payment(p_payment_id UUID)
RETURNS UUID AS $$
DECLARE
    v_payment RECORD;
    v_new_txn_id UUID;
    v_next_date DATE;
    v_period_id UUID;
    v_year INT;
    v_month INT;
    v_start_date TIMESTAMP WITH TIME ZONE;
    v_end_date TIMESTAMP WITH TIME ZONE;
    v_budget_category TEXT;
BEGIN
    -- 1. Lock payment row for update
    SELECT * INTO v_payment
    FROM finanzapp_recurring_payments
    WHERE id = p_payment_id AND is_active = TRUE
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Recurring payment not found or inactive.';
    END IF;

    -- 2. Idempotency Check: Is it time?
    IF v_payment.next_execution_date > CURRENT_DATE THEN
        RAISE EXCEPTION 'Payment is not due yet. Next execution: %', v_payment.next_execution_date;
    END IF;

    -- 3) Resolve budget category (optional)
    IF v_payment.budget_id IS NOT NULL THEN
        SELECT category INTO v_budget_category
        FROM finanzapp_budgets
        WHERE id = v_payment.budget_id;
    END IF;

    -- 4) For household context, find or create the period for the execution month
    v_period_id := NULL;
    IF v_payment.context = 'household' AND v_payment.household_id IS NOT NULL THEN
        v_year := EXTRACT(YEAR FROM CURRENT_DATE);
        v_month := EXTRACT(MONTH FROM CURRENT_DATE);

        SELECT id INTO v_period_id
        FROM finanzapp_periods
        WHERE household_id = v_payment.household_id AND year = v_year AND month = v_month
        LIMIT 1;

        IF v_period_id IS NULL THEN
            v_start_date := make_timestamptz(v_year, v_month, 1, 0, 0, 0);
            v_end_date := (v_start_date + INTERVAL '1 month' - INTERVAL '1 second');
            v_period_id := uuid_generate_v4();

            INSERT INTO finanzapp_periods (id, household_id, year, month, start_date, end_date, status, created_at)
            VALUES (v_period_id, v_payment.household_id, v_year, v_month, v_start_date, v_end_date, 'open', NOW());
        END IF;
    END IF;

    -- 5. Create Transaction
    INSERT INTO finanzapp_transactions (
        account_id, amount, type, category, description, date, context,
        household_id, period_id, budget_id
    ) VALUES (
        v_payment.account_id,
        v_payment.amount,
        'expense',
        COALESCE(v_budget_category, v_payment.category),
        COALESCE(v_payment.description, 'Pago Automático'),
        NOW(),
        v_payment.context,
        v_payment.household_id,
        v_period_id,
        v_payment.budget_id
    ) RETURNING id INTO v_new_txn_id;

    -- 6. Calculate Next Date
    IF v_payment.frequency = 'monthly' THEN
        v_next_date := v_payment.next_execution_date + INTERVAL '1 month';
    ELSIF v_payment.frequency = 'weekly' THEN
        v_next_date := v_payment.next_execution_date + INTERVAL '1 week';
    ELSIF v_payment.frequency = 'yearly' THEN
        v_next_date := v_payment.next_execution_date + INTERVAL '1 year';
    ELSE
         v_next_date := v_payment.next_execution_date + INTERVAL '1 month';
    END IF;

    -- 7. Update Recurring Payment State
    UPDATE finanzapp_recurring_payments
    SET next_execution_date = v_next_date,
        last_executed_at = NOW()
    WHERE id = p_payment_id;

    RETURN v_new_txn_id;
END;
$$ LANGUAGE plpgsql;
