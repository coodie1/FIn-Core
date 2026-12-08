-- ============================================================
-- MIGRATION 013: Role-Based Financial RLS, Users Isolation,
--   Non-Downgrading Invitation Acceptance, Verified Email Lifecycle,
--   and Managed-PG-Portable Sync State
-- ============================================================

-- 1. Non-null authorization helpers for write access and active workspace peer visibility
CREATE OR REPLACE FUNCTION public.user_can_write_workspace(ws_id UUID)
RETURNS BOOLEAN AS $$
BEGIN
    IF ws_id IS NULL OR public.current_app_user_id() IS NULL THEN
        RETURN FALSE;
    END IF;

    RETURN COALESCE(
        (
            SELECT EXISTS (
                SELECT 1
                FROM public.workspace_memberships wm
                JOIN public.workspaces w ON w.id = wm.workspace_id
                WHERE wm.workspace_id = ws_id
                  AND wm.user_id = public.current_app_user_id()
                  AND wm.is_active IS TRUE
                  AND wm.role IN (
                      'owner'::public.workspace_role,
                      'admin'::public.workspace_role,
                      'editor'::public.workspace_role
                  )
                  AND w.deleted_at IS NULL
            )
        ),
        FALSE
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

CREATE OR REPLACE FUNCTION public.users_share_active_workspace(target_user_id UUID)
RETURNS BOOLEAN AS $$
BEGIN
    IF target_user_id IS NULL OR public.current_app_user_id() IS NULL THEN
        RETURN FALSE;
    END IF;

    RETURN COALESCE(
        (
            SELECT EXISTS (
                SELECT 1
                FROM public.workspace_memberships my_wm
                JOIN public.workspace_memberships target_wm
                  ON target_wm.workspace_id = my_wm.workspace_id
                JOIN public.workspaces w
                  ON w.id = my_wm.workspace_id
                WHERE my_wm.user_id = public.current_app_user_id()
                  AND target_wm.user_id = target_user_id
                  AND my_wm.is_active IS TRUE
                  AND target_wm.is_active IS TRUE
                  AND w.deleted_at IS NULL
            )
        ),
        FALSE
    );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

-- 2. Split financial & feature parent tables into read (viewer+) vs write (editor+) RLS
DROP POLICY IF EXISTS persons_rls ON public.persons;
DROP POLICY IF EXISTS persons_select_rls ON public.persons;
DROP POLICY IF EXISTS persons_insert_rls ON public.persons;
DROP POLICY IF EXISTS persons_update_rls ON public.persons;
DROP POLICY IF EXISTS persons_delete_rls ON public.persons;
CREATE POLICY persons_select_rls ON public.persons
    FOR SELECT
    USING (public.user_has_workspace_access(workspace_id));
CREATE POLICY persons_insert_rls ON public.persons
    FOR INSERT
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY persons_update_rls ON public.persons
    FOR UPDATE
    USING (public.user_can_write_workspace(workspace_id))
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY persons_delete_rls ON public.persons
    FOR DELETE
    USING (public.user_can_write_workspace(workspace_id));

DROP POLICY IF EXISTS txn_rls ON public.ledger_transactions;
DROP POLICY IF EXISTS txn_select_rls ON public.ledger_transactions;
DROP POLICY IF EXISTS txn_insert_rls ON public.ledger_transactions;
DROP POLICY IF EXISTS txn_update_rls ON public.ledger_transactions;
DROP POLICY IF EXISTS txn_delete_rls ON public.ledger_transactions;
CREATE POLICY txn_select_rls ON public.ledger_transactions
    FOR SELECT
    USING (public.user_has_workspace_access(workspace_id));
CREATE POLICY txn_insert_rls ON public.ledger_transactions
    FOR INSERT
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY txn_update_rls ON public.ledger_transactions
    FOR UPDATE
    USING (public.user_can_write_workspace(workspace_id))
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY txn_delete_rls ON public.ledger_transactions
    FOR DELETE
    USING (public.user_can_write_workspace(workspace_id));

DROP POLICY IF EXISTS shared_exp_rls ON public.shared_expenses;
DROP POLICY IF EXISTS shared_exp_select_rls ON public.shared_expenses;
DROP POLICY IF EXISTS shared_exp_insert_rls ON public.shared_expenses;
DROP POLICY IF EXISTS shared_exp_update_rls ON public.shared_expenses;
DROP POLICY IF EXISTS shared_exp_delete_rls ON public.shared_expenses;
CREATE POLICY shared_exp_select_rls ON public.shared_expenses
    FOR SELECT
    USING (public.user_has_workspace_access(workspace_id));
CREATE POLICY shared_exp_insert_rls ON public.shared_expenses
    FOR INSERT
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY shared_exp_update_rls ON public.shared_expenses
    FOR UPDATE
    USING (public.user_can_write_workspace(workspace_id))
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY shared_exp_delete_rls ON public.shared_expenses
    FOR DELETE
    USING (public.user_can_write_workspace(workspace_id));

DROP POLICY IF EXISTS settlements_rls ON public.settlements;
DROP POLICY IF EXISTS settlements_select_rls ON public.settlements;
DROP POLICY IF EXISTS settlements_insert_rls ON public.settlements;
DROP POLICY IF EXISTS settlements_update_rls ON public.settlements;
DROP POLICY IF EXISTS settlements_delete_rls ON public.settlements;
CREATE POLICY settlements_select_rls ON public.settlements
    FOR SELECT
    USING (public.user_has_workspace_access(workspace_id));
CREATE POLICY settlements_insert_rls ON public.settlements
    FOR INSERT
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY settlements_update_rls ON public.settlements
    FOR UPDATE
    USING (public.user_can_write_workspace(workspace_id))
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY settlements_delete_rls ON public.settlements
    FOR DELETE
    USING (public.user_can_write_workspace(workspace_id));

DROP POLICY IF EXISTS reminders_rls ON public.reminders;
DROP POLICY IF EXISTS reminders_select_rls ON public.reminders;
DROP POLICY IF EXISTS reminders_insert_rls ON public.reminders;
DROP POLICY IF EXISTS reminders_update_rls ON public.reminders;
DROP POLICY IF EXISTS reminders_delete_rls ON public.reminders;
CREATE POLICY reminders_select_rls ON public.reminders
    FOR SELECT
    USING (public.user_has_workspace_access(workspace_id));
CREATE POLICY reminders_insert_rls ON public.reminders
    FOR INSERT
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY reminders_update_rls ON public.reminders
    FOR UPDATE
    USING (public.user_can_write_workspace(workspace_id))
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY reminders_delete_rls ON public.reminders
    FOR DELETE
    USING (public.user_can_write_workspace(workspace_id));

DROP POLICY IF EXISTS bills_rls ON public.recurring_bills;
DROP POLICY IF EXISTS bills_select_rls ON public.recurring_bills;
DROP POLICY IF EXISTS bills_insert_rls ON public.recurring_bills;
DROP POLICY IF EXISTS bills_update_rls ON public.recurring_bills;
DROP POLICY IF EXISTS bills_delete_rls ON public.recurring_bills;
CREATE POLICY bills_select_rls ON public.recurring_bills
    FOR SELECT
    USING (public.user_has_workspace_access(workspace_id));
CREATE POLICY bills_insert_rls ON public.recurring_bills
    FOR INSERT
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY bills_update_rls ON public.recurring_bills
    FOR UPDATE
    USING (public.user_can_write_workspace(workspace_id))
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY bills_delete_rls ON public.recurring_bills
    FOR DELETE
    USING (public.user_can_write_workspace(workspace_id));

DROP POLICY IF EXISTS budgets_rls ON public.category_budgets;
DROP POLICY IF EXISTS budgets_select_rls ON public.category_budgets;
DROP POLICY IF EXISTS budgets_insert_rls ON public.category_budgets;
DROP POLICY IF EXISTS budgets_update_rls ON public.category_budgets;
DROP POLICY IF EXISTS budgets_delete_rls ON public.category_budgets;
CREATE POLICY budgets_select_rls ON public.category_budgets
    FOR SELECT
    USING (public.user_has_workspace_access(workspace_id));
CREATE POLICY budgets_insert_rls ON public.category_budgets
    FOR INSERT
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY budgets_update_rls ON public.category_budgets
    FOR UPDATE
    USING (public.user_can_write_workspace(workspace_id))
    WITH CHECK (public.user_can_write_workspace(workspace_id));
CREATE POLICY budgets_delete_rls ON public.category_budgets
    FOR DELETE
    USING (public.user_can_write_workspace(workspace_id));

-- 3. Split child join tables into read (viewer+) vs write (editor+) RLS via parent workspace check
DROP POLICY IF EXISTS txn_parties_rls ON public.transaction_parties;
DROP POLICY IF EXISTS txn_parties_select_rls ON public.transaction_parties;
DROP POLICY IF EXISTS txn_parties_insert_rls ON public.transaction_parties;
DROP POLICY IF EXISTS txn_parties_update_rls ON public.transaction_parties;
DROP POLICY IF EXISTS txn_parties_delete_rls ON public.transaction_parties;
CREATE POLICY txn_parties_select_rls ON public.transaction_parties
    FOR SELECT
    USING (
        EXISTS (
            SELECT 1 FROM public.ledger_transactions lt
            WHERE lt.id = transaction_parties.transaction_id
              AND public.user_has_workspace_access(lt.workspace_id)
        )
    );
CREATE POLICY txn_parties_insert_rls ON public.transaction_parties
    FOR INSERT
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.ledger_transactions lt
            WHERE lt.id = transaction_parties.transaction_id
              AND public.user_can_write_workspace(lt.workspace_id)
        )
    );
