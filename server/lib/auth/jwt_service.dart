import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:uuid/uuid.dart';

import '../config/env_config.dart';

class TokenPair {
  final String accessToken;
  final String refreshToken;
  final int expiresInSeconds;

  TokenPair({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresInSeconds,
  });

  Map<String, dynamic> toJson() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'token_type': 'Bearer',
    'expires_in': expiresInSeconds,
  };
}

class RefreshTokenClaims {
  final String userId;
  final String jti;
  final String familyId;
  final String? deviceId;

  RefreshTokenClaims({
    required this.userId,
    required this.jti,
    required this.familyId,
    this.deviceId,
  });
}

class JwtUserClaims {
  final String userId;
  final String? email;
  final Map<String, String>
  workspaces; // workspaceId -> role ('owner'|'admin'|'editor'|'viewer')
  final String? deviceId;

  JwtUserClaims({
    required this.userId,
    this.email,
    required this.workspaces,
    this.deviceId,
  });

  factory JwtUserClaims.fromMap(Map<String, dynamic> payload) {
    final sub = payload['sub'] as String? ?? '';
    final email = payload['email'] as String?;
    final deviceId = payload['device_id'] as String?;
    final wsRaw = payload['workspaces'] as Map<String, dynamic>? ?? {};
    final workspaces = wsRaw.map((k, v) => MapEntry(k, v.toString()));

    return JwtUserClaims(
      userId: sub,
      email: email,
      workspaces: workspaces,
      deviceId: deviceId,
    );
  }

  Map<String, dynamic> toMap() => {
    'sub': userId,
    if (email != null) 'email': email,
    'workspaces': workspaces,
    if (deviceId != null) 'device_id': deviceId,
  };
}

class JwtService {
  final EnvConfig config;
  static const int accessTokenDurationSeconds = 15 * 60; // 15 minutes
  static const int refreshTokenDurationSeconds = 30 * 24 * 60 * 60; // 30 days

  JwtService(this.config);

  /// Generate Access Token + Refresh Token
  TokenPair generateTokenPair(
    JwtUserClaims claims, {
    String? jti,
    String? familyId,
  }) {
    // Access token (15 mins)
    final accessJwt = JWT(
      claims.toMap(),
      issuer: 'udharbook',
      audience: Audience.one('udharbook-api'),
    );

    final accessToken = accessJwt.sign(
      SecretKey(config.jwtSecret),
      expiresIn: const Duration(seconds: accessTokenDurationSeconds),
    );

    final tokenJti = jti ?? const Uuid().v4();
    final tokenFamily = familyId ?? const Uuid().v4();

    // Refresh token (30 days)
    final refreshJwt = JWT(
      {
        'sub': claims.userId,
        'jti': tokenJti,
        'family_id': tokenFamily,
        'type': 'refresh',
        if (claims.deviceId != null) 'device_id': claims.deviceId,
      },
      issuer: 'udharbook',
      audience: Audience.one('udharbook-api'),
    );

    final refreshToken = refreshJwt.sign(
      SecretKey(config.refreshSecret),
      expiresIn: const Duration(seconds: refreshTokenDurationSeconds),
    );

    return TokenPair(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresInSeconds: accessTokenDurationSeconds,
    );
  }

  /// Verify and decode Access Token
  JwtUserClaims verifyAccessToken(String token) {
    try {
      final jwt = JWT.verify(
        token,
        SecretKey(config.jwtSecret),
        issuer: 'udharbook',
        audience: Audience.one('udharbook-api'),
      );
      return JwtUserClaims.fromMap(jwt.payload as Map<String, dynamic>);
    } on JWTExpiredException {
      throw const FormatException('Token has expired');
    } on JWTInvalidException {
      throw const FormatException('Invalid token');
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Token verification failed');
    }
  }

  /// Verify and decode Refresh Token details (userId, jti, familyId, deviceId)
  RefreshTokenClaims verifyRefreshTokenDetails(
    String token, {
    String? expectedDeviceId,
  }) {
    try {
      final jwt = JWT.verify(
        token,
        SecretKey(config.refreshSecret),
        issuer: 'udharbook',
        audience: Audience.one('udharbook-api'),
      );
      final payload = jwt.payload as Map<String, dynamic>;
      if (payload['type'] != 'refresh') {
        throw const FormatException('Invalid token type for refresh');
      }

      if (expectedDeviceId != null &&
          payload['device_id'] != null &&
          payload['device_id'] != expectedDeviceId) {
        throw const FormatException('Device ID mismatch');
      }

      final sub = payload['sub'] as String? ?? '';
      if (sub.isEmpty) {
        throw const FormatException('Missing sub in refresh token');
      }

      final jti = payload['jti'] as String? ??
          const Uuid().v5(Namespace.url.value, token);
      final familyId = payload['family_id'] as String? ?? jti;
      final deviceId = payload['device_id'] as String?;

      return RefreshTokenClaims(
        userId: sub,
        jti: jti,
        familyId: familyId,
        deviceId: deviceId,
      );
    } on JWTExpiredException {
      throw const FormatException('Refresh token has expired');
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Invalid refresh token');
    }
  }

  /// Verify and decode Refresh Token returning user ID (backwards compatible)
  String verifyRefreshToken(String token, {String? expectedDeviceId}) {
    return verifyRefreshTokenDetails(
      token,
      expectedDeviceId: expectedDeviceId,
    ).userId;
  }
}
