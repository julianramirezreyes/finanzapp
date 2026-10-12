-- Migration: Core Hardening (Audit & Triggers)

-- 1. Drop the restrictive trigger that prevents edits
DROP TRIGGER IF EXISTS trigger_forbid_critical_transaction_updates ON finanzapp_transactions;
DROP FUNCTION IF EXISTS forbid_critical_transaction_updates;

-- 2. Create Audit Log Table
CREATE TABLE IF NOT EXISTS finanzapp_transaction_audit_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    transaction_id UUID NOT NULL,
    action TEXT NOT NULL CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
    old_data JSONB,
    new_data JSONB,
    changed_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    changed_by UUID -- Nullable, populated by app if needed, or null for trigger
);

CREATE INDEX IF NOT EXISTS idx_audit_transaction_id ON finanzapp_transaction_audit_log(transaction_id);

-- 3. Create Audit Trigger Function
CREATE OR REPLACE FUNCTION audit_transaction_changes()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO finanzapp_transaction_audit_log (transaction_id, action, new_data)
        VALUES (NEW.id, 'INSERT', row_to_json(NEW));
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        INSERT INTO finanzapp_transaction_audit_log (transaction_id, action, old_data, new_data)
        VALUES (NEW.id, 'UPDATE', row_to_json(OLD), row_to_json(NEW));
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO finanzapp_transaction_audit_log (transaction_id, action, old_data)
        VALUES (OLD.id, 'DELETE', row_to_json(OLD));
        RETURN OLD;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

-- 4. Apply Audit Trigger
DROP TRIGGER IF EXISTS trigger_audit_transaction ON finanzapp_transactions;
CREATE TRIGGER trigger_audit_transaction
AFTER INSERT OR UPDATE OR DELETE ON finanzapp_transactions
FOR EACH ROW EXECUTE FUNCTION audit_transaction_changes();
