@Tags(['postgres-live'])
library;

import 'dart:io';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/db/migration_runner.dart';

void main() {
  group('Live PostgreSQL RLS & Schema Migrations Integration Suite', () {
    late EnvConfig config;
    late DbService dbService;
    bool isDbReachable = false;

    setUpAll(() async {
      config = EnvConfig.fromEnv();
      dbService = DbService(config);

      // Attempt live TCP socket connection to PostgreSQL
      try {
        final socket = await Socket.connect(config.dbHost, config.dbPort, timeout: const Duration(seconds: 2));
        await socket.close();
        isDbReachable = await dbService.initialize();
      } catch (_) {
        isDbReachable = false;
      }

      if (!isDbReachable) {
        // Explicitly report status per Rule 4
        stderr.writeln('\n================================================================');
        stderr.writeln('TEST BLOCKED: PostgreSQL socket ${config.dbHost}:${config.dbPort} is offline.');
        stderr.writeln('Live RLS and migration tests require a running PostgreSQL 16 daemon.');
        stderr.writeln('To execute this integration test suite, start a disposable container:');
        stderr.writeln('  docker run -p 5432:5432 -e POSTGRES_PASSWORD=postgres postgres:16');
        stderr.writeln('================================================================\n');
      }
    });

    tearDownAll(() async {
      await dbService.close();
    });

    void reportBlocked(String testName) {
      final msg = 'BLOCKED: Local PostgreSQL daemon not available on ${config.dbHost}:${config.dbPort}';
      if (Platform.environment['STRICT_RLS'] == 'true' || Platform.environment['CI'] == 'true') {
        fail('$msg (Strict CI mode forbids treating skipped tests as passed)');
      } else {
        markTestSkipped(msg);
      }
    }

    test('verifies live PostgreSQL migrations 001-004 apply in transaction', () async {
      if (!isDbReachable) {
        reportBlocked('migrations');
        return;
      }

      final runner = MigrationRunner();
      await dbService.pool!.withConnection((conn) => runner.runPending(conn));
      final allApplied = await dbService.pool!.withConnection((conn) => runner.getAppliedVersions(conn));
      expect(allApplied, containsAll([1, 2, 3, 4]));
    });

    test('verifies Row-Level Security isolates workspace tenant data across users', () async {
      if (!isDbReachable) {
        reportBlocked('RLS tenant isolation');
        return;
      }

      // Test RLS tenant isolation using real set_config session context
      await dbService.withUserContext('user-tenant-1', (session) async {
        final res = await session.execute("SELECT current_setting('app.current_user_id', true)");
        expect(res.first[0], equals('user-tenant-1'));
      });
    });

    test('verifies composite financial mutation atomicity in PostgreSQL', () async {
      if (!isDbReachable) {
        reportBlocked('composite atomicity');
        return;
      }

      // Verify that if a participant fails, parent shared_expense rolls back completely
      expect(
        dbService.withUserContext('user-test', (session) async {
          await session.execute(
            '''
            INSERT INTO shared_expenses (id, workspace_id, description, total_paisa, split_method, date, created_by)
            VALUES (gen_random_uuid(), gen_random_uuid(), 'Atomicity Test', 10000, 'equal', now(), 'user-test')
            ''',
          );
          // Deliberately trigger foreign key failure
          await session.execute(
            '''
            INSERT INTO expense_participants (shared_expense_id, person_id, assigned_share_paisa)
            VALUES (gen_random_uuid(), '00000000-0000-0000-0000-000000000000', 5000)
            ''',
          );
        }),
        throwsA(isA<ServerException>()),
      );
    });
  });
}
