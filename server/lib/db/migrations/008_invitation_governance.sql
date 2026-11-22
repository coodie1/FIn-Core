-- ============================================================
-- MIGRATION 008: Workspace Invitation Role Governance & Lifecycle
-- ============================================================

-- 1. Add revoked_at timestamp column for explicit revocation tracking
ALTER TABLE workspace_invitations ADD COLUMN IF NOT EXISTS revoked_at TIMESTAMPTZ;

-- 2. Add check constraint ensuring invitations can only assign non-privileged roles (editor, viewer)
DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'chk_invitation_role_allowlist'
    ) THEN
        ALTER TABLE workspace_invitations
            ADD CONSTRAINT chk_invitation_role_allowlist
            CHECK (role IN ('editor', 'viewer'));
    END IF;
END $$;