CREATE POLICY txn_parties_update_rls ON public.transaction_parties
    FOR UPDATE
    USING (
        EXISTS (
            SELECT 1 FROM public.ledger_transactions lt
            WHERE lt.id = transaction_parties.transaction_id
              AND public.user_can_write_workspace(lt.workspace_id)
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.ledger_transactions lt
            WHERE lt.id = transaction_parties.transaction_id
              AND public.user_can_write_workspace(lt.workspace_id)
        )
    );
CREATE POLICY txn_parties_delete_rls ON public.transaction_parties
    FOR DELETE
    USING (
        EXISTS (
            SELECT 1 FROM public.ledger_transactions lt
            WHERE lt.id = transaction_parties.transaction_id
              AND public.user_can_write_workspace(lt.workspace_id)
        )
    );

DROP POLICY IF EXISTS expense_participants_rls ON public.expense_participants;
DROP POLICY IF EXISTS expense_participants_select_rls ON public.expense_participants;
DROP POLICY IF EXISTS expense_participants_insert_rls ON public.expense_participants;
DROP POLICY IF EXISTS expense_participants_update_rls ON public.expense_participants;
DROP POLICY IF EXISTS expense_participants_delete_rls ON public.expense_participants;
CREATE POLICY expense_participants_select_rls ON public.expense_participants
    FOR SELECT
    USING (
        EXISTS (
            SELECT 1 FROM public.shared_expenses se
            WHERE se.id = expense_participants.shared_expense_id
              AND public.user_has_workspace_access(se.workspace_id)
        )
    );
