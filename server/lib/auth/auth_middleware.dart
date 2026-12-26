import 'package:shelf/shelf.dart';

import '../models/api_error.dart';
import 'jwt_service.dart';

/// Authoritative account active-status lookup result.
enum UserActiveStatus { active, inactive, unavailable }

typedef UserActiveChecker = Future<UserActiveStatus> Function(String userId);

Middleware authMiddleware(
  JwtService jwtService, {
  UserActiveChecker? userActiveChecker,
  Set<String> publicPaths = const {
    '/health',
    '/api/v1/auth/login',
    '/api/v1/auth/refresh',
    '/api/v1/auth/logout',
    '/api/v1/version',
  },
}) {
  return (Handler innerHandler) {
    return (Request request) async {
      // Allow CORS preflight requests
      if (request.method == 'OPTIONS') {
        return innerHandler(request);
      }

      final path = request.url.path;
      final fullPath = '/$path';

      // Check if path is public
      if (publicPaths.contains(fullPath) ||
          publicPaths.any((p) => fullPath.startsWith(p))) {
        // If an Authorization header is provided on a public path (such as /logout), optionally attach auth context
        final authHeader =
            request.headers['Authorization'] ?? request.headers['authorization'];
        if (authHeader != null && authHeader.startsWith('Bearer ')) {
          final token = authHeader.substring(7).trim();
          try {
            final claims = jwtService.verifyAccessToken(token);
            final updatedRequest = request.change(
              context: {'auth': claims, 'userId': claims.userId},
            );
            return await innerHandler(updatedRequest);
          } catch (_) {
            // Token invalid or expired on public path: continue without context
          }
        }
        return innerHandler(request);
      }

      final authHeader =
          request.headers['Authorization'] ?? request.headers['authorization'];

      if (authHeader == null || !authHeader.startsWith('Bearer ')) {
        return ApiError.unauthorized(
          'Missing or malformed Authorization header. Expected Bearer token.',
        );
      }

      final token = authHeader.substring(7).trim();
      if (token.isEmpty) {
        return ApiError.unauthorized('Empty Bearer token provided.');
      }

      final JwtUserClaims claims;
      try {
        claims = jwtService.verifyAccessToken(token);
      } catch (_) {
        return ApiError.unauthorized(
          'Invalid or expired authentication token.',
        );
      }

      if (userActiveChecker != null) {
        final UserActiveStatus activeStatus;
        try {
          activeStatus = await userActiveChecker(claims.userId);
        } catch (_) {
          return ApiError.serviceUnavailable(
            'Authorization service is temporarily unavailable.',
          );
        }
        if (activeStatus == UserActiveStatus.inactive) {
          return ApiError.forbidden('Account has been deactivated.');
        }
        if (activeStatus == UserActiveStatus.unavailable) {
          return ApiError.serviceUnavailable(
            'Authorization service is temporarily unavailable.',
          );
        }
      }

      // Inject claims into context
      final updatedRequest = request.change(
        context: {'auth': claims, 'userId': claims.userId},
      );

      return await innerHandler(updatedRequest);
    };
  };
}
