import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:server/auth/firebase_verifier.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/routes/auth_routes.dart';

class FailingPool implements Pool {
  final Object errorToThrow;

  FailingPool(this.errorToThrow);

  @override
  Future<Result> execute(
    dynamic query, {
    dynamic parameters,
    dynamic ignoreRows,
    dynamic queryMode,
    dynamic timeout,
  }) async {
    throw errorToThrow;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FailingDbService extends DbService {
  final Pool _failingPool;

  FailingDbService(super.config, this._failingPool);

  @override
  bool get isAvailable => true;

  @override
  Pool? get pool => _failingPool;
}

class ThrowingFirebaseVerifier extends FirebaseVerifier {
  final Object errorToThrow;

  ThrowingFirebaseVerifier(super.config, this.errorToThrow);

  @override
  Future<FirebaseDecodedUser> verifyIdToken(String idToken) async {
    throw errorToThrow;
  }
}

void main() {
  group('SEC-07: Error Disclosure Elimination in Authentication Endpoints', () {
    late EnvConfig config;
    late JwtService jwtService;
    late DbService offlineDbService;
    late FirebaseVerifier firebaseVerifier;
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
        jwtSecret: 'test_secret_for_sec07_testing_min_32_characters',
        refreshSecret: 'test_refresh_secret_sec07_min_32_chars_long',
        firebaseProjectId: 'test-sec07-project',
        enableMockAuth: true,
        environment: 'test',
      );
      jwtService = JwtService(config);
      offlineDbService = DbService(config);
      firebaseVerifier = FirebaseVerifier(config);
      authRoutes = AuthRoutes(
        firebaseVerifier: firebaseVerifier,
        jwtService: jwtService,
        dbService: offlineDbService,
      );
      authHandler = authRoutes.router.call;
    });

    group('POST /api/v1/auth/login', () {
      test('rejects malformed JSON body with 400 BAD_REQUEST and sanitized message', () async {
        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: '{ malformed json payload :::: ',
          headers: {'content-type': 'application/json'},
        );

        final res = await authHandler(req);
        expect(res.statusCode, equals(400));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('BAD_REQUEST'));
        expect(body['error']['message'], equals('Malformed JSON payload.'));
        expect(body['error']['message'], isNot(contains('FormatException')));
      });

      test(
        'rejects empty body with 400 BAD_REQUEST and clean message',
        () async {
          final req = Request(
            'POST',
            Uri.parse('http://localhost/api/v1/auth/login'),
            body: '   ',
            headers: {'content-type': 'application/json'},
          );

          final res = await authHandler(req);
          expect(res.statusCode, equals(400));

          final body =
              jsonDecode(await res.readAsString()) as Map<String, dynamic>;
          expect(body['error']['code'], equals('BAD_REQUEST'));
          expect(
            body['error']['message'],
            equals('Request body cannot be empty.'),
          );
        },
      );

      test('rejects non-object JSON payload with 400 BAD_REQUEST', () async {
        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode(['not', 'an', 'object']),
          headers: {'content-type': 'application/json'},
        );

        final res = await authHandler(req);
        expect(res.statusCode, equals(400));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('BAD_REQUEST'));
        expect(
          body['error']['message'],
          equals('Expected JSON object payload.'),
        );
      });

      test('rejects missing or empty idToken with 400 BAD_REQUEST', () async {
        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode({'deviceId': 'device-123'}),
          headers: {'content-type': 'application/json'},
        );

        final res = await authHandler(req);
        expect(res.statusCode, equals(400));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('BAD_REQUEST'));
        expect(
          body['error']['message'],
          equals('Missing required field: idToken'),
        );
      });

      test(
        'rejects invalid Firebase token with generic 401 UNAUTHORIZED message',
        () async {
          final req = Request(
            'POST',
            Uri.parse('http://localhost/api/v1/auth/login'),
            body: jsonEncode({
              'idToken': 'completely.invalid.token.signature',
              'deviceId': 'device-123',
            }),
            headers: {'content-type': 'application/json'},
          );

          final res = await authHandler(req);
          expect(res.statusCode, equals(401));

          final body =
              jsonDecode(await res.readAsString()) as Map<String, dynamic>;
          expect(body['error']['code'], equals('UNAUTHORIZED'));
          expect(body['error']['message'], equals('Invalid credentials.'));
          // Verify no raw exception details are leaked
          expect(body['error']['message'], isNot(contains('FormatException')));
          expect(body['error']['message'], isNot(contains('segments')));
          expect(
            body['error']['message'],
            isNot(contains('Authentication failed:')),
          );
        },
      );

      test('simulated database failure during login returns 500 without leaking SQL or DB info', () async {
        const sensitiveDbError =
            'PgException(severity: FATAL, message: table "users" does not exist in schema "public" at 10.0.0.42:5432)';
        final failingDb = FailingDbService(
          config,
          FailingPool(const SocketException(sensitiveDbError)),
        );

        final routesWithFailingDb = AuthRoutes(
          firebaseVerifier: firebaseVerifier,
          jwtService: jwtService,
          dbService: failingDb,
        );

        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode({
            'idToken': 'mock-sec07-user:user@example.com:SEC07 User',
            'deviceId': 'device-db-fail',
          }),
          headers: {'content-type': 'application/json'},
        );

        final res = await routesWithFailingDb.router.call(req);
        expect(res.statusCode, equals(500));

        final responseBodyStr = await res.readAsString();
        final body = jsonDecode(responseBodyStr) as Map<String, dynamic>;
        expect(body['error']['code'], equals('INTERNAL_ERROR'));
        expect(
          body['error']['message'],
          equals('An unexpected error occurred during authentication.'),
        );

        // Strictly verify that no database or exception information is leaked
        expect(responseBodyStr, isNot(contains('PgException')));
        expect(responseBodyStr, isNot(contains('users')));
        expect(responseBodyStr, isNot(contains('10.0.0.42')));
        expect(responseBodyStr, isNot(contains('SocketException')));
        expect(responseBodyStr, isNot(contains('5432')));
      });

      test('unexpected network failure in Firebase verifier returns 500 without leaking network details', () async {
        final failingVerifier = ThrowingFirebaseVerifier(
          config,
          const HttpException(
            'Failed to connect to https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com',
          ),
        );

        final routesWithFailingVerifier = AuthRoutes(
          firebaseVerifier: failingVerifier,
          jwtService: jwtService,
          dbService: offlineDbService,
        );

        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode({
            'idToken': 'mock-sec07-user:user@example.com:SEC07 User',
          }),
          headers: {'content-type': 'application/json'},
        );

        final res = await routesWithFailingVerifier.router.call(req);
        expect(res.statusCode, equals(500));

        final responseBodyStr = await res.readAsString();
        final body = jsonDecode(responseBodyStr) as Map<String, dynamic>;
        expect(body['error']['code'], equals('INTERNAL_ERROR'));
        expect(
          body['error']['message'],
          equals('An unexpected error occurred during authentication.'),
        );
        expect(responseBodyStr, isNot(contains('googleapis.com')));
        expect(responseBodyStr, isNot(contains('HttpException')));
      });
    });

    group('POST /api/v1/auth/refresh', () {
      test('rejects malformed JSON body with 400 BAD_REQUEST and sanitized message', () async {
        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: 'not a valid json string {[]}',
          headers: {'content-type': 'application/json'},
        );

        final res = await authHandler(req);
        expect(res.statusCode, equals(400));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('BAD_REQUEST'));
        expect(body['error']['message'], equals('Malformed JSON payload.'));
        expect(body['error']['message'], isNot(contains('FormatException')));
      });

      test('rejects empty body with 400 BAD_REQUEST', () async {
        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: '',
          headers: {'content-type': 'application/json'},
        );

        final res = await authHandler(req);
        expect(res.statusCode, equals(400));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('BAD_REQUEST'));
        expect(
          body['error']['message'],
          equals('Request body cannot be empty.'),
        );
      });

      test('rejects missing refreshToken with 400 BAD_REQUEST', () async {
        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({'deviceId': 'device-123'}),
          headers: {'content-type': 'application/json'},
        );

        final res = await authHandler(req);
        expect(res.statusCode, equals(400));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('BAD_REQUEST'));
        expect(
          body['error']['message'],
          equals('Missing required field: refreshToken'),
        );
      });

      test(
        'rejects invalid refresh token with generic 401 UNAUTHORIZED message',
        () async {
          final req = Request(
            'POST',
            Uri.parse('http://localhost/api/v1/auth/refresh'),
            body: jsonEncode({
              'refreshToken': 'invalid.malformed.refresh_token',
            }),
            headers: {'content-type': 'application/json'},
          );

          final res = await authHandler(req);
          expect(res.statusCode, equals(401));

          final body =
              jsonDecode(await res.readAsString()) as Map<String, dynamic>;
          expect(body['error']['code'], equals('UNAUTHORIZED'));
          expect(
            body['error']['message'],
            equals('Invalid or expired refresh token.'),
          );
          // Strictly verify that internal exception type and message are not disclosed
          expect(body['error']['message'], isNot(contains('FormatException')));
          expect(
            body['error']['message'],
            isNot(contains('Token refresh failed:')),
          );
        },
      );

      test(
        'rejects expired refresh token with generic 401 UNAUTHORIZED message',
        () async {
          final expiredJwt = JWT(
            {'sub': 'user-expired', 'type': 'refresh'},
            issuer: 'udharbook',
            audience: Audience.one('udharbook-api'),
          );
          final expiredToken = expiredJwt.sign(
            SecretKey(config.refreshSecret),
            expiresIn: const Duration(seconds: -10),
          );

          final req = Request(
            'POST',
            Uri.parse('http://localhost/api/v1/auth/refresh'),
            body: jsonEncode({'refreshToken': expiredToken}),
            headers: {'content-type': 'application/json'},
          );

          final res = await authHandler(req);
          expect(res.statusCode, equals(401));

          final body =
              jsonDecode(await res.readAsString()) as Map<String, dynamic>;
          expect(body['error']['code'], equals('UNAUTHORIZED'));
          expect(
            body['error']['message'],
            equals('Invalid or expired refresh token.'),
          );
        },
      );

      test('rejects access token passed to refresh endpoint with generic 401 UNAUTHORIZED', () async {
        // Generate valid access token (type != 'refresh')
        final tokenPair = jwtService.generateTokenPair(
          JwtUserClaims(userId: 'user-access-only', workspaces: {}),
        );

        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({'refreshToken': tokenPair.accessToken}),
          headers: {'content-type': 'application/json'},
        );

        final res = await authHandler(req);
        expect(res.statusCode, equals(401));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('UNAUTHORIZED'));
        expect(
          body['error']['message'],
          equals('Invalid or expired refresh token.'),
        );
      });

      test('rejects refresh token with mismatched device ID with generic 401 UNAUTHORIZED', () async {
        final tokenPair = jwtService.generateTokenPair(
          JwtUserClaims(
            userId: 'user-device-mismatch',
            workspaces: {},
            deviceId: 'device-registered-a',
          ),
        );

        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({
            'refreshToken': tokenPair.refreshToken,
            'deviceId': 'device-attacker-b',
          }),
          headers: {'content-type': 'application/json'},
        );

        final res = await authHandler(req);
        expect(res.statusCode, equals(401));

        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('UNAUTHORIZED'));
        expect(
          body['error']['message'],
          equals('Invalid or expired refresh token.'),
        );
      });

      test('simulated database failure during refresh returns 500 without leaking SQL or DB info', () async {
        final tokenPair = jwtService.generateTokenPair(
          JwtUserClaims(
            userId: 'user-refresh-db-fail',
            workspaces: {},
            deviceId: 'device-refresh-1',
          ),
        );

        const sensitiveDbError =
            'PgException(FATAL: connection pool failure while querying table "workspace_memberships" at 192.168.1.100:5432)';
        final failingDb = FailingDbService(
          config,
          FailingPool(Exception(sensitiveDbError)),
        );

        final routesWithFailingDb = AuthRoutes(
          firebaseVerifier: firebaseVerifier,
          jwtService: jwtService,
          dbService: failingDb,
        );

        final req = Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({
            'refreshToken': tokenPair.refreshToken,
            'deviceId': 'device-refresh-1',
          }),
          headers: {'content-type': 'application/json'},
        );

        final res = await routesWithFailingDb.router.call(req);
        expect(res.statusCode, equals(500));

        final responseBodyStr = await res.readAsString();
        final body = jsonDecode(responseBodyStr) as Map<String, dynamic>;
        expect(body['error']['code'], equals('INTERNAL_ERROR'));
        expect(
          body['error']['message'],
          equals('An unexpected error occurred while refreshing session.'),
        );

        // Strictly verify that no database or exception information is leaked
        expect(responseBodyStr, isNot(contains('PgException')));
        expect(responseBodyStr, isNot(contains('workspace_memberships')));
        expect(responseBodyStr, isNot(contains('192.168.1.100')));
        expect(responseBodyStr, isNot(contains('5432')));
      });
    });

    group('JwtService internal exception isolation', () {
      test('verifyAccessToken throws generic FormatException without raw exception details', () {
        expect(
          () => jwtService.verifyAccessToken('invalid.token.structure'),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              isNot(
                contains(': '),
              ), // No string interpolation of inner exceptions
            ),
          ),
        );
      });

      test('verifyRefreshToken throws generic FormatException without raw exception details', () {
        expect(
          () => jwtService.verifyRefreshToken('invalid.token.structure'),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              isNot(contains(': ')),
            ),
          ),
        );
      });
    });
  });
}
