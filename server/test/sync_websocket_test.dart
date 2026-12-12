import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/rbac/roles.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/sync_models.dart';
import 'package:server/sync/sync_service.dart';
import 'package:server/sync/sync_websocket_handler.dart';

void main() {
  group('SEC-VULN-05: WebSocket Authorization Lifecycle & Continuous Enforcement', () {
    const uuid = Uuid();
    late EnvConfig config;
    late JwtService jwtService;
    late ServerApp app;
    late dynamic serverInstance;
    late String wsUrl;
    late SyncService syncService;
    late RbacGuard rbacGuard;
    late SyncWebSocketHandler wsHandler;

    final userA = uuid.v4();
    final userB = uuid.v4();
    final userC = uuid.v4();
    final wsA = uuid.v4();
    final wsB = uuid.v4();

    late String tokenUserA;
    late String tokenUserB;
    late String tokenUserC;

    setUpAll(() async {
      config = EnvConfig(
        host: 'localhost',
        port: 0,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: '',
        dbSsl: false,
        jwtSecret: 'test-jwt-secret-key-32-chars-ws-test!!',
        refreshSecret: 'test-refresh-secret-key-32-chars-ws!',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
        trustedProxies: ['127.0.0.1', '::1'],
        corsAllowedOrigins: ['https://app.udharbook.app'],
      );

      app = ServerApp.create(config);
      jwtService = app.jwtService;
      syncService = app.syncService;
      rbacGuard = app.rbacGuard;
      wsHandler = app.webSocketHandler;

      // Seed memberships in RbacGuard
      // User A -> wsA (owner)
      rbacGuard.addMembership(wsA, userA, WorkspaceRole.owner);
      // User B -> wsA (editor) and wsB (owner)
      rbacGuard.addMembership(wsA, userB, WorkspaceRole.editor);
      rbacGuard.addMembership(wsB, userB, WorkspaceRole.owner);
      // User C -> wsB (viewer)
      rbacGuard.addMembership(wsB, userC, WorkspaceRole.viewer);

      tokenUserA = jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: userA,
              email: 'userA@udharbook.test',
              workspaces: {wsA: 'owner'},
            ),
          )
          .accessToken;

      tokenUserB = jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: userB,
              email: 'userB@udharbook.test',
              workspaces: {wsA: 'editor', wsB: 'owner'},
            ),
          )
          .accessToken;

      tokenUserC = jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: userC,
              email: 'userC@udharbook.test',
              workspaces: {wsB: 'viewer'},
            ),
          )
          .accessToken;

      serverInstance = await shelf_io.serve(app.handler, 'localhost', 0);
      wsUrl = 'ws://localhost:${serverInstance.port}/api/v1/sync/ws';
    });

    tearDownAll(() async {
      await serverInstance.close(force: true);
      wsHandler.dispose();
      syncService.dispose();
    });

    test('1. Authorized workspace member can subscribe and receive legitimate sync events', () async {
      final ws = await WebSocket.connect(wsUrl);
      final stream = ws
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      // Authenticate
      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserA}));
      final authResp = await stream.firstWhere(
        (m) => m['type'] == 'auth_success',
      );
      expect(authResp['user_id'], equals(userA));

      // Subscribe to wsA
      ws.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA],
        }),
      );
      final subResp = await stream.firstWhere((m) => m['type'] == 'subscribed');
      expect(subResp['workspace_ids'], contains(wsA));

      // Emit change in wsA via push
      final changeId = uuid.v4();
      await syncService.push(
        workspaceId: wsA,
        actorId: userA,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: changeId,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': changeId, 'name': 'Alice in WS-A'},
          ),
        ],
      );

      // Verify event received
      final eventResp = await stream.firstWhere(
        (m) => m['type'] == 'change' && m['entity_id'] == changeId,
      );
      expect(eventResp['workspace_id'], equals(wsA));
      expect(eventResp['entity_type'], equals('persons'));
      expect(eventResp['event_id'], isNotNull);

      await ws.close();
    });

    test('2. Revoked member stops receiving events on an ALREADY ESTABLISHED subscription (SEC-VULN-05 Core)', () async {
      // Connect as User B (currently member of wsA)
      final ws = await WebSocket.connect(wsUrl);
      final stream = ws
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserB}));
      await stream.firstWhere((m) => m['type'] == 'auth_success');

      ws.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA],
        }),
      );
      await stream.firstWhere((m) => m['type'] == 'subscribed');

      // 1. Send legitimate event 1 while still authorized -> User B receives it
      final changeId1 = uuid.v4();
      await syncService.push(
        workspaceId: wsA,
        actorId: userA,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: changeId1,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': changeId1, 'name': 'Before Revocation'},
          ),
        ],
      );

      final event1 = await stream.firstWhere(
        (m) => m['type'] == 'change' && m['entity_id'] == changeId1,
      );
      expect(event1['entity_id'], equals(changeId1));

      // 2. Revoke User B from wsA in authoritative RBAC
      rbacGuard.revokeMembership(wsA, userB);
      expect(rbacGuard.isRevoked(wsA, userB), isTrue);

      // 3. Emit change 2 in wsA (contains sensitive data)
      final changeId2 = uuid.v4();
      await syncService.push(
        workspaceId: wsA,
        actorId: userA,
        changes: [
          SyncChange(
            entityType: 'ledger_transactions',
            entityId: changeId2,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {
              'id': changeId2,
              'type': 'expense',
              'amount_paisa': 500000,
              'description': 'Confidential Financial Transaction',
              'date': DateTime.now().toUtc().toIso8601String(),
            },
          ),
        ],
      );

      // 4. Verify User B receives FORBIDDEN error and DOES NOT receive changeId2
      final receivedMessages = <Map<String, dynamic>>[];
      final sub = stream.listen((msg) => receivedMessages.add(msg));

      // Wait a moment for dispatch cycle
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await sub.cancel();

      // Ensure FORBIDDEN was received
      final forbiddenMsg = receivedMessages.firstWhere(
        (m) => m['type'] == 'error' && m['code'] == 'FORBIDDEN',
        orElse: () => {},
      );
      expect(forbiddenMsg['code'], equals('FORBIDDEN'));
      expect(forbiddenMsg['workspace_id'], equals(wsA));

      // Ensure confidential transaction changeId2 was NEVER received by User B
      final leakedEvents = receivedMessages.where(
        (m) => m['entity_id'] == changeId2,
      );
      expect(
        leakedEvents,
        isEmpty,
        reason: 'Revoked member must never receive workspace events!',
      );

      // 5. Subsequent event 3 in wsA -> User B is already evicted, receives nothing
      final changeId3 = uuid.v4();
      final subsequentMessages = <Map<String, dynamic>>[];
      final sub3 = stream.listen((msg) => subsequentMessages.add(msg));

      await syncService.push(
        workspaceId: wsA,
        actorId: userA,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: changeId3,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': changeId3, 'name': 'Subsequent Event'},
          ),
        ],
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      await sub3.cancel();

      expect(
        subsequentMessages.where((m) => m['entity_id'] == changeId3),
        isEmpty,
        reason: 'Evicted client must receive nothing for revoked workspace',
      );

      await ws.close();
    });

    test('3. User cannot subscribe to unauthorized workspace (cross-workspace subscription rejected)', () async {
      final ws = await WebSocket.connect(wsUrl);
      final stream = ws
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      // User C only has access to wsB
      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserC}));
      await stream.firstWhere((m) => m['type'] == 'auth_success');

      // Attempt to subscribe to wsA (which User C does NOT belong to)
      ws.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA],
        }),
      );
      final resp = await stream.firstWhere((m) => m['type'] == 'error');

      expect(resp['code'], equals('FORBIDDEN'));
      expect(resp['denied_workspaces'], contains(wsA));

      // Push event to wsA -> User C should not receive it
      final changeId = uuid.v4();
      final received = <Map<String, dynamic>>[];
      final sub = stream.listen((m) => received.add(m));

      await syncService.push(
        workspaceId: wsA,
        actorId: userA,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: changeId,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': changeId, 'name': 'Secret wsA Person'},
          ),
        ],
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      await sub.cancel();

      expect(received.where((m) => m['entity_id'] == changeId), isEmpty);
      await ws.close();
    });

    test('4. Multiple workspace subscriptions remain properly isolated when one is revoked', () async {
      // Re-grant User B to wsA and wsB
      rbacGuard.addMembership(wsA, userB, WorkspaceRole.editor);
      rbacGuard.addMembership(wsB, userB, WorkspaceRole.owner);

      final ws = await WebSocket.connect(wsUrl);
      final stream = ws
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserB}));
      await stream.firstWhere((m) => m['type'] == 'auth_success');

      // Subscribe to both wsA and wsB
      ws.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA, wsB],
        }),
      );
      final subResp = await stream.firstWhere((m) => m['type'] == 'subscribed');
      expect(subResp['workspace_ids'], containsAll([wsA, wsB]));

      // Revoke User B from wsA ONLY, keeping wsB active
      rbacGuard.revokeMembership(wsA, userB);

      final received = <Map<String, dynamic>>[];
      final sub = stream.listen((m) => received.add(m));

      // Emit event in wsB (should be delivered)
      final wsBChangeId = uuid.v4();
      await syncService.push(
        workspaceId: wsB,
        actorId: userB,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: wsBChangeId,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': wsBChangeId, 'name': 'Valid wsB Person'},
          ),
        ],
      );

      // Emit event in wsA (should be blocked and wsA evicted)
      final wsAChangeId = uuid.v4();
      await syncService.push(
        workspaceId: wsA,
        actorId: userA,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: wsAChangeId,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': wsAChangeId, 'name': 'Secret wsA Person'},
          ),
        ],
      );

      await Future<void>.delayed(const Duration(milliseconds: 150));
      await sub.cancel();

      // wsB event WAS received
      expect(received.any((m) => m['entity_id'] == wsBChangeId), isTrue);

      // wsA event was NOT received
      expect(received.any((m) => m['entity_id'] == wsAChangeId), isFalse);

      // Received FORBIDDEN for wsA
      expect(
        received.any((m) => m['type'] == 'error' && m['workspace_id'] == wsA),
        isTrue,
      );

      // Emit another event in wsB to confirm wsB subscription remains intact
      final wsBChangeId2 = uuid.v4();
      final received2 = <Map<String, dynamic>>[];
      final sub2 = stream.listen((m) => received2.add(m));

      await syncService.push(
        workspaceId: wsB,
        actorId: userB,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: wsBChangeId2,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': wsBChangeId2, 'name': 'Valid wsB Person 2'},
          ),
        ],
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      await sub2.cancel();

      expect(received2.any((m) => m['entity_id'] == wsBChangeId2), isTrue);
      await ws.close();
    });

    test('5. Explicit unsubscription via unsubscribe frame removes workspace and stops event delivery', () async {
      final ws = await WebSocket.connect(wsUrl);
      final stream = ws
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserA}));
      await stream.firstWhere((m) => m['type'] == 'auth_success');

      ws.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA],
        }),
      );
      await stream.firstWhere((m) => m['type'] == 'subscribed');

      // Unsubscribe from wsA
      ws.add(
        jsonEncode({
          'type': 'unsubscribe',
          'workspace_ids': [wsA],
        }),
      );
      final unsubResp = await stream.firstWhere(
        (m) => m['type'] == 'unsubscribed',
      );
      expect(unsubResp['workspace_ids'], isNot(contains(wsA)));

      // Emit event in wsA -> should NOT be received
      final changeId = uuid.v4();
      final received = <Map<String, dynamic>>[];
      final sub = stream.listen((m) => received.add(m));

      await syncService.push(
        workspaceId: wsA,
        actorId: userA,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: changeId,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': changeId, 'name': 'Unsubscribed Person'},
          ),
        ],
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      await sub.cancel();

      expect(received.where((m) => m['entity_id'] == changeId), isEmpty);
      await ws.close();
    });

    test('6. Connection disconnect safely cleans up subscriptions and active clients', () async {
      final initialClients = wsHandler.activeClientsCount;

      final ws = await WebSocket.connect(wsUrl);
      final stream = ws
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserA}));
      await stream.firstWhere((m) => m['type'] == 'auth_success');

      ws.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA],
        }),
      );
      await stream.firstWhere((m) => m['type'] == 'subscribed');

      expect(wsHandler.activeClientsCount, equals(initialClients + 1));
      expect(wsHandler.activeSubscribersFor(wsA), greaterThanOrEqualTo(1));

      // Close socket
      await ws.close();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(wsHandler.activeClientsCount, equals(initialClients));
    });

    test('7. Proactive revocation API immediately evicts subscription and notifies client', () async {
      final ws = await WebSocket.connect(wsUrl);
      final stream = ws
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserA}));
      await stream.firstWhere((m) => m['type'] == 'auth_success');

      ws.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA],
        }),
      );
      await stream.firstWhere((m) => m['type'] == 'subscribed');

      // Proactively revoke subscription via handler
      wsHandler.revokeWorkspaceSubscriptions(wsA, userId: userA);

      final errorMsg = await stream.firstWhere((m) => m['type'] == 'error');
      expect(errorMsg['code'], equals('FORBIDDEN'));
      expect(errorMsg['workspace_id'], equals(wsA));

      // Verify subscription was removed
      expect(wsHandler.activeSubscribersFor(wsA), equals(0));

      await ws.close();
    });

    test('8. Re-authentication on same connection clears subscriptions to prevent cross-user leakage', () async {
      final ws = await WebSocket.connect(wsUrl);
      final stream = ws
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      // First auth as User A and subscribe to wsA
      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserA}));
      await stream.firstWhere((m) => m['type'] == 'auth_success');

      ws.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA],
        }),
      );
      await stream.firstWhere((m) => m['type'] == 'subscribed');
      expect(wsHandler.activeSubscribersFor(wsA), equals(1));

      // Re-authenticate as User C (who has no access to wsA)
      ws.add(jsonEncode({'type': 'auth', 'token': tokenUserC}));
      final reauth = await stream.firstWhere(
        (m) => m['type'] == 'auth_success',
      );
      expect(reauth['user_id'], equals(userC));

      // Verify wsA subscription was cleared on user switch
      expect(wsHandler.activeSubscribersFor(wsA), equals(0));

      // Push event to wsA -> should NOT be delivered
      final changeId = uuid.v4();
      final received = <Map<String, dynamic>>[];
      final sub = stream.listen((m) => received.add(m));

      await syncService.push(
        workspaceId: wsA,
        actorId: userA,
        changes: [
          SyncChange(
            entityType: 'persons',
            entityId: changeId,
            action: 'upsert',
            clientVersion: 1,
            clientTimestamp: DateTime.now(),
            data: {'id': changeId, 'name': 'User A secret'},
          ),
        ],
      );

      await Future<void>.delayed(const Duration(milliseconds: 100));
      await sub.cancel();

      expect(received.where((m) => m['entity_id'] == changeId), isEmpty);
      await ws.close();
    });

    test('9. Query parameter token pre-authentication succeeds and handles invalid tokens', () async {
      // 1. Valid query token
      final wsValid = await WebSocket.connect('$wsUrl?token=$tokenUserA');
      final streamValid = wsValid
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      final authMsg = await streamValid.firstWhere(
        (m) => m['type'] == 'auth_success',
      );
      expect(authMsg['user_id'], equals(userA));

      // Can immediately subscribe
      wsValid.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [wsA],
        }),
      );
      final subMsg = await streamValid.firstWhere(
        (m) => m['type'] == 'subscribed',
      );
      expect(subMsg['workspace_ids'], contains(wsA));
      await wsValid.close();

      // 2. Invalid query token
      final wsInvalid = await WebSocket.connect(
        '$wsUrl?token=invalid.token.here',
      );
      final streamInvalid = wsInvalid
          .map((data) => jsonDecode(data.toString()) as Map<String, dynamic>)
          .asBroadcastStream();

      final err = await streamInvalid.firstWhere((m) => m['type'] == 'error');
      expect(err['code'], equals('UNAUTHORIZED'));
      await wsInvalid.close();
    });
  });
}
