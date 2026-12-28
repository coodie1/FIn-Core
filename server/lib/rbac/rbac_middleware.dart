import 'package:shelf/shelf.dart';

import '../auth/jwt_service.dart';
import '../db/db_service.dart';
import '../models/api_error.dart';
import '../validation/validator.dart';
import 'roles.dart';

typedef RoleResolver = Future<WorkspaceRole?> Function(
  String userId,
  String workspaceId,
);

/// Distinguishes confirmed non-membership from account deactivation and
/// transient authorization unavailability so clients never infer permanent
/// workspace revocation from outages or action-level denials.
enum RoleResolutionStatus {
  authorized,
  revoked,
  notMember,
  userDeactivated,
  unavailable,
}

class RoleResolutionResult {
  final RoleResolutionStatus status;
  final WorkspaceRole? role;

  const RoleResolutionResult._(this.status, [this.role]);

  const RoleResolutionResult.authorized(WorkspaceRole role)
      : this._(RoleResolutionStatus.authorized, role);

  const RoleResolutionResult.revoked()
      : this._(RoleResolutionStatus.revoked);

  const RoleResolutionResult.notMember()
      : this._(RoleResolutionStatus.notMember);

  const RoleResolutionResult.userDeactivated()
      : this._(RoleResolutionStatus.userDeactivated);

  const RoleResolutionResult.unavailable()
      : this._(RoleResolutionStatus.unavailable);
}

class RbacGuard {
  final DbService? dbService;
  final RoleResolver? customResolver;
  final Map<String, Map<String, WorkspaceRole>> _inMemoryMemberships = {};
  final Set<String> _revokedMemberships = {};
  final Set<String> _deactivatedUsers = {};

  RbacGuard({this.dbService, this.customResolver});

  void markUserDeactivated(String userId) {
    _deactivatedUsers.add(userId);
  }

  void reactivateUser(String userId) {
    _deactivatedUsers.remove(userId);
  }

  bool isUserDeactivated(String userId) {
    return _deactivatedUsers.contains(userId);
  }

  void addMembership(String workspaceId, String userId, WorkspaceRole role) {
    _revokedMemberships.remove('$workspaceId:$userId');
    _inMemoryMemberships.putIfAbsent(workspaceId, () => {})[userId] = role;
  }

  void removeMembership(String workspaceId, String userId) {
    _inMemoryMemberships[workspaceId]?.remove(userId);
    _revokedMemberships.add('$workspaceId:$userId');
  }

  void revokeMembership(String workspaceId, String userId) {
    removeMembership(workspaceId, userId);
  }

  bool isRevoked(String workspaceId, String userId) {
    return _revokedMemberships.contains('$workspaceId:$userId');
  }

  WorkspaceRole? getMembership(String workspaceId, String userId) {
    if (isRevoked(workspaceId, userId)) {
      return null;
    }
    return _inMemoryMemberships[workspaceId]?[userId];
  }

