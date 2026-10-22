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
  final String appDbUser;
  final String appDbPassword;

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
    this.enableMockAuth = false,
    required this.environment,
    this.trustedProxies = const ['127.0.0.1', '::1'],
    this.appDbUser = 'udharbook_app',
    this.appDbPassword = 'udharbook_app_pw',
  }) {
    final isProd = environment.toLowerCase() == 'production';
    if (isProd && enableMockAuth) {
      throw StateError(
        'SECURITY CRITICAL: Mock authentication is strictly forbidden in production environments.',
      );
    }
  }

  EnvConfig toAppRoleConfig() {
    return EnvConfig(
      host: host,
      port: port,
      dbHost: dbHost,
      dbPort: dbPort,
      dbName: dbName,
      dbUser: appDbUser,
      dbPassword: appDbPassword,
      dbSsl: dbSsl,
      jwtSecret: jwtSecret,
      refreshSecret: refreshSecret,
      firebaseProjectId: firebaseProjectId,
      enableMockAuth: enableMockAuth,
      environment: environment,
      trustedProxies: trustedProxies,
      appDbUser: appDbUser,
      appDbPassword: appDbPassword,
    );
  }

  factory EnvConfig.fromEnv([Map<String, String>? envOverride]) {
    final env = envOverride ?? Platform.environment;
    final environment = env['ENVIRONMENT'] ?? 'development';
    final isProd = environment.toLowerCase() == 'production';

    final appDbPassword = env['APP_DB_PASSWORD'] ?? (isProd ? '' : 'udharbook_app_pw');
    if (isProd && (appDbPassword.isEmpty || appDbPassword == 'udharbook_app_pw')) {
      throw StateError(
        'SECURITY CRITICAL: Production environment requires an explicitly configured APP_DB_PASSWORD and cannot use default credential.',
      );
    }

    final rawMockAuth = env['ENABLE_MOCK_AUTH']?.toLowerCase() == 'true';
    if (isProd && rawMockAuth) {
      throw StateError(
        'SECURITY CRITICAL: Mock authentication is strictly forbidden in production environments.',
      );
    }

    // Mock authentication is strictly disabled by default.
    // It can only be activated if explicitly permitted in development or test environments.
    final isPermittedEnv =
        environment.toLowerCase() == 'development' || environment.toLowerCase() == 'test';
    final enableMockAuth = !isProd && isPermittedEnv && rawMockAuth;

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
      enableMockAuth: enableMockAuth,
      environment: environment,
      trustedProxies: env['TRUSTED_PROXIES'] != null
          ? env['TRUSTED_PROXIES']!
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList()
          : const ['127.0.0.1', '::1'],
      appDbUser: env['APP_DB_USER'] ?? 'udharbook_app',
      appDbPassword: appDbPassword,
    );
  }
}
