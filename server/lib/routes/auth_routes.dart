import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import '../audit/audit_service.dart';
import '../auth/firebase_verifier.dart';
import '../auth/jwt_service.dart';
import '../db/db_service.dart';
import '../models/api_error.dart';

class _AuthException implements Exception {
  final int statusCode;
  final String message;

  _AuthException(this.statusCode, this.message);
}

class _RefreshResult {
  final TokenPair? tokenPair;
  final int? statusCode;
  final String? errorMessage;

  _RefreshResult.success(this.tokenPair)
      : statusCode = null,
        errorMessage = null;

  _RefreshResult.error(this.statusCode, this.errorMessage)
      : tokenPair = null;
}

class AuthRoutes {
  final FirebaseVerifier firebaseVerifier;
  final JwtService jwtService;
  final DbService dbService;
  final AuditService auditService;

  // In-memory session / refresh token store (tokenHash -> SessionRecord)
  final Map<String, Map<String, dynamic>> _inMemoryRefreshTokens = {};

  // Inspection getter for test suites
  Map<String, Map<String, dynamic>> get inMemoryRefreshTokens =>
      Map.unmodifiable(_inMemoryRefreshTokens);

  AuthRoutes({
    required this.firebaseVerifier,
    required this.jwtService,
    required this.dbService,
    AuditService? auditService,
  }) : auditService = auditService ??
            AuditService(
              dbService: dbService,
            );

  bool get _isProdDbUnavailable => dbService.isProduction && !dbService.isReady;

  static Response _dbUnavailable() => ApiError.serviceUnavailable(
        'Database persistence is unavailable. Authentication service offline.',
      );

  static String hashRefreshToken(String token) {
    return sha256.convert(utf8.encode(token)).toString();
  }

  Future<void> recordRefreshToken({
    required String userId,
    required String refreshToken,
    String? deviceId,
    DateTime? expiresAt,
  }) async {
    final claims = jwtService.verifyRefreshTokenDetails(refreshToken);
    final tokenHash = hashRefreshToken(refreshToken);
    await _recordRefreshToken(
      jti: claims.jti,
      userId: userId,
      tokenHash: tokenHash,
      familyId: claims.familyId,
      deviceId: deviceId ?? claims.deviceId,
      expiresAt: expiresAt ?? DateTime.now().add(const Duration(days: 30)),
    );
  }

  Future<void> _recordRefreshToken({
    required String jti,
    required String userId,
    required String tokenHash,
    required String familyId,
    String? deviceId,
    required DateTime expiresAt,
  }) async {
    final record = {
      'id': jti,
      'user_id': userId,
      'token_hash': tokenHash,
      'family_id': familyId,
      'device_id': deviceId,
      'is_used': false,
      'is_revoked': false,
      'revoked_at': null,
      'expires_at': expiresAt,
      'created_at': DateTime.now(),
      'updated_at': DateTime.now(),
    };
    _inMemoryRefreshTokens[tokenHash] = record;

    if (dbService.isAvailable && dbService.pool != null) {
      await dbService.withUserContext(userId, (session) async {
        await session.execute(
          '''
          INSERT INTO refresh_tokens (id, user_id, token_hash, family_id, device_id, expires_at)
          VALUES (\$1, \$2, \$3, \$4, \$5, \$6)
          ''',
          parameters: [jti, userId, tokenHash, familyId, deviceId, expiresAt],
        );
      });
    }
  }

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

      if (_isProdDbUnavailable) {
        return _dbUnavailable();
      }

