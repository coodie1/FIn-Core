import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/rbac/roles.dart';
import 'package:server/server_app.dart';

void main() {
  Map<String, String> validProdEnv() => {
        'ENVIRONMENT': 'production',
        'APP_DB_PASSWORD': 'valid_strong_app_db_password_123',
        'DB_PASSWORD': 'valid_strong_owner_db_password_123',
        'DB_SSL': 'true',
        'FIREBASE_PROJECT_ID': 'udharbook-prod-project',
        'JWT_SECRET': 'valid_prod_jwt_secret_key_32_chars_min!',
        'REFRESH_SECRET': 'valid_prod_refresh_secret_key_32_chars!',
      };

  group('GAP-16: Production EnvConfig Hardening', () {
    test('accepts fully hardened production configuration', () {
      final cfg = EnvConfig.fromEnv(validProdEnv());
      expect(cfg.isProduction, isTrue);
      expect(cfg.dbSsl, isTrue);
      expect(cfg.dbPassword, equals('valid_strong_owner_db_password_123'));
      expect(cfg.firebaseProjectId, equals('udharbook-prod-project'));
      expect(cfg.port, equals(8080));
      expect(cfg.dbPort, equals(5432));
    });

    test('rejects missing, empty, or default DB_PASSWORD in production', () {
      for (final bad in [null, '', '   ', 'postgres']) {
        final env = validProdEnv();
        if (bad == null) {
          env.remove('DB_PASSWORD');
        } else {
          env['DB_PASSWORD'] = bad;
        }
        expect(
          () => EnvConfig.fromEnv(env),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('DB_PASSWORD'),
            ),
          ),
        );
      }
    });

    test('requires DB_SSL=true in production', () {
      for (final bad in [null, 'false', 'FALSE', 'disable', 'no']) {
        final env = validProdEnv();
        if (bad == null) {
          env.remove('DB_SSL');
        } else {
          env['DB_SSL'] = bad;
        }
        expect(
          () => EnvConfig.fromEnv(env),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('DB_SSL=true'),
            ),
          ),
        );
      }
    });

    test('rejects missing, empty, or default FIREBASE_PROJECT_ID in production', () {
      for (final bad in [null, '', '   ', 'udharbook-app']) {
        final env = validProdEnv();
        if (bad == null) {
          env.remove('FIREBASE_PROJECT_ID');
        } else {
          env['FIREBASE_PROJECT_ID'] = bad;
        }
        expect(
          () => EnvConfig.fromEnv(env),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('FIREBASE_PROJECT_ID'),
            ),
          ),
        );
      }
    });

    test('fails fast on non-numeric or out-of-range PORT and DB_PORT', () {
      for (final badPort in ['abc', '8080px']) {
        final env = validProdEnv()..['PORT'] = badPort;
        expect(() => EnvConfig.fromEnv(env), throwsA(isA<FormatException>()));
      }
      for (final badPort in ['0', '-1', '65536', '99999']) {
        final env = validProdEnv()..['PORT'] = badPort;
        expect(() => EnvConfig.fromEnv(env), throwsA(isA<StateError>()));
      }

      for (final badDbPort in ['not-a-port', '5432.5']) {
        final env = validProdEnv()..['DB_PORT'] = badDbPort;
        expect(() => EnvConfig.fromEnv(env), throwsA(isA<FormatException>()));
      }
      for (final badDbPort in ['0', '-5432', '65536']) {
        final env = validProdEnv()..['DB_PORT'] = badDbPort;
        expect(() => EnvConfig.fromEnv(env), throwsA(isA<StateError>()));
      }
    });

    test('rejects wildcard TRUSTED_PROXIES=* in production', () {
      for (final bad in ['*', '127.0.0.1, *']) {
        final env = validProdEnv()..['TRUSTED_PROXIES'] = bad;
        expect(
          () => EnvConfig.fromEnv(env),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('TRUSTED_PROXIES'),
            ),
          ),
        );
      }
    });

    test('preserves development and test defaults when non-production', () {
      final dev = EnvConfig.fromEnv({'ENVIRONMENT': 'development'});
      expect(dev.isProduction, isFalse);
      expect(dev.dbPassword, equals('postgres'));
      expect(dev.dbSsl, isFalse);
      expect(dev.firebaseProjectId, equals('udharbook-app'));
      expect(dev.port, equals(8080));
      expect(dev.dbPort, equals(5432));

      final testCfg = EnvConfig.fromEnv({'ENVIRONMENT': 'test'});
      expect(testCfg.isProduction, isFalse);
    });
  });

  group('GAP-05: Fail-Closed Production Boot, Auth, Routes & RBAC', () {
    late ServerApp prodApp;
    late String token;
    const wsId = '11111111-1111-4111-8111-111111111111';
    const userId = '22222222-2222-4222-8222-222222222222';

    setUp(() {
      final cfg = EnvConfig.fromEnv(validProdEnv());
      prodApp = ServerApp.create(cfg); // dbService.isAvailable == false
      token = prodApp.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: userId,
              email: 'prod@udharbook.app',
              workspaces: {wsId: 'owner', 'default-workspace': 'owner'},
              deviceId: 'dev-1',
            ),
          )
          .accessToken;
    });

    Future<void> expectServiceUnavailable(Response res) async {
      expect(res.statusCode, equals(503));
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(body['error']['code'], equals('SERVICE_UNAVAILABLE'));
    }

    test('RbacGuard denies access and disables JWT/in-memory fallback in production when DB is offline', () async {
      prodApp.rbacGuard.addMembership(wsId, userId, WorkspaceRole.owner);
      final claims = prodApp.jwtService.verifyAccessToken(token);

      final role = await prodApp.rbacGuard.resolveRole(claims, wsId);
      expect(role, isNull);

      final guardHandler = prodApp.rbacGuard.requirePermission(
        wsId,
        Permission.viewWorkspace,
        (_) => Response.ok('OK'),
      );
      final res = await guardHandler(
        Request(
          'GET',
          Uri.parse('http://localhost/protected'),
          context: {'auth': claims},
        ),
      );
      await expectServiceUnavailable(res);
    });

    test('AuthRoutes fail closed with 503 in production when DB is offline (no in-memory tokens)', () async {
      final refreshToken = prodApp.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: userId,
              email: 'prod@udharbook.app',
              workspaces: {wsId: 'owner'},
              deviceId: 'dev-1',
            ),
          )
          .refreshToken;

      final loginRes = await prodApp.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'idToken': 'mock-token'}),
        ),
      );
      // Either 401 (verifier rejects mock token in prod) or 503 if verified — never 200.
      expect(loginRes.statusCode, anyOf(401, 503));
      expect(prodApp.authRoutes.inMemoryRefreshTokens, isEmpty);

      final refreshRes = await prodApp.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'refreshToken': refreshToken, 'deviceId': 'dev-1'}),
        ),
      );
      await expectServiceUnavailable(refreshRes);

      final logoutRes = await prodApp.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/logout'),
          headers: {
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
          },
          body: jsonEncode({'refreshToken': refreshToken}),
        ),
      );
      await expectServiceUnavailable(logoutRes);

      final sessionsRes = await prodApp.handler(
        Request(
          'GET',
          Uri.parse('http://localhost/api/v1/auth/sessions'),
          headers: {'authorization': 'Bearer $token'},
        ),
      );
      await expectServiceUnavailable(sessionsRes);

      final revokeOneRes = await prodApp.handler(
        Request(
          'DELETE',
          Uri.parse('http://localhost/api/v1/auth/sessions/sess-1'),
          headers: {'authorization': 'Bearer $token'},
        ),
      );
      await expectServiceUnavailable(revokeOneRes);

      final revokeAllRes = await prodApp.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/sessions/revoke-all'),
          headers: {'authorization': 'Bearer $token'},
        ),
      );
      await expectServiceUnavailable(revokeAllRes);
    });

    test('WorkspaceRoutes fail closed with 503 in production when DB is offline', () async {
      final headers = {
        'content-type': 'application/json',
        'authorization': 'Bearer $token',
      };

      await expectServiceUnavailable(
        await prodApp.handler(
          Request('GET', Uri.parse('http://localhost/api/v1/workspaces'), headers: headers),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces'),
            headers: headers,
            body: jsonEncode({'name': 'Prod Ledger'}),
          ),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/invitations'),
            headers: headers,
            body: jsonEncode({'email': 'invitee@udharbook.app', 'role': 'viewer'}),
          ),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/invitations/accept'),
            headers: headers,
            body: jsonEncode({'invite_code': 'abc123'}),
          ),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'GET',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/members'),
            headers: headers,
          ),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'GET',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/audit-log'),
            headers: headers,
          ),
        ),
      );
      expect(prodApp.workspaceRoutes.inMemoryWorkspaces, isEmpty);
      expect(prodApp.workspaceRoutes.inMemoryInvitations, isEmpty);
    });

    test('EntityRoutes fail closed with 503 in production when DB is offline', () async {
      final headers = {
        'content-type': 'application/json',
        'authorization': 'Bearer $token',
      };

      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/persons'),
            headers: headers,
            body: jsonEncode({'name': 'Alice'}),
          ),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/transactions'),
            headers: headers,
            body: jsonEncode({
              'type': 'expense',
              'amount_paisa': 5000,
              'description': 'Test',
            }),
          ),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'DELETE',
            Uri.parse(
              'http://localhost/api/v1/workspaces/$wsId/transactions/33333333-3333-4333-8333-333333333333',
            ),
            headers: headers,
          ),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/shared-expenses'),
            headers: headers,
            body: jsonEncode({'description': 'Split', 'total_paisa': 1000}),
          ),
        ),
      );
      await expectServiceUnavailable(
        await prodApp.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/settlements'),
            headers: headers,
            body: jsonEncode({
              'from_person_id': '33333333-3333-4333-8333-333333333333',
              'to_person_id': '44444444-4444-4444-8444-444444444444',
              'amount_paisa': 1000,
            }),
          ),
        ),
      );
    });

    test('bin/server.dart exits non-zero when production DB is unreachable', () async {
      final env = {
        ...validProdEnv(),
        'DB_HOST': '127.0.0.1',
        'DB_PORT': '59999', // Closed ephemeral port -> fast connection refusal
      };
      final result = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'bin/server.dart'],
        environment: env,
        includeParentEnvironment: true,
      );
      expect(result.exitCode, isNonZero);
      expect(
        result.stderr.toString(),
        contains('Refusing to start in in-memory fallback mode'),
      );
    });
  });
}