CREATE POLICY expense_participants_insert_rls ON public.expense_participants
    FOR INSERT
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.shared_expenses se
            WHERE se.id = expense_participants.shared_expense_id
              AND public.user_can_write_workspace(se.workspace_id)
        )
    );
CREATE POLICY expense_participants_update_rls ON public.expense_participants
    FOR UPDATE
    USING (
        EXISTS (
            SELECT 1 FROM public.shared_expenses se
            WHERE se.id = expense_participants.shared_expense_id
              AND public.user_can_write_workspace(se.workspace_id)
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.shared_expenses se
            WHERE se.id = expense_participants.shared_expense_id
              AND public.user_can_write_workspace(se.workspace_id)
        )
    );
CREATE POLICY expense_participants_delete_rls ON public.expense_participants
    FOR DELETE
    USING (
        EXISTS (
            SELECT 1 FROM public.shared_expenses se
            WHERE se.id = expense_participants.shared_expense_id
              AND public.user_can_write_workspace(se.workspace_id)
        )
    );

DROP POLICY IF EXISTS recurring_bill_members_rls ON public.recurring_bill_members;
DROP POLICY IF EXISTS recurring_bill_members_select_rls ON public.recurring_bill_members;
DROP POLICY IF EXISTS recurring_bill_members_insert_rls ON public.recurring_bill_members;
DROP POLICY IF EXISTS recurring_bill_members_update_rls ON public.recurring_bill_members;
DROP POLICY IF EXISTS recurring_bill_members_delete_rls ON public.recurring_bill_members;
CREATE POLICY recurring_bill_members_select_rls ON public.recurring_bill_members
    FOR SELECT
    USING (
        EXISTS (
            SELECT 1 FROM public.recurring_bills rb
            WHERE rb.id = recurring_bill_members.bill_id
              AND public.user_has_workspace_access(rb.workspace_id)
        )
    );
