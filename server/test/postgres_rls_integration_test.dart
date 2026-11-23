@Tags(['postgres-live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/db/migration_runner.dart';
import 'package:server/server_app.dart';

void main() {
  group('Live PostgreSQL RLS & Schema Migrations Integration Suite', () {
    const uuid = Uuid();
    late EnvConfig config;
    late DbService adminDbService;
    late DbService appDbService;
    late ServerApp app;
    late String tokenUser1;
    late String tokenUser2;
    bool isDbReachable = false;

    const user1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const user2 = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    const ws1 = '11111111-1111-4111-8111-111111111111';
    const ws2 = '22222222-2222-4222-8222-222222222222';

    setUpAll(() async {
      config = EnvConfig.fromEnv();
      adminDbService = DbService(config);
      appDbService = DbService(config.toAppRoleConfig());
      app = ServerApp.create(config.toAppRoleConfig());

      final isStrict =
          Platform.environment['STRICT_RLS']?.trim() == 'true' ||
          Platform.environment['CI']?.trim() == 'true';

      // Attempt live TCP socket connection to PostgreSQL
      String? setupFailureReason;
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
          await app.dbService.initialize();

          // Seed test users and workspaces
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

          final tPair1 = app.jwtService.generateTokenPair(
            JwtUserClaims(
              userId: user1,
              email: 'user1@udharbook.app',
              workspaces: {ws1: 'owner'},
            ),
          );
          tokenUser1 = tPair1.accessToken;

          final tPair2 = app.jwtService.generateTokenPair(
            JwtUserClaims(
              userId: user2,
              email: 'user2@udharbook.app',
              workspaces: {ws2: 'owner'},
            ),
          );
          tokenUser2 = tPair2.accessToken;
        } else {
          setupFailureReason =
              'PostgreSQL socket reachable but database initialization failed.';
        }
      } on SocketException {
        isDbReachable = false;
        setupFailureReason =
            'PostgreSQL socket ${config.dbHost}:${config.dbPort} is offline.';
      } catch (e) {
        isDbReachable = false;
        setupFailureReason = 'PostgreSQL setup failed: ${e.runtimeType}: $e';
      }

      if (!isDbReachable) {
        final reason =
            setupFailureReason ??
            'PostgreSQL socket ${config.dbHost}:${config.dbPort} is offline.';
        stderr.writeln(
          '\n================================================================',
        );
        stderr.writeln('TEST BLOCKED: $reason');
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

        // H-01: In CI / strict mode, fail immediately in setUpAll so that
        // no test can silently skip. This is the primary fail-closed gate;
        // per-test reportBlocked calls remain as defense-in-depth.
        if (isStrict) {
          fail(
            '$reason '
            '(CI/STRICT_RLS mode: live PostgreSQL tests must not be skipped)',
          );
        }
      }
    });

    tearDownAll(() async {
      if (isDbReachable) {
        await app.dbService.close();
      }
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

    group('SQL Injection Defense & Parameterization Live Integration Tests', () {
      test('verifies malicious user-context injection payloads safely fail closed under RLS and preserve database integrity', () async {
        if (!isDbReachable) {
          reportBlocked('withUserContext SQL injection');
          return;
        }

        final maliciousPayloads = [
          "'; DROP TABLE audit_log; --",
          "' OR '1'='1",
          "' UNION SELECT id, name, owner_id FROM workspaces --",
          "nonexistent' OR 1=1; SELECT * FROM users; --",
          "'; TRUNCATE TABLE ledger_transactions CASCADE; --",
          "admin'/*comment*/",
          r"\'; DROP TABLE persons; --",
          "00000000-0000-0000-0000-000000000000' OR true; --",
        ];

        for (final payload in maliciousPayloads) {
          await appDbService.withUserContext(payload, (session) async {
            // Safely parameterize target workspace IDs rather than interpolating strings
            final res = await session.execute(
              r'SELECT id::text FROM workspaces WHERE id = $1 OR id = $2',
              parameters: [ws1, ws2],
            );
            final ids = res.map((r) => r[0] as String).toList();
            expect(
              ids,
              isEmpty,
              reason:
                  'Hostile session user context "$payload" must fail closed and deny all tenant rows',
            );
          });
        }

        // Verify database integrity and baseline fixture survival via admin connection
        await adminDbService.pool!.withConnection((conn) async {
          // 1. Verify tables still exist in information_schema
          final tableRes = await conn.execute(
            r"SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_name = ANY($1::text[])",
            parameters: [
              [
                'audit_log',
                'workspaces',
                'users',
                'persons',
                'ledger_transactions',
              ],
            ],
          );
          final existingTables = tableRes.map((r) => r[0] as String).toSet();
          expect(
            existingTables,
            containsAll([
              'audit_log',
              'workspaces',
              'users',
              'persons',
              'ledger_transactions',
            ]),
            reason: 'Destructive DDL payloads must not drop tables',
          );

          // 2. Verify baseline workspace fixture rows survived with expected values
          final ws1Check = await conn.execute(
            r'SELECT id::text, name, owner_id::text FROM workspaces WHERE id = $1',
            parameters: [ws1],
          );
          expect(ws1Check.length, equals(1));
          expect(ws1Check.first[1], equals('Workspace 1'));
          expect(ws1Check.first[2], equals(user1));

          final ws2Check = await conn.execute(
            r'SELECT id::text, name, owner_id::text FROM workspaces WHERE id = $1',
            parameters: [ws2],
          );
          expect(ws2Check.length, equals(1));
          expect(ws2Check.first[1], equals('Workspace 2'));
          expect(ws2Check.first[2], equals(user2));

          // 3. Verify baseline user fixture rows survived with expected values
          final user1Check = await conn.execute(
            r'SELECT id::text, display_name, auth_provider_id FROM users WHERE id = $1',
            parameters: [user1],
          );
          expect(user1Check.length, equals(1));
          expect(user1Check.first[1], equals('User 1'));
          expect(user1Check.first[2], equals('auth-user-1'));
        });
      });

      test('verifies malicious SQL strings in HTTP transaction payload are safely stored as literal text in PostgreSQL (Authentic T6)', () async {
        if (!isDbReachable) {
          reportBlocked('HTTP entity SQL injection');
          return;
        }

        const maliciousDescription = "'; DROP TABLE users; --";
        const maliciousNotes = "'; DELETE FROM workspaces WHERE '1'='1'; --";
        final txnId = uuid.v4();

        // 1. Verify actual HTTP route behavior: accepts valid JSON entity containing SQL metacharacters
        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1/transactions'),
          body: jsonEncode({
            'id': txnId,
            'workspace_id': ws1,
            'type': 'expense',
            'description': maliciousDescription,
            'amount_paisa': 75000,
            'date': DateTime.now().toUtc().toIso8601String(),
            'notes': maliciousNotes,
          }),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $tokenUser1',
          },
        );

        final res = await app.handler(req);
        expect(res.statusCode, equals(200));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['id'], equals(txnId));
        expect(body['description'], equals(maliciousDescription));

        // 2. Verify parameterized literal storage in database under unprivileged application role
        await appDbService.withUserContext(user1, (session) async {
          final rows = await session.execute(
            r'SELECT description, notes FROM ledger_transactions WHERE id = $1',
            parameters: [txnId],
          );
          expect(rows.length, equals(1));
          expect(rows.first[0], equals(maliciousDescription));
          expect(rows.first[1], equals(maliciousNotes));
        });

        // 3. Verify database integrity: users and workspaces tables and baseline records survived
        await adminDbService.pool!.withConnection((conn) async {
          final user1Check = await conn.execute(
            r'SELECT display_name FROM users WHERE id = $1',
            parameters: [user1],
          );
          expect(user1Check.length, equals(1));
          expect(user1Check.first[0], equals('User 1'));

          final ws1Check = await conn.execute(
            r'SELECT name FROM workspaces WHERE id = $1',
            parameters: [ws1],
          );
          expect(ws1Check.length, equals(1));
          expect(ws1Check.first[0], equals('Workspace 1'));

          final ws2Check = await conn.execute(
            r'SELECT name FROM workspaces WHERE id = $1',
            parameters: [ws2],
          );
          expect(ws2Check.length, equals(1));
          expect(ws2Check.first[0], equals('Workspace 2'));
        });
      });

      test('verifies entity text fields safely store SQL metacharacters, comments, and stacked commands as literal data in PostgreSQL', () async {
        if (!isDbReachable) {
          reportBlocked('data layer SQL injection metacharacters');
          return;
        }

        final personId = uuid.v4();
        const maliciousName = "Robert'); DROP TABLE persons; --";
        const maliciousNotes = "' OR '1'='1' /* comment */ --";

        // 1. Verify parameterized literal storage on INSERT via unprivileged application role
        await appDbService.withUserContext(user1, (session) async {
          await session.execute(
            r'''
              INSERT INTO persons (id, workspace_id, name, notes, created_by)
              VALUES ($1, $2, $3, $4, $5)
              ''',
            parameters: [personId, ws1, maliciousName, maliciousNotes, user1],
          );

          final rows = await session.execute(
            r'SELECT name, notes FROM persons WHERE id = $1',
            parameters: [personId],
          );
          expect(rows.length, equals(1));
          expect(rows.first[0], equals(maliciousName));
          expect(rows.first[1], equals(maliciousNotes));
        });

        // 2. Verify parameterized literal storage on UPDATE (UNION SELECT attempt)
        const updatedName = "' UNION ALL SELECT id, email FROM users --";
        await appDbService.withUserContext(user1, (session) async {
          await session.execute(
            r'''
              UPDATE persons
              SET name = $1
              WHERE id = $2 AND workspace_id = $3
              ''',
            parameters: [updatedName, personId, ws1],
          );

          final updatedRows = await session.execute(
            r'SELECT name FROM persons WHERE id = $1',
            parameters: [personId],
          );
          expect(updatedRows.length, equals(1));
          expect(updatedRows.first[0], equals(updatedName));
        });

        // 3. Verify database integrity: persons and users tables exist and baseline user survived
        await adminDbService.pool!.withConnection((conn) async {
          final tableRes = await conn.execute(
            r"SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_name = ANY($1::text[])",
            parameters: [
              ['persons', 'users'],
            ],
          );
          expect(
            tableRes.map((r) => r[0] as String).toSet(),
            containsAll(['persons', 'users']),
          );

          final user1Check = await conn.execute(
            r'SELECT display_name FROM users WHERE id = $1',
            parameters: [user1],
          );
          expect(user1Check.length, equals(1));
          expect(user1Check.first[0], equals('User 1'));
        });
      });

      test('verifies SQL injection attempts in query parameters cannot bypass Row-Level Security tenant isolation', () async {
        if (!isDbReachable) {
          reportBlocked('cross-tenant SQL injection isolation');
          return;
        }

        final user2TxnId = uuid.v4();
        final user1TxnId = uuid.v4();

        // 1. User 2 creates a private transaction in Workspace 2 via authenticated HTTP
        final u2Req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws2/transactions'),
          body: jsonEncode({
            'id': user2TxnId,
            'workspace_id': ws2,
            'type': 'expense',
            'description': 'User 2 Confidential Financial Record',
            'amount_paisa': 99000,
            'date': DateTime.now().toUtc().toIso8601String(),
          }),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $tokenUser2',
          },
        );
        final u2Res = await app.handler(u2Req);
        expect(u2Res.statusCode, equals(200));

        // 2. Actual HTTP route behavior: User 1 is forbidden from mutating Workspace 2 (RBAC layer)
        final crossHttpReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws2/transactions'),
          body: jsonEncode({
            'id': uuid.v4(),
            'workspace_id': ws2,
            'type': 'expense',
            'description': 'Unauthorized Cross-Tenant Attempt',
            'amount_paisa': 5000,
            'date': DateTime.now().toUtc().toIso8601String(),
          }),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $tokenUser1',
          },
        );
        final crossHttpRes = await app.handler(crossHttpReq);
        expect(
          crossHttpRes.statusCode,
          equals(403),
          reason:
              'User 1 must be forbidden from Workspace 2 at the route layer',
        );

        // 3. User 1 creates legitimate transaction in Workspace 1
        await appDbService.withUserContext(user1, (session) async {
          await session.execute(
            r'''
              INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, date, created_by)
              VALUES ($1, $2, 'expense', 'User 1 Normal Record', 15000, now(), $3)
              ''',
            parameters: [user1TxnId, ws1, user1],
          );
        });

        // 4. Verify RLS tenant isolation: User 1 cannot access User 2 records via parameter injection
        await appDbService.withUserContext(user1, (session) async {
          // Attack A: Direct query for User 2 transaction ID (RLS filters out other tenant's row)
          final directQuery = await session.execute(
            r'SELECT id::text FROM ledger_transactions WHERE id = $1',
            parameters: [user2TxnId],
          );
          expect(
            directQuery,
            isEmpty,
            reason:
                'RLS must deny User 1 from accessing User 2 transaction by ID',
          );

          // Attack B: Parameterized tautology in description (treated as literal, not SQL logic)
          final tautologyQuery = await session.execute(
            r'SELECT id::text FROM ledger_transactions WHERE description = $1',
            parameters: ["' OR '1'='1"],
          );
          expect(
            tautologyQuery,
            isEmpty,
            reason: 'Tautology payload must be treated as inert data parameter',
          );

          // Attack C: Workspace ID breakout attempt via parameter
          final wsBreakoutQuery = await session.execute(
            r'SELECT id::text FROM ledger_transactions WHERE workspace_id::text = $1',
            parameters: ["$ws1' OR workspace_id = '$ws2"],
          );
          expect(
            wsBreakoutQuery,
            isEmpty,
            reason:
                'Injected workspace ID must not match or expand tenant scope',
          );

          // Legitimate query: User 1 can only access User 1 transaction
          final legitQuery = await session.execute(
            r'SELECT id::text FROM ledger_transactions WHERE id = $1',
            parameters: [user1TxnId],
          );
          expect(legitQuery.length, equals(1));
          expect(legitQuery.first[0], equals(user1TxnId));
        });
      });

      test('verifies audit log filter queries treat SQL injection parameters as inert literals without command execution or data leakage', () async {
        if (!isDbReachable) {
          reportBlocked('audit log filter SQL injection');
          return;
        }

        final maliciousFilters = [
          "ledger_transactions' OR '1'='1",
          "'; DROP TABLE audit_log; --",
          "' UNION SELECT id::text, 'workspaces', id::text, 'HACK', '{}'::jsonb, '{}'::jsonb, NULL, NULL, now() FROM workspaces --",
        ];

        // 1. Parameterized literal filtering: payloads are treated as literal text, matching 0 rows
        for (final filter in maliciousFilters) {
          await appDbService.withUserContext(user1, (session) async {
            final res = await session.execute(
              r'''
                SELECT id, entity_type, action, snapshot
                FROM audit_log
                WHERE workspace_id = $1 AND entity_type = $2
                ''',
              parameters: [ws1, filter],
            );
            expect(
              res,
              isEmpty,
              reason:
                  'No rows should match malicious literal entity_type "$filter"',
            );
          });
        }

        // Verify action parameter injection
        await appDbService.withUserContext(user1, (session) async {
          final res = await session.execute(
            r'''
              SELECT id, entity_type, action
              FROM audit_log
              WHERE workspace_id = $1 AND action = $2
              ''',
            parameters: [ws1, "CREATE' OR '1'='1"],
          );
          expect(res, isEmpty);
        });

        // 2. Verify database integrity: audit_log table exists and baseline fixtures survive
        await adminDbService.pool!.withConnection((conn) async {
          final tableRes = await conn.execute(
            r"SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'audit_log'",
          );
          expect(
            tableRes.length,
            equals(1),
            reason: 'audit_log table must exist',
          );

          final ws1Check = await conn.execute(
            r'SELECT name FROM workspaces WHERE id = $1',
            parameters: [ws1],
          );
          expect(ws1Check.length, equals(1));
          expect(ws1Check.first[0], equals('Workspace 1'));
        });
      });

      test('verifies batch sync push safely persists mutations containing SQL injection payloads and writes audit log JSONB snapshots safely', () async {
        if (!isDbReachable) {
          reportBlocked('sync batch SQL injection');
          return;
        }

        final syncTxnId = uuid.v4();
        final syncPersonId = uuid.v4();

        const injectedTxnDesc = "'; TRUNCATE TABLE ledger_transactions; --";
        const injectedPersonName = "Hacker'); DROP TABLE audit_log; --";
        const injectedCategory = "food'; DROP SCHEMA public CASCADE; --";

        // 1. Actual HTTP route behavior: batch sync push accepts entities containing SQL syntax
        final pushReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'person',
                'entity_id': syncPersonId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': syncPersonId,
                  'workspace_id': ws1,
                  'name': injectedPersonName,
                  'notes': "test' OR 1=1; --",
                },
              },
              {
                'entity_type': 'transaction',
                'entity_id': syncTxnId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': syncTxnId,
                  'workspace_id': ws1,
                  'type': 'expense',
                  'description': injectedTxnDesc,
                  'amount_paisa': 35000,
                  'date': DateTime.now().toUtc().toIso8601String(),
                  'category': injectedCategory,
                },
              },
            ],
          }),
          headers: {
            'authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        );

        final res = await app.handler(pushReq);
        expect(res.statusCode, equals(200));

        final data =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(data['accepted'].length, equals(2));
        expect(data['conflicts'], isEmpty);

        // 2. Parameterized literal storage: database holds exact strings byte-for-byte
        await appDbService.withUserContext(user1, (session) async {
          final pRow = await session.execute(
            r'SELECT name FROM persons WHERE id = $1',
            parameters: [syncPersonId],
          );
          expect(pRow.first[0], equals(injectedPersonName));

          final tRow = await session.execute(
            r'SELECT description, category FROM ledger_transactions WHERE id = $1',
            parameters: [syncTxnId],
          );
          expect(tRow.first[0], equals(injectedTxnDesc));
          expect(tRow.first[1], equals(injectedCategory));

          // Verify audit_log snapshot contains payload verbatim inside JSONB without executing
          final txnAuditRows = await session.execute(
            r'SELECT action, snapshot::text FROM audit_log WHERE entity_id = $1',
            parameters: [syncTxnId],
          );
          expect(txnAuditRows, isNotEmpty);
          expect(txnAuditRows.first[0], equals('CREATE'));
          expect(
            txnAuditRows.first[1],
            contains('TRUNCATE TABLE ledger_transactions'),
          );

          final personAuditRows = await session.execute(
            r'SELECT action, snapshot::text FROM audit_log WHERE entity_id = $1',
            parameters: [syncPersonId],
          );
          expect(personAuditRows, isNotEmpty);
          expect(personAuditRows.first[0], equals('CREATE'));
          expect(
            personAuditRows.first[1],
            contains("Hacker'); DROP TABLE audit_log; --"),
          );
        });

        // 3. Database integrity: schema public, tables, and baseline records survived
        await adminDbService.pool!.withConnection((conn) async {
          final schemaCheck = await conn.execute(
            r"SELECT schema_name FROM information_schema.schemata WHERE schema_name = 'public'",
          );
          expect(
            schemaCheck.length,
            equals(1),
            reason: 'schema public must not be dropped',
          );

          final ws1Check = await conn.execute(
            r'SELECT name FROM workspaces WHERE id = $1',
            parameters: [ws1],
          );
          expect(ws1Check.length, equals(1));
          expect(ws1Check.first[0], equals('Workspace 1'));

          // Verify ledger_transactions was not truncated: newly inserted sync txn still exists
          final txnCheck = await conn.execute(
            r'SELECT id::text FROM ledger_transactions WHERE id = $1',
            parameters: [syncTxnId],
          );
          expect(txnCheck.length, equals(1));
        });
      });

      test('verifies normal legitimate operations and tenant isolation continue working without regression after injection attempts', () async {
        if (!isDbReachable) {
          reportBlocked('legitimate operations regression verification');
          return;
        }

        final legitTxnId = uuid.v4();
        final legitPersonId = uuid.v4();

        // 1. User 1 performs legitimate insertions and queries in Workspace 1
        await appDbService.withUserContext(user1, (session) async {
          await session.execute(
            r'''
              INSERT INTO persons (id, workspace_id, name, phone, created_by)
              VALUES ($1, $2, 'Ali Khan', '+923001112233', $3)
              ''',
            parameters: [legitPersonId, ws1, user1],
          );

          await session.execute(
            r'''
              INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, date, created_by)
              VALUES ($1, $2, 'expense', 'Office Supplies', 12500, now(), $3)
              ''',
            parameters: [legitTxnId, ws1, user1],
          );

          final personCheck = await session.execute(
            r'SELECT name FROM persons WHERE id = $1',
            parameters: [legitPersonId],
          );
          expect(personCheck.first[0], equals('Ali Khan'));

          final txnCheck = await session.execute(
            r'SELECT description, amount_paisa FROM ledger_transactions WHERE id = $1',
            parameters: [legitTxnId],
          );
          expect(txnCheck.first[0], equals('Office Supplies'));
          expect(txnCheck.first[1], equals(12500));
        });

        // 2. Verify RLS tenant isolation: User 2 cannot see User 1's records
        await appDbService.withUserContext(user2, (session) async {
          final crossCheck = await session.execute(
            r'SELECT id::text FROM ledger_transactions WHERE id = $1',
            parameters: [legitTxnId],
          );
          expect(
            crossCheck,
            isEmpty,
            reason: 'RLS must prevent User 2 from seeing User 1 transaction',
          );
        });

        // 3. User 2 performs legitimate insertions in Workspace 2
        final user2LegitTxnId = uuid.v4();
        await appDbService.withUserContext(user2, (session) async {
          await session.execute(
            r'''
              INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, date, created_by)
              VALUES ($1, $2, 'expense', 'User 2 Grocery', 8500, now(), $3)
              ''',
            parameters: [user2LegitTxnId, ws2, user2],
          );

          final u2Check = await session.execute(
            r'SELECT description FROM ledger_transactions WHERE id = $1',
            parameters: [user2LegitTxnId],
          );
          expect(u2Check.first[0], equals('User 2 Grocery'));
        });

        // 4. Verify RLS tenant isolation: User 1 cannot see User 2's records
        await appDbService.withUserContext(user1, (session) async {
          final crossCheck2 = await session.execute(
            r'SELECT id::text FROM ledger_transactions WHERE id = $1',
            parameters: [user2LegitTxnId],
          );
          expect(
            crossCheck2,
            isEmpty,
            reason: 'RLS must prevent User 1 from seeing User 2 transaction',
          );
        });
      });

      test('verifies workspace audit log endpoint queries actual migration 004 schema and enforces RLS under user context (SEC-VULN-02)', () async {
        if (!isDbReachable) {
          reportBlocked('workspace audit log route SEC-VULN-02');
          return;
        }

        final auditEntityId = uuid.v4();
        late String auditLogId;

        // 1. Insert audit log row into live PostgreSQL audit_log table (id is BIGSERIAL)
        await adminDbService.pool!.withConnection((conn) async {
          final insertRes = await conn.execute(
            r'''
            INSERT INTO audit_log (
              workspace_id, entity_type, entity_id, action,
              actor_id, actor_ip, actor_user_agent, changes, snapshot,
              server_version, created_at
            ) VALUES (
              $1, 'transaction', $2, 'INSERT',
              $3, '127.0.0.1', 'Dart/Test', '{"amount_paisa": 50000}'::jsonb, '{"id": "test", "amount_paisa": 50000}'::jsonb,
              1, now()
            ) RETURNING id
            ''',
            parameters: [ws1, auditEntityId, user1],
          );
          auditLogId = insertRes.first[0].toString();
        });

        // 2. Query audit-log route as owner (User 1) via HTTP handler
        final req = Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1/audit-log'),
          headers: {'authorization': 'Bearer $tokenUser1'},
        );
        final res = await app.handler(req);
        expect(res.statusCode, equals(200));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['workspace_id'], equals(ws1));
        final entries = body['entries'] as List<dynamic>;
        expect(entries, isNotEmpty);

        final target = entries.firstWhere(
          (e) => e['entity_id'] == auditEntityId,
          orElse: () => null,
        );
        expect(target, isNotNull);
        expect(target['id'], equals(auditLogId));
        expect(target['entity_type'], equals('transaction'));
        expect(target['entity_id'], equals(auditEntityId));
        expect(target['action'], equals('INSERT'));
        expect(target['actor_id'], equals(user1));
        expect(
          target['actor_ip'],
          anyOf(equals('127.0.0.1'), equals('127.0.0.1/32')),
        );
        expect(target['changes'], isA<Map>());
        expect(target['snapshot'], isA<Map>());

        // Backward compatibility aliases
        expect(target['table_name'], equals('transaction'));
        expect(target['record_id'], equals(auditEntityId));
        expect(target['changed_by'], equals(user1));
        expect(
          target['client_ip'],
          anyOf(equals('127.0.0.1'), equals('127.0.0.1/32')),
        );
        expect(target['new_data'], isA<Map>());

        // 3. Test filtering with table_name alias and action
        final filterReq = Request(
          'GET',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$ws1/audit-log?table_name=ledger_transactions&action=INSERT',
          ),
          headers: {'authorization': 'Bearer $tokenUser1'},
        );
        final filterRes = await app.handler(filterReq);
        expect(filterRes.statusCode, equals(200));
        final filterBody =
            jsonDecode(await filterRes.readAsString()) as Map<String, dynamic>;
        final filterEntries = filterBody['entries'] as List<dynamic>;
        expect(
          filterEntries.any((e) => e['entity_id'] == auditEntityId),
          isTrue,
        );

        // 4. Test RBAC and RLS isolation: User 2 cannot access User 1's workspace audit log
        final unauthorizedReq = Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1/audit-log'),
          headers: {'authorization': 'Bearer $tokenUser2'},
        );
        final unauthorizedRes = await app.handler(unauthorizedReq);
        expect(unauthorizedRes.statusCode, equals(403));

        // 5. Test RLS context isolation: User 2 querying their own workspace sees 0 of ws1's logs
        final u2Req = Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$ws2/audit-log'),
          headers: {'authorization': 'Bearer $tokenUser2'},
        );
        final u2Res = await app.handler(u2Req);
        expect(u2Res.statusCode, equals(200));
        final u2Body =
            jsonDecode(await u2Res.readAsString()) as Map<String, dynamic>;
        final u2Entries = u2Body['entries'] as List<dynamic>;
        expect(u2Entries.any((e) => e['entity_id'] == auditEntityId), isFalse);
      });

      test('verifies authoritative workspace membership revocation and RLS isolation on live PostgreSQL (SEC-VULN-03)', () async {
        if (!isDbReachable) {
          reportBlocked('workspace membership revocation SEC-VULN-03');
          return;
        }

        final secUser = uuid.v4();
        final secWs = uuid.v4();

        // 1. Seed user and workspace in PostgreSQL
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES (\$1, \$2, 'SEC03 Owner', 'sec03_owner@udharbook.app'),
                   (\$3, \$4, 'SEC03 Member', 'sec03_member@udharbook.app')
            ON CONFLICT (id) DO NOTHING;
            ''',
            parameters: [user1, 'auth-user-1-sec', secUser, 'auth-sec-member'],
          );

          await conn.execute(
            '''
            INSERT INTO workspaces (id, name, owner_id)
            VALUES (\$1, 'SEC03 Workspace', \$2)
            ON CONFLICT (id) DO NOTHING;
            ''',
            parameters: [secWs, user1],
          );

          await conn.execute(
            '''
            INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active)
            VALUES (\$1, \$2, 'owner', TRUE)
            ON CONFLICT (workspace_id, user_id) DO UPDATE SET is_active = TRUE, role = 'owner';
            ''',
            parameters: [secWs, user1],
          );
          await conn.execute(
            '''
            INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active)
            VALUES (\$1, \$2, 'editor', TRUE)
            ON CONFLICT (workspace_id, user_id) DO UPDATE SET is_active = TRUE, role = 'editor';
            ''',
            parameters: [secWs, secUser],
          );
        });

        // 2. Generate tokens for User 1 (owner) and secUser (editor)
        final tPairOwner = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user1,
            email: 'user1@udharbook.app',
            workspaces: {secWs: 'owner'},
          ),
        );
        final secOwnerToken = tPairOwner.accessToken;

        final tPairMember = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: secUser,
            email: 'sec03_member@udharbook.app',
            workspaces: {secWs: 'editor'},
          ),
        );
        final secMemberToken = tPairMember.accessToken;

        // 3. Member can read members list under RLS
        final membersReq1 = Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$secWs/members'),
          headers: {'authorization': 'Bearer $secMemberToken'},
        );
        final membersRes1 = await app.handler(membersReq1);
        expect(membersRes1.statusCode, equals(200));
        final membersBody1 = jsonDecode(
          await membersRes1.readAsString(),
        ) as Map<String, dynamic>;
        final membersList1 = membersBody1['members'] as List<dynamic>;
        expect(membersList1.any((m) => m['id'] == secUser), isTrue);

        // 4. Owner revokes member access via DELETE /api/v1/workspaces/<id>/members/<memberId>
        final removeReq = Request(
          'DELETE',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$secWs/members/$secUser',
          ),
          headers: {'authorization': 'Bearer $secOwnerToken'},
        );
        final removeRes = await app.handler(removeReq);
        expect(removeRes.statusCode, equals(200));

        // 5. Verify database state directly: is_active is now FALSE
        await adminDbService.pool!.withConnection((conn) async {
          final checkDb = await conn.execute(
            'SELECT is_active FROM workspace_memberships WHERE workspace_id = \$1::uuid AND user_id = \$2::uuid',
            parameters: [secWs, secUser],
          );
          expect(checkDb.isNotEmpty, isTrue);
          expect(checkDb.first[0], isFalse);
        });

        // 6. Member immediately attempts to access workspace members using their valid, non-expired JWT
        // Must be rejected with 403 Forbidden because database is authoritative
        final membersReq2 = Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$secWs/members'),
          headers: {'authorization': 'Bearer $secMemberToken'},
        );
        final membersRes2 = await app.handler(membersReq2);
        expect(membersRes2.statusCode, equals(403));

        // 7. Member attempts to create transaction using their valid JWT -> 403 Forbidden
        final txnReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$secWs/transactions'),
          headers: {
            'authorization': 'Bearer $secMemberToken',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'id': uuid.v4(),
            'description': 'Disallowed post-revocation transaction',
            'amount_paisa': 5000,
            'type': 'expense',
            'date': DateTime.now().toIso8601String(),
          }),
        );
        final txnRes = await app.handler(txnReq);
        expect(txnRes.statusCode, equals(403));

        // 8. RLS Context Isolation verification:
        // When executing under appDbService.withUserContext(secUser), zero active member rows are returned
        await appDbService.withUserContext(secUser, (session) async {
          final rlsMemberCheck = await session.execute(
            '''
            SELECT u.id, wm.role::text, wm.is_active
            FROM workspace_memberships wm
            JOIN users u ON wm.user_id = u.id
            WHERE wm.workspace_id = \$1::uuid AND wm.is_active = TRUE
            ''',
            parameters: [secWs],
          );
          expect(
            rlsMemberCheck,
            isEmpty,
            reason:
                'RLS must block revoked user from seeing any active members',
          );
        });

        // 9. Owner retains legitimate access
        final ownerCheckReq = Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$secWs/members'),
          headers: {'authorization': 'Bearer $secOwnerToken'},
        );
        final ownerCheckRes = await app.handler(ownerCheckReq);
        expect(ownerCheckRes.statusCode, equals(200));
        final ownerCheckBody = jsonDecode(
          await ownerCheckRes.readAsString(),
        ) as Map<String, dynamic>;
        final ownerMembers = ownerCheckBody['members'] as List<dynamic>;
        expect(ownerMembers.any((m) => m['id'] == user1), isTrue);
        expect(ownerMembers.any((m) => m['id'] == secUser), isFalse);
      });
    });

    group('SEC-VULN-04: Cross-Workspace Person Reference Integrity Live Integration Tests', () {
      late String wsA;
      late String wsB;
      late String userA;
      late String userB;
      late String personA1;
      late String personA2;
      late String personB1;

      setUp(() async {
        if (!isDbReachable) return;

        wsA = uuid.v4();
        wsB = uuid.v4();
        userA = uuid.v4();
        userB = uuid.v4();
        personA1 = uuid.v4();
        personA2 = uuid.v4();
        personB1 = uuid.v4();

        await adminDbService.pool!.withConnection((conn) async {
          // Create users
          await conn.execute('''
          INSERT INTO users (id, auth_provider_id, display_name)
          VALUES ('$userA', 'auth-sec4-user-a-$userA', 'User A'),
                 ('$userB', 'auth-sec4-user-b-$userB', 'User B')
          ON CONFLICT (id) DO NOTHING;
          ''');

          // Create workspaces
          await conn.execute('''
          INSERT INTO workspaces (id, name, owner_id)
          VALUES ('$wsA', 'Workspace A', '$userA'),
                 ('$wsB', 'Workspace B', '$userB')
          ON CONFLICT (id) DO NOTHING;
          ''');

          // Memberships
          await conn.execute('''
          INSERT INTO workspace_memberships (workspace_id, user_id, role)
          VALUES ('$wsA', '$userA', 'owner'),
                 ('$wsB', '$userB', 'owner')
          ON CONFLICT (workspace_id, user_id) DO NOTHING;
          ''');

          // Seed persons
          await conn.execute('''
          INSERT INTO persons (id, workspace_id, name, created_by)
          VALUES ('$personA1', '$wsA', 'Person A1', '$userA'),
                 ('$personA2', '$wsA', 'Person A2', '$userA'),
                 ('$personB1', '$wsB', 'Person B1', '$userB')
          ON CONFLICT (id) DO NOTHING;
          ''');
        });
      });

      test('Transaction parties: accepts same-workspace person, rejects cross-workspace person on INSERT & UPDATE with atomic rollback', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final txnIdValid = uuid.v4();
        final txnIdInvalid = uuid.v4();

        // 1. Same-workspace person reference succeeds on INSERT
        await appDbService.withUserContext(userA, (session) async {
          await session.execute('''
          INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, date, created_by)
          VALUES ('$txnIdValid', '$wsA', 'expense', 'Valid party txn', 10000, now(), '$userA')
          ''');
          await session.execute('''
          INSERT INTO transaction_parties (transaction_id, person_id, role, amount_paisa)
          VALUES ('$txnIdValid', '$personA1', 'payer', 10000)
          ''');
        });

        // Verify valid insertion
        final checkRes = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM transaction_parties WHERE transaction_id = '$txnIdValid'",
          ),
        );
        expect(checkRes.first[0], equals(1));

        // 2. Cross-workspace person reference rejected on INSERT with atomic rollback of parent
        await expectLater(
          appDbService.withUserContext(userA, (session) async {
            await session.execute('''
            INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, date, created_by)
            VALUES ('$txnIdInvalid', '$wsA', 'expense', 'Invalid cross-ws txn', 10000, now(), '$userA')
            ''');
            // Try inserting party referencing personB1 from wsB
            await session.execute('''
            INSERT INTO transaction_parties (transaction_id, person_id, role, amount_paisa)
            VALUES ('$txnIdInvalid', '$personB1', 'payer', 10000)
            ''');
          }),
          throwsA(isA<ServerException>()),
        );

        // Verify atomic rollback: parent transaction must NOT exist
        final countTxnInvalid = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM ledger_transactions WHERE id = '$txnIdInvalid'",
          ),
        );
        expect(
          countTxnInvalid.first[0],
          equals(0),
          reason: 'Failed party insert must roll back parent transaction!',
        );

        // 3. Cross-workspace person reference rejected on UPDATE
        await expectLater(
          adminDbService.pool!.withConnection((conn) async {
            await conn.execute('''
            UPDATE transaction_parties
            SET person_id = '$personB1'
            WHERE transaction_id = '$txnIdValid'
            ''');
          }),
          throwsA(isA<ServerException>()),
        );

        // Verify person_id was not updated
        final verifyParty = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT person_id FROM transaction_parties WHERE transaction_id = '$txnIdValid'",
          ),
        );
        expect(verifyParty.first[0].toString(), equals(personA1));
      });

      test('Expense participants: accepts same-workspace person, rejects cross-workspace person on INSERT & UPDATE with atomic rollback', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final expenseValid = uuid.v4();
        final expenseInvalid = uuid.v4();

        // 1. Same-workspace participants succeed on INSERT
        await appDbService.withUserContext(userA, (session) async {
          await session.execute('''
          INSERT INTO shared_expenses (id, workspace_id, description, total_paisa, split_method, date, created_by)
          VALUES ('$expenseValid', '$wsA', 'Valid shared expense', 10000, 'equal', now(), '$userA')
          ''');
          await session.execute('''
          INSERT INTO expense_participants (shared_expense_id, person_id, assigned_share_paisa)
          VALUES ('$expenseValid', '$personA1', 5000),
                 ('$expenseValid', '$personA2', 5000)
          ''');
        });

        final checkExp = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM expense_participants WHERE shared_expense_id = '$expenseValid'",
          ),
        );
        expect(checkExp.first[0], equals(2));

        // 2. Cross-workspace participant rejected on INSERT with atomic rollback of parent shared expense
        await expectLater(
          appDbService.withUserContext(userA, (session) async {
            await session.execute('''
            INSERT INTO shared_expenses (id, workspace_id, description, total_paisa, split_method, date, created_by)
            VALUES ('$expenseInvalid', '$wsA', 'Cross-ws shared expense', 10000, 'equal', now(), '$userA')
            ''');
            // Try inserting participant referencing personB1
            await session.execute('''
            INSERT INTO expense_participants (shared_expense_id, person_id, assigned_share_paisa)
            VALUES ('$expenseInvalid', '$personB1', 5000)
            ''');
          }),
          throwsA(isA<ServerException>()),
        );

        // Verify parent shared expense was rolled back
        final countExpInvalid = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM shared_expenses WHERE id = '$expenseInvalid'",
          ),
        );
        expect(
          countExpInvalid.first[0],
          equals(0),
          reason:
              'Failed participant insert must roll back parent shared expense!',
        );

        // 3. Cross-workspace participant rejected on UPDATE
        await expectLater(
          adminDbService.pool!.withConnection((conn) async {
            await conn.execute('''
            UPDATE expense_participants
            SET person_id = '$personB1'
            WHERE shared_expense_id = '$expenseValid' AND person_id = '$personA1'
            ''');
          }),
          throwsA(isA<ServerException>()),
        );

        final verifyParticipant = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM expense_participants WHERE shared_expense_id = '$expenseValid' AND person_id = '$personA1'",
          ),
        );
        expect(verifyParticipant.first[0], equals(1));
      });

      test('Recurring bill members: accepts same-workspace person, rejects cross-workspace person on INSERT & UPDATE with atomic rollback', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final billValid = uuid.v4();
        final billInvalid = uuid.v4();

        // 1. Same-workspace members succeed on INSERT
        await appDbService.withUserContext(userA, (session) async {
          await session.execute('''
          INSERT INTO recurring_bills (id, workspace_id, title, category, total_paisa, frequency, due_day, next_due_date, created_by)
          VALUES ('$billValid', '$wsA', 'Electricity Bill', 'electricity', 12000, 'monthly', 5, CURRENT_DATE, '$userA')
          ''');
          await session.execute('''
          INSERT INTO recurring_bill_members (bill_id, person_id, share_paisa)
          VALUES ('$billValid', '$personA1', 6000),
                 ('$billValid', '$personA2', 6000)
          ''');
        });

        final checkBill = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM recurring_bill_members WHERE bill_id = '$billValid'",
          ),
        );
        expect(checkBill.first[0], equals(2));

        // 2. Cross-workspace member rejected on INSERT with atomic rollback
        await expectLater(
          appDbService.withUserContext(userA, (session) async {
            await session.execute('''
            INSERT INTO recurring_bills (id, workspace_id, title, category, total_paisa, frequency, due_day, next_due_date, created_by)
            VALUES ('$billInvalid', '$wsA', 'Cross-ws Bill', 'internet', 5000, 'monthly', 10, CURRENT_DATE, '$userA')
            ''');
            await session.execute('''
            INSERT INTO recurring_bill_members (bill_id, person_id, share_paisa)
            VALUES ('$billInvalid', '$personB1', 5000)
            ''');
          }),
          throwsA(isA<ServerException>()),
        );

        final countBillInvalid = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM recurring_bills WHERE id = '$billInvalid'",
          ),
        );
        expect(
          countBillInvalid.first[0],
          equals(0),
          reason: 'Failed member insert must roll back recurring bill!',
        );

        // 3. Cross-workspace member rejected on UPDATE
        await expectLater(
          adminDbService.pool!.withConnection((conn) async {
            await conn.execute('''
            UPDATE recurring_bill_members
            SET person_id = '$personB1'
            WHERE bill_id = '$billValid' AND person_id = '$personA1'
            ''');
          }),
          throwsA(isA<ServerException>()),
        );
      });

      test('Settlements: accepts same-workspace persons, rejects cross-workspace from/to person on INSERT & UPDATE with atomic rollback', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final settlementValid = uuid.v4();
        final settlementInvalidFrom = uuid.v4();
        final settlementInvalidTo = uuid.v4();

        // 1. Same-workspace persons succeed on INSERT
        await appDbService.withUserContext(userA, (session) async {
          await session.execute('''
          INSERT INTO settlements (id, workspace_id, from_person_id, to_person_id, amount_paisa, created_by)
          VALUES ('$settlementValid', '$wsA', '$personA1', '$personA2', 2500, '$userA')
          ''');
        });

        final checkSet = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM settlements WHERE id = '$settlementValid'",
          ),
        );
        expect(checkSet.first[0], equals(1));

        // 2. Cross-workspace from_person rejected on INSERT
        await expectLater(
          appDbService.withUserContext(userA, (session) async {
            await session.execute('''
            INSERT INTO settlements (id, workspace_id, from_person_id, to_person_id, amount_paisa, created_by)
            VALUES ('$settlementInvalidFrom', '$wsA', '$personB1', '$personA2', 2500, '$userA')
            ''');
          }),
          throwsA(isA<ServerException>()),
        );
        final countFromInvalid = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM settlements WHERE id = '$settlementInvalidFrom'",
          ),
        );
        expect(countFromInvalid.first[0], equals(0));

        // 3. Cross-workspace to_person rejected on INSERT
        await expectLater(
          appDbService.withUserContext(userA, (session) async {
            await session.execute('''
            INSERT INTO settlements (id, workspace_id, from_person_id, to_person_id, amount_paisa, created_by)
            VALUES ('$settlementInvalidTo', '$wsA', '$personA1', '$personB1', 2500, '$userA')
            ''');
          }),
          throwsA(isA<ServerException>()),
        );
        final countToInvalid = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT count(*) FROM settlements WHERE id = '$settlementInvalidTo'",
          ),
        );
        expect(countToInvalid.first[0], equals(0));

        // 4. Cross-workspace person rejected on UPDATE
        await expectLater(
          adminDbService.pool!.withConnection((conn) async {
            await conn.execute('''
            UPDATE settlements
            SET to_person_id = '$personB1'
            WHERE id = '$settlementValid'
            ''');
          }),
          throwsA(isA<ServerException>()),
        );
      });

      test('Persons: immutability trigger prevents transferring person to another workspace while referenced', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        // Seed a settlement referencing personA1 in wsA
        final refSettlement = uuid.v4();
        await appDbService.withUserContext(userA, (session) async {
          await session.execute('''
          INSERT INTO settlements (id, workspace_id, from_person_id, to_person_id, amount_paisa, created_by)
          VALUES ('$refSettlement', '$wsA', '$personA1', '$personA2', 1000, '$userA')
          ''');
        });

        // Attempting to move personA1 to wsB while referenced in wsA must be rejected
        await expectLater(
          adminDbService.pool!.withConnection((conn) async {
            await conn.execute('''
            UPDATE persons
            SET workspace_id = '$wsB'
            WHERE id = '$personA1'
            ''');
          }),
          throwsA(isA<ServerException>()),
        );

        // Verify workspace_id was not modified
        final checkWs = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            "SELECT workspace_id FROM persons WHERE id = '$personA1'",
          ),
        );
        expect(checkWs.first[0].toString(), equals(wsA));
      });
    });

    group('SEC-P2-03: Workspace Invitation Role Governance & Recipient Binding Live Integration Tests', () {
      test('rejects direct INSERT of privileged roles (owner, admin) via database constraint chk_invitation_role_allowlist', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final testWs = uuid.v4();
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('''
          INSERT INTO workspaces (id, name, owner_id)
          VALUES ('$testWs', 'Role Gov WS', '$user1')
          ''');
        });

        // 1. Attempt inserting role 'owner' directly into workspace_invitations
        await expectLater(
          adminDbService.pool!.withConnection((conn) async {
            await conn.execute('''
            INSERT INTO workspace_invitations 
            (workspace_id, invited_email, invite_code, role, invited_by)
            VALUES ('$testWs', 'victim@udharbook.app', 'code-priv-1', 'owner'::workspace_role, '$user1')
            ''');
          }),
          throwsA(isA<ServerException>()),
          reason: 'Database check constraint must reject invitation with role owner!',
        );

        // 2. Attempt inserting role 'admin' directly into workspace_invitations
        await expectLater(
          adminDbService.pool!.withConnection((conn) async {
            await conn.execute('''
            INSERT INTO workspace_invitations 
            (workspace_id, invited_email, invite_code, role, invited_by)
            VALUES ('$testWs', 'victim@udharbook.app', 'code-priv-2', 'admin'::workspace_role, '$user1')
            ''');
          }),
          throwsA(isA<ServerException>()),
          reason: 'Database check constraint must reject invitation with role admin!',
        );

        // 3. Verify allowed roles 'editor' and 'viewer' are accepted
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('''
          INSERT INTO workspace_invitations 
          (workspace_id, invited_email, invite_code, role, invited_by)
          VALUES ('$testWs', 'editor@udharbook.app', 'code-ok-edit', 'editor'::workspace_role, '$user1'),
                 ('$testWs', 'viewer@udharbook.app', 'code-ok-view', 'viewer'::workspace_role, '$user1')
          ''');

          final count = await conn.execute(
            "SELECT count(*) FROM workspace_invitations WHERE workspace_id = '$testWs'",
          );
          expect(count.first[0], equals(2));
        });
      });

      test('verifies live recipient identity binding, atomic update, and transactional rollback in PostgreSQL', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final testWs = uuid.v4();
        final testCode = 'code-${uuid.v4().substring(0, 8)}';
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('''
          INSERT INTO workspaces (id, name, owner_id)
          VALUES ('$testWs', 'Binding WS', '$user1')
          ''');
          await conn.execute('''
          INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active)
          VALUES ('$testWs', '$user1', 'owner'::workspace_role, true)
          ''');
          await conn.execute('''
          INSERT INTO workspace_invitations 
          (workspace_id, invited_email, invite_code, role, invited_by)
          VALUES ('$testWs', 'target-recipient@udharbook.app', '$testCode', 'editor'::workspace_role, '$user1')
          ''');
        });

        // 1. Alien user (user1 has different email in DB) attempts acceptance -> rejected by API
        final alienToken = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user1,
            email: 'user1-wrong@udharbook.app',
            workspaces: {},
          ),
        ).accessToken;

        final alienAcceptReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/invitations/accept'),
          body: jsonEncode({'invite_code': testCode}),
          headers: {
            'authorization': 'Bearer $alienToken',
            'content-type': 'application/json',
          },
        );
        final alienRes = await app.handler(alienAcceptReq);
        expect(alienRes.statusCode, equals(403));

        // Verify transaction rolled back: invitation is not accepted, no membership for alien
        await adminDbService.pool!.withConnection((conn) async {
          final invRow = await conn.execute(
            "SELECT accepted_at, accepted_by FROM workspace_invitations WHERE invite_code = '$testCode'",
          );
          expect(invRow.first[0], isNull);
          expect(invRow.first[1], isNull);

          final memberRow = await conn.execute(
            "SELECT count(*) FROM workspace_memberships WHERE workspace_id = '$testWs' AND user_id = '$user1' AND role != 'owner'",
          );
          expect(memberRow.first[0], equals(0));
        });

        // 2. Legitimate recipient accepts
        final legitToken = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user2,
            email: 'target-recipient@udharbook.app',
            workspaces: {},
          ),
        ).accessToken;

        final legitAcceptReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/invitations/accept'),
          body: jsonEncode({'invite_code': testCode}),
          headers: {
            'authorization': 'Bearer $legitToken',
            'content-type': 'application/json',
          },
        );
        final legitRes = await app.handler(legitAcceptReq);
        expect(legitRes.statusCode, equals(200));

        // Verify membership created and accepted_at populated
        await adminDbService.pool!.withConnection((conn) async {
          final invRow = await conn.execute(
            "SELECT accepted_at, accepted_by FROM workspace_invitations WHERE invite_code = '$testCode'",
          );
          expect(invRow.first[0], isNotNull);
          expect(invRow.first[1].toString(), equals(user2));

          final memberRow = await conn.execute(
            "SELECT role::text, is_active FROM workspace_memberships WHERE workspace_id = '$testWs' AND user_id = '$user2'",
          );
          expect(memberRow.isNotEmpty, isTrue);
          expect(memberRow.first[0], equals('editor'));
          expect(memberRow.first[1], isTrue);
        });

        // 3. Replay acceptance attempt -> rejected with 409
        final replayReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/invitations/accept'),
          body: jsonEncode({'invite_code': testCode}),
          headers: {
            'authorization': 'Bearer $legitToken',
            'content-type': 'application/json',
          },
        );
        final replayRes = await app.handler(replayReq);
        expect(replayRes.statusCode, equals(409));
      });

      test('verifies live invitation revocation sets revoked_at and blocks acceptance in PostgreSQL', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final testWs = uuid.v4();
        final testCode = 'code-rev-${uuid.v4().substring(0, 8)}';
        final invId = uuid.v4();
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('''
          INSERT INTO workspaces (id, name, owner_id)
          VALUES ('$testWs', 'Revoke Live WS', '$user1')
          ''');
          await conn.execute('''
          INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active)
          VALUES ('$testWs', '$user1', 'owner'::workspace_role, true)
          ''');
          await conn.execute('''
          INSERT INTO workspace_invitations 
          (id, workspace_id, invited_email, invite_code, role, invited_by)
          VALUES ('$invId', '$testWs', 'recipient@udharbook.app', '$testCode', 'viewer'::workspace_role, '$user1')
          ''');
        });

        // Owner revokes invitation
        final ownerToken = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user1,
            email: 'owner@udharbook.app',
            workspaces: {testWs: 'owner'},
          ),
        ).accessToken;

        final revokeReq = Request(
          'DELETE',
          Uri.parse('http://localhost/api/v1/workspaces/$testWs/invitations/$invId'),
          headers: {
            'authorization': 'Bearer $ownerToken',
          },
        );
        final revokeRes = await app.handler(revokeReq);
        expect(revokeRes.statusCode, equals(200));

        // Verify revoked_at is set in database
        await adminDbService.pool!.withConnection((conn) async {
          final row = await conn.execute(
            "SELECT revoked_at FROM workspace_invitations WHERE id = '$invId'",
          );
          expect(row.first[0], isNotNull);
        });

        // Recipient attempts acceptance -> rejected with 400
        final recipientToken = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user2,
            email: 'recipient@udharbook.app',
            workspaces: {},
          ),
        ).accessToken;

        final acceptReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/invitations/accept'),
          body: jsonEncode({'invite_code': testCode}),
          headers: {
            'authorization': 'Bearer $recipientToken',
            'content-type': 'application/json',
          },
        );
        final acceptRes = await app.handler(acceptReq);
        expect(acceptRes.statusCode, equals(400));
        final body = jsonDecode(await acceptRes.readAsString()) as Map<String, dynamic>;
        expect(body['error']['message'], contains('revoked'));
      });
    });

    group('SEC-P2-04: Refresh Token Lifecycle & PostgreSQL RLS Integration Suite', () {
      test('live PostgreSQL refresh token creation, rotation, and usage tracking', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        // 1. Generate token pair and record initial refresh token in PostgreSQL
        final initialPair = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user1,
            email: 'user1@udharbook.app',
            workspaces: {ws1: 'owner'},
            deviceId: 'pg-device-1',
          ),
        );
        final initialRefreshToken = initialPair.refreshToken;
        await app.authRoutes.recordRefreshToken(
          userId: user1,
          refreshToken: initialRefreshToken,
          deviceId: 'pg-device-1',
        );

        // Verify row exists in PostgreSQL
        await adminDbService.pool!.withConnection((conn) async {
          final rows = await conn.execute(
            "SELECT id, family_id, is_used, is_revoked, device_id FROM refresh_tokens WHERE user_id = '$user1' AND device_id = 'pg-device-1' ORDER BY created_at DESC",
          );
          expect(rows.isNotEmpty, isTrue);
          expect(rows.first[2], isFalse); // is_used == false
          expect(rows.first[3], isFalse); // is_revoked == false
          expect(rows.first[4], equals('pg-device-1'));
        });

        // 2. Rotate token via refresh
        final refreshReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({
            'refresh_token': initialRefreshToken,
            'device_id': 'pg-device-1',
          }),
          headers: {'content-type': 'application/json'},
        );
        final refreshRes = await app.handler(refreshReq);
        expect(refreshRes.statusCode, equals(200));
        final refreshBody = jsonDecode(await refreshRes.readAsString()) as Map<String, dynamic>;
        final rotatedRefreshToken = refreshBody['refresh_token'] as String;
        expect(rotatedRefreshToken, isNot(equals(initialRefreshToken)));

        // Verify old row is marked is_used = true and new row is created
        await adminDbService.pool!.withConnection((conn) async {
          final rows = await conn.execute(
            "SELECT id, is_used, is_revoked FROM refresh_tokens WHERE user_id = '$user1' AND device_id = 'pg-device-1' ORDER BY created_at ASC",
          );
          expect(rows.length, greaterThanOrEqualTo(2));
          final usedRows = rows.where((r) => r[1] == true).toList();
          final activeRows = rows.where((r) => r[1] == false && r[2] == false).toList();
          expect(usedRows.isNotEmpty, isTrue);
          expect(activeRows.isNotEmpty, isTrue);
        });
      });

      test('live PostgreSQL replay detection triggers complete family revocation in database', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        // Generate and record token1
        final initialPair = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user1,
            email: 'user1@udharbook.app',
            workspaces: {ws1: 'owner'},
            deviceId: 'replay-device',
          ),
        );
        final token1 = initialPair.refreshToken;
        await app.authRoutes.recordRefreshToken(
          userId: user1,
          refreshToken: token1,
          deviceId: 'replay-device',
        );

        // Legitimate rotation 1 -> 2
        final refresh1Res = await app.handler(Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({
            'refresh_token': token1,
            'device_id': 'replay-device',
          }),
          headers: {'content-type': 'application/json'},
        ));
        expect(refresh1Res.statusCode, equals(200));
        final token2 = (jsonDecode(await refresh1Res.readAsString()) as Map<String, dynamic>)['refresh_token'] as String;

        // Attacker replays token1
        final replayRes = await app.handler(Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({
            'refresh_token': token1,
            'device_id': 'replay-device',
          }),
          headers: {'content-type': 'application/json'},
        ));
        expect(replayRes.statusCode, equals(401));

        // Verify in PostgreSQL that all tokens in that family are now is_revoked = true with revoked_at set
        await adminDbService.pool!.withConnection((conn) async {
          final claims = app.jwtService.verifyRefreshTokenDetails(token1);
          final rows = await conn.execute(
            "SELECT id, is_revoked, revoked_at FROM refresh_tokens WHERE family_id = '${claims.familyId}'",
          );
          expect(rows.isNotEmpty, isTrue);
          for (final row in rows) {
            expect(row[1], isTrue, reason: 'Every token in the replayed family must be revoked');
            expect(row[2], isNotNull, reason: 'revoked_at timestamp must be populated');
          }
        });

        // Legitimate token2 is now also rejected due to family revocation
        final refresh2Res = await app.handler(Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({
            'refresh_token': token2,
            'device_id': 'replay-device',
          }),
          headers: {'content-type': 'application/json'},
        ));
        expect(refresh2Res.statusCode, equals(401));
      });

      test('enforces PostgreSQL RLS tenant isolation on refresh_tokens table', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        // Generate and record tokens for user1 and user2
        final pair1 = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user1,
            email: 'user1@udharbook.app',
            workspaces: {ws1: 'owner'},
            deviceId: 'u1-dev',
          ),
        );
        final pair2 = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: user2,
            email: 'user2@udharbook.app',
            workspaces: {ws2: 'owner'},
            deviceId: 'u2-dev',
          ),
        );
        await app.authRoutes.recordRefreshToken(
          userId: user1,
          refreshToken: pair1.refreshToken,
          deviceId: 'u1-dev',
        );
        await app.authRoutes.recordRefreshToken(
          userId: user2,
          refreshToken: pair2.refreshToken,
          deviceId: 'u2-dev',
        );

        // Test RLS query directly using appDbService withUserContext
        await appDbService.withUserContext(user1, (conn) async {
          final rows = await conn.execute('SELECT user_id FROM refresh_tokens');
          expect(rows.isNotEmpty, isTrue);
          for (final row in rows) {
            expect(row[0].toString(), equals(user1));
          }
        });

        await appDbService.withUserContext(user2, (conn) async {
          final rows = await conn.execute('SELECT user_id FROM refresh_tokens');
          expect(rows.isNotEmpty, isTrue);
          for (final row in rows) {
            expect(row[0].toString(), equals(user2));
          }
        });

        // Verify API session listing is strictly isolated
        final sessionsU1Res = await app.handler(Request(
          'GET',
          Uri.parse('http://localhost/api/v1/auth/sessions'),
          headers: {'authorization': 'Bearer $tokenUser1'},
        ));
        expect(sessionsU1Res.statusCode, equals(200));
        final u1Sessions = (jsonDecode(await sessionsU1Res.readAsString()) as Map<String, dynamic>)['sessions'] as List;
        expect(u1Sessions.isNotEmpty, isTrue);
        final u1SessionId = u1Sessions.first['id'] as String;

        // User2 attempts to delete User1's session -> must return 404
        final deleteRes = await app.handler(Request(
          'DELETE',
          Uri.parse('http://localhost/api/v1/auth/sessions/$u1SessionId'),
          headers: {'authorization': 'Bearer $tokenUser2'},
        ));
        expect(deleteRes.statusCode, equals(404));

        // User1 can delete their own session -> returns 200
        final deleteOwnRes = await app.handler(Request(
          'DELETE',
          Uri.parse('http://localhost/api/v1/auth/sessions/$u1SessionId'),
          headers: {'authorization': 'Bearer $tokenUser1'},
        ));
        expect(deleteOwnRes.statusCode, equals(200));
      });
    });

    group('SEC-P2-05: Sensitive REST Mutation Audit Logging Suite', () {
      test('REST transaction mutation creates an immutable audit_log record in live PostgreSQL', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final personId = uuid.v4();
        final txId = uuid.v4();

        // 1. Create person via REST API
        final personRes = await app.handler(Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1/persons'),
          body: jsonEncode({
            'id': personId,
            'name': 'Audit Person Live',
            'phone': '+919123456789',
          }),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $tokenUser1',
          },
        ));
        expect(personRes.statusCode, anyOf([200, 201]));

        // 2. Create financial transaction via REST API
        final txRes = await app.handler(Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1/transactions'),
          body: jsonEncode({
            'id': txId,
            'description': 'Live DB payment audit test',
            'amount_paisa': 750000,
            'type': 'debtGiven',
            'date': DateTime.now().toIso8601String(),
            'payment_method': 'cash',
            'category': 'Audit',
            'parties': [
              {'person_id': personId, 'role': 'recipient', 'amount_paisa': 750000}
            ],
          }),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $tokenUser1',
          },
        ));
        expect(txRes.statusCode, anyOf([200, 201]));

        // 3. Verify in PostgreSQL that audit_log row exists with matching details
        await adminDbService.pool!.withConnection((conn) async {
          final rows = await conn.execute(
            '''
            SELECT id, entity_type, entity_id, workspace_id, action, actor_id, snapshot
            FROM audit_log
            WHERE entity_id = '$txId'
            ''',
          );
          expect(rows.isNotEmpty, isTrue, reason: 'Transaction creation must persist an audit_log entry');
          final row = rows.first;
          expect(row[1].toString(), equals('transaction'));
          expect(row[2].toString(), equals(txId));
          expect(row[3].toString(), equals(ws1));
          expect(row[4].toString(), equals('CREATE'));
          expect(row[5].toString(), equals(user1));

          final snapshot = row[6] is Map
              ? (row[6] as Map).cast<String, dynamic>()
              : (jsonDecode(row[6].toString()) as Map<String, dynamic>);
          expect(snapshot['amount_paisa'], equals(750000));
          expect(snapshot['type'], equals('debtGiven'));
        });

        // 4. Soft-delete transaction via REST API
        final delRes = await app.handler(Request(
          'DELETE',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1/transactions/$txId'),
          headers: {'authorization': 'Bearer $tokenUser1'},
        ));
        expect(delRes.statusCode, equals(200));

        // 5. Verify DELETE audit log in PostgreSQL
        await adminDbService.pool!.withConnection((conn) async {
          final rows = await conn.execute(
            '''
            SELECT action, actor_id, snapshot
            FROM audit_log
            WHERE entity_id = '$txId' AND action = 'DELETE'
            ''',
          );
          expect(rows.isNotEmpty, isTrue, reason: 'Transaction deletion must persist a DELETE audit_log entry');
          final row = rows.first;
          expect(row[0].toString(), equals('DELETE'));
          expect(row[1].toString(), equals(user1));
          final snapshot = row[2] is Map
              ? (row[2] as Map).cast<String, dynamic>()
              : (jsonDecode(row[2].toString()) as Map<String, dynamic>);
          expect(snapshot['is_deleted'], equals(true));
        });
      });

      test('database enforces audit_log immutability via trigger trg_audit_log_immutable', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final entityId = uuid.v4();
        int auditEntryId = 0;

        // Insert a test audit record via admin connection without explicit id (auto BIGSERIAL)
        await adminDbService.pool!.withConnection((conn) async {
          final res = await conn.execute(
            '''
            INSERT INTO audit_log (entity_type, entity_id, workspace_id, action, actor_id, snapshot, server_version)
            VALUES ('transaction', '$entityId', '$ws1', 'CREATE', '$user1', '{"amount": 100}', 1)
            RETURNING id
            ''',
          );
          auditEntryId = res.first[0] as int;
        });

        // Attempting UPDATE on audit_log must throw an exception from trg_audit_log_immutable
        await adminDbService.pool!.withConnection((conn) async {
          expect(
            () => conn.execute(
              "UPDATE audit_log SET action = 'UPDATE' WHERE id = $auditEntryId",
            ),
            throwsA(isA<ServerException>().having(
              (e) => e.message,
              'message',
              contains('audit_log is append-only and entries cannot be modified or deleted'),
            )),
          );
        });

        // Attempting DELETE on audit_log must throw an exception from trg_audit_log_immutable
        await adminDbService.pool!.withConnection((conn) async {
          expect(
            () => conn.execute(
              "DELETE FROM audit_log WHERE id = $auditEntryId",
            ),
            throwsA(isA<ServerException>().having(
              (e) => e.message,
              'message',
              contains('audit_log is append-only and entries cannot be modified or deleted'),
            )),
          );
        });
      });

      test('enforces PostgreSQL RLS tenant isolation on audit_log table', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        // Query audit_log under User1 context -> should see ws1 records
        await appDbService.withUserContext(user1, (conn) async {
          final rows = await conn.execute(
            "SELECT id FROM audit_log WHERE workspace_id = '$ws1'",
          );
          expect(rows.isNotEmpty, isTrue, reason: 'User1 must have access to ws1 audit logs');
        });

        // Query audit_log under User2 context -> must NOT see ws1 records (RLS filters them out)
        await appDbService.withUserContext(user2, (conn) async {
          final rows = await conn.execute(
            "SELECT id FROM audit_log WHERE workspace_id = '$ws1'",
          );
          expect(rows.isEmpty, isTrue, reason: 'User2 must not see ws1 audit logs via PostgreSQL RLS');
        });
      });

      test('user security audit events (workspace_id IS NULL) are isolated to actor via RLS', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final sessionEntityId = uuid.v4();
        int sessionAuditId = 0;

        // Insert a user-level security audit entry for User1 (workspace_id is null)
        await appDbService.withUserContext(user1, (conn) async {
          final res = await conn.execute(
            '''
            INSERT INTO audit_log (entity_type, entity_id, workspace_id, action, actor_id, snapshot, server_version)
            VALUES ('session', '$sessionEntityId', NULL, 'REVOKE', '$user1', '{"scope": "all"}', 1)
            RETURNING id
            ''',
          );
          sessionAuditId = res.first[0] as int;
        });

        // User1 can view their own security audit entry
        await appDbService.withUserContext(user1, (conn) async {
          final rows = await conn.execute(
            "SELECT id FROM audit_log WHERE id = $sessionAuditId",
          );
          expect(rows.isNotEmpty, isTrue);
          expect(rows.first[0], equals(sessionAuditId));
        });

        // User2 cannot view User1's security audit entry
        await appDbService.withUserContext(user2, (conn) async {
          final rows = await conn.execute(
            "SELECT id FROM audit_log WHERE id = $sessionAuditId",
          );
          expect(rows.isEmpty, isTrue, reason: 'User2 must not view User1 session security audit entry');
        });
      });
    });
  });
}
