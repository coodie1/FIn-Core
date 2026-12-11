import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Explicit Firebase client configuration loaded from build-time `--dart-define`
/// environment values (never hardcoded secrets or invented project IDs).
class FirebaseAppConfig {
  final String apiKey;
  final String appId;
  final String messagingSenderId;
  final String projectId;
  final String? authDomain;
  final String? storageBucket;
  final String? iosBundleId;

  const FirebaseAppConfig({
    required this.apiKey,
    required this.appId,
    required this.messagingSenderId,
    required this.projectId,
    this.authDomain,
    this.storageBucket,
    this.iosBundleId,
  });

  factory FirebaseAppConfig.fromEnvironment() {
    const apiKey = String.fromEnvironment('FIREBASE_API_KEY');
    const appId = String.fromEnvironment('FIREBASE_APP_ID');
    const messagingSenderId =
        String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
    const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
    const authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
    const storageBucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
    const iosBundleId = String.fromEnvironment('FIREBASE_IOS_BUNDLE_ID');

    return FirebaseAppConfig(
      apiKey: apiKey.trim(),
      appId: appId.trim(),
      messagingSenderId: messagingSenderId.trim(),
      projectId: projectId.trim(),
      authDomain: authDomain.trim().isEmpty ? null : authDomain.trim(),
      storageBucket: storageBucket.trim().isEmpty ? null : storageBucket.trim(),
      iosBundleId: iosBundleId.trim().isEmpty ? null : iosBundleId.trim(),
    );
  }

  bool get isComplete =>
      apiKey.isNotEmpty &&
      appId.isNotEmpty &&
      messagingSenderId.isNotEmpty &&
      projectId.isNotEmpty;

  List<String> get missingRequiredKeys {
    final missing = <String>[];
    if (apiKey.isEmpty) missing.add('FIREBASE_API_KEY');
    if (appId.isEmpty) missing.add('FIREBASE_APP_ID');
    if (messagingSenderId.isEmpty) missing.add('FIREBASE_MESSAGING_SENDER_ID');
    if (projectId.isEmpty) missing.add('FIREBASE_PROJECT_ID');
    return missing;
  }

  FirebaseOptions toFirebaseOptions() {
    if (!isComplete) {
      throw FirebaseConfigException(
        'Missing required Firebase configuration keys: ${missingRequiredKeys.join(', ')}. '
        'Supply native google-services.json / GoogleService-Info.plist or build with --dart-define values.',
      );
    }

    return FirebaseOptions(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: messagingSenderId,
      projectId: projectId,
      authDomain: authDomain,
      storageBucket: storageBucket,
      iosBundleId: iosBundleId,
    );
  }
}

/// Thrown when genuine Firebase configuration is missing or initialization fails.
class FirebaseConfigException implements Exception {
  final String message;
  final Object? cause;

  const FirebaseConfigException(this.message, [this.cause]);

  @override
  String toString() => 'FirebaseConfigException: $message';
}

enum FirebaseAuthFailureReason {
  invalidCredentials,
  emailAlreadyInUse,
  weakPassword,
  invalidEmail,
  userDisabled,
  emailVerificationRequired,
  tooManyRequests,
  networkError,
  requiresRecentLogin,
  notConfigured,
  unknown,
}

/// Typed exception surfaced by [FirebaseAuthGateway] implementations.
class FirebaseAuthGatewayException implements Exception {
  final String code;
  final FirebaseAuthFailureReason reason;
  final String message;
  final Object? cause;

  const FirebaseAuthGatewayException({
    required this.code,
    required this.reason,
    required this.message,
    this.cause,
  });

  @override
  String toString() => 'FirebaseAuthGatewayException($code): $message';
}

/// Immutable projection of the currently authenticated Firebase user.
class FirebaseIdentityUser {
  final String uid;
  final String? email;
  final bool emailVerified;
  final String? displayName;
  final String? phoneNumber;
  final String? photoUrl;

  const FirebaseIdentityUser({
    required this.uid,
    this.email,
    required this.emailVerified,
    this.displayName,
    this.phoneNumber,
    this.photoUrl,
  });
}