CREATE POLICY recurring_bill_members_insert_rls ON public.recurring_bill_members
    FOR INSERT
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.recurring_bills rb
            WHERE rb.id = recurring_bill_members.bill_id
              AND public.user_can_write_workspace(rb.workspace_id)
        )
    );
CREATE POLICY recurring_bill_members_update_rls ON public.recurring_bill_members
    FOR UPDATE
    USING (
        EXISTS (
            SELECT 1 FROM public.recurring_bills rb
            WHERE rb.id = recurring_bill_members.bill_id
              AND public.user_can_write_workspace(rb.workspace_id)
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM public.recurring_bills rb
            WHERE rb.id = recurring_bill_members.bill_id
              AND public.user_can_write_workspace(rb.workspace_id)
        )
    );
CREATE POLICY recurring_bill_members_delete_rls ON public.recurring_bill_members
    FOR DELETE
    USING (
        EXISTS (
            SELECT 1 FROM public.recurring_bills rb
            WHERE rb.id = recurring_bill_members.bill_id
              AND public.user_can_write_workspace(rb.workspace_id)
        )
    );

-- 4. Least-privilege audit_log RLS + narrow onboarding audit RPC
-- Use ENABLE ROW LEVEL SECURITY without FORCE ROW LEVEL SECURITY on audit_log,
-- workspace_invitations, and workspace_memberships so validated SECURITY DEFINER
-- functions owned by a NOSUPERUSER NOBYPASSRLS role (Cloud SQL / RDS) operate cleanly,
-- while udharbook_app (non-owner) remains strictly enforced by RLS policies.
ALTER TABLE public.audit_log NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_invitations NO FORCE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_memberships NO FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS audit_log_rls ON public.audit_log;
DROP POLICY IF EXISTS audit_log_select_rls ON public.audit_log;
DROP POLICY IF EXISTS audit_log_insert_rls ON public.audit_log;
CREATE POLICY audit_log_select_rls ON public.audit_log
    FOR SELECT
    USING (
        (workspace_id IS NOT NULL AND public.user_is_workspace_admin(workspace_id))
        OR (workspace_id IS NULL AND actor_id = public.current_app_user_id())
    );
CREATE POLICY audit_log_insert_rls ON public.audit_log
    FOR INSERT
    WITH CHECK (
        (
            workspace_id IS NOT NULL
            AND actor_id = public.current_app_user_id()
            AND public.user_can_write_workspace(workspace_id)
        )
        OR (
            workspace_id IS NULL
            AND actor_id = public.current_app_user_id()
        )
    );

