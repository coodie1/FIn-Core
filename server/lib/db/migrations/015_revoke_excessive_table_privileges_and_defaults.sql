-- ============================================================
-- MIGRATION 015: Narrow Least-Privilege Table Grants & Default ACLs
--
-- Root Cause Confirmed on Live Neon Production (PostgreSQL 16.16):
--   1. Migration 004 line 251 executed:
--        GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO udharbook_app;
--      granting TRUNCATE, REFERENCES, and TRIGGER on all 15 tables created
--      in Migrations 001–004.
--   2. Migration 004 lines 254–256 executed:
--        ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO udharbook_app;
--        ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO udharbook_app;
--        ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON ROUTINES TO udharbook_app;
--      causing subsequent tables/sequences/routines created by the migration
--      owner (neondb_owner on Neon) to inherit excessive grants.
--   3. Migration 009 line 34 executed:
--        GRANT ALL PRIVILEGES ON TABLE refresh_tokens TO udharbook_app;
--      re-granting TRUNCATE, REFERENCES, and TRIGGER on refresh_tokens.
--
-- Scope (Strictly Narrow):
--   - Modifies ONLY the 15 affected public tables (no blanket DML GRANTs —
--     existing legitimate DML privileges are preserved solely by revoking
--     unnecessary privileges).
--   - Modifies ALTER DEFAULT PRIVILEGES ONLY for current_user (the executing
--     migration owner) and ONLY IN SCHEMA public.
--   - Does NOT modify unrelated roles, unrelated schemas, extensions, or
--     global (database-wide) default privileges.
--   - Does NOT swallow insufficient_privilege errors: any failed revocation
--     or unmet postcondition raises an exception and rolls back Migration 015.
--   - Global/other-role pg_default_acl entries are inspected read-only and
--     logged via RAISE WARNING only.
--
-- Residual Limitation (PostgreSQL Implicit PUBLIC EXECUTE):
--   PostgreSQL grants EXECUTE on newly created functions to PUBLIC globally by
--   default. A schema-scoped ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE
--   EXECUTE ON FUNCTIONS FROM PUBLIC does NOT override that built-in global
--   default. We deliberately do not alter global defaults here; every new
--   function must issue explicit per-function REVOKE ALL ... FROM PUBLIC and
--   targeted GRANT EXECUTE statements (enforced by server/test/migrations_test.dart).
-- ============================================================

DO $$
DECLARE
    tbl TEXT;
    target_tables TEXT[] := ARRAY[
        'audit_log',
        'category_budgets',
        'expense_participants',
        'ledger_transactions',
        'persons',
        'recurring_bill_members',
        'recurring_bills',
        'refresh_tokens',
        'reminders',
        'settlements',
        'shared_expenses',
        'transaction_parties',
        'workspace_invitations',
        'workspace_memberships',
        'workspaces'
    ];
    hardened_tables TEXT[] := ARRAY[
        'schema_migrations',
        'users',
        'workspace_sync_state'
    ];
    has_app_role BOOLEAN;
    offending_list TEXT;
    fn_offenders TEXT;
    acl_warn RECORD;
    curr_user_acl_bad BOOLEAN;
    req_ok BOOLEAN;
    col_bad BOOLEAN;
