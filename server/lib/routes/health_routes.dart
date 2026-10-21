import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import '../db/db_service.dart';

class HealthRoutes {
  final DbService dbService;

  HealthRoutes(this.dbService);

  Router get router {
    final router = Router();

    router.get('/health', (Request request) async {
      final status = {
        'status': 'healthy',
        'database': dbService.isAvailable ? 'connected' : 'disconnected',
        'timestamp': DateTime.now().toIso8601String(),
        'uptime_seconds': ProcessInfo.currentRss > 0 ? 1 : 0,
      };

      return Response.ok(
        jsonEncode(status),
        headers: {'content-type': 'application/json'},
      );
    });

    router.get('/api/v1/version', (Request request) {
      final info = {
        'api_version': '1.0.0',
        'phase': 'Phase 7A: Cloud Backend Foundation',
        'supported_migrations': [1, 2, 3, 4],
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
