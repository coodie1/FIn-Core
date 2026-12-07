-- ============================================================
-- MIGRATION 011: Workspace RLS, Membership Escalation Prevention & Invitation Security
-- ============================================================

-- 1. Ensure FORCE ROW LEVEL SECURITY remains active on workspace identity tables
ALTER TABLE public.workspaces ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workspaces FORCE ROW LEVEL SECURITY;

ALTER TABLE public.workspace_memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_memberships FORCE ROW LEVEL SECURITY;

ALTER TABLE public.workspace_invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_invitations FORCE ROW LEVEL SECURITY;

-- 2. Least-privilege SECURITY DEFINER helpers (immutable safe search_path, PUBLIC revoked)
CREATE OR REPLACE FUNCTION public.user_workspace_role(ws_id UUID)
RETURNS public.workspace_role AS $$
DECLARE
    uid UUID;
    r public.workspace_role;
BEGIN
    uid := public.current_app_user_id();
    IF uid IS NULL OR ws_id IS NULL THEN
        RETURN NULL;
    END IF;
    SELECT wm.role INTO r
    FROM public.workspace_memberships wm
    WHERE wm.workspace_id = ws_id
      AND wm.user_id = uid
      AND wm.is_active = TRUE
    LIMIT 1;
    RETURN r;
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

