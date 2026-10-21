import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:server/auth/jwt_service.dart';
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
      expect(res.conflictFields?['amount_paisa']['rule'], equals('server_wins_financial'));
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
    late Handler handler;
    late String accessToken;
    final workspaceId = uuid.v4();

    setUp(() async {
      final app = ServerApp.create();
      handler = app.handler;

      final tokenPair = app.jwtService.generateTokenPair(JwtUserClaims(
        userId: 'sync-tester-uuid',
        email: 'sync@udharbook.app',
        workspaces: {workspaceId: 'owner'},
      ));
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
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=0'),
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
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=$maxVer'),
        headers: {'Authorization': 'Bearer $accessToken'},
      );

      final emptyPullRes = await handler(emptyPullReq);
      final emptyData = jsonDecode(await emptyPullRes.readAsString());
      final emptyTxns = emptyData['entities']['transactions'] as List;
      expect(emptyTxns.length, equals(0));
    });
  });
}
