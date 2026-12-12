import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/config/api_config.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';

void main() {
  group('GAP-01: ApiConfig validation', () {
    test('defaults to http://localhost:8080 in non-release mode when unset or empty', () {
      expect(
        ApiConfig.resolve(isReleaseMode: false),
        equals('http://localhost:8080'),
      );
      expect(
        ApiConfig.resolve(overrideUrl: '', isReleaseMode: false),
        equals('http://localhost:8080'),
      );
      expect(
        ApiConfig.resolve(overrideUrl: '   ', isReleaseMode: false),
        equals('http://localhost:8080'),
      );
    });

    test('strips trailing slashes and accepts valid http/https in non-release mode', () {
      expect(
        ApiConfig.resolve(
          overrideUrl: 'http://10.0.2.2:8080/',
          isReleaseMode: false,
        ),
        equals('http://10.0.2.2:8080'),
      );
      expect(
        ApiConfig.resolve(
          overrideUrl: 'https://staging.udharbook.app///',
          isReleaseMode: false,
        ),
        equals('https://staging.udharbook.app'),
      );
      expect(
        ApiConfig.resolve(
          overrideUrl: 'https://api.udharbook.app/api/',
          isReleaseMode: false,
        ),
        equals('https://api.udharbook.app/api'),
      );
    });

    test('rejects malformed URLs, missing host, unsupported schemes, and queries/fragments', () {
      for (final bad in [
        'not-a-url',
        'https://',
        'ftp://files.udharbook.app',
        'https://api.udharbook.app?foo=bar',
        'https://api.udharbook.app#frag',
        'http:///missing-host',
      ]) {
        expect(
          () => ApiConfig.resolve(overrideUrl: bad, isReleaseMode: false),
          throwsA(isA<FormatException>()),
          reason: 'Should reject "$bad" in non-release mode',
        );
        expect(
          () => ApiConfig.resolve(overrideUrl: bad, isReleaseMode: true),
          throwsA(isA<FormatException>()),
          reason: 'Should reject "$bad" in release mode',
        );
      }
    });

    test('in release mode, rejects unset/empty URL and cleartext http:// URLs', () {
      expect(
        () => ApiConfig.resolve(isReleaseMode: true),
        throwsA(isA<StateError>()),
      );
      expect(
        () => ApiConfig.resolve(overrideUrl: '   ', isReleaseMode: true),
        throwsA(isA<StateError>()),
      );
      expect(
        () => ApiConfig.resolve(
          overrideUrl: 'http://api.udharbook.app',
          isReleaseMode: true,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('https://'),
          ),
        ),
      );
    });

    test('in release mode, accepts valid https:// URLs and normalizes trailing slashes', () {
      expect(
        ApiConfig.resolve(
          overrideUrl: 'https://api.udharbook.app/',
          isReleaseMode: true,
        ),
        equals('https://api.udharbook.app'),
      );
      expect(
        ApiConfig.resolve(
          overrideUrl: 'https://api.udharbook.app:8443',
          isReleaseMode: true,
        ),
        equals('https://api.udharbook.app:8443'),
      );
    });

    test('AuthSessionService normalizes explicit baseUrl and defaults cleanly in tests', () {
      final defaultService = AuthSessionService();
      expect(defaultService.apiBaseUrl, equals('http://localhost:8080'));

      final customService = AuthSessionService(
        apiBaseUrl: 'https://api.udharbook.app/',
      );
      expect(customService.apiBaseUrl, equals('https://api.udharbook.app'));
    });
  });
}
