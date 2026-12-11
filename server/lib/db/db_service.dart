import 'dart:io';
import 'package:postgres/postgres.dart';
import '../config/env_config.dart';

class DbService {
  final EnvConfig config;
  Pool? _pool;
  bool _isAvailable = false;

  DbService(this.config);

  bool get isAvailable => _isAvailable;
  bool get isProduction => config.isProduction;
  bool get isReady => _isAvailable && _pool != null;
  Pool? get pool => _pool;

  Future<bool> initialize() async {
    try {
      final endpoint = Endpoint(
        host: config.dbHost,
        port: config.dbPort,
        database: config.dbName,
        username: config.dbUser,
        password: config.dbPassword,
      );

      final settings = ConnectionSettings(
        sslMode: config.dbSsl ? SslMode.require : SslMode.disable,
      );

      _pool = Pool.withEndpoints(
        [endpoint],
        settings: PoolSettings(
          maxConnectionCount: 15,
          sslMode: settings.sslMode,
        ),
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

  Future<void> close() async {
    if (_pool != null) {
      await _pool!.close();
      _pool = null;
      _isAvailable = false;
    }
  }
}
