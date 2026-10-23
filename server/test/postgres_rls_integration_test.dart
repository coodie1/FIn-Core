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
    late DbService adminDbService;
    late DbService appDbService;
    bool isDbReachable = false;

    setUpAll(() async {
      config = EnvConfig.fromEnv();
      adminDbService = DbService(config);
      appDbService = DbService(config.toAppRoleConfig());

      // Attempt live TCP socket connection to PostgreSQL
      try {
        final socket = await Socket.connect(
          config.dbHost,
          config.dbPort,
          timeout: const Duration(seconds: 2),
        );
        await socket.close();
        isDbReachable = await adminDbService.initialize();
        if (isDbReachable) {
          final runner = MigrationRunner();
          await adminDbService.pool!.withConnection(
            (conn) => runner.runPending(conn),
          );
          await appDbService.initialize();
        }
      } catch (_) {
        isDbReachable = false;
      }

      if (!isDbReachable) {
        // Explicitly report status per Rule 4
        stderr.writeln(
          '\n================================================================',
        );
        stderr.writeln(
          'TEST BLOCKED: PostgreSQL socket ${config.dbHost}:${config.dbPort} is offline.',
        );
        stderr.writeln(
          'Live RLS and migration tests require a running PostgreSQL 16 daemon.',
        );
        stderr.writeln(
          'To execute this integration test suite, start a disposable container:',
        );
        stderr.writeln(
          '  docker run -p 5432:5432 -e POSTGRES_PASSWORD=postgres postgres:16',
        );
        stderr.writeln(
          '================================================================\n',
        );
      }
    });

    tearDownAll(() async {
      await appDbService.close();
      await adminDbService.close();
    });

    void reportBlocked(String testName) {
      final msg =
          'BLOCKED: Local PostgreSQL daemon not available on ${config.dbHost}:${config.dbPort}';
      final isStrict =
          Platform.environment['STRICT_RLS']?.trim() == 'true' ||
          Platform.environment['CI']?.trim() == 'true';
      if (isStrict) {
        fail('$msg (Strict CI mode forbids treating skipped tests as passed)');
      } else {
        markTestSkipped(msg);
      }
    }

    test(
      'verifies live PostgreSQL migrations 001-006 apply in transaction',
      () async {
        if (!isDbReachable) {
          reportBlocked('migrations');
          return;
        }

        final runner = MigrationRunner();
        final allApplied = await adminDbService.pool!.withConnection(
          (conn) => runner.getAppliedVersions(conn),
        );
        expect(allApplied, containsAll([1, 2, 3, 4, 5, 6]));
      },
    );

    test(
      'verifies Row-Level Security isolates workspace tenant data across users',
      () async {
        if (!isDbReachable) {
          reportBlocked('RLS tenant isolation');
          return;
        }

        final user1 = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
        final user2 = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
        final ws1 = '11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
        final ws2 = '22222222-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

        // Seed fixture records using privileged admin connection
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('''
          INSERT INTO users (id, auth_provider_id, display_name)
          VALUES ('$user1', 'auth-user-1', 'User 1'), ('$user2', 'auth-user-2', 'User 2')
          ON CONFLICT (id) DO NOTHING;
          ''');
          await conn.execute('''
          INSERT INTO workspaces (id, name, owner_id)
          VALUES ('$ws1', 'Workspace 1', '$user1'), ('$ws2', 'Workspace 2', '$user2')
          ON CONFLICT (id) DO NOTHING;
          ''');
          await conn.execute('''
          INSERT INTO workspace_memberships (workspace_id, user_id, role)
          VALUES ('$ws1', '$user1', 'owner'), ('$ws2', '$user2', 'owner')
          ON CONFLICT (workspace_id, user_id) DO NOTHING;
          ''');
        });

        // User 1 can only see Workspace 1, never Workspace 2 under unprivileged application role
        await appDbService.withUserContext(user1, (session) async {
          final res = await session.execute(
            "SELECT id::text FROM workspaces WHERE id IN ('$ws1', '$ws2')",
          );
          final ids = res.map((r) => r[0] as String).toList();
          expect(ids, contains(ws1));
          expect(ids, isNot(contains(ws2)));
        });

        // User 2 can only see Workspace 2, never Workspace 1 under unprivileged application role
        await appDbService.withUserContext(user2, (session) async {
          final res = await session.execute(
            "SELECT id::text FROM workspaces WHERE id IN ('$ws1', '$ws2')",
          );
          final ids = res.map((r) => r[0] as String).toList();
          expect(ids, contains(ws2));
          expect(ids, isNot(contains(ws1)));
        });

        // Also verify that privileged connection demoted via SET LOCAL ROLE enforces the same tenant isolation
        await adminDbService.withUserContext(user1, (session) async {
          final res = await session.execute(
            "SELECT id::text FROM workspaces WHERE id IN ('$ws1', '$ws2')",
          );
          final ids = res.map((r) => r[0] as String).toList();
          expect(ids, contains(ws1));
          expect(ids, isNot(contains(ws2)));
        }, enforceAppRole: true);
      },
    );

    test('verifies missing, empty, or malformed user context denies access to tenant workspaces', () async {
      if (!isDbReachable) {
        reportBlocked('missing context access denial');
        return;
      }

      final ws1 = '11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
      final ws2 = '22222222-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

      // Empty user context must yield 0 records
      await appDbService.withUserContext('', (session) async {
        final res = await session.execute(
          "SELECT id::text FROM workspaces WHERE id IN ('$ws1', '$ws2')",
        );
        final ids = res.map((r) => r[0] as String).toList();
        expect(
          ids,
          isEmpty,
          reason: 'Unauthenticated or empty user context must deny access to all tenant rows',
        );
      });

      // Non-member alien user ID must yield 0 records
      final alienUser = '99999999-9999-9999-9999-999999999999';
      await appDbService.withUserContext(alienUser, (session) async {
        final res = await session.execute(
          "SELECT id::text FROM workspaces WHERE id IN ('$ws1', '$ws2')",
        );
        final ids = res.map((r) => r[0] as String).toList();
        expect(
          ids,
          isEmpty,
          reason: 'Non-member user must receive empty list from tenant table',
        );
      });

      // Malformed non-UUID user string must fail closed (yield 0 records, not throw 500)
      await appDbService.withUserContext('malformed-not-a-uuid', (
        session,
      ) async {
        final res = await session.execute(
          "SELECT id::text FROM workspaces WHERE id IN ('$ws1', '$ws2')",
        );
        final ids = res.map((r) => r[0] as String).toList();
        expect(
          ids,
          isEmpty,
          reason: 'Malformed user context must safely fail closed and return 0 rows',
        );
      });
    });

    test('verifies privileged administrative role can inspect cross-tenant records for auditing', () async {
      if (!isDbReachable) {
        reportBlocked('privileged admin role inspection');
        return;
      }

      final ws1 = '11111111-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
      final ws2 = '22222222-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

      // Privileged role (without SET LOCAL ROLE demotion) can inspect both workspaces for system administration
      await adminDbService.withUserContext('admin-bypass-test', (
        session,
      ) async {
        final res = await session.execute(
          "SELECT id::text FROM workspaces WHERE id IN ('$ws1', '$ws2')",
        );
        final ids = res.map((r) => r[0] as String).toList();
        expect(ids, containsAll([ws1, ws2]));
      }, enforceAppRole: false);
    });

    test(
      'verifies composite financial mutation atomicity in PostgreSQL',
      () async {
        if (!isDbReachable) {
          reportBlocked('composite atomicity');
          return;
        }

        final testUserId = '33333333-3333-3333-3333-333333333333';
        final testWorkspaceId = '44444444-4444-4444-4444-444444444444';
        final testExpenseId = '55555555-5555-5555-5555-555555555555';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('''
          INSERT INTO users (id, auth_provider_id, display_name)
          VALUES ('$testUserId', 'auth-atomicity-test', 'Atomicity Tester')
          ON CONFLICT (id) DO NOTHING;
          ''');
          await conn.execute('''
          INSERT INTO workspaces (id, name, owner_id)
          VALUES ('$testWorkspaceId', 'Atomicity WS', '$testUserId')
          ON CONFLICT (id) DO NOTHING;
          ''');
          await conn.execute('''
          INSERT INTO workspace_memberships (workspace_id, user_id, role)
          VALUES ('$testWorkspaceId', '$testUserId', 'owner')
          ON CONFLICT (workspace_id, user_id) DO NOTHING;
          ''');
        });

        // Execute composite transaction: inserting shared expense then an invalid participant
        await expectLater(
          appDbService.withUserContext(testUserId, (session) async {
            await session.execute('''
            INSERT INTO shared_expenses (id, workspace_id, description, total_paisa, split_method, date, created_by)
            VALUES ('$testExpenseId', '$testWorkspaceId', 'Atomicity Test', 10000, 'equal', now(), '$testUserId')
            ''');
            // Deliberately trigger foreign key failure (invalid person_id)
            await session.execute('''
            INSERT INTO expense_participants (shared_expense_id, person_id, assigned_share_paisa)
            VALUES ('$testExpenseId', '00000000-0000-0000-0000-000000000000', 5000)
            ''');
          }),
          throwsA(isA<ServerException>()),
        );

        // PROVE ATOMICITY: Parent shared_expense must have rolled back completely (count == 0)
        final checkRes = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM shared_expenses WHERE id = '$testExpenseId'",
          ),
        );
        final count = checkRes.first[0] as int;
        expect(
          count,
          equals(0),
          reason:
              'Failed participant insert MUST roll back parent shared_expense!',
        );
      },
    );
  });
}
