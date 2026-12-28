import 'dart:convert';

import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/rbac/roles.dart';
import 'package:server/routes/sync_routes.dart';
import 'package:server/sync/sync_service.dart';
import 'package:server/sync/sync_websocket_handler.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  group('SyncRoutes workspace membership revocation classification', () {
    const wsId = '11111111-1111-4111-8111-111111111111';
    const userId = '22222222-2222-4222-8222-222222222222';
    final claims = JwtUserClaims(
      userId: userId,
      email: 'alice@example.com',
      workspaces: {wsId: 'editor'},
      deviceId: 'dev-1',
    );

    SyncRoutes buildRoutes(RbacGuard guard) {
      final config = EnvConfig(
        host: '127.0.0.1',
        port: 8080,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'test',
        dbUser: 'postgres',
        dbPassword: 'pw',
        dbSsl: false,
        jwtSecret: 'test_jwt_secret_at_least_32_characters_long',
        refreshSecret: 'test_refresh_secret_at_least_32_characters_long',
        firebaseProjectId: 'test-proj',
        environment: 'test',
      );
      final sync = SyncService(DbService(config));
      return SyncRoutes(
        syncService: sync,
        rbacGuard: guard,
        webSocketHandler: SyncWebSocketHandler(sync),
      );
    }

    Request authRequest(String method, String path, {String? body}) {
      return Request(
        method,
        Uri.parse('http://localhost$path'),
        body: body,
        context: {'auth': claims},
      );
    }

    test('revoked/missing membership returns 403 WORKSPACE_MEMBERSHIP_REVOKED on pull and push', () async {
      final guard = RbacGuard()..revokeMembership(wsId, userId);
      final routes = buildRoutes(guard);

      final pullRes = await routes.router.call(
        authRequest('GET', '/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
      );
      expect(pullRes.statusCode, equals(403));
      final pullBody = jsonDecode(await pullRes.readAsString()) as Map<String, dynamic>;
      expect((pullBody['error'] as Map)['code'], equals('WORKSPACE_MEMBERSHIP_REVOKED'));

      final pushRes = await routes.router.call(
        authRequest(
          'POST',
          '/api/v1/workspaces/$wsId/sync/push',
          body: jsonEncode({'changes': []}),
        ),
      );
      expect(pushRes.statusCode, equals(403));
      final pushBody = jsonDecode(await pushRes.readAsString()) as Map<String, dynamic>;
      expect((pushBody['error'] as Map)['code'], equals('WORKSPACE_MEMBERSHIP_REVOKED'));
    });

    test('viewer push denial returns 403 FORBIDDEN (NOT WORKSPACE_MEMBERSHIP_REVOKED)', () async {
      final guard = RbacGuard()..addMembership(wsId, userId, WorkspaceRole.viewer);
      final routes = buildRoutes(guard);

      final pushRes = await routes.router.call(
        authRequest(
          'POST',
          '/api/v1/workspaces/$wsId/sync/push',
          body: jsonEncode({'changes': []}),
        ),
      );
      expect(pushRes.statusCode, equals(403));
      final pushBody = jsonDecode(await pushRes.readAsString()) as Map<String, dynamic>;
      expect((pushBody['error'] as Map)['code'], equals('FORBIDDEN'));
    });

    test('deactivated user returns 403 FORBIDDEN (NOT WORKSPACE_MEMBERSHIP_REVOKED)', () async {
      final guard = RbacGuard()
        ..addMembership(wsId, userId, WorkspaceRole.editor)
        ..markUserDeactivated(userId);
      final routes = buildRoutes(guard);

      final pullRes = await routes.router.call(
        authRequest('GET', '/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
      );
      expect(pullRes.statusCode, equals(403));
      final pullBody = jsonDecode(await pullRes.readAsString()) as Map<String, dynamic>;
      expect((pullBody['error'] as Map)['code'], equals('FORBIDDEN'));
    });

    test('active user without membership row returns 403 FORBIDDEN (NOT WORKSPACE_MEMBERSHIP_REVOKED)', () async {
      final guard = RbacGuard(); // wsId not tracked, not revoked, not in JWT
      final routes = buildRoutes(guard);
      final noWsClaims = JwtUserClaims(
        userId: userId,
        email: 'alice@example.com',
        workspaces: const {},
        deviceId: 'dev-1',
      );

      final pullRes = await routes.router.call(
        Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
          context: {'auth': noWsClaims},
        ),
      );
      expect(pullRes.statusCode, equals(403));
      final pullBody = jsonDecode(await pullRes.readAsString()) as Map<String, dynamic>;
      expect((pullBody['error'] as Map)['code'], equals('FORBIDDEN'));

      final pushRes = await routes.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
          body: jsonEncode({'changes': []}),
          context: {'auth': noWsClaims},
        ),
      );
      expect(pushRes.statusCode, equals(403));
      final pushBody = jsonDecode(await pushRes.readAsString()) as Map<String, dynamic>;
      expect((pushBody['error'] as Map)['code'], equals('FORBIDDEN'));
    });

    test('production DB unavailable returns 503 SERVICE_UNAVAILABLE (NOT WORKSPACE_MEMBERSHIP_REVOKED)', () async {
      final prodConfig = EnvConfig(
        host: '127.0.0.1',
        port: 8080,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'prod',
        dbUser: 'postgres',
        dbPassword: 'strong_non_default_password',
        dbSsl: true,
        jwtSecret: 'prod_jwt_secret_distinct_and_at_least_32_chars',
        refreshSecret: 'prod_refresh_secret_distinct_and_at_least_32_chars',
        firebaseProjectId: 'real-prod-proj',
        environment: 'production',
      );
      final db = DbService(prodConfig); // not connected -> isReady == false
      final guard = RbacGuard(dbService: db);
      final res = await guard.resolveRoleDetailed(claims, wsId);
      expect(res.status, equals(RoleResolutionStatus.unavailable));
      expect(res.role, isNull);
    });
  });
}
