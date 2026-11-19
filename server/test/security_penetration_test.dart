import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/server_app.dart';

void main() {
  late ServerApp app;
  late http.Client client;
  late String serverUrl;
  dynamic serverInstance;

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
      jwtSecret: 'test-secret-key-32-chars-long-security',
      refreshSecret: 'test-refresh-secret-32-chars-long',
      firebaseProjectId: 'udharbook-test',
      enableMockAuth: true,
      environment: 'test',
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

  group('T1 & T10: Token Forgery and Tampering Mitigation', () {
    test('rejects forged JWT tokens with 401 Unauthorized', () async {
      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/auth/me'),
        headers: {'authorization': 'Bearer forged.token.signature'},
      );
      expect(res.statusCode, equals(401));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('UNAUTHORIZED'));
    });

    test('rejects tampered tokens with manipulated payload', () async {
      // Validly login User 1
      final loginRes = await client.post(
        Uri.parse('$serverUrl/api/v1/auth/login'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'idToken': 'mock-uid-alice:alice@udharbook.app:Alice',
        }),
      );
      final loginData = jsonDecode(loginRes.body) as Map<String, dynamic>;
      final validToken = loginData['access_token'] as String;

      // Tamper with the token parts
      final parts = validToken.split('.');
      final tamperedPayload = base64Url.encode(
        utf8.encode(
          jsonEncode({
            'uid': 'alice',
            'email': 'alice@udharbook.app',
            'workspaces': {'ws-unauthorized': 'owner'},
          }),
        ),
      );

      final tamperedToken = '${parts[0]}.$tamperedPayload.${parts[2]}';

      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/auth/me'),
        headers: {'authorization': 'Bearer $tamperedToken'},
      );
      expect(res.statusCode, equals(401));
    });
  });

  group('T2: IDOR (Insecure Direct Object Reference) Prevention', () {
    test('rejects access when user attempts to access workspace they do not belong to', () async {
      // Login User who only belongs to 'ws-alice'
      final userClaims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-alice',
          email: 'alice@udharbook.app',
          workspaces: {'ws-alice': 'editor'},
        ),
      );

      final token = userClaims.accessToken;

      // Alice tries to create a transaction in Bob's workspace 'ws-bob'
      final res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/ws-bob/transactions'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'id': 'tx-idor-1',
          'type': 'expense',
          'description': 'Sneaky expense',
          'amount_paisa': 10000,
          'date': DateTime.now().toIso8601String(),
        }),
      );

      // Must be 403 Forbidden
      expect(res.statusCode, equals(403));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('FORBIDDEN'));
    });

    test('rejects sync pull for alien workspace', () async {
      final userClaims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-charlie',
          email: 'charlie@udharbook.app',
          workspaces: {'ws-charlie': 'owner'},
        ),
      );

      final res = await client.get(
        Uri.parse(
          '$serverUrl/api/v1/workspaces/ws-other/sync/pull?since_version=0',
        ),
        headers: {'authorization': 'Bearer ${userClaims.accessToken}'},
      );

      expect(res.statusCode, equals(403));
    });
  });

  group('T4: Privilege Escalation Prevention', () {
    test('viewer role cannot create or modify transactions', () async {
      // User with 'viewer' role in ws-read-only
      final claims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-viewer',
          email: 'viewer@udharbook.app',
          workspaces: {'ws-read-only': 'viewer'},
        ),
      );

      final res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/ws-read-only/transactions'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer ${claims.accessToken}',
        },
        body: jsonEncode({
          'id': 'tx-unauthorized',
          'type': 'expense',
          'description': 'Hacked expense attempt',
          'amount_paisa': 100000,
        }),
      );

      expect(res.statusCode, equals(403));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('FORBIDDEN'));
    });

    test(
      'editor role cannot view audit logs (requires admin or owner)',
      () async {
        // User with 'editor' role
        final claims = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: 'user-editor',
            email: 'editor@udharbook.app',
            workspaces: {'ws-active': 'editor'},
          ),
        );

        final res = await client.get(
          Uri.parse('$serverUrl/api/v1/workspaces/ws-active/audit-log'),
          headers: {'authorization': 'Bearer ${claims.accessToken}'},
        );

        expect(res.statusCode, equals(403));
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        expect(body['error']['code'], equals('FORBIDDEN'));
      },
    );

    test('admin role is permitted to view audit logs', () async {
      final claims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-admin',
          email: 'admin@udharbook.app',
          workspaces: {'ws-active': 'admin'},
        ),
      );

      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/ws-active/audit-log'),
        headers: {'authorization': 'Bearer ${claims.accessToken}'},
      );

      expect(res.statusCode, equals(200));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['workspace_id'], equals('ws-active'));
      expect(body['entries'], isA<List>());
    });
  });

  group('T6: SQL Injection Defense', () {
    // Note: Unit/offline smoke test with simulated storage. Full live PostgreSQL 16
    // database-backed integration tests under the unprivileged application role
    // (udharbook_app) are in server/test/postgres_rls_integration_test.dart
    test('handles malicious SQL strings in entity payload safely without injection', () async {
      const workspaceId = '9e0c78c0-6fce-4841-ab2f-e20366b66e65';
      final claims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-admin',
          email: 'admin@udharbook.app',
          workspaces: {workspaceId: 'admin'},
        ),
      );

      const sqlInjectionString = "'; DROP TABLE users; --";

      final res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$workspaceId/transactions'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer ${claims.accessToken}',
        },
        body: jsonEncode({
          'id': '49e4d580-0a2b-42ef-97b7-5a33118d2777',
          'workspace_id': workspaceId,
          'type': 'expense',
          'description': sqlInjectionString,
          'amount_paisa': 50000,
          'date': DateTime.now().toIso8601String(),
        }),
      );

      // Successfully processed without SQL crashes or table truncation
      expect(res.statusCode, equals(200));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['data']['description'], equals(sqlInjectionString));
    });
  });
}