BEGIN
    has_app_role := EXISTS (
        SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app'
    );

    IF NOT has_app_role THEN
        RAISE NOTICE 'Migration 015: role udharbook_app does not exist in this bootstrap environment; applying PUBLIC revocations only.';
    END IF;

    -- 1. Validate required tables exist when runtime role is present (fail closed).
    IF has_app_role THEN
        FOREACH tbl IN ARRAY (target_tables || hardened_tables) LOOP
            IF pg_catalog.to_regclass(pg_catalog.format('public.%I', tbl)) IS NULL THEN
                RAISE EXCEPTION 'Migration 015 aborted: required table public.% is missing.', tbl;
            END IF;
        END LOOP;
    END IF;

    -- 2. Revoke ONLY excessive privileges on the 15 affected tables.
    --    NO blanket GRANT SELECT/INSERT/UPDATE/DELETE is issued — existing
    --    legitimate DML privileges remain unchanged without widening access.
    FOREACH tbl IN ARRAY target_tables LOOP
        IF pg_catalog.to_regclass(pg_catalog.format('public.%I', tbl)) IS NOT NULL THEN
            EXECUTE pg_catalog.format(
                'REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLE public.%I FROM PUBLIC',
                tbl
            );
            IF has_app_role THEN
                EXECUTE pg_catalog.format(
                    'REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLE public.%I FROM udharbook_app',
                    tbl
                );
                IF tbl = 'audit_log' THEN
                    -- Re-assert append-only contract on audit_log (never grant UPDATE/DELETE).
                    EXECUTE 'REVOKE UPDATE, DELETE ON TABLE public.audit_log FROM udharbook_app';
                END IF;
            END IF;
        END IF;
    END LOOP;

    -- 3. Narrow ALTER DEFAULT PRIVILEGES strictly to current_user + schema public.
    --    No EXCEPTION handler: insufficient_privilege fails and rolls back.
    ALTER DEFAULT PRIVILEGES IN SCHEMA public
        REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLES FROM PUBLIC;

    IF has_app_role THEN
        ALTER DEFAULT PRIVILEGES IN SCHEMA public
            REVOKE ALL ON TABLES FROM udharbook_app;
        ALTER DEFAULT PRIVILEGES IN SCHEMA public
            REVOKE ALL ON SEQUENCES FROM udharbook_app;
        ALTER DEFAULT PRIVILEGES IN SCHEMA public
            REVOKE EXECUTE ON FUNCTIONS FROM udharbook_app;
    END IF;

    -- 4. Read-only audit of unrelated roles / global default ACLs (zero mutations).
    IF has_app_role THEN
        FOR acl_warn IN
            SELECT
                r.rolname AS role_name,
                COALESCE(n.nspname, '<GLOBAL>') AS schema_name,
                d.defaclobjtype::text AS obj_type,
                d.defaclacl::text AS acl_text
            FROM pg_catalog.pg_default_acl d
            JOIN pg_catalog.pg_roles r ON r.oid = d.defaclrole
            LEFT JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
            WHERE (r.rolname <> current_user OR d.defaclnamespace = 0)
              AND (
                  d.defaclacl::text LIKE '%udharbook_app=%'
                  OR (
                      d.defaclobjtype = 'r'
                      AND d.defaclacl::text ~ '([{,])=[^/]*[Dxt]'
                  )
              )
            ORDER BY r.rolname, schema_name, obj_type
        LOOP
            RAISE WARNING 'Migration 015 read-only ACL notice: role=% schema=% type=% acl=% (not modified; review separately).',
                acl_warn.role_name, acl_warn.schema_name, acl_warn.obj_type, acl_warn.acl_text;
        END LOOP;
    END IF;

    -- 5. Fail-closed effective privilege postcondition assertions.
    IF has_app_role THEN
        -- 5a. All 18 public tables must deny TRUNCATE, REFERENCES, and TRIGGER.
        SELECT pg_catalog.string_agg(t.tablename, ', ' ORDER BY t.tablename)
          INTO offending_list
          FROM pg_catalog.pg_tables t
         WHERE t.schemaname = 'public'
           AND t.tablename = ANY(target_tables || hardened_tables)
           AND (
               pg_catalog.has_table_privilege('udharbook_app', pg_catalog.format('public.%I', t.tablename), 'TRUNCATE')
               OR pg_catalog.has_table_privilege('udharbook_app', pg_catalog.format('public.%I', t.tablename), 'REFERENCES')
               OR pg_catalog.has_table_privilege('udharbook_app', pg_catalog.format('public.%I', t.tablename), 'TRIGGER')
           );
        IF offending_list IS NOT NULL THEN
            RAISE EXCEPTION 'Migration 015 postcondition failed: TRUNCATE/REFERENCES/TRIGGER still effective for udharbook_app on: %',
                offending_list;
        END IF;

        -- 5b. audit_log must remain SELECT + INSERT only.
        req_ok :=
            pg_catalog.has_table_privilege('udharbook_app', 'public.audit_log', 'SELECT')
            AND pg_catalog.has_table_privilege('udharbook_app', 'public.audit_log', 'INSERT')
            AND NOT pg_catalog.has_table_privilege('udharbook_app', 'public.audit_log', 'UPDATE')
            AND NOT pg_catalog.has_table_privilege('udharbook_app', 'public.audit_log', 'DELETE');
        IF NOT req_ok THEN
            RAISE EXCEPTION 'Migration 015 postcondition failed: public.audit_log does not match SELECT+INSERT append-only contract for udharbook_app.';
        END IF;

        -- 5c. schema_migrations must remain SELECT only.
        req_ok :=
            pg_catalog.has_table_privilege('udharbook_app', 'public.schema_migrations', 'SELECT')
            AND NOT pg_catalog.has_table_privilege('udharbook_app', 'public.schema_migrations', 'INSERT')
            AND NOT pg_catalog.has_table_privilege('udharbook_app', 'public.schema_migrations', 'UPDATE')
            AND NOT pg_catalog.has_table_privilege('udharbook_app', 'public.schema_migrations', 'DELETE');
        IF NOT req_ok THEN
            RAISE EXCEPTION 'Migration 015 postcondition failed: public.schema_migrations is not SELECT-only for udharbook_app.';
        END IF;

        -- 5d. workspace_sync_state must remain completely inaccessible to udharbook_app.
        IF pg_catalog.has_table_privilege('udharbook_app', 'public.workspace_sync_state', 'SELECT')
           OR pg_catalog.has_table_privilege('udharbook_app', 'public.workspace_sync_state', 'INSERT')
           OR pg_catalog.has_table_privilege('udharbook_app', 'public.workspace_sync_state', 'UPDATE')
           OR pg_catalog.has_table_privilege('udharbook_app', 'public.workspace_sync_state', 'DELETE') THEN
            RAISE EXCEPTION 'Migration 015 postcondition failed: public.workspace_sync_state grants unexpected access to udharbook_app.';
        END IF;

        -- 5e. users must remain column-level SELECT only (no table-level access; sensitive columns hidden).
        IF pg_catalog.has_table_privilege('udharbook_app', 'public.users', 'SELECT')
           OR pg_catalog.has_table_privilege('udharbook_app', 'public.users', 'INSERT')
           OR pg_catalog.has_table_privilege('udharbook_app', 'public.users', 'UPDATE')
           OR pg_catalog.has_table_privilege('udharbook_app', 'public.users', 'DELETE') THEN
            RAISE EXCEPTION 'Migration 015 postcondition failed: public.users retains table-level privilege for udharbook_app.';
        END IF;
        col_bad :=
            pg_catalog.has_column_privilege('udharbook_app', 'public.users', 'auth_provider_id', 'SELECT')
            OR pg_catalog.has_column_privilege('udharbook_app', 'public.users', 'phone', 'SELECT');
        IF col_bad THEN
            RAISE EXCEPTION 'Migration 015 postcondition failed: sensitive columns on public.users are selectable by udharbook_app.';
        END IF;

        -- 5f. current_user's public default ACL must not still grant table/sequence/function privileges to udharbook_app.
        SELECT EXISTS (
            SELECT 1
            FROM pg_catalog.pg_default_acl d
            JOIN pg_catalog.pg_roles r ON r.oid = d.defaclrole
            JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
            WHERE r.rolname = current_user
              AND n.nspname = 'public'
              AND d.defaclacl::text LIKE '%udharbook_app=%'
        ) INTO curr_user_acl_bad;
        IF curr_user_acl_bad THEN
            RAISE EXCEPTION 'Migration 015 postcondition failed: current_user (%) still has default ACL grants to udharbook_app on schema public.',
                current_user;
        END IF;

        -- 5g. Verify no existing security-sensitive public function grants EXECUTE to PUBLIC,
        --     and no trigger-only function grants EXECUTE to udharbook_app.
        SELECT pg_catalog.string_agg(p.proname, ', ' ORDER BY p.proname)
          INTO fn_offenders
          FROM pg_catalog.pg_proc p
          JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public'
           AND (
               (
                   p.proname = ANY(ARRAY[
                       'current_app_user_id',
                       'user_has_workspace_access',
                       'user_workspace_role',
                       'user_is_workspace_admin',
                       'workspace_has_memberships',
                       'can_bootstrap_workspace_owner',
                       'user_can_write_workspace',
                       'users_share_active_workspace',
                       'lookup_workspace_invitation',
                       'accept_workspace_invitation',
                       'record_invitation_acceptance_audit',
                       'upsert_authenticated_user',
                       'lock_workspace_sync_state',
                       'set_server_version',
                       'init_workspace_sync_state',
                       'guard_workspace_update',
                       'guard_workspace_membership_update',
                       'notify_sync_change',
                       'check_transaction_party_workspace',
                       'check_expense_participant_workspace',
                       'check_recurring_bill_member_workspace',
                       'check_settlement_persons_workspace',
                       'check_person_workspace_immutable',
                       'enforce_audit_log_immutability'
                   ])
                   AND pg_catalog.has_function_privilege('public', p.oid, 'EXECUTE')
               )
               OR (
                   p.proname = ANY(ARRAY[
                       'set_server_version',
                       'init_workspace_sync_state',
                       'guard_workspace_update',
                       'guard_workspace_membership_update',
                       'notify_sync_change',
                       'check_transaction_party_workspace',
                       'check_expense_participant_workspace',
                       'check_recurring_bill_member_workspace',
                       'check_settlement_persons_workspace',
                       'check_person_workspace_immutable',
                       'enforce_audit_log_immutability'
                   ])
                   AND pg_catalog.has_function_privilege('udharbook_app', p.oid, 'EXECUTE')
               )
           );
        IF fn_offenders IS NOT NULL THEN
            RAISE EXCEPTION 'Migration 015 postcondition failed: unexpected function EXECUTE privileges on: %',
                fn_offenders;
        END IF;
    END IF;
END $$;
