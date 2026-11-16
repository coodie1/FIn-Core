import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import '../auth/firebase_verifier.dart';
import '../auth/jwt_service.dart';
import '../db/db_service.dart';
import '../models/api_error.dart';

class AuthRoutes {
  final FirebaseVerifier firebaseVerifier;
  final JwtService jwtService;
  final DbService dbService;

  AuthRoutes({
    required this.firebaseVerifier,
    required this.jwtService,
    required this.dbService,
  });

  Router get router {
    final router = Router();

    // POST /api/v1/auth/login
    router.post('/api/v1/auth/login', (Request request) async {
      final String bodyStr;
      try {
        bodyStr = await request.readAsString();
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected error reading login request body: $e\n$st',
        );
        return ApiError.internal(
          'An unexpected error occurred during authentication.',
        );
      }

      if (bodyStr.trim().isEmpty) {
        return ApiError.badRequest('Request body cannot be empty.');
      }

      final dynamic body;
      try {
        body = jsonDecode(bodyStr);
      } on FormatException {
        return ApiError.badRequest('Malformed JSON payload.');
      }

      if (body is! Map<String, dynamic>) {
        return ApiError.badRequest('Expected JSON object payload.');
      }

      final idToken = body['idToken'] as String? ?? body['id_token'] as String?;
      final deviceId =
          body['deviceId'] as String? ?? body['device_id'] as String?;

      if (idToken == null || idToken.trim().isEmpty) {
        return ApiError.badRequest('Missing required field: idToken');
      }

      // 1. Verify Firebase token
      final FirebaseDecodedUser firebaseUser;
      try {
        firebaseUser = await firebaseVerifier.verifyIdToken(idToken);
      } on FormatException {
        return ApiError.unauthorized('Invalid credentials.');
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected error verifying Firebase token: $e\n$st',
        );
        return ApiError.internal(
          'An unexpected error occurred during authentication.',
        );
      }

      try {
        String userId;
        Map<String, String> userWorkspaces = {};

        // 2. Query / Upsert user in Postgres if connected
        if (dbService.isAvailable && dbService.pool != null) {
          final existing = await dbService.pool!.execute(
            'SELECT id FROM users WHERE auth_provider_id = \$1',
            parameters: [firebaseUser.uid],
          );

          if (existing.isNotEmpty) {
            userId = existing.first[0].toString();
            // Update timestamp & name/email
            await dbService.pool!.execute(
              '''
              UPDATE users 
              SET display_name = \$1, email = COALESCE(\$2, email), updated_at = now() 
              WHERE id = \$3
              ''',
              parameters: [
                firebaseUser.displayName ?? 'User',
                firebaseUser.email,
                userId,
              ],
            );
          } else {
            final insertResult = await dbService.pool!.execute(
              '''
              INSERT INTO users (auth_provider_id, display_name, email, phone, avatar_url)
              VALUES (\$1, \$2, \$3, \$4, \$5)
              RETURNING id
              ''',
              parameters: [
                firebaseUser.uid,
                firebaseUser.displayName ?? 'User',
                firebaseUser.email,
                firebaseUser.phone,
                firebaseUser.photoUrl,
              ],
            );
            userId = insertResult.first[0].toString();
          }

          // Fetch active memberships
          final memberships = await dbService.pool!.execute(
            '''
            SELECT workspace_id, role FROM workspace_memberships
            WHERE user_id = \$1 AND is_active = TRUE
            ''',
            parameters: [userId],
          );

          for (final row in memberships) {
            final wsId = row[0].toString();
            final role = row[1].toString();
            userWorkspaces[wsId] = role;
          }
        } else {
          // Dev / In-memory fallback
          userId = const Uuid().v5(Namespace.url.value, firebaseUser.uid);
          userWorkspaces['default-workspace'] = 'owner';
        }

        // 3. Issue JWT Token Pair
        final claims = JwtUserClaims(
          userId: userId,
          email: firebaseUser.email,
          workspaces: userWorkspaces,
          deviceId: deviceId,
        );

        final tokenPair = jwtService.generateTokenPair(claims);

        final responsePayload = {
          ...tokenPair.toJson(),
          'user': {
            'id': userId,
            'auth_provider_id': firebaseUser.uid,
            'email': firebaseUser.email,
            'display_name': firebaseUser.displayName ?? 'User',
            'workspaces': userWorkspaces,
          },
        };

        return Response.ok(
          jsonEncode(responsePayload),
          headers: {'content-type': 'application/json'},
        );
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected database or server error during login: $e\n$st',
        );
        return ApiError.internal(
          'An unexpected error occurred during authentication.',
        );
      }
    });

    // POST /api/v1/auth/refresh
    router.post('/api/v1/auth/refresh', (Request request) async {
      final String bodyStr;
      try {
        bodyStr = await request.readAsString();
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected error reading refresh request body: $e\n$st',
        );
        return ApiError.internal(
          'An unexpected error occurred while refreshing session.',
        );
      }

      if (bodyStr.trim().isEmpty) {
        return ApiError.badRequest('Request body cannot be empty.');
      }

      final dynamic body;
      try {
        body = jsonDecode(bodyStr);
      } on FormatException {
        return ApiError.badRequest('Malformed JSON payload.');
      }

      if (body is! Map<String, dynamic>) {
        return ApiError.badRequest('Expected JSON object payload.');
      }

      final refreshToken =
          body['refreshToken'] as String? ?? body['refresh_token'] as String?;
      final deviceId =
          body['deviceId'] as String? ?? body['device_id'] as String?;

      if (refreshToken == null || refreshToken.trim().isEmpty) {
        return ApiError.badRequest('Missing required field: refreshToken');
      }

      final String userId;
      try {
        userId = jwtService.verifyRefreshToken(
          refreshToken,
          expectedDeviceId: deviceId,
        );
      } on FormatException {
        return ApiError.unauthorized('Invalid or expired refresh token.');
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected error verifying refresh token: $e\n$st',
        );
        return ApiError.unauthorized('Invalid or expired refresh token.');
      }

      try {
        Map<String, String> userWorkspaces = {};
        String? email;

        if (dbService.isAvailable && dbService.pool != null) {
          final userResult = await dbService.pool!.execute(
            'SELECT email FROM users WHERE id = \$1',
            parameters: [userId],
          );
          if (userResult.isNotEmpty) {
            email = userResult.first[0]?.toString();
          }

          final memberships = await dbService.pool!.execute(
            '''
            SELECT workspace_id, role FROM workspace_memberships
            WHERE user_id = \$1 AND is_active = TRUE
            ''',
            parameters: [userId],
          );

          for (final row in memberships) {
            userWorkspaces[row[0].toString()] = row[1].toString();
          }
        } else {
          userWorkspaces['default-workspace'] = 'owner';
        }

        final claims = JwtUserClaims(
          userId: userId,
          email: email,
          workspaces: userWorkspaces,
          deviceId: deviceId,
        );

        final tokenPair = jwtService.generateTokenPair(claims);

        return Response.ok(
          jsonEncode(tokenPair.toJson()),
          headers: {'content-type': 'application/json'},
        );
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected database or server error during token refresh: $e\n$st',
        );
        return ApiError.internal(
          'An unexpected error occurred while refreshing session.',
        );
      }
    });

    // GET /api/v1/auth/me
    router.get('/api/v1/auth/me', (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final profile = {
        'id': auth.userId,
        'email': auth.email,
        'workspaces': auth.workspaces,
        'device_id': auth.deviceId,
      };

      return Response.ok(
        jsonEncode(profile),
        headers: {'content-type': 'application/json'},
      );
    });

    return router;
  }
}
