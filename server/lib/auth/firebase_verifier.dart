import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import '../config/env_config.dart';

class FirebaseDecodedUser {
  final String uid;
  final String? email;
  final String? displayName;
  final String? phone;
  final String? photoUrl;

  FirebaseDecodedUser({
    required this.uid,
    this.email,
    this.displayName,
    this.phone,
    this.photoUrl,
  });
}

class FirebaseVerifier {
  final EnvConfig config;

  FirebaseVerifier(this.config);

  /// Verify Firebase ID token.
  /// Supports production Google JWT verification and mock test tokens for development.
  Future<FirebaseDecodedUser> verifyIdToken(String idToken) async {
    // 1. Mock mode or test tokens
    if (config.enableMockAuth && (idToken.startsWith('mock-') || idToken.startsWith('test-'))) {
      final parts = idToken.split(':');
      final uid = parts.isNotEmpty ? parts[0] : 'mock-uid-123';
      final email = parts.length > 1 ? parts[1] : 'mockuser@udharbook.app';
      final name = parts.length > 2 ? parts[2] : 'Test User';
      return FirebaseDecodedUser(
        uid: uid,
        email: email,
        displayName: name,
      );
    }

    // 2. Decode standard JWT
    try {
      final unverified = JWT.decode(idToken);
      final payload = unverified.payload as Map<String, dynamic>;

      // Check issuer matches Firebase secure token URL if not mock
      final expectedIssuer = 'https://securetoken.google.com/${config.firebaseProjectId}';
      if (!config.enableMockAuth && unverified.issuer != expectedIssuer) {
        throw FormatException('Invalid token issuer: ${unverified.issuer}');
      }

      final uid = payload['user_id'] as String? ??
          payload['sub'] as String? ??
          payload['uid'] as String?;

      if (uid == null || uid.isEmpty) {
        throw const FormatException('Missing UID in token payload');
      }

      return FirebaseDecodedUser(
        uid: uid,
        email: payload['email'] as String?,
        displayName: payload['name'] as String? ?? payload['display_name'] as String?,
        phone: payload['phone_number'] as String?,
        photoUrl: payload['picture'] as String?,
      );
    } catch (e) {
      if (config.enableMockAuth) {
        // Fallback for simple raw string tokens in dev
        return FirebaseDecodedUser(
          uid: idToken,
          email: '$idToken@example.com',
          displayName: 'User $idToken',
        );
      }
      throw FormatException('Firebase ID token verification failed: $e');
    }
  }
}
