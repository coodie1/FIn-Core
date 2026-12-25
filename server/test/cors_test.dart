import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import 'package:server/config/env_config.dart';
import 'package:server/server_app.dart';

void main() {
  group('SEC-06: EnvConfig CORS Configuration & Validation', () {
    test('1. parses comma-separated origins with whitespace trimming', () {
      final config = EnvConfig.fromEnv({
        'ENVIRONMENT': 'test',
        'JWT_SECRET': 'test_jwt_secret_key_32_chars_min_len!',
        'REFRESH_SECRET': 'test_refresh_secret_key_32_chars!',
        'CORS_ALLOWED_ORIGINS':
            '  https://app.udharbook.app , https://admin.udharbook.app:8443  ',
      });

      expect(
        config.corsAllowedOrigins,
        equals([
          'https://app.udharbook.app',
          'https://admin.udharbook.app:8443',
        ]),
      );
      expect(config.isOriginAllowed('https://app.udharbook.app'), isTrue);
      expect(
        config.isOriginAllowed('https://admin.udharbook.app:8443'),
        isTrue,
      );
      expect(config.isOriginAllowed('https://evil.com'), isFalse);
    });

    test('2. rejects malformed origins in CORS_ALLOWED_ORIGINS', () {
      // Missing scheme
      expect(
        () => EnvConfig.fromEnv({
          'ENVIRONMENT': 'development',
          'JWT_SECRET': 'test_jwt_secret_key_32_chars_min_len!',
          'REFRESH_SECRET': 'test_refresh_secret_key_32_chars!',
          'CORS_ALLOWED_ORIGINS': 'app.udharbook.app',
        }),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Malformed origin'),
          ),
        ),
      );

      // Path in origin
      expect(
        () => EnvConfig.fromEnv({
          'ENVIRONMENT': 'development',
          'JWT_SECRET': 'test_jwt_secret_key_32_chars_min_len!',
          'REFRESH_SECRET': 'test_refresh_secret_key_32_chars!',
          'CORS_ALLOWED_ORIGINS': 'https://app.udharbook.app/api',
        }),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Malformed origin'),
          ),
        ),
      );

      // Unsupported scheme
      expect(
        () => EnvConfig.fromEnv({
          'ENVIRONMENT': 'development',
          'JWT_SECRET': 'test_jwt_secret_key_32_chars_min_len!',
          'REFRESH_SECRET': 'test_refresh_secret_key_32_chars!',
          'CORS_ALLOWED_ORIGINS': 'ftp://app.udharbook.app',
        }),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Malformed origin'),
          ),
        ),
      );
    });

    test('3. Wildcard is rejected in production configuration', () {
      expect(
        () => EnvConfig.fromEnv({
          'ENVIRONMENT': 'production',
          'JWT_SECRET': 'prod_jwt_secret_strong_32_chars_min!!',
          'REFRESH_SECRET': 'prod_refresh_secret_strong_32_chars!',
          'APP_DB_PASSWORD': 'prod_custom_db_password_12345!',
          'DB_PASSWORD': 'prod_custom_owner_password_12345!',
          'DB_SSL': 'true',
          'FIREBASE_PROJECT_ID': 'udharbook-prod',
          'CORS_ALLOWED_ORIGINS': '*',
        }),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains(
              'Wildcard "*" is strictly forbidden in CORS_ALLOWED_ORIGINS in production mode',
            ),
          ),
        ),
      );

      expect(
        () => EnvConfig.fromEnv({
          'ENVIRONMENT': 'production',
          'JWT_SECRET': 'prod_jwt_secret_strong_32_chars_min!!',
          'REFRESH_SECRET': 'prod_refresh_secret_strong_32_chars!',
          'APP_DB_PASSWORD': 'prod_custom_db_password_12345!',
          'DB_PASSWORD': 'prod_custom_owner_password_12345!',
          'DB_SSL': 'true',
          'FIREBASE_PROJECT_ID': 'udharbook-prod',
          'CORS_ALLOWED_ORIGINS': 'https://app.udharbook.app, *',
        }),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains(
              'Wildcard "*" is strictly forbidden in CORS_ALLOWED_ORIGINS in production mode',
            ),
          ),
        ),
      );
    });

    test('4. Missing production allowlist fails closed', () {
      final config = EnvConfig.fromEnv({
        'ENVIRONMENT': 'production',
        'JWT_SECRET': 'prod_jwt_secret_strong_32_chars_min!!',
        'REFRESH_SECRET': 'prod_refresh_secret_strong_32_chars!',
        'APP_DB_PASSWORD': 'prod_custom_db_password_12345!',
        'DB_PASSWORD': 'prod_custom_owner_password_12345!',
        'DB_SSL': 'true',
        'FIREBASE_PROJECT_ID': 'udharbook-prod',
        // CORS_ALLOWED_ORIGINS omitted
      });

      expect(config.corsAllowedOrigins, isEmpty);
      // In production with empty allowlist, all cross-origin requests are rejected
      expect(config.isOriginAllowed('https://app.udharbook.app'), isFalse);
      expect(config.isOriginAllowed('http://localhost:3000'), isFalse);
      expect(config.isOriginAllowed('http://127.0.0.1:8080'), isFalse);
    });

    test('5. Development localhost with dynamic port is allowed', () {
      final config = EnvConfig.fromEnv({
        'ENVIRONMENT': 'development',
        'JWT_SECRET': 'test_jwt_secret_key_32_chars_min_len!',
        'REFRESH_SECRET': 'test_refresh_secret_key_32_chars!',
        // CORS_ALLOWED_ORIGINS omitted: defaults to local origins
      });

      expect(config.isOriginAllowed('http://localhost'), isTrue);
      expect(config.isOriginAllowed('http://localhost:3000'), isTrue);
      expect(config.isOriginAllowed('http://localhost:54321'), isTrue);
      expect(config.isOriginAllowed('http://127.0.0.1'), isTrue);
      expect(config.isOriginAllowed('http://127.0.0.1:8080'), isTrue);
      expect(config.isOriginAllowed('http://127.0.0.1:42000'), isTrue);
    });

    test('6. Arbitrary external development origin is rejected', () {
      final config = EnvConfig.fromEnv({
        'ENVIRONMENT': 'development',
        'JWT_SECRET': 'test_jwt_secret_key_32_chars_min_len!',
        'REFRESH_SECRET': 'test_refresh_secret_key_32_chars!',
      });

      expect(config.isOriginAllowed('https://evil.com'), isFalse);
      expect(config.isOriginAllowed('http://attacker.org:8080'), isFalse);
      expect(config.isOriginAllowed('http://localhost.evil.com'), isFalse);
    });
  });

  group('SEC-06: HTTP CORS Middleware & Request Lifecycle', () {
    late ServerApp app;
    late dynamic serverInstance;
    late String serverUrl;
    late http.Client client;

    final testAllowedOrigin = 'https://app.udharbook.app';
    final testAllowedLocalOrigin = 'http://localhost:3000';
    final testDisallowedOrigin = 'https://untrusted-attacker.com';

    setUpAll(() async {
      final config = EnvConfig(
        host: 'localhost',
        port: 0,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: '',
        dbSsl: false,
        jwtSecret: 'test-jwt-secret-key-32-chars-cors-test!!',
        refreshSecret: 'test-refresh-secret-key-32-chars-cors!',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
        trustedProxies: ['127.0.0.1', '::1'],
        corsAllowedOrigins: [testAllowedOrigin],
      );

      app = ServerApp.create(config);
      serverInstance = await shelf_io.serve(app.handler, 'localhost', 0);
      serverUrl = 'http://localhost:${serverInstance.port}';
      client = http.Client();
    });

    tearDownAll(() async {
      client.close();
      await serverInstance.close(force: true);
    });

    test(
      '1. Allowed origin receives exact Access-Control-Allow-Origin',
      () async {
        final res = await client.get(
          Uri.parse('$serverUrl/health'),
          headers: {'Origin': testAllowedOrigin},
        );

        expect(res.statusCode, equals(200));
        expect(
          res.headers['access-control-allow-origin'],
          equals(testAllowedOrigin),
        );
        expect(res.headers['vary'], contains('Origin'));
      },
    );

    test('2. Untrusted origin receives no CORS permission', () async {
      final res = await client.get(
        Uri.parse('$serverUrl/health'),
        headers: {'Origin': testDisallowedOrigin},
      );

      expect(res.statusCode, equals(200));
      expect(res.headers['access-control-allow-origin'], isNull);
    });

    test('7. Allowed OPTIONS preflight works', () async {
      final request =
          http.Request('OPTIONS', Uri.parse('$serverUrl/api/v1/workspaces'))
            ..headers['Origin'] = testAllowedOrigin
            ..headers['Access-Control-Request-Method'] = 'POST'
            ..headers['Access-Control-Request-Headers'] =
                'Authorization, Content-Type';

      final streamedRes = await client.send(request);
      final res = await http.Response.fromStream(streamedRes);

      expect(res.statusCode, equals(200));
      expect(
        res.headers['access-control-allow-origin'],
        equals(testAllowedOrigin),
      );
      expect(res.headers['access-control-allow-methods'], contains('POST'));
      expect(res.headers['access-control-allow-methods'], contains('OPTIONS'));
      expect(res.headers['access-control-max-age'], equals('86400'));
    });

    test(
      '8. Disallowed OPTIONS preflight is rejected by browser CORS behavior',
      () async {
        final request =
            http.Request('OPTIONS', Uri.parse('$serverUrl/api/v1/workspaces'))
              ..headers['Origin'] = testDisallowedOrigin
              ..headers['Access-Control-Request-Method'] = 'POST';

        final streamedRes = await client.send(request);
        final res = await http.Response.fromStream(streamedRes);

        // Disallowed preflight must either return 403 or omit Access-Control-Allow-Origin
        expect(res.statusCode, equals(403));
        expect(res.headers['access-control-allow-origin'], isNull);
      },
    );

    test('9. Authorization header preflight is handled correctly', () async {
      final request =
          http.Request('OPTIONS', Uri.parse('$serverUrl/api/v1/workspaces'))
            ..headers['Origin'] = testAllowedLocalOrigin
            ..headers['Access-Control-Request-Method'] = 'GET'
            ..headers['Access-Control-Request-Headers'] =
                'authorization, content-type';

      final streamedRes = await client.send(request);
      final res = await http.Response.fromStream(streamedRes);

      expect(res.statusCode, equals(200));
      final allowHeaders = res.headers['access-control-allow-headers']
          ?.toLowerCase();
      expect(allowHeaders, contains('authorization'));
      expect(allowHeaders, contains('content-type'));
    });

    test('10. Access-Control-Allow-Credentials is not enabled', () async {
      final res = await client.get(
        Uri.parse('$serverUrl/health'),
        headers: {'Origin': testAllowedOrigin},
      );

      expect(res.headers['access-control-allow-credentials'], isNull);

      final preflightReq = http.Request(
        'OPTIONS',
        Uri.parse('$serverUrl/health'),
      )..headers['Origin'] = testAllowedOrigin;
      final preflightStream = await client.send(preflightReq);
      final preflightRes = await http.Response.fromStream(preflightStream);

      expect(preflightRes.headers['access-control-allow-credentials'], isNull);
    });

    test(
      '11. Allowed origins receive CORS headers on 401/403 responses',
      () async {
        // Calling protected /api/v1/auth/me without token yields 401
        final res = await client.get(
          Uri.parse('$serverUrl/api/v1/auth/me'),
          headers: {'Origin': testAllowedOrigin},
        );

        expect(res.statusCode, equals(401));
        expect(
          res.headers['access-control-allow-origin'],
          equals(testAllowedOrigin),
        );
        expect(res.headers['vary'], contains('Origin'));
      },
    );

    test(
      '12. Disallowed origins receive no permissive headers on error responses',
      () async {
        final res = await client.get(
          Uri.parse('$serverUrl/api/v1/auth/me'),
          headers: {'Origin': testDisallowedOrigin},
        );

        expect(res.statusCode, equals(401));
        expect(res.headers['access-control-allow-origin'], isNull);
      },
    );

    test('13. OpenAPI endpoint follows global policy', () async {
      // Allowed origin gets exact allow-origin header
      final allowedRes = await client.get(
        Uri.parse('$serverUrl/docs/openapi.yaml'),
        headers: {'Origin': testAllowedOrigin},
      );
      expect(allowedRes.statusCode, equals(200));
      expect(
        allowedRes.headers['access-control-allow-origin'],
        equals(testAllowedOrigin),
      );
      expect(
        allowedRes.headers['access-control-allow-origin'],
        isNot(equals('*')),
      );

      // Disallowed origin gets NO allow-origin header
      final disallowedRes = await client.get(
        Uri.parse('$serverUrl/docs/openapi.yaml'),
        headers: {'Origin': testDisallowedOrigin},
      );
      expect(disallowedRes.statusCode, equals(200));
      expect(disallowedRes.headers['access-control-allow-origin'], isNull);

      // Request without Origin gets NO allow-origin header
      final nativeRes = await client.get(
        Uri.parse('$serverUrl/docs/openapi.yaml'),
      );
      expect(nativeRes.statusCode, equals(200));
      expect(nativeRes.headers['access-control-allow-origin'], isNull);
    });

    test('17. Existing non-browser API clients remain functional', () async {
      // Requests without Origin header (curl, mobile, server-to-server) pass through normally
      final res = await client.get(Uri.parse('$serverUrl/health'));
      expect(res.statusCode, equals(200));
      expect(res.headers['access-control-allow-origin'], isNull);

      final body = jsonDecode(res.body);
      expect(body['status'], equals('degraded'));
      expect(body['database'], equals('disconnected'));
    });
  });

  group('SEC-06: WebSocket Handshake Origin Validation', () {
    late ServerApp app;
    late dynamic serverInstance;
    late String wsUrl;

    final testAllowedOrigin = 'https://app.udharbook.app';
    final testDisallowedOrigin = 'https://attacker.example.com';

    setUpAll(() async {
      final config = EnvConfig(
        host: 'localhost',
        port: 0,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: '',
        dbSsl: false,
        jwtSecret: 'test-jwt-secret-key-32-chars-cors-test!!',
        refreshSecret: 'test-refresh-secret-key-32-chars-cors!',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
        trustedProxies: ['127.0.0.1', '::1'],
        corsAllowedOrigins: [testAllowedOrigin],
      );

      app = ServerApp.create(config);
      serverInstance = await shelf_io.serve(app.handler, 'localhost', 0);
      wsUrl = 'ws://localhost:${serverInstance.port}';
    });

    tearDownAll(() async {
      await serverInstance.close(force: true);
    });

    test('14. WebSocket handshake rejects untrusted browser origins', () async {
      expect(
        () async => await WebSocket.connect(
          '$wsUrl/api/v1/sync/ws',
          headers: {'Origin': testDisallowedOrigin},
        ),
        throwsA(
          isA<WebSocketException>().having(
            (e) => e.toString(),
            'toString',
            contains('403'),
          ),
        ),
      );
    });

    test(
      '15. WebSocket handshake accepts configured browser origins',
      () async {
        final ws = await WebSocket.connect(
          '$wsUrl/api/v1/sync/ws',
          headers: {'Origin': testAllowedOrigin},
        );

        expect(ws.readyState, equals(WebSocket.open));
        await ws.close();
      },
    );

    test(
      '16. Native WebSocket requests without Origin remain compatible',
      () async {
        final ws = await WebSocket.connect('$wsUrl/api/v1/sync/ws');

        expect(ws.readyState, equals(WebSocket.open));
        await ws.close();
      },
    );
  });
}
