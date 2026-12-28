-- ============================================================
-- MIGRATION 014: Protect Migration History & Harden Trigger Functions
--
-- Goals:
-- 1. Durably restrict public.schema_migrations so udharbook_app keeps
--    ONLY read-only SELECT (required by GET /api/v1/version) and cannot
--    INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, or TRIGGER.
-- 2. Harden search_path = pg_catalog, public, pg_temp on legacy helper
--    and trigger functions from Migrations 004, 007, and 010 — crucial
--    when the migration owner (e.g., neondb_owner) holds BYPASSRLS.
-- 3. Revoke direct EXECUTE from PUBLIC and udharbook_app on trigger-only
--    functions so callers cannot invoke them outside triggers.
-- ============================================================

-- 1. Durable least-privilege protection on public.schema_migrations
CREATE TABLE IF NOT EXISTS public.schema_migrations (
    version     INTEGER PRIMARY KEY,
    name        TEXT NOT NULL,
    applied_at  TIMESTAMPTZ NOT NULL DEFAULT pg_catalog.now()
);

ALTER TABLE public.schema_migrations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS schema_migrations_select_rls ON public.schema_migrations;
CREATE POLICY schema_migrations_select_rls ON public.schema_migrations
    FOR SELECT
    USING (TRUE);

DO $$ BEGIN
    REVOKE ALL ON TABLE public.schema_migrations FROM PUBLIC;
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        REVOKE ALL ON TABLE public.schema_migrations FROM udharbook_app;
        -- Minimum privilege required by GET /api/v1/version in health_routes.dart
        GRANT SELECT ON TABLE public.schema_migrations TO udharbook_app;
    END IF;
END $$;

-- 2. Harden search_path on legacy SECURITY DEFINER helper & trigger functions
--    (pg_catalog first prevents object shadowing under BYPASSRLS owners).
ALTER FUNCTION public.user_has_workspace_access(UUID)
    SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.notify_sync_change()
    SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.check_transaction_party_workspace()
    SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.check_expense_participant_workspace()
    SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.check_recurring_bill_member_workspace()
    SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.check_settlement_persons_workspace()
    SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.check_person_workspace_immutable()
    SET search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION public.enforce_audit_log_immutability()
    SET search_path = pg_catalog, public, pg_temp;

-- 3. Re-assert least-privilege EXECUTE grants (keep helper callable, lock triggers).
REVOKE ALL ON FUNCTION public.user_has_workspace_access(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.current_app_user_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.notify_sync_change() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.check_transaction_party_workspace() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.check_expense_participant_workspace() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.check_recurring_bill_member_workspace() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.check_settlement_persons_workspace() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.check_person_workspace_immutable() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.enforce_audit_log_immutability() FROM PUBLIC;

DO $$ BEGIN
    IF EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        GRANT EXECUTE ON FUNCTION public.current_app_user_id() TO udharbook_app;
        GRANT EXECUTE ON FUNCTION public.user_has_workspace_access(UUID) TO udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.notify_sync_change() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.check_transaction_party_workspace() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.check_expense_participant_workspace() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.check_recurring_bill_member_workspace() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.check_settlement_persons_workspace() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.check_person_workspace_immutable() FROM udharbook_app;
        REVOKE EXECUTE ON FUNCTION public.enforce_audit_log_immutability() FROM udharbook_app;
    END IF;
END $$;
