-- ============================================================
-- MIGRATION 015: Revoke Excessive Table Privileges & Default ACLs
--
-- Root Cause Confirmed on Live Neon Production (PostgreSQL 16.16):
--   1. Migration 004 line 251 executed:
--        GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO udharbook_app;
--      which granted TRUNCATE, REFERENCES, and TRIGGER on all 15 tables
--      created in Migrations 001–004.
--   2. Migration 004 lines 254–256 executed:
--        ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO udharbook_app;
--        ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO udharbook_app;
--        ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON ROUTINES TO udharbook_app;
--      which automatically granted ALL privileges on every subsequent table,
--      sequence, and function created by the migration owner (neondb_owner on Neon).
--   3. Migration 009 line 34 executed:
--        GRANT ALL PRIVILEGES ON TABLE refresh_tokens TO udharbook_app;
--      re-granting TRUNCATE, REFERENCES, and TRIGGER on refresh_tokens.
--
--   (schema_migrations, users, and workspace_sync_state were already stripped
--    by REVOKE ALL in Migrations 013 and 014.)
--
-- Remediation:
--   1. Revoke TRUNCATE, REFERENCES, and TRIGGER from PUBLIC and udharbook_app
--      across all 15 affected public tables.
--   2. Re-assert append-only privileges (SELECT, INSERT only) on audit_log and
--      preserve SELECT/INSERT/UPDATE/DELETE CRUD privileges on the other 14
--      mutable runtime tables (foreign keys, triggers, and RLS operate using
--      table-owner/existing schema definitions and do not require REFERENCES or
--      TRIGGER privileges on the runtime role).
--   3. Clear excessive ALTER DEFAULT PRIVILEGES entries for udharbook_app and
--      PUBLIC on public schema (and inspect pg_default_acl for any administrable
--      object-creating role) so future tables never auto-grant excessive rights.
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
    acl_rec RECORD;
BEGIN
    FOREACH tbl IN ARRAY target_tables LOOP
        IF pg_catalog.to_regclass(pg_catalog.format('public.%I', tbl)) IS NOT NULL THEN
            -- Remove dangerous/DDL privileges from PUBLIC
            EXECUTE pg_catalog.format(
                'REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLE public.%I FROM PUBLIC',
                tbl
            );
            IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
                -- Remove excessive privileges from runtime role while keeping
                -- legitimate DML intact (existing FKs, triggers, and RLS unaffected).
                EXECUTE pg_catalog.format(
                    'REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLE public.%I FROM udharbook_app',
                    tbl
                );
                IF tbl = 'audit_log' THEN
                    -- Re-assert append-only contract on audit_log
                    EXECUTE 'REVOKE UPDATE, DELETE ON TABLE public.audit_log FROM udharbook_app';
                    EXECUTE 'GRANT SELECT, INSERT ON TABLE public.audit_log TO udharbook_app';
                ELSE
                    EXECUTE pg_catalog.format(
                        'GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.%I TO udharbook_app',
                        tbl
                    );
                END IF;
            END IF;
        END IF;
    END LOOP;

    -- Defensive re-assertion on the 3 already-hardened tables (no-op if unchanged)
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        IF pg_catalog.to_regclass('public.schema_migrations') IS NOT NULL THEN
            EXECUTE 'REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON TABLE public.schema_migrations FROM udharbook_app';
            EXECUTE 'GRANT SELECT ON TABLE public.schema_migrations TO udharbook_app';
        END IF;
        IF pg_catalog.to_regclass('public.users') IS NOT NULL THEN
            EXECUTE 'REVOKE ALL ON TABLE public.users FROM udharbook_app';
            EXECUTE 'GRANT SELECT (id, display_name, email, avatar_url, timezone, is_active, created_at, updated_at) ON TABLE public.users TO udharbook_app';
        END IF;
        IF pg_catalog.to_regclass('public.workspace_sync_state') IS NOT NULL THEN
            EXECUTE 'REVOKE ALL ON TABLE public.workspace_sync_state FROM udharbook_app';
        END IF;
    END IF;

    -- Clear excessive default ACLs for current_user (e.g., neondb_owner on Neon)
    BEGIN
        ALTER DEFAULT PRIVILEGES IN SCHEMA public
            REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLES FROM PUBLIC;
        IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
            ALTER DEFAULT PRIVILEGES IN SCHEMA public
                REVOKE ALL ON TABLES FROM udharbook_app;
            ALTER DEFAULT PRIVILEGES IN SCHEMA public
                REVOKE ALL ON SEQUENCES FROM udharbook_app;
            ALTER DEFAULT PRIVILEGES IN SCHEMA public
                REVOKE EXECUTE ON FUNCTIONS FROM udharbook_app;
        END IF;
    EXCEPTION
        WHEN insufficient_privilege THEN NULL;
    END;

    -- Also inspect pg_default_acl dynamically for any other administrable
    -- object-creating role granting default privileges on public (or globally).
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        FOR acl_rec IN
            SELECT DISTINCT
                r.rolname AS role_name,
                n.nspname AS schema_name,
                d.defaclobjtype AS obj_type
            FROM pg_catalog.pg_default_acl d
            JOIN pg_catalog.pg_roles r ON r.oid = d.defaclrole
            LEFT JOIN pg_catalog.pg_namespace n ON n.oid = d.defaclnamespace
            WHERE n.nspname = 'public' OR d.defaclnamespace = 0
        LOOP
            BEGIN
                IF acl_rec.schema_name = 'public' THEN
                    IF acl_rec.obj_type = 'r' THEN
                        EXECUTE pg_catalog.format(
                            'ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public REVOKE ALL ON TABLES FROM udharbook_app',
                            acl_rec.role_name
                        );
                        EXECUTE pg_catalog.format(
                            'ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLES FROM PUBLIC',
                            acl_rec.role_name
                        );
                    ELSIF acl_rec.obj_type = 'S' THEN
                        EXECUTE pg_catalog.format(
                            'ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public REVOKE ALL ON SEQUENCES FROM udharbook_app',
                            acl_rec.role_name
                        );
                    ELSIF acl_rec.obj_type = 'f' THEN
                        EXECUTE pg_catalog.format(
                            'ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM udharbook_app',
                            acl_rec.role_name
                        );
                    END IF;
                ELSIF acl_rec.schema_name IS NULL THEN
                    IF acl_rec.obj_type = 'r' THEN
                        EXECUTE pg_catalog.format(
                            'ALTER DEFAULT PRIVILEGES FOR ROLE %I REVOKE ALL ON TABLES FROM udharbook_app',
                            acl_rec.role_name
                        );
                    ELSIF acl_rec.obj_type = 'S' THEN
                        EXECUTE pg_catalog.format(
                            'ALTER DEFAULT PRIVILEGES FOR ROLE %I REVOKE ALL ON SEQUENCES FROM udharbook_app',
                            acl_rec.role_name
                        );
                    ELSIF acl_rec.obj_type = 'f' THEN
                        EXECUTE pg_catalog.format(
                            'ALTER DEFAULT PRIVILEGES FOR ROLE %I REVOKE EXECUTE ON FUNCTIONS FROM udharbook_app',
                            acl_rec.role_name
                        );
                    END IF;
                END IF;
            EXCEPTION
                WHEN insufficient_privilege THEN NULL;
            END;
        END LOOP;
    END IF;
END $$;
