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
  final String? dbCaCertPath;
  final String jwtSecret;
  final String refreshSecret;
  final String firebaseProjectId;
  final bool enableMockAuth;
  final String environment;
  final List<String> trustedProxies;
  final String appDbUser;
  final String appDbPassword;
  final List<String> corsAllowedOrigins;

  /// Minimum secret length in characters (32 chars / 256 bits) for HMAC-SHA256 (HS256) per RFC 7518.
  static const int minSecretLength = 32;

  /// Default development secrets strictly prohibited in production mode.
  static const String defaultDevJwtSecret =
      'udharbook_super_secret_jwt_key_2026_production_grade';
  static const String defaultDevRefreshSecret =
      'udharbook_super_secret_refresh_key_2026_production_grade';

  static const List<String> knownInsecureDefaults = [
    defaultDevJwtSecret,
    defaultDevRefreshSecret,
    'secret',
    'changeme',
    'password',
    'jwt_secret',
    'refresh_secret',
  ];

  /// Enforce fail-closed cryptographic secret invariants in production mode.
  /// Never prints or echoes secret values in error messages.
  static void validateProductionSecrets({
    required String jwtSecret,
    required String refreshSecret,
  }) {
    final trimmedJwt = jwtSecret.trim();
    final trimmedRefresh = refreshSecret.trim();

    if (trimmedJwt.isEmpty) {
      throw StateError(
        'SECURITY CRITICAL: Production environment requires an explicitly configured, non-empty JWT_SECRET.',
      );
    }

    if (trimmedRefresh.isEmpty) {
      throw StateError(
        'SECURITY CRITICAL: Production environment requires an explicitly configured, non-empty REFRESH_SECRET.',
      );
    }

    final lowerJwt = trimmedJwt.toLowerCase();
    final lowerRefresh = trimmedRefresh.toLowerCase();

    final isDefaultJwt =
        knownInsecureDefaults.any((d) => lowerJwt == d.toLowerCase()) ||
        lowerJwt.contains('production_grade');
    if (isDefaultJwt) {
      throw StateError(
        'SECURITY CRITICAL: Production environment cannot use default or known repository JWT_SECRET.',
      );
    }

    final isDefaultRefresh =
        knownInsecureDefaults.any((d) => lowerRefresh == d.toLowerCase()) ||
        lowerRefresh.contains('production_grade');
    if (isDefaultRefresh) {
      throw StateError(
        'SECURITY CRITICAL: Production environment cannot use default or known repository REFRESH_SECRET.',
      );
    }

    if (trimmedJwt.length < minSecretLength) {
      throw StateError(
        'SECURITY CRITICAL: JWT_SECRET must be at least $minSecretLength characters (256 bits) for HS256 algorithm security.',
      );
    }

    if (trimmedRefresh.length < minSecretLength) {
      throw StateError(
        'SECURITY CRITICAL: REFRESH_SECRET must be at least $minSecretLength characters (256 bits) for HS256 algorithm security.',
      );
    }

    if (trimmedJwt == trimmedRefresh) {
      throw StateError(
        'SECURITY CRITICAL: JWT_SECRET and REFRESH_SECRET must be distinct cryptographic keys.',
      );
    }
  }

  /// Validates whether a string is a well-formed RFC 6454 HTTP/HTTPS web origin (scheme://host[:port]).
  static bool isValidOrigin(String origin) {
    final trimmed = origin.trim();
    if (trimmed.isEmpty || trimmed == '*') return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    if (!uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    if (uri.host.isEmpty) return false;
    // Origins must not contain paths, query parameters, or fragments
    if (uri.path.isNotEmpty && uri.path != '/') return false;
    if (uri.hasQuery || uri.hasFragment) return false;
    // Port must be valid if specified
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) return false;
    return true;
  }

  bool get isProduction => environment.trim().toLowerCase() == 'production';

  static int _parsePort(
    String? rawValue, {
    required int defaultValue,
    required String name,
  }) {
    if (rawValue == null || rawValue.trim().isEmpty) {
      return defaultValue;
    }
    final trimmed = rawValue.trim();
    final parsed = int.tryParse(trimmed);
    if (parsed == null) {
      throw FormatException(
        'Invalid $name: "$trimmed". Expected an integer port between 1 and 65535.',
      );
    }
    if (parsed < 1 || parsed > 65535) {
      throw StateError(
        'Invalid $name: $parsed. Port must be between 1 and 65535.',
      );
    }
    return parsed;
  }

  EnvConfig({
    required this.host,
    required this.port,
    required this.dbHost,
    required this.dbPort,
    required this.dbName,
    required this.dbUser,
    required this.dbPassword,
    required this.dbSsl,
    this.dbCaCertPath,
    required this.jwtSecret,
    required this.refreshSecret,
    required this.firebaseProjectId,
    this.enableMockAuth = false,
    required this.environment,
    this.trustedProxies = const ['127.0.0.1', '::1'],
    this.appDbUser = 'udharbook_app',
    this.appDbPassword = 'udharbook_app_pw',
    this.corsAllowedOrigins = const [],
  }) {
    final isProd = environment.trim().toLowerCase() == 'production';
    if (isProd ? (port < 1 || port > 65535) : (port < 0 || port > 65535)) {
      throw StateError(
        'Invalid PORT: $port. Port must be between ${isProd ? 1 : 0} and 65535.',
      );
    }
    if (dbPort < 1 || dbPort > 65535) {
      throw StateError(
        'Invalid DB_PORT: $dbPort. Port must be between 1 and 65535.',
      );
    }
    if (isProd && enableMockAuth) {
      throw StateError(
        'SECURITY CRITICAL: Mock authentication is strictly forbidden in production environments.',
      );
    }
    if (isProd) {
      validateProductionSecrets(
        jwtSecret: jwtSecret,
        refreshSecret: refreshSecret,
      );
      final trimmedDbPassword = dbPassword.trim();
      if (trimmedDbPassword.isEmpty || trimmedDbPassword == 'postgres') {
        throw StateError(
          'SECURITY CRITICAL: Production environment requires an explicitly configured, non-default DB_PASSWORD.',
        );
      }
      if (!dbSsl) {
        throw StateError(
          'SECURITY CRITICAL: Production environment requires DB_SSL=true for encrypted PostgreSQL connections.',
        );
      }
      final trimmedFirebaseId = firebaseProjectId.trim();
      if (trimmedFirebaseId.isEmpty || trimmedFirebaseId == 'udharbook-app') {
        throw StateError(
          'SECURITY CRITICAL: Production environment requires an explicitly configured, non-default FIREBASE_PROJECT_ID.',
        );
      }
      if (trustedProxies.any((proxy) => proxy.trim() == '*')) {
        throw StateError(
          'SECURITY CRITICAL: Wildcard "*" is strictly forbidden in TRUSTED_PROXIES in production mode.',
        );
      }
    }

    for (final origin in corsAllowedOrigins) {
      if (origin == '*' || origin.trim() == '*') {
        if (isProd) {
          throw StateError(
            'SECURITY CRITICAL: Wildcard "*" is strictly forbidden in CORS_ALLOWED_ORIGINS in production mode.',
          );
        } else {
          throw StateError(
            'SECURITY CRITICAL: Wildcard "*" is strictly forbidden in CORS_ALLOWED_ORIGINS.',
          );
        }
      }
      if (!isValidOrigin(origin)) {
        throw StateError(
          'SECURITY CRITICAL: Malformed origin "$origin" in CORS_ALLOWED_ORIGINS.',
        );
      }
    }
  }

  /// Evaluates whether an incoming requesting origin is permitted by the CORS policy.
  bool isOriginAllowed(String origin) {
    final trimmed = origin.trim();
    if (trimmed.isEmpty) return false;

    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return false;
    }

    final isProd = environment.toLowerCase() == 'production';
    final host = uri.host.toLowerCase();
    final scheme = uri.scheme.toLowerCase();
    final port = uri.hasPort ? uri.port : null;

    // Development/test defaults: allow http://localhost and http://127.0.0.1 on any valid port
    if (!isProd) {
      if (host == 'localhost' || host == '127.0.0.1') {
        if (port == null || (port >= 1 && port <= 65535)) {
          return true;
        }
      }
    }

    final normalized = port != null
        ? '$scheme://$host:$port'
        : '$scheme://$host';

    for (final allowed in corsAllowedOrigins) {
      final allowedUri = Uri.tryParse(allowed.trim());
      if (allowedUri != null &&
          allowedUri.hasScheme &&
          allowedUri.host.isNotEmpty) {
        final aHost = allowedUri.host.toLowerCase();
        final aScheme = allowedUri.scheme.toLowerCase();
        final aPort = allowedUri.hasPort ? allowedUri.port : null;
        final aNormalized = aPort != null
            ? '$aScheme://$aHost:$aPort'
            : '$aScheme://$aHost';
        if (normalized == aNormalized) {
          return true;
        }
      } else if (allowed.trim().toLowerCase() == normalized) {
        return true;
      }
    }

    return false;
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
      dbCaCertPath: dbCaCertPath,
      jwtSecret: jwtSecret,
      refreshSecret: refreshSecret,
      firebaseProjectId: firebaseProjectId,
      enableMockAuth: enableMockAuth,
      environment: environment,
      trustedProxies: trustedProxies,
      appDbUser: appDbUser,
      appDbPassword: appDbPassword,
      corsAllowedOrigins: corsAllowedOrigins,
    );
  }

  factory EnvConfig.fromEnv([Map<String, String>? envOverride]) {
    final env = envOverride ?? Platform.environment;
    final environment = env['ENVIRONMENT'] ?? 'development';
    final isProd = environment.toLowerCase() == 'production';

    final appDbPassword =
        env['APP_DB_PASSWORD'] ?? (isProd ? '' : 'udharbook_app_pw');
    if (isProd &&
        (appDbPassword.isEmpty || appDbPassword == 'udharbook_app_pw')) {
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
        environment.toLowerCase() == 'development' ||
        environment.toLowerCase() == 'test';
    final enableMockAuth = !isProd && isPermittedEnv && rawMockAuth;

    // In production mode, JWT and Refresh secrets must be explicitly provided in the environment.
    // They cannot fall back to hardcoded repository defaults.
    final jwtSecret = env['JWT_SECRET'] ?? (isProd ? '' : defaultDevJwtSecret);
    final refreshSecret =
        env['REFRESH_SECRET'] ?? (isProd ? '' : defaultDevRefreshSecret);

    if (isProd) {
      validateProductionSecrets(
        jwtSecret: jwtSecret,
        refreshSecret: refreshSecret,
      );
    }

    final rawCors = env['CORS_ALLOWED_ORIGINS'];
    final List<String> corsAllowedOrigins;
    if (rawCors != null && rawCors.trim().isNotEmpty) {
      final parsed = rawCors
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      for (final origin in parsed) {
        if (origin == '*' || origin.trim() == '*') {
          if (isProd) {
            throw StateError(
              'SECURITY CRITICAL: Wildcard "*" is strictly forbidden in CORS_ALLOWED_ORIGINS in production mode.',
            );
          } else {
            throw StateError(
              'SECURITY CRITICAL: Wildcard "*" is strictly forbidden in CORS_ALLOWED_ORIGINS.',
            );
          }
        }
        if (!isValidOrigin(origin)) {
          throw StateError(
            'SECURITY CRITICAL: Malformed origin "$origin" in CORS_ALLOWED_ORIGINS.',
          );
        }
      }
      corsAllowedOrigins = List.unmodifiable(parsed);
    } else {
      // In production or when unset: fail closed with an empty list
      corsAllowedOrigins = const [];
    }

    final port = _parsePort(env['PORT'], defaultValue: 8080, name: 'PORT');
    final dbPort = _parsePort(
      env['DB_PORT'],
      defaultValue: 5432,
      name: 'DB_PORT',
    );
    final dbPassword = env['DB_PASSWORD'] ?? (isProd ? '' : 'postgres');
    final dbSsl = (env['DB_SSL'] ?? 'false').trim().toLowerCase() == 'true';
    final rawCaCert = env['DB_CA_CERT']?.trim();
    final dbCaCertPath = (rawCaCert != null && rawCaCert.isNotEmpty)
        ? rawCaCert
        : null;
    final firebaseProjectId =
        env['FIREBASE_PROJECT_ID'] ?? (isProd ? '' : 'udharbook-app');

    return EnvConfig(
      host: env['HOST'] ?? '0.0.0.0',
      port: port,
      dbHost: env['DB_HOST'] ?? 'localhost',
      dbPort: dbPort,
      dbName: env['DB_NAME'] ?? 'udharbook',
      dbUser: env['DB_USER'] ?? 'postgres',
      dbPassword: dbPassword,
      dbSsl: dbSsl,
      dbCaCertPath: dbCaCertPath,
      jwtSecret: jwtSecret,
      refreshSecret: refreshSecret,
      firebaseProjectId: firebaseProjectId,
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
      corsAllowedOrigins: corsAllowedOrigins,
    );
  }
}
