import 'package:server/db/migration_runner.dart';
import 'package:test/test.dart';

void main() {
  group('Database Migrations (001 - 004)', () {
    final runner = MigrationRunner();

    test('all 4 bundled migration files exist on disk', () {
      expect(MigrationRunner.bundledMigrations.length, equals(4));

      for (final migration in MigrationRunner.bundledMigrations) {
        final path = migration['path']!;
        final sql = runner.readMigrationSql(path);
        expect(sql, isNotEmpty);
      }
    });

    test('Migration 001 defines core identity, workspaces and memberships', () {
      final sql = runner.readMigrationSql('lib/db/migrations/001_core_identity.sql');
      expect(sql, contains('CREATE TABLE IF NOT EXISTS users'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS workspaces'));
      expect(sql, contains('CREATE TYPE workspace_role AS ENUM'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS workspace_memberships'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS workspace_invitations'));
    });

    test('Migration 002 defines financial ledger entities with paisa precision', () {
      final sql = runner.readMigrationSql('lib/db/migrations/002_financial_entities.sql');
      expect(sql, contains('CREATE TABLE IF NOT EXISTS persons'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS ledger_transactions'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS transaction_parties'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS shared_expenses'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS expense_participants'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS settlements'));
      expect(sql, contains('amount_paisa'));
      expect(sql, contains('total_paisa'));
    });

    test('Migration 003 defines reminders, recurring bills and category budgets', () {
      final sql = runner.readMigrationSql('lib/db/migrations/003_feature_tables.sql');
      expect(sql, contains('CREATE TABLE IF NOT EXISTS reminders'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS recurring_bills'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS recurring_bill_members'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS category_budgets'));
    });

    test('Migration 004 defines sync versioning, immutable audit log, and RLS', () {
      final sql = runner.readMigrationSql('lib/db/migrations/004_sync_and_audit.sql');
      expect(sql, contains('server_version_seq'));
      expect(sql, contains('set_server_version()'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS audit_log'));
      expect(sql, contains('ENABLE ROW LEVEL SECURITY'));
      expect(sql, contains('user_has_workspace_access'));
      expect(sql, contains('notify_sync_change()'));
      expect(sql, contains('pg_notify'));
    });
  });
}
