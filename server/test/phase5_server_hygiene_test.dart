import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:server/audit/audit_service.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/db/migration_runner.dart';
import 'package:server/middleware/rate_limit_middleware.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/rbac/roles.dart';
import 'package:server/routes/entity_routes.dart';
import 'package:server/routes/health_routes.dart';
import 'package:server/routes/workspace_routes.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/sync_service.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import '../bin/server.dart' show shutdownServerGracefully;

void main() {
  const uuid = Uuid();

  EnvConfig makeConfig({String environment = 'test'}) => EnvConfig(
        host: '127.0.0.1',
        port: environment == 'production' ? 8080 : 0,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: environment == 'production' ? 'strong-secret-pass' : '',
        dbSsl: environment == 'production',
        jwtSecret: 'test-jwt-secret-key-32-chars-phase5!!',
        refreshSecret: 'test-refresh-secret-key-32-chars-p5!',
        firebaseProjectId:
            environment == 'production' ? 'prod-proj-id-123' : 'udharbook-test',
        enableMockAuth: environment != 'production',
        environment: environment,
        trustedProxies: ['127.0.0.1', '::1'],
        corsAllowedOrigins: ['https://app.udharbook.app'],
      );

  group('GAP-19: Per-user rate limiting, eviction, and AuditService IP trust', () {
    test('authenticated rate limit isolates verified users on same IP and evicts expired buckets',
        () async {
      final limiter = RateLimiter(
        defaultPolicy: const RateLimitPolicy(
          maxRequests: 2,
          window: Duration(milliseconds: 80),
        ),
        maxKeys: 2,
      );
      final mw = rateLimitMiddleware(limiter, const ['127.0.0.1'], true);
      final handler = mw((_) => Response.ok('ok'));

      Request reqFor(String userId) => Request(
            'GET',
            Uri.parse('http://localhost/api/v1/workspaces'),
            headers: {'x-forwarded-for': '203.0.113.10'},
            context: {
              'auth': JwtUserClaims(
                userId: userId,
                email: '$userId@example.test',
                workspaces: const {},
              ),
            },
          );

      // User A hits limit (2 ok, 3rd -> 429)
      expect((await handler(reqFor('user-a'))).statusCode, 200);
      expect((await handler(reqFor('user-a'))).statusCode, 200);
      expect((await handler(reqFor('user-a'))).statusCode, 429);

      // User B on the EXACT same IP is unaffected!
      expect((await handler(reqFor('user-b'))).statusCode, 200);

      // After window expiry, eviction removes stale entries
      await Future<void>.delayed(const Duration(milliseconds: 100));
      limiter.evictExpired();
      expect(limiter.trackedKeyCount, 0);
    });

    test('pre-auth public IP limiter throttles login without affecting private authenticated path',
        () async {
      final limiter = RateLimiter(
        authPolicy: const RateLimitPolicy(
          maxRequests: 1,
          window: Duration(minutes: 1),
        ),
      );
      final mw = publicIpRateLimitMiddleware(limiter, const ['127.0.0.1']);
      final handler = mw((_) => Response.ok('ok'));

      final loginReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        context: {'remoteAddress': '198.51.100.5'},
      );
      expect((await handler(loginReq)).statusCode, 200);
      expect((await handler(loginReq)).statusCode, 429);

      final authReq = Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces'),
        context: {'remoteAddress': '198.51.100.5'},
      );
      expect((await handler(authReq)).statusCode, 200);
    });

    test('AuditService.extractClientIp rejects spoofed X-Forwarded-For from untrusted socket',
        () {
      final untrustedReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces'),
        headers: {'x-forwarded-for': '8.8.8.8'},
        context: {'remoteAddress': '198.51.100.77'},
      );
      expect(
        AuditService.extractClientIp(untrustedReq, trustedProxies: ['127.0.0.1']),
        '198.51.100.77',
      );

      final trustedReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces'),
        headers: {'x-forwarded-for': '203.0.113.42, 127.0.0.1'},
        context: {'remoteAddress': '127.0.0.1'},
      );
      expect(
        AuditService.extractClientIp(trustedReq, trustedProxies: ['127.0.0.1']),
        '203.0.113.42',
      );
    });
  });

  group('GAP-20: EntityRoutes events & bounded idempotent shutdown', () {
    test('EntityRoutes emits workspace-scoped change events only after valid committed writes',
        () async {
      final config = makeConfig();
      final db = DbService(config);
      final syncService = SyncService(db);
      final guard = RbacGuard(dbService: db);
      final wsId = uuid.v4();
      final userId = uuid.v4();
      guard.addMembership(wsId, userId, WorkspaceRole.owner);
      final routes = EntityRoutes(
        dbService: db,
        rbacGuard: guard,
        syncService: syncService,
      ).router;

      final events = <Map<String, dynamic>>[];
      final sub = syncService.changeStream.listen(events.add);
      addTearDown(() async {
        await sub.cancel();
        syncService.dispose();
        syncService.dispose(); // idempotent
      });

      final claims = JwtUserClaims(
        userId: userId,
        email: 'owner@example.test',
        workspaces: {wsId: 'owner'},
      );

      // Invalid/rejected writes emit ZERO events
      final badRes = await routes.call(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/persons'),
        body: jsonEncode({'name': ''}),
        context: {'auth': claims},
      ));
      expect(badRes.statusCode, 422);

      final malformedRes = await routes.call(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/persons'),
        body: '{bad-json',
        context: {'auth': claims},
      ));
      expect(malformedRes.statusCode, 400);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events, isEmpty);

      // Valid write emits EXACTLY one workspace-scoped event
      final okRes = await routes.call(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/persons'),
        body: jsonEncode({'id': uuid.v4(), 'name': 'Ali'}),
        context: {'auth': claims},
      ));
      expect(okRes.statusCode, 200);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events, hasLength(1));
      expect(events.single['workspace_id'], wsId);
      expect(events.single['entity_type'], 'person');
      expect(events.single['action'], 'upsert');
    });

    test('shutdownServerGracefully terminates cleanly even with an open WebSocket',
        () async {
      final app = ServerApp.create(makeConfig());
      final server = await shelf_io.serve(app.handler, '127.0.0.1', 0);
      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${server.port}/api/v1/sync/ws',
      );
      await shutdownServerGracefully(
        server: server,
        app: app,
        closeTimeout: const Duration(milliseconds: 200),
      );
      // Calling dispose again is idempotent
      await app.dispose();
      await ws.close();
    });
  });

  group('GAP-21: Health, version migrations, and Permission.changeRoles', () {
    test('health reports real uptime and 503 unhealthy in prod when DB disconnected',
        () async {
      final startedAt = DateTime.now().toUtc().subtract(const Duration(seconds: 42));
      final prodDb = DbService(makeConfig(environment: 'production'));
      final prodHealth = HealthRoutes(prodDb, startedAt: startedAt).router;
      final res = await prodHealth.call(
        Request('GET', Uri.parse('http://localhost/health')),
      );
      expect(res.statusCode, 503);
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(body['status'], 'unhealthy');
      expect(body['database'], 'disconnected');
      expect(body['uptime_seconds'] as int, greaterThanOrEqualTo(42));
    });

    test('version reports bundled supported_migrations and separates applied_migrations',
        () async {
      final db = DbService(makeConfig());
      final routes = HealthRoutes(db).router;
      final res = await routes.call(
        Request('GET', Uri.parse('http://localhost/api/v1/version')),
      );
      expect(res.statusCode, 200);
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      final supported = (body['supported_migrations'] as List).cast<int>();
      expect(supported.length, MigrationRunner.bundledMigrations.length);
      expect(supported, contains(13));
      expect(body.containsKey('applied_migrations'), isTrue);
      expect(body['applied_migrations'], isNull);
    });

    test('PUT member role enforces Permission.changeRoles (editor/viewer forbidden)',
        () async {
      final db = DbService(makeConfig());
      final guard = RbacGuard(dbService: db);
      final wsId = uuid.v4();
      final editorId = uuid.v4();
      final targetId = uuid.v4();
      guard.addMembership(wsId, editorId, WorkspaceRole.editor);
      guard.addMembership(wsId, targetId, WorkspaceRole.viewer);

      final routes = WorkspaceRoutes(dbService: db, rbacGuard: guard).router;
      final res = await routes.call(Request(
        'PUT',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/members/$targetId/role'),
        body: jsonEncode({'role': 'editor'}),
        context: {
          'auth': JwtUserClaims(
            userId: editorId,
            email: 'editor@example.test',
            workspaces: {wsId: 'editor'},
          ),
        },
      ));
      expect(res.statusCode, 403);
      expect(Permission.changeRoles, isNot(equals(Permission.removeMembers)));
    });
  });
}
