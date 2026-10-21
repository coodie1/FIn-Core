import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:test/test.dart';

void main() {
  group('JWT Service', () {
    late EnvConfig config;
    late JwtService jwtService;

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
        jwtSecret: 'test_secret_key_32_characters_long_for_tests!',
        refreshSecret: 'test_refresh_secret_key_32_characters_long!',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
      );
      jwtService = JwtService(config);
    });

    test('generates access token with 15-minute expiration and correct claims', () {
      final claims = JwtUserClaims(
        userId: 'user-uuid-123',
        email: 'ahmed@example.pk',
        workspaces: {'ws-1': 'owner', 'ws-2': 'editor'},
        deviceId: 'device-abc',
      );

      final tokenPair = jwtService.generateTokenPair(claims);
      expect(tokenPair.accessToken, isNotEmpty);
      expect(tokenPair.refreshToken, isNotEmpty);
      expect(tokenPair.expiresInSeconds, equals(15 * 60));

      // Verify access token
      final verified = jwtService.verifyAccessToken(tokenPair.accessToken);
      expect(verified.userId, equals('user-uuid-123'));
      expect(verified.email, equals('ahmed@example.pk'));
      expect(verified.workspaces['ws-1'], equals('owner'));
      expect(verified.workspaces['ws-2'], equals('editor'));
      expect(verified.deviceId, equals('device-abc'));
    });

    test('verifies refresh token with device binding', () {
      final claims = JwtUserClaims(
        userId: 'user-uuid-456',
        workspaces: {'ws-1': 'viewer'},
        deviceId: 'phone-xyz',
      );

      final tokenPair = jwtService.generateTokenPair(claims);

      // Matches device
      final userId = jwtService.verifyRefreshToken(
        tokenPair.refreshToken,
        expectedDeviceId: 'phone-xyz',
      );
      expect(userId, equals('user-uuid-456'));

      // Rejects mismatched device
      expect(
        () => jwtService.verifyRefreshToken(
          tokenPair.refreshToken,
          expectedDeviceId: 'different-device',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects token signed with wrong secret', () {
      final impostorJwt = JWT({'sub': 'attacker'});
      final forgedToken = impostorJwt.sign(SecretKey('completely_wrong_secret_key_here'));

      expect(
        () => jwtService.verifyAccessToken(forgedToken),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects expired token', () {
      final expiredJwt = JWT(
        {'sub': 'user-expired', 'workspaces': {}},
        issuer: 'udharbook',
        audience: Audience.one('udharbook-api'),
      );
      // Generate token that already expired 1 minute ago
      final expiredToken = expiredJwt.sign(
        SecretKey(config.jwtSecret),
        expiresIn: const Duration(seconds: -60),
      );

      expect(
        () => jwtService.verifyAccessToken(expiredToken),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('expired'),
        )),
      );
    });
  });
}
