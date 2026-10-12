-- Fix: trigger check_period_locked returned NEW (NULL) on DELETE, silently cancelling deletions.
-- It must return OLD on DELETE.

CREATE OR REPLACE FUNCTION check_period_locked() 
RETURNS TRIGGER AS $$
DECLARE
    txn_period_status TEXT;
BEGIN
    -- If period_id is set/changed (INSERT/UPDATE)
    IF (TG_OP = 'INSERT' AND NEW.period_id IS NOT NULL) OR 
       (TG_OP = 'UPDATE' AND (OLD.period_id IS DISTINCT FROM NEW.period_id OR NEW.period_id IS NOT NULL)) THEN
        
        SELECT status INTO txn_period_status FROM finanzapp_periods WHERE id = NEW.period_id;
        
        IF txn_period_status IN ('settled', 'locked') THEN
            RAISE EXCEPTION 'Cannot modify transactions in a settled or locked period.';
        END IF;
    END IF;

    -- If deleting, check old period
    IF TG_OP = 'DELETE' THEN
        IF OLD.period_id IS NOT NULL THEN
            SELECT status INTO txn_period_status FROM finanzapp_periods WHERE id = OLD.period_id;
             IF txn_period_status IN ('settled', 'locked') THEN
                RAISE EXCEPTION 'Cannot delete transactions in a settled or locked period.';
            END IF;
        END IF;
        RETURN OLD; -- <--- Critical Fix: Return OLD for DELETE
    END IF;

    RETURN NEW; -- <--- Return NEW for INSERT/UPDATE
END;
$$ LANGUAGE plpgsql;
