import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';
import '../auth/jwt_service.dart';
import '../db/db_service.dart';
import '../models/api_error.dart';
import '../rbac/rbac_middleware.dart';
import '../rbac/roles.dart';

class WorkspaceRoutes {
  final DbService dbService;
  final RbacGuard rbacGuard;
  final dynamic syncService; // SyncService?

  final Map<String, Map<String, dynamic>> _inMemoryWorkspaces = {};
  final Map<String, Map<String, dynamic>> _inMemoryInvitations = {};
  final Map<String, List<Map<String, dynamic>>> _inMemoryMembers = {};

  WorkspaceRoutes({
    required this.dbService,
    required this.rbacGuard,
    this.syncService,
  });

  Router get router {
    final router = Router();

    // GET /api/v1/workspaces
    router.get('/api/v1/workspaces', (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');

      if (dbService.isAvailable && dbService.pool != null) {
        final results = await dbService.pool!.execute(
          '''
          SELECT w.id, w.name, w.type, w.color, w.description, wm.role, w.created_at
          FROM workspaces w
          JOIN workspace_memberships wm ON w.id = wm.workspace_id
          WHERE wm.user_id = \$1 AND wm.is_active = TRUE AND w.is_archived = FALSE
          ORDER BY w.created_at DESC
          ''',
          parameters: [auth.userId],
        );

        final workspaces = results.map((row) => {
              'id': row[0].toString(),
              'name': row[1].toString(),
              'type': row[2].toString(),
              'color': row[3].toString(),
              'description': row[4]?.toString(),
              'role': row[5].toString(),
              'created_at': row[6]?.toString(),
            }).toList();

        return Response.ok(
          jsonEncode({'workspaces': workspaces}),
          headers: {'content-type': 'application/json'},
        );
      } else {
        // Collect in-memory workspaces user has membership in
        final userWorkspaces = <Map<String, dynamic>>[];
        for (final entry in _inMemoryWorkspaces.entries) {
          final wsId = entry.key;
          final role = rbacGuard.getMembership(wsId, auth.userId);
          if (role != null) {
            final wsCopy = Map<String, dynamic>.from(entry.value);
            wsCopy['role'] = role.name;
            userWorkspaces.add(wsCopy);
          }
        }

        // If none found in _inMemoryWorkspaces, fallback to token claim workspaces
        if (userWorkspaces.isEmpty) {
          final mockList = auth.workspaces.entries.map((e) => {
                'id': e.key,
                'name': 'Primary Workspace',
                'type': 'personal',
                'color': '#0F766E',
                'role': e.value,
                'created_at': DateTime.now().toIso8601String(),
              }).toList();
          return Response.ok(
            jsonEncode({'workspaces': mockList}),
            headers: {'content-type': 'application/json'},
          );
        }

        return Response.ok(
          jsonEncode({'workspaces': userWorkspaces}),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    // POST /api/v1/workspaces
    router.post('/api/v1/workspaces', (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;

      final name = (body['name'] as String?)?.trim() ?? '';
      if (name.isEmpty) {
        return ApiError.badRequest('Workspace name cannot be empty.');
      }

      final type = body['type'] as String? ?? 'personal';
      final color = body['color'] as String? ?? '#0F766E';
      final description = body['description'] as String?;
      final workspaceId = const Uuid().v4();

      if (dbService.isAvailable && dbService.pool != null) {
        await dbService.pool!.runTx((session) async {
          await session.execute(
            '''
            INSERT INTO workspaces (id, name, type, color, description, owner_id)
            VALUES (\$1, \$2, \$3, \$4, \$5, \$6)
            ''',
            parameters: [workspaceId, name, type, color, description, auth.userId],
          );

          await session.execute(
            '''
            INSERT INTO workspace_memberships (workspace_id, user_id, role, accepted_at)
            VALUES (\$1, \$2, 'owner', now())
            ''',
            parameters: [workspaceId, auth.userId],
          );
        });
      }

      // Record in-memory for active session resolution
      rbacGuard.addMembership(workspaceId, auth.userId, WorkspaceRole.owner);
      _inMemoryWorkspaces[workspaceId] = {
        'id': workspaceId,
        'name': name,
        'type': type,
        'color': color,
        'description': description,
        'role': 'owner',
        'created_at': DateTime.now().toIso8601String(),
      };
      _inMemoryMembers.putIfAbsent(workspaceId, () => []).add({
        'id': auth.userId,
        'display_name': auth.email?.split('@').first ?? 'User',
        'email': auth.email ?? 'user@udharbook.app',
        'role': 'owner',
        'is_active': true,
        'accepted_at': DateTime.now().toIso8601String(),
      });

      return Response.ok(
        jsonEncode({
          'id': workspaceId,
          'name': name,
          'type': type,
          'color': color,
          'description': description,
          'role': 'owner',
          'created_at': DateTime.now().toIso8601String(),
        }),
        headers: {'content-type': 'application/json'},
      );
    });

    // POST /api/v1/workspaces/<id>/invitations
    router.post('/api/v1/workspaces/<id>/invitations', (Request request, String id) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');

      // Check permission via RBAC
      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) {
        return ApiError.forbidden('You are not a member of this workspace.');
      }
      if (!role.canPerform(Permission.inviteMembers)) {
        return ApiError.forbidden('Insufficient permissions to invite members (admin+ required).');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      final email = body['email'] as String?;
      final phone = body['phone'] as String?;
      final targetRole = body['role'] as String? ?? 'editor';

      if ((email == null || email.isEmpty) && (phone == null || phone.isEmpty)) {
        return ApiError.badRequest('Either email or phone is required for invitation.');
      }

      final inviteCode = const Uuid().v4().replaceAll('-', '').substring(0, 12);
      final expiresAt = DateTime.now().add(const Duration(days: 7));

      if (dbService.isAvailable && dbService.pool != null) {
        await dbService.pool!.execute(
          '''
          INSERT INTO workspace_invitations 
          (workspace_id, invited_email, invited_phone, invite_code, role, invited_by, expires_at)
          VALUES (\$1, \$2, \$3, \$4, \$5::workspace_role, \$6, \$7)
          ''',
          parameters: [
            id,
            email,
            phone,
            inviteCode,
            targetRole,
            auth.userId,
            expiresAt,
          ],
        );
      }

      _inMemoryInvitations[inviteCode] = {
        'id': const Uuid().v4(),
        'workspace_id': id,
        'role': targetRole,
        'expires_at': expiresAt,
        'accepted_at': null,
        'invited_email': email,
        'invited_phone': phone,
        'invited_by': auth.userId,
      };

      return Response.ok(
        jsonEncode({
          'invite_code': inviteCode,
          'workspace_id': id,
          'role': targetRole,
          'expires_at': expiresAt.toIso8601String(),
          'invited_email': email,
        }),
        headers: {'content-type': 'application/json'},
      );
    });

    // POST /api/v1/invitations/accept
    router.post('/api/v1/invitations/accept', (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      final inviteCode = (body['invite_code'] as String?)?.trim();

      if (inviteCode == null || inviteCode.isEmpty) {
        return ApiError.badRequest('Missing invite_code');
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final inviteResult = await dbService.pool!.execute(
          '''
          SELECT id, workspace_id, role, expires_at, accepted_at
          FROM workspace_invitations
          WHERE invite_code = \$1
          ''',
          parameters: [inviteCode],
        );

        if (inviteResult.isEmpty) {
          return ApiError.notFound('Invalid invitation code.');
        }

        final row = inviteResult.first;
        final invitationId = row[0].toString();
        final workspaceId = row[1].toString();
        final role = row[2].toString();
        final expiresAt = row[3] as DateTime;
        final acceptedAt = row[4];

        if (acceptedAt != null) {
          return ApiError.conflict('Invitation has already been accepted.');
        }

        if (DateTime.now().isAfter(expiresAt)) {
          return ApiError.badRequest('Invitation has expired.');
        }

        await dbService.pool!.runTx((session) async {
          // Add membership
          await session.execute(
            '''
            INSERT INTO workspace_memberships (workspace_id, user_id, role, accepted_at)
            VALUES (\$1, \$2, \$3::workspace_role, now())
            ON CONFLICT (workspace_id, user_id) 
            DO UPDATE SET role = EXCLUDED.role, is_active = TRUE
            ''',
            parameters: [workspaceId, auth.userId, role],
          );

          // Mark invitation accepted
          await session.execute(
            '''
            UPDATE workspace_invitations
            SET accepted_by = \$1, accepted_at = now()
            WHERE id = \$2
            ''',
            parameters: [auth.userId, invitationId],
          );
        });

        return Response.ok(
          jsonEncode({
            'status': 'accepted',
            'workspace_id': workspaceId,
            'role': role,
          }),
          headers: {'content-type': 'application/json'},
        );
      } else {
        final inv = _inMemoryInvitations[inviteCode];
        if (inv == null) {
          return ApiError.notFound('Invalid invitation code.');
        }
        if (inv['accepted_at'] != null) {
          return ApiError.conflict('Invitation has already been accepted.');
        }
        final expiresAt = inv['expires_at'] as DateTime;
        if (DateTime.now().isAfter(expiresAt)) {
          return ApiError.badRequest('Invitation has expired.');
        }

        final wsId = inv['workspace_id'] as String;
        final roleStr = inv['role'] as String;
        final role = WorkspaceRole.fromString(roleStr) ?? WorkspaceRole.editor;

        inv['accepted_at'] = DateTime.now().toIso8601String();
        inv['accepted_by'] = auth.userId;

        rbacGuard.addMembership(wsId, auth.userId, role);
        _inMemoryMembers.putIfAbsent(wsId, () => []).add({
          'id': auth.userId,
          'display_name': auth.email?.split('@').first ?? 'User',
          'email': auth.email ?? 'user@udharbook.app',
          'role': roleStr,
          'is_active': true,
          'accepted_at': DateTime.now().toIso8601String(),
        });

        return Response.ok(
          jsonEncode({
            'status': 'accepted',
            'workspace_id': wsId,
            'role': roleStr,
          }),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    // GET /api/v1/workspaces/<id>/members
    router.get('/api/v1/workspaces/<id>/members', (Request request, String id) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.viewWorkspace)) {
        return ApiError.forbidden('Insufficient permissions to view workspace.');
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final results = await dbService.pool!.execute(
          '''
          SELECT u.id, u.display_name, u.email, wm.role, wm.is_active, wm.accepted_at
          FROM workspace_memberships wm
          JOIN users u ON wm.user_id = u.id
          WHERE wm.workspace_id = \$1 AND wm.is_active = TRUE
          ORDER BY (wm.role = 'owner') DESC, wm.created_at ASC
          ''',
          parameters: [id],
        );

        final members = results.map((row) => {
              'id': row[0].toString(),
              'display_name': row[1].toString(),
              'email': row[2]?.toString(),
              'role': row[3].toString(),
              'is_active': row[4] == true,
              'accepted_at': row[5]?.toString(),
            }).toList();

        return Response.ok(
          jsonEncode({'workspace_id': id, 'members': members}),
          headers: {'content-type': 'application/json'},
        );
      } else {
        final members = _inMemoryMembers[id];
        if (members != null && members.isNotEmpty) {
          return Response.ok(
            jsonEncode({'workspace_id': id, 'members': members}),
            headers: {'content-type': 'application/json'},
          );
        }
        final currentRole = auth.workspaces[id] ?? 'owner';
        return Response.ok(
          jsonEncode({
            'workspace_id': id,
            'members': [
              {
                'id': auth.userId,
                'display_name': auth.email?.split('@').first ?? 'User',
                'email': auth.email ?? 'user@udharbook.app',
                'role': currentRole,
                'is_active': true,
              },
            ],
          }),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    // GET /api/v1/workspaces/<id>/audit-log
    router.get('/api/v1/workspaces/<id>/audit-log', (Request request, String id) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');

      // RBAC check: only owner and admin can view audit logs
      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.viewAuditLog)) {
        return ApiError.forbidden('Insufficient permissions to view audit log.');
      }

      final limit = int.tryParse(request.url.queryParameters['limit'] ?? '50')?.clamp(1, 200) ?? 50;
      final offset = int.tryParse(request.url.queryParameters['offset'] ?? '0')?.clamp(0, 100000) ?? 0;
      final tableFilter = request.url.queryParameters['table_name'];
      final actionFilter = request.url.queryParameters['action'];

      if (dbService.isAvailable && dbService.pool != null) {
        var query = '''
          SELECT id, table_name, record_id, action, old_data, new_data, changed_by, client_ip, created_at
          FROM audit_log
          WHERE workspace_id = \$1
        ''';
        final params = <dynamic>[id];

        if (tableFilter != null && tableFilter.isNotEmpty) {
          params.add(tableFilter);
          query += ' AND table_name = \$${params.length}';
        }
        if (actionFilter != null && actionFilter.isNotEmpty) {
          params.add(actionFilter);
          query += ' AND action = \$${params.length}';
        }

        query += ' ORDER BY created_at DESC LIMIT \$${params.length + 1} OFFSET \$${params.length + 2}';
        params.addAll([limit, offset]);

        final results = await dbService.pool!.execute(query, parameters: params);

        final entries = results.map((row) => {
              'id': row[0].toString(),
              'table_name': row[1].toString(),
              'record_id': row[2].toString(),
              'action': row[3].toString(),
              'old_data': row[4],
              'new_data': row[5],
              'changed_by': row[6]?.toString(),
              'client_ip': row[7]?.toString(),
              'created_at': row[8]?.toString(),
            }).toList();

        return Response.ok(
          jsonEncode({
            'workspace_id': id,
            'limit': limit,
            'offset': offset,
            'count': entries.length,
            'entries': entries,
          }),
          headers: {'content-type': 'application/json'},
        );
      } else {
        if (syncService != null) {
          final entries = syncService.getAuditLog(
            workspaceId: id,
            tableName: tableFilter,
            action: actionFilter,
            limit: limit,
            offset: offset,
          );
          return Response.ok(
            jsonEncode({
              'workspace_id': id,
              'limit': limit,
              'offset': offset,
              'count': entries.length,
              'entries': entries,
            }),
            headers: {'content-type': 'application/json'},
          );
        }

        return Response.ok(
          jsonEncode({
            'workspace_id': id,
            'limit': limit,
            'offset': offset,
            'count': 0,
            'entries': [],
          }),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    return router;
  }
}
