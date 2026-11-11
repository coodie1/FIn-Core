import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../auth/jwt_service.dart';
import '../models/api_error.dart';
import '../rbac/rbac_middleware.dart';
import '../rbac/roles.dart';
import '../sync/sync_models.dart';
import '../sync/sync_service.dart';
import '../sync/sync_websocket_handler.dart';
import '../validation/validator.dart';

class SyncRoutes {
  final SyncService syncService;
  final RbacGuard rbacGuard;
  final SyncWebSocketHandler webSocketHandler;

  SyncRoutes({
    required this.syncService,
    required this.rbacGuard,
    required this.webSocketHandler,
  });

  Router get router {
    final router = Router();

    // GET /api/v1/workspaces/<id>/sync/pull
    router.get('/api/v1/workspaces/<id>/sync/pull', (
      Request request,
      String id,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) {
        return ApiError.forbidden('Not a workspace member.');
      }
      if (!role.canPerform(Permission.viewWorkspace)) {
        return ApiError.forbidden(
          'Insufficient permissions to view workspace data.',
        );
      }

      if (syncService.isProduction && !syncService.isDatabaseAvailable) {
        return ApiError.serviceUnavailable(
          'Database persistence is unavailable. Sync service offline.',
        );
      }

      final query = request.url.queryParameters;
      final sinceVersion = int.tryParse(query['since_version'] ?? '0') ?? 0;
      final limit = int.tryParse(query['limit'] ?? '200') ?? 200;
      final afterId = query['after_id'];
      if (afterId != null && !Validator.isValidUuid(afterId)) {
        return ApiError.badRequest('after_id must be a valid UUID');
      }

      try {
        final pullResponse = await syncService.pull(
          workspaceId: id,
          sinceVersion: sinceVersion,
          afterId: afterId,
          limit: limit,
          userId: auth.userId,
        );

        return Response.ok(
          jsonEncode(pullResponse.toJson()),
          headers: {'content-type': 'application/json'},
        );
      } on StateError catch (e) {
        return ApiError.serviceUnavailable(e.message);
      }
    });

    // POST /api/v1/workspaces/<id>/sync/push
    router.post('/api/v1/workspaces/<id>/sync/push', (
      Request request,
      String id,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) {
        return ApiError.forbidden('Not a workspace member.');
      }
      if (!role.canPerform(Permission.manageTransactions)) {
        return ApiError.forbidden(
          'Insufficient permissions to push mutations.',
        );
      }

      if (syncService.isProduction && !syncService.isDatabaseAvailable) {
        return ApiError.serviceUnavailable(
          'Database persistence is unavailable. Sync service offline.',
        );
      }

      final bodyStr = await request.readAsString();
      if (bodyStr.trim().isEmpty) {
        return ApiError.badRequest('Push payload cannot be empty.');
      }

      final body = jsonDecode(bodyStr);
      if (body is! Map<String, dynamic>) {
        return ApiError.badRequest('Expected JSON object.');
      }

      final changesRaw = body['changes'] as List<dynamic>? ?? [];
      final changes = changesRaw
          .map((c) => SyncChange.fromJson(c as Map<String, dynamic>))
          .toList();

      try {
        final pushResponse = await syncService.push(
          workspaceId: id,
          actorId: auth.userId,
          changes: changes,
        );

        return Response.ok(
          jsonEncode(pushResponse.toJson()),
          headers: {'content-type': 'application/json'},
        );
      } on StateError catch (e) {
        return ApiError.serviceUnavailable(e.message);
      }
    });

    // GET /api/v1/sync/ws (WebSocket upgrade)
    router.get('/api/v1/sync/ws', webSocketHandler.handler);

    return router;
  }
}
