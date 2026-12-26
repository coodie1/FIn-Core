@Tags(['postgres-live'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/db/migration_runner.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/sync_models.dart';

void main() {
  group('Live PostgreSQL Sync Persistence Integration Suite (Phase 9.1 Step 2 & 3)', () {
    const uuid = Uuid();
    late EnvConfig config;
    late DbService adminDbService;
    late DbService appDbService;
    bool isDbReachable = false;

    // Test tenant fixtures
    final user1Id = uuid.v4();
    final user2Id = uuid.v4();
    final ws1Id = uuid.v4();
    final ws2Id = uuid.v4();
    final person1Id = uuid.v4();
    final person2Id = uuid.v4();
    final person3Id = uuid.v4();

    late ServerApp app;
    late String tokenUser1;
    late String tokenUser2;

    setUpAll(() async {
      config = EnvConfig.fromEnv();
      adminDbService = DbService(config);
      appDbService = DbService(config.toAppRoleConfig());

      final isStrict =
          Platform.environment['STRICT_RLS']?.trim() == 'true' ||
          Platform.environment['CI']?.trim() == 'true';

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

          // Seed test users and workspaces
          await adminDbService.pool!.withConnection((conn) async {
            await conn.execute('''
              INSERT INTO users (id, auth_provider_id, display_name)
              VALUES ('$user1Id', 'auth-sync-u1', 'Sync User 1'),
                     ('$user2Id', 'auth-sync-u2', 'Sync User 2')
              ON CONFLICT (id) DO NOTHING;
              ''');
            await conn.execute('''
              INSERT INTO workspaces (id, name, owner_id)
              VALUES ('$ws1Id', 'Sync Workspace 1', '$user1Id'),
                     ('$ws2Id', 'Sync Workspace 2', '$user2Id')
              ON CONFLICT (id) DO NOTHING;
              ''');
            await conn.execute('''
              INSERT INTO workspace_memberships (workspace_id, user_id, role)
              VALUES ('$ws1Id', '$user1Id', 'owner'),
                     ('$ws2Id', '$user2Id', 'owner')
              ON CONFLICT (workspace_id, user_id) DO NOTHING;
              ''');
            await conn.execute('''
              INSERT INTO persons (id, workspace_id, name, created_by)
              VALUES ('$person1Id', '$ws1Id', 'Person One', '$user1Id'),
                     ('$person2Id', '$ws1Id', 'Person Two', '$user1Id'),
                     ('$person3Id', '$ws1Id', 'Person Three', '$user1Id')
              ON CONFLICT (id) DO NOTHING;
              ''');
          });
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

      // Initialize ServerApp before potential strict-mode fail so that
      // tearDownAll can safely call app.dbService.close() regardless.
      app = ServerApp.create(config);

      if (!isDbReachable) {
        final reason =
            setupFailureReason ??
            'PostgreSQL socket ${config.dbHost}:${config.dbPort} is offline.';
        stderr.writeln(
          '\n================================================================',
        );
        stderr.writeln('TEST BLOCKED: $reason');
        stderr.writeln(
          'Live PostgreSQL sync persistence tests require a running PostgreSQL 16 daemon.',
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

      if (isDbReachable) {
        await app.dbService.initialize();
      }

      final tPair1 = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: user1Id,
          email: 'user1@udharbook.app',
          workspaces: {ws1Id: 'owner'},
        ),
      );
      tokenUser1 = tPair1.accessToken;

      final tPair2 = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: user2Id,
          email: 'user2@udharbook.app',
          workspaces: {ws2Id: 'owner'},
        ),
      );
      tokenUser2 = tPair2.accessToken;
    });

    tearDownAll(() async {
      await app.dbService.close();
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

    // -------------------------------------------------------------
    // Scenario 1: Push a valid transaction and verify its database row
    // -------------------------------------------------------------
    test(
      '1. Push a valid transaction and verify its database row in PostgreSQL',
      () async {
        if (!isDbReachable) return reportBlocked('push valid transaction');

        final txnId = uuid.v4();
        final pushReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': txnId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': txnId,
                  'workspace_id': ws1Id,
                  'type': 'expense',
                  'description': 'Server Push Test 1',
                  'amount_paisa': 45000,
                  'date': '2026-10-22T10:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        );

        final res = await app.handler(pushReq);
        expect(res.statusCode, equals(200));

        final data = jsonDecode(await res.readAsString());
        expect(data['accepted'].length, equals(1));
        expect(data['conflicts'], isEmpty);
        final accepted = data['accepted'].first;
        expect(accepted['entity_id'], equals(txnId));
        expect(accepted['new_version'], equals(1));
        expect(accepted['server_version'], greaterThan(0));

        // Direct verification in PostgreSQL row under unprivileged app context
        await appDbService.withUserContext(user1Id, (session) async {
          final r = await session.execute(
            'SELECT description, amount_paisa, is_deleted, version, server_version FROM ledger_transactions WHERE id = \$1',
            parameters: [txnId],
          );
          expect(r.length, equals(1));
          expect(r.first[0], equals('Server Push Test 1'));
          expect(r.first[1], equals(45000));
          expect(r.first[2], isFalse);
          expect(r.first[3], equals(1));
          expect(r.first[4], equals(accepted['server_version']));
        });
      },
    );

    // -------------------------------------------------------------
    // Scenario 2: Pull the transaction and verify the returned payload
    // -------------------------------------------------------------
    test('2. Pull the transaction and verify the returned payload', () async {
      if (!isDbReachable) return reportBlocked('pull transaction');

      final pullReq = Request(
        'GET',
        Uri.parse(
          'http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=0',
        ),
        headers: {'Authorization': 'Bearer $tokenUser1'},
      );

      final res = await app.handler(pullReq);
      expect(res.statusCode, equals(200));

      final data = jsonDecode(await res.readAsString());
      final txns = data['entities']['transactions'] as List;
      expect(txns, isNotEmpty);
      final txn = txns.firstWhere(
        (t) => t['description'] == 'Server Push Test 1',
      );
      expect(txn['amount_paisa'], equals(45000));
      expect(txn['version'], equals(1));
      expect(txn['server_version'], greaterThan(0));
    });

    // -------------------------------------------------------------
    // Scenario 3: Restart the server and confirm the transaction remains available
    // -------------------------------------------------------------
    test('3. Restart the server and confirm the transaction remains durable in PostgreSQL', () async {
      if (!isDbReachable) return reportBlocked('restart server durability');

      // Emulate server restart: instantiate brand-new ServerApp
      final restartedApp = ServerApp.create(config);
      await restartedApp.dbService.initialize();

      try {
        final pullReq = Request(
          'GET',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=0',
          ),
          headers: {'Authorization': 'Bearer $tokenUser1'},
        );

        final res = await restartedApp.handler(pullReq);
        expect(res.statusCode, equals(200));

        final data = jsonDecode(await res.readAsString());
        final txns = data['entities']['transactions'] as List;
        expect(
          txns.any((t) => t['description'] == 'Server Push Test 1'),
          isTrue,
          reason:
              'PostgreSQL-backed persistence must survive full server restart!',
        );
      } finally {
        await restartedApp.dbService.close();
      }
    });

    // -------------------------------------------------------------
    // Scenario 4: Retry an identical push and verify no duplicate transaction is created
    // -------------------------------------------------------------
    test('4. Retry an identical push and verify no duplicate transaction is created', () async {
      if (!isDbReachable) return reportBlocked('idempotent retry');

      final retryTxnId = uuid.v4();
      final changePayload = {
        'changes': [
          {
            'entity_type': 'transaction',
            'entity_id': retryTxnId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': retryTxnId,
              'workspace_id': ws1Id,
              'type': 'expense',
              'description': 'Idempotent Retry Test',
              'amount_paisa': 30000,
              'date': '2026-10-22T10:00:00Z',
            },
          },
        ],
      };

      // Push 1
      final res1 = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode(changePayload),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      expect(res1.statusCode, equals(200));
      final data1 = jsonDecode(await res1.readAsString());
      final ver1 = data1['accepted'].first['new_version'];

      // Retry push
      final res2 = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode(changePayload),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      expect(res2.statusCode, equals(200));
      final data2 = jsonDecode(await res2.readAsString());
      expect(
        data2['accepted'].first['new_version'],
        equals(ver1),
        reason: 'Retry must not bump version or duplicate row',
      );

      // PostgreSQL count must be exactly 1
      await appDbService.withUserContext(user1Id, (session) async {
        final r = await session.execute(
          'SELECT count(*) FROM ledger_transactions WHERE id = \$1',
          parameters: [retryTxnId],
        );
        expect(r.first[0], equals(1));
      });
    });

    // -------------------------------------------------------------
    // Scenario 5: Attempt cross-workspace writes and verify they are denied
    // -------------------------------------------------------------
    test(
      '5. Attempt cross-workspace writes and verify they are denied',
      () async {
        if (!isDbReachable) {
          return reportBlocked('cross-workspace writes denied');
        }

        final alienTxnId = uuid.v4();

        // User 1 tries to push to Workspace 2 (which belongs to User 2)
        final alienPushReq = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws2Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': alienTxnId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': alienTxnId,
                  'workspace_id': ws2Id,
                  'type': 'expense',
                  'description': 'Illicit Cross-Workspace Write',
                  'amount_paisa': 99999,
                  'date': '2026-10-22T10:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        );

        final res = await app.handler(alienPushReq);
        expect(
          res.statusCode,
          equals(403),
          reason: 'Cross-workspace push must return 403 Forbidden',
        );

        // Verify row was never created in Workspace 2
        await adminDbService.pool!.withConnection((conn) async {
          final r = await conn.execute(
            'SELECT count(*) FROM ledger_transactions WHERE id = \$1',
            parameters: [alienTxnId],
          );
          expect(r.first[0], equals(0));
        });
      },
    );

    // -------------------------------------------------------------
    // Scenario 6: Attempt cross-workspace reads and verify they are denied
    // -------------------------------------------------------------
    test('6. Attempt cross-workspace reads and verify they are denied', () async {
      if (!isDbReachable) return reportBlocked('cross-workspace reads denied');

      // User 1 tries to pull Workspace 2
      final alienPullReq = Request(
        'GET',
        Uri.parse(
          'http://localhost/api/v1/workspaces/$ws2Id/sync/pull?since_version=0',
        ),
        headers: {'Authorization': 'Bearer $tokenUser1'},
      );

      final res = await app.handler(alienPullReq);
      expect(
        res.statusCode,
        equals(403),
        reason: 'Cross-workspace pull must return 403 Forbidden',
      );

      // User 2 (the owner) can pull Workspace 2 successfully
      final ownerPullReq = Request(
        'GET',
        Uri.parse(
          'http://localhost/api/v1/workspaces/$ws2Id/sync/pull?since_version=0',
        ),
        headers: {'Authorization': 'Bearer $tokenUser2'},
      );
      final ownerRes = await app.handler(ownerPullReq);
      expect(ownerRes.statusCode, equals(200));
    });

    // -------------------------------------------------------------
    // Scenario 7: Submit an invalid entity in a multi-entity push and verify atomicity
    // -------------------------------------------------------------
    test('7. Submit an invalid entity in a multi-entity push and verify documented atomicity behavior', () async {
      if (!isDbReachable) {
        return reportBlocked('multi-entity atomicity isolation');
      }

      final validId = uuid.v4();
      final invalidId = 'not-a-valid-uuid';

      final pushReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'transaction',
              'entity_id': validId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': validId,
                'workspace_id': ws1Id,
                'type': 'expense',
                'description': 'Valid Batch Item',
                'amount_paisa': 18000,
                'date': '2026-10-22T10:00:00Z',
              },
            },
            {
              'entity_type': 'transaction',
              'entity_id': invalidId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': invalidId,
                'workspace_id': ws1Id,
                'type': 'expense',
                'description': 'Invalid Batch Item',
                'amount_paisa': 5000,
                'date': '2026-10-22T10:00:00Z',
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $tokenUser1',
          'content-type': 'application/json',
        },
      );

      final res = await app.handler(pushReq);
      expect(res.statusCode, equals(200));

      final data = jsonDecode(await res.readAsString());
      // Under SEC-04 atomic batch semantics: zero partial commits
      expect(data['accepted'], isEmpty);
      expect(data['conflicts'].length, equals(1));
      expect(data['conflicts'].first['entity_id'], equals(invalidId));
      expect(data['conflicts'].first['resolution'], equals('rejected'));
      expect(data['rolled_back'], equals([validId]));

      // In PostgreSQL: Entire batch rolled back, validId was NEVER written
      await appDbService.withUserContext(user1Id, (session) async {
        final r = await session.execute(
          'SELECT count(*) FROM ledger_transactions WHERE id = \$1',
          parameters: [validId],
        );
        expect(r.first[0], equals(0));
      });
    });

    // -------------------------------------------------------------
    // Scenario 7b: Valid mutation followed by a database constraint failure rolls back batch (SEC-04)
    // -------------------------------------------------------------
    test('7b. Valid mutation followed by database constraint failure rolls back batch atomically (SEC-04)', () async {
      if (!isDbReachable) {
        return reportBlocked('constraint failure atomic rollback');
      }

      final validTxnId = uuid.v4();
      final failingSettlementId = uuid.v4();
      final nonExistentPersonId1 = uuid.v4();
      final nonExistentPersonId2 = uuid.v4();

      final pushReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'transaction',
              'entity_id': validTxnId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': validTxnId,
                'workspace_id': ws1Id,
                'type': 'expense',
                'description': 'Valid Txn in Constraint Batch',
                'amount_paisa': 12000,
                'date': '2026-10-26T10:00:00Z',
              },
            },
            {
              'entity_type': 'settlement',
              'entity_id': failingSettlementId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': failingSettlementId,
                'workspace_id': ws1Id,
                'from_person_id': nonExistentPersonId1,
                'to_person_id': nonExistentPersonId2,
                'amount_paisa': 5000,
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $tokenUser1',
          'content-type': 'application/json',
        },
      );

      final res = await app.handler(pushReq);
      expect(res.statusCode, equals(200));

      final data = jsonDecode(await res.readAsString());
      // Whole batch must be rolled back. Missing FK (SQLSTATE 23503) is
      // intentionally classified as retryable (Phase 4) so out-of-order
      // child records wait for parent synchronization instead of being
      // permanently rejected.
      expect(data['accepted'], isEmpty);
      expect(data['conflicts'].length, equals(1));
      expect(data['conflicts'].first['entity_id'], equals(failingSettlementId));
      expect(data['conflicts'].first['resolution'], equals('retryable'));
      expect(data['conflicts'].first['server_state']['retryable'], isTrue);
      expect(data['rolled_back'], equals([validTxnId]));

      // Verify in PostgreSQL that validTxnId was NOT persisted
      await appDbService.withUserContext(user1Id, (session) async {
        final r = await session.execute(
          'SELECT count(*) FROM ledger_transactions WHERE id = \$1',
          parameters: [validTxnId],
        );
        expect(r.first[0], equals(0));
      });
    });

    // -------------------------------------------------------------
    // Scenario 7c: PostgreSQL pull pagination with version ties spanning multiple pages (SEC-03)
    // -------------------------------------------------------------
    test('7c. PostgreSQL pull pagination with several records sharing server_version and limit < tie group (SEC-03)', () async {
      if (!isDbReachable) {
        return reportBlocked('postgresql version tie pagination');
      }

      final tieWsId = ws1Id;
      final ids = List.generate(5, (i) => uuid.v4())..sort();

      // Insert 5 transactions directly into database
      await appDbService.withUserContext(user1Id, (session) async {
        for (final id in ids) {
          await session.execute(
            '''
            INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, currency_code, date, is_deleted, created_by, version)
            VALUES (\$1, \$2, 'expense', 'Tie Txn', 1000, 'PKR', now(), false, \$3, 1)
            ''',
            parameters: [id, tieWsId, user1Id],
          );
        }

        // Force all 5 to share the exact same server_version to simulate tie group
        await session.execute(
          '''
          UPDATE ledger_transactions
          SET server_version = 999999
          WHERE id = ANY(\$1::uuid[])
          ''',
          parameters: [ids],
        );
      });

      // Paginate with limit = 2 (smaller than tie group of 5)
      final collectedIds = <String>[];
      int sinceVersion = 0;
      String? afterId;
      bool hasMore = true;
      int pageCount = 0;

      while (hasMore && pageCount < 10) {
        pageCount++;
        var uriStr =
            'http://localhost/api/v1/workspaces/$tieWsId/sync/pull?since_version=$sinceVersion&limit=2';
        if (afterId != null) {
          uriStr += '&after_id=$afterId';
        }
        final pullReq = Request(
          'GET',
          Uri.parse(uriStr),
          headers: {'Authorization': 'Bearer $tokenUser1'},
        );
        final pullRes = await app.handler(pullReq);
        expect(pullRes.statusCode, equals(200));

        final pageData = jsonDecode(await pullRes.readAsString());
        final txList = (pageData['entities']['transactions'] as List)
            .where((t) => ids.contains(t['id']))
            .toList();

        for (final tx in txList) {
          collectedIds.add(tx['id'] as String);
        }

        hasMore = pageData['has_more'] as bool;
        sinceVersion = pageData['max_version'] as int;
        afterId = pageData['next_cursor_id'] as String?;
      }

      // Verify all 5 records retrieved without skips or duplicates
      expect(collectedIds.length, equals(5));
      expect(collectedIds, equals(ids));
      expect(collectedIds.toSet().length, equals(5));
    });

    // -------------------------------------------------------------
    // Scenario 8: Test concurrent updates and verify the conflict policy
    // -------------------------------------------------------------
    test(
      '8. Test concurrent updates and verify deterministic conflict policy',
      () async {
        if (!isDbReachable) {
          return reportBlocked('concurrent update conflict policy');
        }

        final conflictTxnId = uuid.v4();

        // 1. Initial push (version 1)
        await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'transaction',
                  'entity_id': conflictTxnId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'id': conflictTxnId,
                    'workspace_id': ws1Id,
                    'type': 'expense',
                    'description': 'Initial Version',
                    'amount_paisa': 50000,
                    'date': '2026-10-22T10:00:00Z',
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $tokenUser1',
              'content-type': 'application/json',
            },
          ),
        );

        // 2. Client A updates (version 2)
        await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'transaction',
                  'entity_id': conflictTxnId,
                  'action': 'upsert',
                  'client_version':
                      1, // Matches server version 1 -> advances to 2
                  'data': {
                    'id': conflictTxnId,
                    'workspace_id': ws1Id,
                    'description': 'Client A Updated Description',
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $tokenUser1',
              'content-type': 'application/json',
            },
          ),
        );

        // 3. Client B concurrently submits update based on stale version 1 with financial change
        final resConflict = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'transaction',
                  'entity_id': conflictTxnId,
                  'action': 'upsert',
                  'client_version': 1, // Stale! Server is at version 2
                  'data': {
                    'id': conflictTxnId,
                    'workspace_id': ws1Id,
                    'amount_paisa': 999999, // Financial conflict
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $tokenUser1',
              'content-type': 'application/json',
            },
          ),
        );

        expect(resConflict.statusCode, equals(200));
        final conflictData = jsonDecode(await resConflict.readAsString());
        expect(conflictData['accepted'], isEmpty);
        expect(conflictData['conflicts'].length, equals(1));
        final c = conflictData['conflicts'].first;
        expect(c['resolution'], equals('server_wins'));
        expect(
          c['conflict_fields']['amount_paisa']['rule'],
          equals('server_wins_financial'),
        );

        // Check PostgreSQL: amount remains authoritative 50000
        await appDbService.withUserContext(user1Id, (session) async {
          final r = await session.execute(
            'SELECT amount_paisa, description FROM ledger_transactions WHERE id = \$1',
            parameters: [conflictTxnId],
          );
          expect(r.first[0], equals(50000));
          expect(r.first[1], equals('Client A Updated Description'));
        });
      },
    );

    // -------------------------------------------------------------
    // Scenario 9: Delete an entity and verify deletion survives restart and sync
    // -------------------------------------------------------------
    test('9. Delete an entity and verify deletion survives restart and synchronization', () async {
      if (!isDbReachable) return reportBlocked('delete tombstone survival');

      final delTxnId = uuid.v4();

      // Create
      await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': delTxnId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': delTxnId,
                  'workspace_id': ws1Id,
                  'type': 'expense',
                  'description': 'Tombstone Target',
                  'amount_paisa': 25000,
                  'date': '2026-10-22T10:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );

      // Delete
      final delRes = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': delTxnId,
                'action': 'delete',
                'client_version': 1,
                'data': {'id': delTxnId, 'workspace_id': ws1Id},
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      expect(delRes.statusCode, equals(200));

      // Emulate server restart
      final freshApp = ServerApp.create(config);
      await freshApp.dbService.initialize();

      try {
        final pullRes = await freshApp.handler(
          Request(
            'GET',
            Uri.parse(
              'http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=0',
            ),
            headers: {'Authorization': 'Bearer $tokenUser1'},
          ),
        );
        expect(pullRes.statusCode, equals(200));

        final data = jsonDecode(await pullRes.readAsString());
        final txns = (data['entities']['transactions'] as List)
            .where((t) => t['id'] == delTxnId)
            .toList();
        expect(txns.length, equals(1));
        expect(
          txns.first['is_deleted'],
          isTrue,
          reason: 'Tombstone deletion must survive server restart and synchronize as is_deleted=true',
        );
      } finally {
        await freshApp.dbService.close();
      }
    });

    // -------------------------------------------------------------
    // Scenario 10: Verify integer-paisa amounts and shared-expense allocations remain exact
    // -------------------------------------------------------------
    test('10. Verify integer-paisa amounts and shared-expense allocations remain exact', () async {
      if (!isDbReachable) {
        return reportBlocked('exact integer-paisa allocations');
      }

      final expenseId = uuid.v4();
      final totalPaisa = 10001; // Odd paisa allocation across 3 participants
      final share1 = 3334;
      final share2 = 3334;
      final share3 = 3333;

      final pushReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'shared_expense',
              'entity_id': expenseId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': expenseId,
                'workspace_id': ws1Id,
                'description': 'Largest Remainder Biryani',
                'total_paisa': totalPaisa,
                'split_method': 'equal',
                'date': '2026-10-22T10:00:00Z',
                'participants': [
                  {
                    'person_id': person1Id,
                    'assigned_share_paisa': share1,
                    'actual_contribution_paisa': 0,
                  },
                  {
                    'person_id': person2Id,
                    'assigned_share_paisa': share2,
                    'actual_contribution_paisa': 0,
                  },
                  {
                    'person_id': person3Id,
                    'assigned_share_paisa': share3,
                    'actual_contribution_paisa': 0,
                  },
                ],
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $tokenUser1',
          'content-type': 'application/json',
        },
      );

      final res = await app.handler(pushReq);
      expect(res.statusCode, equals(200));
      final data = jsonDecode(await res.readAsString());
      expect(data['accepted'].length, equals(1));

      // Direct check in PostgreSQL: verify exact integer sum
      await appDbService.withUserContext(user1Id, (session) async {
        final seRes = await session.execute(
          'SELECT total_paisa FROM shared_expenses WHERE id = \$1',
          parameters: [expenseId],
        );
        expect(seRes.first[0], equals(totalPaisa));

        final pRes = await session.execute(
          'SELECT sum(assigned_share_paisa) FROM expense_participants WHERE shared_expense_id = \$1',
          parameters: [expenseId],
        );
        final rawSum = pRes.first[0];
        if (rawSum == null) {
          throw StateError(
            'Expected non-null aggregate sum from PostgreSQL, got null',
          );
        }
        final int sumShares;
        if (rawSum is int) {
          sumShares = rawSum;
        } else if (rawSum is BigInt) {
          if (!rawSum.isValidInt) {
            throw RangeError(
              'BigInt aggregate sum exceeds 64-bit integer range: $rawSum',
            );
          }
          sumShares = rawSum.toInt();
        } else if (rawSum is String) {
          final trimmed = rawSum.trim();
          if (trimmed.contains('.')) {
            final parts = trimmed.split('.');
            if (parts.length != 2 ||
                !RegExp(r'^-?\d+$').hasMatch(parts[0]) ||
                !RegExp(r'^\d+$').hasMatch(parts[1])) {
              throw FormatException(
                'Invalid numeric string from PostgreSQL: $rawSum',
              );
            }
            if (RegExp(r'[1-9]').hasMatch(parts[1])) {
              throw StateError(
                'Non-integral numeric string with fractional paisa from PostgreSQL: $rawSum',
              );
            }
            sumShares = int.parse(parts[0]);
          } else {
            if (!RegExp(r'^-?\d+$').hasMatch(trimmed)) {
              throw FormatException(
                'Non-integral numeric string from PostgreSQL: $rawSum',
              );
            }
            sumShares = int.parse(trimmed);
          }
        } else {
          throw StateError(
            'Unexpected sum type from PostgreSQL: ${rawSum.runtimeType} ($rawSum)',
          );
        }
        expect(
          sumShares,
          equals(totalPaisa),
          reason: 'Sum of participant shares must equal total_paisa down to exact single paisa',
        );
      });
    });

    // -------------------------------------------------------------
    // Scenario 11: Verify failed database transaction does not leave partial records
    // -------------------------------------------------------------
    test('11. Verify a failed database transaction does not leave partial financial records', () async {
      if (!isDbReachable) return reportBlocked('rollback composite atomicity');

      final failedExpenseId = uuid.v4();
      final nonExistentPersonId = '00000000-0000-0000-0000-000000000000';

      final pushReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'shared_expense',
              'entity_id': failedExpenseId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': failedExpenseId,
                'workspace_id': ws1Id,
                'description': 'Doomed Expense',
                'total_paisa': 10000,
                'split_method': 'equal',
                'date': '2026-10-22T10:00:00Z',
                'participants': [
                  {
                    'person_id': nonExistentPersonId,
                    'assigned_share_paisa': 10000,
                    'actual_contribution_paisa': 0,
                  },
                ],
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $tokenUser1',
          'content-type': 'application/json',
        },
      );

      final res = await app.handler(pushReq);
      expect(res.statusCode, equals(200));
      final data = jsonDecode(await res.readAsString());
      expect(data['accepted'], isEmpty);
      expect(data['conflicts'].length, equals(1));
      expect(data['conflicts'].first['resolution'], equals('rejected'));

      // Check PostgreSQL: parent shared_expense must have been completely rolled back
      await adminDbService.pool!.withConnection((conn) async {
        final r = await conn.execute(
          'SELECT count(*) FROM shared_expenses WHERE id = \$1',
          parameters: [failedExpenseId],
        );
        expect(
          r.first[0],
          equals(0),
          reason: 'Foreign key failure in child participant MUST rollback parent shared expense!',
        );
      });
    });

    // -------------------------------------------------------------
    // Scenario 12: Verify sync versions or cursors remain correct across server restarts
    // -------------------------------------------------------------
    test('12. Verify sync versions or cursors remain correct across server restarts', () async {
      if (!isDbReachable) {
        return reportBlocked('cursor correctness across restarts');
      }

      final t1Id = uuid.v4();
      final t2Id = uuid.v4();

      // Push 1
      final res1 = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': t1Id,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': t1Id,
                  'workspace_id': ws1Id,
                  'type': 'expense',
                  'description': 'Cursor Test T1',
                  'amount_paisa': 1000,
                  'date': '2026-10-22T10:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      final v1 =
          jsonDecode(
                await res1.readAsString(),
              )['accepted'].first['server_version']
              as int;

      // Push 2
      final res2 = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': t2Id,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': t2Id,
                  'workspace_id': ws1Id,
                  'type': 'expense',
                  'description': 'Cursor Test T2',
                  'amount_paisa': 2000,
                  'date': '2026-10-22T10:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      final v2 =
          jsonDecode(
                await res2.readAsString(),
              )['accepted'].first['server_version']
              as int;
      expect(v2, greaterThan(v1));

      // Restart server
      final freshApp = ServerApp.create(config);
      await freshApp.dbService.initialize();

      try {
        // Pull with since_version = v1 -> must only return T2
        final pullRes = await freshApp.handler(
          Request(
            'GET',
            Uri.parse(
              'http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=$v1',
            ),
            headers: {'Authorization': 'Bearer $tokenUser1'},
          ),
        );
        expect(pullRes.statusCode, equals(200));

        final data = jsonDecode(await pullRes.readAsString());
        final txns = data['entities']['transactions'] as List;
        expect(txns.any((t) => t['id'] == t1Id), isFalse);
        expect(txns.any((t) => t['id'] == t2Id), isTrue);
        expect(data['max_version'], equals(v2));
      } finally {
        await freshApp.dbService.close();
      }
    });

    // -------------------------------------------------------------
    // Scenario 13: Two concurrent writers in the same workspace (Deterministic Concurrency Barrier)
    // -------------------------------------------------------------
    test('13. Two concurrent writers in the same workspace serialize and cannot skip entities', () async {
      if (!isDbReachable) {
        return reportBlocked('concurrent writers same workspace');
      }

      final lockAcquiredByTx1 = Completer<void>();
      final tx1CanCommit = Completer<void>();
      final tx2Completed = Completer<void>();

      int? tx1Version;
      int? tx2Version;
      final txn1Id = uuid.v4();
      final txn2Id = uuid.v4();

      // Launch Transaction 1 on a dedicated connection
      final tx1Future = adminDbService.pool!.withConnection((conn1) async {
        await conn1.runTx((session1) async {
          // Tx 1 locks workspace sync state and inserts entity 1
          final lockRes = await session1.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1 FOR UPDATE',
            parameters: [ws1Id],
          );
          expect(lockRes, isNotEmpty);

          final ins1 = await session1.execute(
            '''
            INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, currency_code, date, created_by, version)
            VALUES (\$1, \$2, 'expense', 'Concurrent Tx 1', 1000, 'PKR', now(), \$3, 1)
            RETURNING server_version
            ''',
            parameters: [txn1Id, ws1Id, user1Id],
          );
          tx1Version = ins1.first[0] as int;

          // Signal that Tx 1 holds the lock and inserted row 1
          lockAcquiredByTx1.complete();

          // Wait until we explicitly tell Tx 1 it may commit
          await tx1CanCommit.future;
        });
      });

      // Wait until Tx 1 definitely has the workspace lock
      await lockAcquiredByTx1.future;

      // Now launch Transaction 2 on another dedicated connection
      final tx2Future = adminDbService.pool!.withConnection((conn2) async {
        await conn2.runTx((session2) async {
          // Tx 2 tries to acquire lock on workspace sync state 1 -- MUST wait for Tx 1 to commit
          final lockRes = await session2.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1 FOR UPDATE',
            parameters: [ws1Id],
          );
          expect(lockRes, isNotEmpty);

          final ins2 = await session2.execute(
            '''
            INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, currency_code, date, created_by, version)
            VALUES (\$1, \$2, 'expense', 'Concurrent Tx 2', 2000, 'PKR', now(), \$3, 1)
            RETURNING server_version
            ''',
            parameters: [txn2Id, ws1Id, user1Id],
          );
          tx2Version = ins2.first[0] as int;
        });
        tx2Completed.complete();
      });

      // Verify that Tx 2 is blocked and cannot complete while Tx 1 holds lock
      final tx2FinishedEarly = await Future.any([
        tx2Completed.future.then((_) => true),
        Future.delayed(const Duration(milliseconds: 300), () => false),
      ]);
      expect(
        tx2FinishedEarly,
        isFalse,
        reason: 'Tx 2 MUST NOT commit before Tx 1 commits!',
      );

      // Allow Tx 1 to commit
      tx1CanCommit.complete();
      await tx1Future;

      // Now Tx 2 should unblock and complete
      await tx2Future;

      expect(tx1Version, isNotNull);
      expect(tx2Version, isNotNull);
      expect(
        tx2Version!,
        greaterThan(tx1Version!),
        reason: 'Tx 2 must receive a strictly higher version than Tx 1',
      );

      // Verify pull from cursor:
      // Client at version prior to Tx 1 gets Tx 1 and Tx 2
      final pullReq = Request(
        'GET',
        Uri.parse(
          'http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=${tx1Version! - 1}&limit=10',
        ),
        headers: {'Authorization': 'Bearer $tokenUser1'},
      );
      final pullRes = await app.handler(pullReq);
      expect(pullRes.statusCode, equals(200));
      final pullData = jsonDecode(await pullRes.readAsString());
      final txns = (pullData['entities']['transactions'] as List)
          .where((t) => t['id'] == txn1Id || t['id'] == txn2Id)
          .toList();
      expect(txns.length, equals(2));
      expect(txns[0]['id'], equals(txn1Id));
      expect(txns[1]['id'], equals(txn2Id));
    });

    // -------------------------------------------------------------
    // Scenario 14: Writers in different workspaces do not require a global serialization lock
    // -------------------------------------------------------------
    test('14. Writers in different workspaces execute concurrently without blocking each other', () async {
      if (!isDbReachable) {
        return reportBlocked('cross-workspace independent concurrency');
      }

      final ws1LockHeld = Completer<void>();
      final ws1CanCommit = Completer<void>();
      final ws2TxCompleted = Completer<void>();

      final txnWs1 = uuid.v4();
      final txnWs2 = uuid.v4();

      // Tx A holds lock on Workspace 1
      final txWs1Future = adminDbService.pool!.withConnection((conn1) async {
        await conn1.runTx((session1) async {
          await session1.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1 FOR UPDATE',
            parameters: [ws1Id],
          );
          ws1LockHeld.complete();
          await ws1CanCommit.future;
          await session1.execute(
            '''
            INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, currency_code, date, created_by, version)
            VALUES (\$1, \$2, 'expense', 'WS1 Concurrency Test', 100, 'PKR', now(), \$3, 1)
            ''',
            parameters: [txnWs1, ws1Id, user1Id],
          );
        });
      });

      await ws1LockHeld.future;

      // Tx B writes to Workspace 2 while Tx A is still holding Workspace 1 lock
      final txWs2Future = adminDbService.pool!.withConnection((conn2) async {
        await conn2.runTx((session2) async {
          await session2.execute(
            'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1 FOR UPDATE',
            parameters: [ws2Id],
          );
          await session2.execute(
            '''
            INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, currency_code, date, created_by, version)
            VALUES (\$1, \$2, 'expense', 'WS2 Concurrency Test', 200, 'PKR', now(), \$3, 1)
            ''',
            parameters: [txnWs2, ws2Id, user2Id],
          );
        });
        ws2TxCompleted.complete();
      });

      // Tx B must complete immediately without waiting for Tx A on Workspace 1
      final ws2Finished = await Future.any([
        ws2TxCompleted.future.then((_) => true),
        Future.delayed(const Duration(milliseconds: 500), () => false),
      ]);
      expect(
        ws2Finished,
        isTrue,
        reason: 'Writers in different workspaces MUST NOT block each other!',
      );

      // Complete Tx A
      ws1CanCommit.complete();
      await txWs1Future;
      await txWs2Future;
    });

    // -------------------------------------------------------------
    // Scenario 15: A transaction that allocates a version and rolls back does not corrupt version state
    // -------------------------------------------------------------
    test('15. A transaction that allocates a version and rolls back does not advance committed version', () async {
      if (!isDbReachable) {
        return reportBlocked('rollback version restoration');
      }

      int preVersion = 0;
      await adminDbService.pool!.withConnection((conn) async {
        final r = await conn.execute(
          'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
          parameters: [ws1Id],
        );
        preVersion = r.first[0] as int;
      });

      final abortedTxnId = uuid.v4();

      // Run aborted transaction
      try {
        await adminDbService.pool!.withConnection((conn) async {
          await conn.runTx((session) async {
            await session.execute(
              '''
              INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, currency_code, date, created_by, version)
              VALUES (\$1, \$2, 'expense', 'Aborted Tx', 500, 'PKR', now(), \$3, 1)
              ''',
              parameters: [abortedTxnId, ws1Id, user1Id],
            );
            // Deliberately throw to force transaction rollback
            throw StateError('Simulated transaction failure to test rollback');
          });
        });
      } catch (_) {
        // Expected rollback
      }

      // Verify current_version reverted back to preVersion
      await adminDbService.pool!.withConnection((conn) async {
        final r = await conn.execute(
          'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
          parameters: [ws1Id],
        );
        final postVersion = r.first[0] as int;
        expect(
          postVersion,
          equals(preVersion),
          reason: 'Rolled back transaction must not increment committed current_version',
        );

        final rowCheck = await conn.execute(
          'SELECT count(*) FROM ledger_transactions WHERE id = \$1',
          parameters: [abortedTxnId],
        );
        expect(rowCheck.first[0], equals(0));
      });

      // Now insert a successful transaction and verify it receives preVersion + 1
      final nextTxnId = uuid.v4();
      final pushRes = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': nextTxnId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': nextTxnId,
                  'workspace_id': ws1Id,
                  'type': 'expense',
                  'description': 'Post Rollback Tx',
                  'amount_paisa': 600,
                  'date': '2026-10-22T10:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      expect(pushRes.statusCode, equals(200));
      final pushData = jsonDecode(await pushRes.readAsString());
      final allocatedVersion =
          pushData['accepted'].first['server_version'] as int;
      expect(
        allocatedVersion,
        equals(preVersion + 1),
        reason: 'Next successful transaction must take the exact next sequential version',
      );
    });

    // -------------------------------------------------------------
    // Scenario 16: Updates and soft deletes receive fresh workspace versions
    // -------------------------------------------------------------
    test('16. Updates and soft deletes receive fresh, strictly increasing workspace versions', () async {
      if (!isDbReachable) {
        return reportBlocked('update and soft-delete fresh versions');
      }

      final targetId = uuid.v4();

      // 1. Create (v1)
      final res1 = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'person',
                'entity_id': targetId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': targetId,
                  'workspace_id': ws1Id,
                  'name': 'Lifecycle Person',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      final ver1 =
          jsonDecode(
                await res1.readAsString(),
              )['accepted'].first['server_version']
              as int;

      // 2. Update (v2)
      final res2 = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'person',
                'entity_id': targetId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': targetId,
                  'workspace_id': ws1Id,
                  'name': 'Lifecycle Person Updated',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      final ver2 =
          jsonDecode(
                await res2.readAsString(),
              )['accepted'].first['server_version']
              as int;
      expect(ver2, greaterThan(ver1));

      // 3. Soft Delete (v3)
      final res3 = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'person',
                'entity_id': targetId,
                'action': 'delete',
                'client_version': 2,
                'data': {'id': targetId, 'workspace_id': ws1Id},
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      final ver3 =
          jsonDecode(
                await res3.readAsString(),
              )['accepted'].first['server_version']
              as int;
      expect(ver3, greaterThan(ver2));

      // Pull with since_version = ver2 should yield the tombstone with ver3
      final pullReq = Request(
        'GET',
        Uri.parse(
          'http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=$ver2',
        ),
        headers: {'Authorization': 'Bearer $tokenUser1'},
      );
      final pullRes = await app.handler(pullReq);
      expect(pullRes.statusCode, equals(200));
      final pullData = jsonDecode(await pullRes.readAsString());
      final persons = pullData['entities']['persons'] as List;
      expect(persons.length, equals(1));
      expect(persons.first['id'], equals(targetId));
      expect(persons.first['is_deleted'], isTrue);
      expect(persons.first['server_version'], equals(ver3));
    });

    // -------------------------------------------------------------
    // Scenario 17: Multi-table pagination saturation with a small limit
    // -------------------------------------------------------------
    test('17. Multi-table pagination saturation retrieves all entities across small-page pulls', () async {
      if (!isDbReachable) {
        return reportBlocked('multi-table pagination saturation');
      }

      final p1 = uuid.v4();
      final p2 = uuid.v4();
      final t1 = uuid.v4();
      final t2 = uuid.v4();
      final s1 = uuid.v4();

      final pushRes = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'person',
                'entity_id': p1,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': p1,
                  'workspace_id': ws1Id,
                  'name': 'Sat Person 1',
                },
              },
              {
                'entity_type': 'person',
                'entity_id': p2,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': p2,
                  'workspace_id': ws1Id,
                  'name': 'Sat Person 2',
                },
              },
              {
                'entity_type': 'transaction',
                'entity_id': t1,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': t1,
                  'workspace_id': ws1Id,
                  'type': 'expense',
                  'description': 'Sat Txn 1',
                  'amount_paisa': 1000,
                  'date': '2026-10-22T10:00:00Z',
                },
              },
              {
                'entity_type': 'transaction',
                'entity_id': t2,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': t2,
                  'workspace_id': ws1Id,
                  'type': 'income',
                  'description': 'Sat Txn 2',
                  'amount_paisa': 2000,
                  'date': '2026-10-22T10:00:00Z',
                },
              },
              {
                'entity_type': 'settlement',
                'entity_id': s1,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': s1,
                  'workspace_id': ws1Id,
                  'from_person_id': person1Id,
                  'to_person_id': person2Id,
                  'amount_paisa': 3000,
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      expect(pushRes.statusCode, equals(200));

      // Pull with page size limit = 2 repeatedly until has_more = false
      final retrievedPersons = <String>[];
      final retrievedTxns = <String>[];
      final retrievedSettlements = <String>[];
      int cursor = 0;
      bool hasMore = true;
      int pages = 0;

      while (hasMore && pages < 20) {
        pages++;
        final pageRes = await app.handler(
          Request(
            'GET',
            Uri.parse(
              'http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=$cursor&limit=2',
            ),
            headers: {'Authorization': 'Bearer $tokenUser1'},
          ),
        );
        expect(pageRes.statusCode, equals(200));
        final pageData = jsonDecode(await pageRes.readAsString());

        for (final p in (pageData['entities']['persons'] as List)) {
          retrievedPersons.add(p['id'].toString());
        }
        for (final t in (pageData['entities']['transactions'] as List)) {
          retrievedTxns.add(t['id'].toString());
        }
        for (final s in (pageData['entities']['settlements'] as List)) {
          retrievedSettlements.add(s['id'].toString());
        }

        hasMore = pageData['has_more'] as bool;
        cursor = pageData['max_version'] as int;
      }

      expect(retrievedPersons, containsAll([p1, p2]));
      expect(retrievedTxns, containsAll([t1, t2]));
      expect(retrievedSettlements, contains(s1));
    });

    // -------------------------------------------------------------
    // Scenario 18: Parent/child financial mutation atomicity under per-workspace versioning
    // -------------------------------------------------------------
    test('18. Parent and child financial records commit atomically with workspace versioning', () async {
      if (!isDbReachable) {
        return reportBlocked('parent-child atomicity');
      }

      final txnWithPartiesId = uuid.v4();

      final pushRes = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': txnWithPartiesId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': txnWithPartiesId,
                  'workspace_id': ws1Id,
                  'type': 'expense',
                  'description': 'Atomic Parent With Parties',
                  'amount_paisa': 12000,
                  'date': '2026-10-22T10:00:00Z',
                  'parties': [
                    {
                      'person_id': person1Id,
                      'role': 'payer',
                      'amount_paisa': 12000,
                      'currency_code': 'PKR',
                    },
                    {
                      'person_id': person2Id,
                      'role': 'recipient',
                      'amount_paisa': 12000,
                      'currency_code': 'PKR',
                    },
                  ],
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      expect(pushRes.statusCode, equals(200));
      final pushData = jsonDecode(await pushRes.readAsString());
      expect(pushData['conflicts'], isEmpty);
      expect(pushData['accepted'], isNotEmpty);
      final allocatedVer = pushData['accepted'].first['server_version'] as int;

      // Verify parent and children exist in PostgreSQL with matching server_version
      await adminDbService.pool!.withConnection((conn) async {
        final tRes = await conn.execute(
          'SELECT server_version, amount_paisa FROM ledger_transactions WHERE id = \$1',
          parameters: [txnWithPartiesId],
        );
        expect(tRes.isNotEmpty, isTrue);
        expect(tRes.first[0], equals(allocatedVer));
        expect(tRes.first[1], equals(12000));

        final pRes = await conn.execute(
          'SELECT person_id, role, amount_paisa FROM transaction_parties WHERE transaction_id = \$1 ORDER BY role ASC',
          parameters: [txnWithPartiesId],
        );
        expect(pRes.length, equals(2));
        expect(pRes[0][0], equals(person1Id));
        expect(pRes[0][1], equals('payer'));
        expect(pRes[0][2], equals(12000));
        expect(pRes[1][0], equals(person2Id));
        expect(pRes[1][1], equals('recipient'));
        expect(pRes[1][2], equals(12000));
      });
    });

    // -------------------------------------------------------------
    // Scenario 19: Existing workspace data and cursor compatibility after migration 006
    // -------------------------------------------------------------
    test('19. Existing workspace data receives well-defined initial version and supports incremental sync', () async {
      if (!isDbReachable) {
        return reportBlocked('migration compatibility existing data');
      }

      int wsCurrentVersion = 0;
      await adminDbService.pool!.withConnection((conn) async {
        final r = await conn.execute(
          'SELECT current_version FROM workspace_sync_state WHERE workspace_id = \$1',
          parameters: [ws1Id],
        );
        wsCurrentVersion = r.first[0] as int;
      });
      expect(wsCurrentVersion, greaterThan(0));

      // Push an incremental entity
      final incrementalId = uuid.v4();
      final pushRes = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'person',
                'entity_id': incrementalId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': incrementalId,
                  'workspace_id': ws1Id,
                  'name': 'Post Migration Client',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $tokenUser1',
            'content-type': 'application/json',
          },
        ),
      );
      final newVer =
          jsonDecode(
                await pushRes.readAsString(),
              )['accepted'].first['server_version']
              as int;
      expect(newVer, greaterThan(wsCurrentVersion));

      // Client with cursor at wsCurrentVersion gets ONLY the new incremental entity
      final pullRes = await app.handler(
        Request(
          'GET',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=$wsCurrentVersion',
          ),
          headers: {'Authorization': 'Bearer $tokenUser1'},
        ),
      );
      expect(pullRes.statusCode, equals(200));
      final pullData = jsonDecode(await pullRes.readAsString());
      final persons = pullData['entities']['persons'] as List;
      expect(persons.any((p) => p['id'] == incrementalId), isTrue);
      expect(pullData['max_version'], equals(newVer));
    });

    // -------------------------------------------------------------
    // Scenario 20: SEC-VULN-01 - PostgreSQL Sync UPDATE Entity Validation Hardening
    // -------------------------------------------------------------
    test(
      '20. SEC-VULN-01: verifies UPDATE mutations enforce entity validation and atomic rollback in live PostgreSQL',
      () async {
        if (!isDbReachable) {
          return reportBlocked('postgres sync update validation hardening');
        }

        final expenseId = uuid.v4();
        final txnId = uuid.v4();

        // 1. Initial valid shared expense creation
        final initialExpenseRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'shared_expense',
                  'entity_id': expenseId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'id': expenseId,
                    'workspace_id': ws1Id,
                    'description': 'Live DB Dinner',
                    'total_paisa': 10000,
                    'split_method': 'equal',
                    'date': '2026-10-22T18:00:00Z',
                    'participants': [
                      {'person_id': person1Id, 'assigned_share_paisa': 6000},
                      {'person_id': person2Id, 'assigned_share_paisa': 4000},
                    ],
                  },
                },
                {
                  'entity_type': 'transaction',
                  'entity_id': txnId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'id': txnId,
                    'workspace_id': ws1Id,
                    'type': 'expense',
                    'description': 'Live DB Txn',
                    'amount_paisa': 5000,
                    'date': '2026-10-22T10:00:00Z',
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $tokenUser1',
              'content-type': 'application/json',
            },
          ),
        );
        expect(initialExpenseRes.statusCode, equals(200));
        final initData = jsonDecode(await initialExpenseRes.readAsString());
        expect(initData['accepted'].length, equals(2));

        // 2. UPDATE with unreconciled shares (sum is 9000 != 10000)
        final unreconciledRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'shared_expense',
                  'entity_id': expenseId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'description': 'Broken unreconciled update',
                    'total_paisa': 10000,
                    'participants': [
                      {'person_id': person1Id, 'assigned_share_paisa': 5000},
                      {'person_id': person2Id, 'assigned_share_paisa': 4000},
                    ],
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $tokenUser1',
              'content-type': 'application/json',
            },
          ),
        );
        expect(unreconciledRes.statusCode, equals(200));
        final unreconciledData = jsonDecode(
          await unreconciledRes.readAsString(),
        );
        expect(unreconciledData['accepted'], isEmpty);
        expect(unreconciledData['conflicts'].length, equals(1));
        expect(
          unreconciledData['conflicts'].first['resolution'],
          equals('rejected'),
        );

        // Verify PostgreSQL DB was not altered
        await adminDbService.pool!.withConnection((conn) async {
          final r = await conn.execute(
            'SELECT description, total_paisa FROM shared_expenses WHERE id = \$1',
            parameters: [expenseId],
          );
          expect(r.first[0], equals('Live DB Dinner'));
          expect(r.first[1], equals(10000));

          final p = await conn.execute(
            'SELECT person_id, assigned_share_paisa FROM expense_participants WHERE shared_expense_id = \$1 ORDER BY assigned_share_paisa DESC',
            parameters: [expenseId],
          );
          expect(p.length, equals(2));
          expect(p[0][1], equals(6000));
          expect(p[1][1], equals(4000));
        });

        // 3. UPDATE with negative share
        final negativeRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'shared_expense',
                  'entity_id': expenseId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'description': 'Negative share update attempt',
                    'total_paisa': 10000,
                    'participants': [
                      {
                        'person_id': person1Id,
                        'assigned_share_paisa': -1000,
                      },
                      {
                        'person_id': person2Id,
                        'assigned_share_paisa': 11000,
                      },
                    ],
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $tokenUser1',
              'content-type': 'application/json',
            },
          ),
        );
        expect(negativeRes.statusCode, equals(200));
        final negativeData = jsonDecode(await negativeRes.readAsString());
        expect(negativeData['accepted'], isEmpty);
        expect(negativeData['conflicts'].length, equals(1));
        expect(
          negativeData['conflicts'].first['resolution'],
          equals('rejected'),
        );

        // 4. Invalid transaction UPDATE (amount_paisa = 0)
        final invalidTxnRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'transaction',
                  'entity_id': txnId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'amount_paisa': 0,
                    'description': 'Zero amount update',
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $tokenUser1',
              'content-type': 'application/json',
            },
          ),
        );
        expect(invalidTxnRes.statusCode, equals(200));
        final invalidTxnData = jsonDecode(await invalidTxnRes.readAsString());
        expect(invalidTxnData['accepted'], isEmpty);
        expect(invalidTxnData['conflicts'].length, equals(1));
        expect(
          invalidTxnData['conflicts'].first['resolution'],
          equals('rejected'),
        );

        // Verify transaction amount in DB remains 5000
        await adminDbService.pool!.withConnection((conn) async {
          final r = await conn.execute(
            'SELECT amount_paisa FROM ledger_transactions WHERE id = \$1',
            parameters: [txnId],
          );
          expect(r.first[0], equals(5000));
        });

        // 5. Valid shared expense UPDATE
        final validUpdateRes = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'shared_expense',
                  'entity_id': expenseId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'description': 'Legitimate Reconciled Update',
                    'total_paisa': 12000,
                    'participants': [
                      {'person_id': person1Id, 'assigned_share_paisa': 7000},
                      {'person_id': person2Id, 'assigned_share_paisa': 5000},
                    ],
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $tokenUser1',
              'content-type': 'application/json',
            },
          ),
        );
        expect(validUpdateRes.statusCode, equals(200));
        final validUpdateData = jsonDecode(
          await validUpdateRes.readAsString(),
        );
        expect(validUpdateData['conflicts'], isEmpty);
        expect(validUpdateData['accepted'].length, equals(1));

        // Verify PostgreSQL DB has updated fields
        await adminDbService.pool!.withConnection((conn) async {
          final r = await conn.execute(
            'SELECT description, total_paisa FROM shared_expenses WHERE id = \$1',
            parameters: [expenseId],
          );
          expect(r.first[0], equals('Legitimate Reconciled Update'));
          expect(r.first[1], equals(12000));

          final p = await conn.execute(
            'SELECT person_id, assigned_share_paisa FROM expense_participants WHERE shared_expense_id = \$1 ORDER BY assigned_share_paisa DESC',
            parameters: [expenseId],
          );
          expect(p.length, equals(2));
          expect(p[0][1], equals(7000));
          expect(p[1][1], equals(5000));
        });
      },
    );
      test('SEC-VULN-05: Live PostgreSQL WebSocket continuous authorization drops revoked member subscriptions', () async {
      if (!isDbReachable) {
        markTestSkipped('PostgreSQL daemon is not reachable.');
        return;
      }

      final liveWsId = uuid.v4();
      final liveUserId = uuid.v4();
      final liveToken = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: liveUserId,
              email: 'live-ws-user@udharbook.test',
              workspaces: {liveWsId: 'editor'},
            ),
          )
          .accessToken;

      // Seed user, workspace and active membership in PostgreSQL
      await adminDbService.pool!.withConnection((conn) async {
        await conn.execute('''
          INSERT INTO users (id, auth_provider_id, display_name)
          VALUES ('$liveUserId', 'auth-live-ws-$liveUserId', 'Live WS User')
          ON CONFLICT (id) DO NOTHING;
          ''');
        await conn.execute('''
          INSERT INTO workspaces (id, name, owner_id)
          VALUES ('$liveWsId', 'Live WS Workspace', '$user1Id')
          ON CONFLICT (id) DO NOTHING;
          ''');
        await conn.execute('''
          INSERT INTO workspace_memberships (workspace_id, user_id, role, is_active)
          VALUES ('$liveWsId', '$user1Id', 'owner', TRUE),
                 ('$liveWsId', '$liveUserId', 'editor', TRUE)
          ON CONFLICT (workspace_id, user_id) DO UPDATE SET is_active = TRUE;
          ''');
      });

      final server = await shelf_io.serve(app.handler, 'localhost', 0);
      final wsUrl = 'ws://localhost:${server.port}/api/v1/sync/ws';

      try {
        final ws = await WebSocket.connect(wsUrl);
        final stream = ws
            .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
            .asBroadcastStream();

        // Authenticate and subscribe
        ws.add(jsonEncode({'type': 'auth', 'token': liveToken}));
        await stream
            .firstWhere((m) => m['type'] == 'auth_success')
            .timeout(const Duration(seconds: 5));

        ws.add(
          jsonEncode({
            'type': 'subscribe',
            'workspace_ids': [liveWsId],
          }),
        );
        await stream
            .firstWhere((m) => m['type'] == 'subscribed')
            .timeout(const Duration(seconds: 5));

        // 1. Legitimate event while active
        final txnId1 = uuid.v4();
        await app.syncService.push(
          workspaceId: liveWsId,
          actorId: user1Id,
          changes: [
            SyncChange(
              entityType: 'ledger_transactions',
              entityId: txnId1,
              action: 'upsert',
              clientVersion: 1,
              clientTimestamp: DateTime.now(),
              data: {
                'id': txnId1,
                'workspace_id': liveWsId,
                'type': 'expense',
                'description': 'Active Member Transaction',
                'amount_paisa': 1000,
                'date': DateTime.now().toIso8601String(),
                'created_by': user1Id,
              },
            ),
          ],
        );

        final event1 = await stream
            .firstWhere(
              (m) => m['type'] == 'change' && m['entity_id'] == txnId1,
            )
            .timeout(const Duration(seconds: 5));
        expect(event1['entity_id'], equals(txnId1));

        // 2. Revoke membership in PostgreSQL
        await adminDbService.pool!.withConnection((conn) async {
          await conn.execute('''
            UPDATE workspace_memberships
            SET is_active = FALSE
            WHERE workspace_id = '$liveWsId' AND user_id = '$liveUserId';
            ''');
        });

        // 3. Emit change 2 after revocation in database
        final txnId2 = uuid.v4();
        final receivedAfterRevoke = <Map<String, dynamic>>[];
        final sub = stream.listen((m) => receivedAfterRevoke.add(m));

        await app.syncService.push(
          workspaceId: liveWsId,
          actorId: user1Id,
          changes: [
            SyncChange(
              entityType: 'ledger_transactions',
              entityId: txnId2,
              action: 'upsert',
              clientVersion: 1,
              clientTimestamp: DateTime.now(),
              data: {
                'id': txnId2,
                'workspace_id': liveWsId,
                'type': 'expense',
                'description': 'Post-Revocation Confidential Transaction',
                'amount_paisa': 999999,
                'date': DateTime.now().toIso8601String(),
                'created_by': user1Id,
              },
            ),
          ],
        );

        await Future<void>.delayed(const Duration(milliseconds: 200));
        await sub.cancel();

        // Must receive FORBIDDEN error frame
        expect(
          receivedAfterRevoke.any(
            (m) =>
                m['type'] == 'error' &&
                m['code'] == 'FORBIDDEN' &&
                m['workspace_id'] == liveWsId,
          ),
          isTrue,
        );

        // Must NEVER receive txnId2
        expect(
          receivedAfterRevoke.where((m) => m['entity_id'] == txnId2),
          isEmpty,
        );

        await ws.close();
      } finally {
        await server.close(force: true);
      }
    });

    test(
        'FIN-04A: Live PostgreSQL recurring bill push, member upsert conflict update, pull, and version concurrency',
        () async {
      if (!isDbReachable) {
        markTestSkipped('PostgreSQL daemon is not reachable.');
        return;
      }

      final billId = uuid.v4();

      // Reject duplicate person_id in recurring_bill members before PostgreSQL persistence
      final dupReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'recurring_bill',
              'entity_id': billId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': billId,
                'workspace_id': ws1Id,
                'title': 'Duplicate Member Rejected',
                'category': 'rent',
                'total_paisa': 4500000,
                'currency_code': 'PKR',
                'frequency': 'monthly',
                'due_day': 5,
                'next_due_date': '2026-12-05',
                'members': [
                  {
                    'person_id': person1Id,
                    'share_paisa': 2250000,
                    'currency_code': 'PKR',
                    'is_paid': false,
                  },
                  {
                    'person_id': person1Id,
                    'share_paisa': 2250000,
                    'currency_code': 'PKR',
                    'is_paid': true,
                  },
                ],
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $tokenUser1',
          'content-type': 'application/json',
        },
      );
      final dupRes = await app.handler(dupReq);
      expect(dupRes.statusCode, equals(200));
      final dupBody = jsonDecode(await dupRes.readAsString());
      expect(dupBody['accepted'], isEmpty);
      expect(dupBody['conflicts'].length, equals(1));
      expect(dupBody['conflicts'].first['resolution'], equals('rejected'));

      final pushReq1 = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'recurring_bill',
              'entity_id': billId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': billId,
                'workspace_id': ws1Id,
                'title': 'PG Recurring Rent',
                'category': 'rent',
                'total_paisa': 4500000,
                'currency_code': 'PKR',
                'frequency': 'monthly',
                'due_day': 5,
                'next_due_date': '2026-12-05',
                'created_at': '2026-11-20T09:00:00.000Z',
                'members': [
                  {
                    'person_id': person1Id,
                    'share_paisa': 2250000,
                    'currency_code': 'PKR',
                    'is_paid': true,
                    'paid_date': '2026-11-22T12:00:00.000Z',
                    'payment_method': 'bankTransfer',
                    'reference_note': 'Raast Ref #100',
                  },
                  {
                    'person_id': person2Id,
                    'share_paisa': 2250000,
                    'currency_code': 'PKR',
                    'is_paid': false,
                  },
                ],
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $tokenUser1',
          'content-type': 'application/json',
        },
      );

      final res1 = await app.handler(pushReq1);
      expect(res1.statusCode, equals(200));
      final body1 = jsonDecode(await res1.readAsString());
      expect(body1['conflicts'], isEmpty);
      expect(body1['accepted'].first['new_version'], equals(1));

      // Verify ON CONFLICT DO UPDATE preserved paid_date, payment_method, reference_note, share_paisa
      await adminDbService.pool!.withConnection((conn) async {
        final mRows = await conn.execute(
          '''
          SELECT share_paisa, currency_code, is_paid, paid_date, payment_method, reference_note
          FROM recurring_bill_members
          WHERE bill_id = \$1 AND person_id = \$2
          ''',
          parameters: [billId, person1Id],
        );
        expect(mRows.length, equals(1));
        expect(mRows.first[0], equals(2250000));
        expect(mRows.first[1], equals('PKR'));
        expect(mRows.first[2], isTrue);
        expect(mRows.first[3], isNotNull);
        expect(mRows.first[4], equals('bankTransfer'));
        expect(mRows.first[5], equals('Raast Ref #100'));
      });

      // Push member payment update (version 1 -> 2)
      final pushReq2 = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'recurring_bills',
              'entity_id': billId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': billId,
                'workspace_id': ws1Id,
                'title': 'PG Recurring Rent',
                'category': 'rent',
                'total_paisa': 4500000,
                'currency_code': 'PKR',
                'frequency': 'monthly',
                'due_day': 5,
                'next_due_date': '2026-12-05T00:00:00.000Z',
                'members': [
                  {
                    'person_id': person1Id,
                    'share_paisa': 2250000,
                    'currency_code': 'PKR',
                    'is_paid': true,
                    'paid_date': '2026-11-22T12:00:00.000Z',
                    'payment_method': 'bankTransfer',
                    'reference_note': 'Raast Ref #100',
                  },
                  {
                    'person_id': person2Id,
                    'share_paisa': 2250000,
                    'currency_code': 'PKR',
                    'is_paid': true,
                    'paid_date': '2026-11-23T15:00:00.000Z',
                    'payment_method': 'cash',
                    'reference_note': 'Cash settled',
                  },
                ],
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $tokenUser1',
          'content-type': 'application/json',
        },
      );

      final res2 = await app.handler(pushReq2);
      expect(res2.statusCode, equals(200));
      final body2 = jsonDecode(await res2.readAsString());
      expect(body2['conflicts'], isEmpty);
      expect(body2['accepted'].first['new_version'], equals(2));

      // Pull from PostgreSQL and inspect full bill payload
      final pullRes = await app.handler(
        Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/pull?since_version=0'),
          headers: {'Authorization': 'Bearer $tokenUser1'},
        ),
      );
      expect(pullRes.statusCode, equals(200));
      final pullBody = jsonDecode(await pullRes.readAsString());
      final bills = (pullBody['entities']['recurring_bills'] as List)
          .where((b) => b['id'] == billId)
          .toList();
      expect(bills.length, equals(1));
      expect(bills.first['version'], equals(2));
      expect((bills.first['members'] as List).length, equals(2));
      expect(bills.first['created_at'], isNotNull);
    });

    test('Phase 4R: linked ledger_transaction and shared_expense persist atomically in dependency order without FK rejection', () async {
      final txId = uuid.v4();
      final expId = uuid.v4();
      final pushReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$ws1Id/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'transaction',
              'entity_id': txId,
              'action': 'upsert',
              'client_version': 1,
              'client_timestamp': '2026-12-25T08:00:00.000Z',
              'data': {
                'id': txId,
                'workspace_id': ws1Id,
                'type': 'sharedExpense',
                'description': 'Phase 4R Linked Dinner',
                'amount_paisa': 12345,
                'currency_code': 'PKR',
                'date': '2026-12-25T08:00:00.000Z',
                'status': 'confirmed',
                'parties': [
                  {
                    'person_id': person1Id,
                    'role': 'payer',
                    'amount_paisa': 12345,
                    'currency_code': 'PKR',
                  },
                ],
              },
            },
            {
              'entity_type': 'shared_expense',
              'entity_id': expId,
              'action': 'upsert',
              'client_version': 1,
              'client_timestamp': '2026-12-25T08:00:00.000001Z',
              'data': {
                'id': expId,
                'workspace_id': ws1Id,
                'transaction_id': txId,
                'description': 'Phase 4R Linked Dinner',
                'total_paisa': 12345,
                'currency_code': 'PKR',
                'split_method': 'equal',
                'date': '2026-12-25T08:00:00.000Z',
                'participants': [
                  {
                    'person_id': person1Id,
                    'assigned_share_paisa': 12345,
                    'actual_contribution_paisa': 12345,
                    'currency_code': 'PKR',
                  },
                ],
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $tokenUser1',
          'content-type': 'application/json',
        },
      );

      final res = await app.handler(pushReq);
      expect(res.statusCode, equals(200));
      final body = jsonDecode(await res.readAsString());
      expect(body['conflicts'], isEmpty);
      expect(body['accepted'], hasLength(2));
    });
  });
}
