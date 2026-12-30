import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import '../../core/config/api_config.dart';
import '../../core/security/encryption_service.dart';
import '../../core/security/session_security_manager.dart';
import 'auth_diagnostics.dart';
import 'firebase_auth_gateway.dart';
import 'secure_session_store.dart';

class UserProfile {
  final String id;
  final String displayName;
  final String email;
  final Map<String, String> workspaces; // workspaceId -> role

  UserProfile({
    required this.id,
    required this.displayName,
    required this.email,
    required this.workspaces,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final wsRaw = json['workspaces'] as Map<String, dynamic>? ?? {};
    final workspaces = wsRaw.map((k, v) => MapEntry(k, v.toString()));

    return UserProfile(
      id: json['id']?.toString() ?? '',
      displayName: json['display_name']?.toString() ??
          json['name']?.toString() ??
          'User',
      email: json['email']?.toString() ?? '',
      workspaces: workspaces,
    );
  }
}

enum AuthActionStatus {
  authenticated,
  emailVerificationRequired,
  passwordResetSent,
  failed,
}

enum AuthFailureReason {
  invalidCredentials,
  emailAlreadyInUse,
  weakPassword,
  invalidEmail,
  userDisabled,
  emailVerificationRequired,
  tooManyRequests,
  rateLimited,
  networkError,
  tokenRejected,
  firebaseNotConfigured,
  serverError,
  sessionLockdown,
  accountConflictLocked,
  requiresRecentLogin,
  unknown,
}

enum SessionRestoreStatus {
  restored,
  noSession,
  reauthRequired,
  offlineRecoverable,
  corruptedSession,
  identityMismatch,
  accountConflictLocked,
}

class SessionRestoreResult {
  final SessionRestoreStatus status;
  final String? message;
  final bool canRetry;

  const SessionRestoreResult({
    required this.status,
    this.message,
    this.canRetry = false,
  });

  bool get isRestored => status == SessionRestoreStatus.restored;
}

class AuthActionResult {
  final AuthActionStatus status;
  final AuthFailureReason? failureReason;
  final String? message;
  final String? email;

  const AuthActionResult({
    required this.status,
    this.failureReason,
    this.message,
    this.email,
  });

  bool get isSuccess => status == AuthActionStatus.authenticated;

  const AuthActionResult.authenticated({String? email, String? message})
      : this(
          status: AuthActionStatus.authenticated,
          email: email,
          message: message,
        );

  const AuthActionResult.verificationRequired({
    required String email,
    String? message,
  }) : this(
          status: AuthActionStatus.emailVerificationRequired,
          failureReason: AuthFailureReason.emailVerificationRequired,
          email: email,
          message: message ??
              'Please verify your email address before signing in.',
        );

  const AuthActionResult.passwordResetSent({
    required String email,
    String? message,
  }) : this(
          status: AuthActionStatus.passwordResetSent,
          email: email,
          message: message ??
              'If an account exists for $email, a password reset link has been sent.',
        );

  const AuthActionResult.failed({
    required AuthFailureReason reason,
    required String message,
    String? email,
  }) : this(
          status: AuthActionStatus.failed,
          failureReason: reason,
          message: message,
          email: email,
        );
}

class AuthSessionService extends ChangeNotifier {
  final String apiBaseUrl;
  final FirebaseAuthGateway _firebaseGateway;
  final SecureSessionStore? _sessionStore;
  UserProfile? _currentUser;
  String? _accessToken;
  String? _refreshToken;
  String? _sessionId;
  String? _deviceId;
  String? _firebaseUid;
  bool _isLoading = false;
  bool _isMockSession = false;
  String? _pendingVerificationEmail;
  AuthActionResult? _lastAuthResult;
  AuthDiagnosticEvent? _lastAuthDiagnostic;
  String? _connectingMessage;
  SessionRestoreResult? _lastRestoreResult;
  SessionSecurityManager? _securityManager;
  int _sessionGeneration = 0;
  Future<bool>? _refreshInFlight;

  final AuthDiagnosticsClassifier diagnostics;
  final Duration requestTimeout;
  final Duration logoutTimeout;
  final Duration coldStartRetryDelay;
  final int maxLoginAttempts;

  AuthSessionService({
    String? apiBaseUrl,
    FirebaseAuthGateway? firebaseGateway,
    SecureSessionStore? sessionStore,
    AuthDiagnosticsClassifier? diagnostics,
    this.requestTimeout = const Duration(seconds: 45),
    this.logoutTimeout = const Duration(seconds: 15),
    this.coldStartRetryDelay = const Duration(seconds: 2),
    this.maxLoginAttempts = 2,
  })  : apiBaseUrl = ApiConfig.resolve(overrideUrl: apiBaseUrl),
        _firebaseGateway = firebaseGateway ?? LiveFirebaseAuthGateway(),
        _sessionStore = sessionStore,
        diagnostics = diagnostics ?? AuthDiagnosticsClassifier(),
        assert(maxLoginAttempts >= 1);

  UserProfile? get currentUser => _currentUser;
  String? get accessToken => _accessToken;
  String? get refreshToken => _refreshToken;
  String? get sessionId => _sessionId;
  String? get deviceId => _deviceId;
  String? get firebaseUid => _firebaseUid;
  bool get isAuthenticated => _accessToken != null && _currentUser != null;
  bool get isMockSession => _isMockSession;
  bool get isLoading => _isLoading;
  bool get isFirebaseConfigured => _firebaseGateway.isInitialized;
  bool get isAwaitingEmailVerification => _pendingVerificationEmail != null;
  String? get pendingVerificationEmail => _pendingVerificationEmail;
  AuthActionResult? get lastAuthResult => _lastAuthResult;
  AuthDiagnosticEvent? get lastAuthDiagnostic => _lastAuthDiagnostic;
  String? get connectingMessage => _connectingMessage;
  SessionRestoreResult? get lastRestoreResult => _lastRestoreResult;
  FirebaseAuthGateway get firebaseGateway => _firebaseGateway;
  SecureSessionStore? get sessionStore => _sessionStore;
  SessionSecurityManager? get securityManager => _securityManager;

  /// Attaches the centralized session security manager.
  void attachSecurityManager(SessionSecurityManager manager) {
    _securityManager = manager;
  }

  /// Fast mock login for offline or demo use (strictly disabled in release builds)
  void loginMock({
    String? id,
    String name = 'Umair Khan',
    String email = 'umair@udharbook.app',
    String role = 'owner',
    String workspaceId = 'default-workspace',
  }) {
    if (kReleaseMode) {
      throw UnsupportedError(
        'Mock authentication is strictly disabled in release builds.',
      );
    }
    if (_securityManager != null && _securityManager!.isCleanupFailed) {
      throw const SessionSecurityException(
        'Cannot authenticate: previous session cleanup failed and local storage is contaminated.',
      );
    }
    _sessionId = const Uuid().v4();
    _isMockSession = true;
    _pendingVerificationEmail = null;
    _currentUser = UserProfile(
      id: id ?? 'mock-user-1',
      displayName: name,
      email: email,
      workspaces: {workspaceId: role},
    );
    _accessToken = 'mock-jwt-access-token';
    _refreshToken = 'mock-jwt-refresh-token';
    _lastAuthResult = AuthActionResult.authenticated(email: email);
    _securityManager?.notifyAuthenticated();
    notifyListeners();
  }

