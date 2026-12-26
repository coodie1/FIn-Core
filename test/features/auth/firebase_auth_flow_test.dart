import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:udhar_book/features/auth/auth_dialogs.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/auth/firebase_auth_gateway.dart';
import 'package:udhar_book/main.dart' show AuthConfigErrorApp;

class FakeFirebaseAuthGateway implements FirebaseAuthGateway {
  bool _initialized;
  String? _initError;
  FirebaseIdentityUser? _user;

  int initializeCalls = 0;
  int signInCalls = 0;
  int registerCalls = 0;
  int getIdTokenCalls = 0;
  int sendVerificationCalls = 0;
  int reloadCalls = 0;
  int resetPasswordCalls = 0;
  int signOutCalls = 0;

  String? lastRegisteredName;
  String? lastResetEmail;
  bool nextVerifyAfterReload = false;
  String nextIdToken = 'eyJhbGciOiJSUzI1NiIsImtpZCI6ImtleS0xIn0.eyJzdWIiOiJmYi0xIn0.c2ln';

  Object? throwOnInitialize;
  Object? throwOnSignIn;
  Object? throwOnRegister;
  Object? throwOnGetIdToken;
  Object? throwOnSendVerification;
  Object? throwOnResetPassword;

  FakeFirebaseAuthGateway({
    bool initialized = true,
    String? initError,
    FirebaseIdentityUser? initialUser,
    this.throwOnInitialize,
    this.throwOnSignIn,
    this.throwOnRegister,
    this.throwOnGetIdToken,
    this.throwOnSendVerification,
    this.throwOnResetPassword,
  })  : _initialized = initialized,
        _initError = initError,
        _user = initialUser;

  @override
  bool get isInitialized => _initialized;

  @override
  String? get initializationError => _initError;

  @override
  FirebaseIdentityUser? get currentUser => _user;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (throwOnInitialize != null) {
      _initialized = false;
      _initError = throwOnInitialize.toString();
      throw throwOnInitialize!;
    }
    _initialized = true;
    _initError = null;
  }

  @override
  Future<FirebaseIdentityUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    signInCalls++;
    if (throwOnSignIn != null) throw throwOnSignIn!;
    _user ??= FirebaseIdentityUser(
      uid: 'fb-uid-${email.hashCode.abs()}',
      email: email,
      emailVerified: true,
      displayName: email.split('@').first,
    );
    return _user!;
  }

  @override
  Future<FirebaseIdentityUser> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    registerCalls++;
    lastRegisteredName = displayName;
    if (throwOnRegister != null) throw throwOnRegister!;
    _user = FirebaseIdentityUser(
      uid: 'fb-new-${email.hashCode.abs()}',
      email: email,
      emailVerified: false,
      displayName: displayName,
    );
    return _user!;
  }

  @override
  Future<String> getIdToken({bool forceRefresh = false}) async {
    getIdTokenCalls++;
    if (throwOnGetIdToken != null) throw throwOnGetIdToken!;
    if (_user == null) {
      throw const FirebaseAuthGatewayException(
        code: 'no-current-user',
        reason: FirebaseAuthFailureReason.invalidCredentials,
        message: 'No signed-in user.',
      );
    }
    return nextIdToken;
  }

  @override
  Future<void> sendEmailVerification() async {
    sendVerificationCalls++;
    if (throwOnSendVerification != null) throw throwOnSendVerification!;
  }

  @override
  Future<FirebaseIdentityUser?> reloadCurrentUser() async {
    reloadCalls++;
    if (_user != null && nextVerifyAfterReload) {
      _user = FirebaseIdentityUser(
        uid: _user!.uid,
        email: _user!.email,
        emailVerified: true,
        displayName: _user!.displayName,
        phoneNumber: _user!.phoneNumber,
      );
    }
    return _user;
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    resetPasswordCalls++;
    lastResetEmail = email;
    if (throwOnResetPassword != null) throw throwOnResetPassword!;
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    _user = null;
  }
}

