import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:udhar_book/core/config/api_config.dart';
import 'package:udhar_book/features/auth/auth_diagnostics.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/auth/firebase_auth_gateway.dart';

class _FakeFirebaseGateway implements FirebaseAuthGateway {
  @override
  bool get isInitialized => true;

  @override
  String? get initializationError => null;

  @override
  FirebaseIdentityUser? currentUser = const FirebaseIdentityUser(
    uid: 'fb-uid-123',
    email: 'secret@example.com',
    displayName: 'Test User',
    emailVerified: true,
  );

  bool failGetIdToken = false;

  @override
  Future<void> initialize() async {}

  @override
  Future<FirebaseIdentityUser> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async =>
      currentUser!;

  @override
  Future<FirebaseIdentityUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async =>
      currentUser!;

  @override
  Future<FirebaseIdentityUser?> reloadCurrentUser() async => currentUser;

  @override
  Future<String> getIdToken({bool forceRefresh = false}) async {
    if (failGetIdToken) {
      throw StateError('unexpected token error secret-token-value');
    }
    return 'super-secret-firebase-id-token';
  }

  @override
  Future<void> sendEmailVerification() async {}

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {}

  @override
  Future<void> signOut() async {
    currentUser = null;
  }
}

void main() {
  group('ApiConfig diagnostics and WebSocket URI', () {
    test('derives wss:// from https:// and ws:// from http://', () {
      expect(
        ApiConfig.webSocketUri('https://fin-core-api.onrender.com').toString(),
        'wss://fin-core-api.onrender.com/api/v1/sync/ws',
      );
      expect(
        ApiConfig.webSocketUri(
          'http://localhost:8080/',
          isReleaseMode: false,
        ).toString(),
        'ws://localhost:8080/api/v1/sync/ws',
      );
    });

    test('release mode rejects empty or cleartext API_BASE_URL', () {
      expect(
        () => ApiConfig.resolve(overrideUrl: '', isReleaseMode: true),
        throwsStateError,
      );
      expect(
        () => ApiConfig.resolve(
          overrideUrl: 'http://fin-core-api.onrender.com',
          isReleaseMode: true,
        ),
        throwsStateError,
      );
    });

    test('identifies loopback URLs and strips paths/queries in safe label', () {
      expect(ApiConfig.isLoopbackUrl('http://localhost:8080'), isTrue);
      expect(ApiConfig.isLoopbackUrl('http://10.0.2.2:8080'), isTrue);
      expect(
        ApiConfig.isLoopbackUrl('https://fin-core-api.onrender.com'),
        isFalse,
      );
      expect(
        ApiConfig.safeTargetLabel('https://fin-core-api.onrender.com/api/v1'),
        'https://fin-core-api.onrender.com',
      );
    });
  });

  group('AuthDiagnosticsClassifier sanitization', () {
    test('strips unsafe request IDs and preserves safe Render/CF request IDs', () {
      expect(
        AuthDiagnosticsClassifier.sanitizeRequestId({'rndr-id': '4409af81-bab9-4e21'}),
        '4409af81-bab9-4e21',
      );
      expect(
        AuthDiagnosticsClassifier.sanitizeRequestId({'x-request-id': 'bad value with spaces;drop'}),
        isNull,
      );
    });

    test('never logs tokens, emails, passwords, or exception secrets', () {
      final logs = <String>[];
      final classifier = AuthDiagnosticsClassifier(logSink: logs.add);
      final event = classifier.recordException(
        const SocketException('Failed host lookup: secret@example.com bearer-jwt-xyz'),
        endpointPath: '/api/v1/auth/login?token=should-strip',
        elapsedMs: 420,
        attempt: 1,
      );

      expect(event.category, AuthFailureCategory.dnsFailure);
      expect(event.endpointPath, '/api/v1/auth/login');
      expect(event.retryable, isFalse);
      expect(logs.single, isNot(contains('secret@example.com')));
      expect(logs.single, isNot(contains('bearer-jwt-xyz')));
      expect(logs.single, isNot(contains('should-strip')));
      expect(logs.single, contains('cat=dnsFailure'));
      expect(logs.single, contains('elapsed_ms=420'));
    });
  });

  group('AuthSessionService diagnostics & bounded cold-start recovery', () {
    test('TLS HandshakeException fails closed immediately without retry', () async {
      var calls = 0;
      final logs = <String>[];
      final service = AuthSessionService(
        apiBaseUrl: 'https://fin-core-api.onrender.com',
        firebaseGateway: _FakeFirebaseGateway(),
        diagnostics: AuthDiagnosticsClassifier(logSink: logs.add),
        coldStartRetryDelay: Duration.zero,
      );
      final client = MockClient((req) async {
        calls++;
        throw const HandshakeException('CERTIFICATE_VERIFY_FAILED');
      });

      final ok = await service.loginWithIdToken('id-tok-secret', client: client);
      expect(ok, isFalse);
      expect(calls, 1);
      expect(service.lastAuthDiagnostic?.category, AuthFailureCategory.tlsHandshake);
      expect(service.lastAuthResult?.message, contains('TLS'));
      expect(logs.join('\n'), isNot(contains('id-tok-secret')));
    });

    test('retries once on connection reset and succeeds on attempt 2', () async {
      var calls = 0;
      final messages = <String?>[];
      final service = AuthSessionService(
        apiBaseUrl: 'https://fin-core-api.onrender.com',
        firebaseGateway: _FakeFirebaseGateway(),
        coldStartRetryDelay: Duration.zero,
      );
      service.addListener(() {
        messages.add(service.connectingMessage);
      });

      final client = MockClient((req) async {
        calls++;
        expect(req.url.toString(), 'https://fin-core-api.onrender.com/api/v1/auth/login');
        if (calls == 1) {
          throw http.ClientException('Connection closed before full header was received');
        }
        return http.Response(
          jsonEncode({
            'access_token': 'access-jwt-1',
            'refresh_token': 'refresh-jwt-1',
            'user': {
              'id': '11111111-1111-4111-8111-111111111111',
              'auth_provider_id': 'fb-uid-123',
              'email': 'secret@example.com',
              'display_name': 'Test User',
              'workspaces': {},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final ok = await service.loginWithIdToken('fb-id-token', client: client);
      expect(ok, isTrue);
      expect(calls, 2);
      expect(service.isAuthenticated, isTrue);
      expect(
        messages.any((m) => m != null && m.contains('waking up')),
        isTrue,
      );
    });

    test('retries once on HTTP 503 cold-start wake-up then succeeds', () async {
      var calls = 0;
      final service = AuthSessionService(
        apiBaseUrl: 'https://fin-core-api.onrender.com',
        firebaseGateway: _FakeFirebaseGateway(),
        coldStartRetryDelay: Duration.zero,
      );
      final client = MockClient((req) async {
        calls++;
        if (calls == 1) {
          return http.Response('Service waking up', 503, headers: {'rndr-id': 'rndr-123'});
        }
        return http.Response(
          jsonEncode({
            'access_token': 'access-jwt-2',
            'refresh_token': 'refresh-jwt-2',
            'user': {
              'id': '11111111-1111-4111-8111-111111111111',
              'auth_provider_id': 'fb-uid-123',
              'email': 'secret@example.com',
              'display_name': 'Test User',
              'workspaces': {},
            },
          }),
          200,
        );
      });

      final ok = await service.loginWithIdToken('fb-id-token', client: client);
      expect(ok, isTrue);
      expect(calls, 2);
    });

    test('does not retry on 401, 429, 500, or malformed JSON', () async {
      for (final scenario in [
        (401, '{}', AuthFailureCategory.backendAuthRejected),
        (429, '{}', AuthFailureCategory.rateLimited),
        (500, '{}', AuthFailureCategory.backendServerError),
        (200, 'not-json', AuthFailureCategory.malformedResponse),
      ]) {
        var calls = 0;
        final service = AuthSessionService(
          apiBaseUrl: 'https://fin-core-api.onrender.com',
          firebaseGateway: _FakeFirebaseGateway(),
          coldStartRetryDelay: Duration.zero,
        );
        final client = MockClient((req) async {
          calls++;
          return http.Response(scenario.$2, scenario.$1);
        });

        final ok = await service.loginWithIdToken('fb-id-token', client: client);
        expect(ok, isFalse, reason: 'status=${scenario.$1}');
        expect(calls, 1, reason: 'must not retry status=${scenario.$1}');
        expect(service.lastAuthDiagnostic?.category, scenario.$3);
      }
    });

    test('records Firebase token acquisition failure without leaking secrets', () async {
      final gw = _FakeFirebaseGateway()..failGetIdToken = true;
      final logs = <String>[];
      final service = AuthSessionService(
        apiBaseUrl: 'https://fin-core-api.onrender.com',
        firebaseGateway: gw,
        diagnostics: AuthDiagnosticsClassifier(logSink: logs.add),
      );

      final result = await service.completeVerifiedEmailSignIn();
      expect(result.isSuccess, isFalse);
      expect(result.failureReason, AuthFailureReason.tokenRejected);
      expect(
        service.lastAuthDiagnostic?.category,
        AuthFailureCategory.firebaseTokenFailure,
      );
      expect(logs.join('\n'), isNot(contains('secret-token-value')));
    });

    test('retries once on TimeoutException and surfaces clear message', () async {
      var calls = 0;
      final service = AuthSessionService(
        apiBaseUrl: 'https://fin-core-api.onrender.com',
        firebaseGateway: _FakeFirebaseGateway(),
        coldStartRetryDelay: Duration.zero,
      );
      final client = MockClient((req) async {
        calls++;
        throw TimeoutException('request timed out');
      });

      final ok = await service.loginWithIdToken('fb-id-token', client: client);
      expect(ok, isFalse);
      expect(calls, 2);
      expect(service.lastAuthDiagnostic?.category, AuthFailureCategory.timeout);
      expect(service.lastAuthResult?.message, contains('timed out'));
    });
  });
}
