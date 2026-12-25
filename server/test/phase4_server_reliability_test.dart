import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/rbac/roles.dart';
import 'package:server/routes/entity_routes.dart';
import 'package:server/routes/sync_routes.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/sync_models.dart';
import 'package:server/sync/sync_service.dart';
import 'package:server/sync/sync_websocket_handler.dart';
import 'package:server/validation/entity_validators.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

class _ThrowingRbacGuard extends RbacGuard {
  int callCount = 0;
  final Set<String> throwForUserIds;
  final WorkspaceRole? defaultRole;

  _ThrowingRbacGuard(
    DbService dbService, {
    this.throwForUserIds = const {},
    this.defaultRole,
  }) : super(dbService: dbService);

  @override
  Future<WorkspaceRole?> resolveRole(
    JwtUserClaims claims,
    String workspaceId,
  ) async {
    callCount++;
    if (throwForUserIds.isEmpty || throwForUserIds.contains(claims.userId)) {
      throw StateError('Simulated RBAC lookup failure');
    }
    return defaultRole;
  }
}

class _FailingPoolDbService extends DbService {
  final Object errorToThrow;
  final Pool _dummyPool = Pool.withEndpoints(const []);

  _FailingPoolDbService(super.config, this.errorToThrow);

  @override
  bool get isAvailable => true;

  @override
  Pool? get pool => _dummyPool;

  @override
  Future<R> withUserContext<R>(
    String userId,
    Future<R> Function(Session session) operation, {
    bool enforceAppRole = true,
  }) async {
    throw errorToThrow;
  }
}

class _DynamicRbacGuard extends RbacGuard {
  final Future<WorkspaceRole?> Function(JwtUserClaims, String) resolver;

  _DynamicRbacGuard(DbService dbService, {required this.resolver})
      : super(dbService: dbService);

  @override
  Future<WorkspaceRole?> resolveRole(
    JwtUserClaims claims,
    String workspaceId,
  ) =>
      resolver(claims, workspaceId);
}

class _ThrowingStateSyncService extends SyncService {
  final String secretMessage;

  _ThrowingStateSyncService(super.dbService, this.secretMessage)
      : super(isProduction: true);

  @override
  bool get isDatabaseAvailable => true;

  @override
  Future<SyncPullResponse> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
    String? userId,
  }) async {
    throw StateError(secretMessage);
  }
}

class _FakeStreamSyncService extends SyncService {
  final StreamController<Map<String, dynamic>> controller =
      StreamController<Map<String, dynamic>>.broadcast();

  _FakeStreamSyncService(super.dbService);

  @override
  Stream<Map<String, dynamic>> get changeStream => controller.stream;

  @override
  void dispose() {
    controller.close();
    super.dispose();
  }
}