CREATE OR REPLACE FUNCTION public.record_invitation_acceptance_audit(
    p_invitation_id UUID,
    p_workspace_id UUID,
    p_effective_role public.workspace_role,
    p_actor_ip TEXT DEFAULT NULL,
    p_actor_user_agent TEXT DEFAULT NULL
)
RETURNS VOID AS $$
DECLARE
    v_uid UUID;
    v_ip INET;
    v_ua TEXT;
    v_inv public.workspace_invitations%ROWTYPE;
    v_member_role public.workspace_role;
    v_member_active BOOLEAN;
    v_already_logged BOOLEAN := FALSE;
BEGIN
    v_uid := public.current_app_user_id();
    IF v_uid IS NULL OR p_invitation_id IS NULL OR p_workspace_id IS NULL OR p_effective_role IS NULL THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Valid authentication and invitation context required.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT wi.* INTO v_inv
    FROM public.workspace_invitations wi
    WHERE wi.id = p_invitation_id
      AND wi.workspace_id = p_workspace_id;

    IF NOT FOUND OR v_inv.accepted_by IS DISTINCT FROM v_uid OR v_inv.accepted_at IS NULL THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Invitation acceptance verification failed.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT wm.role, wm.is_active
    INTO v_member_role, v_member_active
    FROM public.workspace_memberships wm
    WHERE wm.workspace_id = p_workspace_id
      AND wm.user_id = v_uid;

    IF NOT FOUND OR v_member_active IS NOT TRUE OR v_member_role IS DISTINCT FROM p_effective_role THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Active membership role mismatch for invitation audit.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM public.audit_log al
        WHERE al.workspace_id = p_workspace_id
          AND al.entity_type = 'workspace_invitation'
          AND al.entity_id = p_invitation_id
          AND al.action = 'UPDATE'
          AND al.actor_id = v_uid
    ) INTO v_already_logged;

    IF v_already_logged IS TRUE THEN
        RETURN;
    END IF;

    BEGIN
        v_ip := NULLIF(pg_catalog.btrim(COALESCE(p_actor_ip, '')), '')::INET;
    EXCEPTION
        WHEN invalid_text_representation THEN
            v_ip := NULL;
    END;

    v_ua := NULLIF(pg_catalog.btrim(COALESCE(p_actor_user_agent, '')), '');
    IF v_ua IS NOT NULL AND pg_catalog.char_length(v_ua) > 255 THEN
        v_ua := pg_catalog.left(v_ua, 255);
    END IF;

    INSERT INTO public.audit_log (
        entity_type,
        entity_id,
        workspace_id,
        action,
        actor_id,
        actor_ip,
        actor_user_agent,
        changes,
        snapshot,
        server_version
    ) VALUES (
        'workspace_invitation',
        p_invitation_id,
        p_workspace_id,
        'UPDATE',
        v_uid,
        v_ip,
        v_ua,
        '{"status":"pending"}'::JSONB,
        pg_catalog.jsonb_build_object(
            'id', p_invitation_id::TEXT,
            'status', 'accepted',
            'accepted_by', v_uid::TEXT
        ),
        pg_catalog.nextval('public.server_version_seq')
    );

    INSERT INTO public.audit_log (
        entity_type,
        entity_id,
        workspace_id,
        action,
        actor_id,
        actor_ip,
        actor_user_agent,
        changes,
        snapshot,
        server_version
    ) VALUES (
        'workspace_membership',
        v_uid,
        p_workspace_id,
        'CREATE',
        v_uid,
        v_ip,
        v_ua,
        NULL,
        pg_catalog.jsonb_build_object(
            'workspace_id', p_workspace_id::TEXT,
            'user_id', v_uid::TEXT,
            'role', p_effective_role::TEXT,
            'invitation_id', p_invitation_id::TEXT
        ),
        pg_catalog.nextval('public.server_version_seq')
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

-- 5. public.users tenant isolation & verified email lifecycle upsert RPC
-- NOTE: Deliberately use ENABLE ROW LEVEL SECURITY without FORCE ROW LEVEL SECURITY
-- so SECURITY DEFINER functions owned by the table owner operate cleanly without
-- requiring SUPERUSER or BYPASSRLS privileges in managed PostgreSQL.
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS users_select_rls ON public.users;
CREATE POLICY users_select_rls ON public.users
    FOR SELECT
    USING (
        id = public.current_app_user_id()
        OR public.users_share_active_workspace(id)
    );

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        REVOKE ALL ON TABLE public.users FROM PUBLIC;
        REVOKE ALL ON TABLE public.users FROM udharbook_app;
        GRANT SELECT (
            id,
            display_name,
            email,
            avatar_url,
            timezone,
            is_active,
            created_at,
            updated_at
        ) ON TABLE public.users TO udharbook_app;
    ELSE
        REVOKE ALL ON TABLE public.users FROM PUBLIC;
    END IF;
END $$;

CREATE OR REPLACE FUNCTION public.upsert_authenticated_user(
    p_auth_provider_id TEXT,
    p_display_name TEXT,
    p_verified_email TEXT DEFAULT NULL,
    p_email_verified BOOLEAN DEFAULT FALSE,
    p_phone TEXT DEFAULT NULL,
    p_avatar_url TEXT DEFAULT NULL
)
RETURNS UUID AS $$
DECLARE
    v_auth_uid TEXT;
    v_display_name TEXT;
    v_trusted_email TEXT;
    v_phone TEXT;
    v_avatar_url TEXT;
    v_user_id UUID;
BEGIN
    v_auth_uid := NULLIF(pg_catalog.btrim(COALESCE(p_auth_provider_id, '')), '');
    IF v_auth_uid IS NULL THEN
        RAISE EXCEPTION 'AUTH_BAD_REQUEST: auth_provider_id is required.'
            USING ERRCODE = 'invalid_parameter_value';
    END IF;

    v_display_name := COALESCE(
        NULLIF(pg_catalog.btrim(COALESCE(p_display_name, '')), ''),
        'User'
    );

    -- Verified email lifecycle: ONLY retain/update email when Firebase verified email is TRUE.
    -- When a subsequent login has email_verified = false or missing email claim, clear stale DB email to NULL
    -- while preserving user id, phone, and active workspace memberships for phone-only auth & account recovery.
    IF p_email_verified IS TRUE THEN
        v_trusted_email := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(p_verified_email, ''))), '');
    ELSE
        v_trusted_email := NULL;
    END IF;

    v_phone := NULLIF(pg_catalog.btrim(COALESCE(p_phone, '')), '');
    v_avatar_url := NULLIF(pg_catalog.btrim(COALESCE(p_avatar_url, '')), '');

    INSERT INTO public.users (
        auth_provider_id,
        display_name,
        email,
        phone,
        avatar_url
    )
    VALUES (
        v_auth_uid,
        v_display_name,
        v_trusted_email,
        v_phone,
        v_avatar_url
    )
    ON CONFLICT (auth_provider_id) DO UPDATE
    SET display_name = EXCLUDED.display_name,
        email = EXCLUDED.email,
        phone = COALESCE(EXCLUDED.phone, public.users.phone),
        avatar_url = COALESCE(EXCLUDED.avatar_url, public.users.avatar_url),
        updated_at = pg_catalog.now()
    RETURNING id INTO v_user_id;

    RETURN v_user_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

