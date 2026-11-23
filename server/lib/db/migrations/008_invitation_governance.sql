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

-- 3. Update RLS policies on workspace_invitations to support invite lookup and acceptance
DROP POLICY IF EXISTS workspace_invitations_rls ON workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_member_policy ON workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_lookup_policy ON workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_accept_policy ON workspace_invitations;

CREATE POLICY workspace_invitations_member_policy ON workspace_invitations
    FOR ALL
    USING (user_has_workspace_access(workspace_id))
    WITH CHECK (user_has_workspace_access(workspace_id));

CREATE POLICY workspace_invitations_lookup_policy ON workspace_invitations
    FOR SELECT
    USING (invite_code IS NOT NULL);

CREATE POLICY workspace_invitations_accept_policy ON workspace_invitations
    FOR UPDATE
    USING (invite_code IS NOT NULL)
    WITH CHECK (accepted_at IS NOT NULL AND accepted_by IS NOT NULL);

-- 4. Allow new member onboarding via invitations in workspace_memberships
DROP POLICY IF EXISTS workspace_memberships_write_rls ON workspace_memberships;
CREATE POLICY workspace_memberships_write_rls ON workspace_memberships FOR ALL
    USING (
        user_has_workspace_access(workspace_id)
        OR user_id = current_app_user_id()
    )
    WITH CHECK (
        user_has_workspace_access(workspace_id)
        OR user_id = current_app_user_id()
    );