      try {
        String userId;
        Map<String, String> userWorkspaces = {};
        final trustedEmail = firebaseUser.verifiedEmail;

        // 2. Query / Upsert user in Postgres if connected
        if (dbService.isAvailable && dbService.pool != null) {
          final upsertResult = await dbService.pool!.execute(
            '''
            SELECT public.upsert_authenticated_user(
              \$1, \$2, \$3, \$4, \$5, \$6
            )::text
            ''',
            parameters: [
              firebaseUser.uid,
              firebaseUser.displayName ?? 'User',
              trustedEmail,
              firebaseUser.emailVerified,
              firebaseUser.phone,
              firebaseUser.photoUrl,
            ],
          );
          userId = upsertResult.first[0].toString();

          // Verify account is active and fetch active memberships inside authenticated user RLS context
          final accountRows = await dbService.withUserContext(userId, (
            session,
          ) async {
            final activeResult = await session.execute(
              'SELECT is_active FROM users WHERE id = \$1',
              parameters: [userId],
            );
            if (activeResult.isNotEmpty && activeResult.first[0] == false) {
              return null;
            }
            return await session.execute(
              '''
              SELECT workspace_id::text, role::text FROM workspace_memberships
              WHERE user_id = \$1 AND is_active = TRUE
              ''',
              parameters: [userId],
            );
          });

          if (accountRows == null) {
            return ApiError.forbidden('Account has been deactivated.');
          }

          for (final row in accountRows) {
            final wsId = row[0].toString();
            final role = row[1].toString();
            userWorkspaces[wsId] = role;
          }
        } else {
          // Dev / In-memory fallback
          userId = const Uuid().v5(Namespace.url.value, firebaseUser.uid);
          userWorkspaces['default-workspace'] = 'owner';
        }

        // 3. Issue JWT Token Pair with Session & Token Tracking
        final claims = JwtUserClaims(
          userId: userId,
          email: trustedEmail,
          workspaces: userWorkspaces,
          deviceId: deviceId,
        );

        final jti = const Uuid().v4();
        final familyId = const Uuid().v4();
        final tokenPair = jwtService.generateTokenPair(
          claims,
          jti: jti,
          familyId: familyId,
        );
        final tokenHash = hashRefreshToken(tokenPair.refreshToken);
        final expiresAt = DateTime.now().add(
          const Duration(seconds: JwtService.refreshTokenDurationSeconds),
        );

        await _recordRefreshToken(
          jti: jti,
          userId: userId,
          tokenHash: tokenHash,
          familyId: familyId,
          deviceId: deviceId,
          expiresAt: expiresAt,
        );

        final responsePayload = {
          ...tokenPair.toJson(),
          'user': {
            'id': userId,
            'auth_provider_id': firebaseUser.uid,
            'email': trustedEmail,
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

      final RefreshTokenClaims refreshClaims;
      try {
        refreshClaims = jwtService.verifyRefreshTokenDetails(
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

      if (_isProdDbUnavailable) {
        return _dbUnavailable();
      }

      final tokenHash = hashRefreshToken(refreshToken);

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final refreshResult = await dbService.withUserContext<_RefreshResult>(
            refreshClaims.userId,
            (session) async {
              final existing = await session.execute(
                '''
                SELECT id, user_id, family_id, device_id, is_used, is_revoked, expires_at
                FROM refresh_tokens
                WHERE token_hash = \$1
                FOR UPDATE
                ''',
                parameters: [tokenHash],
              );

              if (existing.isEmpty) {
                return _RefreshResult.error(401, 'Invalid or expired refresh token.');
              }

              final row = existing.first;
              final tokenId = row[0].toString();
              final userId = row[1].toString();
              final familyId = row[2].toString();
              final storedDeviceId = row[3] as String?;
              final isUsed = row[4] as bool;
              final isRevoked = row[5] as bool;
              final expiresAt = row[6] as DateTime;

              if (isRevoked) {
                return _RefreshResult.error(401, 'Invalid or expired refresh token.');
              }

              if (DateTime.now().isAfter(expiresAt)) {
                return _RefreshResult.error(401, 'Invalid or expired refresh token.');
              }

              if (isUsed) {
                // REPLAY DETECTED! Invalidate the entire token family/session
                await session.execute(
                  '''
                  UPDATE refresh_tokens
                  SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
                  WHERE family_id = \$1
                  ''',
                  parameters: [familyId],
                );
                // Also mirror in-memory
                for (final item in _inMemoryRefreshTokens.values) {
                  if (item['family_id'] == familyId) {
                    item['is_revoked'] = true;
                    item['revoked_at'] = DateTime.now();
                  }
                }
                return _RefreshResult.error(401, 'Invalid or expired refresh token.');
              }

              if (deviceId != null &&
                  storedDeviceId != null &&
                  deviceId != storedDeviceId) {
                return _RefreshResult.error(401, 'Invalid or expired refresh token.');
              }

              // Mark current token as used
              await session.execute(
                '''
                UPDATE refresh_tokens
                SET is_used = TRUE, updated_at = now()
                WHERE id = \$1
                ''',
                parameters: [tokenId],
              );

              // Query user email, active status, & active memberships
              final userResult = await session.execute(
                'SELECT email, is_active FROM users WHERE id = \$1',
                parameters: [userId],
              );
              String? email;
              if (userResult.isNotEmpty) {
                email = userResult.first[0]?.toString();
                if (userResult.first.length > 1 && userResult.first[1] == false) {
                  await session.execute(
                    '''
                    UPDATE refresh_tokens
                    SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
                    WHERE family_id = \$1
                    ''',
                    parameters: [familyId],
                  );
                  for (final item in _inMemoryRefreshTokens.values) {
                    if (item['family_id'] == familyId) {
                      item['is_revoked'] = true;
                      item['revoked_at'] = DateTime.now();
                    }
                  }
                  return _RefreshResult.error(403, 'Account has been deactivated.');
                }
              }

              final memberships = await session.execute(
                '''
                SELECT workspace_id::text, role::text FROM workspace_memberships
                WHERE user_id = \$1 AND is_active = TRUE
                ''',
                parameters: [userId],
              );

              final userWorkspaces = <String, String>{};
              for (final row in memberships) {
                userWorkspaces[row[0].toString()] = row[1].toString();
              }

              final claims = JwtUserClaims(
                userId: userId,
                email: email,
                workspaces: userWorkspaces,
                deviceId: deviceId ?? storedDeviceId,
              );

              final newJti = const Uuid().v4();
              final newTokenPair = jwtService.generateTokenPair(
                claims,
                jti: newJti,
                familyId: familyId,
              );
              final newTokenHash = hashRefreshToken(newTokenPair.refreshToken);
              final newExpiresAt = DateTime.now().add(
                const Duration(seconds: JwtService.refreshTokenDurationSeconds),
              );

              await session.execute(
                '''
                INSERT INTO refresh_tokens (id, user_id, token_hash, family_id, device_id, expires_at)
                VALUES (\$1, \$2, \$3, \$4, \$5, \$6)
                ''',
                parameters: [
                  newJti,
                  userId,
                  newTokenHash,
                  familyId,
                  claims.deviceId,
                  newExpiresAt,
                ],
              );

              // Mirror in-memory
              if (_inMemoryRefreshTokens.containsKey(tokenHash)) {
                _inMemoryRefreshTokens[tokenHash]!['is_used'] = true;
                _inMemoryRefreshTokens[tokenHash]!['updated_at'] = DateTime.now();
              }
              _inMemoryRefreshTokens[newTokenHash] = {
                'id': newJti,
                'user_id': userId,
                'token_hash': newTokenHash,
                'family_id': familyId,
                'device_id': claims.deviceId,
                'is_used': false,
                'is_revoked': false,
                'revoked_at': null,
                'expires_at': newExpiresAt,
                'created_at': DateTime.now(),
                'updated_at': DateTime.now(),
              };

              return _RefreshResult.success(newTokenPair);
            },
          );

          if (refreshResult.statusCode != null) {
            if (refreshResult.statusCode == 403) {
              return ApiError.forbidden(
                refreshResult.errorMessage ?? 'Account has been deactivated.',
              );
            }
            return ApiError.unauthorized(
              refreshResult.errorMessage ?? 'Invalid or expired refresh token.',
            );
          }

          return Response.ok(
            jsonEncode(refreshResult.tokenPair!.toJson()),
            headers: {'content-type': 'application/json'},
          );
        } on _AuthException catch (e) {
          return ApiError.unauthorized(e.message);
        } catch (e, st) {
          stderr.writeln(
            '[AuthRoutes] Unexpected database or server error during token refresh: $e\n$st',
          );
          return ApiError.internal(
            'An unexpected error occurred while refreshing session.',
          );
        }
      } else {
        // In-memory fallback
        final record = _inMemoryRefreshTokens[tokenHash];
        if (record == null) {
          return ApiError.unauthorized('Invalid or expired refresh token.');
        }

        if (record['is_revoked'] == true) {
          return ApiError.unauthorized('Invalid or expired refresh token.');
        }

        final expiresAt = record['expires_at'] as DateTime;
        if (DateTime.now().isAfter(expiresAt)) {
          return ApiError.unauthorized('Invalid or expired refresh token.');
        }

        final familyId = record['family_id'] as String;
        if (record['is_used'] == true) {
          // Replay detected! Invalidate the entire family
          for (final item in _inMemoryRefreshTokens.values) {
            if (item['family_id'] == familyId) {
              item['is_revoked'] = true;
              item['revoked_at'] = DateTime.now();
            }
          }
          return ApiError.unauthorized('Invalid or expired refresh token.');
        }

        final storedDeviceId = record['device_id'] as String?;
        if (deviceId != null &&
            storedDeviceId != null &&
            deviceId != storedDeviceId) {
          return ApiError.unauthorized('Invalid or expired refresh token.');
        }

        record['is_used'] = true;
        record['updated_at'] = DateTime.now();

        final claims = JwtUserClaims(
          userId: refreshClaims.userId,
          workspaces: {'default-workspace': 'owner'},
          deviceId: deviceId ?? storedDeviceId,
        );

        final newJti = const Uuid().v4();
        final newTokenPair = jwtService.generateTokenPair(
          claims,
          jti: newJti,
          familyId: familyId,
        );
        final newTokenHash = hashRefreshToken(newTokenPair.refreshToken);
        final newExpiresAt = DateTime.now().add(
          const Duration(seconds: JwtService.refreshTokenDurationSeconds),
        );

        _inMemoryRefreshTokens[newTokenHash] = {
          'id': newJti,
          'user_id': refreshClaims.userId,
          'token_hash': newTokenHash,
          'family_id': familyId,
          'device_id': claims.deviceId,
          'is_used': false,
          'is_revoked': false,
          'revoked_at': null,
          'expires_at': newExpiresAt,
          'created_at': DateTime.now(),
          'updated_at': DateTime.now(),
        };

        return Response.ok(
          jsonEncode(newTokenPair.toJson()),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    // POST /api/v1/auth/logout
    router.post('/api/v1/auth/logout', (Request request) async {
      String? refreshToken;
      bool allDevices = false;

      // 1. Try reading body if available
      try {
        final bodyStr = await request.readAsString();
        if (bodyStr.trim().isNotEmpty) {
          final dynamic body = jsonDecode(bodyStr);
          if (body is Map<String, dynamic>) {
            refreshToken = body['refreshToken'] as String? ??
                body['refresh_token'] as String?;
            allDevices = (body['allDevices'] as bool?) ??
                (body['all_devices'] as bool?) ??
                false;
          }
        }
      } catch (_) {
        // Empty or non-JSON body is acceptable if Authorization header is supplied
      }

      final auth = request.context['auth'] as JwtUserClaims?;
      String? userId = auth?.userId;
      String? familyId;
      String? tokenHash;

      if (refreshToken != null && refreshToken.trim().isNotEmpty) {
        try {
          final claims = jwtService.verifyRefreshTokenDetails(refreshToken);
          userId ??= claims.userId;
          familyId = claims.familyId;
          tokenHash = hashRefreshToken(refreshToken);
        } catch (_) {
          // If token format is invalid or expired, still attempt logout if auth claims are present
        }
      }

      if (userId == null) {
        return ApiError.badRequest(
          'Missing refreshToken or valid Authorization credentials.',
        );
      }

      if (_isProdDbUnavailable) {
        return _dbUnavailable();
      }

      try {
        if (dbService.isAvailable && dbService.pool != null) {
          await dbService.withUserContext(userId, (session) async {
            if (allDevices) {
              await session.execute(
                '''
                UPDATE refresh_tokens
                SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
                WHERE user_id = \$1
                ''',
                parameters: [userId],
              );
            } else if (familyId != null) {
              await session.execute(
                '''
                UPDATE refresh_tokens
                SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
                WHERE family_id = \$1
                ''',
                parameters: [familyId],
              );
            } else if (tokenHash != null) {
              await session.execute(
                '''
                UPDATE refresh_tokens
                SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
                WHERE token_hash = \$1
                ''',
                parameters: [tokenHash],
              );
            } else if (auth?.deviceId != null) {
              await session.execute(
                '''
                UPDATE refresh_tokens
                SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
                WHERE user_id = \$1 AND device_id = \$2
                ''',
                parameters: [userId, auth!.deviceId],
              );
            } else {
              await session.execute(
                '''
                UPDATE refresh_tokens
                SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
                WHERE user_id = \$1
                ''',
                parameters: [userId],
              );
            }
          });
        }

        // Mirror in-memory
        for (final item in _inMemoryRefreshTokens.values) {
          if (item['user_id'] == userId) {
            if (allDevices) {
              item['is_revoked'] = true;
              item['revoked_at'] = DateTime.now();
            } else if (familyId != null && item['family_id'] == familyId) {
              item['is_revoked'] = true;
              item['revoked_at'] = DateTime.now();
            } else if (tokenHash != null && item['token_hash'] == tokenHash) {
              item['is_revoked'] = true;
              item['revoked_at'] = DateTime.now();
            } else if (auth?.deviceId != null &&
                item['device_id'] == auth!.deviceId) {
              item['is_revoked'] = true;
              item['revoked_at'] = DateTime.now();
            }
          }
        }

        // Audit log logout / token revocation
        await auditService.record(
          workspaceId: null,
          entityType: 'session',
          entityId: userId,
          action: 'REVOKE',
          actorId: userId,
          actorIp: AuditService.extractClientIp(request),
          actorUserAgent: AuditService.extractUserAgent(request),
          snapshot: {
            'user_id': userId,
            'all_devices': allDevices,
            'device_id': auth?.deviceId,
          },
        );

        return Response.ok(
          jsonEncode({
            'status': 'logged_out',
            'all_devices': allDevices,
          }),
          headers: {'content-type': 'application/json'},
        );
      } catch (e, st) {
        stderr.writeln('[AuthRoutes] Unexpected error during logout: $e\n$st');
        return ApiError.internal('An unexpected error occurred during logout.');
      }
    });

    // GET /api/v1/auth/sessions
    router.get('/api/v1/auth/sessions', (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      if (_isProdDbUnavailable) {
        return _dbUnavailable();
      }

      try {
        final List<Map<String, dynamic>> sessions = [];

        if (dbService.isAvailable && dbService.pool != null) {
          final rows = await dbService.withUserContext(
            auth.userId,
            (session) async {
              return await session.execute(
                '''
                SELECT DISTINCT ON (family_id)
                       id, family_id, device_id, expires_at, created_at, updated_at
                FROM refresh_tokens
                WHERE user_id = \$1 AND is_revoked = FALSE AND expires_at > now()
                ORDER BY family_id, updated_at DESC
                ''',
                parameters: [auth.userId],
              );
            },
          );

          for (final row in rows) {
            sessions.add({
              'id': row[0].toString(),
              'family_id': row[1].toString(),
              'device_id': row[2] as String?,
              'expires_at': (row[3] as DateTime).toIso8601String(),
              'created_at': (row[4] as DateTime).toIso8601String(),
              'updated_at': (row[5] as DateTime).toIso8601String(),
              'is_current': auth.deviceId != null && row[2] == auth.deviceId,
            });
          }
        } else {
          final Map<String, Map<String, dynamic>> byFamily = {};
          for (final item in _inMemoryRefreshTokens.values) {
            if (item['user_id'] == auth.userId &&
                item['is_revoked'] == false &&
                (item['expires_at'] as DateTime).isAfter(DateTime.now())) {
              final fam = item['family_id'] as String;
              if (!byFamily.containsKey(fam) ||
                  (item['updated_at'] as DateTime).isAfter(
                    byFamily[fam]!['updated_at'] as DateTime,
                  )) {
                byFamily[fam] = item;
              }
            }
          }
          for (final item in byFamily.values) {
            sessions.add({
              'id': item['id'],
              'family_id': item['family_id'],
              'device_id': item['device_id'],
              'expires_at': (item['expires_at'] as DateTime).toIso8601String(),
              'created_at': (item['created_at'] as DateTime).toIso8601String(),
              'updated_at': (item['updated_at'] as DateTime).toIso8601String(),
              'is_current':
                  auth.deviceId != null && item['device_id'] == auth.deviceId,
            });
          }
        }

        return Response.ok(
          jsonEncode({'sessions': sessions}),
          headers: {'content-type': 'application/json'},
        );
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected error fetching sessions: $e\n$st',
        );
        return ApiError.internal('Failed to fetch active sessions.');
      }
    });

    // DELETE /api/v1/auth/sessions/<sessionId>
    router.delete('/api/v1/auth/sessions/<sessionId>', (
      Request request,
      String sessionId,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      if (_isProdDbUnavailable) {
        return _dbUnavailable();
      }

      try {
        bool revoked = false;

        if (dbService.isAvailable && dbService.pool != null) {
          final res = await dbService.withUserContext(
            auth.userId,
            (session) async {
              final updateRes = await session.execute(
                '''
                UPDATE refresh_tokens
                SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
                WHERE (id::text = \$1 OR family_id::text = \$1)
                  AND user_id = \$2
                  AND is_revoked = FALSE
                RETURNING id
                ''',
                parameters: [sessionId, auth.userId],
              );

              if (updateRes.isNotEmpty) {
                await auditService.record(
                  workspaceId: null,
                  entityType: 'session',
                  entityId: sessionId,
                  action: 'REVOKE',
                  actorId: auth.userId,
                  actorIp: AuditService.extractClientIp(request),
                  actorUserAgent: AuditService.extractUserAgent(request),
                  snapshot: {
                    'session_id': sessionId,
                    'user_id': auth.userId,
                  },
                  session: session,
                );
              }

              return updateRes;
            },
          );
          revoked = res.isNotEmpty;
        } else {
          for (final item in _inMemoryRefreshTokens.values) {
            if ((item['id'] == sessionId || item['family_id'] == sessionId) &&
                item['user_id'] == auth.userId &&
                item['is_revoked'] == false) {
              item['is_revoked'] = true;
              item['revoked_at'] = DateTime.now();
              revoked = true;
            }
          }

          if (revoked) {
            await auditService.record(
              workspaceId: null,
              entityType: 'session',
              entityId: sessionId,
              action: 'REVOKE',
              actorId: auth.userId,
              actorIp: AuditService.extractClientIp(request),
              actorUserAgent: AuditService.extractUserAgent(request),
              snapshot: {
                'session_id': sessionId,
                'user_id': auth.userId,
              },
            );
          }
        }

        if (!revoked) {
          return ApiError.notFound('Session not found.');
        }

        return Response.ok(
          jsonEncode({
            'status': 'revoked',
            'session_id': sessionId,
          }),
          headers: {'content-type': 'application/json'},
        );
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected error revoking session: $e\n$st',
        );
        return ApiError.internal('Failed to revoke session.');
      }
    });

    // POST /api/v1/auth/sessions/revoke-all
    router.post('/api/v1/auth/sessions/revoke-all', (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      if (_isProdDbUnavailable) {
        return _dbUnavailable();
      }

      try {
        if (dbService.isAvailable && dbService.pool != null) {
          await dbService.withUserContext(auth.userId, (session) async {
            await session.execute(
              '''
              UPDATE refresh_tokens
              SET is_revoked = TRUE, revoked_at = now(), updated_at = now()
              WHERE user_id = \$1 AND is_revoked = FALSE
              ''',
              parameters: [auth.userId],
            );

            await auditService.record(
              workspaceId: null,
              entityType: 'session',
              entityId: auth.userId,
              action: 'REVOKE',
              actorId: auth.userId,
              actorIp: AuditService.extractClientIp(request),
              actorUserAgent: AuditService.extractUserAgent(request),
              snapshot: {
                'user_id': auth.userId,
                'scope': 'all_sessions',
              },
              session: session,
            );
          });
        } else {
          for (final item in _inMemoryRefreshTokens.values) {
            if (item['user_id'] == auth.userId && item['is_revoked'] == false) {
              item['is_revoked'] = true;
              item['revoked_at'] = DateTime.now();
            }
          }

          await auditService.record(
            workspaceId: null,
            entityType: 'session',
            entityId: auth.userId,
            action: 'REVOKE',
            actorId: auth.userId,
            actorIp: AuditService.extractClientIp(request),
            actorUserAgent: AuditService.extractUserAgent(request),
            snapshot: {
              'user_id': auth.userId,
              'scope': 'all_sessions',
            },
          );
        }

        return Response.ok(
          jsonEncode({'status': 'all_sessions_revoked'}),
          headers: {'content-type': 'application/json'},
        );
      } catch (e, st) {
        stderr.writeln(
          '[AuthRoutes] Unexpected error revoking all sessions: $e\n$st',
        );
        return ApiError.internal('Failed to revoke sessions.');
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