-- 6. Preserve existing workspace privileges during invitation acceptance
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
    v_existing_active BOOLEAN;
    v_effective_role public.workspace_role;
    v_final_role public.workspace_role;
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

    IF v_inv.role IS NULL OR v_inv.role NOT IN ('editor'::public.workspace_role, 'viewer'::public.workspace_role) THEN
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

    IF NOT FOUND OR v_user_active IS NOT TRUE THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Authenticated user account is not active.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    v_claimed_email := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(p_verified_email, ''))), '');
    IF v_claimed_email IS NOT NULL AND (v_db_email IS NULL OR v_db_email <> v_claimed_email) THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Invitation recipient mismatch: authenticated user does not match the invited recipient.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    IF v_inv_email IS NOT NULL AND v_db_email IS NOT NULL AND v_db_email = v_inv_email THEN
        v_matched := TRUE;
    END IF;
    IF v_matched IS NOT TRUE AND v_inv_phone IS NOT NULL AND v_db_phone IS NOT NULL AND v_db_phone = v_inv_phone THEN
        v_matched := TRUE;
    END IF;

    IF v_matched IS NOT TRUE THEN
        RAISE EXCEPTION 'INV_FORBIDDEN: Invitation recipient mismatch: authenticated user does not match the invited recipient.'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Lock any existing membership row to prevent concurrent privilege downgrade/escalation races.
    SELECT wm.role, wm.is_active
    INTO v_existing_role, v_existing_active
    FROM public.workspace_memberships wm
    WHERE wm.workspace_id = v_inv.workspace_id
      AND wm.user_id = v_uid
    FOR UPDATE;

    IF FOUND THEN
        IF v_existing_role = 'owner'::public.workspace_role THEN
            RAISE EXCEPTION 'INV_CONFLICT: User is already the workspace owner.'
                USING ERRCODE = 'unique_violation';
        END IF;

        IF v_existing_active IS TRUE THEN
            IF v_existing_role = 'admin'::public.workspace_role THEN
                RAISE EXCEPTION 'INV_CONFLICT: User is already a workspace administrator and cannot be downgraded via invitation.'
                    USING ERRCODE = 'unique_violation';
            ELSIF v_existing_role = 'editor'::public.workspace_role THEN
                -- Non-downgrading policy: active editor accepting a viewer invite retains editor.
                v_effective_role := 'editor'::public.workspace_role;
            ELSE
                v_effective_role := v_inv.role;
            END IF;
        ELSE
            -- Previously removed/inactive member (even if former admin): reactivate strictly at the invited role.
            v_effective_role := v_inv.role;
        END IF;
    ELSE
        v_effective_role := v_inv.role;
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
    VALUES (v_inv.workspace_id, v_uid, v_effective_role, pg_catalog.now(), TRUE)
    ON CONFLICT (workspace_id, user_id)
    DO UPDATE SET
        role = CASE
            WHEN public.workspace_memberships.role = 'owner'::public.workspace_role
                THEN 'owner'::public.workspace_role
            WHEN public.workspace_memberships.is_active IS TRUE
                 AND public.workspace_memberships.role = 'admin'::public.workspace_role
                THEN 'admin'::public.workspace_role
            WHEN public.workspace_memberships.is_active IS TRUE
                 AND public.workspace_memberships.role = 'editor'::public.workspace_role
                THEN 'editor'::public.workspace_role
            ELSE EXCLUDED.role
        END,
        is_active = TRUE,
        accepted_at = pg_catalog.now(),
        updated_at = pg_catalog.now()
    RETURNING role INTO v_final_role;

    out_invitation_id := v_inv.id;
    out_workspace_id := v_inv.workspace_id;
    out_role := v_final_role;
    RETURN NEXT;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

