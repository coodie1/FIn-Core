import 'dart:convert';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:server/auth/firebase_verifier.dart';
import 'package:server/auth/google_key_store.dart';
import 'package:server/config/env_config.dart';
import 'package:test/test.dart';

// Test RSA Key Pair A (Key ID: key-a-id)
const testKeyAPrivPem = '''-----BEGIN PRIVATE KEY-----
MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQC1ABH75y1vtsjX
VWPfVRAJKV3rWi9sFBZ7PAvImdwdENrnFkmc0V4hbmVXejzU++s2TZGv2njUaroK
hKC7WyvLsW1wQE9cOekxkL5UimN1kT+HAFnd/gPaU7Y1+V+dzd5XiBwidKQUl8iP
bsKa8/AxsWzb+xQW3TIvdq5kitj4MTw2YS3IndNbnjncJjMwu42Y4rjwshxVHXgs
pmI3pvhzHdS9Hm7QOhEy0fEgDM8hjQ9gwFpM6OCp26GTEo9RpJWVn6BMEdh5XjzG
uF63Eekd6zVubKHXvAPIqutPYZi1C6GWQtC0cNVw6kMNs2TGK5BIBhM4knMhQA5n
vDMWVVOtAgMBAAECggEAQ54CGewUIk7TmvYweEdL1VBZ4MlxO9wJRgJ5mHg6LbWV
QY0m9OmWU8DtJQ/qV9rA1SmHSn3AdAJm+/TuIu/9XXwsGSo9O4P65ORg5i5I16vq
YqGz8OWrRM3PHTzLBqXY8TRM5mZSwcquRz8mfkKxMa9JrqiOqbf6vpaEsdTZF2aT
GHrXFFyuu0nwQI2bR4EHH1BiOU5fdLVLuqiNI0oNfjlludcrUiamNM8eFQkH6EPo
JMKh+tHcvgXYi8UVIOgFZHu+tVn6DpoV2uG/wsP7G0hOXv81NEC9a1PqcFYlDKlc
5n0DR1hM1nFyXnZjJI3drwCvNDLaL30LK2uD3/xx1QKBgQD1LtOb+0wjdh895nyg
eNRBwDUxWeYuSf0HqrL+RrwmsREUNVe4BYgHMIZqAr+acaKSxpkNSfnlMYdCbcbP
QS0DfiCHuvnEj0j1LipXl1vZ8X5wuoymoDruwem4sIu3M5JeJ8xf6z5RtNl0S+4a
lrZnjSbeVngOZdOrl4al7AnZzwKBgQC8/Fg3Sm4wl5Rh6ckcYk44jRLwZSeUzHRj
VU9lnaGgxITE7hIXYhTGCeSxHZUtOpFNHQlbXPaetBoKdEaV/775IfjgsrbR8KCS
pq9wcbOCYKjv6kMgD0zzZf88rTzxpvcmjYzJuRFYctEW3TMtsVhMItr1jQ/cK428
CBHXHe6lwwKBgAIlvNi65LnSyQdDw4esRz+kLVMXVHrHTx4IErVDbVZxapLgvLnx
4nUdqa+4AnGZ2TCr6J9DLJsjSen9CCa8jWZgbmyB6Lod/yeWlexaeQV5pf/awmyb
Lqj0rdVeRnr+SqPkeVfFubABg34PRDCbbVGO3O5Jl5eYsLfqBdXiMVvlAoGBAJMM
fs+22Hpy14BAWr39OAQEsUHgU6YSWFWaYccdmk/v2acp32XWaXeW5x1xeUvSEJFC
EK/IbBUc6k5MH0hD0SMk7fRY2qwMYcT6cfQ6ZIUEFS9oxoZBoYyaRrm9ynf1hMW4
yl2D5R0/abYys8nP/nZvgJQkCL02Hni6hrctkS3lAoGAAzHNYe1o1HnmyTqIPkww
m3zsM/Drz1oSEBL1ClJHzV7TmWdp5qmb2yIpUZ2Ed7hcVZH0hgy3+11c0COfu94w
WBX6BVKZFFpIL1q3nBIBeZMWV6yZppSckjVYakXJFGqPVvG1cO8W4q7bRz90vQxU
Q7iNH+L0rCug56ZpFBk83rI=
-----END PRIVATE KEY-----''';

