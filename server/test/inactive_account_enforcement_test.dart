import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:server/auth/auth_middleware.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/rbac/roles.dart';
import 'package:server/routes/sync_routes.dart';
import 'package:server/sync/sync_service.dart';
import 'package:server/sync/sync_websocket_handler.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

void main() {
  const uuid = Uuid();

  EnvConfig makeConfig() => EnvConfig(
        host: '127.0.0.1',
        port: 0,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: '',
        dbSsl: false,
        jwtSecret: 'test-jwt-secret-min-32-chars-inactive-suite',
        refreshSecret: 'test-refresh-secret-min-32-chars-inactive-s',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
      );

  group('Task 4: Inactive account enforcement across middleware, sync, and WebSocket', () {
    test('authMiddleware allows active user, returns 403 for inactive, 503 for DB outage, and preserves public paths', () async {
      final config = makeConfig();
      final jwt = JwtService(config);
      final userId = uuid.v4();
      final token = jwt
          .generateTokenPair(
            JwtUserClaims(
              userId: userId,
              email: 'u@example.test',
              workspaces: const {},
            ),
          )
          .accessToken;

      var status = UserActiveStatus.active;
      final handler = const Pipeline()
          .addMiddleware(
            authMiddleware(
              jwt,
              userActiveChecker: (_) async => status,
              publicPaths: const {'/health', '/api/v1/auth/logout'},
            ),
          )
          .addHandler((_) => Response.ok('{"ok":true}'));

      // Public path stays reachable even when account is inactive.
      status = UserActiveStatus.inactive;
      expect((await handler(Request('GET', Uri.parse('http://localhost/health')))).statusCode, 200);
      expect((await handler(Request('POST', Uri.parse('http://localhost/api/v1/auth/logout')))).statusCode, 200);

      // Active user succeeds.
      status = UserActiveStatus.active;
      final okRes = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces'),
        headers: {'authorization': 'Bearer $token'},
      ));
      expect(okRes.statusCode, 200);

      // Inactive user holding valid unexpired JWT is rejected with 403.
      status = UserActiveStatus.inactive;
      final inactiveRes = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces'),
        headers: {'authorization': 'Bearer $token'},
      ));
      expect(inactiveRes.statusCode, 403);
      expect(await inactiveRes.readAsString(), contains('deactivated'));

      // DB outage returns truthful 503 (never falsely claims deactivation).
      status = UserActiveStatus.unavailable;
      final outageRes = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces'),
        headers: {'authorization': 'Bearer $token'},
      ));
      expect(outageRes.statusCode, 503);
    });

    test('deactivated user cannot perform sync pull or push even with valid JWT claims', () async {
      final config = makeConfig();
      final jwt = JwtService(config);
      final db = DbService(config);
      final sync = SyncService(db);
      final guard = RbacGuard(dbService: db);
      final wsId = uuid.v4();
      final userId = uuid.v4();
      guard.addMembership(wsId, userId, WorkspaceRole.editor);

      final token = jwt
          .generateTokenPair(
            JwtUserClaims(
              userId: userId,
              email: 'ed@example.test',
              workspaces: {wsId: 'editor'},
            ),
          )
          .accessToken;

      final wsHandler = SyncWebSocketHandler(
        sync,
        jwtService: jwt,
        rbacGuard: guard,
        config: config,
      );
      final routes = SyncRoutes(
        syncService: sync,
        rbacGuard: guard,
        webSocketHandler: wsHandler,
      ).router;
      final handler = const Pipeline()
          .addMiddleware(authMiddleware(jwt))
          .addHandler(routes.call);

      // Active user can pull.
      final activePull = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
        headers: {'authorization': 'Bearer $token'},
      ));
      expect(activePull.statusCode, 200);

      // Deactivate user: both pull and push fail closed with 403.
      guard.markUserDeactivated(userId);
      final deniedPull = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
        headers: {'authorization': 'Bearer $token'},
      ));
      expect(deniedPull.statusCode, 403);

      final deniedPush = await handler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
        headers: {
          'authorization': 'Bearer $token',
          'content-type': 'application/json',
        },
        body: jsonEncode({'changes': const []}),
      ));
      expect(deniedPush.statusCode, 403);

      sync.dispose();
      wsHandler.dispose();
    });

    test('existing WebSocket stops receiving protected broadcasts after deactivation and rejects new auth', () async {
      final config = makeConfig();
      final jwt = JwtService(config);
      final db = DbService(config);
      final sync = SyncService(db);
      final guard = RbacGuard(dbService: db);
      final wsId = uuid.v4();
      final userId = uuid.v4();
      guard.addMembership(wsId, userId, WorkspaceRole.editor);

      final wsHandler = SyncWebSocketHandler(
        sync,
        jwtService: jwt,
        rbacGuard: guard,
        config: config,
      );
      final server = await shelf_io.serve(wsHandler.handler, '127.0.0.1', 0);
      addTearDown(() async {
        wsHandler.dispose();
        sync.dispose();
        await server.close(force: true);
      });

      final token = jwt
          .generateTokenPair(
            JwtUserClaims(
              userId: userId,
              email: 'ws@example.test',
              workspaces: {wsId: 'editor'},
            ),
          )
          .accessToken;

      final messages = <Map<String, dynamic>>[];
      final authDone = Completer<void>();
      final subscribed = Completer<void>();
      final firstEvent = Completer<void>();
      final revokedError = Completer<void>();

      final ws = await WebSocket.connect('ws://127.0.0.1:${server.port}/api/v1/sync/ws');
      ws.listen((raw) {
        final msg = jsonDecode(raw.toString()) as Map<String, dynamic>;
        messages.add(msg);
        if (msg['type'] == 'auth_success' && !authDone.isCompleted) {
          authDone.complete();
        } else if (msg['type'] == 'subscribed' && !subscribed.isCompleted) {
          subscribed.complete();
        } else if (msg['type'] == 'change' &&
            msg['entity_id'] == 'p-before' &&
            !firstEvent.isCompleted) {
          firstEvent.complete();
        } else if (msg['type'] == 'error' &&
            msg['code'] == 'FORBIDDEN' &&
            !revokedError.isCompleted) {
          revokedError.complete();
        }
      });

      ws.add(jsonEncode({'type': 'auth', 'token': token}));
      await authDone.future.timeout(const Duration(seconds: 2));
      ws.add(jsonEncode({'type': 'subscribe', 'workspace_ids': [wsId]}));
      await subscribed.future.timeout(const Duration(seconds: 2));

      // Active user receives broadcast #1.
      sync.notifyEntityChange(
        workspaceId: wsId,
        entityType: 'person',
        entityId: 'p-before',
        action: 'upsert',
        serverVersion: 1,
        actorId: userId,
      );
      await firstEvent.future.timeout(const Duration(seconds: 2));

      // Deactivate user: next broadcast drops subscription & sends FORBIDDEN, NOT the event!
      guard.markUserDeactivated(userId);
      sync.notifyEntityChange(
        workspaceId: wsId,
        entityType: 'person',
        entityId: 'p-secret-after',
        action: 'upsert',
        serverVersion: 2,
        actorId: userId,
      );
      await revokedError.future.timeout(const Duration(seconds: 2));

      expect(
        messages.where((m) => m['entity_id'] == 'p-secret-after'),
        isEmpty,
      );
      expect(wsHandler.activeSubscribersFor(wsId), 0);
      await ws.close();

      // New query-token connection for deactivated user is rejected immediately.
      final ws2Messages = <Map<String, dynamic>>[];
      final ws2Closed = Completer<void>();
      final ws2 = await WebSocket.connect(
        'ws://127.0.0.1:${server.port}/api/v1/sync/ws?token=$token',
      );
      ws2.listen(
        (raw) => ws2Messages.add(jsonDecode(raw.toString()) as Map<String, dynamic>),
        onDone: () {
          if (!ws2Closed.isCompleted) ws2Closed.complete();
        },
      );
      await ws2Closed.future.timeout(const Duration(seconds: 2));
      expect(ws2Messages.any((m) => m['code'] == 'FORBIDDEN'), isTrue);
      expect(ws2Messages.any((m) => m['type'] == 'auth_success'), isFalse);
    });
  });
}
