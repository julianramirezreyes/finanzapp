-- FinanzApp custom SQLSTATE codes for guard triggers (T7.1).
--   check_period_locked            -> FZ423 (period closed: settled/locked)
--   check_single_active_household  -> FZ409 (conflict: already in an active household)
-- Logic and messages are IDENTICAL to the previous bodies (006 / 000); only ERRCODE is added.
-- Go-compat: Go's mapDBError only maps 23514/23505/23503/23502 and returns 500 for anything
-- else, and these triggers previously raised P0001 (also unmapped -> 500). Go's period guard
-- pre-checks in the service layer, so behavior through Go is unchanged.
-- CREATE OR REPLACE keeps the existing ACL (EXECUTE revoked by 027) and the trigger bindings.
-- Idempotent. Applies to public.finanzapp_* objects only.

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
            RAISE EXCEPTION 'User is already part of another active household.' USING ERRCODE = 'FZ409';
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
    -- If period_id is set/changed (INSERT/UPDATE)
    IF (TG_OP = 'INSERT' AND NEW.period_id IS NOT NULL) OR
       (TG_OP = 'UPDATE' AND (OLD.period_id IS DISTINCT FROM NEW.period_id OR NEW.period_id IS NOT NULL)) THEN

        SELECT status INTO txn_period_status FROM finanzapp_periods WHERE id = NEW.period_id;

        IF txn_period_status IN ('settled', 'locked') THEN
            RAISE EXCEPTION 'Cannot modify transactions in a settled or locked period.' USING ERRCODE = 'FZ423';
        END IF;
    END IF;

    -- If deleting, check old period
    IF TG_OP = 'DELETE' THEN
        IF OLD.period_id IS NOT NULL THEN
            SELECT status INTO txn_period_status FROM finanzapp_periods WHERE id = OLD.period_id;
            IF txn_period_status IN ('settled', 'locked') THEN
                RAISE EXCEPTION 'Cannot delete transactions in a settled or locked period.' USING ERRCODE = 'FZ423';
            END IF;
        END IF;
        RETURN OLD; -- Critical (migration 006): return OLD for DELETE
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