  /// Resolve user's role in a workspace with authoritative failure classification.
  Future<RoleResolutionResult> resolveRoleDetailed(
    JwtUserClaims auth,
    String workspaceId,
  ) async {
    // 0. Deactivated users immediately lose workspace authorization.
    if (isUserDeactivated(auth.userId)) {
      return const RoleResolutionResult.userDeactivated();
    }

    // 1. Check custom resolver if provided (e.g. for testing)
    if (customResolver != null) {
      final role = await customResolver!(auth.userId, workspaceId);
      return role != null
          ? RoleResolutionResult.authorized(role)
          : const RoleResolutionResult.notMember();
    }

    // 2. Authoritative database verification (when DB is available)
    if (dbService != null &&
        dbService!.isAvailable &&
        dbService!.pool != null) {
      if (!Validator.isValidUuid(workspaceId) ||
          !Validator.isValidUuid(auth.userId)) {
        return const RoleResolutionResult.notMember();
      }

      try {
        final result = await dbService!.withUserContext(auth.userId, (
          session,
        ) async {
          return await session.execute(
            r'''
            SELECT
              (public.current_app_user_id() = $2::uuid) AS ctx_matches,
              (SELECT u.is_active FROM public.users u WHERE u.id = $2::uuid) AS user_is_active,
              (SELECT wm.is_active
                 FROM public.workspace_memberships wm
                WHERE wm.workspace_id = $1::uuid
                  AND wm.user_id = $2::uuid) AS member_is_active,
              (SELECT wm.role::text
                 FROM public.workspace_memberships wm
                WHERE wm.workspace_id = $1::uuid
                  AND wm.user_id = $2::uuid
                  AND wm.is_active IS TRUE) AS member_role
            ''',
            parameters: [workspaceId, auth.userId],
          );
        });
        if (result.isEmpty) {
          return const RoleResolutionResult.unavailable();
        }
        final row = result.first;
        final ctxMatches = row[0] == true;
        if (!ctxMatches) {
          // Never misclassify missing/mismatched RLS context as revocation.
          return const RoleResolutionResult.unavailable();
        }
        final userIsActive = row[1];
        if (userIsActive != true) {
          // Deactivated user (false) or NULL is_active must fail closed as
          // account denial, never as confirmed workspace revocation.
          return const RoleResolutionResult.userDeactivated();
        }
        final memberIsActive = row[2];
        final dbRole = row[3]?.toString();
        if (memberIsActive == true) {
          final parsed = WorkspaceRole.fromString(dbRole);
          return parsed != null
              ? RoleResolutionResult.authorized(parsed)
              : const RoleResolutionResult.notMember();
        }
        if (memberIsActive == false) {
          // Authoritative soft revocation (UPDATE workspace_memberships SET is_active = FALSE).
          return const RoleResolutionResult.revoked();
        }
        // Active user with no visible membership row (never-a-member or ambiguous absence).
        return const RoleResolutionResult.notMember();
      } catch (_) {
        // Distinguish transient DB query errors from confirmed non-membership.
        return const RoleResolutionResult.unavailable();
      }
    }

    // 3. Fail closed in production when PostgreSQL is unavailable (never fall back
    // to in-memory memberships or unverified JWT workspace claims).
    if (dbService != null && dbService!.isProduction) {
      return const RoleResolutionResult.unavailable();
    }

    // 4. In-memory / fallback mode (development/test only when database is not available)
    if (isRevoked(workspaceId, auth.userId)) {
      return const RoleResolutionResult.revoked();
    }

    if (_inMemoryMemberships.containsKey(workspaceId)) {
      final role = _inMemoryMemberships[workspaceId]?[auth.userId];
      return role != null
          ? RoleResolutionResult.authorized(role)
          : const RoleResolutionResult.notMember();
    }

    // 5. Fallback to JWT claims only for untracked mock workspaces
    final roleStr = auth.workspaces[workspaceId];
    if (roleStr != null) {
      final role = WorkspaceRole.fromString(roleStr);
      if (role != null) return RoleResolutionResult.authorized(role);
    }

    return const RoleResolutionResult.notMember();
  }

  /// Resolve user's role in a workspace
  Future<WorkspaceRole?> resolveRole(
    JwtUserClaims auth,
    String workspaceId,
  ) async {
    final result = await resolveRoleDetailed(auth, workspaceId);
    return result.role;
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

      if (customResolver == null &&
          dbService != null &&
          dbService!.isProduction &&
          !dbService!.isReady) {
        return ApiError.serviceUnavailable(
          'Database persistence is unavailable.',
        );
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
      final updatedRequest = request.change(
        context: {'workspaceRole': role, 'workspaceId': workspaceId},
      );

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

      if (customResolver == null &&
          dbService != null &&
          dbService!.isProduction &&
          !dbService!.isReady) {
        return ApiError.serviceUnavailable(
          'Database persistence is unavailable.',
        );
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

      final updatedRequest = request.change(
        context: {'workspaceRole': role, 'workspaceId': workspaceId},
      );

      return await innerHandler(updatedRequest);
    };
  }
}
