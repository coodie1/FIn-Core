import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/server_app.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

void main() {
  const uuid = Uuid();
  final testWorkspaceId = uuid.v4();

  group('End-to-End API Integration Tests', () {
    late Handler handler;
    late String accessToken;
    late String userId;

    setUp(() async {
      final config = EnvConfig(
        host: '0.0.0.0',
        port: 8080,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: 'password',
        dbSsl: false,
        jwtSecret: 'test_secret_for_e2e_api_tests_min_32_chars',
        refreshSecret: 'test_refresh_secret_for_e2e_api_tests_min_32',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
      );
      final app = ServerApp.create(config);
      handler = app.handler;

      // 1. Authenticate via /api/v1/auth/login
      final loginReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/auth/login'),
        body: jsonEncode({
          'idToken': 'mock-e2e-uid-100:e2e@udharbook.app:E2E Test User',
          'deviceId': 'device-e2e-1',
        }),
        headers: {'content-type': 'application/json'},
      );

      final loginRes = await handler(loginReq);
      expect(loginRes.statusCode, equals(200));

      final loginData = jsonDecode(await loginRes.readAsString());
      accessToken = loginData['access_token'];
      userId = loginData['user']['id'];
      expect(accessToken, isNotEmpty);
      expect(userId, isNotEmpty);

      // Generate claims with testWorkspaceId
      final customClaims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: userId,
          email: 'e2e@udharbook.app',
          workspaces: {testWorkspaceId: 'owner', 'default-workspace': 'owner'},
          deviceId: 'device-e2e-1',
        )
      );
      accessToken = customClaims.accessToken;
    });

    test('GET /api/v1/auth/me returns authenticated profile', () async {
      final req = Request(
        'GET',
        Uri.parse('http://localhost/api/v1/auth/me'),
        headers: {'Authorization': 'Bearer $accessToken'},
      );

      final res = await handler(req);
      expect(res.statusCode, equals(200));

      final data = jsonDecode(await res.readAsString());
      expect(data['id'], equals(userId));
      expect(data['email'], equals('e2e@udharbook.app'));
    });

    test('POST /api/v1/workspaces creates new workspace', () async {
      final req = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces'),
        body: jsonEncode({
          'name': 'Lahore Office Ledger',
          'type': 'business',
          'color': '#0F766E',
        }),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );

      final res = await handler(req);
      expect(res.statusCode, equals(200));

      final data = jsonDecode(await res.readAsString());
      expect(data['name'], equals('Lahore Office Ledger'));
      expect(data['role'], equals('owner'));
    });

    test('POST /api/v1/workspaces/<id>/transactions validates and accepts valid transaction', () async {
      final wsId = testWorkspaceId; // User has owner role here
      final txnId = uuid.v4();

      final req = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/transactions'),
        body: jsonEncode({
          'id': txnId,
          'description': 'Electricity Bill Gulberg',
          'amount_paisa': 1250000, // Rs 12,500.00
          'type': 'expense',
          'date': '2026-10-19T10:00:00Z',
          'category': 'electricity',
          'payment_method': 'bankTransfer',
        }),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );

      final res = await handler(req);
      expect(res.statusCode, equals(200));
    });

    test('POST /api/v1/workspaces/<id>/transactions rejects zero amount with 422 VALIDATION_ERROR', () async {
      final wsId = testWorkspaceId;

      final req = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/transactions'),
        body: jsonEncode({
          'id': uuid.v4(),
          'description': 'Invalid zero transaction',
          'amount_paisa': 0,
          'type': 'expense',
          'date': '2026-10-19T10:00:00Z',
        }),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );

      final res = await handler(req);
      expect(res.statusCode, equals(422));

      final data = jsonDecode(await res.readAsString());
      expect(data['error']['code'], equals('VALIDATION_ERROR'));
      expect(data['error']['details'], isNotEmpty);
      expect(data['error']['details'][0]['field'], equals('amount_paisa'));
    });

    test('POST /api/v1/workspaces/<id>/shared-expenses validates Largest Remainder share sum', () async {
      final wsId = testWorkspaceId;
      final p1 = uuid.v4();
      final p2 = uuid.v4();

      // Total 50000, shares: 25000 + 25000 = 50000 (valid)
      final validReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/shared-expenses'),
        body: jsonEncode({
          'id': uuid.v4(),
          'description': 'Team Lunch',
          'total_paisa': 50000,
          'split_method': 'equal',
          'date': '2026-10-19T13:00:00Z',
          'participants': [
            {'person_id': p1, 'assigned_share_paisa': 25000},
            {'person_id': p2, 'assigned_share_paisa': 25000},
          ],
        }),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );

      final validRes = await handler(validReq);
      expect(validRes.statusCode, equals(200));

      // Broken sum: 25000 + 24000 = 49000 != 50000 (rejected with 422)
      final invalidReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$wsId/shared-expenses'),
        body: jsonEncode({
          'id': uuid.v4(),
          'description': 'Team Lunch',
          'total_paisa': 50000,
          'split_method': 'equal',
          'date': '2026-10-19T13:00:00Z',
          'participants': [
            {'person_id': p1, 'assigned_share_paisa': 25000},
            {'person_id': p2, 'assigned_share_paisa': 24000},
          ],
        }),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );

      final invalidRes = await handler(invalidReq);
      expect(invalidRes.statusCode, equals(422));

      final err = jsonDecode(await invalidRes.readAsString());
      expect(err['error']['code'], equals('VALIDATION_ERROR'));
    });
  });
}
