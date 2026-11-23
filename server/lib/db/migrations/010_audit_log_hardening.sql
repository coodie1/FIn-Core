-- ============================================================
-- MIGRATION 010: Audit Log Hardening & Immutability
-- ============================================================

-- 1. Allow optional workspace_id for user-level security/session audit events
ALTER TABLE audit_log ALTER COLUMN workspace_id DROP NOT NULL;

-- 2. Update action check constraint to support all sensitive audit actions
ALTER TABLE audit_log DROP CONSTRAINT IF EXISTS audit_log_action_check;
ALTER TABLE audit_log ADD CONSTRAINT audit_log_action_check
    CHECK (action IN ('CREATE', 'INSERT', 'UPDATE', 'DELETE', 'RESTORE', 'REVOKE'));

-- 3. Update audit_log RLS policy to support both workspace events and user security events
DROP POLICY IF EXISTS audit_log_rls ON audit_log;
CREATE POLICY audit_log_rls ON audit_log FOR ALL
    USING (
        (workspace_id IS NOT NULL AND user_has_workspace_access(workspace_id))
        OR (workspace_id IS NULL AND actor_id = current_app_user_id())
    )
    WITH CHECK (
        (workspace_id IS NOT NULL AND user_has_workspace_access(workspace_id))
        OR (workspace_id IS NULL AND actor_id = current_app_user_id())
    );

-- 4. Enforce strict immutability: block UPDATE and DELETE on audit_log
CREATE OR REPLACE FUNCTION enforce_audit_log_immutability()
RETURNS TRIGGER AS $$
BEGIN
    RAISE EXCEPTION 'audit_log is append-only and entries cannot be modified or deleted';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_audit_log_immutable ON audit_log;
CREATE TRIGGER trg_audit_log_immutable
    BEFORE UPDATE OR DELETE ON audit_log
    FOR EACH ROW EXECUTE FUNCTION enforce_audit_log_immutability();

-- 5. Revoke UPDATE and DELETE on audit_log from application role
DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        REVOKE UPDATE, DELETE ON audit_log FROM udharbook_app;
    END IF;
END $$;
