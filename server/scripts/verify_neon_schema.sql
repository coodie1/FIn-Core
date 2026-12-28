-- ============================================================
-- UdharBook v1.0 — Post-Migration Security Verification Script
-- Target: Neon PostgreSQL 16 (read-only SELECT checks ONLY)
--
-- Usage: Run via psql or Neon SQL Editor as neondb_owner AFTER
-- applying migrations 001–015 via `server/bin/migrate.dart --apply`.
-- Zero writes, zero destructive operations, zero broad grants.
-- ============================================================

\echo '=== 1. Connected Identity & Database ==='
SELECT current_database(), current_user, session_user, version();

\echo '=== 2. Expected Extensions ==='
SELECT extname, extversion
FROM pg_extension
WHERE extname IN ('pgcrypto', 'uuid-ossp')
ORDER BY extname;

\echo '=== 3. Migration Bookkeeping (expect exactly 15 rows, versions 1..15) ==='
SELECT COUNT(*) AS migration_count, MIN(version) AS min_ver, MAX(version) AS max_ver
FROM public.schema_migrations;

SELECT version, name, applied_at
FROM public.schema_migrations
ORDER BY version;

\echo '=== 4. Expected Public Tables & Ownership (expect 18 tables owned by neondb_owner) ==='
SELECT tablename, tableowner
FROM pg_tables
WHERE schemaname = 'public'
ORDER BY tablename;

\echo '=== 5. Row-Level Security Flags (ENABLE vs FORCE) ==='
SELECT
    c.relname AS table_name,
    c.relrowsecurity AS rls_enabled,
    c.relforcerowsecurity AS rls_forced,
    pg_get_userbyid(c.relowner) AS owner_role
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relkind = 'r'
ORDER BY c.relname;

\echo '=== 6. Installed RLS Policies ==='
SELECT tablename, policyname, cmd, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
ORDER BY tablename, policyname;

\echo '=== 7. Runtime Role Attributes (udharbook_app MUST be NOSUPERUSER NOBYPASSRLS etc.) ==='
SELECT
    rolname,
    rolcanlogin,
    rolsuper,
    rolcreatedb,
    rolcreaterole,
    rolreplication,
    rolbypassrls,
    rolconnlimit
FROM pg_roles
WHERE rolname = 'udharbook_app';

\echo '=== 8. Runtime Role Memberships (expect 0 rows — no privileged role inheritance) ==='
SELECT r.rolname AS member_of
FROM pg_auth_members m
JOIN pg_roles r ON r.oid = m.roleid
JOIN pg_roles u ON u.oid = m.member
WHERE u.rolname = 'udharbook_app';

\echo '=== 9. Table Grants for udharbook_app ==='
-- Expect:
--   - users: NO table-level ALL (column-level SELECT checked in section 10)
--   - workspace_sync_state: 0 rows (all revoked in 013)
--   - audit_log: SELECT, INSERT only (no UPDATE/DELETE)
--   - schema_migrations: SELECT ONLY (enforced automatically by Migration 014)
SELECT table_name, string_agg(privilege_type, ', ' ORDER BY privilege_type) AS privileges
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND grantee = 'udharbook_app'
GROUP BY table_name
ORDER BY table_name;

\echo '=== 9b. Excessive Privileges Check Across ALL 18 Tables (expect 0 rows) ==='
SELECT c.relname AS tablename,
       pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRUNCATE') AS can_truncate,
       pg_catalog.has_table_privilege('udharbook_app', c.oid, 'REFERENCES') AS can_references,
       pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRIGGER') AS can_trigger
FROM pg_catalog.pg_class c
JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relkind IN ('r', 'p')
  AND (
      pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRUNCATE')
      OR pg_catalog.has_table_privilege('udharbook_app', c.oid, 'REFERENCES')
      OR pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRIGGER')
  )
ORDER BY c.relname;

\echo '=== 9c. Default ACLs on public schema (review pg_default_acl) ==='
SELECT r.rolname AS owner_role,
       n.nspname AS schema_name,
       d.defaclobjtype AS object_type,
       d.defaclacl
FROM pg_default_acl d
JOIN pg_roles r ON r.oid = d.defaclrole
LEFT JOIN pg_namespace n ON n.oid = d.defaclnamespace
WHERE n.nspname = 'public' OR d.defaclnamespace = 0
ORDER BY r.rolname, n.nspname, d.defaclobjtype;

\echo '=== 10. Column-Level Grants on public.users for udharbook_app ==='
SELECT column_name, privilege_type
FROM information_schema.role_column_grants
WHERE table_schema = 'public'
  AND table_name = 'users'
  AND grantee = 'udharbook_app'
ORDER BY column_name, privilege_type;

\echo '=== 11. Sequence Grants for udharbook_app ==='
SELECT sequence_schema, sequence_name,
       has_sequence_privilege('udharbook_app', format('%I.%I', sequence_schema, sequence_name), 'USAGE') AS can_usage,
       has_sequence_privilege('udharbook_app', format('%I.%I', sequence_schema, sequence_name), 'SELECT') AS can_select,
       has_sequence_privilege('udharbook_app', format('%I.%I', sequence_schema, sequence_name), 'UPDATE') AS can_update
FROM information_schema.sequences
WHERE sequence_schema = 'public'
ORDER BY sequence_name;

\echo '=== 12. Public Functions: SECURITY DEFINER, search_path, & EXECUTE Privileges ==='
SELECT
    p.proname AS function_name,
    pg_get_function_identity_arguments(p.oid) AS args,
    pg_get_userbyid(p.proowner) AS owner_role,
    p.prosecdef AS security_definer,
    p.proconfig AS function_config,
    has_function_privilege('public', p.oid, 'EXECUTE') AS public_can_exec,
    has_function_privilege('udharbook_app', p.oid, 'EXECUTE') AS app_can_exec
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
ORDER BY p.proname, args;

\echo '=== 13. Cross-Tenant Isolation Check (non-destructive, zero writes) ==='
-- Verifies RLS returns 0 workspace rows when app.current_user_id is unset.
BEGIN;
SET LOCAL ROLE udharbook_app;
SELECT set_config('app.current_user_id', '', true);
SELECT COUNT(*) AS workspaces_visible_without_context FROM public.workspaces;
SELECT COUNT(*) AS txns_visible_without_context FROM public.ledger_transactions;
SELECT COUNT(*) AS users_visible_without_context FROM public.users;
ROLLBACK;

-- Migration 014 automatically enables RLS on public.schema_migrations,
-- revokes all privileges from PUBLIC and udharbook_app, grants SELECT only
-- to udharbook_app (for GET /api/v1/version), and hardens search_path =
-- pg_catalog, public, pg_temp + revokes trigger EXECUTE on 004/007/010 functions.
