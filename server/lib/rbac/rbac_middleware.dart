import 'package:shelf/shelf.dart';
import '../auth/jwt_service.dart';
import '../db/db_service.dart';
import '../models/api_error.dart';
import 'roles.dart';

typedef RoleResolver = Future<WorkspaceRole?> Function(String userId, String workspaceId);

class RbacGuard {
  final DbService? dbService;
  final RoleResolver? customResolver;
  final Map<String, Map<String, WorkspaceRole>> _inMemoryMemberships = {};

  RbacGuard({this.dbService, this.customResolver});

  void addMembership(String workspaceId, String userId, WorkspaceRole role) {
    _inMemoryMemberships.putIfAbsent(workspaceId, () => {})[userId] = role;
  }

  void removeMembership(String workspaceId, String userId) {
    _inMemoryMemberships[workspaceId]?.remove(userId);
  }

  WorkspaceRole? getMembership(String workspaceId, String userId) {
    return _inMemoryMemberships[workspaceId]?[userId];
  }

  /// Resolve user's role in a workspace
  Future<WorkspaceRole?> resolveRole(JwtUserClaims auth, String workspaceId) async {
    // 1. Check custom resolver if provided (e.g. for testing)
    if (customResolver != null) {
      return await customResolver!(auth.userId, workspaceId);
    }

    // 2. Check in-memory memberships
    final memRole = _inMemoryMemberships[workspaceId]?[auth.userId];
    if (memRole != null) return memRole;

    // 3. Check JWT claims fast-path
    final roleStr = auth.workspaces[workspaceId];
    if (roleStr != null) {
      final role = WorkspaceRole.fromString(roleStr);
      if (role != null) return role;
    }

    // 4. Fallback to database check if available
    if (dbService != null && dbService!.isAvailable && dbService!.pool != null) {
      try {
        final result = await dbService!.pool!.execute(
          'SELECT role FROM workspace_memberships WHERE workspace_id = \$1 AND user_id = \$2 AND is_active = TRUE',
          parameters: [workspaceId, auth.userId],
        );
        if (result.isNotEmpty) {
          final dbRole = result.first[0]?.toString();
          return WorkspaceRole.fromString(dbRole);
        }
      } catch (_) {
        // Fallback to null
      }
    }

    return null;
  }

  /// Shelf middleware or guard helper to enforce permission
  Handler requirePermission(
    String workspaceId,
    Permission permission,
    Handler innerHandler,
  ) {
    return (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final role = await resolveRole(auth, workspaceId);
      if (role == null) {
        return ApiError.forbidden(
          'User is not an active member of workspace $workspaceId.',
        );
      }

      if (!role.canPerform(permission)) {
        return ApiError.forbidden(
          'Insufficient permissions ($permission required, current role is ${role.name}).',
        );
      }

      // Pass role down in context
      final updatedRequest = request.change(context: {
        'workspaceRole': role,
        'workspaceId': workspaceId,
      });

      return await innerHandler(updatedRequest);
    };
  }

  /// Require minimum role
  Handler requireRole(
    String workspaceId,
    Set<WorkspaceRole> allowedRoles,
    Handler innerHandler,
  ) {
    return (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final role = await resolveRole(auth, workspaceId);
      if (role == null) {
        return ApiError.forbidden(
          'User is not an active member of workspace $workspaceId.',
        );
      }

      if (!allowedRoles.contains(role)) {
        return ApiError.forbidden(
          'Role ${role.name} is not permitted to perform this action.',
        );
      }

      final updatedRequest = request.change(context: {
        'workspaceRole': role,
        'workspaceId': workspaceId,
      });

      return await innerHandler(updatedRequest);
    };
  }
}
