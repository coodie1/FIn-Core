-- ============================================================
-- MIGRATION 004: Sync Infrastructure & Audit Log
-- ============================================================

-- Global sync cursor columns
ALTER TABLE persons              ADD COLUMN IF NOT EXISTS server_version BIGINT;
ALTER TABLE ledger_transactions  ADD COLUMN IF NOT EXISTS server_version BIGINT;
ALTER TABLE shared_expenses      ADD COLUMN IF NOT EXISTS server_version BIGINT;
ALTER TABLE settlements          ADD COLUMN IF NOT EXISTS server_version BIGINT;
ALTER TABLE reminders            ADD COLUMN IF NOT EXISTS server_version BIGINT;
ALTER TABLE recurring_bills      ADD COLUMN IF NOT EXISTS server_version BIGINT;
ALTER TABLE category_budgets     ADD COLUMN IF NOT EXISTS server_version BIGINT;

-- Server version sequence (global monotonic counter)
CREATE SEQUENCE IF NOT EXISTS server_version_seq START WITH 1 INCREMENT BY 1;

-- Trigger to auto-assign server_version on INSERT/UPDATE
CREATE OR REPLACE FUNCTION set_server_version()
RETURNS TRIGGER AS $$
BEGIN
    NEW.server_version := nextval('server_version_seq');
    NEW.updated_at := now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Apply trigger to all synced tables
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

-- Immutable Audit Log
CREATE TABLE IF NOT EXISTS audit_log (
    id              BIGSERIAL PRIMARY KEY,
    entity_type     TEXT NOT NULL,
    entity_id       UUID NOT NULL,
    workspace_id    UUID NOT NULL REFERENCES workspaces(id),
    action          TEXT NOT NULL CHECK (action IN ('CREATE','UPDATE','DELETE','RESTORE')),
    actor_id        UUID NOT NULL REFERENCES users(id),
    actor_ip        INET,
    actor_user_agent TEXT,
    changes         JSONB,
    snapshot        JSONB NOT NULL,
    server_version  BIGINT NOT NULL,
    created_at      TIMESTAMPTZ DEFAULT now()
);

-- NO UPDATE OR DELETE on audit_log -- append-only by design
CREATE INDEX IF NOT EXISTS idx_audit_entity ON audit_log(entity_type, entity_id);
CREATE INDEX IF NOT EXISTS idx_audit_workspace ON audit_log(workspace_id);
CREATE INDEX IF NOT EXISTS idx_audit_actor ON audit_log(actor_id);
CREATE INDEX IF NOT EXISTS idx_audit_time ON audit_log(created_at DESC);

-- Helper functions for RLS session context & workspace membership check
CREATE OR REPLACE FUNCTION current_app_user_id()
RETURNS UUID AS $$
DECLARE
    val TEXT;
BEGIN
    val := current_setting('app.current_user_id', true);
    IF val IS NULL OR val = '' THEN
        RETURN NULL;
    END IF;
    RETURN val::UUID;
EXCEPTION
    WHEN invalid_text_representation THEN
        RETURN NULL;
END;
$$ LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp;

CREATE OR REPLACE FUNCTION user_has_workspace_access(ws_id UUID)
RETURNS BOOLEAN AS $$
DECLARE
    uid UUID;
