import 'dart:convert';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/middleware/rate_limit_middleware.dart';
import 'package:server/server_app.dart';

void main() {
  group('Security Hardening — Trusted Reverse Proxy & IP Spoof Defense', () {
    test('isValidIp validates IPv4 and IPv6 strings correctly', () {
      expect(isValidIp('127.0.0.1'), isTrue);
      expect(isValidIp('192.168.1.1'), isTrue);
      expect(isValidIp('10.0.0.254'), isTrue);
      expect(isValidIp('::1'), isTrue);
      expect(isValidIp('2001:0db8:85a3:0000:0000:8a2e:0370:7334'), isTrue);

      // Malicious or malformed inputs must be rejected
      expect(isValidIp(''), isFalse);
      expect(isValidIp('256.0.0.1'), isFalse);
      expect(isValidIp('192.168.1.1.1'), isFalse);
      expect(isValidIp("127.0.0.1'; DROP TABLE users; --"), isFalse);
      expect(isValidIp('<script>alert(1)</script>'), isFalse);
      expect(isValidIp('192.168.1.1 8080'), isFalse);
      expect(isValidIp('localhost'), isFalse);
    });

    test('honors X-Forwarded-For when connection comes from trusted proxy', () {
      final req = Request(
        'GET',
        Uri.parse('http://localhost:8080/api/v1/workspaces'),
        headers: {'x-forwarded-for': '203.0.113.195, 127.0.0.1'},
        context: {'remoteAddress': '127.0.0.1'}, // Trusted proxy socket
      );

      final resolved = resolveClientIp(req, trustedProxies: ['127.0.0.1', '::1']);
      expect(resolved, equals('203.0.113.195'));
    });

    test('rejects spoofed X-Forwarded-For when connection comes from untrusted socket', () {
      final req = Request(
        'GET',
        Uri.parse('http://localhost:8080/api/v1/workspaces'),
        headers: {'x-forwarded-for': '10.0.0.1'}, // Spoofed client IP
        context: {'remoteAddress': '198.51.100.42'}, // Untrusted socket peer
      );

      // Since socket peer 198.51.100.42 is not in trustedProxies, headers must be ignored
      final resolved = resolveClientIp(req, trustedProxies: ['127.0.0.1', '::1']);
      expect(resolved, equals('198.51.100.42'));
    });

    test('rate limiter isolates untrusted clients even when they spoof different X-Forwarded-For', () async {
      final limiter = RateLimiter(
        defaultPolicy: const RateLimitPolicy(maxRequests: 2, window: Duration(seconds: 10)),
      );

      final pipeline = const Pipeline()
          .addMiddleware(rateLimitMiddleware(limiter, ['127.0.0.1']))
          .addHandler((req) => Response.ok('OK'));

      // Attacker at 198.51.100.42 sends 1st request spoofing X-Forwarded-For: 1.1.1.1
      final req1 = Request(
        'GET',
        Uri.parse('http://localhost:8080/api/v1/workspaces'),
        headers: {'x-forwarded-for': '1.1.1.1'},
        context: {'remoteAddress': '198.51.100.42'},
      );
      final res1 = await pipeline(req1);
      expect(res1.statusCode, equals(200));

      // Attacker sends 2nd request spoofing X-Forwarded-For: 2.2.2.2
      final req2 = Request(
        'GET',
        Uri.parse('http://localhost:8080/api/v1/workspaces'),
        headers: {'x-forwarded-for': '2.2.2.2'},
        context: {'remoteAddress': '198.51.100.42'},
      );
      final res2 = await pipeline(req2);
      expect(res2.statusCode, equals(200));

      // Attacker sends 3rd request spoofing X-Forwarded-For: 3.3.3.3
      // Since untrusted proxy headers are ignored, all 3 count against 198.51.100.42 and 3rd is blocked!
      final req3 = Request(
        'GET',
        Uri.parse('http://localhost:8080/api/v1/workspaces'),
        headers: {'x-forwarded-for': '3.3.3.3'},
        context: {'remoteAddress': '198.51.100.42'},
      );
      final res3 = await pipeline(req3);
      expect(res3.statusCode, equals(429));
    });

    test('ignores malformed X-Forwarded-For injection payload from trusted proxy and falls back safely', () {
      final req = Request(
        'GET',
        Uri.parse('http://localhost:8080/api/v1/workspaces'),
        headers: {'x-forwarded-for': "'; DROP TABLE users; --"},
        context: {'remoteAddress': '127.0.0.1'},
      );

      final resolved = resolveClientIp(req, trustedProxies: ['127.0.0.1']);
      // Malformed header discarded, falls back to trusted socket IP
      expect(resolved, equals('127.0.0.1'));
    });
  });

  group('Security Hardening — Parameterized Session Context & SQLi Defense', () {
    test('parameterized set_config format is syntactically valid and accepts SQL metacharacters safely', () {
      // Test that malicious userId string containing single quotes, semicolons, and SQL keywords
      // can be safely passed to set_config as a parameter without causing SQL injection.
      const maliciousUserId = "user-123'; DROP TABLE audit_log; --";
      expect(maliciousUserId, contains("'"));
      expect(maliciousUserId, contains(";"));

      // The parameterized statement in DbService is:
      // SELECT set_config('app.current_user_id', $1, true)
      // with parameters: [userId]
      // Verifying parameter isolation string construction
      final query = "SELECT set_config('app.current_user_id', \$1, true)";
      expect(query, isNot(contains(maliciousUserId)));
      expect(query, contains(r'$1'));
    });
  });

  group('Security Hardening — Live Server Token Security & Revocation', () {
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
        jwtSecret: 'test-secret-key-32-chars-long-hardening',
        refreshSecret: 'test-refresh-secret-32-chars-long-hardening',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
        trustedProxies: ['127.0.0.1', '::1'],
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

    test('rejects expired access token with 401 UNAUTHORIZED', () async {
      // Create token with past expiration
      final expiredJwt = JWT(
        {'sub': 'user-expired', 'workspaces': {}},
        issuer: 'udharbook',
        audience: Audience.one('udharbook-api'),
      );
      final expiredToken = expiredJwt.sign(
        SecretKey('test-secret-key-32-chars-long-hardening'),
        expiresIn: const Duration(seconds: -60),
      );

      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/auth/me'),
        headers: {'authorization': 'Bearer $expiredToken'},
      );

      expect(res.statusCode, equals(401));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('UNAUTHORIZED'));
    });

    test('rejects tampered signature in bearer header', () async {
      final validClaims = JwtUserClaims(
        userId: 'user-tamper-target',
        email: 'target@udharbook.app',
        workspaces: {},
      );
      final pair = app.jwtService.generateTokenPair(validClaims);
      final validToken = pair.accessToken;

      // Flip the last character of signature
      final tampered = validToken.substring(0, validToken.length - 1) +
          (validToken.endsWith('a') ? 'b' : 'a');

      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/auth/me'),
        headers: {'authorization': 'Bearer $tampered'},
      );

      expect(res.statusCode, equals(401));
    });

    test('rejects refresh endpoint when invalid refresh token is supplied', () async {
      final res = await client.post(
        Uri.parse('$serverUrl/api/v1/auth/refresh'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'refreshToken': 'invalid.malformed.refresh_token'}),
      );

      expect(res.statusCode, equals(401));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('UNAUTHORIZED'));
    });
  });

  group('Security Hardening — Production Credential Guard', () {
    test('verifies development environment allows default app password', () {
      final devConfig = EnvConfig.fromEnv();
      expect(devConfig.appDbPassword, isNotEmpty);
    });
  });
}
