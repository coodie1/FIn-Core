import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import '../../core/security/session_security_manager.dart';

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

class AuthSessionService extends ChangeNotifier {
  final String apiBaseUrl;
  UserProfile? _currentUser;
  String? _accessToken;
  String? _refreshToken;
  String? _sessionId;
  bool _isLoading = false;
  bool _isMockSession = false;
  SessionSecurityManager? _securityManager;

  AuthSessionService({
    this.apiBaseUrl = 'http://localhost:8080',
  });

  UserProfile? get currentUser => _currentUser;
  String? get accessToken => _accessToken;
  String? get refreshToken => _refreshToken;
  String? get sessionId => _sessionId;
  bool get isAuthenticated => _accessToken != null && _currentUser != null;
  bool get isMockSession => _isMockSession;
  bool get isLoading => _isLoading;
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
    _currentUser = UserProfile(
      id: id ?? 'mock-user-1',
      displayName: name,
      email: email,
      workspaces: {workspaceId: role},
    );
    _accessToken = 'mock-jwt-access-token';
    _refreshToken = 'mock-jwt-refresh-token';
    _securityManager?.notifyAuthenticated();
    notifyListeners();
  }

  /// Authenticate with backend API using Firebase ID token.
  /// Fails closed on network error, timeout, non-200 status, or malformed response.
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

    _isLoading = true;
    notifyListeners();

    final httpClient = client ?? http.Client();
    try {
      final res = await httpClient
          .post(
            Uri.parse('$apiBaseUrl/api/v1/auth/login'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'idToken': idToken,
              if (deviceId != null) 'deviceId': deviceId,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final dynamic data = jsonDecode(res.body);
        if (data is Map<String, dynamic>) {
          final accessToken = data['access_token'] as String?;
          final refreshToken = data['refresh_token'] as String?;
          final userJson = data['user'] as Map<String, dynamic>?;

          if (accessToken != null &&
              accessToken.isNotEmpty &&
              userJson != null) {
            _sessionId = const Uuid().v4();
            _isMockSession = false;
            _accessToken = accessToken;
            _refreshToken = refreshToken;
            _currentUser = UserProfile.fromJson(userJson);
            _isLoading = false;
            _securityManager?.notifyAuthenticated();
            notifyListeners();
            return true;
          }
        }
      }

      // Rejected credentials, non-200 HTTP status, or malformed response payload: fail closed
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (_) {
      // Network failure, socket error, timeout, or format exception: fail closed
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
    _currentUser = null;
    _accessToken = null;
    _refreshToken = null;
    _sessionId = null;
    _isMockSession = false;
    notifyListeners();
  }

  /// Centralized logout sequence. Notifies the backend to revoke the refresh token / session,
  /// then delegates to [SessionSecurityManager] to clear all local financial data and pending queues.
  Future<void> logout({
    bool allDevices = false,
    http.Client? client,
  }) {
    final tokenToRevoke = _accessToken;
    final refreshToRevoke = _refreshToken;
    final isMock = _isMockSession;

    Future<void> localTeardown;
    if (_securityManager != null) {
      localTeardown = _securityManager!.logout();
    } else {
      clearSessionMemory();
      localTeardown = Future.value();
    }

    if (!isMock && (refreshToRevoke != null || tokenToRevoke != null)) {
      final serverRevocation = _notifyServerLogout(
        refreshToken: refreshToRevoke,
        accessToken: tokenToRevoke,
        allDevices: allDevices,
        client: client,
      );
      return Future.wait([localTeardown, serverRevocation]);
    }

    return localTeardown;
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
      ).timeout(const Duration(seconds: 3));
    } catch (_) {
      // Fail-safe: continue with local teardown even if backend is offline
    } finally {
      if (client == null) {
        httpClient.close();
      }
    }
  }

  /// Refreshes the active session by rotating tokens with the backend.
  /// Returns true on successful rotation, or false on rejection/network failure.
  Future<bool> refreshSession({
    String? deviceId,
    http.Client? client,
  }) async {
    if (_refreshToken == null || _refreshToken!.isEmpty) {
      return false;
    }

    final httpClient = client ?? http.Client();
    try {
      final res = await httpClient.post(
        Uri.parse('$apiBaseUrl/api/v1/auth/refresh'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'refreshToken': _refreshToken,
          if (deviceId != null) 'deviceId': deviceId,
        }),
      ).timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final dynamic data = jsonDecode(res.body);
        if (data is Map<String, dynamic>) {
          final newAccess = data['access_token'] as String?;
          final newRefresh = data['refresh_token'] as String?;
          if (newAccess != null &&
              newAccess.isNotEmpty &&
              newRefresh != null &&
              newRefresh.isNotEmpty) {
            _accessToken = newAccess;
            _refreshToken = newRefresh;
            notifyListeners();
            return true;
          }
        }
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
}
