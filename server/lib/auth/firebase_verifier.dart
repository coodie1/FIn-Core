import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import '../config/env_config.dart';
import 'google_key_store.dart';

class FirebaseDecodedUser {
  final String uid;
  final String? email;
  final bool emailVerified;
  final String? displayName;
  final String? phone;
  final String? photoUrl;

  FirebaseDecodedUser({
    required this.uid,
    this.email,
    this.emailVerified = false,
    this.displayName,
    this.phone,
    this.photoUrl,
  });

  /// Returns a normalized email only when [emailVerified] is explicitly true.
  String? get verifiedEmail {
    if (!emailVerified) return null;
    final trimmed = email?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed.toLowerCase();
  }
}

class FirebaseVerifier {
  final EnvConfig config;
  final GoogleKeyStore keyStore;

  FirebaseVerifier(this.config, [GoogleKeyStore? keyStore])
      : keyStore = keyStore ?? HttpGoogleKeyStore();

  /// Verify Firebase ID token.
  /// Enforces cryptographic RS256 signature verification, issuer, audience,
  /// expiration, and standard Firebase claims.
  /// Mock tokens are strictly rejected unless enableMockAuth is explicitly enabled.
  Future<FirebaseDecodedUser> verifyIdToken(String idToken) async {
    final trimmedToken = idToken.trim();
    if (trimmedToken.isEmpty) {
      throw const FormatException('Empty Firebase ID token provided');
    }

    // 1. Mock mode (development/test only, strictly disabled in production)
    if (config.enableMockAuth &&
        (trimmedToken.startsWith('mock-') ||
            trimmedToken.startsWith('test-') ||
            trimmedToken.contains(':'))) {
      final parts = trimmedToken.split(':');
      final uid = parts.isNotEmpty && parts[0].isNotEmpty ? parts[0] : 'mock-uid-123';
      final hasExplicitEmailField = parts.length > 1;
      final explicitEmail = hasExplicitEmailField ? parts[1].trim() : null;
      final phone = parts.length > 3 && parts[3].trim().isNotEmpty
          ? parts[3].trim()
          : null;
      final String? email = hasExplicitEmailField
          ? (explicitEmail != null && explicitEmail.isNotEmpty ? explicitEmail : null)
          : (phone != null ? null : 'mockuser@udharbook.app');
      final name = parts.length > 2 && parts[2].isNotEmpty ? parts[2] : 'Test User';
      final bool mockVerified = email != null && !trimmedToken.startsWith('mock-unverified:');
      return FirebaseDecodedUser(
        uid: uid,
        email: mockVerified ? email : null,
        emailVerified: mockVerified,
        displayName: name,
        phone: phone,
      );
    }

    // If mock auth is disabled, any token attempting mock format must fail
    if (!config.enableMockAuth &&
        (trimmedToken.startsWith('mock-') || trimmedToken.startsWith('test-'))) {
      throw const FormatException('Mock authentication is disabled in current configuration');
    }

    final projectId = config.firebaseProjectId.trim();
    if (projectId.isEmpty) {
      throw const FormatException('Firebase project ID is not configured');
    }

    // 2. Validate JWT structure (3 dot-separated segments)
    final segments = trimmedToken.split('.');
    if (segments.length != 3) {
      throw const FormatException('Malformed JWT: expected 3 dot-separated segments');
    }

    // 3. Inspect header for key ID and algorithm (read-only; not for authentication)
    JWT unverified;
    try {
      unverified = JWT.decode(trimmedToken);
    } catch (_) {
      throw const FormatException('Failed to parse JWT token structure');
    }

    final header = unverified.header ?? {};
    final alg = header['alg'] as String?;
    if (alg != 'RS256') {
      throw FormatException('Unsupported JWT algorithm: $alg. Expected RS256.');
    }

    final kid = header['kid'] as String?;
    if (kid == null || kid.trim().isEmpty) {
      throw const FormatException('Missing kid (Key ID) header in Firebase ID token');
    }

    // 4. Retrieve public key for kid
    final publicKey = await keyStore.getKey(kid);
    if (publicKey == null) {
      throw FormatException('Unknown or unverified signing key ID: $kid');
    }

    // 5. Cryptographically verify signature and core claims
    JWT verified;
    try {
      verified = JWT.verify(
        trimmedToken,
        publicKey,
        checkExpiresIn: true,
        checkHeaderType: false,
        audience: Audience([projectId]),
        issuer: 'https://securetoken.google.com/$projectId',
      );
    } on JWTExpiredException {
      throw const FormatException('Firebase ID token has expired');
    } on JWTInvalidException {
      throw const FormatException('Firebase ID token signature verification failed');
    } catch (e) {
      throw FormatException('Firebase ID token verification failed: ${e.runtimeType}');
    }

    final rawPayload = verified.payload;
    if (rawPayload is! Map<String, dynamic>) {
      throw const FormatException('Malformed Firebase ID token payload');
    }
    final payload = rawPayload;

    // 6. Validate subject (Firebase UID) and enforce consistency with user_id if both exist
    String? optionalStringClaim(String key) {
      final raw = payload[key];
      if (raw == null) return null;
      if (raw is! String) {
        throw FormatException('Firebase ID token has invalid $key claim type');
      }
      final trimmed = raw.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final subClaim = optionalStringClaim('sub');
    final userIdClaim = optionalStringClaim('user_id');
    if (subClaim != null && userIdClaim != null && subClaim != userIdClaim) {
      throw const FormatException(
        'Firebase ID token has mismatched sub and user_id claims',
      );
    }
    final sub = subClaim ?? userIdClaim;
    if (sub == null || sub.isEmpty) {
      throw const FormatException('Firebase ID token missing valid sub (UID) claim');
    }

    // 7. Validate timestamps (iat and auth_time)
    final nowSeconds = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    const allowedSkewSeconds = 300; // 5 minutes clock skew allowance

    final iat = payload['iat'] as num?;
    if (iat == null) {
      throw const FormatException('Firebase ID token missing iat claim');
    }
    if (iat > nowSeconds + allowedSkewSeconds) {
      throw const FormatException('Firebase ID token issued in the future');
    }

    final authTime = payload['auth_time'] as num?;
    if (authTime != null && authTime > nowSeconds + allowedSkewSeconds) {
      throw const FormatException('Firebase ID token auth_time is in the future');
    }

    final trimmedEmail = optionalStringClaim('email');
    final hasVerifiedEmail =
        payload['email_verified'] == true && trimmedEmail != null;

    // 8. Return decoded user from verified payload (never expose unverified email)
    return FirebaseDecodedUser(
      uid: sub,
      email: hasVerifiedEmail ? trimmedEmail : null,
      emailVerified: hasVerifiedEmail,
      displayName: optionalStringClaim('name') ?? optionalStringClaim('display_name'),
      phone: optionalStringClaim('phone_number'),
      photoUrl: optionalStringClaim('picture'),
    );
  }
}
