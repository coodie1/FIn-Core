import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart';

class RateLimitPolicy {
  final int maxRequests;
  final Duration window;

  const RateLimitPolicy({
    required this.maxRequests,
    required this.window,
  });
}

class RateLimiter {
  final RateLimitPolicy authPolicy;
  final RateLimitPolicy pushPolicy;
  final RateLimitPolicy pullPolicy;
  final RateLimitPolicy defaultPolicy;

  // Key -> List of timestamps
  final Map<String, List<int>> _hits = {};

  RateLimiter({
    this.authPolicy = const RateLimitPolicy(maxRequests: 10, window: Duration(minutes: 15)),
    this.pushPolicy = const RateLimitPolicy(maxRequests: 60, window: Duration(minutes: 1)),
    this.pullPolicy = const RateLimitPolicy(maxRequests: 120, window: Duration(minutes: 1)),
    this.defaultPolicy = const RateLimitPolicy(maxRequests: 300, window: Duration(minutes: 1)),
  });

  RateLimitPolicy policyFor(String path) {
    if (path.contains('/auth/')) return authPolicy;
    if (path.endsWith('/sync/push')) return pushPolicy;
    if (path.endsWith('/sync/pull')) return pullPolicy;
    return defaultPolicy;
  }

  /// Evaluates rate limit for a given key and path.
  /// Returns null if allowed, or a 429 Response if rate limited.
  Response? evaluate(Request request, String clientKey) {
    final path = request.url.path;
    final policy = policyFor(path);
    final now = DateTime.now().millisecondsSinceEpoch;
    final windowMs = policy.window.inMilliseconds;
    final cutoff = now - windowMs;

    final key = '$clientKey:$path';
    final timestamps = _hits.putIfAbsent(key, () => []);

    // Evict expired entries
    timestamps.removeWhere((ts) => ts < cutoff);

    if (timestamps.length >= policy.maxRequests) {
      final oldest = timestamps.first;
      final retryAfterSeconds = ((oldest + windowMs - now) / 1000).ceil().clamp(1, 900);

      return Response(
        429,
        body: jsonEncode({
          'error': {
            'code': 'RATE_LIMITED',
            'message': 'Rate limit exceeded. Please retry after $retryAfterSeconds seconds.',
          }
        }),
        headers: {
          'content-type': 'application/json',
          'Retry-After': '$retryAfterSeconds',
          'RateLimit-Limit': '${policy.maxRequests}',
          'RateLimit-Remaining': '0',
          'RateLimit-Reset': '$retryAfterSeconds',
        },
      );
    }

    // Record this hit
    timestamps.add(now);
    return null;
  }

  void reset() {
    _hits.clear();
  }
}

final _ipv4Regex = RegExp(r'^(\d{1,3}\.){3}\d{1,3}$');
final _ipv6Regex = RegExp(r'^[0-9a-fA-F:]+$');

/// Validates that an IP string is a syntactically valid IPv4 or IPv6 address.
bool isValidIp(String ip) {
  if (_ipv4Regex.hasMatch(ip)) {
    final parts = ip.split('.').map(int.tryParse);
    return parts.every((p) => p != null && p >= 0 && p <= 255);
  }
  if (_ipv6Regex.hasMatch(ip) && ip.contains(':')) {
    return true;
  }
  return false;
}

/// Resolves client IP, only trusting X-Forwarded-For / X-Real-IP if request came from a trusted proxy.
String resolveClientIp(
  Request request, {
  List<String> trustedProxies = const ['127.0.0.1', '::1'],
}) {
  // 1. Get real socket remote IP if available
  String? socketIp;
  final connInfo = request.context['shelf.io.connection_info'];
  if (connInfo is HttpConnectionInfo) {
    socketIp = connInfo.remoteAddress.address;
  } else if (request.context['remoteAddress'] is String) {
    socketIp = request.context['remoteAddress'] as String;
  }

  // 2. If we have socketIp, verify if it is in trusted proxies
  final isTrustedProxy = socketIp != null
      ? (trustedProxies.contains('*') || trustedProxies.contains(socketIp))
      : true; // If no socket connection info (e.g. synthetic shelf test), allow proxy headers if valid

  if (isTrustedProxy) {
    final xForwardedFor = request.headers['x-forwarded-for'];
    if (xForwardedFor != null && xForwardedFor.isNotEmpty) {
      final hops = xForwardedFor.split(',').map((h) => h.trim()).where((h) => h.isNotEmpty);
      for (final hop in hops) {
        if (isValidIp(hop)) {
          return hop;
        }
      }
    }

    final xRealIp = request.headers['x-real-ip']?.trim();
    if (xRealIp != null && isValidIp(xRealIp)) {
      return xRealIp;
    }
  }

  // 3. Untrusted proxy or direct client: use direct socket IP if valid
  if (socketIp != null && isValidIp(socketIp)) {
    return socketIp;
  }

  return 'anonymous-client';
}

Middleware rateLimitMiddleware([
  RateLimiter? limiter,
  List<String> trustedProxies = const ['127.0.0.1', '::1'],
]) {
  final activeLimiter = limiter ?? RateLimiter();

  return (Handler innerHandler) {
    return (Request request) async {
      // Allow health and OPTIONS (CORS preflight) unconditionally
      if (request.method == 'OPTIONS' ||
          request.url.path == 'health' ||
          request.url.path == 'api/v1/version') {
        return innerHandler(request);
      }

      // Determine client key: User ID if authenticated, else validated client IP
      final userId = request.context['userId'] as String?;
      final clientIp = resolveClientIp(request, trustedProxies: trustedProxies);

      final clientKey = userId != null ? 'user:$userId' : 'ip:$clientIp';

      final blockedResponse = activeLimiter.evaluate(request, clientKey);
      if (blockedResponse != null) {
        return blockedResponse;
      }

      final response = await innerHandler(request);

      // Attach RateLimit headers to response
      final policy = activeLimiter.policyFor(request.url.path);
      return response.change(headers: {
        'RateLimit-Limit': '${policy.maxRequests}',
      });
    };
  };
}
