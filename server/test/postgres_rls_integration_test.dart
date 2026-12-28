@Tags(['postgres-live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';
import 'package:server/audit/audit_service.dart';
import 'package:server/auth/auth_middleware.dart';
import 'package:server/auth/firebase_verifier.dart';
import 'package:server/auth/google_key_store.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/db/migration_runner.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/rbac/roles.dart';
import 'package:server/routes/auth_routes.dart';
import 'package:server/routes/sync_routes.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/sync_service.dart';
import 'package:server/sync/sync_websocket_handler.dart';

const _p04TestFirebasePrivPem = '''-----BEGIN PRIVATE KEY-----
MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC1ABH75y1vtsjX
VWPfVRAJKV3rWi9sFBZ7PAvImdwdENrnFkmc0V4hbmVXejzU++s2TZGv2njUaroK
hKC7WyvLsW1wQE9cOekxkL5UimN1kT+HAFnd/gPaU7Y1+V+dzd5XiBwidKQUl8iP
bsKa8/AxsWzb+xQW3TIvdq5kitj4MTw2YS3IndNbnjncJjMwu42Y4rjwshxVHXgs
pmI3pvhzHdS9Hm7QOhEy0fEgDM8hjQ9gwFpM6OCp26GTEo9RpJWVn6BMEdh5XjzG
uF63Eekd6zVubKHXvAPIqutPYZi1C6GWQtC0cNVw6kMNs2TGK5BIBhM4knMhQA5n
vDMWVVOtAgMBAAECggEAQ54CGewUIk7TmvYweEdL1VBZ4MlxO9wJRgJ5mHg6LbWV
QY0m9OmWU8DtJQ/qV9rA1SmHSn3AdAJm+/TuIu/9XXwsGSo9O4P65ORg5i5I16vq
YqGz8OWrRM3PHTzLBqXY8TRM5mZSwcquRz8mfkKxMa9JrqiOqbf6vpaEsdTZF2aT
GHrXFFyuu0nwQI2bR4EHH1BiOU5fdLVLuqiNI0oNfjlludcrUiamNM8eFQkH6EPo
JMKh+tHcvgXYi8UVIOgFZHu+tVn6DpoV2uG/wsP7G0hOXv81NEC9a1PqcFYlDKlc
5n0DR1hM1nFyXnZjJI3drwCvNDLaL30LK2uD3/xx1QKBgQD1LtOb+0wjdh895nyg
eNRBwDUxWeYuSf0HqrL+RrwmsREUNVe4BYgHMIZqAr+acaKSxpkNSfnlMYdCbcbP
QS0DfiCHuvnEj0j1LipXl1vZ8X5wuoymoDruwem4sIu3M5JeJ8xf6z5RtNl0S+4a
lrZnjSbeVngOZdOrl4al7AnZzwKBgQC8/Fg3Sm4wl5Rh6ckcYk44jRLwZSeUzHRj
VU9lnaGgxITE7hIXYhTGCeSxHZUtOpFNHQlbXPaetBoKdEaV/775IfjgsrbR8KCS
pq9wcbOCYKjv6kMgD0zzZf88rTzxpvcmjYzJuRFYctEW3TMtsVhMItr1jQ/cK428
CBHXHe6lwwKBgAIlvNi65LnSyQdDw4esRz+kLVMXVHrHTx4IErVDbVZxapLgvLnx
4nUdqa+4AnGZ2TCr6J9DLJsjSen9CCa8jWZgbmyB6Lod/yeWlexaeQV5pf/awmyb
Lqj0rdVeRnr+SqPkeVfFubABg34PRDCbbVGO3O5Jl5eYsLfqBdXiMVvlAoGBAJMM
fs+22Hpy14BAWr39OAQEsUHgU6YSWFWaYccdmk/v2acp32XWaXeW5x1xeUvSEJFC
EK/IbBUc6k5MH0hD0SMk7fRY2qwMYcT6cfQ6ZIUEFS9oxoZBoYyaRrm9ynf1hMW4
yl2D5R0/abYys8nP/nZvgJQkCL02Hni6hrctkS3lAoGAAzHNYe1o1HnmyTqIPkww
m3zsM/Drz1oSEBL1ClJHzV7TmWdp5qmb2yIpUZ2Ed7hcVZH0hgy3+11c0COfu94w
WBX6BVKZFFpIL1q3nBIBeZMWV6yZppSckjVYakXJFGqPVvG1cO8W4q7bRz90vQxU
Q7iNH+L0rCug56ZpFBk83rI=
-----END PRIVATE KEY-----''';

const _p04TestFirebaseCertPem = '''-----BEGIN CERTIFICATE-----
MIIC/zCCAeegAwIBAgIUcbinTMqpPTW3ltocDh1LBuuRqJcwDQYJKoZIhvcNAQEL
BQAwDzENMAsGA1UEAwwEa2V5QTAeFw0yNjEwMjEyMTA3MjNaFw0zNjEwMTgyMTA3
MjNaMA8xDTALBgNVBAMMBGtleUEwggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAwggEK
AoIBAQC1ABH75y1vtsjXVWPfVRAJKV3rWi9sFBZ7PAvImdwdENrnFkmc0V4hbmVX
ejzU++s2TZGv2njUaroKhKC7WyvLsW1wQE9cOekxkL5UimN1kT+HAFnd/gPaU7Y1
+V+dzd5XiBwidKQUl8iPbsKa8/AxsWzb+xQW3TIvdq5kitj4MTw2YS3IndNbnjnc
JjMwu42Y4rjwshxVHXgspmI3pvhzHdS9Hm7QOhEy0fEgDM8hjQ9gwFpM6OCp26GT
Eo9RpJWVn6BMEdh5XjzGuF63Eekd6zVubKHXvAPIqutPYZi1C6GWQtC0cNVw6kMN
s2TGK5BIBhM4knMhQA5nvDMWVVOtAgMBAAGjUzBRMB0GA1UdDgQWBBRJCIcKr23R
OCbtA6gOntSAkTZMLzAfBgNVHSMEGDAWgBRJCIcKr23ROCbtA6gOntSAkTZMLzAP
BgNVHRMBAf8EBTADAQH/MA0GCSqGSIb3DQEBCwUAA4IBAQBXXKrAUz//1BeqbaVc
fvVNuZAVcY1Zu7YvuGXQD7wEWeSH4MXzBjJG7Ru3U5e57DdMuF/z4yIpPh2Feex0
WtFjws5BAVMGr45/t4gYwohV+H0mu/WW8Y0biVvn/MB1n+vIzeK/rEKZ2iIkLKy0
eZsHm9/JmYwh/gwOHM43UBTJHrvYVupICUfDbzbNvQm9BAVNj29gd4jmd28fCP9g
wFLBdA73hznPIkUBYXaMJ27zyfJoK/iGZnZlmz1dfPpzwIos/cCKM6d7Yyxzx3f6
2pasq181KSqInVxgJHSVH95Z/m93GQPXvTc4QOL/qb2DZ0j9yoMTn0x3kYs+eO5y
PQZi
-----END CERTIFICATE-----''';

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
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES ('$user1', 'auth-user-1', 'User 1', 'user1@udharbook.app'),
                   ('$user2', 'auth-user-2', 'User 2', 'user2@udharbook.app')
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
      'verifies live PostgreSQL migrations 001-012 apply in transaction',
      () async {
        if (!isDbReachable) {
          reportBlocked('migrations');
          return;
        }

        final runner = MigrationRunner();
        final allApplied = await adminDbService.pool!.withConnection(
          (conn) => runner.getAppliedVersions(conn),
        );
        expect(allApplied, containsAll([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]));

        final repeatPending = await adminDbService.pool!.withConnection(
          (conn) => runner.runPending(conn),
        );
        expect(repeatPending, isEmpty);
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
          INSERT INTO users (id, auth_provider_id, display_name, email)
          VALUES ('$user1', 'auth-user-1', 'User 1', 'user1@udharbook.app'),
                 ('$user2', 'auth-user-2', 'User 2', 'user2@udharbook.app')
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
        final targetRecipientId = uuid.v4();
        const targetRecipientEmail = 'target-recipient@udharbook.app';
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES (\$1, \$2, 'Target Recipient', \$3)
            ON CONFLICT (id) DO NOTHING
            ''',
            parameters: [
              targetRecipientId,
              'auth-target-$targetRecipientId',
              targetRecipientEmail,
            ],
          );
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
          VALUES ('$testWs', '$targetRecipientEmail', '$testCode', 'editor'::workspace_role, '$user1')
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

        // 2. Legitimate recipient accepts (trusted DB email matches invited_email)
        final legitToken = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: targetRecipientId,
            email: targetRecipientEmail,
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
          expect(invRow.first[1].toString(), equals(targetRecipientId));

          final memberRow = await conn.execute(
            "SELECT role::text, is_active FROM workspace_memberships WHERE workspace_id = '$testWs' AND user_id = '$targetRecipientId'",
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
        final revokedRecipientId = uuid.v4();
        const revokedRecipientEmail = 'recipient@udharbook.app';
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES (\$1, \$2, 'Revoked Test Recipient', \$3)
            ON CONFLICT (id) DO NOTHING
            ''',
            parameters: [
              revokedRecipientId,
              'auth-rev-$revokedRecipientId',
              revokedRecipientEmail,
            ],
          );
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
          VALUES ('$invId', '$testWs', '$revokedRecipientEmail', '$testCode', 'viewer'::workspace_role, '$user1')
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
            userId: revokedRecipientId,
            email: revokedRecipientEmail,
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

    group('P0-4: Workspace RLS, Membership Escalation, Invitation Security & Auth Context (udharbook_app)', () {
      test('fresh database applies migrations 001-013 cleanly and app role cannot bypass RLS', () async {
        if (!isDbReachable) {
          reportBlocked('P0-4 fresh migrations & role check');
          return;
        }

        // 1. Verify udharbook_app role is unprivileged (NOSUPERUSER, NOBYPASSRLS)
        await appDbService.withUserContext(user1, (session) async {
          final roleRes = await session.execute(
            'SELECT current_user::text, rolsuper, rolbypassrls FROM pg_roles WHERE rolname = current_user',
          );
          expect(roleRes.length, equals(1));
          expect(roleRes.first[0], equals(config.appDbUser));
          expect(roleRes.first[1], isFalse);
          expect(roleRes.first[2], isFalse);
        });

        // 2. Verify fresh database migration from 001 through 011
        final freshDbName =
            'udharbook_p04_fresh_${DateTime.now().millisecondsSinceEpoch}';
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('CREATE DATABASE "$freshDbName"');
        });

        final freshConfig = EnvConfig(
          host: config.host,
          port: config.port,
          dbHost: config.dbHost,
          dbPort: config.dbPort,
          dbName: freshDbName,
          dbUser: config.dbUser,
          dbPassword: config.dbPassword,
          dbSsl: config.dbSsl,
          jwtSecret: config.jwtSecret,
          refreshSecret: config.refreshSecret,
          firebaseProjectId: config.firebaseProjectId,
          enableMockAuth: config.enableMockAuth,
          environment: config.environment,
          appDbUser: config.appDbUser,
          appDbPassword: config.appDbPassword,
          corsAllowedOrigins: config.corsAllowedOrigins,
        );
        final freshDb = DbService(freshConfig);

        try {
          final initialized = await freshDb.initialize();
          expect(initialized, isTrue);

          final runner = MigrationRunner();
          final applied = await freshDb.pool!.withConnection(
            (conn) => runner.runPending(conn),
          );
          expect(applied.length, equals(15));

          final versions = await freshDb.pool!.withConnection(
            (conn) => runner.getAppliedVersions(conn),
          );
          expect(versions, equals([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]));

          final repeat = await freshDb.pool!.withConnection(
            (conn) => runner.runPending(conn),
          );
          expect(repeat, isEmpty);
        } finally {
          await freshDb.close();
          await adminDbService.pool!.withConnection((conn) async {
            await conn.execute('DROP DATABASE IF EXISTS "$freshDbName"');
          });
        }
      });

      test('authenticated workspace creation, owner membership bootstrap, and auth login membership retrieval succeed under udharbook_app', () async {
        if (!isDbReachable) {
          reportBlocked('P0-4 workspace creation & auth memberships');
          return;
        }

        final userA = uuid.v4();
        final userB = uuid.v4();
        final authSubA = 'firebase-p04-a-$userA';
        final authSubB = 'firebase-p04-b-$userB';
        final emailA = 'p04-owner-a-${userA.substring(0, 8)}@udharbook.app';
        final emailB = 'p04-owner-b-${userB.substring(0, 8)}@udharbook.app';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES (\$1, \$2, 'P04 User A', \$3),
                   (\$4, \$5, 'P04 User B', \$6)
            ''',
            parameters: [userA, authSubA, emailA, userB, authSubB, emailB],
          );
        });

        final tokenA = app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: userA, email: emailA, workspaces: const {}),
            )
            .accessToken;

        // 1. Authenticated POST /api/v1/workspaces runs under udharbook_app via withUserContext
        final wsCreateRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({
              'name': 'P04 Created Workspace',
              'type': 'household',
            }),
            headers: {
              'authorization': 'Bearer $tokenA',
              'content-type': 'application/json',
            },
          ),
        );
        expect(wsCreateRes.statusCode, equals(200));
        final wsData =
            jsonDecode(await wsCreateRes.readAsString()) as Map<String, dynamic>;
        final createdWsId = wsData['id'] as String;
        expect(wsData['role'], equals('owner'));

        // Verify workspace, owner membership, and audit entry persisted under udharbook_app
        await appDbService.withUserContext(userA, (session) async {
          final wsRows = await session.execute(
            'SELECT owner_id::text, name FROM workspaces WHERE id = \$1',
            parameters: [createdWsId],
          );
          expect(wsRows.length, equals(1));
          expect(wsRows.first[0], equals(userA));

          final memRows = await session.execute(
            'SELECT role::text, is_active FROM workspace_memberships WHERE workspace_id = \$1 AND user_id = \$2',
            parameters: [createdWsId, userA],
          );
          expect(memRows.length, equals(1));
          expect(memRows.first[0], equals('owner'));
          expect(memRows.first[1], isTrue);
        });

        // 2. Negative RLS: userA cannot insert a workspace claiming userB as owner_id
        await expectLater(
          appDbService.withUserContext(userA, (session) async {
            await session.execute(
              '''
              INSERT INTO workspaces (id, name, owner_id)
              VALUES (\$1, 'Spoofed Owner WS', \$2)
              ''',
              parameters: [uuid.v4(), userB],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        // Negative RLS: empty user context cannot insert workspace
        await expectLater(
          appDbService.withUserContext('', (session) async {
            await session.execute(
              '''
              INSERT INTO workspaces (id, name, owner_id)
              VALUES (\$1, 'No Context WS', \$2)
              ''',
              parameters: [uuid.v4(), userA],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        // 3. Authentication login correctly retrieves authorized memberships under udharbook_app
        final mockAuthConfig = EnvConfig(
          host: config.host,
          port: config.port,
          dbHost: config.dbHost,
          dbPort: config.dbPort,
          dbName: config.dbName,
          dbUser: config.appDbUser,
          dbPassword: config.appDbPassword,
          dbSsl: config.dbSsl,
          jwtSecret: config.jwtSecret,
          refreshSecret: config.refreshSecret,
          firebaseProjectId: config.firebaseProjectId,
          enableMockAuth: true,
          environment: 'test',
          appDbUser: config.appDbUser,
          appDbPassword: config.appDbPassword,
        );
        final loginAuthRoutes = AuthRoutes(
          firebaseVerifier: FirebaseVerifier(mockAuthConfig),
          jwtService: app.jwtService,
          dbService: app.dbService,
        );

        final loginRes = await loginAuthRoutes.router.call(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/auth/login'),
            body: jsonEncode({
              'idToken': '$authSubA:$emailA:P04 User A',
            }),
            headers: {'content-type': 'application/json'},
          ),
        );
        expect(loginRes.statusCode, equals(200));
        final loginBody =
            jsonDecode(await loginRes.readAsString()) as Map<String, dynamic>;
        expect(loginBody['user']['id'], equals(userA));
        expect(
          (loginBody['user']['workspaces'] as Map<String, dynamic>)[createdWsId],
          equals('owner'),
        );
        final verifiedClaims = app.jwtService.verifyAccessToken(
          loginBody['access_token'] as String,
        );
        expect(verifiedClaims.workspaces[createdWsId], equals('owner'));

        // 4. Existing legitimate workspace read/write works using the logged-in token
        final listWsRes = await app.handler(
          Request(
            'GET',
            Uri.parse('http://localhost/api/v1/workspaces'),
            headers: {
              'authorization': 'Bearer ${loginBody['access_token']}',
            },
          ),
        );
        expect(listWsRes.statusCode, equals(200));
        final wsList =
            (jsonDecode(await listWsRes.readAsString()) as Map<String, dynamic>)['workspaces']
                as List;
        expect(wsList.any((w) => w['id'] == createdWsId && w['role'] == 'owner'), isTrue);
      });

      test('prevents cross-tenant invitation reads/updates while permitting legitimate lookup and acceptance under udharbook_app', () async {
        if (!isDbReachable) {
          reportBlocked('P0-4 invitation cross-tenant isolation');
          return;
        }

        final userA = uuid.v4();
        final userB = uuid.v4();
        final emailA = 'p04-inva-${userA.substring(0, 8)}@udharbook.app';
        final emailB = 'p04-invb-${userB.substring(0, 8)}@udharbook.app';
        final outsiderEmail = 'p04-other-${uuid.v4().substring(0, 8)}@udharbook.app';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES (\$1, \$2, 'Inviter A', \$3),
                   (\$4, \$5, 'Invitee B', \$6)
            ''',
            parameters: [
              userA,
              'auth-inva-$userA',
              emailA,
              userB,
              'auth-invb-$userB',
              emailB,
            ],
          );
        });

        final tokenA = app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: userA, email: emailA, workspaces: const {}),
            )
            .accessToken;
        final tokenB = app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: userB, email: emailB, workspaces: const {}),
            )
            .accessToken;

        // Create wsA (owned by A) and wsB (owned by B) via API
        final wsARes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': 'Tenant A WS'}),
            headers: {
              'authorization': 'Bearer $tokenA',
              'content-type': 'application/json',
            },
          ),
        );
        final wsAId =
            (jsonDecode(await wsARes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        final wsBRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': 'Tenant B WS'}),
            headers: {
              'authorization': 'Bearer $tokenB',
              'content-type': 'application/json',
            },
          ),
        );
        final wsBId =
            (jsonDecode(await wsBRes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        // userA invites userB into wsA; userB creates an invitation in wsB for outsiderEmail
        final invARes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsAId/invitations'),
            body: jsonEncode({'email': emailB, 'role': 'editor'}),
            headers: {
              'authorization': 'Bearer $tokenA',
              'content-type': 'application/json',
            },
          ),
        );
        expect(invARes.statusCode, equals(200));
        final invAData =
            jsonDecode(await invARes.readAsString()) as Map<String, dynamic>;
        final codeA = invAData['invite_code'] as String;

        final invBRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsBId/invitations'),
            body: jsonEncode({'email': outsiderEmail, 'role': 'viewer'}),
            headers: {
              'authorization': 'Bearer $tokenB',
              'content-type': 'application/json',
            },
          ),
        );
        expect(invBRes.statusCode, equals(200));
        final invBData =
            jsonDecode(await invBRes.readAsString()) as Map<String, dynamic>;
        final invBId = invBData['id'] as String;
        final codeB = invBData['invite_code'] as String;

        // 1. Negative: User A cannot read User B's invitation directly or via lookup RPC
        await appDbService.withUserContext(userA, (session) async {
          final directRead = await session.execute(
            'SELECT id::text FROM workspace_invitations WHERE id = \$1 OR invite_code = \$2',
            parameters: [invBId, codeB],
          );
          expect(
            directRead,
            isEmpty,
            reason: 'User A must not read User B invitation via table RLS',
          );

          final rpcLookup = await session.execute(
            'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1)',
            parameters: [codeB],
          );
          expect(rpcLookup, isEmpty);

          final spoofedLookup = await session.execute(
            'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1, \$2)',
            parameters: [codeB, outsiderEmail],
          );
          expect(
            spoofedLookup,
            isEmpty,
            reason: 'DB email mismatch must block spoofed lookup claim',
          );

          // 2. Negative: User A cannot update User B's invitation
          final directUpdate = await session.execute(
            '''
            UPDATE workspace_invitations
            SET accepted_by = \$1, accepted_at = now()
            WHERE id = \$2 OR invite_code = \$3
            RETURNING id::text
            ''',
            parameters: [userA, invBId, codeB],
          );
          expect(
            directUpdate,
            isEmpty,
            reason: 'User A must not update User B invitation',
          );
        });

        await expectLater(
          appDbService.withUserContext(userA, (session) async {
            await session.execute(
              'SELECT * FROM public.accept_workspace_invitation(\$1)',
              parameters: [codeB],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        // Verify empty context cannot read invitations either
        await appDbService.withUserContext('', (session) async {
          final anonRead = await session.execute(
            'SELECT id::text FROM workspace_invitations',
          );
          expect(anonRead, isEmpty);
        });

        // Verify invB remained untouched in PostgreSQL
        await adminDbService.pool!.withConnection((conn) async {
          final row = await conn.execute(
            'SELECT accepted_at, accepted_by FROM workspace_invitations WHERE id = \$1',
            parameters: [invBId],
          );
          expect(row.first[0], isNull);
          expect(row.first[1], isNull);
        });

        // 3. Positive: Invited userB cannot SELECT table directly before joining,
        //    but CAN look up their own invitation and accept it legitimately
        await appDbService.withUserContext(userB, (session) async {
          final rawTable = await session.execute(
            'SELECT id::text FROM workspace_invitations WHERE invite_code = \$1',
            parameters: [codeA],
          );
          expect(rawTable, isEmpty);

          final legitimateLookup = await session.execute(
            'SELECT out_workspace_id::text, out_role::text FROM public.lookup_workspace_invitation(\$1)',
            parameters: [codeA],
          );
          expect(legitimateLookup.length, equals(1));
          expect(legitimateLookup.first[0], equals(wsAId));
          expect(legitimateLookup.first[1], equals('editor'));
        });

        final acceptRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': codeA}),
            headers: {
              'authorization': 'Bearer $tokenB',
              'content-type': 'application/json',
            },
          ),
        );
        expect(acceptRes.statusCode, equals(200));
        final acceptBody =
            jsonDecode(await acceptRes.readAsString()) as Map<String, dynamic>;
        expect(acceptBody['workspace_id'], equals(wsAId));
        expect(acceptBody['role'], equals('editor'));
      });

      test('prevents viewer self-promotion, unauthorized role mutations, and cross-workspace membership writes under udharbook_app', () async {
        if (!isDbReachable) {
          reportBlocked('P0-4 membership escalation & cross-workspace writes');
          return;
        }

        final ownerId = uuid.v4();
        final adminId = uuid.v4();
        final editorId = uuid.v4();
        final viewerId = uuid.v4();
        final outsiderId = uuid.v4();

        final ownerEmail = 'p04-own-${ownerId.substring(0, 8)}@udharbook.app';
        final adminEmail = 'p04-adm-${adminId.substring(0, 8)}@udharbook.app';
        final editorEmail = 'p04-edt-${editorId.substring(0, 8)}@udharbook.app';
        final viewerEmail = 'p04-vwr-${viewerId.substring(0, 8)}@udharbook.app';
        final outsiderEmail = 'p04-out-${outsiderId.substring(0, 8)}@udharbook.app';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES (\$1, \$2, 'Owner', \$3),
                   (\$4, \$5, 'Admin', \$6),
                   (\$7, \$8, 'Editor', \$9),
                   (\$10, \$11, 'Viewer', \$12),
                   (\$13, \$14, 'Outsider', \$15)
            ''',
            parameters: [
              ownerId,
              'auth-o-$ownerId',
              ownerEmail,
              adminId,
              'auth-a-$adminId',
              adminEmail,
              editorId,
              'auth-e-$editorId',
              editorEmail,
              viewerId,
              'auth-v-$viewerId',
              viewerEmail,
              outsiderId,
              'auth-x-$outsiderId',
              outsiderEmail,
            ],
          );
        });

        String tokenFor(String id, String email) => app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: id, email: email, workspaces: const {}),
            )
            .accessToken;

        final ownerToken = tokenFor(ownerId, ownerEmail);
        final adminToken = tokenFor(adminId, adminEmail);
        final editorToken = tokenFor(editorId, editorEmail);
        final viewerToken = tokenFor(viewerId, viewerEmail);
        final outsiderToken = tokenFor(outsiderId, outsiderEmail);

        // Create workspace A (ownerId) and workspace B (outsiderId)
        final wsARes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': 'RBAC Isolation WS'}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(wsARes.statusCode, equals(200));
        final wsA =
            (jsonDecode(await wsARes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        final wsBRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': 'Outsider WS'}),
            headers: {
              'authorization': 'Bearer $outsiderToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(wsBRes.statusCode, equals(200));
        final wsB =
            (jsonDecode(await wsBRes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        Future<void> inviteAndAccept(
          String email,
          String token,
          String role,
        ) async {
          final invRes = await app.handler(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/workspaces/$wsA/invitations'),
              body: jsonEncode({'email': email, 'role': role}),
              headers: {
                'authorization': 'Bearer $ownerToken',
                'content-type': 'application/json',
              },
            ),
          );
          expect(invRes.statusCode, equals(200));
          final code =
              (jsonDecode(await invRes.readAsString()) as Map<String, dynamic>)['invite_code']
                  as String;

          final accRes = await app.handler(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/invitations/accept'),
              body: jsonEncode({'invite_code': code}),
              headers: {
                'authorization': 'Bearer $token',
                'content-type': 'application/json',
              },
            ),
          );
          expect(accRes.statusCode, equals(200));
        }

        await inviteAndAccept(viewerEmail, viewerToken, 'viewer');
        await inviteAndAccept(editorEmail, editorToken, 'editor');
        await inviteAndAccept(adminEmail, adminToken, 'editor');

        // Owner promotes adminId -> admin via API
        final promoteAdminRes = await app.handler(
          Request(
            'PUT',
            Uri.parse('http://localhost/api/v1/workspaces/$wsA/members/$adminId/role'),
            body: jsonEncode({'role': 'admin'}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(promoteAdminRes.statusCode, equals(200));

        // 1. Viewer cannot promote self to owner or modify another member or read invitations
        await appDbService.withUserContext(viewerId, (session) async {
          final selfPromote = await session.execute(
            '''
            UPDATE workspace_memberships
            SET role = 'owner'::workspace_role
            WHERE workspace_id = \$1 AND user_id = \$2
            RETURNING id::text
            ''',
            parameters: [wsA, viewerId],
          );
          expect(selfPromote, isEmpty);

          final otherUpdate = await session.execute(
            '''
            UPDATE workspace_memberships
            SET role = 'viewer'::workspace_role
            WHERE workspace_id = \$1 AND user_id = \$2
            RETURNING id::text
            ''',
            parameters: [wsA, editorId],
          );
          expect(otherUpdate, isEmpty);

          final viewerInvReads = await session.execute(
            'SELECT id::text FROM workspace_invitations WHERE workspace_id = \$1',
            parameters: [wsA],
          );
          expect(viewerInvReads, isEmpty);

          final wsUpdate = await session.execute(
            'UPDATE workspaces SET owner_id = \$1 WHERE id = \$2 RETURNING id::text',
            parameters: [viewerId, wsA],
          );
          expect(wsUpdate, isEmpty);

          final wsDelete = await session.execute(
            'DELETE FROM workspaces WHERE id = \$1 RETURNING id::text',
            parameters: [wsA],
          );
          expect(wsDelete, isEmpty);
        });

        await expectLater(
          appDbService.withUserContext(viewerId, (session) async {
            await session.execute(
              '''
              INSERT INTO workspace_memberships (workspace_id, user_id, role)
              VALUES (\$1, \$2, 'owner'::workspace_role)
              ''',
              parameters: [wsA, outsiderId],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        // 2. Editor cannot modify another member's role or directly update ANY workspaces column
        //    (owner_id, metadata, current_version, created_at, id), while legitimate synced writes
        //    still increment workspaces.current_version and owner/admin can still update metadata.
        late int initialVersion;
        late DateTime initialCreatedAt;
        await adminDbService.pool!.withConnection((conn) async {
          final verState = await conn.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
            parameters: [wsA],
          );
          final wsState = await conn.execute(
            'SELECT created_at FROM workspaces WHERE id = \$1',
            parameters: [wsA],
          );
          initialVersion = verState.first[0] as int;
          initialCreatedAt = wsState.first[0] as DateTime;
        });

        await appDbService.withUserContext(editorId, (session) async {
          final editorMemUpdate = await session.execute(
            '''
            UPDATE workspace_memberships
            SET role = 'admin'::workspace_role
            WHERE workspace_id = \$1 AND user_id = \$2
            RETURNING id::text
            ''',
            parameters: [wsA, viewerId],
          );
          expect(editorMemUpdate, isEmpty);

          final editorOwnerHijack = await session.execute(
            'UPDATE workspaces SET owner_id = \$1 WHERE id = \$2 RETURNING id::text',
            parameters: [editorId, wsA],
          );
          expect(editorOwnerHijack, isEmpty);

          final editorNameHijack = await session.execute(
            "UPDATE workspaces SET name = 'Hijacked Name' WHERE id = \$1 RETURNING id::text",
            parameters: [wsA],
          );
          expect(editorNameHijack, isEmpty);

          final editorVersionInflate = await session.execute(
            'UPDATE workspaces SET current_version = 999999 WHERE id = \$1 RETURNING id::text',
            parameters: [wsA],
          );
          expect(editorVersionInflate, isEmpty);

          final editorVersionReset = await session.execute(
            'UPDATE workspaces SET current_version = 0 WHERE id = \$1 RETURNING id::text',
            parameters: [wsA],
          );
          expect(editorVersionReset, isEmpty);

          final editorCreatedAtTamper = await session.execute(
            "UPDATE workspaces SET created_at = '2000-01-01T00:00:00Z'::timestamptz WHERE id = \$1 RETURNING id::text",
            parameters: [wsA],
          );
          expect(editorCreatedAtTamper, isEmpty);

          final editorIdTamper = await session.execute(
            'UPDATE workspaces SET id = \$1 WHERE id = \$2 RETURNING id::text',
            parameters: [uuid.v4(), wsA],
          );
          expect(editorIdTamper, isEmpty);
        });

        // Even admins and owners cannot directly tamper with current_version, created_at, or id
        for (final privilegedUserId in [adminId, ownerId]) {
          await expectLater(
            appDbService.withUserContext(privilegedUserId, (session) async {
              await session.execute(
                'UPDATE workspaces SET current_version = 999999 WHERE id = \$1',
                parameters: [wsA],
              );
            }),
            throwsA(
              isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
            ),
          );

          await expectLater(
            appDbService.withUserContext(privilegedUserId, (session) async {
              await session.execute(
                "UPDATE workspaces SET created_at = '2000-01-01T00:00:00Z'::timestamptz WHERE id = \$1",
                parameters: [wsA],
              );
            }),
            throwsA(
              isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
            ),
          );

          await expectLater(
            appDbService.withUserContext(privilegedUserId, (session) async {
              await session.execute(
                'UPDATE workspaces SET id = \$1 WHERE id = \$2',
                parameters: [uuid.v4(), wsA],
              );
            }),
            throwsA(
              isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
            ),
          );
        }

        // Verify untouched workspace metadata and workspace_sync_state prior to synced write
        await adminDbService.pool!.withConnection((conn) async {
          final verState = await conn.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
            parameters: [wsA],
          );
          final wsState = await conn.execute(
            'SELECT id::text, name, owner_id::text, created_at FROM workspaces WHERE id = \$1',
            parameters: [wsA],
          );
          expect(wsState.length, equals(1));
          expect(wsState.first[0], equals(wsA));
          expect(wsState.first[1], equals('RBAC Isolation WS'));
          expect(wsState.first[2], equals(ownerId));
          expect(verState.first[0], equals(initialVersion));
          expect(wsState.first[3], equals(initialCreatedAt));
        });

        final editorTxRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsA/transactions'),
            body: jsonEncode({
              'id': uuid.v4(),
              'type': 'expense',
              'description': 'Legitimate Editor Transaction',
              'amount_paisa': 12500,
              'date': DateTime.now().toUtc().toIso8601String(),
            }),
            headers: {
              'authorization': 'Bearer $editorToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(editorTxRes.statusCode, equals(200));

        // Direct synced entity insert under editor context also increments current_version
        await appDbService.withUserContext(editorId, (session) async {
          await session.execute(
            '''
            INSERT INTO persons (id, workspace_id, name, created_by)
            VALUES (\$1, \$2, 'Synced By Editor', \$3)
            ''',
            parameters: [uuid.v4(), wsA, editorId],
          );
        });

        await adminDbService.pool!.withConnection((conn) async {
          final wsState = await conn.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
            parameters: [wsA],
          );
          expect(wsState.first[0] as int, greaterThanOrEqualTo(initialVersion + 2));
        });

        // Owner and admin can still legitimately update workspace metadata under udharbook_app
        await appDbService.withUserContext(adminId, (session) async {
          final renamed = await session.execute(
            "UPDATE workspaces SET name = 'Renamed By Admin' WHERE id = \$1 RETURNING name",
            parameters: [wsA],
          );
          expect(renamed.length, equals(1));
          expect(renamed.first[0], equals('Renamed By Admin'));
        });

        await appDbService.withUserContext(ownerId, (session) async {
          final renamed = await session.execute(
            "UPDATE workspaces SET name = 'Renamed By Owner' WHERE id = \$1 RETURNING name",
            parameters: [wsA],
          );
          expect(renamed.length, equals(1));
          expect(renamed.first[0], equals('Renamed By Owner'));
        });

        // 3. Admin cannot promote to owner/admin or demote the workspace owner
        await expectLater(
          appDbService.withUserContext(adminId, (session) async {
            await session.execute(
              '''
              UPDATE workspace_memberships
              SET role = 'owner'::workspace_role
              WHERE workspace_id = \$1 AND user_id = \$2
              ''',
              parameters: [wsA, adminId],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        await appDbService.withUserContext(adminId, (session) async {
          final demoteOwner = await session.execute(
            '''
            UPDATE workspace_memberships
            SET role = 'viewer'::workspace_role
            WHERE workspace_id = \$1 AND user_id = \$2
            RETURNING id::text
            ''',
            parameters: [wsA, ownerId],
          );
          expect(demoteOwner, isEmpty);
        });

        await expectLater(
          appDbService.withUserContext(adminId, (session) async {
            await session.execute(
              '''
              INSERT INTO workspace_memberships (workspace_id, user_id, role)
              VALUES (\$1, \$2, 'admin'::workspace_role)
              ''',
              parameters: [wsA, outsiderId],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        // 4. Cross-workspace membership writes fail (owner of wsA cannot write wsB memberships)
        await expectLater(
          appDbService.withUserContext(ownerId, (session) async {
            await session.execute(
              '''
              INSERT INTO workspace_memberships (workspace_id, user_id, role)
              VALUES (\$1, \$2, 'owner'::workspace_role)
              ''',
              parameters: [wsB, ownerId],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        await expectLater(
          appDbService.withUserContext(ownerId, (session) async {
            await session.execute(
              '''
              INSERT INTO workspace_memberships (workspace_id, user_id, role)
              VALUES (\$1, \$2, 'viewer'::workspace_role)
              ''',
              parameters: [wsB, ownerId],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        await appDbService.withUserContext(ownerId, (session) async {
          final crossUpdate = await session.execute(
            '''
            UPDATE workspace_memberships
            SET role = 'viewer'::workspace_role
            WHERE workspace_id = \$1
            RETURNING id::text
            ''',
            parameters: [wsB],
          );
          expect(crossUpdate, isEmpty);
        });

        // 5. Positive authorized membership role update via API works under udharbook_app
        final upgradeViewerRes = await app.handler(
          Request(
            'PUT',
            Uri.parse('http://localhost/api/v1/workspaces/$wsA/members/$viewerId/role'),
            body: jsonEncode({'role': 'editor'}),
            headers: {
              'authorization': 'Bearer $adminToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(upgradeViewerRes.statusCode, equals(200));

        // Verify final authoritative DB roles remain intact
        await adminDbService.pool!.withConnection((conn) async {
          final rows = await conn.execute(
            'SELECT user_id::text, role::text FROM workspace_memberships WHERE workspace_id = \$1',
            parameters: [wsA],
          );
          final roleMap = {
            for (final r in rows) r[0].toString(): r[1].toString(),
          };
          expect(roleMap[ownerId], equals('owner'));
          expect(roleMap[adminId], equals('admin'));
          expect(roleMap[editorId], equals('editor'));
          expect(roleMap[viewerId], equals('editor'));
          expect(roleMap.containsKey(outsiderId), isFalse);
        });
      });

      test('blocks NULL-email fallback, email mismatch, unverified Firebase email, and email-for-phone substitution while preserving phone & verified-email invitations under udharbook_app', () async {
        if (!isDbReachable) {
          reportBlocked('P0-4 strict invitation identity & Firebase email_verified');
          return;
        }

        final ownerId = uuid.v4();
        final phoneUserId = uuid.v4();
        final wrongPhoneUserId = uuid.v4();
        final otherEmailUserId = uuid.v4();

        final ownerEmail = 'p04-strict-own-${ownerId.substring(0, 8)}@udharbook.app';
        final victimEmail = 'p04-victim-${uuid.v4().substring(0, 8)}@udharbook.app';
        final otherEmail = 'p04-other-${otherEmailUserId.substring(0, 8)}@udharbook.app';
        final targetPhone = '+92300${phoneUserId.replaceAll(RegExp(r'[^0-9]'), '').padRight(7, '1').substring(0, 7)}';
        final wrongPhone = '+92311${wrongPhoneUserId.replaceAll(RegExp(r'[^0-9]'), '').padRight(7, '2').substring(0, 7)}';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email, phone)
            VALUES (\$1, \$2, 'Strict Owner', \$3, NULL),
                   (\$4, \$5, 'Phone Only User', NULL, \$6),
                   (\$7, \$8, 'Wrong Phone User', NULL, \$9),
                   (\$10, \$11, 'Other Email User', \$12, NULL)
            ''',
            parameters: [
              ownerId,
              'auth-so-$ownerId',
              ownerEmail,
              phoneUserId,
              'auth-pu-$phoneUserId',
              targetPhone,
              wrongPhoneUserId,
              'auth-wp-$wrongPhoneUserId',
              wrongPhone,
              otherEmailUserId,
              'auth-oe-$otherEmailUserId',
              otherEmail,
            ],
          );
        });

        final ownerToken = app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: ownerId, email: ownerEmail, workspaces: const {}),
            )
            .accessToken;

        final wsRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': 'Strict Identity WS'}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(wsRes.statusCode, equals(200));
        final strictWsId =
            (jsonDecode(await wsRes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        // Owner creates an email-addressed invite (for victimEmail) and a phone-addressed invite
        final emailInvRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$strictWsId/invitations'),
            body: jsonEncode({'email': victimEmail, 'role': 'editor'}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(emailInvRes.statusCode, equals(200));
        final emailInviteCode =
            (jsonDecode(await emailInvRes.readAsString()) as Map<String, dynamic>)['invite_code']
                as String;

        final phoneInvRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$strictWsId/invitations'),
            body: jsonEncode({'phone': targetPhone, 'role': 'viewer'}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(phoneInvRes.statusCode, equals(200));
        final phoneInviteCode =
            (jsonDecode(await phoneInvRes.readAsString()) as Map<String, dynamic>)['invite_code']
                as String;

        // 1 & 2. User with users.email IS NULL cannot look up or accept an email invitation
        //        by passing another person's email in p_verified_email or a minted JWT claim
        await appDbService.withUserContext(phoneUserId, (session) async {
          final lookupRows = await session.execute(
            'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1, \$2)',
            parameters: [emailInviteCode, victimEmail],
          );
          expect(lookupRows, isEmpty);
        });

        await expectLater(
          appDbService.withUserContext(phoneUserId, (session) async {
            await session.execute(
              'SELECT * FROM public.accept_workspace_invitation(\$1, \$2)',
              parameters: [emailInviteCode, victimEmail],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        final spoofedJwtForNullEmailUser = app.jwtService
            .generateTokenPair(
              JwtUserClaims(
                userId: phoneUserId,
                email: victimEmail,
                workspaces: const {},
              ),
            )
            .accessToken;
        final httpSpoofRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': emailInviteCode}),
            headers: {
              'authorization': 'Bearer $spoofedJwtForNullEmailUser',
              'content-type': 'application/json',
            },
          ),
        );
        expect(httpSpoofRes.statusCode, equals(403));

        // 3. User with a different stored DB email cannot use a supplied victim email
        await appDbService.withUserContext(otherEmailUserId, (session) async {
          final lookupRows = await session.execute(
            'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1, \$2)',
            parameters: [emailInviteCode, victimEmail],
          );
          expect(lookupRows, isEmpty);
        });

        await expectLater(
          appDbService.withUserContext(otherEmailUserId, (session) async {
            await session.execute(
              'SELECT * FROM public.accept_workspace_invitation(\$1, \$2)',
              parameters: [emailInviteCode, victimEmail],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        // Email-matched user cannot substitute an email claim for a phone-addressed invite
        await expectLater(
          appDbService.withUserContext(otherEmailUserId, (session) async {
            await session.execute(
              'SELECT * FROM public.accept_workspace_invitation(\$1, \$2)',
              parameters: [phoneInviteCode, otherEmail],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        // Wrong-phone user supplying an email claim also cannot accept phone invitation
        await expectLater(
          appDbService.withUserContext(wrongPhoneUserId, (session) async {
            await session.execute(
              'SELECT * FROM public.accept_workspace_invitation(\$1, \$2)',
              parameters: [phoneInviteCode, victimEmail],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        // 4. Legitimate phone-only user CAN accept a phone-addressed invitation when DB phone matches
        final phoneUserToken = app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: phoneUserId, email: null, workspaces: const {}),
            )
            .accessToken;
        final phoneAcceptRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': phoneInviteCode}),
            headers: {
              'authorization': 'Bearer $phoneUserToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(phoneAcceptRes.statusCode, equals(200));
        final phoneAcceptBody =
            jsonDecode(await phoneAcceptRes.readAsString()) as Map<String, dynamic>;
        expect(phoneAcceptBody['workspace_id'], equals(strictWsId));
        expect(phoneAcceptBody['role'], equals('viewer'));

        // 5. Real cryptographic Firebase RS256 token with email_verified: false cannot
        //    persist email in public.users or obtain trusted email in JWT to claim victimEmail
        const fbProjectId = 'udharbook-p04-live';
        final realFirebaseConfig = EnvConfig(
          host: config.host,
          port: config.port,
          dbHost: config.dbHost,
          dbPort: config.dbPort,
          dbName: config.dbName,
          dbUser: config.appDbUser,
          dbPassword: config.appDbPassword,
          dbSsl: config.dbSsl,
          jwtSecret: config.jwtSecret,
          refreshSecret: config.refreshSecret,
          firebaseProjectId: fbProjectId,
          enableMockAuth: false,
          environment: 'test',
          appDbUser: config.appDbUser,
          appDbPassword: config.appDbPassword,
        );
        final keyStore = InMemoryGoogleKeyStore({'key-a-id': _p04TestFirebaseCertPem});
        final strictAuthRoutes = AuthRoutes(
          firebaseVerifier: FirebaseVerifier(realFirebaseConfig, keyStore),
          jwtService: app.jwtService,
          dbService: app.dbService,
        );
        final privKey = RSAPrivateKey(_p04TestFirebasePrivPem);
        final nowSeconds = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;

        String signFirebaseIdToken({
          required String sub,
          required String email,
          required bool emailVerified,
        }) {
          final jwt = JWT(
            {
              'sub': sub,
              'user_id': sub,
              'email': email,
              'email_verified': emailVerified,
              'name': 'Firebase Test User',
              'iat': nowSeconds - 10,
              'auth_time': nowSeconds - 10,
            },
            issuer: 'https://securetoken.google.com/$fbProjectId',
            audience: Audience([fbProjectId]),
            header: {'kid': 'key-a-id', 'alg': 'RS256'},
          );
          return jwt.sign(
            privKey,
            algorithm: JWTAlgorithm.RS256,
            expiresIn: const Duration(hours: 1),
            noIssueAt: true,
          );
        }

        final unverifiedFbSub = 'fb-unverified-${uuid.v4()}';
        final unverifiedLoginRes = await strictAuthRoutes.router.call(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/auth/login'),
            body: jsonEncode({
              'idToken': signFirebaseIdToken(
                sub: unverifiedFbSub,
                email: victimEmail,
                emailVerified: false,
              ),
            }),
            headers: {'content-type': 'application/json'},
          ),
        );
        expect(unverifiedLoginRes.statusCode, equals(200));
        final unverifiedLoginBody =
            jsonDecode(await unverifiedLoginRes.readAsString()) as Map<String, dynamic>;
        final unverifiedUserId = unverifiedLoginBody['user']['id'] as String;
        expect(unverifiedLoginBody['user']['email'], isNull);
        expect(
          app.jwtService
              .verifyAccessToken(unverifiedLoginBody['access_token'] as String)
              .email,
          isNull,
        );

        await adminDbService.pool!.withConnection((conn) async {
          final dbRow = await conn.execute(
            'SELECT email FROM users WHERE id = \$1',
            parameters: [unverifiedUserId],
          );
          expect(dbRow.first[0], isNull);
        });

        final unverifiedAcceptRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': emailInviteCode}),
            headers: {
              'authorization': 'Bearer ${unverifiedLoginBody['access_token']}',
              'content-type': 'application/json',
            },
          ),
        );
        expect(unverifiedAcceptRes.statusCode, equals(403));

        // 6. Verified-email Firebase RS256 token establishes trusted DB/JWT email & succeeds
        final verifiedFbSub = 'fb-verified-${uuid.v4()}';
        final verifiedLoginRes = await strictAuthRoutes.router.call(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/auth/login'),
            body: jsonEncode({
              'idToken': signFirebaseIdToken(
                sub: verifiedFbSub,
                email: victimEmail,
                emailVerified: true,
              ),
            }),
            headers: {'content-type': 'application/json'},
          ),
        );
        expect(verifiedLoginRes.statusCode, equals(200));
        final verifiedLoginBody =
            jsonDecode(await verifiedLoginRes.readAsString()) as Map<String, dynamic>;
        final verifiedUserId = verifiedLoginBody['user']['id'] as String;
        expect(verifiedLoginBody['user']['email'], equals(victimEmail));

        await appDbService.withUserContext(verifiedUserId, (session) async {
          final lookupRows = await session.execute(
            'SELECT out_workspace_id::text, out_role::text FROM public.lookup_workspace_invitation(\$1)',
            parameters: [emailInviteCode],
          );
          expect(lookupRows.length, equals(1));
          expect(lookupRows.first[0], equals(strictWsId));
          expect(lookupRows.first[1], equals('editor'));
        });

        final verifiedAcceptRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': emailInviteCode}),
            headers: {
              'authorization': 'Bearer ${verifiedLoginBody['access_token']}',
              'content-type': 'application/json',
            },
          ),
        );
        expect(verifiedAcceptRes.statusCode, equals(200));
        final verifiedAcceptBody =
            jsonDecode(await verifiedAcceptRes.readAsString()) as Map<String, dynamic>;
        expect(verifiedAcceptBody['workspace_id'], equals(strictWsId));
        expect(verifiedAcceptBody['role'], equals('editor'));
      });

      test('authorization helpers return non-null booleans and non-member lookups/triggers fail closed under udharbook_app', () async {
        if (!isDbReachable) {
          reportBlocked('P0-4 non-null boolean helpers & non-member fail-closed');
          return;
        }

        final ownerId = uuid.v4();
        final adminId = uuid.v4();
        final viewerId = uuid.v4();
        final nonMemberEmailId = uuid.v4();
        final nonMemberNullEmailId = uuid.v4();
        final nonMemberPhoneId = uuid.v4();
        final invitedEmailId = uuid.v4();
        final invitedPhoneId = uuid.v4();

        final ownerEmail = 'p04-3vl-own-${ownerId.substring(0, 8)}@udharbook.app';
        final adminEmail = 'p04-3vl-adm-${adminId.substring(0, 8)}@udharbook.app';
        final viewerEmail = 'p04-3vl-vwr-${viewerId.substring(0, 8)}@udharbook.app';
        final otherEmail = 'p04-3vl-non-${nonMemberEmailId.substring(0, 8)}@udharbook.app';
        final targetEmail = 'p04-3vl-tgt-${invitedEmailId.substring(0, 8)}@udharbook.app';
        final targetPhone = '+92301${invitedPhoneId.replaceAll(RegExp(r'[^0-9]'), '').padRight(7, '3').substring(0, 7)}';
        final wrongPhone = '+92302${nonMemberPhoneId.replaceAll(RegExp(r'[^0-9]'), '').padRight(7, '4').substring(0, 7)}';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email, phone)
            VALUES (\$1, \$2, '3VL Owner', \$3, NULL),
                   (\$4, \$5, '3VL Admin', \$6, NULL),
                   (\$7, \$8, '3VL Viewer', \$9, NULL),
                   (\$10, \$11, 'NonMember Email', \$12, NULL),
                   (\$13, \$14, 'NonMember NullEmail', NULL, NULL),
                   (\$15, \$16, 'NonMember WrongPhone', NULL, \$17),
                   (\$18, \$19, 'Invited Email', \$20, NULL),
                   (\$21, \$22, 'Invited Phone', NULL, \$23)
            ''',
            parameters: [
              ownerId,
              'auth-3vl-o-$ownerId',
              ownerEmail,
              adminId,
              'auth-3vl-a-$adminId',
              adminEmail,
              viewerId,
              'auth-3vl-v-$viewerId',
              viewerEmail,
              nonMemberEmailId,
              'auth-3vl-ne-$nonMemberEmailId',
              otherEmail,
              nonMemberNullEmailId,
              'auth-3vl-nn-$nonMemberNullEmailId',
              nonMemberPhoneId,
              'auth-3vl-np-$nonMemberPhoneId',
              wrongPhone,
              invitedEmailId,
              'auth-3vl-ie-$invitedEmailId',
              targetEmail,
              invitedPhoneId,
              'auth-3vl-ip-$invitedPhoneId',
              targetPhone,
            ],
          );
        });

        String tokenFor(String id, {String? email}) => app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: id, email: email, workspaces: const {}),
            )
            .accessToken;

        final ownerToken = tokenFor(ownerId, email: ownerEmail);
        final adminToken = tokenFor(adminId, email: adminEmail);
        final viewerToken = tokenFor(viewerId, email: viewerEmail);
        final invitedEmailToken = tokenFor(invitedEmailId, email: targetEmail);
        final invitedPhoneToken = tokenFor(invitedPhoneId);

        final wsRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': '3VL Guard Workspace'}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(wsRes.statusCode, equals(200));
        final wsId =
            (jsonDecode(await wsRes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        Future<String> createAndGetCode(String email, String role) async {
          final invRes = await app.handler(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
              body: jsonEncode({'email': email, 'role': role}),
              headers: {
                'authorization': 'Bearer $ownerToken',
                'content-type': 'application/json',
              },
            ),
          );
          expect(invRes.statusCode, equals(200));
          return (jsonDecode(await invRes.readAsString()) as Map<String, dynamic>)['invite_code']
              as String;
        }

        // Onboard admin (via owner promotion) and viewer
        final admCode = await createAndGetCode(adminEmail, 'editor');
        expect(
          (await app.handler(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/invitations/accept'),
              body: jsonEncode({'invite_code': admCode}),
              headers: {
                'authorization': 'Bearer $adminToken',
                'content-type': 'application/json',
              },
            ),
          )).statusCode,
          equals(200),
        );
        expect(
          (await app.handler(
            Request(
              'PUT',
              Uri.parse('http://localhost/api/v1/workspaces/$wsId/members/$adminId/role'),
              body: jsonEncode({'role': 'admin'}),
              headers: {
                'authorization': 'Bearer $ownerToken',
                'content-type': 'application/json',
              },
            ),
          )).statusCode,
          equals(200),
        );

        final vwrCode = await createAndGetCode(viewerEmail, 'viewer');
        expect(
          (await app.handler(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/invitations/accept'),
              body: jsonEncode({'invite_code': vwrCode}),
              headers: {
                'authorization': 'Bearer $viewerToken',
                'content-type': 'application/json',
              },
            ),
          )).statusCode,
          equals(200),
        );

        // 1. Assert authorization helpers return strict non-null BOOLEANs (never NULL)
        for (final uid in [nonMemberEmailId, nonMemberNullEmailId, viewerId]) {
          await appDbService.withUserContext(uid, (session) async {
            final res = await session.execute(
              '''
              SELECT
                public.user_is_workspace_admin(\$1) AS is_adm,
                public.user_is_workspace_admin(NULL::uuid) AS null_adm,
                public.user_has_workspace_access(\$1) AS has_acc,
                public.workspace_has_memberships(\$1) AS has_mem,
                public.workspace_has_memberships(NULL::uuid) AS null_mem,
                public.can_bootstrap_workspace_owner(\$1, \$2, 'owner'::public.workspace_role) AS can_boot,
                public.can_bootstrap_workspace_owner(NULL::uuid, NULL::uuid, NULL::public.workspace_role) AS null_boot
              ''',
              parameters: [wsId, uid],
            );
            expect(res.length, equals(1));
            final row = res.first;
            expect(row[0], isFalse);
            expect(row[1], isFalse);
            expect(row[2], equals(uid == viewerId));
            expect(row[3], isTrue);
            expect(row[4], isFalse);
            expect(row[5], isFalse);
            expect(row[6], isFalse);
          });
        }

        // Empty user context also produces non-null FALSE (never NULL)
        await appDbService.withUserContext('', (session) async {
          final res = await session.execute(
            '''
            SELECT
              public.user_is_workspace_admin(\$1),
              public.user_has_workspace_access(\$1),
              public.can_bootstrap_workspace_owner(\$1, \$2, 'owner'::public.workspace_role)
            ''',
            parameters: [wsId, ownerId],
          );
          expect(res.first[0], isFalse);
          expect(res.first[1], isFalse);
          expect(res.first[2], isFalse);
        });

        // Owner and admin produce explicit TRUE
        for (final admUid in [ownerId, adminId]) {
          await appDbService.withUserContext(admUid, (session) async {
            final res = await session.execute(
              'SELECT public.user_is_workspace_admin(\$1)',
              parameters: [wsId],
            );
            expect(res.first[0], isTrue);
          });
        }

        // 2. Non-member cannot bypass set_server_version() guard (caller_role IS NULL)
        late int versionBeforeNonMember;
        await adminDbService.pool!.withConnection((conn) async {
          final vRow = await conn.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
            parameters: [wsId],
          );
          versionBeforeNonMember = vRow.first[0] as int;
        });

        await expectLater(
          appDbService.withUserContext(nonMemberEmailId, (session) async {
            await session.execute(
              '''
              INSERT INTO persons (id, workspace_id, name, created_by)
              VALUES (\$1, \$2, 'NonMember Person', \$3)
              ''',
              parameters: [uuid.v4(), wsId, nonMemberEmailId],
            );
          }),
          throwsA(
            isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
          ),
        );

        await adminDbService.pool!.withConnection((conn) async {
          final vRow = await conn.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
            parameters: [wsId],
          );
          expect(vRow.first[0], equals(versionBeforeNonMember));
        });

        // 3. Admin creates email, phone, and revocable invitations; manages them
        final emailInvRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
            body: jsonEncode({'email': targetEmail, 'role': 'editor'}),
            headers: {
              'authorization': 'Bearer $adminToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(emailInvRes.statusCode, equals(200));
        final emailCode =
            (jsonDecode(await emailInvRes.readAsString()) as Map<String, dynamic>)['invite_code']
                as String;

        final phoneInvRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
            body: jsonEncode({'phone': targetPhone, 'role': 'viewer'}),
            headers: {
              'authorization': 'Bearer $adminToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(phoneInvRes.statusCode, equals(200));
        final phoneCode =
            (jsonDecode(await phoneInvRes.readAsString()) as Map<String, dynamic>)['invite_code']
                as String;

        final revocableRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
            body: jsonEncode({'email': 'revoke-me@udharbook.app', 'role': 'viewer'}),
            headers: {
              'authorization': 'Bearer $adminToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(revocableRes.statusCode, equals(200));
        final revocableId =
            (jsonDecode(await revocableRes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        // Admin can list invitations, look up via RPC, and revoke invitations
        final listInvRes = await app.handler(
          Request(
            'GET',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
            headers: {'authorization': 'Bearer $adminToken'},
          ),
        );
        expect(listInvRes.statusCode, equals(200));

        await appDbService.withUserContext(adminId, (session) async {
          final admLookup = await session.execute(
            'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1)',
            parameters: [emailCode],
          );
          expect(admLookup.length, equals(1));
        });

        final revokeRes = await app.handler(
          Request(
            'DELETE',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations/$revocableId'),
            headers: {'authorization': 'Bearer $adminToken'},
          ),
        );
        expect(revokeRes.statusCode, equals(200));

        // 4. Non-member lookups MUST fail closed in all cases:
        //    a) mismatched stored email (with or without p_verified_email)
        await appDbService.withUserContext(nonMemberEmailId, (session) async {
          expect(
            await session.execute(
              'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1)',
              parameters: [emailCode],
            ),
            isEmpty,
          );
          expect(
            await session.execute(
              'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1, \$2)',
              parameters: [emailCode, otherEmail],
            ),
            isEmpty,
          );
          expect(
            await session.execute(
              'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1, \$2)',
              parameters: [emailCode, targetEmail],
            ),
            isEmpty,
          );
        });

        //    b) no trusted email (users.email IS NULL)
        await appDbService.withUserContext(nonMemberNullEmailId, (session) async {
          expect(
            await session.execute(
              'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1)',
              parameters: [emailCode],
            ),
            isEmpty,
          );
          expect(
            await session.execute(
              'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1, \$2)',
              parameters: [emailCode, targetEmail],
            ),
            isEmpty,
          );
        });

        //    c) mismatched phone (with or without supplied email)
        await appDbService.withUserContext(nonMemberPhoneId, (session) async {
          expect(
            await session.execute(
              'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1)',
              parameters: [phoneCode],
            ),
            isEmpty,
          );
          expect(
            await session.execute(
              'SELECT out_invitation_id::text FROM public.lookup_workspace_invitation(\$1, \$2)',
              parameters: [phoneCode, targetEmail],
            ),
            isEmpty,
          );
        });

        // 5. Legitimate invited email & phone recipients CAN look up and accept
        await appDbService.withUserContext(invitedEmailId, (session) async {
          final rows = await session.execute(
            'SELECT out_workspace_id::text, out_role::text FROM public.lookup_workspace_invitation(\$1)',
            parameters: [emailCode],
          );
          expect(rows.length, equals(1));
          expect(rows.first[0], equals(wsId));
          expect(rows.first[1], equals('editor'));
        });

        final emailAccRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': emailCode}),
            headers: {
              'authorization': 'Bearer $invitedEmailToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(emailAccRes.statusCode, equals(200));

        await appDbService.withUserContext(invitedPhoneId, (session) async {
          final rows = await session.execute(
            'SELECT out_workspace_id::text, out_role::text FROM public.lookup_workspace_invitation(\$1)',
            parameters: [phoneCode],
          );
          expect(rows.length, equals(1));
          expect(rows.first[0], equals(wsId));
          expect(rows.first[1], equals('viewer'));
        });

        final phoneAccRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': phoneCode}),
            headers: {
              'authorization': 'Bearer $invitedPhoneToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(phoneAccRes.statusCode, equals(200));
      });

      test('enforces least-privilege viewer vs editor RLS across all 11 financial/child/audit tables and onboarding audit', () async {
        if (!isDbReachable) {
          reportBlocked('Viewer/Editor 11-table RLS & onboarding audit');
          return;
        }

        final ownerId = uuid.v4();
        final editorId = uuid.v4();
        final viewerId = uuid.v4();
        final ownerEmail = 'rbac-own-${ownerId.substring(0, 8)}@udharbook.app';
        final editorEmail = 'rbac-edt-${editorId.substring(0, 8)}@udharbook.app';
        final viewerEmail = 'rbac-vwr-${viewerId.substring(0, 8)}@udharbook.app';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES (\$1, \$2, 'RBAC Owner', \$3),
                   (\$4, \$5, 'RBAC Editor', \$6),
                   (\$7, \$8, 'RBAC Viewer', \$9)
            ''',
            parameters: [
              ownerId,
              'auth-rb-o-$ownerId',
              ownerEmail,
              editorId,
              'auth-rb-e-$editorId',
              editorEmail,
              viewerId,
              'auth-rb-v-$viewerId',
              viewerEmail,
            ],
          );
        });

        String tokenFor(String id, String email) => app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: id, email: email, workspaces: const {}),
            )
            .accessToken;

        final ownerToken = tokenFor(ownerId, ownerEmail);
        final editorToken = tokenFor(editorId, editorEmail);
        final viewerToken = tokenFor(viewerId, viewerEmail);

        final wsRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': '11-Table RBAC Workspace'}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(wsRes.statusCode, equals(200));
        final wsId =
            (jsonDecode(await wsRes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        Future<void> onboard(String email, String token, String role) async {
          final invRes = await app.handler(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
              body: jsonEncode({'email': email, 'role': role}),
              headers: {
                'authorization': 'Bearer $ownerToken',
                'content-type': 'application/json',
              },
            ),
          );
          expect(invRes.statusCode, equals(200));
          final code =
              (jsonDecode(await invRes.readAsString())
                  as Map<String, dynamic>)['invite_code'] as String;

          final accRes = await app.handler(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/invitations/accept'),
              body: jsonEncode({'invite_code': code}),
              headers: {
                'authorization': 'Bearer $token',
                'content-type': 'application/json',
              },
            ),
          );
          expect(accRes.statusCode, equals(200));
        }

        await onboard(editorEmail, editorToken, 'editor');
        await onboard(viewerEmail, viewerToken, 'viewer');

        // Viewer onboarding audit MUST have been recorded by record_invitation_acceptance_audit
        await adminDbService.pool!.withConnection((conn) async {
          final viewerAudit = await conn.execute(
            '''
            SELECT entity_type, action
            FROM audit_log
            WHERE workspace_id = \$1 AND actor_id = \$2
            ''',
            parameters: [wsId, viewerId],
          );
          expect(viewerAudit.length, equals(2));
          expect(
            viewerAudit.map((r) => '${r[0]}:${r[1]}').toSet(),
            equals({'workspace_invitation:UPDATE', 'workspace_membership:CREATE'}),
          );
        });

        // Editor seeds baseline rows across all 7 parent + 3 child tables + workspace audit_log under udharbook_app
        final person1Id = uuid.v4();
        final person2Id = uuid.v4();
        final txnId = uuid.v4();
        final expId = uuid.v4();
        final settleId = uuid.v4();
        final remId = uuid.v4();
        final billId = uuid.v4();
        final budgetId = uuid.v4();
        final partyId = uuid.v4();
        final participantId = uuid.v4();
        final billMemberId = uuid.v4();

        await appDbService.withUserContext(editorId, (session) async {
          await session.execute(
            "INSERT INTO persons (id, workspace_id, name, created_by) VALUES (\$1, \$2, 'Person A', \$3), (\$4, \$2, 'Person B', \$3)",
            parameters: [person1Id, wsId, editorId, person2Id],
          );
          await session.execute(
            "INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, date, created_by) VALUES (\$1, \$2, 'expense', 'Team Lunch', 5000, now(), \$3)",
            parameters: [txnId, wsId, editorId],
          );
          await session.execute(
            "INSERT INTO transaction_parties (id, transaction_id, person_id, role, amount_paisa) VALUES (\$1, \$2, \$3, 'payer', 5000)",
            parameters: [partyId, txnId, person1Id],
          );
          await session.execute(
            "INSERT INTO shared_expenses (id, workspace_id, description, total_paisa, split_method, date, created_by) VALUES (\$1, \$2, 'Utility Split', 4000, 'equal', now(), \$3)",
            parameters: [expId, wsId, editorId],
          );
          await session.execute(
            "INSERT INTO expense_participants (id, shared_expense_id, person_id, assigned_share_paisa, actual_contribution_paisa) VALUES (\$1, \$2, \$3, 2000, 4000)",
            parameters: [participantId, expId, person1Id],
          );
          await session.execute(
            "INSERT INTO settlements (id, workspace_id, from_person_id, to_person_id, amount_paisa, created_by) VALUES (\$1, \$2, \$3, \$4, 1500, \$5)",
            parameters: [settleId, wsId, person1Id, person2Id, editorId],
          );
          await session.execute(
            "INSERT INTO reminders (id, workspace_id, recipient_name, amount_paisa, reason, scheduled_date, interval_label, reference_id, created_by) VALUES (\$1, \$2, 'Person A', 1000, 'Rent', now(), '3d', 'ref-1', \$3)",
            parameters: [remId, wsId, editorId],
          );
          await session.execute(
            "INSERT INTO recurring_bills (id, workspace_id, title, category, total_paisa, due_day, next_due_date, created_by) VALUES (\$1, \$2, 'Office Fiber', 'internet', 6000, 10, CURRENT_DATE, \$3)",
            parameters: [billId, wsId, editorId],
          );
          await session.execute(
            "INSERT INTO recurring_bill_members (id, bill_id, person_id, share_paisa) VALUES (\$1, \$2, \$3, 3000)",
            parameters: [billMemberId, billId, person1Id],
          );
          await session.execute(
            "INSERT INTO category_budgets (id, workspace_id, category, month, year, limit_paisa, created_by) VALUES (\$1, \$2, 'food', 6, 2026, 50000, \$3)",
            parameters: [budgetId, wsId, editorId],
          );
          await session.execute(
            "INSERT INTO audit_log (entity_type, entity_id, workspace_id, action, actor_id, snapshot, server_version) VALUES ('person', \$1, \$2, 'CREATE', \$3, '{\"name\":\"Person A\"}', 1)",
            parameters: [person1Id, wsId, editorId],
          );
        });

        // Helper asserting 42501 (insufficient_privilege / RLS check violation)
        Future<void> expectViewerInsertDenied(
          String sql,
          List<Object?> params,
        ) async {
          await expectLater(
            appDbService.withUserContext(viewerId, (session) async {
              await session.execute(sql, parameters: params);
            }),
            throwsA(
              isA<ServerException>().having((e) => e.code, 'code', equals('42501')),
            ),
          );
        }

        // Viewer CAN SELECT all 10 synced/child tables, CANNOT SELECT workspace audit_log
        await appDbService.withUserContext(viewerId, (session) async {
          expect(await session.execute('SELECT id FROM persons WHERE workspace_id = \$1', parameters: [wsId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM ledger_transactions WHERE workspace_id = \$1', parameters: [wsId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM shared_expenses WHERE workspace_id = \$1', parameters: [wsId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM settlements WHERE workspace_id = \$1', parameters: [wsId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM reminders WHERE workspace_id = \$1', parameters: [wsId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM recurring_bills WHERE workspace_id = \$1', parameters: [wsId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM category_budgets WHERE workspace_id = \$1', parameters: [wsId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM transaction_parties WHERE id = \$1', parameters: [partyId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM expense_participants WHERE id = \$1', parameters: [participantId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM recurring_bill_members WHERE id = \$1', parameters: [billMemberId]), isNotEmpty);
          expect(await session.execute('SELECT id FROM audit_log WHERE workspace_id = \$1', parameters: [wsId]), isEmpty);

          // Viewer UPDATE & DELETE on all 10 tables produce 0 affected rows
          expect(await session.execute("UPDATE persons SET name = 'Tamper' WHERE id = \$1 RETURNING id::text", parameters: [person1Id]), isEmpty);
          expect(await session.execute('DELETE FROM persons WHERE id = \$1 RETURNING id::text', parameters: [person1Id]), isEmpty);
          expect(await session.execute("UPDATE ledger_transactions SET description = 'Tamper' WHERE id = \$1 RETURNING id::text", parameters: [txnId]), isEmpty);
          expect(await session.execute('DELETE FROM ledger_transactions WHERE id = \$1 RETURNING id::text', parameters: [txnId]), isEmpty);
          expect(await session.execute("UPDATE shared_expenses SET description = 'Tamper' WHERE id = \$1 RETURNING id::text", parameters: [expId]), isEmpty);
          expect(await session.execute('DELETE FROM shared_expenses WHERE id = \$1 RETURNING id::text', parameters: [expId]), isEmpty);
          expect(await session.execute('UPDATE settlements SET amount_paisa = 9999 WHERE id = \$1 RETURNING id::text', parameters: [settleId]), isEmpty);
          expect(await session.execute('DELETE FROM settlements WHERE id = \$1 RETURNING id::text', parameters: [settleId]), isEmpty);
          expect(await session.execute('UPDATE reminders SET amount_paisa = 9999 WHERE id = \$1 RETURNING id::text', parameters: [remId]), isEmpty);
          expect(await session.execute('DELETE FROM reminders WHERE id = \$1 RETURNING id::text', parameters: [remId]), isEmpty);
          expect(await session.execute("UPDATE recurring_bills SET title = 'Tamper' WHERE id = \$1 RETURNING id::text", parameters: [billId]), isEmpty);
          expect(await session.execute('DELETE FROM recurring_bills WHERE id = \$1 RETURNING id::text', parameters: [billId]), isEmpty);
          expect(await session.execute('UPDATE category_budgets SET limit_paisa = 1 WHERE id = \$1 RETURNING id::text', parameters: [budgetId]), isEmpty);
          expect(await session.execute('DELETE FROM category_budgets WHERE id = \$1 RETURNING id::text', parameters: [budgetId]), isEmpty);
          expect(await session.execute('UPDATE transaction_parties SET amount_paisa = 1 WHERE id = \$1 RETURNING id::text', parameters: [partyId]), isEmpty);
          expect(await session.execute('DELETE FROM transaction_parties WHERE id = \$1 RETURNING id::text', parameters: [partyId]), isEmpty);
          expect(await session.execute('UPDATE expense_participants SET assigned_share_paisa = 1 WHERE id = \$1 RETURNING id::text', parameters: [participantId]), isEmpty);
          expect(await session.execute('DELETE FROM expense_participants WHERE id = \$1 RETURNING id::text', parameters: [participantId]), isEmpty);
          expect(await session.execute('UPDATE recurring_bill_members SET share_paisa = 1 WHERE id = \$1 RETURNING id::text', parameters: [billMemberId]), isEmpty);
          expect(await session.execute('DELETE FROM recurring_bill_members WHERE id = \$1 RETURNING id::text', parameters: [billMemberId]), isEmpty);
        });

        // Viewer INSERT on all 10 tables + direct workspace audit_log + lock_workspace_sync_state MUST fail 42501
        await expectViewerInsertDenied("INSERT INTO persons (id, workspace_id, name, created_by) VALUES (\$1, \$2, 'V', \$3)", [uuid.v4(), wsId, viewerId]);
        await expectViewerInsertDenied("INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, date, created_by) VALUES (\$1, \$2, 'expense', 'V', 100, now(), \$3)", [uuid.v4(), wsId, viewerId]);
        await expectViewerInsertDenied("INSERT INTO shared_expenses (id, workspace_id, description, total_paisa, split_method, date, created_by) VALUES (\$1, \$2, 'V', 100, 'equal', now(), \$3)", [uuid.v4(), wsId, viewerId]);
        await expectViewerInsertDenied('INSERT INTO settlements (id, workspace_id, from_person_id, to_person_id, amount_paisa, created_by) VALUES (\$1, \$2, \$3, \$4, 100, \$5)', [uuid.v4(), wsId, person1Id, person2Id, viewerId]);
        await expectViewerInsertDenied("INSERT INTO reminders (id, workspace_id, recipient_name, amount_paisa, reason, scheduled_date, interval_label, reference_id, created_by) VALUES (\$1, \$2, 'V', 100, 'R', now(), '1d', 'r2', \$3)", [uuid.v4(), wsId, viewerId]);
        await expectViewerInsertDenied("INSERT INTO recurring_bills (id, workspace_id, title, category, total_paisa, due_day, next_due_date, created_by) VALUES (\$1, \$2, 'V', 'rent', 100, 1, CURRENT_DATE, \$3)", [uuid.v4(), wsId, viewerId]);
        await expectViewerInsertDenied("INSERT INTO category_budgets (id, workspace_id, category, month, year, limit_paisa, created_by) VALUES (\$1, \$2, 'misc', 7, 2026, 100, \$3)", [uuid.v4(), wsId, viewerId]);
        await expectViewerInsertDenied("INSERT INTO transaction_parties (id, transaction_id, person_id, role) VALUES (\$1, \$2, \$3, 'recipient')", [uuid.v4(), txnId, person2Id]);
        await expectViewerInsertDenied('INSERT INTO expense_participants (id, shared_expense_id, person_id, assigned_share_paisa) VALUES (\$1, \$2, \$3, 2000)', [uuid.v4(), expId, person2Id]);
        await expectViewerInsertDenied('INSERT INTO recurring_bill_members (id, bill_id, person_id, share_paisa) VALUES (\$1, \$2, \$3, 3000)', [uuid.v4(), billId, person2Id]);
        await expectViewerInsertDenied("INSERT INTO audit_log (entity_type, entity_id, workspace_id, action, actor_id, snapshot, server_version) VALUES ('person', \$1, \$2, 'CREATE', \$3, '{}', 1)", [person1Id, wsId, viewerId]);
        await expectViewerInsertDenied('SELECT public.lock_workspace_sync_state(\$1)', [wsId]);

        // Forged invitation audit calls fail closed
        await expectViewerInsertDenied(
          'SELECT public.record_invitation_acceptance_audit(\$1::uuid, \$2::uuid, \$3::public.workspace_role, NULL, NULL)',
          [uuid.v4(), wsId, 'viewer'],
        );

        // Editor retains update/delete/lock capability on seeded entities
        await appDbService.withUserContext(editorId, (session) async {
          final lockedVer = await session.execute('SELECT public.lock_workspace_sync_state(\$1)', parameters: [wsId]);
          expect(lockedVer.first[0] as int, greaterThan(0));
          final updated = await session.execute(
            "UPDATE persons SET name = 'Person A Updated' WHERE id = \$1 RETURNING name",
            parameters: [person1Id],
          );
          expect(updated.first[0], equals('Person A Updated'));
        });
      });

      test('isolates public.users and enforces full verified-email lifecycle across login and refresh under udharbook_app', () async {
        if (!isDbReachable) {
          reportBlocked('public.users isolation & verified email lifecycle');
          return;
        }

        final aliceId = uuid.v4();
        final coworkerId = uuid.v4();
        final outsiderId = uuid.v4();
        final aliceEmail = 'iso-alice-${aliceId.substring(0, 8)}@udharbook.app';
        final coworkerEmail = 'iso-cow-${coworkerId.substring(0, 8)}@udharbook.app';
        final outsiderEmail = 'iso-out-${outsiderId.substring(0, 8)}@udharbook.app';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email, phone)
            VALUES (\$1, \$2, 'Iso Alice', \$3, '+923001112233'),
                   (\$4, \$5, 'Iso Coworker', \$6, '+923004445566'),
                   (\$7, \$8, 'Iso Outsider', \$9, '+923007778899')
            ''',
            parameters: [
              aliceId,
              'auth-iso-a-$aliceId',
              aliceEmail,
              coworkerId,
              'auth-iso-c-$coworkerId',
              coworkerEmail,
              outsiderId,
              'auth-iso-o-$outsiderId',
              outsiderEmail,
            ],
          );
        });

        String tokenFor(String id, {String? email}) => app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: id, email: email, workspaces: const {}),
            )
            .accessToken;

        final aliceToken = tokenFor(aliceId, email: aliceEmail);
        final coworkerToken = tokenFor(coworkerId, email: coworkerEmail);

        final wsRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': 'Users Isolation WS'}),
            headers: {
              'authorization': 'Bearer $aliceToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(wsRes.statusCode, equals(200));
        final wsId =
            (jsonDecode(await wsRes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        final invRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
            body: jsonEncode({'email': coworkerEmail, 'role': 'viewer'}),
            headers: {
              'authorization': 'Bearer $aliceToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(invRes.statusCode, equals(200));
        final invCode =
            (jsonDecode(await invRes.readAsString())
                as Map<String, dynamic>)['invite_code'] as String;

        final accRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': invCode}),
            headers: {
              'authorization': 'Bearer $coworkerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(accRes.statusCode, equals(200));

        // 1. Coworker can list members and read own + coworker display profile, NOT outsider or auth_provider_id/phone
        final membersRes = await app.handler(
          Request(
            'GET',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/members'),
            headers: {'authorization': 'Bearer $coworkerToken'},
          ),
        );
        expect(membersRes.statusCode, equals(200));
        final memberIds = ((jsonDecode(await membersRes.readAsString())['members']) as List)
            .map((m) => (m as Map<String, dynamic>)['id'])
            .toSet();
        expect(memberIds, equals({aliceId, coworkerId}));

        await appDbService.withUserContext(coworkerId, (session) async {
          final visible = await session.execute(
            'SELECT id::text, email FROM users WHERE id IN (\$1, \$2, \$3) ORDER BY id',
            parameters: [aliceId, coworkerId, outsiderId],
          );
          expect(visible.map((r) => r[0]).toSet(), equals({aliceId, coworkerId}));
        });

        // Direct SQL reads of phone or auth_provider_id AND direct INSERT/UPDATE/DELETE on users fail 42501
        for (final sql in [
          'SELECT auth_provider_id FROM users WHERE id = \$1',
          'SELECT phone FROM users WHERE id = \$1',
        ]) {
          await expectLater(
            appDbService.withUserContext(coworkerId, (s) => s.execute(sql, parameters: [coworkerId])),
            throwsA(isA<ServerException>().having((e) => e.code, 'code', equals('42501'))),
          );
        }
        for (final sql in [
          "UPDATE users SET email = 'hacked@udharbook.app' WHERE id = \$1",
          'DELETE FROM users WHERE id = \$1',
        ]) {
          await expectLater(
            appDbService.withUserContext(coworkerId, (s) => s.execute(sql, parameters: [aliceId])),
            throwsA(isA<ServerException>().having((e) => e.code, 'code', equals('42501'))),
          );
        }

        // 2. Real RS256 Firebase verified-email lifecycle through AuthRoutes under udharbook_app pool
        const fbProject = 'udharbook-email-lifecycle';
        final lifecycleAppConfig = EnvConfig(
          host: config.host,
          port: config.port,
          dbHost: config.dbHost,
          dbPort: config.dbPort,
          dbName: config.dbName,
          dbUser: config.appDbUser,
          dbPassword: config.appDbPassword,
          dbSsl: config.dbSsl,
          jwtSecret: config.jwtSecret,
          refreshSecret: config.refreshSecret,
          firebaseProjectId: fbProject,
          enableMockAuth: false,
          environment: 'test',
          appDbUser: config.appDbUser,
          appDbPassword: config.appDbPassword,
        );
        final keyStore = InMemoryGoogleKeyStore({'key-life-id': _p04TestFirebaseCertPem});
        final lifecycleAuthRoutes = AuthRoutes(
          firebaseVerifier: FirebaseVerifier(lifecycleAppConfig, keyStore),
          jwtService: app.jwtService,
          dbService: app.dbService,
        );
        final privKey = RSAPrivateKey(_p04TestFirebasePrivPem);
        final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;

        String signToken({
          required String sub,
          String? email,
          bool? emailVerified,
          String? phone,
        }) {
          final claims = <String, dynamic>{
            'sub': sub,
            'user_id': sub,
            'name': 'Lifecycle User',
            'iat': nowSec - 5,
            'auth_time': nowSec - 5,
          };
          if (email != null) claims['email'] = email;
          if (emailVerified != null) claims['email_verified'] = emailVerified;
          if (phone != null) claims['phone_number'] = phone;

          return JWT(
            claims,
            issuer: 'https://securetoken.google.com/$fbProject',
            audience: Audience([fbProject]),
            header: {'kid': 'key-life-id', 'alg': 'RS256'},
          ).sign(
            privKey,
            algorithm: JWTAlgorithm.RS256,
            expiresIn: const Duration(minutes: 10),
          );
        }

        final lifeSub = 'fb-life-${uuid.v4().substring(0, 8)}';
        final initialEmail = 'life-1-${uuid.v4().substring(0, 6)}@udharbook.app';
        final changedEmail = 'life-2-${uuid.v4().substring(0, 6)}@udharbook.app';
        final recoveredEmail = 'life-3-${uuid.v4().substring(0, 6)}@udharbook.app';
        final lifePhone = '+92300${DateTime.now().microsecondsSinceEpoch.toString().substring(0, 7)}';

        Future<Map<String, dynamic>> loginWithToken(String fbToken) async {
          final res = await lifecycleAuthRoutes.router.call(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/auth/login'),
              body: jsonEncode({'idToken': fbToken}),
              headers: {'content-type': 'application/json'},
            ),
          );
          expect(res.statusCode, equals(200));
          return jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        }

        Future<Map<String, dynamic>> refreshWith(String refreshTok) async {
          final res = await lifecycleAuthRoutes.router.call(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/auth/refresh'),
              body: jsonEncode({'refresh_token': refreshTok}),
              headers: {'content-type': 'application/json'},
            ),
          );
          expect(res.statusCode, equals(200));
          return jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        }

        // a) Verified initial login
        final step1 = await loginWithToken(
          signToken(sub: lifeSub, email: initialEmail, emailVerified: true, phone: lifePhone),
        );
        final stableUserId = step1['user']['id'] as String;
        expect(step1['user']['email'], equals(initialEmail));

        // Add workspace membership so we verify membership/phone survival across email state transitions
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            "INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active) VALUES (\$1, \$2, 'editor'::workspace_role, TRUE)",
            parameters: [wsId, stableUserId],
          );
        });

        // Create an email invitation for initialEmail to test revocation when email becomes unverified
        final oldInvRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
            body: jsonEncode({'email': initialEmail, 'role': 'viewer'}),
            headers: {
              'authorization': 'Bearer $aliceToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(oldInvRes.statusCode, equals(200));
        final oldInvCode =
            (jsonDecode(await oldInvRes.readAsString())
                as Map<String, dynamic>)['invite_code'] as String;

        // b) Verified -> Different verified email updates cleanly
        final step2 = await loginWithToken(
          signToken(sub: lifeSub, email: changedEmail, emailVerified: true, phone: lifePhone),
        );
        expect(step2['user']['id'], equals(stableUserId));
        expect(step2['user']['email'], equals(changedEmail));

        // c) Verified -> Unverified MUST clear DB email (no stale COALESCE retention)
        final step3 = await loginWithToken(
          signToken(sub: lifeSub, email: initialEmail, emailVerified: false, phone: lifePhone),
        );
        expect(step3['user']['id'], equals(stableUserId));
        expect(step3['user']['email'], isNull);

        final refreshAfterUnverified = await refreshWith(step3['refresh_token'] as String);
        final refreshedClaims = app.jwtService.verifyAccessToken(
          refreshAfterUnverified['access_token'] as String,
        );
        expect(refreshedClaims.email, isNull);
        expect(refreshedClaims.workspaces[wsId], equals('editor'));

        // Old email invitation cannot be accepted with unverified / cleared email
        final staleInvAttempt = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': oldInvCode}),
            headers: {
              'authorization': 'Bearer ${refreshAfterUnverified['access_token']}',
              'content-type': 'application/json',
            },
          ),
        );
        expect(staleInvAttempt.statusCode, equals(403));

        // d) Re-verify recoveredEmail, then switch to phone-only login (missing email claim)
        await loginWithToken(
          signToken(sub: lifeSub, email: recoveredEmail, emailVerified: true, phone: lifePhone),
        );
        final phoneOnlyStep = await loginWithToken(
          signToken(sub: lifeSub, phone: lifePhone),
        );
        expect(phoneOnlyStep['user']['id'], equals(stableUserId));
        expect(phoneOnlyStep['user']['email'], isNull);

        await adminDbService.pool!.withConnection((conn) async {
          final row = await conn.execute(
            'SELECT email, phone FROM users WHERE id = \$1',
            parameters: [stableUserId],
          );
          expect(row.first[0], isNull);
          expect(row.first[1], equals(lifePhone));
        });

        // e) Account recovery: phone-only -> newly verified email preserves same user & memberships
        final recoveryStep = await loginWithToken(
          signToken(sub: lifeSub, email: recoveredEmail, emailVerified: true, phone: lifePhone),
        );
        expect(recoveryStep['user']['id'], equals(stableUserId));
        expect(recoveryStep['user']['email'], equals(recoveredEmail));
        expect(recoveryStep['user']['workspaces'][wsId], equals('editor'));
      });

      test('preserves owner/admin/editor privileges across live PostgreSQL invitation acceptance', () async {
        if (!isDbReachable) {
          reportBlocked('PostgreSQL invitation privilege preservation');
          return;
        }

        final ownerId = uuid.v4();
        final adminId = uuid.v4();
        final editorId = uuid.v4();
        final viewerId = uuid.v4();
        final removedAdminId = uuid.v4();

        final ownerEmail = 'priv-own-${ownerId.substring(0, 8)}@udharbook.app';
        final adminEmail = 'priv-adm-${adminId.substring(0, 8)}@udharbook.app';
        final editorEmail = 'priv-edt-${editorId.substring(0, 8)}@udharbook.app';
        final viewerEmail = 'priv-vwr-${viewerId.substring(0, 8)}@udharbook.app';
        final removedAdminEmail = 'priv-rem-${removedAdminId.substring(0, 8)}@udharbook.app';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, display_name, email)
            VALUES (\$1, \$2, 'Priv Owner', \$3),
                   (\$4, \$5, 'Priv Admin', \$6),
                   (\$7, \$8, 'Priv Editor', \$9),
                   (\$10, \$11, 'Priv Viewer', \$12),
                   (\$13, \$14, 'Removed Admin', \$15)
            ''',
            parameters: [
              ownerId,
              'auth-pr-o-$ownerId',
              ownerEmail,
              adminId,
              'auth-pr-a-$adminId',
              adminEmail,
              editorId,
              'auth-pr-e-$editorId',
              editorEmail,
              viewerId,
              'auth-pr-v-$viewerId',
              viewerEmail,
              removedAdminId,
              'auth-pr-r-$removedAdminId',
              removedAdminEmail,
            ],
          );
        });

        String tokenFor(String id, String email) => app.jwtService
            .generateTokenPair(
              JwtUserClaims(userId: id, email: email, workspaces: const {}),
            )
            .accessToken;

        final ownerToken = tokenFor(ownerId, ownerEmail);
        final adminToken = tokenFor(adminId, adminEmail);
        final editorToken = tokenFor(editorId, editorEmail);
        final viewerToken = tokenFor(viewerId, viewerEmail);
        final removedAdminToken = tokenFor(removedAdminId, removedAdminEmail);

        final wsRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            body: jsonEncode({'name': 'Privilege Preservation WS'}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(wsRes.statusCode, equals(200));
        final wsId =
            (jsonDecode(await wsRes.readAsString()) as Map<String, dynamic>)['id']
                as String;

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active)
            VALUES (\$1, \$2, 'admin'::workspace_role, TRUE),
                   (\$1, \$3, 'editor'::workspace_role, TRUE),
                   (\$1, \$4, 'viewer'::workspace_role, TRUE),
                   (\$1, \$5, 'admin'::workspace_role, FALSE)
            ''',
            parameters: [wsId, adminId, editorId, viewerId, removedAdminId],
          );
        });

        Future<String> invite(String email, String role) async {
          final r = await app.handler(
            Request(
              'POST',
              Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
              body: jsonEncode({'email': email, 'role': role}),
              headers: {
                'authorization': 'Bearer $ownerToken',
                'content-type': 'application/json',
              },
            ),
          );
          expect(r.statusCode, equals(200));
          return (jsonDecode(await r.readAsString())
              as Map<String, dynamic>)['invite_code'] as String;
        }

        // 1. Owner cannot accept viewer invite -> 409 and invitation stays open
        final ownerCode = await invite(ownerEmail, 'viewer');
        final ownerAcc = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': ownerCode}),
            headers: {
              'authorization': 'Bearer $ownerToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(ownerAcc.statusCode, equals(409));

        // 2. Active admin cannot be downgraded -> 409 and invitation stays open
        final adminCode = await invite(adminEmail, 'editor');
        final adminAcc = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': adminCode}),
            headers: {
              'authorization': 'Bearer $adminToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(adminAcc.statusCode, equals(409));

        // 3. Active editor accepting viewer invite retains editor (non-downgrading)
        final editorCode = await invite(editorEmail, 'viewer');
        final editorAcc = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': editorCode}),
            headers: {
              'authorization': 'Bearer $editorToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(editorAcc.statusCode, equals(200));
        expect(jsonDecode(await editorAcc.readAsString())['role'], equals('editor'));

        // 4. Active viewer accepting editor invite upgrades concurrently without duplicate or downgrade
        final viewerCode = await invite(viewerEmail, 'editor');
        final viewerRace = await Future.wait([
          Future<Response>.value(
            app.handler(
              Request(
                'POST',
                Uri.parse('http://localhost/api/v1/invitations/accept'),
                body: jsonEncode({'invite_code': viewerCode}),
                headers: {
                  'authorization': 'Bearer $viewerToken',
                  'content-type': 'application/json',
                },
              ),
            ),
          ),
          Future<Response>.value(
            app.handler(
              Request(
                'POST',
                Uri.parse('http://localhost/api/v1/invitations/accept'),
                body: jsonEncode({'invite_code': viewerCode}),
                headers: {
                  'authorization': 'Bearer $viewerToken',
                  'content-type': 'application/json',
                },
              ),
            ),
          ),
        ]);
        expect(viewerRace.map((r) => r.statusCode).toSet(), equals({200, 409}));

        // 5. Previously removed admin accepting viewer invite reactivates as viewer (not admin)
        final remCode = await invite(removedAdminEmail, 'viewer');
        final remAcc = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            body: jsonEncode({'invite_code': remCode}),
            headers: {
              'authorization': 'Bearer $removedAdminToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(remAcc.statusCode, equals(200));
        expect(jsonDecode(await remAcc.readAsString())['role'], equals('viewer'));

        await adminDbService.pool!.withConnection((conn) async {
          final rows = await conn.execute(
            'SELECT user_id::text, role::text, is_active FROM workspace_memberships WHERE workspace_id = \$1',
            parameters: [wsId],
          );
          final roles = {for (final r in rows) r[0] as String: '${r[1]}:${r[2]}'};
          expect(roles[ownerId], equals('owner:true'));
          expect(roles[adminId], equals('admin:true'));
          expect(roles[editorId], equals('editor:true'));
          expect(roles[viewerId], equals('editor:true'));
          expect(roles[removedAdminId], equals('viewer:true'));

          final unaccepted = await conn.execute(
            'SELECT invite_code, accepted_at FROM workspace_invitations WHERE invite_code IN (\$1, \$2)',
            parameters: [ownerCode, adminCode],
          );
          expect(unaccepted.length, equals(2));
          for (final row in unaccepted) {
            expect(row[1], isNull);
          }
        });
      });

      test('supports managed PostgreSQL with NOSUPERUSER NOBYPASSRLS migration/function owner and protected workspace_sync_state', () async {
        if (!isDbReachable) {
          reportBlocked('Managed PG NOSUPERUSER NOBYPASSRLS portability');
          return;
        }

        // 1. Live public-schema protection checks for udharbook_app on workspace_sync_state & internal triggers
        await expectLater(
          appDbService.withUserContext(user1, (s) => s.execute('SELECT * FROM public.workspace_sync_state LIMIT 1')),
          throwsA(isA<ServerException>().having((e) => e.code, 'code', equals('42501'))),
        );
        await expectLater(
          appDbService.withUserContext(user1, (s) => s.execute('SELECT public.init_workspace_sync_state()')),
          throwsA(isA<ServerException>().having((e) => e.code, 'code', equals('42501'))),
        );

        // 2. End-to-end portability test in a fresh DB owned & migrated by a NOSUPERUSER NOBYPASSRLS role
        final suffix = DateTime.now().millisecondsSinceEpoch;
        final managedDbName = 'udharbook_mgr_$suffix';
        final mgrOwnerRole = 'udharbook_mgr_owner_$suffix';
        const mgrOwnerPass = 'mgr_owner_pass_2026!';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            "CREATE ROLE \"$mgrOwnerRole\" WITH LOGIN PASSWORD '$mgrOwnerPass' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS",
          );
          await conn.execute('CREATE DATABASE "$managedDbName" OWNER "$mgrOwnerRole"');
        });

        final adminOnManaged = DbService(
          EnvConfig(
            host: config.host,
            port: config.port,
            dbHost: config.dbHost,
            dbPort: config.dbPort,
            dbName: managedDbName,
            dbUser: config.dbUser,
            dbPassword: config.dbPassword,
            dbSsl: config.dbSsl,
            jwtSecret: config.jwtSecret,
            refreshSecret: config.refreshSecret,
            firebaseProjectId: config.firebaseProjectId,
            enableMockAuth: config.enableMockAuth,
            environment: config.environment,
          ),
        );

        final ownerDb = DbService(
          EnvConfig(
            host: config.host,
            port: config.port,
            dbHost: config.dbHost,
            dbPort: config.dbPort,
            dbName: managedDbName,
            dbUser: mgrOwnerRole,
            dbPassword: mgrOwnerPass,
            dbSsl: config.dbSsl,
            jwtSecret: config.jwtSecret,
            refreshSecret: config.refreshSecret,
            firebaseProjectId: config.firebaseProjectId,
            enableMockAuth: config.enableMockAuth,
            environment: config.environment,
          ),
        );

        final appOnManaged = DbService(
          EnvConfig(
            host: config.host,
            port: config.port,
            dbHost: config.dbHost,
            dbPort: config.dbPort,
            dbName: managedDbName,
            dbUser: config.appDbUser,
            dbPassword: config.appDbPassword,
            dbSsl: config.dbSsl,
            jwtSecret: config.jwtSecret,
            refreshSecret: config.refreshSecret,
            firebaseProjectId: config.firebaseProjectId,
            enableMockAuth: config.enableMockAuth,
            environment: config.environment,
            appDbUser: config.appDbUser,
            appDbPassword: config.appDbPassword,
          ),
        );

        try {
          expect(await adminOnManaged.initialize(), isTrue);
          await adminOnManaged.pool!.withConnection((conn) async {
            await conn.execute('CREATE EXTENSION IF NOT EXISTS "pgcrypto"');
            await conn.execute('CREATE EXTENSION IF NOT EXISTS "uuid-ossp"');
            await conn.execute('GRANT ALL ON SCHEMA public TO "$mgrOwnerRole"');
            await conn.execute('GRANT CONNECT ON DATABASE "$managedDbName" TO "${config.appDbUser}"');
          });
          await adminOnManaged.close();

          expect(await ownerDb.initialize(), isTrue);
          await ownerDb.pool!.withConnection((conn) async {
            final roleFlags = await conn.execute(
              'SELECT rolsuper, rolbypassrls FROM pg_roles WHERE rolname = current_user',
            );
            expect(roleFlags.first[0], isFalse);
            expect(roleFlags.first[1], isFalse);

            final applied = await MigrationRunner().runPending(conn);
            expect(applied.length, equals(15));
          });

          expect(await appOnManaged.initialize(), isTrue);

          // Migration 014: udharbook_app can SELECT schema_migrations (for /api/v1/version)
          // and CANNOT INSERT, UPDATE, DELETE, or TRUNCATE it.
          final migRows = await appOnManaged.pool!.execute(
            'SELECT version FROM public.schema_migrations ORDER BY version ASC',
          );
          expect(migRows.length, equals(15));
          for (final forbiddenSql in [
            "INSERT INTO public.schema_migrations (version, name) VALUES (999, 'evil.sql')",
            "UPDATE public.schema_migrations SET name = 'evil.sql' WHERE version = 1",
            'DELETE FROM public.schema_migrations WHERE version = 1',
            'TRUNCATE TABLE public.schema_migrations',
          ]) {
            await expectLater(
              () => appOnManaged.pool!.execute(forbiddenSql),
              throwsA(isA<ServerException>()),
              reason: 'udharbook_app must be blocked from: $forbiddenSql',
            );
          }

          // Migration 015: ALL 18 public tables must deny TRUNCATE, REFERENCES,
          // and TRIGGER to udharbook_app; audit_log remains SELECT+INSERT only;
          // and newly created tables must NOT auto-grant excessive privileges.
          final allTablePrivRows = await ownerDb.pool!.execute('''
            SELECT c.relname,
                   pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRUNCATE') AS can_trunc,
                   pg_catalog.has_table_privilege('udharbook_app', c.oid, 'REFERENCES') AS can_ref,
                   pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRIGGER') AS can_trig
            FROM pg_catalog.pg_class c
            JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public'
              AND c.relkind IN ('r', 'p')
            ORDER BY c.relname
          ''');
          expect(allTablePrivRows.length, equals(18));
          for (final row in allTablePrivRows) {
            final tbl = row[0].toString();
            expect(row[1], isFalse, reason: '$tbl must deny TRUNCATE to udharbook_app');
            expect(row[2], isFalse, reason: '$tbl must deny REFERENCES to udharbook_app');
            expect(row[3], isFalse, reason: '$tbl must deny TRIGGER to udharbook_app');
          }

          final auditPrivs = (await ownerDb.pool!.execute('''
            SELECT
              has_table_privilege('udharbook_app', 'public.audit_log', 'SELECT'),
              has_table_privilege('udharbook_app', 'public.audit_log', 'INSERT'),
              has_table_privilege('udharbook_app', 'public.audit_log', 'UPDATE'),
              has_table_privilege('udharbook_app', 'public.audit_log', 'DELETE')
          ''')).first;
          expect(auditPrivs[0], isTrue);
          expect(auditPrivs[1], isTrue);
          expect(auditPrivs[2], isFalse);
          expect(auditPrivs[3], isFalse);

          await ownerDb.pool!.withConnection((conn) async {
            await conn.execute('CREATE TABLE public._tmp_m015_acl_probe (id INT)');
            try {
              final probe = (await conn.execute('''
                SELECT
                  has_table_privilege('udharbook_app', 'public._tmp_m015_acl_probe', 'SELECT'),
                  has_table_privilege('udharbook_app', 'public._tmp_m015_acl_probe', 'INSERT'),
                  has_table_privilege('udharbook_app', 'public._tmp_m015_acl_probe', 'TRUNCATE'),
                  has_table_privilege('udharbook_app', 'public._tmp_m015_acl_probe', 'REFERENCES'),
                  has_table_privilege('udharbook_app', 'public._tmp_m015_acl_probe', 'TRIGGER')
              ''')).first;
              expect(probe.every((v) => v == false), isTrue,
                  reason: 'Future tables must not inherit excessive default grants for udharbook_app');
            } finally {
              await conn.execute('DROP TABLE IF EXISTS public._tmp_m015_acl_probe');
            }
          });

          // Exercise full app workflow as udharbook_app backed by NOSUPERUSER NOBYPASSRLS function owner
          final mgrOwnerUserId = (await appOnManaged.pool!.execute(
            "SELECT public.upsert_authenticated_user('mgr-owner', 'Mgr Owner', 'mgrowner@udharbook.app', TRUE, '+923009990001', NULL)::text",
          ))
              .first[0]
              .toString();
          final mgrEditorUserId = (await appOnManaged.pool!.execute(
            "SELECT public.upsert_authenticated_user('mgr-editor', 'Mgr Editor', 'mgreditor@udharbook.app', TRUE, '+923009990002', NULL)::text",
          ))
              .first[0]
              .toString();
          final mgrViewerUserId = (await appOnManaged.pool!.execute(
            "SELECT public.upsert_authenticated_user('mgr-viewer', 'Mgr Viewer', 'mgrviewer@udharbook.app', TRUE, '+923009990003', NULL)::text",
          ))
              .first[0]
              .toString();

          final mgrWsId = uuid.v4();
          await appOnManaged.withUserContext(mgrOwnerUserId, (session) async {
            await session.execute(
              "INSERT INTO workspaces (id, name, type, owner_id) VALUES (\$1, 'Managed PG WS', 'business', \$2)",
              parameters: [mgrWsId, mgrOwnerUserId],
            );
            await session.execute(
              "INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active) VALUES (\$1, \$2, 'owner'::workspace_role, TRUE)",
              parameters: [mgrWsId, mgrOwnerUserId],
            );
            await session.execute(
              "INSERT INTO workspace_invitations (workspace_id, invited_email, invite_code, role, invited_by, expires_at) VALUES (\$1, 'mgreditor@udharbook.app', 'mgr-edt-code', 'editor'::workspace_role, \$2, now() + interval '1 day'), (\$1, 'mgrviewer@udharbook.app', 'mgr-vwr-code', 'viewer'::workspace_role, \$2, now() + interval '1 day')",
              parameters: [mgrWsId, mgrOwnerUserId],
            );
          });

          // Accept both editor & viewer invitations + onboarding audit under NOSUPERUSER NOBYPASSRLS owner
          await appOnManaged.withUserContext(mgrEditorUserId, (session) async {
            final acc = await session.execute(
              "SELECT out_invitation_id::text, out_workspace_id::text, out_role::text FROM public.accept_workspace_invitation('mgr-edt-code', 'mgreditor@udharbook.app')",
            );
            await session.execute(
              'SELECT public.record_invitation_acceptance_audit(\$1::uuid, \$2::uuid, \$3::public.workspace_role, NULL, NULL)',
              parameters: [acc.first[0], acc.first[1], acc.first[2]],
            );
          });

          await appOnManaged.withUserContext(mgrViewerUserId, (session) async {
            final acc = await session.execute(
              "SELECT out_invitation_id::text, out_workspace_id::text, out_role::text FROM public.accept_workspace_invitation('mgr-vwr-code', 'mgrviewer@udharbook.app')",
            );
            await session.execute(
              'SELECT public.record_invitation_acceptance_audit(\$1::uuid, \$2::uuid, \$3::public.workspace_role, NULL, NULL)',
              parameters: [acc.first[0], acc.first[1], acc.first[2]],
            );
          });

          // Editor synced write increments workspace_sync_state cleanly without hitting FORCE RLS on workspaces
          final personId = uuid.v4();
          await appOnManaged.withUserContext(mgrEditorUserId, (session) async {
            final lockedVer = await session.execute(
              'SELECT public.lock_workspace_sync_state(\$1)',
              parameters: [mgrWsId],
            );
            expect(lockedVer.first[0], equals(0));

            final ins = await session.execute(
              "INSERT INTO persons (id, workspace_id, name, created_by) VALUES (\$1, \$2, 'Managed PG Person', \$3) RETURNING server_version",
              parameters: [personId, mgrWsId, mgrEditorUserId],
            );
            expect(ins.first[0], equals(1));
          });

          // Viewer still cannot insert into persons in the managed-PG DB
          await expectLater(
            appOnManaged.withUserContext(mgrViewerUserId, (session) async {
              await session.execute(
                "INSERT INTO persons (id, workspace_id, name, created_by) VALUES (\$1, \$2, 'Viewer Fail', \$3)",
                parameters: [uuid.v4(), mgrWsId, mgrViewerUserId],
              );
            }),
            throwsA(isA<ServerException>().having((e) => e.code, 'code', equals('42501'))),
          );

          // Owner reads sync state version = 1 via ownerDb
          await ownerDb.pool!.withConnection((conn) async {
            final verRow = await conn.execute(
              'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
              parameters: [mgrWsId],
            );
            expect(verRow.first[0], equals(1));
          });
        } finally {
          await appOnManaged.close();
          await ownerDb.close();
          await adminOnManaged.close();
          await adminDbService.pool!.withConnection((conn) async {
            await conn.execute(
              'SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = \$1 AND pid <> pg_backend_pid()',
              parameters: [managedDbName],
            );
            await conn.execute('DROP DATABASE IF EXISTS "$managedDbName"');
            await conn.execute('DROP ROLE IF EXISTS "$mgrOwnerRole"');
          });
        }
      });

      test('Task 4 live PG: deactivated user is rejected on checkUserActive, resolveRole, refresh (revocation persisted), and login', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final targetUserId = uuid.v4();
        final wsId = uuid.v4();
        final firebaseUid = 'fb-deact-${uuid.v4().substring(0, 8)}';
        final email = 'deact-${uuid.v4().substring(0, 8)}@udharbook.app';

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, email, display_name, is_active)
            VALUES (\$1::uuid, \$2, \$3, 'Deact Live User', TRUE)
            ''',
            parameters: [targetUserId, firebaseUid, email],
          );
          await conn.execute(
            '''
            INSERT INTO workspaces (id, name, type, owner_id)
            VALUES (\$1::uuid, 'Deact Live WS', 'household', \$2::uuid)
            ''',
            parameters: [wsId, targetUserId],
          );
          await conn.execute(
            '''
            INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active)
            VALUES (\$1::uuid, \$2::uuid, 'owner', TRUE)
            ''',
            parameters: [wsId, targetUserId],
          );
        });

        final guard = RbacGuard(dbService: appDbService);
        final jwt = JwtService(config);
        final claims = JwtUserClaims(
          userId: targetUserId,
          email: email,
          workspaces: {wsId: 'owner'},
          deviceId: 'dev-live-1',
        );
        final tokenPair = jwt.generateTokenPair(claims);
        final authRoutes = AuthRoutes(
          firebaseVerifier: FirebaseVerifier(config),
          jwtService: jwt,
          dbService: appDbService,
          auditService: AuditService(dbService: appDbService),
        );
        await authRoutes.recordRefreshToken(
          userId: targetUserId,
          refreshToken: tokenPair.refreshToken,
          deviceId: 'dev-live-1',
        );

        // Active user passes checks before deactivation.
        expect(await appDbService.checkUserActive(targetUserId), equals(UserActiveStatus.active));
        expect(await guard.resolveRole(claims, wsId), equals(WorkspaceRole.owner));

        // Deactivate user in PostgreSQL.
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            'UPDATE users SET is_active = FALSE WHERE id = \$1::uuid',
            parameters: [targetUserId],
          );
        });

        // Existing JWT fails checkUserActive & resolveRole immediately.
        expect(await appDbService.checkUserActive(targetUserId), equals(UserActiveStatus.inactive));
        expect(await guard.resolveRole(claims, wsId), isNull);

        // Refresh returns 403 AND persists is_revoked = TRUE in PostgreSQL!
        final refreshRes = await authRoutes.router.call(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/auth/refresh'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'refreshToken': tokenPair.refreshToken,
              'deviceId': 'dev-live-1',
            }),
          ),
        );
        expect(refreshRes.statusCode, equals(403));

        final revokedRows = await adminDbService.pool!.withConnection(
          (conn) => conn.execute(
            'SELECT is_revoked FROM refresh_tokens WHERE user_id = \$1::uuid',
            parameters: [targetUserId],
          ),
        );
        expect(revokedRows, isNotEmpty);
        expect(revokedRows.every((r) => r[0] == true), isTrue);

        // Clean up test user/workspace.
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('DELETE FROM refresh_tokens WHERE user_id = \$1::uuid', parameters: [targetUserId]);
          await conn.execute('DELETE FROM workspaces WHERE id = \$1::uuid', parameters: [wsId]);
          await conn.execute('DELETE FROM users WHERE id = \$1::uuid', parameters: [targetUserId]);
        });
      });

      test('Task 1 live PG: distinguishes active, revoked, non-member, deactivated, NULL is_active, viewer push denial, and DB unavailable on sync pull/push under udharbook_app', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final ownerId = uuid.v4();
        final targetUserId = uuid.v4();
        final strangerId = uuid.v4();
        final wsId = uuid.v4();

        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute(
            '''
            INSERT INTO users (id, auth_provider_id, email, display_name, is_active)
            VALUES
              (\$1::uuid, \$4, \$5, 'RevClass Owner', TRUE),
              (\$2::uuid, \$6, \$7, 'RevClass Target', TRUE),
              (\$3::uuid, \$8, \$9, 'RevClass Stranger', TRUE)
            ''',
            parameters: [
              ownerId,
              targetUserId,
              strangerId,
              'fb-rc-o-${uuid.v4().substring(0, 8)}',
              'rc-o-${uuid.v4().substring(0, 8)}@udharbook.app',
              'fb-rc-t-${uuid.v4().substring(0, 8)}',
              'rc-t-${uuid.v4().substring(0, 8)}@udharbook.app',
              'fb-rc-s-${uuid.v4().substring(0, 8)}',
              'rc-s-${uuid.v4().substring(0, 8)}@udharbook.app',
            ],
          );
          await conn.execute(
            '''
            INSERT INTO workspaces (id, name, type, owner_id)
            VALUES (\$1::uuid, 'RevClass Live WS', 'household', \$2::uuid)
            ''',
            parameters: [wsId, ownerId],
          );
          await conn.execute(
            '''
            INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active)
            VALUES
              (\$1::uuid, \$2::uuid, 'owner', TRUE),
              (\$1::uuid, \$3::uuid, 'editor', TRUE)
            ''',
            parameters: [wsId, ownerId, targetUserId],
          );
        });

        try {
          final guard = RbacGuard(dbService: appDbService);
          final syncService = SyncService(appDbService);
          final syncRoutes = SyncRoutes(
            syncService: syncService,
            rbacGuard: guard,
            webSocketHandler: SyncWebSocketHandler(syncService),
          );

          Future<Map<String, dynamic>> callPull(JwtUserClaims claims) async {
            final res = await syncRoutes.router.call(
              Request(
                'GET',
                Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
                context: {'auth': claims},
              ),
            );
            final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
            return {'status': res.statusCode, 'body': body};
          }

          Future<Map<String, dynamic>> callPush(JwtUserClaims claims) async {
            final res = await syncRoutes.router.call(
              Request(
                'POST',
                Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
                headers: {'content-type': 'application/json'},
                body: jsonEncode({'changes': <Map<String, dynamic>>[]}),
                context: {'auth': claims},
              ),
            );
            final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
            return {'status': res.statusCode, 'body': body};
          }

          final targetClaims = JwtUserClaims(
            userId: targetUserId,
            workspaces: {wsId: 'editor'},
            deviceId: 'dev-rc-1',
          );
          final strangerClaims = JwtUserClaims(
            userId: strangerId,
            workspaces: {wsId: 'editor'}, // stale/untrusted claim
            deviceId: 'dev-rc-2',
          );

          // 1. Active user + active editor membership -> authorized
          final activeRole = await guard.resolveRoleDetailed(targetClaims, wsId);
          expect(activeRole.status, equals(RoleResolutionStatus.authorized));
          expect(activeRole.role, equals(WorkspaceRole.editor));
          expect((await callPull(targetClaims))['status'], equals(200));
          expect((await callPush(targetClaims))['status'], equals(200));

          // 6. Ordinary action-level denial (viewer pushing) -> 403 FORBIDDEN
          await adminDbService.pool!.withConnection((conn) async {
            await conn.execute(
              "UPDATE workspace_memberships SET role = 'viewer' WHERE workspace_id = \$1::uuid AND user_id = \$2::uuid",
              parameters: [wsId, targetUserId],
            );
          });
          expect((await callPull(targetClaims))['status'], equals(200));
          final viewerPush = await callPush(targetClaims);
          expect(viewerPush['status'], equals(403));
          expect(((viewerPush['body'] as Map)['error'] as Map)['code'], equals('FORBIDDEN'));

          // 2. Active user + explicitly revoked membership -> 403 WORKSPACE_MEMBERSHIP_REVOKED
          await adminDbService.pool!.withConnection((conn) async {
            await conn.execute(
              'UPDATE workspace_memberships SET is_active = FALSE WHERE workspace_id = \$1::uuid AND user_id = \$2::uuid',
              parameters: [wsId, targetUserId],
            );
          });
          final revokedRole = await guard.resolveRoleDetailed(targetClaims, wsId);
          expect(revokedRole.status, equals(RoleResolutionStatus.revoked));
          final revokedPull = await callPull(targetClaims);
          expect(revokedPull['status'], equals(403));
          expect(((revokedPull['body'] as Map)['error'] as Map)['code'], equals('WORKSPACE_MEMBERSHIP_REVOKED'));
          final revokedPush = await callPush(targetClaims);
          expect(revokedPush['status'], equals(403));
          expect(((revokedPush['body'] as Map)['error'] as Map)['code'], equals('WORKSPACE_MEMBERSHIP_REVOKED'));

          // 3. Active user without membership row -> 403 FORBIDDEN (NOT WORKSPACE_MEMBERSHIP_REVOKED)
          final nonMemberRole = await guard.resolveRoleDetailed(strangerClaims, wsId);
          expect(nonMemberRole.status, equals(RoleResolutionStatus.notMember));
          final nonMemberPull = await callPull(strangerClaims);
          expect(nonMemberPull['status'], equals(403));
          expect(((nonMemberPull['body'] as Map)['error'] as Map)['code'], equals('FORBIDDEN'));
          final nonMemberPush = await callPush(strangerClaims);
          expect(nonMemberPush['status'], equals(403));
          expect(((nonMemberPush['body'] as Map)['error'] as Map)['code'], equals('FORBIDDEN'));

          // 4. Deactivated user with previously active membership -> 403 FORBIDDEN (NOT WORKSPACE_MEMBERSHIP_REVOKED)
          await adminDbService.pool!.withConnection((conn) async {
            await conn.execute(
              "UPDATE workspace_memberships SET is_active = TRUE, role = 'editor' WHERE workspace_id = \$1::uuid AND user_id = \$2::uuid",
              parameters: [wsId, targetUserId],
            );
            await conn.execute(
              'UPDATE users SET is_active = FALSE WHERE id = \$1::uuid',
              parameters: [targetUserId],
            );
          });
          final deactRole = await guard.resolveRoleDetailed(targetClaims, wsId);
          expect(deactRole.status, equals(RoleResolutionStatus.userDeactivated));
          final deactPull = await callPull(targetClaims);
          expect(deactPull['status'], equals(403));
          expect(((deactPull['body'] as Map)['error'] as Map)['code'], equals('FORBIDDEN'));
          final deactPush = await callPush(targetClaims);
          expect(deactPush['status'], equals(403));
          expect(((deactPush['body'] as Map)['error'] as Map)['code'], equals('FORBIDDEN'));

          // 5. User with NULL is_active -> 403 FORBIDDEN (NOT WORKSPACE_MEMBERSHIP_REVOKED)
          await adminDbService.pool!.withConnection((conn) async {
            await conn.execute(
              'UPDATE users SET is_active = NULL WHERE id = \$1::uuid',
              parameters: [targetUserId],
            );
          });
          final nullActiveRole = await guard.resolveRoleDetailed(targetClaims, wsId);
          expect(nullActiveRole.status, equals(RoleResolutionStatus.userDeactivated));
          final nullActivePull = await callPull(targetClaims);
          expect(nullActivePull['status'], equals(403));
          expect(((nullActivePull['body'] as Map)['error'] as Map)['code'], equals('FORBIDDEN'));
          final nullActivePush = await callPush(targetClaims);
          expect(nullActivePush['status'], equals(403));
          expect(((nullActivePush['body'] as Map)['error'] as Map)['code'], equals('FORBIDDEN'));

          // 7. Database unavailable (production config with unconnected DbService) -> 503 SERVICE_UNAVAILABLE
          final offlineProdDb = DbService(
            EnvConfig(
              host: '127.0.0.1',
              port: 8080,
              dbHost: 'localhost',
              dbPort: 5432,
              dbName: 'prod',
              dbUser: 'udharbook_app',
              dbPassword: 'strong_non_default_password',
              dbSsl: true,
              jwtSecret: 'prod_jwt_secret_distinct_and_at_least_32_chars',
              refreshSecret: 'prod_refresh_secret_distinct_and_at_least_32_chars',
              firebaseProjectId: 'real-prod-proj',
              environment: 'production',
            ),
          );
          final offlineGuard = RbacGuard(dbService: offlineProdDb);
          final offlineSyncRoutes = SyncRoutes(
            syncService: SyncService(offlineProdDb),
            rbacGuard: offlineGuard,
            webSocketHandler: SyncWebSocketHandler(SyncService(offlineProdDb)),
          );
          final offlinePullRes = await offlineSyncRoutes.router.call(
            Request(
              'GET',
              Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
              context: {'auth': targetClaims},
            ),
          );
          expect(offlinePullRes.statusCode, equals(503));
          final offlinePullBody = jsonDecode(await offlinePullRes.readAsString()) as Map<String, dynamic>;
          expect(((offlinePullBody['error'] as Map)['code']), equals('SERVICE_UNAVAILABLE'));
        } finally {
          await adminDbService.pool!.withConnection((conn) async {
            await conn.execute('DELETE FROM workspaces WHERE id = \$1::uuid', parameters: [wsId]);
            await conn.execute(
              'DELETE FROM users WHERE id IN (\$1::uuid, \$2::uuid, \$3::uuid)',
              parameters: [ownerId, targetUserId, strangerId],
            );
          });
        }
      });

      test('Migration 015 live PG: upgrades existing 014 DB, revokes TRUNCATE/REFERENCES/TRIGGER on all 18 tables, keeps audit_log append-only, and prevents default ACL inheritance', () async {
        if (!isDbReachable) {
          markTestSkipped('PostgreSQL daemon is not reachable.');
          return;
        }

        final upgradeDbName = 'udharbook_m015_upg_${uuid.v4().replaceAll('-', '').substring(0, 10)}';
        await adminDbService.pool!.execute('CREATE DATABASE $upgradeDbName');
        final upgradeDb = DbService(
          EnvConfig(
            host: config.host,
            port: config.port,
            dbHost: config.dbHost,
            dbPort: config.dbPort,
            dbName: upgradeDbName,
            dbUser: config.dbUser,
            dbPassword: config.dbPassword,
            dbSsl: config.dbSsl,
            dbCaCertPath: config.dbCaCertPath,
            jwtSecret: config.jwtSecret,
            refreshSecret: config.refreshSecret,
            firebaseProjectId: config.firebaseProjectId,
            environment: config.environment,
          ),
        );

        try {
          expect(await upgradeDb.initialize(), isTrue);
          final runner = MigrationRunner();

          // Simulate an existing production database currently at Migration 014
          await upgradeDb.pool!.withConnection((conn) async {
            await runner.initMigrationTable(conn);
            for (final mig in MigrationRunner.bundledMigrations.take(14)) {
              final sql = runner.readMigrationSql(mig['path']!);
              final version = int.parse(mig['version']!);
              final name = mig['name']!;
              await conn.runTx((session) async {
                for (final stmt in MigrationRunner.splitSqlStatements(sql)) {
                  await session.execute(stmt, queryMode: QueryMode.simple);
                }
                await session.execute(
                  Sql.named(
                    'INSERT INTO schema_migrations (version, name, applied_at) VALUES (@version, @name, now())',
                  ),
                  parameters: {'version': version, 'name': name},
                );
              });
            }

            // Confirm pre-015 defect exists on the 15 affected tables
            final beforeRows = await conn.execute('''
              SELECT COUNT(*)::int
              FROM pg_catalog.pg_class c
              JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
              WHERE n.nspname = 'public'
                AND c.relkind IN ('r', 'p')
                AND pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRUNCATE')
                AND pg_catalog.has_table_privilege('udharbook_app', c.oid, 'REFERENCES')
                AND pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRIGGER')
            ''');
            expect(beforeRows.first[0], equals(15));

            // Create an unrelated role + unrelated schema default ACL to prove
            // Migration 015 leaves both completely untouched.
            final otherRole = 'ub_other_${uuid.v4().replaceAll('-', '').substring(0, 8)}';
            await conn.execute('CREATE ROLE $otherRole NOLOGIN');
            await conn.execute('CREATE SCHEMA _tmp_unrelated_schema');
            await conn.execute(
              'ALTER DEFAULT PRIVILEGES FOR ROLE $otherRole IN SCHEMA public GRANT SELECT ON TABLES TO udharbook_app',
            );
            await conn.execute(
              'ALTER DEFAULT PRIVILEGES IN SCHEMA _tmp_unrelated_schema GRANT SELECT ON TABLES TO udharbook_app',
            );

            // Upgrade from 014 -> 015 using canonical MigrationRunner
            final applied = await runner.runPending(conn);
            expect(applied.length, equals(1));
            expect(applied.first, contains('015_revoke_excessive_table_privileges_and_defaults.sql'));

            // Confirm idempotent re-run applies 0 migrations
            expect(await runner.runPending(conn), isEmpty);

            // Confirm unrelated role & unrelated schema default ACLs were NOT modified
            final otherRoleAcl = await conn.execute('''
              SELECT d.defaclacl::text
              FROM pg_default_acl d
              JOIN pg_roles r ON r.oid = d.defaclrole
              JOIN pg_namespace n ON n.oid = d.defaclnamespace
              WHERE r.rolname = '$otherRole' AND n.nspname = 'public' AND d.defaclobjtype = 'r'
            ''');
            expect(otherRoleAcl, isNotEmpty);
            expect(otherRoleAcl.first[0].toString(), contains('udharbook_app=r'));

            final otherSchemaAcl = await conn.execute('''
              SELECT d.defaclacl::text
              FROM pg_default_acl d
              JOIN pg_namespace n ON n.oid = d.defaclnamespace
              WHERE n.nspname = '_tmp_unrelated_schema' AND d.defaclobjtype = 'r'
            ''');
            expect(otherSchemaAcl, isNotEmpty);
            expect(otherSchemaAcl.first[0].toString(), contains('udharbook_app=r'));

            // Confirm ALL 18 public tables deny TRUNCATE, REFERENCES, TRIGGER
            final afterRows = await conn.execute('''
              SELECT c.relname,
                     pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRUNCATE'),
                     pg_catalog.has_table_privilege('udharbook_app', c.oid, 'REFERENCES'),
                     pg_catalog.has_table_privilege('udharbook_app', c.oid, 'TRIGGER')
              FROM pg_catalog.pg_class c
              JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
              WHERE n.nspname = 'public'
                AND c.relkind IN ('r', 'p')
              ORDER BY c.relname
            ''');
            expect(afterRows.length, equals(18));
            for (final row in afterRows) {
              final tbl = row[0].toString();
              expect(row[1], isFalse, reason: 'Post-015 $tbl must deny TRUNCATE');
              expect(row[2], isFalse, reason: 'Post-015 $tbl must deny REFERENCES');
              expect(row[3], isFalse, reason: 'Post-015 $tbl must deny TRIGGER');
            }

            // Confirm 14 mutable tables retain legitimate CRUD
            for (final tbl in const [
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
              final crud = (await conn.execute('''
                SELECT
                  has_table_privilege('udharbook_app', 'public.$tbl', 'SELECT'),
                  has_table_privilege('udharbook_app', 'public.$tbl', 'INSERT'),
                  has_table_privilege('udharbook_app', 'public.$tbl', 'UPDATE'),
                  has_table_privilege('udharbook_app', 'public.$tbl', 'DELETE')
              ''')).first;
              expect(crud.every((v) => v == true), isTrue, reason: '$tbl must retain CRUD');
            }

            // Confirm audit_log remains SELECT + INSERT only
            final auditPrivs = (await conn.execute('''
              SELECT
                has_table_privilege('udharbook_app', 'public.audit_log', 'SELECT'),
                has_table_privilege('udharbook_app', 'public.audit_log', 'INSERT'),
                has_table_privilege('udharbook_app', 'public.audit_log', 'UPDATE'),
                has_table_privilege('udharbook_app', 'public.audit_log', 'DELETE')
            ''')).first;
            expect(auditPrivs[0], isTrue);
            expect(auditPrivs[1], isTrue);
            expect(auditPrivs[2], isFalse);
            expect(auditPrivs[3], isFalse);

            // Confirm exact guard trigger names and enabled state ('O')
            final guardTrigs = await conn.execute('''
              SELECT c.relname, t.tgname, p.proname, t.tgenabled::text
              FROM pg_trigger t
              JOIN pg_class c ON c.oid = t.tgrelid
              JOIN pg_namespace n ON n.oid = c.relnamespace
              JOIN pg_proc p ON p.oid = t.tgfoid
              WHERE n.nspname = 'public'
                AND t.tgname IN ('trg_guard_workspace_update', 'trg_guard_workspace_membership_update')
              ORDER BY t.tgname
            ''');
            expect(guardTrigs.length, equals(2));
            expect(guardTrigs[0][0], equals('workspace_memberships'));
            expect(guardTrigs[0][2], equals('guard_workspace_membership_update'));
            expect(guardTrigs[0][3], equals('O'));
            expect(guardTrigs[1][0], equals('workspaces'));
            expect(guardTrigs[1][2], equals('guard_workspace_update'));
            expect(guardTrigs[1][3], equals('O'));

            // Confirm future tables do NOT auto-receive excessive privileges
            await conn.execute('CREATE TABLE public._tmp_m015_upg_probe (id INT)');
            try {
              final probe = (await conn.execute('''
                SELECT
                  has_table_privilege('udharbook_app', 'public._tmp_m015_upg_probe', 'TRUNCATE'),
                  has_table_privilege('udharbook_app', 'public._tmp_m015_upg_probe', 'REFERENCES'),
                  has_table_privilege('udharbook_app', 'public._tmp_m015_upg_probe', 'TRIGGER')
              ''')).first;
              expect(probe.every((v) => v == false), isTrue);
            } finally {
              await conn.execute('DROP TABLE IF EXISTS public._tmp_m015_upg_probe');
            }

            // Fail-closed rollback check: simulate an un-remediated excessive
            // privilege, then run Migration 015 as udharbook_app (which lacks
            // ownership/grant-option to revoke). PostgreSQL emits a WARNING on
            // REVOKE instead of throwing, so Migration 015's postcondition MUST
            // raise an exception and force transaction rollback.
            await conn.execute('BEGIN');
            try {
              await conn.execute(
                'GRANT TRUNCATE ON TABLE public.workspaces TO udharbook_app',
              );
              await conn.execute('SET LOCAL ROLE udharbook_app');
              await expectLater(
                () => conn.execute(
                  runner.readMigrationSql(
                    'lib/db/migrations/015_revoke_excessive_table_privileges_and_defaults.sql',
                  ),
                  queryMode: QueryMode.simple,
                ),
                throwsA(
                  isA<ServerException>().having(
                    (e) => e.message,
                    'message',
                    contains('Migration 015 postcondition failed'),
                  ),
                ),
                reason:
                    'Migration 015 must fail loudly when excessive privileges remain effective',
              );
            } finally {
              await conn.execute('ROLLBACK');
            }
            final postRollbackTrunc = (await conn.execute(
              "SELECT pg_catalog.has_table_privilege('udharbook_app', 'public.workspaces'::regclass, 'TRUNCATE')",
            ))
                .first[0];
            expect(postRollbackTrunc, isFalse);

            // Cleanup temporary unrelated ACL fixtures
            try {
              await conn.execute(
                'ALTER DEFAULT PRIVILEGES FOR ROLE $otherRole IN SCHEMA public REVOKE SELECT ON TABLES FROM udharbook_app',
              );
              await conn.execute(
                'ALTER DEFAULT PRIVILEGES IN SCHEMA _tmp_unrelated_schema REVOKE SELECT ON TABLES FROM udharbook_app',
              );
              await conn.execute('DROP SCHEMA IF EXISTS _tmp_unrelated_schema');
            } finally {
              await conn.execute('DROP ROLE IF EXISTS $otherRole');
            }
          });
        } finally {
          await upgradeDb.close();
          await adminDbService.pool!.execute(
            'DROP DATABASE IF EXISTS $upgradeDbName WITH (FORCE)',
          );
        }
      });
    });
  });
}