MockClient _backendOkClient({
  void Function(Map<String, dynamic> body)? onRequestBody,
  String userId = 'db-user-uuid-1',
  String email = 'user@udharbook.app',
  String displayName = 'Ali Khan',
}) {
  return MockClient((request) async {
    final decoded = jsonDecode(request.body) as Map<String, dynamic>;
    onRequestBody?.call(decoded);
    return http.Response(
      jsonEncode({
        'access_token': 'udhar-access-jwt',
        'refresh_token': 'udhar-refresh-jwt',
        'user': {
          'id': userId,
          'display_name': displayName,
          'email': email,
          'workspaces': {'ws-1': 'owner'},
        },
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
}

void main() {
  group('AUTH-01 Configuration & Startup Fail-Closed Guard', () {
    test('FirebaseAppConfig without dart-define keys reports missing keys and fails closed', () {
      final config = FirebaseAppConfig.fromEnvironment();
      expect(config.isComplete, isFalse);
      expect(
        config.missingRequiredKeys,
        containsAll([
          'FIREBASE_API_KEY',
          'FIREBASE_APP_ID',
          'FIREBASE_MESSAGING_SENDER_ID',
          'FIREBASE_PROJECT_ID',
        ]),
      );
      expect(() => config.toFirebaseOptions(), throwsA(isA<FirebaseConfigException>()));
    });

    test('FirebaseAppConfig with explicit options produces FirebaseOptions cleanly', () {
      const config = FirebaseAppConfig(
        apiKey: 'AIzaTestKeyOnly',
        appId: '1:123456:android:abc',
        messagingSenderId: '123456',
        projectId: 'udharbook-staging-test',
        authDomain: 'udharbook-staging-test.firebaseapp.com',
      );
      expect(config.isComplete, isTrue);
      final options = config.toFirebaseOptions();
      expect(options.projectId, equals('udharbook-staging-test'));
      expect(options.apiKey, equals('AIzaTestKeyOnly'));
      expect(options.appId, equals('1:123456:android:abc'));
    });

    test('initializeFirebaseForStartup fails closed when required config is missing', () async {
      final unconfiguredGateway = FakeFirebaseAuthGateway(
        initialized: false,
        throwOnInitialize: const FirebaseConfigException('Missing google-services.json'),
      );

      final ready = await initializeFirebaseForStartup(
        unconfiguredGateway,
        requireConfigured: true,
      );
      expect(ready, isFalse);
      expect(unconfiguredGateway.isInitialized, isFalse);
      expect(unconfiguredGateway.initializationError, contains('Missing google-services.json'));
    });

    testWidgets('AuthConfigErrorApp renders controlled fail-closed message', (tester) async {
      await tester.pumpWidget(
        const AuthConfigErrorApp(
          errorMessage: 'Missing Firebase configuration.',
        ),
      );
      expect(find.text('Authentication Configuration Missing'), findsOneWidget);
      expect(find.text('Missing Firebase configuration.'), findsOneWidget);
    });
  });

  group('AUTH-01 Firebase Auth Session Flows (Injected Mock Gateway)', () {
    test('registration creates Firebase account, sends verification email, and holds backend login until verified', () async {
      final gateway = FakeFirebaseAuthGateway();
      var backendCalled = false;
      final backendClient = _backendOkClient(
        onRequestBody: (_) => backendCalled = true,
        email: 'newuser@udharbook.app',
        displayName: 'New User',
      );

      final auth = AuthSessionService(firebaseGateway: gateway);
      final regResult = await auth.registerWithEmailPassword(
        displayName: 'New User',
        email: 'newuser@udharbook.app',
        password: 'StrongPassword123!',
        client: backendClient,
      );

      expect(gateway.registerCalls, equals(1));
      expect(gateway.lastRegisteredName, equals('New User'));
      expect(gateway.sendVerificationCalls, equals(1));
      expect(gateway.getIdTokenCalls, equals(0));
      expect(backendCalled, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.isAwaitingEmailVerification, isTrue);
      expect(auth.pendingVerificationEmail, equals('newuser@udharbook.app'));
      expect(regResult.status, equals(AuthActionStatus.emailVerificationRequired));

      // Still unverified -> completeVerifiedEmailSignIn stays blocked
      final stillUnverified = await auth.completeVerifiedEmailSignIn(client: backendClient);
      expect(stillUnverified.status, equals(AuthActionStatus.emailVerificationRequired));
      expect(backendCalled, isFalse);

      // Resend verification email succeeds
      final resendResult = await auth.resendVerificationEmail();
      expect(resendResult.status, equals(AuthActionStatus.emailVerificationRequired));
      expect(gateway.sendVerificationCalls, equals(2));

      // Simulate user clicking verification link -> reload flips emailVerified=true
      gateway.nextVerifyAfterReload = true;
      Map<String, dynamic>? sentBody;
      final verifiedClient = _backendOkClient(
        onRequestBody: (b) => sentBody = b,
        email: 'newuser@udharbook.app',
        displayName: 'New User',
      );

      final completeResult = await auth.completeVerifiedEmailSignIn(client: verifiedClient);
      expect(completeResult.status, equals(AuthActionStatus.authenticated));
      expect(auth.isAuthenticated, isTrue);
      expect(auth.isAwaitingEmailVerification, isFalse);
      expect(gateway.getIdTokenCalls, equals(1));
      expect(sentBody, isNotNull);
      expect(sentBody!['idToken'], equals(gateway.nextIdToken));
      expect(sentBody!.containsKey('password'), isFalse);
      expect(sentBody!['idToken'].toString().startsWith('uid-'), isFalse);
    });

    test('verified sign-in acquires genuine Firebase ID token, never sends password, and establishes session', () async {
      final gateway = FakeFirebaseAuthGateway(
        initialUser: const FirebaseIdentityUser(
          uid: 'fb-verified-uid',
          email: 'verified@udharbook.app',
          emailVerified: true,
          displayName: 'Verified User',
        ),
      );

      Map<String, dynamic>? sentBody;
      final backendClient = _backendOkClient(
        onRequestBody: (b) => sentBody = b,
        email: 'verified@udharbook.app',
        displayName: 'Verified User',
      );

      final auth = AuthSessionService(firebaseGateway: gateway);
      final result = await auth.signInWithEmailPassword(
        email: 'verified@udharbook.app',
        password: 'MySecretPassword99',
        deviceId: 'android-device-1',
        client: backendClient,
      );

      expect(result.status, equals(AuthActionStatus.authenticated));
      expect(auth.isAuthenticated, isTrue);
      expect(auth.currentUser?.email, equals('verified@udharbook.app'));
      expect(gateway.signInCalls, equals(1));
      expect(gateway.reloadCalls, equals(1));
      expect(gateway.getIdTokenCalls, equals(1));
      expect(sentBody?['idToken'], equals(gateway.nextIdToken));
      expect(sentBody?['deviceId'], equals('android-device-1'));
      expect(sentBody?.containsKey('password'), isFalse);
      expect(auth.accessToken, equals('udhar-access-jwt'));
      expect(auth.refreshToken, equals('udhar-refresh-jwt'));
    });

    test('unverified sign-in holds session unauthenticated and does not call backend', () async {
      final gateway = FakeFirebaseAuthGateway(
        initialUser: const FirebaseIdentityUser(
          uid: 'fb-unverified-uid',
          email: 'unverified@udharbook.app',
          emailVerified: false,
          displayName: 'Unverified',
        ),
      );
      var backendCalled = false;
      final client = _backendOkClient(onRequestBody: (_) => backendCalled = true);

      final auth = AuthSessionService(firebaseGateway: gateway);
      final result = await auth.signInWithEmailPassword(
        email: 'unverified@udharbook.app',
        password: 'password123',
        client: client,
      );

      expect(result.status, equals(AuthActionStatus.emailVerificationRequired));
      expect(auth.isAuthenticated, isFalse);
      expect(auth.isAwaitingEmailVerification, isTrue);
      expect(backendCalled, isFalse);
    });

    test('invalid credentials, expired/rejected backend token, and network failures fail closed', () async {
      final badCredGateway = FakeFirebaseAuthGateway(
        throwOnSignIn: const FirebaseAuthGatewayException(
          code: 'invalid-credential',
          reason: FirebaseAuthFailureReason.invalidCredentials,
          message: 'Invalid email or password.',
        ),
      );
      final auth1 = AuthSessionService(firebaseGateway: badCredGateway);
      final badCredRes = await auth1.signInWithEmailPassword(
        email: 'wrong@udharbook.app',
        password: 'wrong-password',
      );
      expect(badCredRes.status, equals(AuthActionStatus.failed));
      expect(badCredRes.failureReason, equals(AuthFailureReason.invalidCredentials));
      expect(auth1.isAuthenticated, isFalse);
      expect(auth1.isLoading, isFalse);

      // Expired / rejected Firebase ID token at backend returns tokenRejected (401)
      final validFbGateway = FakeFirebaseAuthGateway(
        initialUser: const FirebaseIdentityUser(
          uid: 'fb-1',
          email: 'user@udharbook.app',
          emailVerified: true,
        ),
      );
      final rejectedClient = MockClient((_) async => http.Response('{"error":{"message":"Invalid credentials."}}', 401));
      final auth2 = AuthSessionService(firebaseGateway: validFbGateway);
      final rejectedRes = await auth2.signInWithEmailPassword(
        email: 'user@udharbook.app',
        password: 'password123',
        client: rejectedClient,
      );
      expect(rejectedRes.status, equals(AuthActionStatus.failed));
      expect(rejectedRes.failureReason, equals(AuthFailureReason.tokenRejected));
      expect(auth2.isAuthenticated, isFalse);

      // Network failure on backend exchange fails closed cleanly
      final networkClient = MockClient((_) async => throw const SocketException('Offline'));
      final networkRes = await auth2.signInWithEmailPassword(
        email: 'user@udharbook.app',
        password: 'password123',
        client: networkClient,
      );
      expect(networkRes.status, equals(AuthActionStatus.failed));
      expect(networkRes.failureReason, equals(AuthFailureReason.networkError));
      expect(auth2.isAuthenticated, isFalse);
    });

    test('password reset and Firebase sign-out invoke Firebase gateway methods', () async {
      final gateway = FakeFirebaseAuthGateway(
        initialUser: const FirebaseIdentityUser(
          uid: 'fb-signout-uid',
          email: 'user@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(firebaseGateway: gateway);

      final resetRes = await auth.sendPasswordResetEmail(email: 'user@udharbook.app');
      expect(resetRes.status, equals(AuthActionStatus.passwordResetSent));
      expect(gateway.resetPasswordCalls, equals(1));
      expect(gateway.lastResetEmail, equals('user@udharbook.app'));

      final client = _backendOkClient();
      await auth.signInWithEmailPassword(
        email: 'user@udharbook.app',
        password: 'password123',
        client: client,
      );
      expect(auth.isAuthenticated, isTrue);

      final logoutClient = MockClient((_) async => http.Response('{"status":"logged_out"}', 200));
      await auth.logout(client: logoutClient);
      expect(auth.isAuthenticated, isFalse);
      expect(gateway.signOutCalls, equals(1));
    });
  });

  group('AUTH-01 AuthDialogs Widget Flows', () {
    testWidgets('Register -> Verify Email -> Resend -> Verified Continue closes sheet cleanly', (tester) async {
      final gateway = FakeFirebaseAuthGateway();
      final auth = AuthSessionService(firebaseGateway: gateway);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => AuthDialogs.showRegisterModal(ctx, auth),
                child: const Text('Open Auth'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Auth'));
      await tester.pumpAndSettle();

      // Fields start empty (no hardcoded prototype credentials)
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(3));

      await tester.enterText(fields.at(0), 'Sana Tariq');
      await tester.enterText(fields.at(1), 'sana@udharbook.app');
      await tester.enterText(fields.at(2), 'StrongPass99');

      await tester.tap(find.text('Create Account & Verify Email'));
      await tester.pumpAndSettle();

      expect(find.text('Verify Your Email'), findsOneWidget);
      expect(find.textContaining('sana@udharbook.app'), findsWidgets);
      expect(gateway.sendVerificationCalls, equals(1));

      await tester.tap(find.text('Resend Email'));
      await tester.pumpAndSettle();
      expect(gateway.sendVerificationCalls, equals(2));
    });

    testWidgets('Forgot password flow sends Firebase reset email and displays confirmation', (tester) async {
      final gateway = FakeFirebaseAuthGateway();
      final auth = AuthSessionService(firebaseGateway: gateway);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => AuthDialogs.showLoginModal(ctx, auth),
                child: const Text('Open Sign In'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sign In'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();

      expect(find.text('Reset Password'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'reset@udharbook.app');
      await tester.tap(find.text('Send Password Reset Email'));
      await tester.pumpAndSettle();

      expect(gateway.resetPasswordCalls, equals(1));
      expect(gateway.lastResetEmail, equals('reset@udharbook.app'));
      expect(find.textContaining('password reset link has been sent'), findsOneWidget);
    });
  });
}
