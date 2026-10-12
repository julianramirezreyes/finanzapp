-- Reverts 20250101000028_fz_error_codes: restores the default P0001 ERRCODE.
-- Manual use only (never auto-run), after a backup. Safe: same logic/messages, ERRCODE removed.
-- Do this BEFORE relying on FZ4xx codes in clients; clients mapping FZ423/FZ409 would then see P0001.

set lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.check_single_active_household()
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

CREATE OR REPLACE FUNCTION public.check_period_locked()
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
