import 'dart:io';

class EnvConfig {
  final String host;
  final int port;
  final String dbHost;
  final int dbPort;
  final String dbName;
  final String dbUser;
  final String dbPassword;
  final bool dbSsl;
  final String jwtSecret;
  final String refreshSecret;
  final String firebaseProjectId;
  final bool enableMockAuth;
  final String environment;
  final List<String> trustedProxies;

  EnvConfig({
    required this.host,
    required this.port,
    required this.dbHost,
    required this.dbPort,
    required this.dbName,
    required this.dbUser,
    required this.dbPassword,
    required this.dbSsl,
    required this.jwtSecret,
    required this.refreshSecret,
    required this.firebaseProjectId,
    required this.enableMockAuth,
    required this.environment,
    this.trustedProxies = const ['127.0.0.1', '::1'],
  });

  factory EnvConfig.fromEnv() {
    final env = Platform.environment;

    return EnvConfig(
      host: env['HOST'] ?? '0.0.0.0',
      port: int.tryParse(env['PORT'] ?? '') ?? 8080,
      dbHost: env['DB_HOST'] ?? 'localhost',
      dbPort: int.tryParse(env['DB_PORT'] ?? '') ?? 5432,
      dbName: env['DB_NAME'] ?? 'udharbook',
      dbUser: env['DB_USER'] ?? 'postgres',
      dbPassword: env['DB_PASSWORD'] ?? 'postgres',
      dbSsl: (env['DB_SSL'] ?? 'false').toLowerCase() == 'true',
      jwtSecret: env['JWT_SECRET'] ?? 'udharbook_super_secret_jwt_key_2026_production_grade',
      refreshSecret: env['REFRESH_SECRET'] ?? 'udharbook_super_secret_refresh_key_2026_production_grade',
      firebaseProjectId: env['FIREBASE_PROJECT_ID'] ?? 'udharbook-app',
      enableMockAuth: (env['ENABLE_MOCK_AUTH'] ?? 'true').toLowerCase() == 'true',
      environment: env['ENVIRONMENT'] ?? 'development',
      trustedProxies: env['TRUSTED_PROXIES'] != null
          ? env['TRUSTED_PROXIES']!
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList()
          : const ['127.0.0.1', '::1'],
    );
  }
}
