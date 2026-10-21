import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:server/auth/auth_middleware.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:test/test.dart';

void main() {
  group('Auth Middleware', () {
    late EnvConfig config;
    late JwtService jwtService;
    late Handler pipeline;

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
        jwtSecret: 'test_jwt_secret_key_32_characters_long!',
        refreshSecret: 'test_refresh_secret_key_32_chars!',
        firebaseProjectId: 'test-project',
        enableMockAuth: true,
        environment: 'test',
      );
      jwtService = JwtService(config);

      // Simple echo handler for testing
      Response echoHandler(Request req) {
        final auth = req.context['auth'] as JwtUserClaims?;
        return Response.ok(jsonEncode({
          'ok': true,
          'userId': auth?.userId,
        }), headers: {'content-type': 'application/json'});
      }

      pipeline = const Pipeline()
          .addMiddleware(authMiddleware(jwtService, publicPaths: {'/health', '/public'}))
          .addHandler(echoHandler);
    });

    test('allows public paths without Authorization header', () async {
      final req = Request('GET', Uri.parse('http://localhost/health'));
      final res = await pipeline(req);
      expect(res.statusCode, equals(200));
    });

    test('blocks protected path when Authorization header is missing', () async {
      final req = Request('GET', Uri.parse('http://localhost/api/v1/workspaces'));
      final res = await pipeline(req);
      expect(res.statusCode, equals(401));

      final body = jsonDecode(await res.readAsString());
      expect(body['error']['code'], equals('UNAUTHORIZED'));
    });

    test('blocks protected path when Authorization header is malformed', () async {
      final req = Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces'),
        headers: {'Authorization': 'Basic dXNlcjpwYXNz'},
      );
      final res = await pipeline(req);
      expect(res.statusCode, equals(401));
    });

    test('allows protected path with valid Bearer token and injects context', () async {
      final tokenPair = jwtService.generateTokenPair(JwtUserClaims(
        userId: 'verified-user-789',
        workspaces: {'ws-1': 'admin'},
      ));

      final req = Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces'),
        headers: {'Authorization': 'Bearer ${tokenPair.accessToken}'},
      );
      final res = await pipeline(req);
      expect(res.statusCode, equals(200));

      final body = jsonDecode(await res.readAsString());
      expect(body['ok'], isTrue);
      expect(body['userId'], equals('verified-user-789'));
    });
  });
}
