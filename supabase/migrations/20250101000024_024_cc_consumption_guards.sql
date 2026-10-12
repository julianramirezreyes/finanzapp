-- 024 Exclude internal/excluded credit-card expenses from cc_consumption.
--
-- The cc_consumption aggregate of calculate_tax_status summed every expense with
-- paid_with_credit_card=TRUE, without the is_internal_transfer / exclude_from_balance
-- guards that total_purchases already carries (added in 022). A credit-card expense
-- flagged as an internal transfer or excluded from balance therefore inflated the
-- DIAN consumo figure. This CREATE OR REPLACEs the deployed function with the 023
-- body copied VERBATIM (Bogota fiscal-year boundaries unchanged) and adds ONLY the
-- two guards to the cc_consumption subquery so it matches total_purchases.
--
-- The runner wraps this file in one transaction: NO BEGIN/COMMIT/ROLLBACK.

CREATE OR REPLACE FUNCTION calculate_tax_status(p_user_id uuid, p_year integer)
RETURNS TABLE(year integer, gross_income numeric, gross_assets numeric, cc_consumption numeric, total_purchases numeric, total_consignments numeric)
LANGUAGE plpgsql
AS $function$
DECLARE
    v_start_date TIMESTAMP WITH TIME ZONE := make_timestamptz(p_year, 1, 1, 0, 0, 0, 'America/Bogota');
    v_end_date TIMESTAMP WITH TIME ZONE := make_timestamptz(p_year, 12, 31, 23, 59, 59, 'America/Bogota');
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
              AND COALESCE(t.is_internal_transfer, false) = false
              AND COALESCE(t.exclude_from_balance, false) = false
        ), 0) AS cc_consumption,

        COALESCE((
            SELECT SUM(t.amount)
            FROM finanzapp_transactions t
            JOIN finanzapp_accounts a ON t.account_id = a.id
            WHERE a.user_id = p_user_id
              AND t.type = 'expense'
              AND t.date BETWEEN v_start_date AND v_end_date
              AND COALESCE(t.is_internal_transfer, false) = false
              AND COALESCE(t.exclude_from_balance, false) = false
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
$function$;