CREATE OR REPLACE FUNCTION public.user_is_workspace_admin(ws_id UUID)
RETURNS BOOLEAN AS $$
BEGIN
    RETURN public.user_workspace_role(ws_id) IN (
        'owner'::public.workspace_role,
        'admin'::public.workspace_role
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

CREATE OR REPLACE FUNCTION public.workspace_has_memberships(ws_id UUID)
RETURNS BOOLEAN AS $$
BEGIN
    IF ws_id IS NULL THEN
        RETURN FALSE;
    END IF;
    RETURN EXISTS (
        SELECT 1
        FROM public.workspace_memberships wm
        WHERE wm.workspace_id = ws_id
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

CREATE OR REPLACE FUNCTION public.can_bootstrap_workspace_owner(
    ws_id UUID,
    target_user_id UUID,
    target_role public.workspace_role
)
RETURNS BOOLEAN AS $$
DECLARE
    uid UUID;
BEGIN
    uid := public.current_app_user_id();
    IF uid IS NULL OR ws_id IS NULL OR target_user_id IS NULL OR target_role IS NULL THEN
        RETURN FALSE;
    END IF;
    IF target_user_id <> uid OR target_role <> 'owner'::public.workspace_role THEN
        RETURN FALSE;
    END IF;
    RETURN EXISTS (
        SELECT 1
        FROM public.workspaces w
        WHERE w.id = ws_id
          AND w.owner_id = uid
    ) AND NOT EXISTS (
        SELECT 1
        FROM public.workspace_memberships wm
        WHERE wm.workspace_id = ws_id
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

-- 3. Sync version trigger & immutability guards for workspaces and workspace_memberships
-- Narrowly scoped SECURITY DEFINER replacement for Migration 006 set_server_version()
-- so synced entity writes by editor+ advance workspaces.current_version without
-- granting editors direct UPDATE access on workspaces.
CREATE OR REPLACE FUNCTION public.set_server_version()
RETURNS TRIGGER AS $$
DECLARE
    uid UUID;
    caller_role public.workspace_role;
    next_ver BIGINT;
BEGIN
    IF NEW.workspace_id IS NULL THEN
        RAISE EXCEPTION 'workspace_id is required for synced entity';
    END IF;

    uid := public.current_app_user_id();
    IF uid IS NULL THEN
        IF session_user = 'udharbook_app' THEN
            RAISE EXCEPTION 'Workspace % not found or access denied', NEW.workspace_id
                USING ERRCODE = 'insufficient_privilege';
        END IF;
    ELSE
        caller_role := public.user_workspace_role(NEW.workspace_id);
        IF caller_role NOT IN (
            'owner'::public.workspace_role,
            'admin'::public.workspace_role,
            'editor'::public.workspace_role
        ) THEN
            RAISE EXCEPTION 'Workspace % not found or access denied', NEW.workspace_id
                USING ERRCODE = 'insufficient_privilege';
        END IF;
    END IF;

    -- Atomically lock the workspace tuple and increment current_version within this transaction.
    UPDATE public.workspaces
    SET current_version = current_version + 1,
        updated_at = pg_catalog.now()
    WHERE id = NEW.workspace_id
    RETURNING current_version INTO next_ver;

    IF next_ver IS NULL THEN
        RAISE EXCEPTION 'Workspace % not found or access denied', NEW.workspace_id;
    END IF;

    NEW.server_version := next_ver;
    NEW.updated_at := pg_catalog.now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

CREATE OR REPLACE FUNCTION public.guard_workspace_update()
RETURNS TRIGGER AS $$
DECLARE
    uid UUID;
    caller_role public.workspace_role;
BEGIN
    uid := public.current_app_user_id();
    IF uid IS NULL AND current_user <> 'udharbook_app' THEN
        RETURN NEW;
    END IF;

    IF NEW.id IS DISTINCT FROM OLD.id THEN
        RAISE EXCEPTION 'Workspace id cannot be modified via application update'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF NEW.created_at IS DISTINCT FROM OLD.created_at THEN
        RAISE EXCEPTION 'Workspace created_at cannot be modified via application update'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF NEW.owner_id IS DISTINCT FROM OLD.owner_id THEN
        RAISE EXCEPTION 'Workspace owner_id cannot be reassigned via application update'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Only the SECURITY DEFINER set_server_version() trigger (running as function owner,
    -- never udharbook_app) or privileged direct connections (uid IS NULL) may change current_version.
    IF NEW.current_version IS DISTINCT FROM OLD.current_version
       AND current_user = 'udharbook_app' THEN
        RAISE EXCEPTION 'Workspace current_version can only be modified by sync version triggers'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF NEW.name IS DISTINCT FROM OLD.name
       OR NEW.type IS DISTINCT FROM OLD.type
       OR NEW.color IS DISTINCT FROM OLD.color
       OR NEW.description IS DISTINCT FROM OLD.description
       OR NEW.is_archived IS DISTINCT FROM OLD.is_archived THEN
        caller_role := public.user_workspace_role(OLD.id);
        IF caller_role NOT IN ('owner'::public.workspace_role, 'admin'::public.workspace_role) THEN
            RAISE EXCEPTION 'Only workspace owners or admins can update workspace metadata'
                USING ERRCODE = 'insufficient_privilege';
        END IF;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp;

DROP TRIGGER IF EXISTS trg_guard_workspace_update ON public.workspaces;
CREATE TRIGGER trg_guard_workspace_update
    BEFORE UPDATE ON public.workspaces
    FOR EACH ROW EXECUTE FUNCTION public.guard_workspace_update();

CREATE OR REPLACE FUNCTION public.guard_workspace_membership_update()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.workspace_id IS DISTINCT FROM OLD.workspace_id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
        RAISE EXCEPTION 'workspace_id and user_id on workspace_memberships are immutable'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SET search_path = pg_catalog, public, pg_temp;

DROP TRIGGER IF EXISTS trg_guard_workspace_membership_update ON public.workspace_memberships;
CREATE TRIGGER trg_guard_workspace_membership_update
    BEFORE UPDATE ON public.workspace_memberships
    FOR EACH ROW EXECUTE FUNCTION public.guard_workspace_membership_update();

-- 4. Fix workspaces RLS: allow owner creation & bootstrap, restrict UPDATE to owner/admin, restrict DELETE to owner
DROP POLICY IF EXISTS workspace_member_policy ON public.workspaces;
DROP POLICY IF EXISTS workspaces_select_rls ON public.workspaces;
DROP POLICY IF EXISTS workspaces_insert_rls ON public.workspaces;
DROP POLICY IF EXISTS workspaces_update_rls ON public.workspaces;
DROP POLICY IF EXISTS workspaces_delete_rls ON public.workspaces;

CREATE POLICY workspaces_select_rls ON public.workspaces
    FOR SELECT
    USING (
        public.user_has_workspace_access(id)
        OR (
            public.current_app_user_id() IS NOT NULL
            AND owner_id = public.current_app_user_id()
            AND NOT public.workspace_has_memberships(id)
        )
    );

CREATE POLICY workspaces_insert_rls ON public.workspaces
    FOR INSERT
    WITH CHECK (
        public.current_app_user_id() IS NOT NULL
        AND owner_id = public.current_app_user_id()
    );

CREATE POLICY workspaces_update_rls ON public.workspaces
    FOR UPDATE
    USING (public.user_is_workspace_admin(id))
    WITH CHECK (public.user_is_workspace_admin(id));

CREATE POLICY workspaces_delete_rls ON public.workspaces
    FOR DELETE
    USING (
        public.user_workspace_role(id) = 'owner'::public.workspace_role
        AND owner_id = public.current_app_user_id()
    );

-- 5. Fix workspace_memberships RLS: remove self-escalation and unauthorized writes
DROP POLICY IF EXISTS workspace_memberships_select_rls ON public.workspace_memberships;
DROP POLICY IF EXISTS workspace_memberships_write_rls ON public.workspace_memberships;
DROP POLICY IF EXISTS workspace_memberships_rls ON public.workspace_memberships;
DROP POLICY IF EXISTS workspace_memberships_insert_rls ON public.workspace_memberships;
DROP POLICY IF EXISTS workspace_memberships_update_rls ON public.workspace_memberships;
DROP POLICY IF EXISTS workspace_memberships_delete_rls ON public.workspace_memberships;

CREATE POLICY workspace_memberships_select_rls ON public.workspace_memberships
    FOR SELECT
    USING (
        user_id = public.current_app_user_id()
        OR public.user_has_workspace_access(workspace_id)
    );

CREATE POLICY workspace_memberships_insert_rls ON public.workspace_memberships
    FOR INSERT
    WITH CHECK (
        (
            is_active = TRUE
            AND public.can_bootstrap_workspace_owner(workspace_id, user_id, role)
        )
        OR (
            public.user_workspace_role(workspace_id) = 'owner'::public.workspace_role
            AND role IN (
                'admin'::public.workspace_role,
                'editor'::public.workspace_role,
                'viewer'::public.workspace_role
            )
        )
        OR (
            public.user_workspace_role(workspace_id) = 'admin'::public.workspace_role
            AND role IN (
                'editor'::public.workspace_role,
                'viewer'::public.workspace_role
            )
        )
    );

CREATE POLICY workspace_memberships_update_rls ON public.workspace_memberships
    FOR UPDATE
    USING (
        (
            public.user_workspace_role(workspace_id) = 'owner'::public.workspace_role
            AND role <> 'owner'::public.workspace_role
        )
        OR (
            public.user_workspace_role(workspace_id) = 'admin'::public.workspace_role
            AND (
                role IN ('editor'::public.workspace_role, 'viewer'::public.workspace_role)
                OR (role = 'admin'::public.workspace_role AND user_id = public.current_app_user_id())
            )
        )
    )
    WITH CHECK (
        (
            public.user_workspace_role(workspace_id) = 'owner'::public.workspace_role
            AND role IN (
                'admin'::public.workspace_role,
                'editor'::public.workspace_role,
                'viewer'::public.workspace_role
            )
        )
        OR (
            public.user_workspace_role(workspace_id) = 'admin'::public.workspace_role
            AND (
                role IN ('editor'::public.workspace_role, 'viewer'::public.workspace_role)
                OR (
                    role = 'admin'::public.workspace_role
                    AND user_id = public.current_app_user_id()
                    AND is_active = FALSE
                )
            )
        )
    );

CREATE POLICY workspace_memberships_delete_rls ON public.workspace_memberships
    FOR DELETE
    USING (
        (
            public.user_workspace_role(workspace_id) = 'owner'::public.workspace_role
            AND role <> 'owner'::public.workspace_role
        )
        OR (
            public.user_workspace_role(workspace_id) = 'admin'::public.workspace_role
            AND (
                role IN ('editor'::public.workspace_role, 'viewer'::public.workspace_role)
                OR (role = 'admin'::public.workspace_role AND user_id = public.current_app_user_id())
            )
        )
    );

-- 6. Fix workspace_invitations RLS: drop cross-tenant lookup/accept policies, restrict direct access to workspace admins
DROP POLICY IF EXISTS workspace_invitations_rls ON public.workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_member_policy ON public.workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_lookup_policy ON public.workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_accept_policy ON public.workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_select_rls ON public.workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_insert_rls ON public.workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_update_rls ON public.workspace_invitations;
DROP POLICY IF EXISTS workspace_invitations_delete_rls ON public.workspace_invitations;

CREATE POLICY workspace_invitations_select_rls ON public.workspace_invitations
    FOR SELECT
    USING (public.user_is_workspace_admin(workspace_id));

CREATE POLICY workspace_invitations_insert_rls ON public.workspace_invitations
    FOR INSERT
    WITH CHECK (
        public.user_is_workspace_admin(workspace_id)
        AND invited_by = public.current_app_user_id()
        AND role IN ('editor'::public.workspace_role, 'viewer'::public.workspace_role)
    );

CREATE POLICY workspace_invitations_update_rls ON public.workspace_invitations
    FOR UPDATE
    USING (public.user_is_workspace_admin(workspace_id))
    WITH CHECK (
        public.user_is_workspace_admin(workspace_id)
        AND role IN ('editor'::public.workspace_role, 'viewer'::public.workspace_role)
    );

CREATE POLICY workspace_invitations_delete_rls ON public.workspace_invitations
    FOR DELETE
    USING (public.user_is_workspace_admin(workspace_id));

-- 7. Narrowly scoped SECURITY DEFINER invitation lookup & acceptance
CREATE OR REPLACE FUNCTION public.lookup_workspace_invitation(
    p_invite_code TEXT,
    p_verified_email TEXT DEFAULT NULL
)
RETURNS TABLE (
    out_invitation_id UUID,
    out_workspace_id UUID,
    out_role public.workspace_role,
    out_expires_at TIMESTAMPTZ,
    out_accepted_at TIMESTAMPTZ,
    out_revoked_at TIMESTAMPTZ,
    out_invited_email TEXT,
    out_invited_phone TEXT
) AS $$
DECLARE
    v_uid UUID;
    v_code TEXT;
    v_inv public.workspace_invitations%ROWTYPE;
    v_db_email TEXT;
    v_db_phone TEXT;
    v_user_active BOOLEAN;
    v_claimed_email TEXT;
    v_inv_email TEXT;
    v_inv_phone TEXT;
    v_is_admin BOOLEAN;
    v_matched BOOLEAN := FALSE;
BEGIN
    v_uid := public.current_app_user_id();
    v_code := NULLIF(pg_catalog.btrim(COALESCE(p_invite_code, '')), '');
    IF v_uid IS NULL OR v_code IS NULL THEN
        RETURN;
    END IF;

    SELECT wi.* INTO v_inv
    FROM public.workspace_invitations wi
    WHERE wi.invite_code = v_code;
    IF NOT FOUND THEN
        RETURN;
    END IF;

    SELECT
        NULLIF(pg_catalog.lower(pg_catalog.btrim(u.email)), ''),
        NULLIF(pg_catalog.btrim(u.phone), ''),
        COALESCE(u.is_active, TRUE)
    INTO v_db_email, v_db_phone, v_user_active
    FROM public.users u
    WHERE u.id = v_uid;

    IF NOT FOUND OR NOT v_user_active THEN
        RETURN;
    END IF;

    v_is_admin := public.user_is_workspace_admin(v_inv.workspace_id);
    IF NOT v_is_admin THEN
        v_claimed_email := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(p_verified_email, ''))), '');
        -- Caller-supplied email cannot establish identity when public.users.email IS NULL
        -- and must strictly match trusted DB email when provided.
        IF v_claimed_email IS NOT NULL AND (v_db_email IS NULL OR v_db_email <> v_claimed_email) THEN
            RETURN;
        END IF;

        v_inv_email := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(v_inv.invited_email, ''))), '');
        v_inv_phone := NULLIF(pg_catalog.btrim(COALESCE(v_inv.invited_phone, '')), '');

        IF v_inv_email IS NOT NULL AND v_db_email IS NOT NULL AND v_db_email = v_inv_email THEN
            v_matched := TRUE;
        END IF;
        IF NOT v_matched AND v_inv_phone IS NOT NULL AND v_db_phone IS NOT NULL AND v_db_phone = v_inv_phone THEN
            v_matched := TRUE;
        END IF;
        IF NOT v_matched THEN
            RETURN;
        END IF;
    END IF;

    out_invitation_id := v_inv.id;
    out_workspace_id := v_inv.workspace_id;
    out_role := v_inv.role;
    out_expires_at := v_inv.expires_at;
    out_accepted_at := v_inv.accepted_at;
    out_revoked_at := v_inv.revoked_at;
    out_invited_email := v_inv.invited_email;
    out_invited_phone := v_inv.invited_phone;
    RETURN NEXT;
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