/// Abstraction over Firebase Core and Firebase Auth SDK calls so application
/// authentication logic can run against live Firebase in production and
/// deterministic test doubles in unit/widget tests.
abstract class FirebaseAuthGateway {
  bool get isInitialized;
  String? get initializationError;
  FirebaseIdentityUser? get currentUser;

  Future<void> initialize();

  Future<FirebaseIdentityUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  });

  Future<FirebaseIdentityUser> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  });

  Future<String> getIdToken({bool forceRefresh = false});

  Future<void> sendEmailVerification();

  Future<FirebaseIdentityUser?> reloadCurrentUser();

  Future<void> sendPasswordResetEmail({required String email});

  Future<void> signOut();
}

/// Initializes [gateway] at startup and enforces fail-closed behavior in
/// production when Firebase configuration is missing or invalid.
Future<bool> initializeFirebaseForStartup(
  FirebaseAuthGateway gateway, {
  bool requireConfigured = kReleaseMode,
}) async {
  try {
    await gateway.initialize();
    if (gateway.isInitialized) {
      return true;
    }
    return !requireConfigured && gateway.isInitialized;
  } catch (_) {
    return false;
  }
}

/// Live production implementation backed by `firebase_core` and `firebase_auth`.
class LiveFirebaseAuthGateway implements FirebaseAuthGateway {
  final FirebaseAppConfig config;
  bool _initialized = false;
  String? _initializationError;

  LiveFirebaseAuthGateway({FirebaseAppConfig? config})
      : config = config ?? FirebaseAppConfig.fromEnvironment();

  @override
  bool get isInitialized => _initialized;

  @override
  String? get initializationError => _initializationError;

  @override
  FirebaseIdentityUser? get currentUser {
    if (!_initialized) return null;
    final user = FirebaseAuth.instance.currentUser;
    return user == null ? null : _mapUser(user);
  }

  static FirebaseIdentityUser _mapUser(User user) {
    return FirebaseIdentityUser(
      uid: user.uid,
      email: user.email,
      emailVerified: user.emailVerified,
      displayName: user.displayName,
      phoneNumber: user.phoneNumber,
      photoUrl: user.photoURL,
    );
  }

  @override
  Future<void> initialize() async {
    if (_initialized) return;

    try {
      if (Firebase.apps.isNotEmpty) {
        _initialized = true;
        _initializationError = null;
        return;
      }

      if (config.isComplete) {
        await Firebase.initializeApp(options: config.toFirebaseOptions());
      } else {
        // Relies on native google-services.json (Android) / GoogleService-Info.plist (iOS).
        await Firebase.initializeApp();
      }
      _initialized = true;
      _initializationError = null;
    } catch (e) {
      _initialized = false;
      final missing = config.missingRequiredKeys;
      final detail = config.isComplete
          ? 'Firebase initialization failed: $e'
          : 'Firebase project configuration is missing. Supply native '
              'android/app/google-services.json / GoogleService-Info.plist '
              'or --dart-define keys (${missing.join(', ')}). Cause: $e';
      _initializationError = detail;
      throw FirebaseConfigException(detail, e);
    }
  }

  FirebaseAuth _requireAuth() {
    if (!_initialized) {
      throw FirebaseAuthGatewayException(
        code: 'firebase-not-configured',
        reason: FirebaseAuthFailureReason.notConfigured,
        message: _initializationError ??
            'Firebase Authentication is not configured for this build.',
      );
    }
    return FirebaseAuth.instance;
  }

