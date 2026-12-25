import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import '../db/db_service.dart';
import '../db/migration_runner.dart';

class HealthRoutes {
  final DbService dbService;
  final DateTime startedAt;

  HealthRoutes(this.dbService, {DateTime? startedAt})
      : startedAt = startedAt ?? DateTime.now().toUtc();

  Router get router {
    final router = Router();

    router.get('/health', (Request request) async {
      final dbConnected = dbService.isAvailable;
      final degradedInProd = dbService.isProduction && !dbService.isReady;
      final uptimeSeconds = DateTime.now().toUtc().difference(startedAt).inSeconds;
      final status = {
        'status': degradedInProd ? 'unhealthy' : (dbConnected ? 'healthy' : 'degraded'),
        'database': dbConnected ? 'connected' : 'disconnected',
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'uptime_seconds': uptimeSeconds < 0 ? 0 : uptimeSeconds,
      };

      if (degradedInProd) {
        return Response(
          503,
          body: jsonEncode(status),
          headers: {'content-type': 'application/json'},
        );
      }

      return Response.ok(
        jsonEncode(status),
        headers: {'content-type': 'application/json'},
      );
    });

    router.get('/api/v1/version', (Request request) async {
      final supportedMigrations = MigrationRunner.bundledMigrations
          .map((m) => int.tryParse(m['version'] ?? '') ?? 0)
          .where((v) => v > 0)
          .toList()
        ..sort();

      List<int>? appliedMigrations;
      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final rows = await dbService.pool!.execute(
            'SELECT version FROM schema_migrations ORDER BY version ASC',
          );
          appliedMigrations = rows
              .map((r) => int.tryParse(r[0]?.toString() ?? '') ?? 0)
              .where((v) => v > 0)
              .toList();
        } catch (_) {
          // Leave applied_migrations null if schema_migrations is unreadable
        }
      }

      final info = {
        'api_version': '1.0.0',
        'supported_migrations': supportedMigrations,
        'applied_migrations': appliedMigrations,
        'database': dbService.isAvailable ? 'connected' : 'disconnected',
        'features': [
          'PostgreSQL migrations',
          'Firebase Auth + JWT',
          'RBAC Middleware',
          'Server-side integer paisa validation',
          'Row-Level Security ready',
        ],
      };

      return Response.ok(
        jsonEncode(info),
        headers: {'content-type': 'application/json'},
      );
    });

    return router;
  }
}