  Future<bool> _ensureFirebaseReady() async {
    if (_firebaseGateway.isInitialized) return true;
    try {
      await _firebaseGateway.initialize();
      return _firebaseGateway.isInitialized;
    } catch (_) {
      return false;
    }
  }

  static AuthFailureReason _mapGatewayReason(FirebaseAuthFailureReason reason) {
    switch (reason) {
      case FirebaseAuthFailureReason.invalidCredentials:
        return AuthFailureReason.invalidCredentials;
      case FirebaseAuthFailureReason.emailAlreadyInUse:
        return AuthFailureReason.emailAlreadyInUse;
      case FirebaseAuthFailureReason.weakPassword:
        return AuthFailureReason.weakPassword;
      case FirebaseAuthFailureReason.invalidEmail:
        return AuthFailureReason.invalidEmail;
      case FirebaseAuthFailureReason.userDisabled:
        return AuthFailureReason.userDisabled;
      case FirebaseAuthFailureReason.emailVerificationRequired:
        return AuthFailureReason.emailVerificationRequired;
      case FirebaseAuthFailureReason.tooManyRequests:
        return AuthFailureReason.tooManyRequests;
      case FirebaseAuthFailureReason.networkError:
        return AuthFailureReason.networkError;
      case FirebaseAuthFailureReason.requiresRecentLogin:
        return AuthFailureReason.requiresRecentLogin;
      case FirebaseAuthFailureReason.notConfigured:
        return AuthFailureReason.firebaseNotConfigured;
      case FirebaseAuthFailureReason.unknown:
        return AuthFailureReason.unknown;
    }
  }

