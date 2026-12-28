import 'dart:io';
import 'package:postgres/postgres.dart';
import '../auth/auth_middleware.dart';
import '../config/env_config.dart';
import '../validation/validator.dart';

class DbService {
  final EnvConfig config;
  Pool? _pool;
  bool _isAvailable = false;

  DbService(this.config);

  bool get isAvailable => _isAvailable;
  bool get isProduction => config.isProduction;
  bool get isReady => _isAvailable && _pool != null;
  Pool? get pool => _pool;

  /// Builds the PostgreSQL TLS settings used by [initialize].
  /// Always enforces [SslMode.verifyFull] (CA trust + hostname verification)
  /// whenever `config.dbSsl` is `true` — never downgrades to [SslMode.require].
  static PoolSettings buildPoolSettings(EnvConfig config) {
    if (!config.dbSsl) {
      return const PoolSettings(
        maxConnectionCount: 15,
        sslMode: SslMode.disable,
      );
    }

    final caPath = config.dbCaCertPath?.trim();
    final SecurityContext securityContext;
    if (caPath != null && caPath.isNotEmpty) {
      final caFile = File(caPath);
      if (!caFile.existsSync()) {
        throw FormatException('DB_CA_CERT file does not exist: $caPath');
      }
      securityContext = SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificates(caPath);
    } else {
      securityContext = SecurityContext(withTrustedRoots: true);
    }

    return PoolSettings(
      maxConnectionCount: 15,
      sslMode: SslMode.verifyFull,
      securityContext: securityContext,
    );
  }

  Future<bool> initialize() async {
    try {
      final endpoint = Endpoint(
        host: config.dbHost,
        port: config.dbPort,
        database: config.dbName,
        username: config.dbUser,
        password: config.dbPassword,
      );

      final poolSettings = buildPoolSettings(config);

      _pool = Pool.withEndpoints(
        [endpoint],
        settings: poolSettings,
      );

      // Verify connection with timeout
      await _pool!.execute('SELECT 1').timeout(const Duration(seconds: 3));
      _isAvailable = true;
      return true;
    } catch (e) {
      stderr.writeln('[DbService] PostgreSQL connection error: $e');
      _isAvailable = false;
      return false;
    }
  }

  /// Run query with RLS user context set
  Future<R> withUserContext<R>(
    String userId,
    Future<R> Function(Session session) operation, {
    bool enforceAppRole = true,
  }) async {
    if (_pool == null || !_isAvailable) {
      throw StateError('Database pool is not connected.');
    }

    return await _pool!.runTx((session) async {
      if (enforceAppRole && config.dbUser != config.appDbUser) {
        // Demote connection to unprivileged application role for this transaction to enforce Row-Level Security
        await session.execute('SET LOCAL ROLE udharbook_app');
      }

      // Set session setting for Row Level Security parameterized
      await session.execute(
        "SELECT set_config('app.current_user_id', \$1, true)",
        parameters: [userId],
      );
      return await operation(session);
    });
  }

  /// Checks whether [userId] is active in PostgreSQL without throwing.
  /// - Returns [UserActiveStatus.inactive] for invalid UUIDs, missing users,
  ///   or rows with `is_active = FALSE`.
  /// - Returns [UserActiveStatus.unavailable] on DB outage or query error
  ///   (never falsely reports deactivation during transient failures).
  Future<UserActiveStatus> checkUserActive(String userId) async {
    if (_pool != null && _isAvailable) {
      if (!Validator.isValidUuid(userId)) {
        return UserActiveStatus.inactive;
      }
      try {
        final rows = await withUserContext(userId, (session) async {
          return await session.execute(
            r'SELECT is_active FROM users WHERE id = $1::uuid',
            parameters: [userId],
          );
        });
        if (rows.isEmpty) {
          return UserActiveStatus.inactive;
        }
        return rows.first[0] == true
            ? UserActiveStatus.active
            : UserActiveStatus.inactive;
      } catch (_) {
        return UserActiveStatus.unavailable;
      }
    }
    return isProduction ? UserActiveStatus.unavailable : UserActiveStatus.active;
  }

  Future<void> close() async {
    if (_pool != null) {
      await _pool!.close();
      _pool = null;
      _isAvailable = false;
    }
  }
}