void main() {
  const uuid = Uuid();

  EnvConfig makeConfig({String environment = 'test'}) => EnvConfig(
        host: 'localhost',
        port: environment == 'production' ? 8080 : 0,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: environment == 'production' ? 'test-db-password' : '',
        dbSsl: environment == 'production',
        jwtSecret: 'test-jwt-secret-key-32-chars-phase4!!',
        refreshSecret: 'test-refresh-secret-key-32-chars-p4!',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: environment != 'production',
        environment: environment,
        trustedProxies: ['127.0.0.1', '::1'],
        corsAllowedOrigins: ['https://app.udharbook.app'],
      );

  group('GAP-12: SyncWebSocketHandler safety', () {
    test('removes failed query-token auth client from _clients', () async {
      final config = makeConfig();
      final app = ServerApp.create(config);
      final server = await shelf_io.serve(app.handler, 'localhost', 0);
      addTearDown(() async {
        app.webSocketHandler.dispose();
        await server.close(force: true);
      });

      final ws = await WebSocket.connect(
        'ws://localhost:${server.port}/api/v1/sync/ws?token=invalid.jwt.token',
      );
      final firstMsg = await ws.first.timeout(const Duration(seconds: 2));
      final payload = jsonDecode(firstMsg as String) as Map<String, dynamic>;
      expect(payload['code'], 'UNAUTHORIZED');
      await ws.close();

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(app.webSocketHandler.activeClientsCount, 0);
    });

    test('removes and closes clients for missing, wrong-typed, and invalid auth-message tokens',
        () async {
      final config = makeConfig();
      final app = ServerApp.create(config);
      final server = await shelf_io.serve(app.handler, 'localhost', 0);
      addTearDown(() async {
        app.webSocketHandler.dispose();
        await server.close(force: true);
      });

      for (final frame in [
        {'type': 'auth'}, // missing token
        {'type': 'auth', 'token': 12345}, // wrong-typed token
        {'type': 'auth', 'token': 'not.a.valid.jwt'}, // invalid token
      ]) {
        final ws = await WebSocket.connect(
          'ws://localhost:${server.port}/api/v1/sync/ws',
        );
        final firstMsgCompleter = Completer<dynamic>();
        final sub = ws.listen((event) {
          if (!firstMsgCompleter.isCompleted) {
            firstMsgCompleter.complete(event);
          }
        });
        ws.add(jsonEncode(frame));
        final firstMsg =
            await firstMsgCompleter.future.timeout(const Duration(seconds: 2));
        final payload = jsonDecode(firstMsg as String) as Map<String, dynamic>;
        expect(payload['code'], 'UNAUTHORIZED', reason: 'frame=$frame');
        await ws.done.timeout(const Duration(seconds: 2));
        await sub.cancel();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(app.webSocketHandler.activeClientsCount, 0, reason: 'frame=$frame');
      }
    });

    test('per-client RBAC failure invokes guard, drops bad client, and still delivers to healthy subscriber',
        () async {
      final config = makeConfig();
      final db = DbService(config);
      final jwt = JwtService(config);
      final syncService = _FakeStreamSyncService(db);
      final badUserId = uuid.v4();
      final goodUserId = uuid.v4();
      final wsId = uuid.v4();

      // Guard throws ONLY during broadcast (after subscribe succeeds) for badUserId.
      final guard = _ThrowingRbacGuard(
        db,
        throwForUserIds: const {},
        defaultRole: WorkspaceRole.owner,
      );
      var shouldThrowForBad = false;
      final dynamicGuard = _DynamicRbacGuard(
        db,
        resolver: (claims, targetWs) async {
          guard.callCount++;
          if (shouldThrowForBad && claims.userId == badUserId) {
            throw StateError('Simulated RBAC lookup failure');
          }
          return WorkspaceRole.owner;
        },
      );

      final wsHandler = SyncWebSocketHandler(
        syncService,
        jwtService: jwt,
        rbacGuard: dynamicGuard,
      );
      final server = await shelf_io.serve(wsHandler.handler, 'localhost', 0);
      addTearDown(() async {
        wsHandler.dispose();
        syncService.dispose();
        await server.close(force: true);
      });

      final badToken = jwt
          .generateTokenPair(
            JwtUserClaims(
              userId: badUserId,
              email: 'bad@udharbook.test',
              workspaces: {wsId: 'owner'},
            ),
          )
          .accessToken;
      final goodToken = jwt
          .generateTokenPair(
            JwtUserClaims(
              userId: goodUserId,
              email: 'good@udharbook.test',
              workspaces: {wsId: 'owner'},
            ),
          )
          .accessToken;

      final badWs = await WebSocket.connect(
        'ws://localhost:${server.port}/?token=$badToken',
      );
      final goodWs = await WebSocket.connect(
        'ws://localhost:${server.port}/?token=$goodToken',
      );
      final badEvents = <String>[];
      final goodEvents = <String>[];
      badWs.listen((e) => badEvents.add(e.toString()));
      goodWs.listen((e) => goodEvents.add(e.toString()));

      badWs.add(jsonEncode({'type': 'subscribe', 'workspace_ids': [wsId]}));
      goodWs.add(jsonEncode({'type': 'subscribe', 'workspace_ids': [wsId]}));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(wsHandler.activeClientsCount, 2);

      // Flip guard to throw during broadcast for badUserId only.
      shouldThrowForBad = true;
      final callsBefore = guard.callCount;
      syncService.controller.addError(StateError('Simulated stream error'));
      syncService.controller.add({
        'workspace_id': wsId,
        'entity_id': uuid.v4(),
        'entity_type': 'transaction',
        'server_version': 42,
      });
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(guard.callCount, greaterThan(callsBefore));
      expect(goodEvents.any((e) => e.contains('"server_version":42')), isTrue);
      expect(wsHandler.activeClientsCount, 1);

      await badWs.close();
      await goodWs.close();
    });

    test('survives broadcast/RBAC errors without crashing', () async {
      final db = DbService(makeConfig());
      final syncService = _FakeStreamSyncService(db);
      final throwingGuard = _ThrowingRbacGuard(db);
      final wsHandler = SyncWebSocketHandler(
        syncService,
        rbacGuard: throwingGuard,
      );
      addTearDown(() async {
        wsHandler.dispose();
        syncService.dispose();
      });

      // Emit both a stream error and an unserializable/bad event payload
      syncService.controller.addError(StateError('Simulated stream error'));
      syncService.controller.add({
        'workspace_id': uuid.v4(),
        'entity_id': uuid.v4(),
        'server_version': 1,
        'non_json': Object(),
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(wsHandler.activeClientsCount, 0);
    });
  });

  group('Phase 4R Task 6: Sanitized production sync database errors', () {
    test('push() never leaks sentinel SQL/exception text and marks transient errors retryable',
        () async {
      const sentinel = 'SUPER_SECRET_SQL_TOKEN_98765';
      final failingDb = _FailingPoolDbService(
        makeConfig(environment: 'production'),
        StateError('SELECT secret FROM credentials WHERE token=$sentinel'),
      );
      final syncService = SyncService(failingDb, isProduction: true);
      addTearDown(syncService.dispose);

      final res = await syncService.push(
        workspaceId: uuid.v4(),
        actorId: uuid.v4(),
        changes: [
          SyncChange(
            entityType: 'transaction',
            entityId: uuid.v4(),
            action: 'upsert',
            clientVersion: 1,
            data: {'description': 'Test', 'amount_paisa': 1000},
            clientTimestamp: DateTime.utc(2026, 5, 10),
          ),
        ],
      );

      final serialized = jsonEncode(res.toJson());
      expect(serialized, isNot(contains(sentinel)));
      expect(serialized, isNot(contains('SELECT')));
      expect(res.accepted, isEmpty);
      expect(res.conflicts, hasLength(1));
      expect(res.conflicts.single.resolution, 'retryable');
      expect(res.conflicts.single.serverState['retryable'], isTrue);
    });

    test('SyncRoutes hides internal StateError messages from HTTP 503 responses',
        () async {
      const sentinel = 'INTERNAL_POOL_HOST_SECRET_4242';
      final config = makeConfig(environment: 'production');
      final db = DbService(config);
      final syncService = SyncService(db, isProduction: true);
      final wsHandler = SyncWebSocketHandler(syncService);
      addTearDown(() {
        wsHandler.dispose();
        syncService.dispose();
      });

      final wsId = uuid.v4();
      final userId = uuid.v4();
      final allowGuard = _DynamicRbacGuard(
        db,
        resolver: (_, _) async => WorkspaceRole.owner,
      );
      final routes = SyncRoutes(
        syncService: _ThrowingStateSyncService(db, sentinel),
        rbacGuard: allowGuard,
        webSocketHandler: wsHandler,
      ).router;

      final claims = JwtUserClaims(
        userId: userId,
        email: 'owner@udharbook.test',
        workspaces: {wsId: 'owner'},
      );

      final pullRes = await routes.call(
        Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull'),
          context: {'auth': claims},
        ),
      );
      expect(pullRes.statusCode, 503);
      final pullBody = await pullRes.readAsString();
      expect(pullBody, isNot(contains(sentinel)));
    });
  });

  group('GAP-13: Server JSON error middleware & input guards', () {
    test('jsonErrorMiddleware returns structured 500 JSON and hides details in prod',
        () async {
      final prodHandler = const Pipeline()
          .addMiddleware(ServerApp.jsonErrorMiddleware(isProduction: true))
          .addHandler((_) => throw StateError('secret db password leak'));

      final res = await prodHandler(
        Request('GET', Uri.parse('http://localhost/boom')),
      );
      expect(res.statusCode, 500);
      expect(res.headers['content-type'], contains('application/json'));
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      final err = body['error'] as Map<String, dynamic>;
      expect(err['code'], 'INTERNAL_ERROR');
      expect(err['message'], isNot(contains('secret db password')));
    });

    test('jsonErrorMiddleware rethrows HijackException for WebSockets',
        () async {
      final handler = const Pipeline()
          .addMiddleware(ServerApp.jsonErrorMiddleware(isProduction: true))
          .addHandler((_) => throw const HijackException());

      expect(
        () => handler(Request('GET', Uri.parse('http://localhost/ws'))),
        throwsA(isA<HijackException>()),
      );
    });

    test('EntityRoutes returns 400 on malformed JSON and non-object JSON',
        () async {
      final config = makeConfig();
      final db = DbService(config);
      final guard = RbacGuard(dbService: db);
      final wsId = uuid.v4();
      final userId = uuid.v4();
      guard.addMembership(wsId, userId, WorkspaceRole.owner);
      final routes = EntityRoutes(dbService: db, rbacGuard: guard).router;

      final claims = JwtUserClaims(
        userId: userId,
        email: 'owner@udharbook.test',
        workspaces: {wsId: 'owner'},
      );

      final malformedReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/persons'),
        body: '{invalid-json',
        context: {'auth': claims},
      );
      final malformedRes = await routes.call(malformedReq);
      expect(malformedRes.statusCode, 400);

      final arrayReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/transactions'),
        body: '[1,2,3]',
        context: {'auth': claims},
      );
      final arrayRes = await routes.call(arrayReq);
      expect(arrayRes.statusCode, 400);
    });

    test('EntityValidators handles wrong-typed fields without throwing', () {
      expect(
        EntityValidators.validatePerson({
          'id': 123,
          'workspace_id': true,
          'name': 999,
          'email': 42,
          'phone': ['bad'],
        }).isValid,
        isFalse,
      );
      expect(
        EntityValidators.validateTransaction({
          'id': 123,
          'workspace_id': 456,
          'description': true,
          'type': 1,
          'status': [],
          'payment_method': {},
          'amount_paisa': '100',
          'date': 12345,
          'parties': [
            {'person_id': 1, 'role': 2, 'amount_paisa': 'bad'},
          ],
        }).isValid,
        isFalse,
      );
      expect(
        EntityValidators.validateSharedExpense({
          'id': 1,
          'description': 2,
          'total_paisa': 100,
          'split_method': 3,
          'date': 4,
          'participants': [
            {'person_id': 5, 'assigned_share_paisa': 100},
          ],
        }).isValid,
        isFalse,
      );
      expect(
        EntityValidators.validateSettlement({
          'id': 1,
          'from_person_id': 2,
          'to_person_id': 3,
          'amount_paisa': 100,
        }).isValid,
        isFalse,
      );
      expect(
        EntityValidators.validateReminder({
          'id': 1,
          'recipient_name': 2,
          'amount_paisa': 100,
          'scheduled_date': 3,
          'status': 4,
        }).isValid,
        isFalse,
      );
    });

    test('SyncRoutes rejects invalid limit, since_version, and malformed push payloads',
        () async {
      final config = makeConfig();
      final db = DbService(config);
      final syncService = SyncService(db);
      final guard = RbacGuard(dbService: db);
      final wsHandler = SyncWebSocketHandler(syncService);
      addTearDown(() {
        wsHandler.dispose();
        syncService.dispose();
      });

      final wsId = uuid.v4();
      final userId = uuid.v4();
      guard.addMembership(wsId, userId, WorkspaceRole.owner);
      final routes = SyncRoutes(
        syncService: syncService,
        rbacGuard: guard,
        webSocketHandler: wsHandler,
      ).router;

      final claims = JwtUserClaims(
        userId: userId,
        email: 'owner@udharbook.test',
        workspaces: {wsId: 'owner'},
      );

      for (final qs in ['limit=-5', 'limit=0', 'limit=abc', 'since_version=-1']) {
        final res = await routes.call(
          Request(
            'GET',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?$qs'),
            context: {'auth': claims},
          ),
        );
        expect(res.statusCode, 400, reason: 'Expected 400 for $qs');
      }

      for (final badBody in [
        '{not-json',
        '[]',
        '{"changes":"nope"}',
        '{"changes":[123]}',
      ]) {
        final res = await routes.call(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
            body: badBody,
            context: {'auth': claims},
          ),
        );
        expect(res.statusCode, 400, reason: 'Expected 400 for body $badBody');
      }
    });
  });
}
