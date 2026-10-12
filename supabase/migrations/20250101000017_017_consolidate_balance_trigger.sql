-- 017 Consolidate the account-balance trigger to a single source of truth.
--
-- Across the project's history update_account_balance had several bodies: the v1
-- base (no flags), a refactor variant honoring only exclude_from_balance, and the
-- canonical migration-007 body honoring BOTH exclude_from_balance AND
-- paid_with_credit_card. This migration CREATE OR REPLACEs the function with the
-- canonical body and re-attaches the trigger so EVERY environment — fresh,
-- legacy, or production — converges on the same behavior. It introduces no new
-- balance rule beyond what migration 007 already defined.
--
-- The runner wraps this file in one transaction: NO BEGIN/COMMIT/ROLLBACK.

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

DROP TRIGGER IF EXISTS trigger_update_balance ON finanzapp_transactions;
CREATE TRIGGER trigger_update_balance
AFTER INSERT OR UPDATE OR DELETE ON finanzapp_transactions
FOR EACH ROW EXECUTE FUNCTION update_account_balance();
