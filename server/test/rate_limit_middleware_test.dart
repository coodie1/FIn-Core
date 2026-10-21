import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:server/middleware/rate_limit_middleware.dart';

void main() {
  group('RateLimiter Unit Tests', () {
    test('enforces max requests and returns 429 on overflow', () async {
      final limiter = RateLimiter(
        defaultPolicy: const RateLimitPolicy(maxRequests: 3, window: Duration(seconds: 10)),
      );

      final req = Request('GET', Uri.parse('http://localhost:8080/api/v1/workspaces'));

      // First 3 requests should be allowed
      expect(limiter.evaluate(req, 'user-1'), isNull);
      expect(limiter.evaluate(req, 'user-1'), isNull);
      expect(limiter.evaluate(req, 'user-1'), isNull);

      // 4th request must be rate limited
      final blocked = limiter.evaluate(req, 'user-1');
      expect(blocked, isNotNull);
      expect(blocked!.statusCode, equals(429));

      final body = jsonDecode(await blocked.readAsString()) as Map<String, dynamic>;
      expect(body['error']['code'], equals('RATE_LIMITED'));
      expect(blocked.headers['Retry-After'], isNotNull);
      expect(blocked.headers['RateLimit-Limit'], equals('3'));
    });

    test('rate limits are isolated per user/IP', () {
      final limiter = RateLimiter(
        defaultPolicy: const RateLimitPolicy(maxRequests: 2, window: Duration(seconds: 10)),
      );

      final req = Request('GET', Uri.parse('http://localhost:8080/api/v1/workspaces'));

      expect(limiter.evaluate(req, 'user-A'), isNull);
      expect(limiter.evaluate(req, 'user-A'), isNull);
      expect(limiter.evaluate(req, 'user-A'), isNotNull); // User A blocked

      // User B is fresh and should not be blocked
      expect(limiter.evaluate(req, 'user-B'), isNull);
      expect(limiter.evaluate(req, 'user-B'), isNull);
    });

    test('applies specific policy based on route path', () {
      final limiter = RateLimiter(
        authPolicy: const RateLimitPolicy(maxRequests: 1, window: Duration(seconds: 60)),
        pushPolicy: const RateLimitPolicy(maxRequests: 2, window: Duration(seconds: 60)),
        pullPolicy: const RateLimitPolicy(maxRequests: 3, window: Duration(seconds: 60)),
      );

      final authReq = Request('POST', Uri.parse('http://localhost:8080/api/v1/auth/login'));
      final pushReq = Request('POST', Uri.parse('http://localhost:8080/api/v1/workspaces/ws1/sync/push'));
      final pullReq = Request('GET', Uri.parse('http://localhost:8080/api/v1/workspaces/ws1/sync/pull'));

      // Auth limit = 1
      expect(limiter.evaluate(authReq, 'ip-1'), isNull);
      expect(limiter.evaluate(authReq, 'ip-1')?.statusCode, equals(429));

      // Push limit = 2
      expect(limiter.evaluate(pushReq, 'ip-1'), isNull);
      expect(limiter.evaluate(pushReq, 'ip-1'), isNull);
      expect(limiter.evaluate(pushReq, 'ip-1')?.statusCode, equals(429));

      // Pull limit = 3
      expect(limiter.evaluate(pullReq, 'ip-1'), isNull);
      expect(limiter.evaluate(pullReq, 'ip-1'), isNull);
      expect(limiter.evaluate(pullReq, 'ip-1'), isNull);
      expect(limiter.evaluate(pullReq, 'ip-1')?.statusCode, equals(429));
    });
  });

  group('RateLimit Shelf Middleware', () {
    test('passes requests within quota and adds RateLimit headers', () async {
      final limiter = RateLimiter(
        defaultPolicy: const RateLimitPolicy(maxRequests: 5, window: Duration(minutes: 1)),
      );

      final pipeline = const Pipeline()
          .addMiddleware(rateLimitMiddleware(limiter))
          .addHandler((req) => Response.ok('OK'));

      final req = Request('GET', Uri.parse('http://localhost:8080/api/v1/transactions'), headers: {
        'x-forwarded-for': '192.168.1.100',
      });

      final res = await pipeline(req);
      expect(res.statusCode, equals(200));
      expect(res.headers['RateLimit-Limit'], equals('5'));
    });

    test('bypasses health and OPTIONS requests', () async {
      final limiter = RateLimiter(
        defaultPolicy: const RateLimitPolicy(maxRequests: 0, window: Duration(minutes: 1)),
      );

      final pipeline = const Pipeline()
          .addMiddleware(rateLimitMiddleware(limiter))
          .addHandler((req) => Response.ok('OK'));

      final healthReq = Request('GET', Uri.parse('http://localhost:8080/health'));
      final optionsReq = Request('OPTIONS', Uri.parse('http://localhost:8080/api/v1/transactions'));

      expect((await pipeline(healthReq)).statusCode, equals(200));
      expect((await pipeline(optionsReq)).statusCode, equals(200));
    });
  });
}
