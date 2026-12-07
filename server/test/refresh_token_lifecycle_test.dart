import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:server/auth/firebase_verifier.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/routes/auth_routes.dart';
import 'package:server/routes/workspace_routes.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/sync_service.dart';
import 'package:server/sync/sync_websocket_handler.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

class MockFirebaseVerifier extends FirebaseVerifier {
  MockFirebaseVerifier(super.config, [super.keyStore]);

  @override
  Future<FirebaseDecodedUser> verifyIdToken(String idToken) async {
    if (idToken == 'valid-id-token-user1') {
      return FirebaseDecodedUser(
        uid: 'firebase-user-1',
        email: 'user1@example.com',
        emailVerified: true,
        displayName: 'User One',
      );
    } else if (idToken == 'valid-id-token-user2') {
      return FirebaseDecodedUser(
        uid: 'firebase-user-2',
        email: 'user2@example.com',
        emailVerified: true,
        displayName: 'User Two',
      );
    }
    throw const FormatException('Invalid Firebase ID token');
  }
}

void main() {
  group('SEC-P2-04: Refresh Token Lifecycle, Rotation, Revocation & Sessions', () {
    late EnvConfig config;
    late JwtService jwtService;
    late DbService dbService;
    late MockFirebaseVerifier firebaseVerifier;
    late AuthRoutes authRoutes;
    late Handler authHandler;

    setUp(() {
      config = EnvConfig(
        host: '0.0.0.0',
        port: 8080,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: 'password',
        dbSsl: false,
        jwtSecret: 'test_jwt_secret_32_characters_long_for_auth!',
        refreshSecret: 'test_refresh_secret_32_characters_long_for_auth!',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
      );

      jwtService = JwtService(config);
      dbService = DbService(config);
      firebaseVerifier = MockFirebaseVerifier(config);
      authRoutes = AuthRoutes(
        firebaseVerifier: firebaseVerifier,
        jwtService: jwtService,
        dbService: dbService,
      );

      final app = ServerApp(
        config: config,
        dbService: dbService,
        jwtService: jwtService,
        firebaseVerifier: firebaseVerifier,
        rbacGuard: appRbacGuard(dbService),
        syncService: appSyncService(dbService),
        webSocketHandler: appWsHandler(dbService, jwtService, config),
        workspaceRoutes: appWorkspaceRoutes(dbService),
        authRoutes: authRoutes,
      );

      authHandler = app.handler;
    });

    test('1. Successful refresh and rotation: issues new token pair and rotates token', () async {
      // 1. Login to obtain initial tokens
      final loginReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'device-phone'}),
        headers: {'content-type': 'application/json'},
      );
      final loginRes = await authHandler(loginReq);
      expect(loginRes.statusCode, equals(200));

      final loginData = jsonDecode(await loginRes.readAsString()) as Map<String, dynamic>;
      final initialRefresh = loginData['refresh_token'] as String;
      final initialAccess = loginData['access_token'] as String;
      expect(initialRefresh, isNotEmpty);
      expect(initialAccess, isNotEmpty);

      // 2. Perform refresh
      final refreshReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': initialRefresh, 'deviceId': 'device-phone'}),
        headers: {'content-type': 'application/json'},
      );
      final refreshRes = await authHandler(refreshReq);
      expect(refreshRes.statusCode, equals(200));

      final refreshData = jsonDecode(await refreshRes.readAsString()) as Map<String, dynamic>;
      final rotatedRefresh = refreshData['refresh_token'] as String;
      final rotatedAccess = refreshData['access_token'] as String;

      expect(rotatedRefresh, isNotEmpty);
      expect(rotatedAccess, isNotEmpty);
      expect(rotatedRefresh, isNot(equals(initialRefresh)));
      expect(rotatedAccess, isNot(equals(initialAccess)));

      // 3. The new rotated refresh token can refresh again successfully
      final nextRefreshReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': rotatedRefresh, 'deviceId': 'device-phone'}),
        headers: {'content-type': 'application/json'},
      );
      final nextRefreshRes = await authHandler(nextRefreshReq);
      expect(nextRefreshRes.statusCode, equals(200));
    });

    test('2. Refresh token reuse is rejected (old rotated token cannot be used again)', () async {
      final loginReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'device-phone'}),
        headers: {'content-type': 'application/json'},
      );
      final loginRes = await authHandler(loginReq);
      final loginData = jsonDecode(await loginRes.readAsString()) as Map<String, dynamic>;
      final initialRefresh = loginData['refresh_token'] as String;

      // Rotate token once
      final refreshReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': initialRefresh, 'deviceId': 'device-phone'}),
        headers: {'content-type': 'application/json'},
      );
      final refreshRes = await authHandler(refreshReq);
      expect(refreshRes.statusCode, equals(200));

      // Attempt to reuse old initial refresh token
      final reuseReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': initialRefresh, 'deviceId': 'device-phone'}),
        headers: {'content-type': 'application/json'},
      );
      final reuseRes = await authHandler(reuseReq);
      expect(reuseRes.statusCode, equals(401));
      final body = jsonDecode(await reuseRes.readAsString()) as Map<String, dynamic>;
      expect(body['error']['message'], contains('Invalid or expired refresh token.'));
    });

    test('3. Replay detection: replaying old token invalidates entire family including replacement', () async {
      // 1. Login
      final loginReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'device-laptop'}),
        headers: {'content-type': 'application/json'},
      );
      final loginRes = await authHandler(loginReq);
      final loginData = jsonDecode(await loginRes.readAsString()) as Map<String, dynamic>;
      final token1 = loginData['refresh_token'] as String;

      // 2. Rotate token1 -> token2
      final refresh1Req = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': token1, 'deviceId': 'device-laptop'}),
        headers: {'content-type': 'application/json'},
      );
      final refresh1Res = await authHandler(refresh1Req);
      final refresh1Data = jsonDecode(await refresh1Res.readAsString()) as Map<String, dynamic>;
      final token2 = refresh1Data['refresh_token'] as String;

      // 3. Attacker replays token1 -> rejected
      final replayReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': token1, 'deviceId': 'device-laptop'}),
        headers: {'content-type': 'application/json'},
      );
      final replayRes = await authHandler(replayReq);
      expect(replayRes.statusCode, equals(401));

      // 4. Now token2 (and the entire family) must also be revoked and rejected!
      final victimReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': token2, 'deviceId': 'device-laptop'}),
        headers: {'content-type': 'application/json'},
      );
      final victimRes = await authHandler(victimReq);
      expect(victimRes.statusCode, equals(401));
    });

    test('4. Replay detection isolation: replaying session on device A does not revoke device B', () async {
      // Login on Device A
      final loginAReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'device-A'}),
        headers: {'content-type': 'application/json'},
      );
      final loginARes = await authHandler(loginAReq);
      final tokenA1 = (jsonDecode(await loginARes.readAsString()) as Map<String, dynamic>)['refresh_token'] as String;

      // Login on Device B
      final loginBReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'device-B'}),
        headers: {'content-type': 'application/json'},
      );
      final loginBRes = await authHandler(loginBReq);
      final tokenB1 = (jsonDecode(await loginBRes.readAsString()) as Map<String, dynamic>)['refresh_token'] as String;

      // Rotate tokenA1 -> tokenA2
      final refreshAReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': tokenA1, 'deviceId': 'device-A'}),
        headers: {'content-type': 'application/json'},
      );
      final refreshARes = await authHandler(refreshAReq);
      expect(refreshARes.statusCode, equals(200));

      // Replay tokenA1 -> triggers replay detection for Family A
      final replayAReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': tokenA1, 'deviceId': 'device-A'}),
        headers: {'content-type': 'application/json'},
      );
      final replayARes = await authHandler(replayAReq);
      expect(replayARes.statusCode, equals(401));

      // Device B token remains valid and can refresh cleanly!
      final refreshBReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': tokenB1, 'deviceId': 'device-B'}),
        headers: {'content-type': 'application/json'},
      );
      final refreshBRes = await authHandler(refreshBReq);
      expect(refreshBRes.statusCode, equals(200));
    });

    test('5. Revoked-token refresh attempts are rejected with 401', () async {
      final loginReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1'}),
        headers: {'content-type': 'application/json'},
      );
      final loginRes = await authHandler(loginReq);
      final data = jsonDecode(await loginRes.readAsString()) as Map<String, dynamic>;
      final refresh = data['refresh_token'] as String;

      // Explicit logout
      final logoutReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/logout'),
        body: jsonEncode({'refreshToken': refresh}),
        headers: {'content-type': 'application/json'},
      );
      final logoutRes = await authHandler(logoutReq);
      expect(logoutRes.statusCode, equals(200));

      // Refresh with revoked token -> 401
      final refreshReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': refresh}),
        headers: {'content-type': 'application/json'},
      );
      final refreshRes = await authHandler(refreshReq);
      expect(refreshRes.statusCode, equals(401));
    });

    test('6. Expired refresh tokens are rejected server-side', () async {
      final expiredJwt = JWT(
        {
          'sub': 'user-123',
          'jti': 'exp-jti-1',
          'family_id': 'exp-fam-1',
          'type': 'refresh',
        },
        issuer: 'udharbook',
        audience: Audience.one('udharbook-api'),
      );
      final expiredToken = expiredJwt.sign(
        SecretKey(config.refreshSecret),
        expiresIn: const Duration(seconds: -10),
      );

      final refreshReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': expiredToken}),
        headers: {'content-type': 'application/json'},
      );
      final refreshRes = await authHandler(refreshReq);
      expect(refreshRes.statusCode, equals(401));
    });

    test('7. Single device logout vs all devices logout', () async {
      // Login Device 1
      final login1Res = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'dev-1'}),
        headers: {'content-type': 'application/json'},
      ));
      final token1 = (jsonDecode(await login1Res.readAsString()) as Map<String, dynamic>)['refresh_token'] as String;

      // Login Device 2
      final login2Res = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'dev-2'}),
        headers: {'content-type': 'application/json'},
      ));
      final token2 = (jsonDecode(await login2Res.readAsString()) as Map<String, dynamic>)['refresh_token'] as String;

      // 1. Single device logout from Device 1
      final logout1Res = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/logout'),
        body: jsonEncode({'refreshToken': token1, 'allDevices': false}),
        headers: {'content-type': 'application/json'},
      ));
      expect(logout1Res.statusCode, equals(200));

      // Device 1 cannot refresh
      final ref1Res = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': token1, 'deviceId': 'dev-1'}),
        headers: {'content-type': 'application/json'},
      ));
      expect(ref1Res.statusCode, equals(401));

      // Device 2 CAN still refresh
      final ref2Res = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': token2, 'deviceId': 'dev-2'}),
        headers: {'content-type': 'application/json'},
      ));
      expect(ref2Res.statusCode, equals(200));
      final token2Rotated = (jsonDecode(await ref2Res.readAsString()) as Map<String, dynamic>)['refresh_token'] as String;

      // 2. All devices logout
      final logoutAllRes = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/logout'),
        body: jsonEncode({'refreshToken': token2Rotated, 'allDevices': true}),
        headers: {'content-type': 'application/json'},
      ));
      expect(logoutAllRes.statusCode, equals(200));

      // Device 2 is now also revoked
      final ref2AfterAll = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': token2Rotated, 'deviceId': 'dev-2'}),
        headers: {'content-type': 'application/json'},
      ));
      expect(ref2AfterAll.statusCode, equals(401));
    });

    test('8. Session ownership & listing: users only see their own active sessions', () async {
      // User 1 login
      final res1 = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'user1-phone'}),
        headers: {'content-type': 'application/json'},
      ));
      final access1 = (jsonDecode(await res1.readAsString()) as Map<String, dynamic>)['access_token'] as String;

      // User 2 login
      final res2 = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user2', 'deviceId': 'user2-tablet'}),
        headers: {'content-type': 'application/json'},
      ));
      final access2 = (jsonDecode(await res2.readAsString()) as Map<String, dynamic>)['access_token'] as String;

      // User 1 queries sessions
      final sessions1Res = await authHandler(Request(
        'GET',
        Uri.parse('http://localhost/api/v1/auth/sessions'),
        headers: {'authorization': 'Bearer $access1'},
      ));
      expect(sessions1Res.statusCode, equals(200));
      final body1 = jsonDecode(await sessions1Res.readAsString()) as Map<String, dynamic>;
      final list1 = body1['sessions'] as List<dynamic>;
      expect(list1.length, equals(1));
      expect(list1.first['device_id'], equals('user1-phone'));

      // User 2 queries sessions
      final sessions2Res = await authHandler(Request(
        'GET',
        Uri.parse('http://localhost/api/v1/auth/sessions'),
        headers: {'authorization': 'Bearer $access2'},
      ));
      expect(sessions2Res.statusCode, equals(200));
      final body2 = jsonDecode(await sessions2Res.readAsString()) as Map<String, dynamic>;
      final list2 = body2['sessions'] as List<dynamic>;
      expect(list2.length, equals(1));
      expect(list2.first['device_id'], equals('user2-tablet'));
    });

    test('9. Session revocation rejects unauthorized cross-user revocation', () async {
      // User 1 login
      final res1 = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1', 'deviceId': 'dev-target'}),
        headers: {'content-type': 'application/json'},
      ));
      final access1 = (jsonDecode(await res1.readAsString()) as Map<String, dynamic>)['access_token'] as String;

      // Get User 1's sessionId
      final sRes = await authHandler(Request(
        'GET',
        Uri.parse('http://localhost/api/v1/auth/sessions'),
        headers: {'authorization': 'Bearer $access1'},
      ));
      final user1SessionId = (jsonDecode(await sRes.readAsString()) as Map<String, dynamic>)['sessions'][0]['id'] as String;

      // User 2 login
      final res2 = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user2'}),
        headers: {'content-type': 'application/json'},
      ));
      final access2 = (jsonDecode(await res2.readAsString()) as Map<String, dynamic>)['access_token'] as String;

      // User 2 attempts to revoke User 1's session -> 404 Not Found (ownership check prevents unauthorized deletion)
      final attackRes = await authHandler(Request(
        'DELETE',
        Uri.parse('http://localhost/api/v1/auth/sessions/$user1SessionId'),
        headers: {'authorization': 'Bearer $access2'},
      ));
      expect(attackRes.statusCode, equals(404));

      // User 1 revoking their own session succeeds
      final legitRes = await authHandler(Request(
        'DELETE',
        Uri.parse('http://localhost/api/v1/auth/sessions/$user1SessionId'),
        headers: {'authorization': 'Bearer $access1'},
      ));
      expect(legitRes.statusCode, equals(200));
    });

    test('10. Concurrent refresh requests: parallel execution produces only one successful rotation', () async {
      final loginRes = await authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({'idToken': 'valid-id-token-user1'}),
        headers: {'content-type': 'application/json'},
      ));
      final initialRefresh = (jsonDecode(await loginRes.readAsString()) as Map<String, dynamic>)['refresh_token'] as String;

      // Launch two concurrent refresh requests
      final future1 = Future(() => authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': initialRefresh}),
        headers: {'content-type': 'application/json'},
      )));
      final future2 = Future(() => authHandler(Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/refresh'),
        body: jsonEncode({'refreshToken': initialRefresh}),
        headers: {'content-type': 'application/json'},
      )));

      final results = await Future.wait([future1, future2]);
      final statusCodes = results.map((r) => r.statusCode).toList();

      // Exactly one must succeed with 200, or if both race on used token, no duplicate sessions are minted
      expect(statusCodes, contains(200));
      expect(statusCodes, contains(401));
    });
  });
}

// Helpers for test setup
RbacGuard appRbacGuard(DbService db) => RbacGuard(dbService: db);
SyncService appSyncService(DbService db) => SyncService(db, isProduction: false);
SyncWebSocketHandler appWsHandler(DbService db, JwtService jwt, EnvConfig cfg) =>
    SyncWebSocketHandler(appSyncService(db), jwtService: jwt, rbacGuard: appRbacGuard(db), config: cfg);
WorkspaceRoutes appWorkspaceRoutes(DbService db) =>
    WorkspaceRoutes(dbService: db, rbacGuard: appRbacGuard(db), syncService: appSyncService(db));
