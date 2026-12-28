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

      if (syncService.isProduction && !syncService.isDatabaseAvailable) {
        return ApiError.serviceUnavailable(
          'Database persistence is unavailable. Sync service offline.',
        );
      }

      final roleResult = await rbacGuard.resolveRoleDetailed(auth, id);
      if (roleResult.status == RoleResolutionStatus.unavailable) {
        return ApiError.serviceUnavailable(
          'Workspace authorization is temporarily unavailable.',
        );
      }
      if (roleResult.status == RoleResolutionStatus.userDeactivated) {
        return ApiError.forbidden('Account has been deactivated.');
      }
      if (roleResult.status == RoleResolutionStatus.revoked) {
        return ApiError.workspaceMembershipRevoked(
          'Workspace membership has been revoked.',
        );
      }
      final role = roleResult.role;
      if (role == null) {
        return ApiError.forbidden('Not a workspace member.');
      }
      if (!role.canPerform(Permission.viewWorkspace)) {
        return ApiError.forbidden(
          'Insufficient permissions to view workspace data.',
        );
      }

      final query = request.url.queryParameters;
      final sinceVersionRaw = query['since_version'];
      final int sinceVersion;
      if (sinceVersionRaw == null || sinceVersionRaw.isEmpty) {
        sinceVersion = 0;
      } else {
        final parsed = int.tryParse(sinceVersionRaw);
        if (parsed == null || parsed < 0) {
          return ApiError.badRequest(
            'since_version must be a non-negative integer.',
          );
        }
        sinceVersion = parsed;
      }

      final limitRaw = query['limit'];
      final int limit;
      if (limitRaw == null || limitRaw.isEmpty) {
        limit = 200;
      } else {
        final parsed = int.tryParse(limitRaw);
        if (parsed == null || parsed <= 0) {
          return ApiError.badRequest(
            'limit must be a positive integer.',
          );
        }
        limit = parsed > 1000 ? 1000 : parsed;
      }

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
      } on StateError {
        return ApiError.serviceUnavailable(
          'Sync service is temporarily unavailable.',
        );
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

      if (syncService.isProduction && !syncService.isDatabaseAvailable) {
        return ApiError.serviceUnavailable(
          'Database persistence is unavailable. Sync service offline.',
        );
      }

      final roleResult = await rbacGuard.resolveRoleDetailed(auth, id);
      if (roleResult.status == RoleResolutionStatus.unavailable) {
        return ApiError.serviceUnavailable(
          'Workspace authorization is temporarily unavailable.',
        );
      }
      if (roleResult.status == RoleResolutionStatus.userDeactivated) {
        return ApiError.forbidden('Account has been deactivated.');
      }
      if (roleResult.status == RoleResolutionStatus.revoked) {
        return ApiError.workspaceMembershipRevoked(
          'Workspace membership has been revoked.',
        );
      }
      final role = roleResult.role;
      if (role == null) {
        return ApiError.forbidden('Not a workspace member.');
      }
      if (!role.canPerform(Permission.manageTransactions)) {
        return ApiError.forbidden(
          'Insufficient permissions to push mutations.',
        );
      }

      final bodyStr = await request.readAsString();
      if (bodyStr.trim().isEmpty) {
        return ApiError.badRequest('Push payload cannot be empty.');
      }

      final Object? decoded;
      try {
        decoded = jsonDecode(bodyStr);
      } on FormatException {
        return ApiError.badRequest('Malformed JSON payload.');
      }
      if (decoded is! Map<String, dynamic>) {
        return ApiError.badRequest('Expected JSON object.');
      }

      final rawChanges = decoded['changes'];
      if (rawChanges != null && rawChanges is! List) {
        return ApiError.badRequest('changes must be a JSON array.');
      }
      final changesRaw = rawChanges as List<dynamic>? ?? const [];
      final changes = <SyncChange>[];
      for (int i = 0; i < changesRaw.length; i++) {
        final item = changesRaw[i];
        if (item is! Map) {
          return ApiError.badRequest('changes[$i] must be a JSON object.');
        }
        try {
          changes.add(SyncChange.fromJson(Map<String, dynamic>.from(item)));
        } catch (e) {
          return ApiError.badRequest('Invalid change object at index $i.');
        }
      }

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
      } on StateError {
        return ApiError.serviceUnavailable(
          'Sync service is temporarily unavailable.',
        );
      }
    });

    // GET /api/v1/sync/ws (WebSocket upgrade)
    router.get('/api/v1/sync/ws', webSocketHandler.handler);

    return router;
  }
}