const testKeyACertPem = '''-----BEGIN CERTIFICATE-----
MIIC/zCCAeegAwIBAgIUcbinTMqpPTW3ltocDh1LBuuRqJcwDQYJKoZIhvcNAQEL
BQAwDzENMAsGA1UEAwwEa2V5QTAeFw0yNjEwMjEyMTA3MjNaFw0zNjEwMTgyMTA3
MjNaMA8xDTALBgNVBAMMBGtleUEwggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAwggEK
AoIBAQC1ABH75y1vtsjXVWPfVRAJKV3rWi9sFBZ7PAvImdwdENrnFkmc0V4hbmVX
ejzU++s2TZGv2njUaroKhKC7WyvLsW1wQE9cOekxkL5UimN1kT+HAFnd/gPaU7Y1
+V+dzd5XiBwidKQUl8iPbsKa8/AxsWzb+xQW3TIvdq5kitj4MTw2YS3IndNbnjnc
JjMwu42Y4rjwshxVHXgspmI3pvhzHdS9Hm7QOhEy0fEgDM8hjQ9gwFpM6OCp26GT
Eo9RpJWVn6BMEdh5XjzGuF63Eekd6zVubKHXvAPIqutPYZi1C6GWQtC0cNVw6kMN
s2TGK5BIBhM4knMhQA5nvDMWVVOtAgMBAAGjUzBRMB0GA1UdDgQWBBRJCIcKr23R
OCbtA6gOntSAkTZMLzAfBgNVHSMEGDAWgBRJCIcKr23ROCbtA6gOntSAkTZMLzAP
BgNVHRMBAf8EBTADAQH/MA0GCSqGSIb3DQEBCwUAA4IBAQBXXKrAUz//1BeqbaVc
fvVNuZAVcY1Zu7YvuGXQD7wEWeSH4MXzBjJG7Ru3U5e57DdMuF/z4yIpPh2Feex0
WtFjws5BAVMGr45/t4gYwohV+H0mu/WW8Y0biVvn/MB1n+vIzeK/rEKZ2iIkLKy0
eZsHm9/JmYwh/gwOHM43UBTJHrvYVupICUfDbzbNvQm9BAVNj29gd4jmd28fCP9g
wFLBdA73hznPIkUBYXaMJ27zyfJoK/iGZnZlmz1dfPpzwIos/cCKM6d7Yyxzx3f6
2pasq181KSqInVxgJHSVH95Z/m93GQPXvTc4QOL/qb2DZ0j9yoMTn0x3kYs+eO5y
PQZi
-----END CERTIFICATE-----''';