CREATE OR REPLACE FUNCTION public.accept_workspace_invitation(
    p_invite_code TEXT,
    p_verified_email TEXT DEFAULT NULL
)
RETURNS TABLE (
    out_invitation_id UUID,
    out_workspace_id UUID,
    out_role public.workspace_role
) AS $$
DECLARE
    v_uid UUID;
    v_code TEXT;
    v_inv public.workspace_invitations%ROWTYPE;
    v_db_email TEXT;
    v_db_phone TEXT;
    v_user_active BOOLEAN;
    v_claimed_email TEXT;
    v_inv_email TEXT;
    v_inv_phone TEXT;
    v_matched BOOLEAN := FALSE;
    v_existing_role public.workspace_role;
    v_updated_id UUID;
BEGIN
    v_uid := public.current_app_user_id();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Authentication context required.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    v_code := NULLIF(pg_catalog.btrim(COALESCE(p_invite_code, '')), '');
    IF v_code IS NULL THEN
        RAISE EXCEPTION 'INV_BAD_REQUEST: Missing invite_code'
            USING ERRCODE = 'invalid_parameter_value';
    END IF;

    SELECT wi.* INTO v_inv
    FROM public.workspace_invitations wi
    WHERE wi.invite_code = v_code
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'INV_NOT_FOUND: Invalid invitation code.'
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_inv.revoked_at IS NOT NULL THEN
        RAISE EXCEPTION 'INV_BAD_REQUEST: Invitation has been revoked.'
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_inv.accepted_at IS NOT NULL THEN
        RAISE EXCEPTION 'INV_CONFLICT: Invitation has already been accepted.'
            USING ERRCODE = 'unique_violation';
    END IF;

    IF v_inv.expires_at < pg_catalog.now() THEN
        RAISE EXCEPTION 'INV_BAD_REQUEST: Invitation has expired.'
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_inv.role NOT IN ('editor'::public.workspace_role, 'viewer'::public.workspace_role) THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Privileged or invalid roles cannot be accepted via invitations.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    v_inv_email := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(v_inv.invited_email, ''))), '');
    v_inv_phone := NULLIF(pg_catalog.btrim(COALESCE(v_inv.invited_phone, '')), '');
    IF v_inv_email IS NULL AND v_inv_phone IS NULL THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Invitation lacks verified recipient binding.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT
        NULLIF(pg_catalog.lower(pg_catalog.btrim(u.email)), ''),
        NULLIF(pg_catalog.btrim(u.phone), ''),
        COALESCE(u.is_active, TRUE)
    INTO v_db_email, v_db_phone, v_user_active
    FROM public.users u
    WHERE u.id = v_uid;

    IF NOT FOUND OR NOT v_user_active THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Authenticated user account is not active.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    v_claimed_email := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(p_verified_email, ''))), '');
    -- Never use caller-supplied email when public.users.email IS NULL; enforce strict binding.
    IF v_claimed_email IS NOT NULL AND (v_db_email IS NULL OR v_db_email <> v_claimed_email) THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Invitation recipient mismatch: authenticated user does not match the invited recipient.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF v_inv_email IS NOT NULL AND v_db_email IS NOT NULL AND v_db_email = v_inv_email THEN
        v_matched := TRUE;
    END IF;
    IF NOT v_matched AND v_inv_phone IS NOT NULL AND v_db_phone IS NOT NULL AND v_db_phone = v_inv_phone THEN
        v_matched := TRUE;
    END IF;

    IF NOT v_matched THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Invitation recipient mismatch: authenticated user does not match the invited recipient.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT wm.role INTO v_existing_role
    FROM public.workspace_memberships wm
    WHERE wm.workspace_id = v_inv.workspace_id
      AND wm.user_id = v_uid;

    IF v_existing_role = 'owner'::public.workspace_role THEN
        RAISE EXCEPTION 'INV_CONFLICT: User is already the workspace owner.'
            USING ERRCODE = 'unique_violation';
    END IF;

    UPDATE public.workspace_invitations wi
    SET accepted_by = v_uid,
        accepted_at = pg_catalog.now()
    WHERE wi.id = v_inv.id
      AND wi.accepted_at IS NULL
      AND wi.revoked_at IS NULL
    RETURNING wi.id INTO v_updated_id;

    IF v_updated_id IS NULL THEN
        RAISE EXCEPTION 'INV_CONFLICT: Invitation was concurrently accepted or revoked.'
            USING ERRCODE = 'unique_violation';
    END IF;

    INSERT INTO public.workspace_memberships (workspace_id, user_id, role, accepted_at, is_active)
    VALUES (v_inv.workspace_id, v_uid, v_inv.role, pg_catalog.now(), TRUE)
    ON CONFLICT (workspace_id, user_id)
    DO UPDATE SET
        role = EXCLUDED.role,
        is_active = TRUE,
        accepted_at = pg_catalog.now(),
        updated_at = pg_catalog.now()
    WHERE public.workspace_memberships.role <> 'owner'::public.workspace_role;

    out_invitation_id := v_inv.id;
    out_workspace_id := v_inv.workspace_id;
    out_role := v_inv.role;
    RETURN NEXT;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

-- 8. Revoke default PUBLIC execute and grant only to application role (trigger functions remain unexecutable directly)
REVOKE ALL ON FUNCTION public.user_workspace_role(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.user_is_workspace_admin(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.workspace_has_memberships(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.can_bootstrap_workspace_owner(UUID, UUID, public.workspace_role) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.set_server_version() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.guard_workspace_update() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.guard_workspace_membership_update() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.lookup_workspace_invitation(TEXT, TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.accept_workspace_invitation(TEXT, TEXT) FROM PUBLIC;

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        GRANT EXECUTE ON FUNCTION public.user_workspace_role(UUID) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.user_is_workspace_admin(UUID) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.workspace_has_memberships(UUID) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.can_bootstrap_workspace_owner(UUID, UUID, public.workspace_role) TO udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.set_server_version() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.guard_workspace_update() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.guard_workspace_membership_update() FROM udharbook_app;
        GRANT EXECUTE ON FUNCTION public.lookup_workspace_invitation(TEXT, TEXT) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.accept_workspace_invitation(TEXT, TEXT) TO udharbook_app;
    END IF;
END $$;
