import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/conflict_resolver.dart';
import 'package:server/sync/sync_models.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

void main() {
  const uuid = Uuid();

  group('Sync Conflict Resolver', () {
    test('clean match advances version without conflicts', () {
      final change = SyncChange(
        entityType: 'transaction',
        entityId: uuid.v4(),
        action: 'upsert',
        clientVersion: 1,
        data: {'description': 'Lunch', 'amount_paisa': 50000},
        clientTimestamp: DateTime.now(),
      );

      final serverState = {
        'id': change.entityId,
        'version': 1,
        'description': 'Lunch',
        'amount_paisa': 50000,
        'is_deleted': false,
      };

      final res = ConflictResolver.resolve(
        clientChange: change,
        serverState: serverState,
        currentServerVersion: 5,
      );

      expect(res.type, equals(ResolutionType.accepted));
      expect(res.finalData['version'], equals(2));
    });

    test('field-level merge allows low-risk metadata changes', () {
      final change = SyncChange(
        entityType: 'transaction',
        entityId: uuid.v4(),
        action: 'upsert',
        clientVersion: 1, // Mismatched (server is at version 2)
        data: {'description': 'Updated Note', 'notes': 'New bill reference'},
        clientTimestamp: DateTime.now(),
      );

      final serverState = {
        'id': change.entityId,
        'version': 2,
        'description': 'Old Note',
        'amount_paisa': 100000,
        'is_deleted': false,
      };

      final res = ConflictResolver.resolve(
        clientChange: change,
        serverState: serverState,
        currentServerVersion: 8,
      );

      expect(res.type, equals(ResolutionType.merged));
      expect(res.finalData['description'], equals('Updated Note'));
      expect(res.finalData['notes'], equals('New bill reference'));
      expect(res.finalData['amount_paisa'], equals(100000));
    });

    test('financial amount conflict enforces Server-Wins unconditionally', () {
      final change = SyncChange(
        entityType: 'transaction',
        entityId: uuid.v4(),
        action: 'upsert',
        clientVersion: 1, // Mismatch
        data: {'amount_paisa': 999999}, // Client tries to change amount
        clientTimestamp: DateTime.now(),
      );

      final serverState = {
        'id': change.entityId,
        'version': 2,
        'amount_paisa': 50000, // Server authoritative amount
        'is_deleted': false,
      };

      final res = ConflictResolver.resolve(
        clientChange: change,
        serverState: serverState,
        currentServerVersion: 9,
      );

      expect(res.type, equals(ResolutionType.serverWins));
      expect(res.finalData['amount_paisa'], equals(50000));
      expect(res.conflictFields?['amount_paisa'], isNotNull);
      expect(
        res.conflictFields?['amount_paisa']['rule'],
        equals('server_wins_financial'),
      );
    });

    test('delete wins if entity was deleted on server', () {
      final change = SyncChange(
        entityType: 'transaction',
        entityId: uuid.v4(),
        action: 'upsert',
        clientVersion: 1,
        data: {'description': 'Zombie resurrection attempt'},
        clientTimestamp: DateTime.now(),
      );

      final serverState = {
        'id': change.entityId,
        'version': 3,
        'is_deleted': true,
      };

      final res = ConflictResolver.resolve(
        clientChange: change,
        serverState: serverState,
        currentServerVersion: 12,
      );

      expect(res.type, equals(ResolutionType.rejected));
      expect(res.reason, contains('deleted'));
    });
  });

  group('Sync Endpoints (Pull & Push)', () {
    late ServerApp app;
    late Handler handler;
    late String accessToken;
    final workspaceId = uuid.v4();

    setUp(() async {
      app = ServerApp.create();
      handler = app.handler;

      final tokenPair = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'sync-tester-uuid',
          email: 'sync@udharbook.app',
          workspaces: {workspaceId: 'owner'},
        ),
      );
      accessToken = tokenPair.accessToken;
    });

    test('Push new transactions then pull with cursor', () async {
      final txn1Id = uuid.v4();
      final txn2Id = uuid.v4();

      // 1. Push 2 transactions
      final pushReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'transaction',
              'entity_id': txn1Id,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': txn1Id,
                'workspace_id': workspaceId,
                'type': 'expense',
                'description': 'Push Item 1',
                'amount_paisa': 20000,
                'date': '2026-10-19T10:00:00Z',
              },
            },
            {
              'entity_type': 'transaction',
              'entity_id': txn2Id,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': txn2Id,
                'workspace_id': workspaceId,
                'type': 'income',
                'description': 'Push Item 2',
                'amount_paisa': 45000,
                'date': '2026-10-19T11:00:00Z',
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );

      final pushRes = await handler(pushReq);
      expect(pushRes.statusCode, equals(200));

      final pushData = jsonDecode(await pushRes.readAsString());
      expect(pushData['accepted'].length, equals(2));
      final maxVer = pushData['accepted'].last['server_version'] as int;

      // 2. Pull with since_version = 0 -> gets both items
      final pullReq = Request(
        'GET',
        Uri.parse(
          'http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=0',
        ),
        headers: {'Authorization': 'Bearer $accessToken'},
      );

      final pullRes = await handler(pullReq);
      expect(pullRes.statusCode, equals(200));

      final pullData = jsonDecode(await pullRes.readAsString());
      final txns = pullData['entities']['transactions'] as List;
      expect(txns.length, equals(2));

      // 3. Pull with since_version = maxVer -> gets 0 new items
      final emptyPullReq = Request(
        'GET',
        Uri.parse(
          'http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=$maxVer',
        ),
        headers: {'Authorization': 'Bearer $accessToken'},
      );

      final emptyPullRes = await handler(emptyPullReq);
      final emptyData = jsonDecode(await emptyPullRes.readAsString());
      final emptyTxns = emptyData['entities']['transactions'] as List;
      expect(emptyTxns.length, equals(0));
    });

    test(
      'Push rejects structurally invalid entity with rejected conflict',
      () async {
        final invalidTxnId = uuid.v4();
        final pushReq = Request(
          'POST',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$workspaceId/sync/push',
          ),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': invalidTxnId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': invalidTxnId,
                  'workspace_id': workspaceId,
                  'description': 'Zero amount is invalid',
                  'amount_paisa': 0, // Illegal
                  'date': '2026-10-19T10:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'content-type': 'application/json',
          },
        );

        final res = await handler(pushReq);
        expect(res.statusCode, equals(200));

        final data = jsonDecode(await res.readAsString());
        expect(data['accepted'], isEmpty);
        expect(data['conflicts'].length, equals(1));
        expect(data['conflicts'].first['resolution'], equals('rejected'));
      },
    );

    test('Push supports idempotent retries without duplicating or incrementing versions', () async {
      final txnId = uuid.v4();
      final changePayload = {
        'changes': [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': txnId,
              'workspace_id': workspaceId,
              'type': 'expense',
              'description': 'Idempotent Item',
              'amount_paisa': 12000,
              'date': '2026-10-19T10:00:00Z',
            },
          },
        ],
      };

      // Push initial
      final req1 = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/push'),
        body: jsonEncode(changePayload),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );
      final res1 = await handler(req1);
      final data1 = jsonDecode(await res1.readAsString());
      expect(data1['accepted'].length, equals(1));
      final ver1 = data1['accepted'].first['new_version'];

      // Retry identical push
      final req2 = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/push'),
        body: jsonEncode(changePayload),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );
      final res2 = await handler(req2);
      final data2 = jsonDecode(await res2.readAsString());
      expect(data2['accepted'].length, equals(1));
      expect(
        data2['accepted'].first['new_version'],
        equals(ver1),
        reason: 'Version must not increment on idempotent retry',
      );
    });

    test('Multi-entity push rolls back atomically when any mutation is invalid (SEC-04)', () async {
      final validId = uuid.v4();
      final invalidId = 'not-a-uuid';

      final pushReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'transaction',
              'entity_id': validId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': validId,
                'workspace_id': workspaceId,
                'type': 'expense',
                'description': 'Valid Item in Batch',
                'amount_paisa': 33000,
                'date': '2026-10-19T10:00:00Z',
              },
            },
            {
              'entity_type': 'transaction',
              'entity_id': invalidId,
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': invalidId,
                'workspace_id': workspaceId,
                'type': 'expense',
                'description': 'Malformed UUID in Batch',
                'amount_paisa': 10000,
                'date': '2026-10-19T10:00:00Z',
              },
            },
          ],
        }),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );

      final res = await handler(pushReq);
      expect(res.statusCode, equals(200));

      final data = jsonDecode(await res.readAsString());
      // Under SEC-04 atomic batch semantics: zero partial commits
      expect(data['accepted'], isEmpty);
      expect(data['conflicts'].length, equals(1));
      expect(data['conflicts'].first['entity_id'], equals(invalidId));
      expect(data['conflicts'].first['resolution'], equals('rejected'));
      // Valid mutation is reported in rolled_back so the client retains it in queue
      expect(data['rolled_back'], equals([validId]));

      // Verify validId was NOT committed or saved
      final pullReq = Request(
        'GET',
        Uri.parse(
          'http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=0',
        ),
        headers: {'Authorization': 'Bearer $accessToken'},
      );
      final pullRes = await handler(pullReq);
      final pullData = jsonDecode(await pullRes.readAsString());
      final txns = (pullData['entities']['transactions'] as List)
          .where((t) => t['id'] == validId)
          .toList();
      expect(txns, isEmpty);
    });

    test('Push soft-delete persists tombstone and pull returns deleted state', () async {
      final txnId = uuid.v4();

      // Create transaction
      await handler(
        Request(
          'POST',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$workspaceId/sync/push',
          ),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': txnId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': txnId,
                  'workspace_id': workspaceId,
                  'type': 'income',
                  'description': 'To be deleted',
                  'amount_paisa': 77000,
                  'date': '2026-10-19T10:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'content-type': 'application/json',
          },
        ),
      );

      // Push delete action
      final delRes = await handler(
        Request(
          'POST',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$workspaceId/sync/push',
          ),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'transaction',
                'entity_id': txnId,
                'action': 'delete',
                'client_version': 1,
                'data': {'id': txnId, 'workspace_id': workspaceId},
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'content-type': 'application/json',
          },
        ),
      );
      expect(delRes.statusCode, equals(200));

      // Pull and verify tombstone
      final pullRes = await handler(
        Request(
          'GET',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=0',
          ),
          headers: {'Authorization': 'Bearer $accessToken'},
        ),
      );
      final pullData = jsonDecode(await pullRes.readAsString());
      final txns = (pullData['entities']['transactions'] as List)
          .where((t) => t['id'] == txnId)
          .toList();
      expect(txns.length, equals(1));
      expect(txns.first['is_deleted'], isTrue);
    });

    test('Multi-table cursor pagination traverses across entity tables without data loss', () async {
      final person1Id = uuid.v4();
      final person2Id = uuid.v4();
      final txn1Id = uuid.v4();
      final txn2Id = uuid.v4();

      // Push 2 persons and 2 transactions in sequence
      final pushRes = await handler(
        Request(
          'POST',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$workspaceId/sync/push',
          ),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'person',
                'entity_id': person1Id,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': person1Id,
                  'workspace_id': workspaceId,
                  'name': 'Alice',
                },
              },
              {
                'entity_type': 'person',
                'entity_id': person2Id,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': person2Id,
                  'workspace_id': workspaceId,
                  'name': 'Bob',
                },
              },
              {
                'entity_type': 'transaction',
                'entity_id': txn1Id,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': txn1Id,
                  'workspace_id': workspaceId,
                  'type': 'expense',
                  'description': 'Tx 1',
                  'amount_paisa': 1000,
                  'date': '2026-10-20T10:00:00Z',
                },
              },
              {
                'entity_type': 'transaction',
                'entity_id': txn2Id,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': txn2Id,
                  'workspace_id': workspaceId,
                  'type': 'expense',
                  'description': 'Tx 2',
                  'amount_paisa': 2000,
                  'date': '2026-10-20T11:00:00Z',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'content-type': 'application/json',
          },
        ),
      );
      expect(pushRes.statusCode, equals(200));

      // Pull with page size limit = 2
      final collectedPersons = <String>[];
      final collectedTxns = <String>[];
      int cursor = 0;
      bool hasMore = true;
      int iterations = 0;

      while (hasMore && iterations < 10) {
        iterations++;
        final pageRes = await handler(
          Request(
            'GET',
            Uri.parse(
              'http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=$cursor&limit=2',
            ),
            headers: {'Authorization': 'Bearer $accessToken'},
          ),
        );
        expect(pageRes.statusCode, equals(200));
        final pageData = jsonDecode(await pageRes.readAsString());
        final pList = pageData['entities']['persons'] as List;
        final tList = pageData['entities']['transactions'] as List;

        for (final p in pList) {
          collectedPersons.add(p['id'].toString());
        }
        for (final t in tList) {
          collectedTxns.add(t['id'].toString());
        }

        hasMore = pageData['has_more'] as bool;
        cursor = pageData['max_version'] as int;
      }

      // Verify all 4 items were retrieved without skips or omissions
      expect(collectedPersons, containsAll([person1Id, person2Id]));
      expect(collectedTxns, containsAll([txn1Id, txn2Id]));
    });

    test('Pull pagination with records sharing server_version retrieves all records across pages without omission (SEC-03)', () async {
      final tieWsId = uuid.v4();
      final syncSvc = app.syncService;

      // Generate 5 sorted UUIDs
      final ids = List.generate(5, (i) => uuid.v4())..sort();

      // Push all 5 entities into in-memory storage
      for (final id in ids) {
        final res = await syncSvc.push(
          workspaceId: tieWsId,
          actorId: 'test-user',
          changes: [
            SyncChange(
              entityType: 'transaction',
              entityId: id,
              action: 'upsert',
              clientVersion: 1,
              data: {
                'id': id,
                'workspace_id': tieWsId,
                'type': 'expense',
                'description': 'Tie item $id',
                'amount_paisa': 1000,
                'date': '2026-10-26T10:00:00Z',
              },
              clientTimestamp: DateTime.now(),
            ),
          ],
        );
        expect(res.accepted.length, equals(1));
      }

      // Simulate a tie group by artificially assigning identical server_version = 1
      for (final id in ids) {
        final key = 'transaction:$id';
        syncSvc.inMemoryEntities[key]!['server_version'] = 1;
      }

      // Paginate through the tie group with limit = 2 (< 5)
      final collectedIds = <String>[];
      int sinceVersion = 0;
      String? afterId;
      bool hasMore = true;
      int pageCount = 0;

      while (hasMore && pageCount < 10) {
        pageCount++;
        final pullRes = await syncSvc.pull(
          workspaceId: tieWsId,
          sinceVersion: sinceVersion,
          afterId: afterId,
          limit: 2,
        );

        final txList = pullRes.entities['transactions'] ?? [];
        for (final tx in txList) {
          collectedIds.add(tx['id'] as String);
        }

        hasMore = pullRes.hasMore;
        sinceVersion = pullRes.maxVersion;
        afterId = pullRes.nextCursorId;
      }

      // Verify:
      // 1. All 5 records were retrieved without omission
      expect(collectedIds.length, equals(5));
      expect(collectedIds, equals(ids));
      // 2. Exactly 3 pages were consumed (2 + 2 + 1)
      expect(pageCount, equals(3));
      // 3. No duplicates
      expect(collectedIds.toSet().length, equals(5));
    });

    test('Multi-entity push atomic rollback on malformed entity leaves zero in-memory changes (SEC-04)', () async {
      final rollbackWsId = uuid.v4();
      final syncSvc = app.syncService;
      final validId1 = uuid.v4();
      final validId2 = uuid.v4();
      final invalidId = 'not-a-valid-uuid-v4';

      final res = await syncSvc.push(
        workspaceId: rollbackWsId,
        actorId: 'test-user',
        changes: [
          SyncChange(
            entityType: 'transaction',
            entityId: validId1,
            action: 'upsert',
            clientVersion: 1,
            data: {
              'id': validId1,
              'workspace_id': rollbackWsId,
              'type': 'expense',
              'description': 'Valid Item 1',
              'amount_paisa': 5000,
              'date': '2026-10-26T10:00:00Z',
            },
            clientTimestamp: DateTime.now(),
          ),
          SyncChange(
            entityType: 'transaction',
            entityId: invalidId,
            action: 'upsert',
            clientVersion: 1,
            data: {
              'id': invalidId,
              'workspace_id': rollbackWsId,
              'type': 'expense',
              'description': 'Invalid Item',
              'amount_paisa': 1000,
              'date': '2026-10-26T10:00:00Z',
            },
            clientTimestamp: DateTime.now(),
          ),
          SyncChange(
            entityType: 'transaction',
            entityId: validId2,
            action: 'upsert',
            clientVersion: 1,
            data: {
              'id': validId2,
              'workspace_id': rollbackWsId,
              'type': 'expense',
              'description': 'Valid Item 2',
              'amount_paisa': 7500,
              'date': '2026-10-26T10:00:00Z',
            },
            clientTimestamp: DateTime.now(),
          ),
        ],
      );

      // Entire batch must be rolled back: accepted is empty
      expect(res.accepted, isEmpty);
      expect(res.conflicts.length, equals(1));
      expect(res.conflicts.first.entityId, equals(invalidId));
      expect(res.conflicts.first.resolution, equals('rejected'));
      // Valid mutations are tracked in rolledBack
      expect(res.rolledBack, equals([validId1, validId2]));

      // Verify storage contains zero entities from the batch
      expect(
        syncSvc.inMemoryEntities.containsKey('transaction:$validId1'),
        isFalse,
      );
      expect(
        syncSvc.inMemoryEntities.containsKey('transaction:$validId2'),
        isFalse,
      );
      expect(
        syncSvc.inMemoryEntities.containsKey('transaction:$invalidId'),
        isFalse,
      );
    });

    test('Production mode rejects sync pull and push with HTTP 503 when database is unavailable', () async {
      final prodConfig = EnvConfig(
        host: '127.0.0.1',
        port: 8080,
        dbHost: '127.0.0.1',
        dbPort: 5432,
        dbName: 'udharbook_prod',
        dbUser: 'prod_user',
        dbPassword: 'prod_password',
        dbSsl: false,
        jwtSecret: 'super-secret-jwt-key-for-prod-environment-32b',
        refreshSecret: 'super-secret-refresh-key-for-prod-environment-32',
        firebaseProjectId: 'udharbook-prod',
        environment: 'production',
      );

      final prodApp = ServerApp.create(prodConfig);
      final prodHandler = prodApp.handler;

      final prodToken = prodApp.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'prod-user-uuid',
              email: 'prod@udharbook.app',
              workspaces: {workspaceId: 'owner'},
            ),
          )
          .accessToken;

      // Pull should fail closed with 503
      final pullRes = await prodHandler(
        Request(
          'GET',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=0',
          ),
          headers: {'Authorization': 'Bearer $prodToken'},
        ),
      );
      expect(pullRes.statusCode, equals(503));
      final pullErr = jsonDecode(await pullRes.readAsString());
      expect(pullErr['error']['code'], equals('SERVICE_UNAVAILABLE'));

      // Push should fail closed with 503
      final pushRes = await prodHandler(
        Request(
          'POST',
          Uri.parse(
            'http://localhost/api/v1/workspaces/$workspaceId/sync/push',
          ),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'person',
                'entity_id': uuid.v4(),
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  'id': uuid.v4(),
                  'workspace_id': workspaceId,
                  'name': 'FailClosed',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $prodToken',
            'content-type': 'application/json',
          },
        ),
      );
      expect(pushRes.statusCode, equals(503));
      final pushErr = jsonDecode(await pushRes.readAsString());
      expect(pushErr['error']['code'], equals('SERVICE_UNAVAILABLE'));
    });

    test(
      'Empty or whitespace optional UUID foreign keys do not cause crash',
      () async {
        final txnId = uuid.v4();
        final pushRes = await handler(
          Request(
            'POST',
            Uri.parse(
              'http://localhost/api/v1/workspaces/$workspaceId/sync/push',
            ),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': 'transaction',
                  'entity_id': txnId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'id': txnId,
                    'workspace_id': workspaceId,
                    'type': 'expense',
                    'description':
                        'Transaction with whitespace related_transaction_id',
                    'amount_paisa': 5000,
                    'date': '2026-10-20T10:00:00Z',
                    'related_transaction_id': '   ',
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $accessToken',
              'content-type': 'application/json',
            },
          ),
        );
        expect(pushRes.statusCode, equals(200));
        final pushData = jsonDecode(await pushRes.readAsString());
        expect(pushData['accepted'].length, equals(1));
      },
    );
  });
}
