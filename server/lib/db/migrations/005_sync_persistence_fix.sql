-- ============================================================
-- MIGRATION 005: Sync Persistence & Schema Alignment Fix
-- ============================================================

-- Ensure settlements and reminders have updated_at column
ALTER TABLE settlements ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();
ALTER TABLE reminders   ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();

-- Update audit_log.action check constraint to include 'INSERT'
DO $$ BEGIN
    IF EXISTS (
        SELECT 1 FROM information_schema.tables 
        WHERE table_schema = 'public' AND table_name = 'audit_log'
    ) THEN
        ALTER TABLE audit_log DROP CONSTRAINT IF EXISTS audit_log_action_check;
        ALTER TABLE audit_log ADD CONSTRAINT audit_log_action_check
            CHECK (action IN ('CREATE', 'INSERT', 'UPDATE', 'DELETE', 'RESTORE'));
    END IF;
END $$;

-- Composite indexes on (workspace_id, server_version) for fast cursored pull queries
CREATE INDEX IF NOT EXISTS idx_persons_sync ON persons(workspace_id, server_version);
CREATE INDEX IF NOT EXISTS idx_txn_sync ON ledger_transactions(workspace_id, server_version);
CREATE INDEX IF NOT EXISTS idx_shared_exp_sync ON shared_expenses(workspace_id, server_version);
CREATE INDEX IF NOT EXISTS idx_settlements_sync ON settlements(workspace_id, server_version);
CREATE INDEX IF NOT EXISTS idx_reminders_sync ON reminders(workspace_id, server_version);
CREATE INDEX IF NOT EXISTS idx_bills_sync ON recurring_bills(workspace_id, server_version);
CREATE INDEX IF NOT EXISTS idx_budgets_sync ON category_budgets(workspace_id, server_version);