// Test RSA Key Pair B (Key ID: key-b-id)
const testKeyBPrivPem = '''-----BEGIN PRIVATE KEY-----
MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQDDxfJRmuoi8QPy
YeqcLeUHVbcsU64jyf87hdDi4E9yptdQ9jAtpE0u2tlZM/EvQnsPlSpdpcRqBvfb
6W1Ue+c/bnrjZG2lzfKx4d2dLYP3VfxRi4YVm5fHQI0YNuFV/+bktbmK9Qw5HazQ
tXF7p3GqQHQqWjqpGeZ6W1oU45uAp5FZqXdcqDgElU+p9QYbdToVqrtmv/il/v8I
ald5IvL5ENJ+meE3jGx2FK0BCcp7JulIl7s5wHMb6tSRoukYxHQzQSNB35gzSDi+
MixEw5f2QHxynWGGyZSpXktHnSnlZD7cCQNdo37PgeEFls6DFJGIrpwEbVjTqmmH
3EvOqBjFAgMBAAECggEAC5Yv0wYa5OIEVIhYiRFLTI2VZ311YT9fiH+RPxg9A4Fd
3XgQnmbqvYLs2bNyCxTBcUjoBr5cm1TZvw1378fchhvNEJ+9QJKpkj8WrWqH9K/F
XPMnxqgcicmngB8hY4RffzpFJrT9mfTIaVrPwlyE5OlnJqmL7r2ubx/weyuEZM8L
Z/MB7/GN6pKGz3f/OKoi62grRSvoX5/RWf0tbQkNa9LwktgPlftHtgmg6SvUTmGG
GLGLZhGkUapb4BweXGIsojTjCvYP0rh7hcB+PnbGoQ/ItelMgkY5XxToQWU6mUBV
MKg+8rSEo8UL7PwRCgDl68uytuDxjbX2+ISjooKTcQKBgQD6abNdk3cZPjBDK1PT
yy3LdDgQqiv57QcSxjLxc9GeR2h3Qor0w4Rp3IWqGp/qzGHXpJzaV3d9eCnnwPp3
T4LzU2u7Xt8UfFFb2+zE3HRLv9dNL0P64JaiNTGMYixW/j5+2gzvD9WXzOxXfGgn
JxPqjdBtf+JdA9YYR3N1Rpor9QKBgQDIJCgz5HNgqxMAUV2ujJR7ez6DxhZCxF+6
HGVoFfOHwO3xvzFUw7PyFCYfioIhZ8wdsBTxT4NtT8GMoz/74DjGEUAQGXIVNgMK
V8SJttDzJ8ftVQD3IuRQb18QwAT2chEcuQqszTiFKWFVl191rDsAdsrxHZaFj73V
Ch3iWiuHkQKBgBTvV06AcJmMqG5FJgnz141F1xYVk/2eAlRge4vSGfk4kRQ/XOyf
l+ddx1L0TOBNW/SyT2a1n0i/DgnRCV+GJzV+iOguQ0osJoUeesnugE6A6FgMlotX
0WAYQF8zKe/P65uhUSl/UmURfcTGotJ7IuAeIQm2gk8ybeizuIRadbMtAoGBAMOs
ZgnmDs+yMk+bPWZMV1cqtYIMBvOcHqNM4/ARlhlhjMFP1iEzfRjujh9EQdn7K1rT
LoaG4M3crjSb3xCYtakgcGvNFPab6fkQujySGlPAzvzAoML+wA3L9TvhIHj6KLTW
TROJSPsX6+vMpS3dB4p6mguGjAVk9Yn17CXDVs+hAoGAUQxwLS02wg0dTrNo6UGi
xUsxvt01oMsCG+xvtNf3AX49u5SrPoRRn49kseyDI6uPIUtOcHzlPjeRFOx2tDjI
pZSNV52M2ldSosGDuw2IaQMKxqGzuEelozra9r987helvI1kZOiHRGclnkgeAsGv
MIbi7PhuDLCwnGq6tTQglsE=
-----END PRIVATE KEY-----''';

const testKeyBCertPem = '''-----BEGIN CERTIFICATE-----
MIIC/zCCAeegAwIBAgIUcuTq9XMQOYtJqUAID+uRt2XpijQwDQYJKoZIhvcNAQEL
BQAwDzENMAsGA1UEAwwEa2V5QjAeFw0yNjEwMjEyMTA3MjlaFw0zNjEwMTgyMTA3
MjlaMA8xDTALBgNVBAMMBGtleUIwggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAwggEK
AoIBAQDDxfJRmuoi8QPyYeqcLeUHVbcsU64jyf87hdDi4E9yptdQ9jAtpE0u2tlZ
M/EvQnsPlSpdpcRqBvfb6W1Ue+c/bnrjZG2lzfKx4d2dLYP3VfxRi4YVm5fHQI0Y
NuFV/+bktbmK9Qw5HazQtXF7p3GqQHQqWjqpGeZ6W1oU45uAp5FZqXdcqDgElU+p
9QYbdToVqrtmv/il/v8Iald5IvL5ENJ+meE3jGx2FK0BCcp7JulIl7s5wHMb6tSR
oukYxHQzQSNB35gzSDi+MixEw5f2QHxynWGGyZSpXktHnSnlZD7cCQNdo37PgeEF
ls6DFJGIrpwEbVjTqmmH3EvOqBjFAgMBAAGjUzBRMB0GA1UdDgQWBBQk4P+xvqhy
tJ60iALt587gh9QarzAfBgNVHSMEGDAWgBQk4P+xvqhytJ60iALt587gh9QarzAP
BgNVHRMBAf8EBTADAQH/MA0GCSqGSIb3DQEBCwUAA4IBAQC9UNuJ5Wy3uHDQJC/c
k/C5BWEGzinY8kbX5bw7Thj0z5rrjaCSAwJlA0Qadq1AfhQr/pnDlP9hoAqhlo+2
VXQfGtjOPERGIMjtssk+yw/qRxmGTj60/U/LZDd05czVspCUkOABYKquJLkiBp8b
EQA7HscrmCQP8jXM8JnvX8DZlAdju84vI2BlJlm33JgBSks0jBqrzbP3GVb60GrS
0E5APhnBC7LnGwoJWP6hPzLgCBfKaI6fUTFsSZX1P/D9FrCpnedz3S/8YMLjuz4O
mTPlURrWdz7ARtnTXCBg153tGsVD49hlpp+C9YLGI3fXDpcqBuJxzTcCgpk4zV9K
bvHZ
-----END CERTIFICATE-----''';

