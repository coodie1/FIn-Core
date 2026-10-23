-- ============================================================
-- MIGRATION 006: Commit-Safe Per-Workspace Sync Versioning
-- ============================================================

-- 1. Add transactional current_version counter to workspaces
ALTER TABLE workspaces ADD COLUMN IF NOT EXISTS current_version BIGINT NOT NULL DEFAULT 0;

-- 2. Backfill NULL server_version in existing synced tables if any exist
UPDATE persons             SET server_version = 1 WHERE server_version IS NULL;
UPDATE ledger_transactions SET server_version = 1 WHERE server_version IS NULL;
UPDATE shared_expenses     SET server_version = 1 WHERE server_version IS NULL;
UPDATE settlements         SET server_version = 1 WHERE server_version IS NULL;
UPDATE reminders           SET server_version = 1 WHERE server_version IS NULL;
UPDATE recurring_bills     SET server_version = 1 WHERE server_version IS NULL;
UPDATE category_budgets    SET server_version = 1 WHERE server_version IS NULL;

-- 3. Initialize workspaces.current_version to MAX(server_version) of existing records
UPDATE workspaces w
SET current_version = COALESCE(
    (
        SELECT MAX(sv)
        FROM (
            SELECT server_version AS sv FROM persons WHERE workspace_id = w.id
            UNION ALL
            SELECT server_version AS sv FROM ledger_transactions WHERE workspace_id = w.id
            UNION ALL
            SELECT server_version AS sv FROM shared_expenses WHERE workspace_id = w.id
            UNION ALL
            SELECT server_version AS sv FROM settlements WHERE workspace_id = w.id
            UNION ALL
            SELECT server_version AS sv FROM reminders WHERE workspace_id = w.id
            UNION ALL
            SELECT server_version AS sv FROM recurring_bills WHERE workspace_id = w.id
            UNION ALL
            SELECT server_version AS sv FROM category_budgets WHERE workspace_id = w.id
        ) sub
    ),
    0
)
WHERE w.current_version = 0;

-- 4. Replace set_server_version() trigger function with per-workspace transactional version allocation.
-- Holding the row lock on workspaces during the transaction serializes concurrent writers
-- in the same workspace, preventing MVCC out-of-order commit anomalies where a lower version
-- commits after a higher version.
CREATE OR REPLACE FUNCTION set_server_version()
RETURNS TRIGGER AS $$
DECLARE
    next_ver BIGINT;
BEGIN
    IF NEW.workspace_id IS NULL THEN
        RAISE EXCEPTION 'workspace_id is required for synced entity';
    END IF;

    -- Atomically lock the workspace tuple and increment current_version within this transaction.
    UPDATE workspaces
    SET current_version = current_version + 1,
        updated_at = now()
    WHERE id = NEW.workspace_id
    RETURNING current_version INTO next_ver;

    IF next_ver IS NULL THEN
        RAISE EXCEPTION 'Workspace % not found or access denied', NEW.workspace_id;
    END IF;

    NEW.server_version := next_ver;
    NEW.updated_at := now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 5. Ensure triggers on all 7 synced tables are active
DROP TRIGGER IF EXISTS trg_persons_version ON persons;
CREATE TRIGGER trg_persons_version BEFORE INSERT OR UPDATE ON persons
    FOR EACH ROW EXECUTE FUNCTION set_server_version();

DROP TRIGGER IF EXISTS trg_txn_version ON ledger_transactions;
CREATE TRIGGER trg_txn_version BEFORE INSERT OR UPDATE ON ledger_transactions
    FOR EACH ROW EXECUTE FUNCTION set_server_version();

DROP TRIGGER IF EXISTS trg_shared_exp_version ON shared_expenses;
CREATE TRIGGER trg_shared_exp_version BEFORE INSERT OR UPDATE ON shared_expenses
    FOR EACH ROW EXECUTE FUNCTION set_server_version();

DROP TRIGGER IF EXISTS trg_settlements_version ON settlements;
CREATE TRIGGER trg_settlements_version BEFORE INSERT OR UPDATE ON settlements
    FOR EACH ROW EXECUTE FUNCTION set_server_version();

DROP TRIGGER IF EXISTS trg_reminders_version ON reminders;
CREATE TRIGGER trg_reminders_version BEFORE INSERT OR UPDATE ON reminders
    FOR EACH ROW EXECUTE FUNCTION set_server_version();

DROP TRIGGER IF EXISTS trg_bills_version ON recurring_bills;
CREATE TRIGGER trg_bills_version BEFORE INSERT OR UPDATE ON recurring_bills
    FOR EACH ROW EXECUTE FUNCTION set_server_version();

DROP TRIGGER IF EXISTS trg_budgets_version ON category_budgets;
CREATE TRIGGER trg_budgets_version BEFORE INSERT OR UPDATE ON category_budgets
    FOR EACH ROW EXECUTE FUNCTION set_server_version();

-- 6. Grant execute privilege to unprivileged application role
DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        GRANT EXECUTE ON FUNCTION set_server_version() TO udharbook_app;
    END IF;
END $$;