  @override
  Future<FirebaseIdentityUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final auth = _requireAuth();
    try {
      final credential = await auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = credential.user ?? auth.currentUser;
      if (user == null) {
        throw const FirebaseAuthGatewayException(
          code: 'missing-user',
          reason: FirebaseAuthFailureReason.unknown,
          message: 'Sign-in did not return an authenticated Firebase user.',
        );
      }
      return _mapUser(user);
    } on FirebaseAuthException catch (e) {
      throw _mapException(e);
    }
  }

  @override
  Future<FirebaseIdentityUser> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    final auth = _requireAuth();
    try {
      final credential = await auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      var user = credential.user ?? auth.currentUser;
      if (user == null) {
        throw const FirebaseAuthGatewayException(
          code: 'missing-user',
          reason: FirebaseAuthFailureReason.unknown,
          message: 'Registration did not return a Firebase user.',
        );
      }
      final trimmedName = displayName?.trim();
      if (trimmedName != null && trimmedName.isNotEmpty) {
        await user.updateDisplayName(trimmedName);
        await user.reload();
        user = auth.currentUser ?? user;
      }
      return _mapUser(user);
    } on FirebaseAuthException catch (e) {
      throw _mapException(e);
    }
  }

  @override
  Future<String> getIdToken({bool forceRefresh = false}) async {
    final auth = _requireAuth();
    final user = auth.currentUser;
    if (user == null) {
      throw const FirebaseAuthGatewayException(
        code: 'no-current-user',
        reason: FirebaseAuthFailureReason.invalidCredentials,
        message: 'No signed-in Firebase user available for ID token retrieval.',
      );
    }
    try {
      final token = await user.getIdToken(forceRefresh);
      if (token == null || token.trim().isEmpty) {
        throw const FirebaseAuthGatewayException(
          code: 'empty-id-token',
          reason: FirebaseAuthFailureReason.unknown,
          message: 'Firebase failed to return a valid ID token.',
        );
      }
      return token;
    } on FirebaseAuthException catch (e) {
      throw _mapException(e);
    }
  }

  @override
  Future<void> sendEmailVerification() async {
    final auth = _requireAuth();
    final user = auth.currentUser;
    if (user == null) {
      throw const FirebaseAuthGatewayException(
        code: 'no-current-user',
        reason: FirebaseAuthFailureReason.invalidCredentials,
        message: 'Sign in first before requesting a verification email.',
      );
    }
    try {
      await user.sendEmailVerification();
    } on FirebaseAuthException catch (e) {
      throw _mapException(e);
    }
  }

  @override
  Future<FirebaseIdentityUser?> reloadCurrentUser() async {
    final auth = _requireAuth();
    final user = auth.currentUser;
    if (user == null) return null;
    try {
      await user.reload();
      final refreshed = auth.currentUser;
      return refreshed == null ? null : _mapUser(refreshed);
    } on FirebaseAuthException catch (e) {
      throw _mapException(e);
    }
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    final auth = _requireAuth();
    try {
      await auth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (e) {
      throw _mapException(e);
    }
  }

  @override
  Future<void> signOut() async {
    if (!_initialized) return;
    await FirebaseAuth.instance.signOut();
  }

  static FirebaseAuthGatewayException _mapException(FirebaseAuthException e) {
    final code = e.code.trim().toLowerCase();
    switch (code) {
      case 'invalid-credential':
      case 'wrong-password':
      case 'user-not-found':
      case 'invalid-login-credentials':
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.invalidCredentials,
          message: 'Invalid email or password.',
          cause: e,
        );
      case 'invalid-email':
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.invalidEmail,
          message: 'Please enter a valid email address.',
          cause: e,
        );
      case 'email-already-in-use':
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.emailAlreadyInUse,
          message: 'An account already exists with this email address.',
          cause: e,
        );
      case 'weak-password':
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.weakPassword,
          message: 'Password is too weak. Choose a stronger password.',
          cause: e,
        );
      case 'user-disabled':
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.userDisabled,
          message: 'This account has been disabled.',
          cause: e,
        );
      case 'too-many-requests':
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.tooManyRequests,
          message: 'Too many attempts. Please wait before trying again.',
          cause: e,
        );
      case 'network-request-failed':
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.networkError,
          message: 'Network error communicating with authentication service.',
          cause: e,
        );
      case 'requires-recent-login':
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.requiresRecentLogin,
          message: 'Please sign in again before continuing.',
          cause: e,
        );
      default:
        return FirebaseAuthGatewayException(
          code: code,
          reason: FirebaseAuthFailureReason.unknown,
          message: e.message ?? 'Authentication failed ($code).',
          cause: e,
        );
    }
  }
}