void main() {
  group('Firebase ID Token Verification & Mock Auth Hardening', () {
    late EnvConfig prodConfig;
    late InMemoryGoogleKeyStore keyStore;
    late FirebaseVerifier verifier;

    final rsaPrivA = RSAPrivateKey(testKeyAPrivPem);
    final rsaPrivB = RSAPrivateKey(testKeyBPrivPem);

    const projectId = 'udharbook-prod-test';

    setUp(() {
      prodConfig = EnvConfig(
        host: '0.0.0.0',
        port: 8080,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook',
        dbUser: 'postgres',
        dbPassword: 'prod_strong_db_password_123',
        dbSsl: true,
        jwtSecret: 'prod_test_jwt_secret_32_characters_minimum',
        refreshSecret: 'prod_test_refresh_secret_32_chars_minimum',
        firebaseProjectId: projectId,
        enableMockAuth: false,
        environment: 'production',
        appDbPassword: 'configured_production_app_pw',
      );

      keyStore = InMemoryGoogleKeyStore({
        'key-a-id': testKeyACertPem,
      });

      verifier = FirebaseVerifier(prodConfig, keyStore);
    });

    String createToken({
      RSAPrivateKey? privateKey,
      String kid = 'key-a-id',
      String iss = 'https://securetoken.google.com/$projectId',
      String aud = projectId,
      String sub = 'firebase-user-999',
      String? email = 'verified@udharbook.app',
      bool? emailVerified = true,
      String? phone,
      String name = 'Verified Tester',
      Duration expiresIn = const Duration(hours: 1),
      Duration? issuedAgo,
      Duration? authTimeAgo,
      Map<String, dynamic>? extraClaims,
    }) {
      final nowSeconds = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final iatSeconds = nowSeconds - (issuedAgo?.inSeconds ?? 60);
      final authTimeSeconds = nowSeconds - (authTimeAgo?.inSeconds ?? 60);

      final payload = <String, dynamic>{
        'sub': sub,
        'user_id': sub,
        'email': ?email,
        'email_verified': ?emailVerified,
        'phone_number': ?phone,
        'name': name,
        'iat': iatSeconds,
        'auth_time': authTimeSeconds,
        ...?extraClaims,
      };

      final jwt = JWT(
        payload,
        issuer: iss,
        audience: Audience([aud]),
        header: {'kid': kid, 'alg': 'RS256'},
      );

      return jwt.sign(
        privateKey ?? rsaPrivA,
        algorithm: JWTAlgorithm.RS256,
        expiresIn: expiresIn,
        noIssueAt: extraClaims?.containsKey('iat') == true,
      );
    }

    test('accepts a cryptographically valid Firebase ID token with correct claims', () async {
      final token = createToken(
        sub: 'valid-firebase-uid-123',
        email: 'ahmed@udharbook.app',
        emailVerified: true,
        name: 'Ahmed Khan',
      );

      final user = await verifier.verifyIdToken(token);
      expect(user.uid, equals('valid-firebase-uid-123'));
      expect(user.email, equals('ahmed@udharbook.app'));
      expect(user.emailVerified, isTrue);
      expect(user.verifiedEmail, equals('ahmed@udharbook.app'));
      expect(user.displayName, equals('Ahmed Khan'));
    });

    test('refuses unverified email when email_verified is false without rejecting valid user auth', () async {
      final token = createToken(
        sub: 'unverified-email-uid',
        email: 'victim@udharbook.app',
        emailVerified: false,
        name: 'Unverified Email User',
      );

      final user = await verifier.verifyIdToken(token);
      expect(user.uid, equals('unverified-email-uid'));
      expect(user.email, isNull);
      expect(user.emailVerified, isFalse);
      expect(user.verifiedEmail, isNull);
    });

    test('refuses email identity when email_verified claim is omitted', () async {
      final token = createToken(
        sub: 'missing-verified-flag-uid',
        email: 'victim@udharbook.app',
        emailVerified: null,
        name: 'No Verified Claim User',
      );

      final user = await verifier.verifyIdToken(token);
      expect(user.uid, equals('missing-verified-flag-uid'));
      expect(user.email, isNull);
      expect(user.emailVerified, isFalse);
      expect(user.verifiedEmail, isNull);
    });

    test('accepts legitimate phone-only Firebase ID token without email', () async {
      final token = createToken(
        sub: 'phone-only-uid-789',
        email: null,
        emailVerified: null,
        phone: '+923001234567',
        name: 'Phone User',
      );

      final user = await verifier.verifyIdToken(token);
      expect(user.uid, equals('phone-only-uid-789'));
      expect(user.email, isNull);
      expect(user.emailVerified, isFalse);
      expect(user.verifiedEmail, isNull);
      expect(user.phone, equals('+923001234567'));
    });

    test('rejects unsigned token with alg: none', () async {
      // Create unsigned JWT (header.payload.)
      final header = base64Url
          .encode(utf8.encode(jsonEncode({'alg': 'none', 'kid': 'key-a-id', 'typ': 'JWT'})))
          .replaceAll('=', '');
      final payload = base64Url.encode(utf8.encode(jsonEncode({
        'sub': 'attacker-uid',
        'user_id': 'attacker-uid',
        'iss': 'https://securetoken.google.com/$projectId',
        'aud': projectId,
        'iat': DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 - 10,
      }))).replaceAll('=', '');
      final unsignedToken = '$header.$payload.';

      expect(
        () => verifier.verifyIdToken(unsignedToken),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Unsupported JWT algorithm: none'),
        )),
      );
    });

    test('rejects token with unsupported HMAC algorithm (HS256)', () async {
      final hmacJwt = JWT(
        {
          'sub': 'attacker-uid',
          'iat': DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 - 10,
        },
        issuer: 'https://securetoken.google.com/$projectId',
        audience: Audience([projectId]),
        header: {'kid': 'key-a-id', 'alg': 'HS256'},
      );
      final token = hmacJwt.sign(SecretKey('super-secret-hmac-key'), algorithm: JWTAlgorithm.HS256);

      expect(
        () => verifier.verifyIdToken(token),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Unsupported JWT algorithm: HS256'),
        )),
      );
    });

    test('rejects forged token signed with an untrusted private key', () async {
      // Signed with Key B, but keyStore only trusts Key A under key-a-id
      final forgedToken = createToken(
        privateKey: rsaPrivB,
        kid: 'key-a-id',
        sub: 'forged-attacker-uid',
      );

      expect(
        () => verifier.verifyIdToken(forgedToken),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('signature verification failed'),
        )),
      );
    });

    test('rejects tampered token with altered payload signature', () async {
      final validToken = createToken(sub: 'original-user');
      final parts = validToken.split('.');

      // Tamper payload: change to attacker-user
      final tamperedPayload = base64Url.encode(utf8.encode(jsonEncode({
        'sub': 'attacker-user',
        'iss': 'https://securetoken.google.com/$projectId',
        'aud': projectId,
      })));

      final tamperedToken = '${parts[0]}.$tamperedPayload.${parts[2]}';

      expect(
        () => verifier.verifyIdToken(tamperedToken),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects token with unknown or unverified Key ID (kid)', () async {
      final token = createToken(kid: 'unknown-alien-kid');

      expect(
        () => verifier.verifyIdToken(token),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Unknown or unverified signing key ID'),
        )),
      );
    });

    test('rejects token with missing kid header', () async {
      final jwt = JWT(
        {
          'sub': 'user-123',
          'iat': DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 - 10,
        },
        issuer: 'https://securetoken.google.com/$projectId',
        audience: Audience([projectId]),
        header: {'alg': 'RS256'}, // No kid
      );
      final token = jwt.sign(rsaPrivA, algorithm: JWTAlgorithm.RS256);

      expect(
        () => verifier.verifyIdToken(token),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Missing kid'),
        )),
      );
    });

    test('rejects token with incorrect issuer', () async {
      final token = createToken(iss: 'https://securetoken.google.com/malicious-project');

      expect(
        () => verifier.verifyIdToken(token),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects token with incorrect audience', () async {
      final token = createToken(aud: 'malicious-project-audience');

      expect(
        () => verifier.verifyIdToken(token),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects expired token', () async {
      final expiredToken = createToken(
        expiresIn: const Duration(seconds: -10), // Expired 10 seconds ago
      );

      expect(
        () => verifier.verifyIdToken(expiredToken),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('has expired'),
        )),
      );
    });

    test('rejects token issued in the future beyond acceptable clock skew', () async {
      final nowSeconds = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final futureToken = createToken(
        extraClaims: {'iat': nowSeconds + 1000}, // 1000s in the future (> 300s skew)
      );

      expect(
        () => verifier.verifyIdToken(futureToken),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('issued in the future'),
        )),
      );
    });

    test('rejects empty, whitespace, and malformed non-JWT strings', () async {
      expect(() => verifier.verifyIdToken(''), throwsA(isA<FormatException>()));
      expect(() => verifier.verifyIdToken('   '), throwsA(isA<FormatException>()));
      expect(() => verifier.verifyIdToken('not-a-jwt'), throwsA(isA<FormatException>()));
      expect(() => verifier.verifyIdToken('header.payload'), throwsA(isA<FormatException>()));
    });

    test('strictly rejects mock tokens when mock authentication is disabled', () async {
      expect(prodConfig.enableMockAuth, isFalse);

      expect(
        () => verifier.verifyIdToken('mock-uid-123:test@udharbook.app:Mock User'),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Mock authentication is disabled'),
        )),
      );

      expect(
        () => verifier.verifyIdToken('test-uid-456'),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Mock authentication is disabled'),
        )),
      );
    });

    test('supports key rotation dynamically via keyStore', () async {
      // Token signed with Key B fails initially because keyStore only has Key A
      final tokenB = createToken(privateKey: rsaPrivB, kid: 'key-b-id');
      expect(() => verifier.verifyIdToken(tokenB), throwsA(isA<FormatException>()));

      // Rotate: add Key B certificate to keyStore
      keyStore.setCertificate('key-b-id', testKeyBCertPem);

      // Now Key B token is accepted!
      final user = await verifier.verifyIdToken(tokenB);
      expect(user.uid, equals('firebase-user-999'));
    });

    test('allows mock authentication only when explicitly enabled in test environment', () async {
      final devConfig = EnvConfig(
        host: 'localhost',
        port: 8080,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_dev',
        dbUser: 'postgres',
        dbPassword: 'prod_strong_db_password_123',
        dbSsl: true,
        jwtSecret: 'dev_secret_key_32_characters_minimum_length',
        refreshSecret: 'dev_refresh_secret_key_32_characters_min',
        firebaseProjectId: 'udharbook-dev',
        enableMockAuth: true,
        environment: 'test',
      );
      final devVerifier = FirebaseVerifier(devConfig);

      final user = await devVerifier.verifyIdToken('mock-user-456:dev@udharbook.app:Dev User');
      expect(user.uid, equals('mock-user-456'));
      expect(user.email, equals('dev@udharbook.app'));
      expect(user.displayName, equals('Dev User'));
    });

    test('production configuration strictly prohibits mock authentication', () {
      // 1. EnvConfig constructor throws StateError if environment=production and enableMockAuth=true
      expect(
        () => EnvConfig(
          host: '0.0.0.0',
          port: 8080,
          dbHost: 'localhost',
          dbPort: 5432,
          dbName: 'udharbook',
          dbUser: 'postgres',
          dbPassword: 'password',
          dbSsl: false,
          jwtSecret: 'secret_key_32_characters_minimum_prod',
          refreshSecret: 'refresh_secret_key_32_characters_prod',
          firebaseProjectId: 'udharbook-prod',
          enableMockAuth: true, // Prohibited!
          environment: 'production',
        ),
        throwsA(isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Mock authentication is strictly forbidden in production'),
        )),
      );

      // 2. EnvConfig.fromEnv throws StateError if ENVIRONMENT=production and ENABLE_MOCK_AUTH=true
      expect(
        () => EnvConfig.fromEnv({
          'ENVIRONMENT': 'production',
          'ENABLE_MOCK_AUTH': 'true',
          'APP_DB_PASSWORD': 'configured_production_password',
        }),
        throwsA(isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Mock authentication is strictly forbidden in production'),
        )),
      );

      // 3. EnvConfig.fromEnv defaults enableMockAuth to false if omitted
      final configDefault = EnvConfig.fromEnv({
        'ENVIRONMENT': 'development',
      });
      expect(configDefault.enableMockAuth, isFalse);

      final configTestDefault = EnvConfig.fromEnv({
        'ENVIRONMENT': 'test',
      });
      expect(configTestDefault.enableMockAuth, isFalse);
    });

    test('supports phone-only Firebase token without email claim', () async {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final phoneJwt = JWT(
        {
          'sub': 'firebase-phone-user-1',
          'user_id': 'firebase-phone-user-1',
          'phone_number': '+923001234567',
          'name': 'Phone User',
          'iat': now - 10,
          'auth_time': now - 10,
        },
        issuer: 'https://securetoken.google.com/$projectId',
        audience: Audience([projectId]),
        header: {'kid': 'key-a-id', 'alg': 'RS256'},
      ).sign(rsaPrivA, algorithm: JWTAlgorithm.RS256, expiresIn: const Duration(hours: 1), noIssueAt: true);

      final user = await verifier.verifyIdToken(phoneJwt);
      expect(user.uid, equals('firebase-phone-user-1'));
      expect(user.email, isNull);
      expect(user.emailVerified, isFalse);
      expect(user.verifiedEmail, isNull);
      expect(user.phone, equals('+923001234567'));
    });

    test('rejects token with mismatched sub and user_id claims or malformed claim types', () async {
      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final mismatchedJwt = JWT(
        {
          'sub': 'uid-one',
          'user_id': 'uid-two',
          'iat': now - 10,
        },
        issuer: 'https://securetoken.google.com/$projectId',
        audience: Audience([projectId]),
        header: {'kid': 'key-a-id', 'alg': 'RS256'},
      ).sign(rsaPrivA, algorithm: JWTAlgorithm.RS256, expiresIn: const Duration(hours: 1), noIssueAt: true);

      expect(
        () => verifier.verifyIdToken(mismatchedJwt),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('mismatched sub and user_id'),
        )),
      );

      final malformedEmailTypeJwt = JWT(
        {
          'sub': 'uid-one',
          'email': 12345,
          'email_verified': true,
          'iat': now - 10,
        },
        issuer: 'https://securetoken.google.com/$projectId',
        audience: Audience([projectId]),
        header: {'kid': 'key-a-id', 'alg': 'RS256'},
      ).sign(rsaPrivA, algorithm: JWTAlgorithm.RS256, expiresIn: const Duration(hours: 1), noIssueAt: true);

      expect(
        () => verifier.verifyIdToken(malformedEmailTypeJwt),
        throwsA(isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('invalid email claim type'),
        )),
      );
    });
  });
}
