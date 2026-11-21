-- ============================================================
-- MIGRATION 007: Cross-Workspace Person Reference Integrity
-- Enforce workspace isolation across all person references
-- in financial, shared, and ledger child entities.
-- ============================================================

-- 1. Transaction Parties: verify person belongs to the transaction's workspace
CREATE OR REPLACE FUNCTION check_transaction_party_workspace()
RETURNS TRIGGER AS $$
DECLARE
    txn_ws UUID;
    person_ws UUID;
BEGIN
    SELECT workspace_id INTO txn_ws FROM ledger_transactions WHERE id = NEW.transaction_id;
    IF txn_ws IS NULL THEN
        RAISE EXCEPTION 'Transaction % not found', NEW.transaction_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    SELECT workspace_id INTO person_ws FROM persons WHERE id = NEW.person_id;
    IF person_ws IS NULL THEN
        RAISE EXCEPTION 'Person % not found', NEW.person_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    IF txn_ws != person_ws THEN
        RAISE EXCEPTION 'Cross-workspace reference rejected: person % (workspace %) does not belong to transaction workspace %',
            NEW.person_id, person_ws, txn_ws
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_check_txn_party_workspace ON transaction_parties;
CREATE TRIGGER trg_check_txn_party_workspace
    BEFORE INSERT OR UPDATE ON transaction_parties
    FOR EACH ROW EXECUTE FUNCTION check_transaction_party_workspace();

-- 2. Expense Participants: verify person belongs to the shared expense's workspace
CREATE OR REPLACE FUNCTION check_expense_participant_workspace()
RETURNS TRIGGER AS $$
DECLARE
    expense_ws UUID;
    person_ws UUID;
BEGIN
    SELECT workspace_id INTO expense_ws FROM shared_expenses WHERE id = NEW.shared_expense_id;
    IF expense_ws IS NULL THEN
        RAISE EXCEPTION 'Shared expense % not found', NEW.shared_expense_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    SELECT workspace_id INTO person_ws FROM persons WHERE id = NEW.person_id;
    IF person_ws IS NULL THEN
        RAISE EXCEPTION 'Person % not found', NEW.person_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    IF expense_ws != person_ws THEN
        RAISE EXCEPTION 'Cross-workspace reference rejected: person % (workspace %) does not belong to shared expense workspace %',
            NEW.person_id, person_ws, expense_ws
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_check_expense_participant_workspace ON expense_participants;
CREATE TRIGGER trg_check_expense_participant_workspace
    BEFORE INSERT OR UPDATE ON expense_participants
    FOR EACH ROW EXECUTE FUNCTION check_expense_participant_workspace();

-- 3. Recurring Bill Members: verify person belongs to the recurring bill's workspace
CREATE OR REPLACE FUNCTION check_recurring_bill_member_workspace()
RETURNS TRIGGER AS $$
DECLARE
    bill_ws UUID;
    person_ws UUID;
BEGIN
    SELECT workspace_id INTO bill_ws FROM recurring_bills WHERE id = NEW.bill_id;
    IF bill_ws IS NULL THEN
        RAISE EXCEPTION 'Recurring bill % not found', NEW.bill_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    SELECT workspace_id INTO person_ws FROM persons WHERE id = NEW.person_id;
    IF person_ws IS NULL THEN
        RAISE EXCEPTION 'Person % not found', NEW.person_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    IF bill_ws != person_ws THEN
        RAISE EXCEPTION 'Cross-workspace reference rejected: person % (workspace %) does not belong to recurring bill workspace %',
            NEW.person_id, person_ws, bill_ws
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_check_recurring_bill_member_workspace ON recurring_bill_members;
CREATE TRIGGER trg_check_recurring_bill_member_workspace
    BEFORE INSERT OR UPDATE ON recurring_bill_members
    FOR EACH ROW EXECUTE FUNCTION check_recurring_bill_member_workspace();

-- 4. Settlements: verify both from_person and to_person belong to the settlement workspace
CREATE OR REPLACE FUNCTION check_settlement_persons_workspace()
RETURNS TRIGGER AS $$
DECLARE
    from_ws UUID;
    to_ws UUID;
BEGIN
    SELECT workspace_id INTO from_ws FROM persons WHERE id = NEW.from_person_id;
    IF from_ws IS NULL THEN
        RAISE EXCEPTION 'Person % not found', NEW.from_person_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    IF from_ws != NEW.workspace_id THEN
        RAISE EXCEPTION 'Cross-workspace reference rejected: from_person % (workspace %) does not belong to settlement workspace %',
            NEW.from_person_id, from_ws, NEW.workspace_id
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT workspace_id INTO to_ws FROM persons WHERE id = NEW.to_person_id;
    IF to_ws IS NULL THEN
        RAISE EXCEPTION 'Person % not found', NEW.to_person_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    IF to_ws != NEW.workspace_id THEN
        RAISE EXCEPTION 'Cross-workspace reference rejected: to_person % (workspace %) does not belong to settlement workspace %',
            NEW.to_person_id, to_ws, NEW.workspace_id
            USING ERRCODE = 'check_violation';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_check_settlement_persons_workspace ON settlements;
CREATE TRIGGER trg_check_settlement_persons_workspace
    BEFORE INSERT OR UPDATE ON settlements
    FOR EACH ROW EXECUTE FUNCTION check_settlement_persons_workspace();

-- 5. Persons: prevent transferring a person across workspaces while financial references exist
CREATE OR REPLACE FUNCTION check_person_workspace_immutable()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.workspace_id != OLD.workspace_id THEN
        IF EXISTS (
            SELECT 1 FROM transaction_parties tp
            JOIN ledger_transactions lt ON tp.transaction_id = lt.id
            WHERE tp.person_id = OLD.id AND lt.workspace_id = OLD.workspace_id
        ) OR EXISTS (
            SELECT 1 FROM expense_participants ep
            JOIN shared_expenses se ON ep.shared_expense_id = se.id
            WHERE ep.person_id = OLD.id AND se.workspace_id = OLD.workspace_id
        ) OR EXISTS (
            SELECT 1 FROM recurring_bill_members rbm
            JOIN recurring_bills rb ON rbm.bill_id = rb.id
            WHERE rbm.person_id = OLD.id AND rb.workspace_id = OLD.workspace_id
        ) OR EXISTS (
            SELECT 1 FROM settlements s
            WHERE (s.from_person_id = OLD.id OR s.to_person_id = OLD.id) AND s.workspace_id = OLD.workspace_id
        ) THEN
            RAISE EXCEPTION 'Cannot transfer person % across workspaces while active financial references exist', OLD.id
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp;

DROP TRIGGER IF EXISTS trg_check_person_workspace_immutable ON persons;
CREATE TRIGGER trg_check_person_workspace_immutable
    BEFORE UPDATE OF workspace_id ON persons
    FOR EACH ROW EXECUTE FUNCTION check_person_workspace_immutable();

-- 6. Permissions: grant execute to unprivileged application role if present
DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        GRANT EXECUTE ON FUNCTION check_transaction_party_workspace() TO udharbook_app;
        GRANT EXECUTE ON FUNCTION check_expense_participant_workspace() TO udharbook_app;
        GRANT EXECUTE ON FUNCTION check_recurring_bill_member_workspace() TO udharbook_app;
        GRANT EXECUTE ON FUNCTION check_settlement_persons_workspace() TO udharbook_app;
        GRANT EXECUTE ON FUNCTION check_person_workspace_immutable() TO udharbook_app;
    END IF;
END $$;
