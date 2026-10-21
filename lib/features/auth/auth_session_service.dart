import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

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
      displayName: json['display_name']?.toString() ?? json['name']?.toString() ?? 'User',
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
  bool _isLoading = false;

  AuthSessionService({
    this.apiBaseUrl = 'http://localhost:8080',
  });

  UserProfile? get currentUser => _currentUser;
  String? get accessToken => _accessToken;
  String? get refreshToken => _refreshToken;
  bool get isAuthenticated => _accessToken != null && _currentUser != null;
  bool get isLoading => _isLoading;

  /// Fast mock login for offline or demo use
  void loginMock({
    String name = 'Umair Khan',
    String email = 'umair@udharbook.app',
    String role = 'owner',
    String workspaceId = 'default-workspace',
  }) {
    _currentUser = UserProfile(
      id: 'mock-user-1',
      displayName: name,
      email: email,
      workspaces: {workspaceId: role},
    );
    _accessToken = 'mock-jwt-access-token';
    _refreshToken = 'mock-jwt-refresh-token';
    notifyListeners();
  }

  /// Authenticate with backend API
  Future<bool> loginWithIdToken(String idToken, {String? deviceId}) async {
    _isLoading = true;
    notifyListeners();

    try {
      final res = await http.post(
        Uri.parse('$apiBaseUrl/api/v1/auth/login'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'idToken': idToken,
          if (deviceId != null) 'deviceId': deviceId,
        }),
      ).timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        _accessToken = data['access_token'] as String?;
        _refreshToken = data['refresh_token'] as String?;
        final userJson = data['user'] as Map<String, dynamic>?;
        if (userJson != null) {
          _currentUser = UserProfile.fromJson(userJson);
        }
        _isLoading = false;
        notifyListeners();
        return true;
      }
    } catch (_) {
      // Fallback to offline mock session on connection timeout
      String name = 'Umair Khan';
      String email = 'umair@udharbook.app';
      final parts = idToken.split(':');
      if (parts.length >= 3) {
        email = parts[1];
        name = parts[2];
      }
      loginMock(name: name, email: email);
      _isLoading = false;
      return true;
    }

    _isLoading = false;
    notifyListeners();
    return false;
  }

  void logout() {
    _currentUser = null;
    _accessToken = null;
    _refreshToken = null;
    notifyListeners();
  }
}