-- 7. Managed PostgreSQL portability: decouple per-workspace sync version state from FORCE-RLS workspaces
CREATE TABLE IF NOT EXISTS public.workspace_sync_state (
    workspace_id    UUID PRIMARY KEY REFERENCES public.workspaces(id) ON DELETE CASCADE,
    current_version BIGINT NOT NULL DEFAULT 0,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

-- Enable RLS without FORCE ROW LEVEL SECURITY so the table/function owner does not need
-- SUPERUSER or BYPASSRLS, while revoking all direct access from PUBLIC and udharbook_app.
ALTER TABLE public.workspace_sync_state ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
    REVOKE ALL ON TABLE public.workspace_sync_state FROM PUBLIC;
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        REVOKE ALL ON TABLE public.workspace_sync_state FROM udharbook_app;
    END IF;
END $$;

INSERT INTO public.workspace_sync_state (workspace_id, current_version, updated_at)
SELECT
    w.id,
    GREATEST(
        COALESCE(w.current_version, 0),
        COALESCE((SELECT MAX(p.server_version) FROM public.persons p WHERE p.workspace_id = w.id), 0),
        COALESCE((SELECT MAX(lt.server_version) FROM public.ledger_transactions lt WHERE lt.workspace_id = w.id), 0),
        COALESCE((SELECT MAX(se.server_version) FROM public.shared_expenses se WHERE se.workspace_id = w.id), 0),
        COALESCE((SELECT MAX(s.server_version) FROM public.settlements s WHERE s.workspace_id = w.id), 0),
        COALESCE((SELECT MAX(r.server_version) FROM public.reminders r WHERE r.workspace_id = w.id), 0),
        COALESCE((SELECT MAX(rb.server_version) FROM public.recurring_bills rb WHERE rb.workspace_id = w.id), 0),
        COALESCE((SELECT MAX(cb.server_version) FROM public.category_budgets cb WHERE cb.workspace_id = w.id), 0),
        0
    ),
    pg_catalog.now()
FROM public.workspaces w
ON CONFLICT (workspace_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.init_workspace_sync_state()
RETURNS TRIGGER AS $$
BEGIN
    INSERT INTO public.workspace_sync_state (workspace_id, current_version, updated_at)
    VALUES (NEW.id, COALESCE(NEW.current_version, 0), pg_catalog.now())
    ON CONFLICT (workspace_id) DO NOTHING;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

DROP TRIGGER IF EXISTS trg_init_workspace_sync_state ON public.workspaces;
CREATE TRIGGER trg_init_workspace_sync_state
    AFTER INSERT ON public.workspaces
    FOR EACH ROW EXECUTE FUNCTION public.init_workspace_sync_state();

CREATE OR REPLACE FUNCTION public.lock_workspace_sync_state(ws_id UUID)
RETURNS BIGINT AS $$
DECLARE
    v_ver BIGINT;
BEGIN
    IF ws_id IS NULL OR public.user_can_write_workspace(ws_id) IS NOT TRUE THEN
        RAISE EXCEPTION 'Workspace % not found or write access denied', ws_id
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT wss.current_version INTO v_ver
    FROM public.workspace_sync_state wss
    WHERE wss.workspace_id = ws_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Workspace sync state % not found', ws_id
            USING ERRCODE = 'no_data_found';
    END IF;

    RETURN v_ver;
END;
$$ LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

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
        IF caller_role IS NULL OR caller_role NOT IN (
            'owner'::public.workspace_role,
            'admin'::public.workspace_role,
            'editor'::public.workspace_role
        ) THEN
            RAISE EXCEPTION 'Workspace % not found or access denied', NEW.workspace_id
                USING ERRCODE = 'insufficient_privilege';
        END IF;
    END IF;

    -- Atomically lock and increment workspace_sync_state without updating FORCE-RLS public.workspaces.
    UPDATE public.workspace_sync_state
    SET current_version = current_version + 1,
        updated_at = pg_catalog.now()
    WHERE workspace_id = NEW.workspace_id
    RETURNING current_version INTO next_ver;

    IF next_ver IS NULL THEN
        RAISE EXCEPTION 'Workspace % not found or sync state missing', NEW.workspace_id;
    END IF;

    NEW.server_version := next_ver;
    NEW.updated_at := pg_catalog.now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp;

-- 8. Explicit least-privilege function execution grants
REVOKE ALL ON FUNCTION public.user_can_write_workspace(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.users_share_active_workspace(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.record_invitation_acceptance_audit(UUID, UUID, public.workspace_role, TEXT, TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.upsert_authenticated_user(TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.accept_workspace_invitation(TEXT, TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.lock_workspace_sync_state(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.init_workspace_sync_state() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.set_server_version() FROM PUBLIC;

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        GRANT EXECUTE ON FUNCTION public.user_can_write_workspace(UUID) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.users_share_active_workspace(UUID) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.record_invitation_acceptance_audit(UUID, UUID, public.workspace_role, TEXT, TEXT) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.upsert_authenticated_user(TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.accept_workspace_invitation(TEXT, TEXT) TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.lock_workspace_sync_state(UUID) TO udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.init_workspace_sync_state() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.set_server_version() FROM udharbook_app;
    END IF;
END $$;
