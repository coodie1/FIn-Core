import 'package:server/db/migration_runner.dart';
import 'package:test/test.dart';

void main() {
  group('Database Migrations (001 - 015)', () {
    final runner = MigrationRunner();

    test('all 15 bundled migration files exist on disk', () {
      expect(MigrationRunner.bundledMigrations.length, equals(15));

      for (final migration in MigrationRunner.bundledMigrations) {
        final path = migration['path']!;
        final sql = runner.readMigrationSql(path);
        expect(sql, isNotEmpty);
      }
    });

    test('Migration 001 defines core identity, workspaces and memberships', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/001_core_identity.sql',
      );
      expect(sql, contains('CREATE TABLE IF NOT EXISTS users'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS workspaces'));
      expect(sql, contains('CREATE TYPE workspace_role AS ENUM'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS workspace_memberships'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS workspace_invitations'));
    });

    test(
      'Migration 002 defines financial ledger entities with paisa precision',
      () {
        final sql = runner.readMigrationSql(
          'lib/db/migrations/002_financial_entities.sql',
        );
        expect(sql, contains('CREATE TABLE IF NOT EXISTS persons'));
        expect(sql, contains('CREATE TABLE IF NOT EXISTS ledger_transactions'));
        expect(sql, contains('CREATE TABLE IF NOT EXISTS transaction_parties'));
        expect(sql, contains('CREATE TABLE IF NOT EXISTS shared_expenses'));
        expect(
          sql,
          contains('CREATE TABLE IF NOT EXISTS expense_participants'),
        );
        expect(sql, contains('CREATE TABLE IF NOT EXISTS settlements'));
        expect(sql, contains('amount_paisa'));
        expect(sql, contains('total_paisa'));
      },
    );

    test(
      'Migration 003 defines reminders, recurring bills and category budgets',
      () {
        final sql = runner.readMigrationSql(
          'lib/db/migrations/003_feature_tables.sql',
        );
        expect(sql, contains('CREATE TABLE IF NOT EXISTS reminders'));
        expect(sql, contains('CREATE TABLE IF NOT EXISTS recurring_bills'));
        expect(
          sql,
          contains('CREATE TABLE IF NOT EXISTS recurring_bill_members'),
        );
        expect(sql, contains('CREATE TABLE IF NOT EXISTS category_budgets'));
      },
    );

    test(
      'Migration 004 defines sync versioning, immutable audit log, and RLS',
      () {
        final sql = runner.readMigrationSql(
          'lib/db/migrations/004_sync_and_audit.sql',
        );
        expect(sql, contains('server_version_seq'));
        expect(sql, contains('set_server_version()'));
        expect(sql, contains('CREATE TABLE IF NOT EXISTS audit_log'));
        expect(sql, contains('ENABLE ROW LEVEL SECURITY'));
        expect(sql, contains('user_has_workspace_access'));
        expect(sql, contains('notify_sync_change()'));
        expect(sql, contains('pg_notify'));
      },
    );

    test('Migration 005 defines settlements/reminders updated_at, audit_log insert action, and sync indexes', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/005_sync_persistence_fix.sql',
      );
      expect(
        sql,
        contains('ALTER TABLE settlements ADD COLUMN IF NOT EXISTS updated_at'),
      );
      expect(
        sql,
        contains('ALTER TABLE reminders   ADD COLUMN IF NOT EXISTS updated_at'),
      );
      expect(sql, contains('audit_log_action_check'));
      expect(sql, contains("'INSERT'"));
      expect(sql, contains('idx_persons_sync'));
      expect(sql, contains('idx_txn_sync'));
    });

    test('Migration 006 defines commit-safe per-workspace sync versioning and transactional trigger', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/006_commit_safe_sync_cursor.sql',
      );
      expect(
        sql,
        contains(
          'ALTER TABLE workspaces ADD COLUMN IF NOT EXISTS current_version BIGINT',
        ),
      );
      expect(sql, contains('UPDATE workspaces w'));
      expect(sql, contains('SET current_version = COALESCE'));
      expect(sql, contains('CREATE OR REPLACE FUNCTION set_server_version()'));
      expect(sql, contains('UPDATE workspaces'));
      expect(sql, contains('SET current_version = current_version + 1'));
      expect(sql, contains('NEW.server_version := next_ver;'));
      expect(sql, contains('trg_persons_version'));
      expect(sql, contains('trg_txn_version'));
      expect(sql, contains('trg_shared_exp_version'));
      expect(sql, contains('trg_settlements_version'));
      expect(sql, contains('trg_reminders_version'));
      expect(sql, contains('trg_bills_version'));
      expect(sql, contains('trg_budgets_version'));
    });

    test('Migration 007 defines cross-workspace person reference integrity triggers and functions', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/007_cross_workspace_person_integrity.sql',
      );
      expect(sql, contains('check_transaction_party_workspace()'));
      expect(sql, contains('trg_check_txn_party_workspace'));
      expect(sql, contains('check_expense_participant_workspace()'));
      expect(sql, contains('trg_check_expense_participant_workspace'));
      expect(sql, contains('check_recurring_bill_member_workspace()'));
      expect(sql, contains('trg_check_recurring_bill_member_workspace'));
      expect(sql, contains('check_settlement_persons_workspace()'));
      expect(sql, contains('trg_check_settlement_persons_workspace'));
      expect(sql, contains('check_person_workspace_immutable()'));
      expect(sql, contains('trg_check_person_workspace_immutable'));
    });

    test('splitSqlStatements correctly splits all 8 migrations without breaking dollar-quotes', () {
      final sql1 = runner.readMigrationSql(
        'lib/db/migrations/001_core_identity.sql',
      );
      final stmts1 = MigrationRunner.splitSqlStatements(sql1);
      expect(stmts1.length, equals(15));
      // Verify DO $$ BEGIN ... END $$; is preserved as a single statement
      final doBlock = stmts1.firstWhere(
        (s) => s.contains('CREATE TYPE workspace_role'),
      );
      expect(doBlock, contains('DO \$\$ BEGIN'));
      expect(doBlock, endsWith('END \$\$'));

      final sql2 = runner.readMigrationSql(
        'lib/db/migrations/002_financial_entities.sql',
      );
      final stmts2 = MigrationRunner.splitSqlStatements(sql2);
      expect(stmts2.length, equals(16));

      final sql3 = runner.readMigrationSql(
        'lib/db/migrations/003_feature_tables.sql',
      );
      final stmts3 = MigrationRunner.splitSqlStatements(sql3);
      expect(stmts3.length, equals(8));

      final sql4 = runner.readMigrationSql(
        'lib/db/migrations/004_sync_and_audit.sql',
      );
      final stmts4 = MigrationRunner.splitSqlStatements(sql4);
      expect(stmts4.length, equals(107));
      // Verify plpgsql functions with internal semicolons are kept intact
      final setVersionFunc = stmts4.firstWhere(
        (s) => s.contains('set_server_version()'),
      );
      expect(setVersionFunc, contains('NEW.server_version := nextval('));
      expect(setVersionFunc, contains('NEW.updated_at := now();'));
      expect(setVersionFunc, endsWith('\$\$ LANGUAGE plpgsql'));

      final sql5 = runner.readMigrationSql(
        'lib/db/migrations/005_sync_persistence_fix.sql',
      );
      final stmts5 = MigrationRunner.splitSqlStatements(sql5);
      expect(stmts5.length, equals(10));
      final auditConstraintBlock = stmts5.firstWhere(
        (s) => s.contains('audit_log_action_check'),
      );
      expect(auditConstraintBlock, contains('DO \$\$ BEGIN'));
      expect(auditConstraintBlock, endsWith('END \$\$'));

      final sql6 = runner.readMigrationSql(
        'lib/db/migrations/006_commit_safe_sync_cursor.sql',
      );
      final stmts6 = MigrationRunner.splitSqlStatements(sql6);
      expect(stmts6.length, equals(25));
      final setVer6Func = stmts6.firstWhere(
        (s) => s.contains('set_server_version()'),
      );
      expect(setVer6Func, contains('UPDATE workspaces'));
      expect(
        setVer6Func,
        contains('SET current_version = current_version + 1'),
      );
      expect(setVer6Func, contains('NEW.server_version := next_ver;'));
      expect(setVer6Func, endsWith('\$\$ LANGUAGE plpgsql'));

      final sql7 = runner.readMigrationSql(
        'lib/db/migrations/007_cross_workspace_person_integrity.sql',
      );
      final stmts7 = MigrationRunner.splitSqlStatements(sql7);
      expect(stmts7.length, equals(16));
      final txnPartyFunc = stmts7.firstWhere(
        (s) => s.contains('check_transaction_party_workspace()'),
      );
      expect(txnPartyFunc, contains('Cross-workspace reference rejected'));
      expect(txnPartyFunc, contains('USING ERRCODE = \'check_violation\''));

      final sql8 = runner.readMigrationSql(
        'lib/db/migrations/008_invitation_governance.sql',
      );
      final stmts8 = MigrationRunner.splitSqlStatements(sql8);
      expect(stmts8.length, equals(11));
      final constraintBlock = stmts8.firstWhere(
        (s) => s.contains('chk_invitation_role_allowlist'),
      );
      expect(constraintBlock, contains('DO \$\$ BEGIN'));
      expect(constraintBlock, endsWith('END \$\$'));

      final sql9 = runner.readMigrationSql(
        'lib/db/migrations/009_refresh_tokens_and_sessions.sql',
      );
      final stmts9 = MigrationRunner.splitSqlStatements(sql9);
      expect(stmts9.length, equals(9));
      expect(stmts9.first, contains('CREATE TABLE IF NOT EXISTS refresh_tokens'));

      final sql10 = runner.readMigrationSql(
        'lib/db/migrations/010_audit_log_hardening.sql',
      );
      final stmts10 = MigrationRunner.splitSqlStatements(sql10);
      expect(stmts10.length, equals(9));
      expect(stmts10.first, contains('ALTER TABLE audit_log ALTER COLUMN workspace_id DROP NOT NULL'));

      final sql11 = runner.readMigrationSql(
        'lib/db/migrations/011_workspace_rls_and_invitation_security.sql',
      );
      final stmts11 = MigrationRunner.splitSqlStatements(sql11);
      expect(stmts11.length, equals(60));
      expect(
        stmts11.firstWhere((s) => s.contains('accept_workspace_invitation')),
        contains('SECURITY DEFINER'),
      );
      expect(
        stmts11.firstWhere((s) => s.contains('public.set_server_version()')),
        contains('SECURITY DEFINER'),
      );

      final sql12 = runner.readMigrationSql(
        'lib/db/migrations/012_fail_closed_authorization_helpers.sql',
      );
      final stmts12 = MigrationRunner.splitSqlStatements(sql12);
      expect(stmts12.length, equals(11));
      expect(
        stmts12.firstWhere((s) => s.contains('public.user_is_workspace_admin')),
        contains('SECURITY DEFINER'),
      );
      expect(
        stmts12.firstWhere((s) => s.contains('public.lookup_workspace_invitation')),
        contains('IS NOT TRUE'),
      );
    });

    test('Migration 008 defines invitation role governance and revocation', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/008_invitation_governance.sql',
      );
      expect(sql, contains('ALTER TABLE workspace_invitations ADD COLUMN IF NOT EXISTS revoked_at'));
      expect(sql, contains('chk_invitation_role_allowlist'));
      expect(sql, contains("CHECK (role IN ('editor', 'viewer'))"));
      expect(sql, contains('workspace_invitations_lookup_policy'));
      expect(sql, contains('workspace_memberships_write_rls'));
    });

    test('Migration 009 defines refresh tokens, session tracking, and RLS', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/009_refresh_tokens_and_sessions.sql',
      );
      expect(sql, contains('CREATE TABLE IF NOT EXISTS refresh_tokens'));
      expect(sql, contains('idx_refresh_tokens_token_hash'));
      expect(sql, contains('idx_refresh_tokens_family_id'));
      expect(sql, contains('ENABLE ROW LEVEL SECURITY'));
      expect(sql, contains('refresh_tokens_user_policy'));
    });

    test('Migration 010 defines audit log hardening, immutability trigger, and action check', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/010_audit_log_hardening.sql',
      );
      expect(sql, contains('ALTER TABLE audit_log ALTER COLUMN workspace_id DROP NOT NULL'));
      expect(sql, contains('audit_log_action_check'));
      expect(sql, contains("CHECK (action IN ('CREATE', 'INSERT', 'UPDATE', 'DELETE', 'RESTORE', 'REVOKE'))"));
      expect(sql, contains('audit_log_rls'));
      expect(sql, contains('enforce_audit_log_immutability()'));
      expect(sql, contains('trg_audit_log_immutable'));
      expect(sql, contains('REVOKE UPDATE, DELETE ON audit_log FROM udharbook_app'));
    });

    test('Migration 011 hardens workspace creation, membership RLS, and invitation security', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/011_workspace_rls_and_invitation_security.sql',
      );
      expect(sql, contains('user_workspace_role(ws_id UUID)'));
      expect(sql, contains('user_is_workspace_admin(ws_id UUID)'));
      expect(sql, contains('can_bootstrap_workspace_owner('));
      expect(sql, contains('public.set_server_version()'));
      expect(sql, contains('guard_workspace_update()'));
      expect(sql, contains('guard_workspace_membership_update()'));
      expect(sql, contains('workspaces_insert_rls'));
      expect(sql, contains('workspaces_update_rls'));
      expect(sql, contains('workspace_memberships_insert_rls'));
      expect(sql, contains('workspace_memberships_update_rls'));
      expect(sql, contains('workspace_memberships_delete_rls'));
      expect(sql, contains('DROP POLICY IF EXISTS workspace_memberships_write_rls'));
      expect(sql, contains('DROP POLICY IF EXISTS workspace_invitations_lookup_policy'));
      expect(sql, contains('DROP POLICY IF EXISTS workspace_invitations_accept_policy'));
      expect(sql, contains('workspace_invitations_select_rls'));
      expect(sql, contains('lookup_workspace_invitation('));
      expect(sql, contains('accept_workspace_invitation('));
      expect(sql, contains('SET search_path = pg_catalog, public, pg_temp'));
      expect(sql, isNot(contains('SET search_path = pg_catalog, public;')));
      expect(sql, contains('REVOKE ALL ON FUNCTION public.set_server_version() FROM PUBLIC'));
      expect(sql, contains('REVOKE EXECUTE ON FUNCTION public.set_server_version() FROM udharbook_app'));
      expect(sql, contains('REVOKE ALL ON FUNCTION public.accept_workspace_invitation(TEXT, TEXT) FROM PUBLIC'));
      expect(sql, contains('GRANT EXECUTE ON FUNCTION public.accept_workspace_invitation(TEXT, TEXT) TO udharbook_app'));
      expect(sql, isNot(contains('invite_code IS NOT NULL')));
      expect(sql, isNot(contains('COALESCE(v_db_email, v_claimed_email)')));
    });

    test('Migration 012 replaces nullable authorization branches with fail-closed 3VL-safe checks', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/012_fail_closed_authorization_helpers.sql',
      );
      expect(sql, contains('public.user_is_workspace_admin(ws_id UUID)'));
      expect(sql, contains('public.set_server_version()'));
      expect(sql, contains('public.guard_workspace_update()'));
      expect(sql, contains('public.lookup_workspace_invitation('));
      expect(sql, contains('public.accept_workspace_invitation('));
      expect(sql, contains('SET search_path = pg_catalog, public, pg_temp'));
      expect(sql, contains('IS NOT TRUE'));
      expect(sql, contains('caller_role IS NULL OR caller_role NOT IN'));
      expect(sql, contains('REVOKE ALL ON FUNCTION public.user_is_workspace_admin(UUID) FROM PUBLIC'));
      expect(sql, contains('GRANT EXECUTE ON FUNCTION public.user_is_workspace_admin(UUID) TO udharbook_app'));
      expect(sql, contains('REVOKE EXECUTE ON FUNCTION public.set_server_version() FROM udharbook_app'));
      expect(sql, isNot(contains('IF NOT v_is_admin THEN')));
    });

    test('Migration 013 defines role-based RLS, users isolation, invitation privilege preservation, and sync state', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/013_role_rls_users_isolation_and_sync_state.sql',
      );
      expect(sql, contains('public.user_can_write_workspace(ws_id UUID)'));
      expect(sql, contains('public.users_share_active_workspace(target_user_id UUID)'));
      expect(sql, contains('public.record_invitation_acceptance_audit('));
      expect(sql, contains('public.upsert_authenticated_user('));
      expect(sql, contains('public.accept_workspace_invitation('));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS public.workspace_sync_state'));
      expect(sql, contains('public.lock_workspace_sync_state(ws_id UUID)'));
      expect(sql, contains('public.init_workspace_sync_state()'));
      expect(sql, contains('public.set_server_version()'));
      expect(sql, contains('ALTER TABLE public.users ENABLE ROW LEVEL SECURITY'));
      expect(sql, contains('ALTER TABLE public.audit_log NO FORCE ROW LEVEL SECURITY'));
      expect(sql, contains('REVOKE ALL ON TABLE public.users FROM udharbook_app'));
      expect(sql, contains('REVOKE ALL ON TABLE public.workspace_sync_state FROM udharbook_app'));
      expect(sql, contains('SET search_path = pg_catalog, public, pg_temp'));
      expect(sql, contains('GRANT EXECUTE ON FUNCTION public.upsert_authenticated_user(TEXT, TEXT, TEXT, BOOLEAN, TEXT, TEXT) TO udharbook_app'));
      expect(sql, contains('REVOKE EXECUTE ON FUNCTION public.set_server_version() FROM udharbook_app'));
      expect(sql, contains('REVOKE EXECUTE ON FUNCTION public.init_workspace_sync_state() FROM udharbook_app'));
    });

    test('Migration 014 protects schema_migrations and hardens legacy trigger functions', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/014_protect_schema_migrations_and_harden_triggers.sql',
      );
      expect(sql, contains('ENABLE ROW LEVEL SECURITY'));
      expect(sql, contains('REVOKE ALL ON TABLE public.schema_migrations FROM PUBLIC'));
      expect(sql, contains('REVOKE ALL ON TABLE public.schema_migrations FROM udharbook_app'));
      expect(sql, contains('GRANT SELECT ON TABLE public.schema_migrations TO udharbook_app'));
      expect(sql, contains('SET search_path = pg_catalog, public, pg_temp'));
      expect(sql, contains('REVOKE EXECUTE ON FUNCTION public.check_transaction_party_workspace() FROM udharbook_app'));
      expect(sql, contains('REVOKE EXECUTE ON FUNCTION public.notify_sync_change() FROM udharbook_app'));
      expect(sql, contains('REVOKE EXECUTE ON FUNCTION public.enforce_audit_log_immutability() FROM udharbook_app'));
    });

    test('Migration 015 narrowly revokes TRUNCATE/REFERENCES/TRIGGER, fails closed, and avoids blanket grants or global ACL mutations', () {
      final sql = runner.readMigrationSql(
        'lib/db/migrations/015_revoke_excessive_table_privileges_and_defaults.sql',
      );
      for (final tbl in const [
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
        'workspaces',
      ]) {
        expect(sql, contains("'$tbl'"), reason: 'Migration 015 must cover $tbl');
      }
      expect(sql, contains('REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLE public.%I FROM PUBLIC'));
      expect(sql, contains('REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLE public.%I FROM udharbook_app'));
      expect(sql, contains('REVOKE UPDATE, DELETE ON TABLE public.audit_log FROM udharbook_app'));
      expect(sql, contains('ALTER DEFAULT PRIVILEGES IN SCHEMA public'));
      expect(sql, contains('REVOKE ALL ON TABLES FROM udharbook_app'));
      expect(sql, contains('RAISE WARNING'));
      expect(sql, contains('RAISE EXCEPTION'));
      // Guard against silent failure swallowing, blanket DML grants, or cross-role/global ACL mutation.
      expect(sql, isNot(contains('WHEN insufficient_privilege THEN NULL')));
      expect(sql, isNot(contains('GRANT SELECT, INSERT, UPDATE, DELETE')));
      expect(sql, isNot(contains('ALTER DEFAULT PRIVILEGES FOR ROLE')));
      expect(sql, contains('guard_workspace_membership_update'));
      expect(sql, isNot(contains('guard_workspace_membership_write')));
    });

    test('Routine security hygiene: every function created in migrations 011+ explicitly revokes PUBLIC EXECUTE', () {
      final fnDeclRegex = RegExp(
        r'CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+(?:public\.)?([a-z_][a-z0-9_]*)\s*\(',
        caseSensitive: false,
      );
      for (final mig in MigrationRunner.bundledMigrations) {
        final ver = int.parse(mig['version']!);
        if (ver < 11) continue;
        final sql = runner.readMigrationSql(mig['path']!);
        final matches = fnDeclRegex.allMatches(sql);
        for (final m in matches) {
          final fnName = m.group(1)!;
          final revokePattern = RegExp(
            r'REVOKE\s+ALL\s+ON\s+FUNCTION\s+(?:public\.)?' +
                RegExp.escape(fnName) +
                r'\s*\([^)]*\)\s+FROM\s+PUBLIC',
            caseSensitive: false,
          );
          expect(
            revokePattern.hasMatch(sql),
            isTrue,
            reason:
                'Migration ${mig['name']} defines function "$fnName" without explicit REVOKE ALL ON FUNCTION ... FROM PUBLIC (implicit global PUBLIC EXECUTE risk).',
          );
        }
      }
    });

    test('Migration runner identifies pending migrations when already at version 4', () {
      final alreadyApplied = [1, 2, 3, 4];
      final pending = MigrationRunner.bundledMigrations
          .where((m) => !alreadyApplied.contains(int.parse(m['version']!)))
          .map((m) => int.parse(m['version']!))
          .toList();
      expect(pending, equals([5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]));
    });

    test(
      'Migration runner identifies pending migrations for fresh database',
      () {
        final alreadyApplied = <int>[];
        final pending = MigrationRunner.bundledMigrations
            .where((m) => !alreadyApplied.contains(int.parse(m['version']!)))
            .map((m) => int.parse(m['version']!))
            .toList();
        expect(pending, equals([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]));
      },
    );

    test('splitSqlStatements handles edge cases: nested comments, quotes, and custom dollar tags', () {
      const complexSql = '''
        -- Line comment with ; semicolon
        /* Block comment with ; semicolon /* nested block */ */
        CREATE TABLE test (
          id TEXT DEFAULT 'val;with;semi',
          note TEXT
        );
        CREATE FUNCTION test_fn() RETURNS VOID AS \$custom_tag\$
          BEGIN
            SELECT 1;
            SELECT 2;
          END;
        \$custom_tag\$ LANGUAGE plpgsql;
      ''';
      final stmts = MigrationRunner.splitSqlStatements(complexSql);
      expect(stmts.length, equals(2));
      expect(stmts[0], contains("'val;with;semi'"));
      expect(stmts[1], contains('SELECT 1;'));
      expect(stmts[1], contains('SELECT 2;'));
    });
  });
}