  /// Registers a new account using Firebase Authentication, sends a verification
  /// email, and holds cloud login until email verification is completed.
  /// Passwords are never transmitted to the UdharBook backend.
  Future<AuthActionResult> registerWithEmailPassword({
    required String displayName,
    required String email,
    required String password,
    String? deviceId,
    http.Client? client,
  }) async {
    if (_securityManager != null && _securityManager!.isCleanupFailed) {
      const result = AuthActionResult.failed(
        reason: AuthFailureReason.sessionLockdown,
        message:
            'Cannot authenticate: previous session cleanup failed and local storage is contaminated.',
      );
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    final trimmedEmail = email.trim();
    final trimmedName = displayName.trim();
    if (trimmedName.isEmpty) {
      const result = AuthActionResult.failed(
        reason: AuthFailureReason.unknown,
        message: 'Please enter your full name.',
      );
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    _isLoading = true;
    notifyListeners();

    if (!await _ensureFirebaseReady()) {
      final result = AuthActionResult.failed(
        reason: AuthFailureReason.firebaseNotConfigured,
        message: _firebaseGateway.initializationError ??
            'Firebase Authentication is not configured for this build.',
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    try {
      final user = await _firebaseGateway.createUserWithEmailAndPassword(
        email: trimmedEmail,
        password: password,
        displayName: trimmedName,
      );

      String? verificationNote;
      if (!user.emailVerified) {
        try {
          await _firebaseGateway.sendEmailVerification();
          verificationNote =
              'Account created! A verification email was sent to ${user.email ?? trimmedEmail}. Verify your inbox to continue.';
        } on FirebaseAuthGatewayException catch (e) {
          verificationNote =
              'Account created, but sending the verification email failed (${e.message}). You can retry below.';
        }

        _pendingVerificationEmail = user.email ?? trimmedEmail;
        final result = AuthActionResult.verificationRequired(
          email: _pendingVerificationEmail!,
          message: verificationNote,
        );
        _isLoading = false;
        _lastAuthResult = result;
        notifyListeners();
        return result;
      }

      return await _exchangeCurrentFirebaseToken(
        forceRefresh: true,
        deviceId: deviceId,
        client: client,
      );
    } on FirebaseAuthGatewayException catch (e) {
      final result = AuthActionResult.failed(
        reason: _mapGatewayReason(e.reason),
        message: e.message,
        email: trimmedEmail,
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    } catch (e) {
      final result = AuthActionResult.failed(
        reason: AuthFailureReason.unknown,
        message: 'Registration failed: $e',
        email: trimmedEmail,
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }
  }

  /// Authenticates with Firebase Authentication using email and password, enforces
  /// verified email status, acquires a Firebase ID token, and exchanges it with
  /// the UdharBook backend without sending the password to the backend.
  Future<AuthActionResult> signInWithEmailPassword({
    required String email,
    required String password,
    String? deviceId,
    http.Client? client,
  }) async {
    if (_securityManager != null && _securityManager!.isCleanupFailed) {
      const result = AuthActionResult.failed(
        reason: AuthFailureReason.sessionLockdown,
        message:
            'Cannot authenticate: previous session cleanup failed and local storage is contaminated.',
      );
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    final trimmedEmail = email.trim();
    _isLoading = true;
    notifyListeners();

    if (!await _ensureFirebaseReady()) {
      final result = AuthActionResult.failed(
        reason: AuthFailureReason.firebaseNotConfigured,
        message: _firebaseGateway.initializationError ??
            'Firebase Authentication is not configured for this build.',
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    try {
      final signedIn = await _firebaseGateway.signInWithEmailAndPassword(
        email: trimmedEmail,
        password: password,
      );
      final user = await _firebaseGateway.reloadCurrentUser() ?? signedIn;

      if (!user.emailVerified) {
        _pendingVerificationEmail = user.email ?? trimmedEmail;
        final result = AuthActionResult.verificationRequired(
          email: _pendingVerificationEmail!,
          message:
              'Your email (${_pendingVerificationEmail!}) is not verified yet. Please verify your email or request a new link.',
        );
        _isLoading = false;
        _lastAuthResult = result;
        notifyListeners();
        return result;
      }

      return await _exchangeCurrentFirebaseToken(
        forceRefresh: true,
        deviceId: deviceId,
        client: client,
      );
    } on FirebaseAuthGatewayException catch (e) {
      final result = AuthActionResult.failed(
        reason: _mapGatewayReason(e.reason),
        message: e.message,
        email: trimmedEmail,
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    } catch (e) {
      final result = AuthActionResult.failed(
        reason: AuthFailureReason.unknown,
        message: 'Sign-in failed: $e',
        email: trimmedEmail,
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }
  }

  /// Reloads the active Firebase user and completes backend token exchange once
  /// email verification succeeds.
  Future<AuthActionResult> completeVerifiedEmailSignIn({
    String? deviceId,
    http.Client? client,
  }) async {
    _isLoading = true;
    notifyListeners();

    if (!await _ensureFirebaseReady()) {
      final result = AuthActionResult.failed(
        reason: AuthFailureReason.firebaseNotConfigured,
        message: _firebaseGateway.initializationError ??
            'Firebase Authentication is not configured for this build.',
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    try {
      final user = await _firebaseGateway.reloadCurrentUser();
      if (user == null) {
        _pendingVerificationEmail = null;
        const result = AuthActionResult.failed(
          reason: AuthFailureReason.invalidCredentials,
          message: 'Please sign in again before verifying your email.',
        );
        _isLoading = false;
        _lastAuthResult = result;
        notifyListeners();
        return result;
      }

      if (!user.emailVerified) {
        _pendingVerificationEmail = user.email ?? _pendingVerificationEmail;
        final result = AuthActionResult.verificationRequired(
          email: _pendingVerificationEmail ?? '',
          message:
              'Email is still unverified. Click the link in your inbox, then tap Continue.',
        );
        _isLoading = false;
        _lastAuthResult = result;
        notifyListeners();
        return result;
      }

      return await _exchangeCurrentFirebaseToken(
        forceRefresh: true,
        deviceId: deviceId,
        client: client,
      );
    } on FirebaseAuthGatewayException catch (e) {
      final result = AuthActionResult.failed(
        reason: _mapGatewayReason(e.reason),
        message: e.message,
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }
  }

  /// Re-sends a Firebase email verification message for the currently signed-in
  /// unverified user.
  Future<AuthActionResult> resendVerificationEmail() async {
    _isLoading = true;
    notifyListeners();

    if (!await _ensureFirebaseReady()) {
      final result = AuthActionResult.failed(
        reason: AuthFailureReason.firebaseNotConfigured,
        message: _firebaseGateway.initializationError ??
            'Firebase Authentication is not configured for this build.',
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    try {
      await _firebaseGateway.sendEmailVerification();
      final email =
          _firebaseGateway.currentUser?.email ?? _pendingVerificationEmail ?? '';
      final result = AuthActionResult.verificationRequired(
        email: email,
        message: 'Verification email resent to $email.',
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    } on FirebaseAuthGatewayException catch (e) {
      final result = AuthActionResult.failed(
        reason: _mapGatewayReason(e.reason),
        message: e.message,
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }
  }

  /// Sends a Firebase password reset email.
  Future<AuthActionResult> sendPasswordResetEmail({
    required String email,
  }) async {
    final trimmedEmail = email.trim();
    if (trimmedEmail.isEmpty || !trimmedEmail.contains('@')) {
      const result = AuthActionResult.failed(
        reason: AuthFailureReason.invalidEmail,
        message: 'Please enter a valid email address.',
      );
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    _isLoading = true;
    notifyListeners();

    if (!await _ensureFirebaseReady()) {
      final result = AuthActionResult.failed(
        reason: AuthFailureReason.firebaseNotConfigured,
        message: _firebaseGateway.initializationError ??
            'Firebase Authentication is not configured for this build.',
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }

    try {
      await _firebaseGateway.sendPasswordResetEmail(email: trimmedEmail);
      final result = AuthActionResult.passwordResetSent(email: trimmedEmail);
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    } on FirebaseAuthGatewayException catch (e) {
      final result = AuthActionResult.failed(
        reason: _mapGatewayReason(e.reason),
        message: e.message,
        email: trimmedEmail,
      );
      _isLoading = false;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }
  }

  /// Clears a pending unverified Firebase step so the user can return to sign-in.
  Future<void> cancelPendingVerification() async {
    _pendingVerificationEmail = null;
    await _signOutFirebaseSafely();
    notifyListeners();
  }

  Future<AuthActionResult> _exchangeCurrentFirebaseToken({
    required bool forceRefresh,
    String? deviceId,
    http.Client? client,
  }) async {
    final tokenSw = Stopwatch()..start();
    final String idToken;
    try {
      idToken = await _firebaseGateway.getIdToken(forceRefresh: forceRefresh);
    } on FirebaseAuthGatewayException {
      rethrow;
    } catch (e) {
      tokenSw.stop();
      final diag = diagnostics.recordFirebaseTokenFailure(
        e,
        elapsedMs: tokenSw.elapsedMilliseconds,
      );
      _lastAuthDiagnostic = diag;
      final result = AuthActionResult.failed(
        reason: AuthFailureReason.tokenRejected,
        message: diag.toUserMessage(),
      );
      _isLoading = false;
      _connectingMessage = null;
      _lastAuthResult = result;
      notifyListeners();
      return result;
    }
    final success = await loginWithIdToken(
      idToken,
      deviceId: deviceId,
      client: client,
    );
    if (success) {
      _pendingVerificationEmail = null;
      return _lastAuthResult ??
          AuthActionResult.authenticated(email: _currentUser?.email);
    }
    return _lastAuthResult ??
        const AuthActionResult.failed(
          reason: AuthFailureReason.serverError,
          message: 'Backend authentication failed.',
        );
  }

  Future<String?> _readOrCreateDeviceIdSafely() async {
    if (_sessionStore == null) return null;
    try {
      return await _sessionStore.getOrCreateDeviceId();
    } catch (_) {
      return null;
    }
  }

  /// Restores and validates a persisted UdharBook session on cold start without
  /// destroying local encrypted Hive boxes or sync queues on network failure,
  /// missing session, expired refresh token, or account mismatch.
  Future<SessionRestoreResult> restoreSession({http.Client? client}) async {
    if (_securityManager != null && _securityManager!.isCleanupFailed) {
      const res = SessionRestoreResult(
        status: SessionRestoreStatus.reauthRequired,
        message: 'Previous session cleanup failed; local storage is locked.',
      );
      _lastRestoreResult = res;
      notifyListeners();
      return res;
    }

    if (_sessionStore == null) {
      const res = SessionRestoreResult(status: SessionRestoreStatus.noSession);
      _lastRestoreResult = res;
      return res;
    }

    final readResult = await _sessionStore.readSession();
    if (readResult.isCorrupted) {
      const res = SessionRestoreResult(
        status: SessionRestoreStatus.corruptedSession,
        message: 'Saved credentials were corrupted and cleared. Please sign in again.',
      );
      _lastRestoreResult = res;
      notifyListeners();
      return res;
    }

    final persisted = readResult.session;
    if (persisted == null) {
      // Even if Firebase SDK has a cached user, never synthesize a backend session
      // when UdharBook backend session credentials are absent (e.g. after ordinary logout).
      final hasFbUser = _firebaseGateway.isInitialized &&
          _firebaseGateway.currentUser != null;
      final res = hasFbUser
          ? const SessionRestoreResult(
              status: SessionRestoreStatus.reauthRequired,
              message: 'Please sign in again to unlock your cloud session.',
            )
          : const SessionRestoreResult(status: SessionRestoreStatus.noSession);
      _lastRestoreResult = res;
      notifyListeners();
      return res;
    }

    // Ensure Firebase is initialized before checking Firebase cached user identity.
    if (!_firebaseGateway.isInitialized) {
      await _ensureFirebaseReady();
    }
    final fbUser = _firebaseGateway.currentUser;
    if (fbUser == null) {
      try {
        await _sessionStore.clearSession();
      } catch (_) {}
      const res = SessionRestoreResult(
        status: SessionRestoreStatus.reauthRequired,
        message: 'Firebase authentication is no longer active. Please sign in again.',
      );
      _lastRestoreResult = res;
      notifyListeners();
      return res;
    }

    if (fbUser.uid != persisted.firebaseUid) {
      try {
        await _sessionStore.clearSession();
      } catch (_) {}
      const res = SessionRestoreResult(
        status: SessionRestoreStatus.identityMismatch,
        message: 'Signed-in Firebase user does not match saved backend session.',
      );
      _lastRestoreResult = res;
      notifyListeners();
      return res;
    }

    if (persisted.email.isNotEmpty && !fbUser.emailVerified) {
      try {
        await _sessionStore.clearSession();
      } catch (_) {}
      const res = SessionRestoreResult(
        status: SessionRestoreStatus.reauthRequired,
        message: 'Email verification is required before restoring this session.',
      );
      _lastRestoreResult = res;
      notifyListeners();
      return res;
    }

    final httpClient = client ?? http.Client();
    try {
      var activeSession = persisted;
      var meOutcome =
          await _validateWithMeEndpoint(activeSession.accessToken, httpClient);

      if (meOutcome.outcome == _MeOutcomeType.unauthorized) {
        // Access token expired or rejected -> attempt rotation with persisted refresh token.
        final refreshOutcome = await _rotateSessionTokens(
          refreshToken: activeSession.refreshToken,
          deviceId: activeSession.deviceId,
          httpClient: httpClient,
        );

        if (refreshOutcome.outcome == _RefreshOutcomeType.rejected) {
          try {
            await _sessionStore.clearSession();
          } catch (_) {}
          const res = SessionRestoreResult(
            status: SessionRestoreStatus.reauthRequired,
            message: 'Your session expired or was revoked. Please sign in again.',
          );
          _lastRestoreResult = res;
          notifyListeners();
          return res;
        }

        if (refreshOutcome.outcome == _RefreshOutcomeType.transientFailure) {
          const res = SessionRestoreResult(
            status: SessionRestoreStatus.offlineRecoverable,
            message: 'Unable to reach UdharBook server. Local financial records are preserved.',
            canRetry: true,
          );
          _lastRestoreResult = res;
          notifyListeners();
          return res;
        }

        // Persist rotated tokens IMMEDIATELY so next offline retry cannot replay the spent token.
        activeSession = activeSession.copyWith(
          accessToken: refreshOutcome.accessToken,
          refreshToken: refreshOutcome.refreshToken,
          savedAt: DateTime.now().toUtc(),
        );
        try {
          await _sessionStore.writeSession(activeSession);
        } catch (_) {
          // Server already consumed the old refresh token; clear it so a
          // subsequent restart cannot replay the spent credential.
          try {
            await _sessionStore.clearSession();
          } catch (_) {}
          _securityManager?.markSessionRevoked();
          const res = SessionRestoreResult(
            status: SessionRestoreStatus.reauthRequired,
            message:
                'Could not save renewed session securely. Please sign in again. Your local data is preserved.',
          );
          _lastRestoreResult = res;
          notifyListeners();
          return res;
        }

        meOutcome = await _validateWithMeEndpoint(
          activeSession.accessToken,
          httpClient,
        );
      }

      if (meOutcome.outcome == _MeOutcomeType.transientFailure) {
        const res = SessionRestoreResult(
          status: SessionRestoreStatus.offlineRecoverable,
          message: 'Offline or server unavailable. Local financial records are preserved.',
          canRetry: true,
        );
        _lastRestoreResult = res;
        notifyListeners();
        return res;
      }

      if (meOutcome.outcome == _MeOutcomeType.unauthorized ||
          meOutcome.userId == null ||
          meOutcome.userId!.isEmpty) {
        try {
          await _sessionStore.clearSession();
        } catch (_) {}
        const res = SessionRestoreResult(
          status: SessionRestoreStatus.reauthRequired,
          message: 'Saved session could not be verified. Please sign in again.',
        );
        _lastRestoreResult = res;
        notifyListeners();
        return res;
      }

      if (meOutcome.userId != activeSession.backendUserId) {
        try {
          await _sessionStore.clearSession();
        } catch (_) {}
        const res = SessionRestoreResult(
          status: SessionRestoreStatus.identityMismatch,
          message: 'Backend user identity mismatch during session restoration.',
        );
        _lastRestoreResult = res;
        notifyListeners();
        return res;
      }

      final updatedEmail = meOutcome.email ?? activeSession.email;
      final updatedWorkspaces = meOutcome.workspaces ?? activeSession.workspaces;

      if (_securityManager != null) {
        try {
          await _securityManager!.verifyAccountSessionAccess(
            backendUserId: activeSession.backendUserId,
            firebaseUid: activeSession.firebaseUid,
          );
        } on AccountSwitchLockedException catch (e) {
          final res = SessionRestoreResult(
            status: SessionRestoreStatus.accountConflictLocked,
            message: e.message,
          );
          _lastRestoreResult = res;
          notifyListeners();
          return res;
        }
      }

      activeSession = activeSession.copyWith(
        email: updatedEmail,
        workspaces: updatedWorkspaces,
        savedAt: DateTime.now().toUtc(),
      );
      await _sessionStore.writeSession(activeSession);

      if (_securityManager != null) {
        await _securityManager!.commitAccountSession(
          backendUserId: activeSession.backendUserId,
          firebaseUid: activeSession.firebaseUid,
          displayName: activeSession.displayName,
          email: updatedEmail,
        );
      }

      _sessionGeneration++;
      _sessionId = activeSession.sessionId;
      _deviceId = activeSession.deviceId;
      _firebaseUid = activeSession.firebaseUid;
      _accessToken = activeSession.accessToken;
      _refreshToken = activeSession.refreshToken;
      _isMockSession = false;
      _pendingVerificationEmail = null;
      _currentUser = UserProfile(
        id: activeSession.backendUserId,
        displayName: activeSession.displayName,
        email: activeSession.email,
        workspaces: activeSession.workspaces,
      );
      const res = SessionRestoreResult(status: SessionRestoreStatus.restored);
      _lastRestoreResult = res;
      _securityManager?.notifyAuthenticated();
      notifyListeners();
      return res;
    } on SecureStorageException catch (e) {
      final res = SessionRestoreResult(
        status: SessionRestoreStatus.corruptedSession,
        message: 'Secure credential storage error: ${e.message}',
      );
      _lastRestoreResult = res;
      notifyListeners();
      return res;
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  Future<_MeValidationOutcome> _validateWithMeEndpoint(
    String accessToken,
    http.Client httpClient,
  ) async {
    const endpointPath = '/api/v1/auth/me';
    final sw = Stopwatch()..start();
    try {
      final res = await httpClient.get(
        Uri.parse('$apiBaseUrl$endpointPath'),
        headers: {
          'accept': 'application/json',
          'authorization': 'Bearer $accessToken',
        },
      ).timeout(requestTimeout);
      sw.stop();

      if (res.statusCode == 200) {
        final dynamic decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final id = decoded['id']?.toString().trim() ?? '';
          if (id.isNotEmpty) {
            final wsRaw = decoded['workspaces'] as Map<String, dynamic>? ?? {};
            final workspaces = wsRaw.map((k, v) => MapEntry(k, v.toString()));
            return _MeValidationOutcome(
              outcome: _MeOutcomeType.valid,
              userId: id,
              email: decoded['email']?.toString() ?? '',
              workspaces: Map.unmodifiable(workspaces),
            );
          }
        }
        diagnostics.recordHttpFailure(
          category: AuthFailureCategory.malformedResponse,
          endpointPath: endpointPath,
          httpStatus: res.statusCode,
          elapsedMs: sw.elapsedMilliseconds,
          attempt: 1,
          responseHeaders: res.headers,
        );
        return const _MeValidationOutcome(outcome: _MeOutcomeType.transientFailure);
      }

      if (res.statusCode == 401 || res.statusCode == 403) {
        diagnostics.recordHttpFailure(
          category: AuthFailureCategory.backendAuthRejected,
          endpointPath: endpointPath,
          httpStatus: res.statusCode,
          elapsedMs: sw.elapsedMilliseconds,
          attempt: 1,
          responseHeaders: res.headers,
        );
        return const _MeValidationOutcome(outcome: _MeOutcomeType.unauthorized);
      }

      diagnostics.recordHttpFailure(
        category: res.statusCode == 429
            ? AuthFailureCategory.rateLimited
            : AuthFailureCategory.backendServerError,
        endpointPath: endpointPath,
        httpStatus: res.statusCode,
        elapsedMs: sw.elapsedMilliseconds,
        attempt: 1,
        responseHeaders: res.headers,
      );
      return const _MeValidationOutcome(outcome: _MeOutcomeType.transientFailure);
    } catch (e) {
      sw.stop();
      diagnostics.recordException(
        e,
        endpointPath: endpointPath,
        elapsedMs: sw.elapsedMilliseconds,
        attempt: 1,
      );
      return const _MeValidationOutcome(outcome: _MeOutcomeType.transientFailure);
    }
  }

  Future<_RefreshAttemptOutcome> _rotateSessionTokens({
    required String refreshToken,
    String? deviceId,
    required http.Client httpClient,
  }) async {
    const endpointPath = '/api/v1/auth/refresh';
    final sw = Stopwatch()..start();
    try {
      final res = await httpClient.post(
        Uri.parse('$apiBaseUrl$endpointPath'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'refreshToken': refreshToken,
          if (deviceId != null) 'deviceId': deviceId,
        }),
      ).timeout(requestTimeout);
      sw.stop();

      if (res.statusCode == 200) {
        final dynamic data = jsonDecode(res.body);
        if (data is Map<String, dynamic>) {
          final newAccess = data['access_token'] as String?;
          final newRefresh = data['refresh_token'] as String?;
          if (newAccess != null &&
              newAccess.isNotEmpty &&
              newRefresh != null &&
              newRefresh.isNotEmpty) {
            return _RefreshAttemptOutcome(
              outcome: _RefreshOutcomeType.rotated,
              accessToken: newAccess,
              refreshToken: newRefresh,
            );
          }
        }
        diagnostics.recordHttpFailure(
          category: AuthFailureCategory.malformedResponse,
          endpointPath: endpointPath,
          httpStatus: res.statusCode,
          elapsedMs: sw.elapsedMilliseconds,
          attempt: 1,
          responseHeaders: res.headers,
        );
        return const _RefreshAttemptOutcome(
          outcome: _RefreshOutcomeType.transientFailure,
        );
      }

      if (res.statusCode == 401 || res.statusCode == 403) {
        diagnostics.recordHttpFailure(
          category: AuthFailureCategory.backendAuthRejected,
          endpointPath: endpointPath,
          httpStatus: res.statusCode,
          elapsedMs: sw.elapsedMilliseconds,
          attempt: 1,
          responseHeaders: res.headers,
        );
        return const _RefreshAttemptOutcome(
          outcome: _RefreshOutcomeType.rejected,
        );
      }

      diagnostics.recordHttpFailure(
        category: res.statusCode == 429
            ? AuthFailureCategory.rateLimited
            : AuthFailureCategory.backendServerError,
        endpointPath: endpointPath,
        httpStatus: res.statusCode,
        elapsedMs: sw.elapsedMilliseconds,
        attempt: 1,
        responseHeaders: res.headers,
      );
      return const _RefreshAttemptOutcome(
        outcome: _RefreshOutcomeType.transientFailure,
      );
    } catch (e) {
      sw.stop();
      diagnostics.recordException(
        e,
        endpointPath: endpointPath,
        elapsedMs: sw.elapsedMilliseconds,
        attempt: 1,
      );
      return const _RefreshAttemptOutcome(
        outcome: _RefreshOutcomeType.transientFailure,
      );
    }
  }

  /// Authenticate with backend API using a verified Firebase ID token.
  ///
  /// Implements sanitized diagnostics and bounded Render cold-start recovery:
  /// - Retries at most once (`maxLoginAttempts`, default 2) strictly on
  ///   transient wake-up failures (timeout, connection reset, connection
  ///   refused, HTTP 502/503/504).
  /// - Never retries TLS/handshake errors, auth rejections (401/403), rate
  ///   limits (429), malformed responses, or unexpected exceptions.
  /// - Never logs tokens, emails, passwords, authorization headers, or bodies.
  Future<bool> loginWithIdToken(
    String idToken, {
    String? deviceId,
    http.Client? client,
  }) async {
    if (_securityManager != null && _securityManager!.isCleanupFailed) {
      throw const SessionSecurityException(
        'Cannot authenticate: previous session cleanup failed and local storage is contaminated.',
      );
    }

    if (idToken.trim().isEmpty) {
      _lastAuthResult = const AuthActionResult.failed(
        reason: AuthFailureReason.tokenRejected,
        message: 'Missing Firebase ID token.',
      );
      _connectingMessage = null;
      _isLoading = false;
      notifyListeners();
      return false;
    }

    const endpointPath = '/api/v1/auth/login';
    _isLoading = true;
    _lastAuthDiagnostic = null;
    _connectingMessage = 'Connecting to UdharBook server...';
    notifyListeners();

    final effectiveDeviceId =
        deviceId ?? _deviceId ?? await _readOrCreateDeviceIdSafely();
    final httpClient = client ?? http.Client();
    final loginUri = Uri.parse('$apiBaseUrl$endpointPath');
    final requestBody = jsonEncode({
      'idToken': idToken,
      if (effectiveDeviceId != null) 'deviceId': effectiveDeviceId,
    });

    try {
      http.Response? res;
      AuthDiagnosticEvent? lastDiag;
      var retried = false;

      for (var attempt = 1; attempt <= maxLoginAttempts; attempt++) {
        if (attempt > 1) {
          retried = true;
          _connectingMessage = 'Server is waking up — retrying connection...';
          notifyListeners();
          if (coldStartRetryDelay > Duration.zero) {
            await Future<void>.delayed(coldStartRetryDelay);
          }
        }

        final sw = Stopwatch()..start();
        try {
          final attemptRes = await httpClient
              .post(
                loginUri,
                headers: const {'content-type': 'application/json'},
                body: requestBody,
              )
              .timeout(requestTimeout);
          sw.stop();

          final isColdStartHttp = attemptRes.statusCode == 502 ||
              attemptRes.statusCode == 503 ||
              attemptRes.statusCode == 504;
          if (isColdStartHttp && attempt < maxLoginAttempts) {
            lastDiag = diagnostics.recordHttpFailure(
              category: AuthFailureCategory.backendServerError,
              endpointPath: endpointPath,
              httpStatus: attemptRes.statusCode,
              elapsedMs: sw.elapsedMilliseconds,
              attempt: attempt,
              responseHeaders: attemptRes.headers,
              retryable: true,
            );
            continue;
          }

          res = attemptRes;
          break;
        } on SecureStorageException {
          rethrow;
        } catch (e) {
          sw.stop();
          final diag = diagnostics.recordException(
            e,
            endpointPath: endpointPath,
            elapsedMs: sw.elapsedMilliseconds,
            attempt: attempt,
          );
          lastDiag = diag;
          if (diag.retryable && attempt < maxLoginAttempts) {
            continue;
          }
          _lastAuthDiagnostic = diag;
          _lastAuthResult = AuthActionResult.failed(
            reason: diag.category == AuthFailureCategory.malformedResponse
                ? AuthFailureReason.serverError
                : AuthFailureReason.networkError,
            message: diag.toUserMessage(retried: retried),
          );
          _connectingMessage = null;
          _isLoading = false;
          notifyListeners();
          return false;
        }
      }

      if (res == null) {
        _lastAuthDiagnostic = lastDiag;
        _lastAuthResult = AuthActionResult.failed(
          reason: AuthFailureReason.networkError,
          message: lastDiag?.toUserMessage(retried: retried) ??
              'Unable to reach UdharBook server. Check your connection.',
        );
        _connectingMessage = null;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      if (res.statusCode == 200) {
        final dynamic data;
        try {
          data = jsonDecode(res.body);
        } on FormatException catch (e) {
          final diag = diagnostics.recordException(
            e,
            endpointPath: endpointPath,
            elapsedMs: 0,
            attempt: retried ? maxLoginAttempts : 1,
            responseHeaders: res.headers,
          );
          _lastAuthDiagnostic = diag;
          _lastAuthResult = AuthActionResult.failed(
            reason: AuthFailureReason.serverError,
            message: diag.toUserMessage(retried: retried),
          );
          _connectingMessage = null;
          _isLoading = false;
          notifyListeners();
          return false;
        }

        if (data is Map<String, dynamic>) {
          final accessToken = data['access_token'] as String?;
          final refreshToken = data['refresh_token'] as String?;
          final userJson = data['user'] as Map<String, dynamic>?;

          if (accessToken != null &&
              accessToken.isNotEmpty &&
              userJson != null) {
            final parsedUser = UserProfile.fromJson(userJson);
            if (parsedUser.id.trim().isEmpty) {
              _lastAuthResult = const AuthActionResult.failed(
                reason: AuthFailureReason.serverError,
                message: 'Backend user identity missing from login response.',
              );
              _connectingMessage = null;
              _isLoading = false;
              notifyListeners();
              return false;
            }

            final fbUid = _firebaseGateway.currentUser?.uid;
            final backendAuthProviderId =
                userJson['auth_provider_id']?.toString().trim();
            if (fbUid != null &&
                backendAuthProviderId != null &&
                backendAuthProviderId.isNotEmpty &&
                fbUid != backendAuthProviderId) {
              _lastAuthResult = const AuthActionResult.failed(
                reason: AuthFailureReason.tokenRejected,
                message: 'Backend identity mismatch with signed-in Firebase user.',
              );
              _connectingMessage = null;
              _isLoading = false;
              notifyListeners();
              return false;
            }

            final effectiveFirebaseUid = fbUid ??
                (backendAuthProviderId != null && backendAuthProviderId.isNotEmpty
                    ? backendAuthProviderId
                    : parsedUser.id);
            final newSessionId = const Uuid().v4();

            if (_sessionStore != null &&
                (refreshToken == null || refreshToken.trim().isEmpty)) {
              _lastAuthResult = const AuthActionResult.failed(
                reason: AuthFailureReason.serverError,
                message: 'Backend did not issue a refresh token for durable session.',
              );
              _connectingMessage = null;
              _isLoading = false;
              notifyListeners();
              return false;
            }

            if (_securityManager != null) {
              try {
                await _securityManager!.verifyAccountSessionAccess(
                  backendUserId: parsedUser.id,
                  firebaseUid: effectiveFirebaseUid,
                );
              } on AccountSwitchLockedException catch (e) {
                _lastAuthResult = AuthActionResult.failed(
                  reason: AuthFailureReason.accountConflictLocked,
                  message: e.message,
                  email: parsedUser.email,
                );
                _connectingMessage = null;
                _isLoading = false;
                notifyListeners();
                return false;
              }
            }

            if (_sessionStore != null && refreshToken != null) {
              await _sessionStore.writeSession(
                PersistedAuthSession(
                  accessToken: accessToken,
                  refreshToken: refreshToken,
                  sessionId: newSessionId,
                  deviceId: effectiveDeviceId ?? newSessionId,
                  backendUserId: parsedUser.id,
                  firebaseUid: effectiveFirebaseUid,
                  displayName: parsedUser.displayName,
                  email: parsedUser.email,
                  workspaces: Map.unmodifiable(parsedUser.workspaces),
                  savedAt: DateTime.now().toUtc(),
                ),
              );
            }

            if (_securityManager != null) {
              try {
                await _securityManager!.commitAccountSession(
                  backendUserId: parsedUser.id,
                  firebaseUid: effectiveFirebaseUid,
                  displayName: parsedUser.displayName,
                  email: parsedUser.email,
                );
              } on AccountSwitchLockedException catch (e) {
                if (_sessionStore != null) {
                  try {
                    await _sessionStore.clearSession();
                  } catch (_) {}
                }
                _lastAuthResult = AuthActionResult.failed(
                  reason: AuthFailureReason.accountConflictLocked,
                  message: e.message,
                  email: parsedUser.email,
                );
                _connectingMessage = null;
                _isLoading = false;
                notifyListeners();
                return false;
              } catch (_) {
                if (_sessionStore != null) {
                  try {
                    await _sessionStore.clearSession();
                  } catch (_) {}
                }
                rethrow;
              }
            }

            _sessionGeneration++;
            _sessionId = newSessionId;
            _deviceId = effectiveDeviceId;
            _firebaseUid = effectiveFirebaseUid;
            _isMockSession = false;
            _pendingVerificationEmail = null;
            _accessToken = accessToken;
            _refreshToken = refreshToken;
            _currentUser = parsedUser;
            _lastAuthResult = AuthActionResult.authenticated(
              email: _currentUser?.email,
            );
            _lastRestoreResult = const SessionRestoreResult(
              status: SessionRestoreStatus.restored,
            );
            _connectingMessage = null;
            _isLoading = false;
            _securityManager?.notifyAuthenticated();
            notifyListeners();
            return true;
          }
        }
        final diag = diagnostics.recordHttpFailure(
          category: AuthFailureCategory.malformedResponse,
          endpointPath: endpointPath,
          httpStatus: res.statusCode,
          elapsedMs: 0,
          attempt: retried ? maxLoginAttempts : 1,
          responseHeaders: res.headers,
        );
        _lastAuthDiagnostic = diag;
        _lastAuthResult = AuthActionResult.failed(
          reason: AuthFailureReason.serverError,
          message: diag.toUserMessage(retried: retried),
        );
      } else if (res.statusCode == 401 || res.statusCode == 403) {
        final diag = diagnostics.recordHttpFailure(
          category: AuthFailureCategory.backendAuthRejected,
          endpointPath: endpointPath,
          httpStatus: res.statusCode,
          elapsedMs: 0,
          attempt: retried ? maxLoginAttempts : 1,
          responseHeaders: res.headers,
        );
        _lastAuthDiagnostic = diag;
        _lastAuthResult = AuthActionResult.failed(
          reason: AuthFailureReason.tokenRejected,
          message: diag.toUserMessage(),
        );
      } else if (res.statusCode == 429) {
        final diag = diagnostics.recordHttpFailure(
          category: AuthFailureCategory.rateLimited,
          endpointPath: endpointPath,
          httpStatus: res.statusCode,
          elapsedMs: 0,
          attempt: retried ? maxLoginAttempts : 1,
          responseHeaders: res.headers,
        );
        _lastAuthDiagnostic = diag;
        _lastAuthResult = AuthActionResult.failed(
          reason: AuthFailureReason.rateLimited,
          message: diag.toUserMessage(),
        );
      } else {
        final diag = diagnostics.recordHttpFailure(
          category: AuthFailureCategory.backendServerError,
          endpointPath: endpointPath,
          httpStatus: res.statusCode,
          elapsedMs: 0,
          attempt: retried ? maxLoginAttempts : 1,
          responseHeaders: res.headers,
        );
        _lastAuthDiagnostic = diag;
        _lastAuthResult = AuthActionResult.failed(
          reason: AuthFailureReason.serverError,
          message: diag.toUserMessage(retried: retried),
        );
      }

      // Rejected credentials, non-200 HTTP status, or malformed response payload: fail closed
      _connectingMessage = null;
      _isLoading = false;
      notifyListeners();
      return false;
    } on SecureStorageException catch (e) {
      _lastAuthResult = AuthActionResult.failed(
        reason: AuthFailureReason.serverError,
        message: 'Failed to store session securely: ${e.message}',
      );
      _connectingMessage = null;
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e) {
      final diag = diagnostics.recordException(
        e,
        endpointPath: endpointPath,
        elapsedMs: 0,
        attempt: 1,
      );
      _lastAuthDiagnostic = diag;
      _lastAuthResult = AuthActionResult.failed(
        reason: AuthFailureReason.networkError,
        message: diag.toUserMessage(),
      );
      _connectingMessage = null;
      _isLoading = false;
      notifyListeners();
      return false;
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  /// Invalidates authenticated session memory. Called during secure teardown.
  void clearSessionMemory() {
    _sessionGeneration++;
    _currentUser = null;
    _accessToken = null;
    _refreshToken = null;
    _sessionId = null;
    _firebaseUid = null;
    _isMockSession = false;
    _pendingVerificationEmail = null;
    _connectingMessage = null;
    notifyListeners();
  }

  /// Centralized logout sequence with explicit [mode].
  ///
  /// - [LogoutMode.keepLocalData] (default): ordinary sign-out; notifies backend,
  ///   signs out Firebase, and deletes persisted session tokens while keeping
  ///   local encrypted data and queues locked to the owner on disk.
  /// - [LogoutMode.clearLocalData]: notifies backend, signs out Firebase, clears
  ///   persisted credentials, and wipes local encrypted Hive boxes & queues.
  Future<void> logout({
    bool allDevices = false,
    LogoutMode mode = LogoutMode.keepLocalData,
    http.Client? client,
  }) {
    final tokenToRevoke = _accessToken;
    final refreshToRevoke = _refreshToken;
    final isMock = _isMockSession;
    _pendingVerificationEmail = null;

    Future<void> localTeardown;
    if (_securityManager != null) {
      localTeardown = _securityManager!.logout(mode: mode);
    } else if (_sessionStore == null) {
      clearSessionMemory();
      localTeardown = Future.value();
    } else {
      localTeardown = _clearPersistedWithoutSecurityManager(mode);
    }

    final futures = <Future<void>>[
      localTeardown,
      if (!isMock) _signOutFirebaseSafely(),
      if (!isMock && (refreshToRevoke != null || tokenToRevoke != null))
        _notifyServerLogout(
          refreshToken: refreshToRevoke,
          accessToken: tokenToRevoke,
          allDevices: allDevices,
          client: client,
        ),
    ];

    return futures.length == 1 ? futures.first : Future.wait(futures);
  }

  Future<void> _clearPersistedWithoutSecurityManager(LogoutMode mode) async {
    await _sessionStore?.clearSession();
    if (mode == LogoutMode.clearLocalData) {
      await _sessionStore?.clearStorageOwner();
    }
    clearSessionMemory();
  }

  Future<void> _signOutFirebaseSafely() async {
    try {
      await _firebaseGateway.signOut();
    } catch (_) {
      // Fail-safe: local session wipe and server logout continue even if Firebase SDK isn't initialized.
    }
  }

  Future<void> _notifyServerLogout({
    String? refreshToken,
    String? accessToken,
    required bool allDevices,
    http.Client? client,
  }) async {
    final httpClient = client ?? http.Client();
    try {
      await httpClient.post(
        Uri.parse('$apiBaseUrl/api/v1/auth/logout'),
        headers: {
          'content-type': 'application/json',
          if (accessToken != null) 'authorization': 'Bearer $accessToken',
        },
        body: jsonEncode({
          if (refreshToken != null) 'refreshToken': refreshToken,
          'allDevices': allDevices,
        }),
      ).timeout(logoutTimeout);
    } catch (_) {
      // Fail-safe: continue with local teardown even if backend is offline
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  /// Refreshes the active session by rotating tokens with the backend.
  /// Coalesces concurrent calls into a single in-flight rotation request so
  /// parallel callers cannot trigger refresh-token replay detection, and
  /// discards stale responses if the session changed while awaiting network IO.
  /// Returns true on successful rotation, or false on rejection/network failure.
  Future<bool> refreshSession({
    String? deviceId,
    http.Client? client,
  }) {
    final inFlight = _refreshInFlight;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _performRefreshSession(deviceId: deviceId, client: client);
    _refreshInFlight = future;
    future.whenComplete(() {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    });
    return future;
  }

  Future<bool> _performRefreshSession({
    String? deviceId,
    http.Client? client,
  }) async {
    if (_refreshToken == null || _refreshToken!.isEmpty) {
      return false;
    }

    final expectedGeneration = _sessionGeneration;
    final expectedUserId = _currentUser?.id;
    final expectedSessionId = _sessionId;
    final expectedFirebaseUid = _firebaseUid;
    final expectedUser = _currentUser;

    final effectiveDeviceId =
        deviceId ?? _deviceId ?? await _sessionStore?.readDeviceId();
    final httpClient = client ?? http.Client();
    try {
      final outcome = await _rotateSessionTokens(
        refreshToken: _refreshToken!,
        deviceId: effectiveDeviceId,
        httpClient: httpClient,
      );

      // Discard stale rotation result if user logged out or switched accounts.
      if (_sessionGeneration != expectedGeneration ||
          _currentUser?.id != expectedUserId ||
          _sessionId != expectedSessionId) {
        return false;
      }

      if (outcome.outcome == _RefreshOutcomeType.rotated) {
        final nextAccess = outcome.accessToken!;
        final nextRefresh = outcome.refreshToken!;
        if (_sessionStore != null &&
            expectedUser != null &&
            expectedFirebaseUid != null &&
            expectedSessionId != null) {
          try {
            await _sessionStore.writeSession(
              PersistedAuthSession(
                accessToken: nextAccess,
                refreshToken: nextRefresh,
                sessionId: expectedSessionId,
                deviceId: effectiveDeviceId ?? expectedSessionId,
                backendUserId: expectedUser.id,
                firebaseUid: expectedFirebaseUid,
                displayName: expectedUser.displayName,
                email: expectedUser.email,
                workspaces: Map.unmodifiable(expectedUser.workspaces),
                savedAt: DateTime.now().toUtc(),
              ),
            );
          } catch (_) {
            // Server already rotated and consumed the old refresh token.
            // Never retain or replay the consumed token in memory; enter
            // reauthentication-required while preserving all Hive financial data.
            if (_sessionGeneration == expectedGeneration &&
                _currentUser?.id == expectedUserId &&
                _sessionId == expectedSessionId) {
              try {
                await _sessionStore.clearSession();
              } catch (_) {}
              _securityManager?.markSessionRevoked();
              _lastRestoreResult = const SessionRestoreResult(
                status: SessionRestoreStatus.reauthRequired,
                message:
                    'Could not save renewed session securely. Please sign in again. Your local data is preserved.',
              );
              clearSessionMemory();
            }
            return false;
          }
          // Re-check after async secure storage write.
          if (_sessionGeneration != expectedGeneration ||
              _currentUser?.id != expectedUserId ||
              _sessionId != expectedSessionId) {
            return false;
          }
        }
        _accessToken = nextAccess;
        _refreshToken = nextRefresh;
        notifyListeners();
        return true;
      }

      if (outcome.outcome == _RefreshOutcomeType.rejected) {
        try {
          await _sessionStore?.clearSession();
        } catch (_) {}
        if (_sessionGeneration != expectedGeneration ||
            _currentUser?.id != expectedUserId ||
            _sessionId != expectedSessionId) {
          return false;
        }
        _securityManager?.markSessionRevoked();
        _lastRestoreResult = const SessionRestoreResult(
          status: SessionRestoreStatus.reauthRequired,
          message: 'Your session expired or was revoked. Please sign in again.',
        );
        clearSessionMemory();
      }

      return false;
    } catch (_) {
      return false;
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  /// Executes an authenticated HTTP request using the current access token,
  /// transparently performing at most ONE single-flight refresh and retry when
  /// the server returns HTTP 401 and [allowRetry] is true.
  ///
  /// - Obtains the latest access token immediately before each attempt.
  /// - Never triggers refresh on HTTP 403, 429, 5xx, or transport failures.
  /// - Reuses a newer token directly if another request already completed
  ///   rotation while this request was in flight.
  /// - Never retries across a logout or account-switch boundary.
  /// - Never retries a second HTTP 401 (no refresh loops).
  Future<http.Response> sendAuthenticatedRequest(
    Future<http.Response> Function(String? accessToken) send, {
    bool allowRetry = true,
    http.Client? refreshClient,
  }) async {
    final expectedGeneration = _sessionGeneration;
    final expectedUserId = _currentUser?.id;
    final expectedSessionId = _sessionId;
    final tokenUsed = _accessToken;

    final firstResponse = await send(tokenUsed);
    if (firstResponse.statusCode != 401 ||
        !allowRetry ||
        tokenUsed == null ||
        tokenUsed.isEmpty) {
      return firstResponse;
    }

    // Abort retry if session changed (logout or account switch) while in flight.
    if (_sessionGeneration != expectedGeneration ||
        _currentUser?.id != expectedUserId ||
        _sessionId != expectedSessionId) {
      return firstResponse;
    }

    // If another concurrent request already rotated the token, retry directly
    // with the newer token without issuing an unnecessary second refresh.
    final currentAfterFirst = _accessToken;
    if (currentAfterFirst == null ||
        currentAfterFirst.isEmpty ||
        currentAfterFirst == tokenUsed) {
      final refreshed = await refreshSession(client: refreshClient);
      if (!refreshed) {
        return firstResponse;
      }
      if (_sessionGeneration != expectedGeneration ||
          _currentUser?.id != expectedUserId ||
          _sessionId != expectedSessionId) {
        return firstResponse;
      }
    }

    final retryToken = _accessToken;
    if (retryToken == null || retryToken.isEmpty || retryToken == tokenUsed) {
      return firstResponse;
    }

    return await send(retryToken);
  }
}

enum _MeOutcomeType { valid, unauthorized, transientFailure }

class _MeValidationOutcome {
  final _MeOutcomeType outcome;
  final String? userId;
  final String? email;
  final Map<String, String>? workspaces;

  const _MeValidationOutcome({
    required this.outcome,
    this.userId,
    this.email,
    this.workspaces,
  });
}

enum _RefreshOutcomeType { rotated, rejected, transientFailure }

class _RefreshAttemptOutcome {
  final _RefreshOutcomeType outcome;
  final String? accessToken;
  final String? refreshToken;

  const _RefreshAttemptOutcome({
    required this.outcome,
    this.accessToken,
    this.refreshToken,
  });
}