BEGIN
    uid := current_app_user_id();
    IF uid IS NULL THEN
        RETURN FALSE;
    END IF;
    RETURN EXISTS (
        SELECT 1 FROM workspace_memberships
        WHERE workspace_id = ws_id
        AND user_id = uid
        AND is_active = TRUE
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp;

REVOKE ALL ON FUNCTION current_app_user_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION user_has_workspace_access(UUID) FROM PUBLIC;

-- Enable & Force Row Level Security across all tenant-owned tables
ALTER TABLE workspaces ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspaces FORCE ROW LEVEL SECURITY;

ALTER TABLE workspace_memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_memberships FORCE ROW LEVEL SECURITY;

ALTER TABLE workspace_invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_invitations FORCE ROW LEVEL SECURITY;

ALTER TABLE persons ENABLE ROW LEVEL SECURITY;
ALTER TABLE persons FORCE ROW LEVEL SECURITY;

ALTER TABLE ledger_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE ledger_transactions FORCE ROW LEVEL SECURITY;

ALTER TABLE transaction_parties ENABLE ROW LEVEL SECURITY;
ALTER TABLE transaction_parties FORCE ROW LEVEL SECURITY;

ALTER TABLE shared_expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE shared_expenses FORCE ROW LEVEL SECURITY;

ALTER TABLE expense_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE expense_participants FORCE ROW LEVEL SECURITY;

ALTER TABLE settlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE settlements FORCE ROW LEVEL SECURITY;

ALTER TABLE reminders ENABLE ROW LEVEL SECURITY;
ALTER TABLE reminders FORCE ROW LEVEL SECURITY;

ALTER TABLE recurring_bills ENABLE ROW LEVEL SECURITY;
ALTER TABLE recurring_bills FORCE ROW LEVEL SECURITY;

ALTER TABLE recurring_bill_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE recurring_bill_members FORCE ROW LEVEL SECURITY;

ALTER TABLE category_budgets ENABLE ROW LEVEL SECURITY;
ALTER TABLE category_budgets FORCE ROW LEVEL SECURITY;

ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_log FORCE ROW LEVEL SECURITY;

-- Tenant Isolation Policies
DROP POLICY IF EXISTS workspace_member_policy ON workspaces;
CREATE POLICY workspace_member_policy ON workspaces FOR ALL
    USING (user_has_workspace_access(id));

-- Users can inspect their own memberships or any memberships in workspaces they access
DROP POLICY IF EXISTS workspace_memberships_select_rls ON workspace_memberships;
DROP POLICY IF EXISTS workspace_memberships_rls ON workspace_memberships;
CREATE POLICY workspace_memberships_select_rls ON workspace_memberships FOR SELECT
    USING (
        user_id = current_app_user_id()
        OR user_has_workspace_access(workspace_id)
    );

-- Workspace mutations (insert/update/delete members) require active access to the workspace
DROP POLICY IF EXISTS workspace_memberships_write_rls ON workspace_memberships;
CREATE POLICY workspace_memberships_write_rls ON workspace_memberships FOR ALL
    USING (user_has_workspace_access(workspace_id))
    WITH CHECK (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS workspace_invitations_rls ON workspace_invitations;
CREATE POLICY workspace_invitations_rls ON workspace_invitations FOR ALL
    USING (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS persons_rls ON persons;
CREATE POLICY persons_rls ON persons FOR ALL
    USING (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS txn_rls ON ledger_transactions;
CREATE POLICY txn_rls ON ledger_transactions FOR ALL
    USING (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS txn_parties_rls ON transaction_parties;
CREATE POLICY txn_parties_rls ON transaction_parties FOR ALL
    USING (
        EXISTS (
            SELECT 1 FROM ledger_transactions lt
            WHERE lt.id = transaction_parties.transaction_id
            AND user_has_workspace_access(lt.workspace_id)
        )
    );

DROP POLICY IF EXISTS shared_exp_rls ON shared_expenses;
CREATE POLICY shared_exp_rls ON shared_expenses FOR ALL
    USING (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS expense_participants_rls ON expense_participants;
CREATE POLICY expense_participants_rls ON expense_participants FOR ALL
    USING (
        EXISTS (
            SELECT 1 FROM shared_expenses se
            WHERE se.id = expense_participants.shared_expense_id
            AND user_has_workspace_access(se.workspace_id)
        )
    );

DROP POLICY IF EXISTS settlements_rls ON settlements;
CREATE POLICY settlements_rls ON settlements FOR ALL
    USING (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS reminders_rls ON reminders;
CREATE POLICY reminders_rls ON reminders FOR ALL
    USING (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS bills_rls ON recurring_bills;
CREATE POLICY bills_rls ON recurring_bills FOR ALL
    USING (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS recurring_bill_members_rls ON recurring_bill_members;
CREATE POLICY recurring_bill_members_rls ON recurring_bill_members FOR ALL
    USING (
        EXISTS (
            SELECT 1 FROM recurring_bills rb
            WHERE rb.id = recurring_bill_members.bill_id
            AND user_has_workspace_access(rb.workspace_id)
        )
    );

DROP POLICY IF EXISTS budgets_rls ON category_budgets;
CREATE POLICY budgets_rls ON category_budgets FOR ALL
    USING (user_has_workspace_access(workspace_id));

DROP POLICY IF EXISTS audit_log_rls ON audit_log;
CREATE POLICY audit_log_rls ON audit_log FOR ALL
    USING (user_has_workspace_access(workspace_id));

-- Grant access on tables, sequences, and functions to unprivileged application role
DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        BEGIN
            EXECUTE format('GRANT CONNECT ON DATABASE %I TO udharbook_app', current_database());
            GRANT USAGE ON SCHEMA public TO udharbook_app;
            GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO udharbook_app;
            GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO udharbook_app;
            GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO udharbook_app;
            ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO udharbook_app;
            ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO udharbook_app;
            ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON ROUTINES TO udharbook_app;
        EXCEPTION
            WHEN insufficient_privilege THEN NULL;
        END;
    END IF;
END $$;

-- Realtime notification trigger function (pg_notify)
CREATE OR REPLACE FUNCTION notify_sync_change()
RETURNS TRIGGER AS $$
BEGIN
    PERFORM pg_notify(
        'sync_changes',
        json_build_object(
            'table', TG_TABLE_NAME,
            'id', NEW.id,
            'workspace_id', NEW.workspace_id,
            'server_version', NEW.server_version,
            'action', TG_OP
        )::TEXT
    );
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_notify_persons ON persons;
CREATE TRIGGER trg_notify_persons AFTER INSERT OR UPDATE ON persons
    FOR EACH ROW EXECUTE FUNCTION notify_sync_change();

DROP TRIGGER IF EXISTS trg_notify_txn ON ledger_transactions;
CREATE TRIGGER trg_notify_txn AFTER INSERT OR UPDATE ON ledger_transactions
    FOR EACH ROW EXECUTE FUNCTION notify_sync_change();

DROP TRIGGER IF EXISTS trg_notify_shared ON shared_expenses;
CREATE TRIGGER trg_notify_shared AFTER INSERT OR UPDATE ON shared_expenses
    FOR EACH ROW EXECUTE FUNCTION notify_sync_change();

DROP TRIGGER IF EXISTS trg_notify_settlements ON settlements;
CREATE TRIGGER trg_notify_settlements AFTER INSERT OR UPDATE ON settlements
    FOR EACH ROW EXECUTE FUNCTION notify_sync_change();

DROP TRIGGER IF EXISTS trg_notify_reminders ON reminders;
CREATE TRIGGER trg_notify_reminders AFTER INSERT OR UPDATE ON reminders
    FOR EACH ROW EXECUTE FUNCTION notify_sync_change();

DROP TRIGGER IF EXISTS trg_notify_bills ON recurring_bills;
CREATE TRIGGER trg_notify_bills AFTER INSERT OR UPDATE ON recurring_bills
    FOR EACH ROW EXECUTE FUNCTION notify_sync_change();

DROP TRIGGER IF EXISTS trg_notify_budgets ON category_budgets;
CREATE TRIGGER trg_notify_budgets AFTER INSERT OR UPDATE ON category_budgets
    FOR EACH ROW EXECUTE FUNCTION notify_sync_change();
