-- 023 Derive calculate_tax_status fiscal-year boundaries in America/Bogota.
--
-- 022 computed v_start_date/v_end_date with make_timestamptz WITHOUT an explicit
-- timezone, so the boundaries bound to the session TimeZone (UTC in most
-- deployments). The Go fiscal-year window (tax_service.go) now uses America/Bogota,
-- so a transaction at 2025-12-31 23:30 Bogota (= 2026-01-01 04:30 UTC) was counted
-- in 2025 by Go but dropped by SQL — Go and SQL disagreed on the year. This CREATE
-- OR REPLACEs the deployed function body, passing 'America/Bogota' as the 7th arg of
-- make_timestamptz so the BETWEEN range matches Go exactly. Function body only; the
-- aggregates (including the 022 exclude_from_balance guard on total_purchases) are
-- copied verbatim from 022 and ONLY the two boundary expressions change.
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
