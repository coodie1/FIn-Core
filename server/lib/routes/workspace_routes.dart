import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

import '../audit/audit_service.dart';
import '../auth/jwt_service.dart';
import '../db/db_service.dart';
import '../models/api_error.dart';
import '../rbac/rbac_middleware.dart';
import '../rbac/roles.dart';
import '../sync/sync_service.dart';

class WorkspaceRoutes {
  final DbService dbService;
  final RbacGuard rbacGuard;
  final dynamic syncService; // SyncService?
  final AuditService auditService;

  final Map<String, Map<String, dynamic>> _inMemoryWorkspaces = {};
  final Map<String, Map<String, dynamic>> _inMemoryInvitations = {};
  final Map<String, List<Map<String, dynamic>>> _inMemoryMembers = {};

  Map<String, Map<String, dynamic>> get inMemoryInvitations => _inMemoryInvitations;
  Map<String, Map<String, dynamic>> get inMemoryWorkspaces => _inMemoryWorkspaces;
  Map<String, List<Map<String, dynamic>>> get inMemoryMembers => _inMemoryMembers;

  WorkspaceRoutes({
    required this.dbService,
    required this.rbacGuard,
    this.syncService,
    AuditService? auditService,
  }) : auditService = auditService ??
            AuditService(
              dbService: dbService,
              syncService: syncService is SyncService ? syncService : null,
            );

  Router get router {
    final router = Router();

    // GET /api/v1/workspaces
    router.get('/api/v1/workspaces', (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final workspaces = await dbService.withUserContext(auth.userId, (
            session,
          ) async {
            final results = await session.execute(
              '''
              SELECT w.id, w.name, w.type, w.color, w.description, wm.role::text, w.created_at
              FROM workspaces w
              JOIN workspace_memberships wm ON w.id = wm.workspace_id
              WHERE wm.user_id = \$1::uuid AND wm.is_active = TRUE AND w.is_archived = FALSE
              ORDER BY w.created_at DESC
              ''',
              parameters: [auth.userId],
            );

            return results
                .map(
                  (row) => {
                    'id': row[0].toString(),
                    'name': row[1].toString(),
                    'type': row[2].toString(),
                    'color': row[3].toString(),
                    'description': row[4]?.toString(),
                    'role': row[5].toString(),
                    'created_at': row[6]?.toString(),
                  },
                )
                .toList();
          });

          return Response.ok(
            jsonEncode({'workspaces': workspaces}),
            headers: {'content-type': 'application/json'},
          );
        } catch (_) {
          return ApiError.internal('Failed to retrieve workspaces.');
        }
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

        // If none found in _inMemoryWorkspaces, fallback to token claim workspaces if not revoked
        if (userWorkspaces.isEmpty) {
          final mockList = auth.workspaces.entries
              .where((e) => !rbacGuard.isRevoked(e.key, auth.userId))
              .map(
                (e) => {
                  'id': e.key,
                  'name': 'Primary Workspace',
                  'type': 'personal',
                  'color': '#0F766E',
                  'role': e.value,
                  'created_at': DateTime.now().toIso8601String(),
                },
              )
              .toList();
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
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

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
            parameters: [
              workspaceId,
              name,
              type,
              color,
              description,
              auth.userId,
            ],
          );

          await session.execute(
            '''
            INSERT INTO workspace_memberships (workspace_id, user_id, role, accepted_at)
            VALUES (\$1, \$2, 'owner', now())
            ''',
            parameters: [workspaceId, auth.userId],
          );

          await auditService.record(
            workspaceId: workspaceId,
            entityType: 'workspace',
            entityId: workspaceId,
            action: 'CREATE',
            actorId: auth.userId,
            actorIp: AuditService.extractClientIp(request),
            actorUserAgent: AuditService.extractUserAgent(request),
            snapshot: {
              'id': workspaceId,
              'name': name,
              'type': type,
              'color': color,
              'description': description,
              'owner_id': auth.userId,
            },
            session: session,
          );
        });
      } else {
        await auditService.record(
          workspaceId: workspaceId,
          entityType: 'workspace',
          entityId: workspaceId,
          action: 'CREATE',
          actorId: auth.userId,
          actorIp: AuditService.extractClientIp(request),
          actorUserAgent: AuditService.extractUserAgent(request),
          snapshot: {
            'id': workspaceId,
            'name': name,
            'type': type,
            'color': color,
            'description': description,
            'owner_id': auth.userId,
          },
        );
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
    router.post('/api/v1/workspaces/<id>/invitations', (
      Request request,
      String id,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      // Check permission via RBAC
      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) {
        return ApiError.forbidden('You are not a member of this workspace.');
      }
      if (!role.canPerform(Permission.inviteMembers)) {
        return ApiError.forbidden(
          'Insufficient permissions to invite members (admin+ required).',
        );
      }

      final String bodyStr;
      try {
        bodyStr = await request.readAsString();
      } catch (_) {
        return ApiError.badRequest('Failed to read request body.');
      }

      final Map<String, dynamic> body;
      try {
        final decoded = jsonDecode(bodyStr);
        if (decoded is! Map<String, dynamic>) {
          return ApiError.badRequest('Expected JSON object body.');
        }
        body = decoded;
      } catch (_) {
        return ApiError.badRequest('Malformed JSON body.');
      }

      final rawEmail = body['email'] as String?;
      final rawPhone = body['phone'] as String?;
      final email = (rawEmail != null && rawEmail.trim().isNotEmpty)
          ? rawEmail.trim().toLowerCase()
          : null;
      final phone = (rawPhone != null && rawPhone.trim().isNotEmpty)
          ? rawPhone.trim()
          : null;
      final rawRole = body['role'] as String? ?? 'editor';
      final targetRole = WorkspaceRole.fromString(rawRole);

      if (targetRole == null) {
        return ApiError.badRequest('Invalid workspace role: $rawRole.');
      }

      // Prohibit privileged roles (owner, admin)
      if (targetRole.isPrivileged) {
        return ApiError.forbidden(
          'Privileged roles (owner, admin) cannot be granted via invitations.',
        );
      }

      if (!targetRole.canBeAssignedViaInvitation) {
        return ApiError.badRequest(
          'Role not allowed for invitations. Only editor and viewer can be assigned.',
        );
      }

      if (email == null && phone == null) {
        return ApiError.badRequest(
          'Either email or phone is required for invitation.',
        );
      }

      final invitationId = const Uuid().v4();
      final inviteCode = const Uuid().v4().replaceAll('-', '').substring(0, 12);
      final expiresAt = DateTime.now().add(const Duration(days: 7));

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          await dbService.withUserContext(auth.userId, (session) async {
            await session.execute(
              '''
              INSERT INTO workspace_invitations 
              (id, workspace_id, invited_email, invited_phone, invite_code, role, invited_by, expires_at)
              VALUES (\$1::uuid, \$2::uuid, \$3, \$4, \$5, \$6::workspace_role, \$7::uuid, \$8)
              ''',
              parameters: [
                invitationId,
                id,
                email,
                phone,
                inviteCode,
                targetRole.name,
                auth.userId,
                expiresAt,
              ],
            );

            await auditService.record(
              workspaceId: id,
              entityType: 'workspace_invitation',
              entityId: invitationId,
              action: 'CREATE',
              actorId: auth.userId,
              actorIp: AuditService.extractClientIp(request),
              actorUserAgent: AuditService.extractUserAgent(request),
              snapshot: {
                'id': invitationId,
                'workspace_id': id,
                'role': targetRole.name,
                'invited_email': email,
                'invited_phone': phone,
                'expires_at': expiresAt.toIso8601String(),
              },
              session: session,
            );
          });
        } catch (e) {
          stderr.writeln('[WorkspaceRoutes] Error creating invitation in DB: $e');
          return ApiError.internal('Failed to create invitation record.');
        }
      } else {
        await auditService.record(
          workspaceId: id,
          entityType: 'workspace_invitation',
          entityId: invitationId,
          action: 'CREATE',
          actorId: auth.userId,
          actorIp: AuditService.extractClientIp(request),
          actorUserAgent: AuditService.extractUserAgent(request),
          snapshot: {
            'id': invitationId,
            'workspace_id': id,
            'role': targetRole.name,
            'invited_email': email,
            'invited_phone': phone,
            'expires_at': expiresAt.toIso8601String(),
          },
        );
      }

      _inMemoryInvitations[inviteCode] = {
        'id': invitationId,
        'workspace_id': id,
        'role': targetRole.name,
        'expires_at': expiresAt,
        'accepted_at': null,
        'revoked_at': null,
        'invited_email': email,
        'invited_phone': phone,
        'invited_by': auth.userId,
      };

      return Response.ok(
        jsonEncode({
          'id': invitationId,
          'invite_code': inviteCode,
          'workspace_id': id,
          'role': targetRole.name,
          'expires_at': expiresAt.toIso8601String(),
          'invited_email': email,
          'invited_phone': phone,
        }),
        headers: {'content-type': 'application/json'},
      );
    });

    // POST /api/v1/invitations/accept
    router.post('/api/v1/invitations/accept', (Request request) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final String bodyStr;
      try {
        bodyStr = await request.readAsString();
      } catch (_) {
        return ApiError.badRequest('Failed to read request body.');
      }

      final Map<String, dynamic> body;
      try {
        final decoded = jsonDecode(bodyStr);
        if (decoded is! Map<String, dynamic>) {
          return ApiError.badRequest('Expected JSON object.');
        }
        body = decoded;
      } catch (_) {
        return ApiError.badRequest('Malformed JSON body.');
      }

      final inviteCode = (body['invite_code'] as String?)?.trim();
      if (inviteCode == null || inviteCode.isEmpty) {
        return ApiError.badRequest('Missing invite_code');
      }

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final result = await dbService.withUserContext(auth.userId, (
            session,
          ) async {
            // 1. Lock and fetch invitation row atomically
            final inviteResult = await session.execute(
              '''
              SELECT id, workspace_id, role::text, expires_at, accepted_at, revoked_at, invited_email, invited_phone
              FROM workspace_invitations
              WHERE invite_code = \$1
              FOR UPDATE
              ''',
              parameters: [inviteCode],
            );

            if (inviteResult.isEmpty) {
              throw _InvitationException(404, 'Invalid invitation code.');
            }

            final row = inviteResult.first;
            final invitationId = row[0].toString();
            final workspaceId = row[1].toString();
            final roleStr = row[2].toString();
            final expiresAt = row[3] as DateTime;
            final acceptedAt = row[4];
            final revokedAt = row[5];
            final invitedEmail = (row[6] as String?)?.trim().toLowerCase();
            final invitedPhone = (row[7] as String?)?.trim();

            if (revokedAt != null) {
              throw _InvitationException(400, 'Invitation has been revoked.');
            }

            if (acceptedAt != null) {
              throw _InvitationException(409, 'Invitation has already been accepted.');
            }

            if (DateTime.now().isAfter(expiresAt)) {
              throw _InvitationException(400, 'Invitation has expired.');
            }

            // Role governance check: ensure role is allowed and not privileged
            final role = WorkspaceRole.fromString(roleStr);
            if (role == null || role.isPrivileged || !role.canBeAssignedViaInvitation) {
              throw _InvitationException(
                403,
                'Privileged or invalid roles cannot be accepted via invitations.',
              );
            }

            // 2. Fetch authenticated user's verified identity from users table
            final userResult = await session.execute(
              'SELECT email, phone FROM users WHERE id = \$1',
              parameters: [auth.userId],
            );

            String? dbEmail;
            String? dbPhone;
            if (userResult.isNotEmpty) {
              dbEmail = (userResult.first[0] as String?)?.trim().toLowerCase();
              dbPhone = (userResult.first[1] as String?)?.trim();
            }
            final userEmail = dbEmail ?? auth.email?.trim().toLowerCase();
            final userPhone = dbPhone;

            // 3. Recipient identity verification
            if ((invitedEmail == null || invitedEmail.isEmpty) &&
                (invitedPhone == null || invitedPhone.isEmpty)) {
              throw _InvitationException(
                403,
                'Invitation lacks verified recipient binding.',
              );
            }

            bool matched = false;
            if (invitedEmail != null && invitedEmail.isNotEmpty) {
              if (userEmail != null && userEmail == invitedEmail) {
                matched = true;
              }
            }
            if (!matched && invitedPhone != null && invitedPhone.isNotEmpty) {
              if (userPhone != null && userPhone == invitedPhone) {
                matched = true;
              }
            }

            if (!matched) {
              throw _InvitationException(
                403,
                'Invitation recipient mismatch: authenticated user does not match the invited recipient.',
              );
            }

            // 4. Atomic conditional update of workspace_invitations
            final updateResult = await session.execute(
              '''
              UPDATE workspace_invitations
              SET accepted_by = \$1, accepted_at = now()
              WHERE id = \$2 AND accepted_at IS NULL AND revoked_at IS NULL
              RETURNING id
              ''',
              parameters: [auth.userId, invitationId],
            );

            if (updateResult.isEmpty) {
              throw _InvitationException(
                409,
                'Invitation was concurrently accepted or revoked.',
              );
            }

            // 5. Add or activate membership
            await session.execute(
              '''
              INSERT INTO workspace_memberships (workspace_id, user_id, role, accepted_at)
              VALUES (\$1, \$2, \$3::workspace_role, now())
              ON CONFLICT (workspace_id, user_id) 
              DO UPDATE SET role = EXCLUDED.role, is_active = TRUE, accepted_at = now()
              ''',
              parameters: [workspaceId, auth.userId, role.name],
            );

            // Record audit for invitation acceptance (UPDATE)
            await auditService.record(
              workspaceId: workspaceId,
              entityType: 'workspace_invitation',
              entityId: invitationId,
              action: 'UPDATE',
              actorId: auth.userId,
              actorIp: AuditService.extractClientIp(request),
              actorUserAgent: AuditService.extractUserAgent(request),
              changes: {'status': 'pending'},
              snapshot: {
                'id': invitationId,
                'status': 'accepted',
                'accepted_by': auth.userId,
              },
              session: session,
            );

            // Record audit for membership creation/activation (CREATE)
            await auditService.record(
              workspaceId: workspaceId,
              entityType: 'workspace_membership',
              entityId: auth.userId,
              action: 'CREATE',
              actorId: auth.userId,
              actorIp: AuditService.extractClientIp(request),
              actorUserAgent: AuditService.extractUserAgent(request),
              snapshot: {
                'workspace_id': workspaceId,
                'user_id': auth.userId,
                'role': role.name,
              },
              session: session,
            );

            return {
              'workspace_id': workspaceId,
              'role': role.name,
            };
          });

          return Response.ok(
            jsonEncode({
              'status': 'accepted',
              'workspace_id': result['workspace_id'],
              'role': result['role'],
            }),
            headers: {'content-type': 'application/json'},
          );
        } on _InvitationException catch (e) {
          switch (e.statusCode) {
            case 400:
              return ApiError.badRequest(e.message);
            case 403:
              return ApiError.forbidden(e.message);
            case 404:
              return ApiError.notFound(e.message);
            case 409:
              return ApiError.conflict(e.message);
            default:
              return ApiError.badRequest(e.message);
          }
        } catch (e, st) {
          stderr.writeln('[WorkspaceRoutes] Error accepting invitation: $e\n$st');
          return ApiError.internal('Failed to process invitation acceptance.');
        }
      } else {
        // In-memory fallback
        final inv = _inMemoryInvitations[inviteCode];
        if (inv == null) {
          return ApiError.notFound('Invalid invitation code.');
        }
        if (inv['revoked_at'] != null) {
          return ApiError.badRequest('Invitation has been revoked.');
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
        final role = WorkspaceRole.fromString(roleStr);
        if (role == null || role.isPrivileged || !role.canBeAssignedViaInvitation) {
          return ApiError.forbidden(
            'Privileged or invalid roles cannot be accepted via invitations.',
          );
        }

        final userEmail = auth.email?.trim().toLowerCase();
        final invitedEmail = (inv['invited_email'] as String?)?.trim().toLowerCase();
        final invitedPhone = (inv['invited_phone'] as String?)?.trim();

        if ((invitedEmail == null || invitedEmail.isEmpty) &&
            (invitedPhone == null || invitedPhone.isEmpty)) {
          return ApiError.forbidden('Invitation lacks verified recipient binding.');
        }

        bool matched = false;
        if (invitedEmail != null && invitedEmail.isNotEmpty) {
          if (userEmail != null && userEmail == invitedEmail) {
            matched = true;
          }
        }
        if (!matched) {
          return ApiError.forbidden(
            'Invitation recipient mismatch: authenticated user does not match the invited recipient.',
          );
        }

        inv['accepted_at'] = DateTime.now().toIso8601String();
        inv['accepted_by'] = auth.userId;

        rbacGuard.addMembership(wsId, auth.userId, role);
        _inMemoryMembers.putIfAbsent(wsId, () => []).add({
          'id': auth.userId,
          'display_name': auth.email?.split('@').first ?? 'User',
          'email': auth.email ?? 'user@udharbook.app',
          'role': role.name,
          'is_active': true,
          'accepted_at': DateTime.now().toIso8601String(),
        });

        await auditService.record(
          workspaceId: wsId,
          entityType: 'workspace_invitation',
          entityId: inv['id'],
          action: 'UPDATE',
          actorId: auth.userId,
          actorIp: AuditService.extractClientIp(request),
          actorUserAgent: AuditService.extractUserAgent(request),
          changes: {'status': 'pending'},
          snapshot: {
            'id': inv['id'],
            'status': 'accepted',
            'accepted_by': auth.userId,
          },
        );

        await auditService.record(
          workspaceId: wsId,
          entityType: 'workspace_membership',
          entityId: auth.userId,
          action: 'CREATE',
          actorId: auth.userId,
          actorIp: AuditService.extractClientIp(request),
          actorUserAgent: AuditService.extractUserAgent(request),
          snapshot: {
            'workspace_id': wsId,
            'user_id': auth.userId,
            'role': role.name,
          },
        );

        return Response.ok(
          jsonEncode({
            'status': 'accepted',
            'workspace_id': wsId,
            'role': role.name,
          }),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    // DELETE /api/v1/workspaces/<id>/invitations/<invitationId>
    router.delete('/api/v1/workspaces/<id>/invitations/<invitationId>', (
      Request request,
      String id,
      String invitationId,
    ) async {
      return _revokeInvitation(request, id, invitationId);
    });

    // POST /api/v1/workspaces/<id>/invitations/<invitationId>/revoke
    router.post('/api/v1/workspaces/<id>/invitations/<invitationId>/revoke', (
      Request request,
      String id,
      String invitationId,
    ) async {
      return _revokeInvitation(request, id, invitationId);
    });

    // GET /api/v1/workspaces/<id>/invitations
    router.get('/api/v1/workspaces/<id>/invitations', (
      Request request,
      String id,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) {
        return ApiError.forbidden('You are not a member of this workspace.');
      }
      if (!role.canPerform(Permission.inviteMembers)) {
        return ApiError.forbidden(
          'Insufficient permissions to view invitations (admin+ required).',
        );
      }

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final results = await dbService.withUserContext(auth.userId, (session) async {
            return await session.execute(
              '''
              SELECT id, invite_code, role::text, invited_email, invited_phone, expires_at, accepted_at, revoked_at, created_at
              FROM workspace_invitations
              WHERE workspace_id = \$1::uuid
              ORDER BY created_at DESC
              ''',
              parameters: [id],
            );
          });

          final list = results.map((row) => {
            'id': row[0].toString(),
            'invite_code': row[1].toString(),
            'role': row[2].toString(),
            'invited_email': row[3],
            'invited_phone': row[4],
            'expires_at': (row[5] as DateTime).toIso8601String(),
            'accepted_at': (row[6] as DateTime?)?.toIso8601String(),
            'revoked_at': (row[7] as DateTime?)?.toIso8601String(),
            'created_at': (row[8] as DateTime?)?.toIso8601String(),
          }).toList();

          return Response.ok(
            jsonEncode({'invitations': list}),
            headers: {'content-type': 'application/json'},
          );
        } catch (e) {
          stderr.writeln('[WorkspaceRoutes] Error fetching invitations: $e');
          return ApiError.internal('Failed to fetch invitations.');
        }
      } else {
        final list = _inMemoryInvitations.values
            .where((inv) => inv['workspace_id'] == id)
            .map((inv) => {
                  'id': inv['id'],
                  'invite_code': _inMemoryInvitations.entries
                      .firstWhere((e) => e.value == inv)
                      .key,
                  'role': inv['role'],
                  'invited_email': inv['invited_email'],
                  'invited_phone': inv['invited_phone'],
                  'expires_at': (inv['expires_at'] is DateTime)
                      ? (inv['expires_at'] as DateTime).toIso8601String()
                      : inv['expires_at'],
                  'accepted_at': inv['accepted_at'],
                  'revoked_at': inv['revoked_at'],
                })
            .toList();

        return Response.ok(
          jsonEncode({'invitations': list}),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    // GET /api/v1/workspaces/<id>/members
    router.get('/api/v1/workspaces/<id>/members', (
      Request request,
      String id,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.viewWorkspace)) {
        return ApiError.forbidden(
          'Insufficient permissions to view workspace.',
        );
      }

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final members = await dbService.withUserContext(auth.userId, (
            session,
          ) async {
            final results = await session.execute(
              '''
              SELECT u.id, u.display_name, u.email, wm.role::text, wm.is_active, wm.accepted_at
              FROM workspace_memberships wm
              JOIN users u ON wm.user_id = u.id
              WHERE wm.workspace_id = \$1::uuid AND wm.is_active = TRUE
              ORDER BY (wm.role = 'owner') DESC, wm.created_at ASC
              ''',
              parameters: [id],
            );

            return results
                .map(
                  (row) => {
                    'id': row[0].toString(),
                    'display_name': row[1].toString(),
                    'email': row[2]?.toString(),
                    'role': row[3].toString(),
                    'is_active': row[4] == true,
                    'accepted_at': row[5]?.toString(),
                  },
                )
                .toList();
          });

          return Response.ok(
            jsonEncode({'workspace_id': id, 'members': members}),
            headers: {'content-type': 'application/json'},
          );
        } catch (_) {
          return ApiError.internal('Failed to retrieve workspace members.');
        }
      } else {
        final members = _inMemoryMembers[id];
        if (members != null && members.isNotEmpty) {
          final activeMembers = members.where((m) {
            final mId = m['id']?.toString() ?? '';
            return !rbacGuard.isRevoked(id, mId) && m['is_active'] != false;
          }).toList();

          return Response.ok(
            jsonEncode({'workspace_id': id, 'members': activeMembers}),
            headers: {'content-type': 'application/json'},
          );
        }
        if (rbacGuard.isRevoked(id, auth.userId)) {
          return Response.ok(
            jsonEncode({'workspace_id': id, 'members': []}),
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

    // DELETE /api/v1/workspaces/<id>/members/<memberId>
    router.delete('/api/v1/workspaces/<id>/members/<memberId>', (
      Request request,
      String id,
      String memberId,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) {
        return ApiError.forbidden('You are not a member of this workspace.');
      }
      if (!role.canPerform(Permission.removeMembers)) {
        return ApiError.forbidden(
          'Insufficient permissions to remove members (admin+ required).',
        );
      }

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final removalResult = await dbService.withUserContext(auth.userId, (
            session,
          ) async {
            final targetQuery = await session.execute(
              '''
              SELECT role::text, is_active FROM workspace_memberships
              WHERE workspace_id = \$1::uuid AND user_id = \$2::uuid
              ''',
              parameters: [id, memberId],
            );

            if (targetQuery.isEmpty || targetQuery.first[1] == false) {
              return 'not_found';
            }

            final targetRoleStr = targetQuery.first[0]?.toString();
            if (targetRoleStr == 'owner') {
              return 'cannot_remove_owner';
            }

            if (role == WorkspaceRole.admin &&
                targetRoleStr == 'admin' &&
                memberId != auth.userId) {
              return 'admin_cannot_remove_admin';
            }

            await session.execute(
              '''
              UPDATE workspace_memberships
              SET is_active = FALSE
              WHERE workspace_id = \$1::uuid AND user_id = \$2::uuid
              ''',
              parameters: [id, memberId],
            );

            await auditService.record(
              workspaceId: id,
              entityType: 'workspace_membership',
              entityId: memberId,
              action: 'DELETE',
              actorId: auth.userId,
              actorIp: AuditService.extractClientIp(request),
              actorUserAgent: AuditService.extractUserAgent(request),
              changes: {'is_active': true, 'role': targetRoleStr},
              snapshot: {'is_active': false, 'user_id': memberId},
              session: session,
            );

            return 'removed';
          });

          if (removalResult == 'not_found') {
            return ApiError.notFound('Member not found or already inactive.');
          }
          if (removalResult == 'cannot_remove_owner') {
            return ApiError.forbidden('Cannot remove the workspace owner.');
          }
          if (removalResult == 'admin_cannot_remove_admin') {
            return ApiError.forbidden('Admins cannot remove other admins.');
          }

          rbacGuard.removeMembership(id, memberId);
          _inMemoryMembers[id]?.removeWhere((m) => m['id'] == memberId);

          return Response.ok(
            jsonEncode({
              'status': 'removed',
              'workspace_id': id,
              'member_id': memberId,
            }),
            headers: {'content-type': 'application/json'},
          );
        } catch (_) {
          return ApiError.internal('Failed to remove member.');
        }
      } else {
        final members = _inMemoryMembers[id];
        final targetMember = members?.cast<Map<String, dynamic>?>().firstWhere(
          (m) => m?['id'] == memberId,
          orElse: () => null,
        );
        final targetRole = rbacGuard.getMembership(id, memberId);

        if (targetRole == null && targetMember == null) {
          return ApiError.notFound('Member not found.');
        }
        if (targetRole == WorkspaceRole.owner ||
            targetMember?['role'] == 'owner') {
          return ApiError.forbidden('Cannot remove the workspace owner.');
        }
        if (role == WorkspaceRole.admin &&
            (targetRole == WorkspaceRole.admin ||
                targetMember?['role'] == 'admin') &&
            memberId != auth.userId) {
          return ApiError.forbidden('Admins cannot remove other admins.');
        }

        _inMemoryMembers[id]?.removeWhere((m) => m['id'] == memberId);
        rbacGuard.removeMembership(id, memberId);

        await auditService.record(
          workspaceId: id,
          entityType: 'workspace_membership',
          entityId: memberId,
          action: 'DELETE',
          actorId: auth.userId,
          actorIp: AuditService.extractClientIp(request),
          actorUserAgent: AuditService.extractUserAgent(request),
          changes: {
            'is_active': true,
            'role': targetRole?.name ?? targetMember?['role'],
          },
          snapshot: {'is_active': false, 'user_id': memberId},
        );

        return Response.ok(
          jsonEncode({
            'status': 'removed',
            'workspace_id': id,
            'member_id': memberId,
          }),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    // PUT /api/v1/workspaces/<id>/members/<memberId>/role
    router.put('/api/v1/workspaces/<id>/members/<memberId>/role', (
      Request request,
      String id,
      String memberId,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) {
        return ApiError.forbidden('You are not a member of this workspace.');
      }
      if (!role.canPerform(Permission.removeMembers)) {
        return ApiError.forbidden(
          'Insufficient permissions to change member roles (admin+ required).',
        );
      }

      final String bodyStr;
      try {
        bodyStr = await request.readAsString();
      } catch (_) {
        return ApiError.badRequest('Failed to read request body.');
      }

      final Map<String, dynamic> body;
      try {
        final decoded = jsonDecode(bodyStr);
        if (decoded is! Map<String, dynamic>) {
          return ApiError.badRequest('Expected JSON object.');
        }
        body = decoded;
      } catch (_) {
        return ApiError.badRequest('Malformed JSON body.');
      }

      final rawRole = body['role'] as String?;
      if (rawRole == null || rawRole.trim().isEmpty) {
        return ApiError.badRequest('Role is required.');
      }

      final newRole = WorkspaceRole.fromString(rawRole.trim());
      if (newRole == null) {
        return ApiError.badRequest('Invalid workspace role: $rawRole.');
      }

      if (newRole == WorkspaceRole.owner) {
        return ApiError.forbidden('Cannot assign owner role via role update.');
      }

      if (role == WorkspaceRole.admin && newRole == WorkspaceRole.admin) {
        return ApiError.forbidden('Admins cannot promote members to admin.');
      }

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final updateResult = await dbService.withUserContext(auth.userId, (
            session,
          ) async {
            final targetQuery = await session.execute(
              '''
              SELECT role::text, is_active FROM workspace_memberships
              WHERE workspace_id = \$1::uuid AND user_id = \$2::uuid
              ''',
              parameters: [id, memberId],
            );

            if (targetQuery.isEmpty || targetQuery.first[1] == false) {
              return 'not_found';
            }

            final oldRoleStr = targetQuery.first[0]?.toString();
            if (oldRoleStr == 'owner') {
              return 'cannot_change_owner';
            }

            if (role == WorkspaceRole.admin &&
                oldRoleStr == 'admin' &&
                memberId != auth.userId) {
              return 'admin_cannot_modify_admin';
            }

            await session.execute(
              '''
              UPDATE workspace_memberships
              SET role = \$3::workspace_role, updated_at = now()
              WHERE workspace_id = \$1::uuid AND user_id = \$2::uuid
              ''',
              parameters: [id, memberId, newRole.name],
            );

            await auditService.record(
              workspaceId: id,
              entityType: 'workspace_membership',
              entityId: memberId,
              action: 'UPDATE',
              actorId: auth.userId,
              actorIp: AuditService.extractClientIp(request),
              actorUserAgent: AuditService.extractUserAgent(request),
              changes: {'role': oldRoleStr},
              snapshot: {'role': newRole.name, 'user_id': memberId},
              session: session,
            );

            return 'updated';
          });

          if (updateResult == 'not_found') {
            return ApiError.notFound('Member not found or inactive.');
          }
          if (updateResult == 'cannot_change_owner') {
            return ApiError.forbidden('Cannot modify the workspace owner.');
          }
          if (updateResult == 'admin_cannot_modify_admin') {
            return ApiError.forbidden('Admins cannot modify other admins.');
          }

          rbacGuard.addMembership(id, memberId, newRole);

          return Response.ok(
            jsonEncode({
              'status': 'updated',
              'workspace_id': id,
              'member_id': memberId,
              'role': newRole.name,
            }),
            headers: {'content-type': 'application/json'},
          );
        } catch (_) {
          return ApiError.internal('Failed to update member role.');
        }
      } else {
        final members = _inMemoryMembers[id];
        final targetMember = members?.cast<Map<String, dynamic>?>().firstWhere(
          (m) => m?['id'] == memberId,
          orElse: () => null,
        );
        final currentRole = rbacGuard.getMembership(id, memberId);

        if (currentRole == null && targetMember == null) {
          return ApiError.notFound('Member not found.');
        }
        if (currentRole == WorkspaceRole.owner ||
            targetMember?['role'] == 'owner') {
          return ApiError.forbidden('Cannot modify the workspace owner.');
        }
        if (role == WorkspaceRole.admin &&
            (currentRole == WorkspaceRole.admin ||
                targetMember?['role'] == 'admin') &&
            memberId != auth.userId) {
          return ApiError.forbidden('Admins cannot modify other admins.');
        }

        final oldRole = currentRole?.name ?? targetMember?['role'];
        if (targetMember != null) {
          targetMember['role'] = newRole.name;
        }
        rbacGuard.addMembership(id, memberId, newRole);

        await auditService.record(
          workspaceId: id,
          entityType: 'workspace_membership',
          entityId: memberId,
          action: 'UPDATE',
          actorId: auth.userId,
          actorIp: AuditService.extractClientIp(request),
          actorUserAgent: AuditService.extractUserAgent(request),
          changes: {'role': oldRole},
          snapshot: {'role': newRole.name, 'user_id': memberId},
        );

        return Response.ok(
          jsonEncode({
            'status': 'updated',
            'workspace_id': id,
            'member_id': memberId,
            'role': newRole.name,
          }),
          headers: {'content-type': 'application/json'},
        );
      }
    });

    // GET /api/v1/workspaces/<id>/audit-log
    router.get('/api/v1/workspaces/<id>/audit-log', (
      Request request,
      String id,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) {
        return ApiError.unauthorized('Authentication required.');
      }

      // RBAC check: only owner and admin can view audit logs
      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) {
        return ApiError.forbidden('Not a workspace member.');
      }
      if (!role.canPerform(Permission.viewAuditLog)) {
        return ApiError.forbidden(
          'Insufficient permissions to view audit log.',
        );
      }

      final limit =
          int.tryParse(request.url.queryParameters['limit'] ?? '50')
              ?.clamp(1, 200) ??
          50;
      final offset =
          int.tryParse(request.url.queryParameters['offset'] ?? '0')
              ?.clamp(0, 100000) ??
          0;
      final entityFilter =
          request.url.queryParameters['entity_type'] ??
          request.url.queryParameters['table_name'];
      final actionFilter = request.url.queryParameters['action'];

      if (dbService.isAvailable && dbService.pool != null) {
        try {
          final entries = await dbService.withUserContext(auth.userId, (
            session,
          ) async {
            var query = '''
              SELECT id, entity_type, entity_id, action, actor_id, host(actor_ip) AS actor_ip, actor_user_agent, changes, snapshot, server_version, created_at
              FROM audit_log
              WHERE workspace_id = \$1
            ''';
            final params = <dynamic>[id];

            if (entityFilter != null && entityFilter.isNotEmpty) {
              final mapped = _mapTableToEntityType(entityFilter);
              if (mapped != null && mapped != entityFilter) {
                params.addAll([entityFilter, mapped]);
                query +=
                    ' AND (entity_type = \$${params.length - 1} OR entity_type = \$${params.length})';
              } else {
                params.add(entityFilter);
                query += ' AND entity_type = \$${params.length}';
              }
            }
            if (actionFilter != null && actionFilter.isNotEmpty) {
              params.add(actionFilter);
              query += ' AND action = \$${params.length}';
            }

            query +=
                ' ORDER BY created_at DESC LIMIT \$${params.length + 1} OFFSET \$${params.length + 2}';
            params.addAll([limit, offset]);

            final results = await session.execute(query, parameters: params);

            return results.map((row) {
              final changesVal = _parseJsonColumn(row[7]);
              final snapshotVal = _parseJsonColumn(row[8]);
              return {
                'id': row[0].toString(),
                'entity_type': row[1].toString(),
                'table_name': row[1].toString(), // Backward-compatible alias
                'entity_id': row[2].toString(),
                'record_id': row[2].toString(), // Backward-compatible alias
                'action': row[3].toString(),
                'actor_id': row[4]?.toString(),
                'changed_by': row[4]?.toString(), // Backward-compatible alias
                'actor_ip': row[5]?.toString(),
                'client_ip': row[5]?.toString(), // Backward-compatible alias
                'actor_user_agent': row[6]?.toString(),
                'changes': changesVal,
                'old_data': changesVal, // Backward-compatible alias
                'snapshot': snapshotVal,
                'new_data': snapshotVal, // Backward-compatible alias
                'server_version': row[9] is int
                    ? row[9]
                    : int.tryParse(row[9]?.toString() ?? '0') ?? 0,
                'created_at': row[10] is DateTime
                    ? (row[10] as DateTime).toUtc().toIso8601String()
                    : row[10]?.toString(),
              };
            }).toList();
          });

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
        } catch (_) {
          return ApiError.internal('Failed to retrieve audit log.');
        }
      } else {
        if (syncService != null) {
          final rawEntries = syncService.getAuditLog(
            workspaceId: id,
            tableName: entityFilter,
            action: actionFilter,
            limit: limit,
            offset: offset,
          );
          final entries = rawEntries
              .map(
                (e) => {
                  'id': e['id']?.toString(),
                  'entity_type':
                      e['entity_type']?.toString() ??
                      e['table_name']?.toString(),
                  'table_name':
                      e['table_name']?.toString() ??
                      e['entity_type']?.toString(),
                  'entity_id':
                      e['entity_id']?.toString() ?? e['record_id']?.toString(),
                  'record_id':
                      e['record_id']?.toString() ?? e['entity_id']?.toString(),
                  'action': e['action']?.toString(),
                  'actor_id':
                      e['actor_id']?.toString() ?? e['changed_by']?.toString(),
                  'changed_by':
                      e['changed_by']?.toString() ?? e['actor_id']?.toString(),
                  'actor_ip':
                      e['actor_ip']?.toString() ?? e['client_ip']?.toString(),
                  'client_ip':
                      e['client_ip']?.toString() ?? e['actor_ip']?.toString(),
                  'actor_user_agent': e['actor_user_agent']?.toString(),
                  'changes': _parseJsonColumn(e['changes'] ?? e['old_data']),
                  'old_data': _parseJsonColumn(e['old_data'] ?? e['changes']),
                  'snapshot': _parseJsonColumn(e['snapshot'] ?? e['new_data']),
                  'new_data': _parseJsonColumn(e['new_data'] ?? e['snapshot']),
                  'server_version': e['server_version'] is int
                      ? e['server_version']
                      : int.tryParse(e['server_version']?.toString() ?? '0') ??
                            0,
                  'created_at': e['created_at']?.toString(),
                },
              )
              .toList();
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

  static dynamic _parseJsonColumn(dynamic value) {
    if (value == null) return null;
    if (value is Map || value is List) return value;
    if (value is String) {
      try {
        return jsonDecode(value);
      } catch (_) {
        return value;
      }
    }
    return value;
  }

  static String? _mapTableToEntityType(String filter) {
    switch (filter) {
      case 'ledger_transactions':
      case 'transactions':
        return 'transaction';
      case 'persons':
        return 'person';
      case 'shared_expenses':
        return 'shared_expense';
      case 'settlements':
        return 'settlement';
      case 'reminders':
        return 'reminder';
      case 'recurring_bills':
        return 'recurring_bill';
      case 'category_budgets':
      case 'budgets':
        return 'budget';
      case 'workspaces':
        return 'workspace';
      case 'workspace_invitations':
      case 'invitations':
        return 'workspace_invitation';
      case 'workspace_memberships':
      case 'memberships':
      case 'members':
        return 'workspace_membership';
      case 'sessions':
        return 'session';
      default:
        return null;
    }
  }

  Future<Response> _revokeInvitation(
    Request request,
    String wsId,
    String targetIdOrCode,
  ) async {
    final auth = request.context['auth'] as JwtUserClaims?;
    if (auth == null) {
      return ApiError.unauthorized('Authentication required.');
    }

    final role = await rbacGuard.resolveRole(auth, wsId);
    if (role == null) {
      return ApiError.forbidden('You are not a member of this workspace.');
    }
    if (!role.canPerform(Permission.inviteMembers)) {
      return ApiError.forbidden(
        'Insufficient permissions to revoke invitations (admin+ required).',
      );
    }

    if (dbService.isAvailable && dbService.pool != null) {
      try {
        final updateResult = await dbService.withUserContext(auth.userId, (
          session,
        ) async {
          final res = await session.execute(
            '''
            UPDATE workspace_invitations
            SET revoked_at = now()
            WHERE workspace_id = \$1::uuid
              AND (id::text = \$2 OR invite_code = \$2)
              AND accepted_at IS NULL
              AND revoked_at IS NULL
            RETURNING id, invite_code
            ''',
            parameters: [wsId, targetIdOrCode],
          );

          if (res.isNotEmpty) {
            final invId = res.first[0].toString();
            await auditService.record(
              workspaceId: wsId,
              entityType: 'workspace_invitation',
              entityId: invId,
              action: 'REVOKE',
              actorId: auth.userId,
              actorIp: AuditService.extractClientIp(request),
              actorUserAgent: AuditService.extractUserAgent(request),
              changes: {'status': 'active'},
              snapshot: {
                'id': invId,
                'status': 'revoked',
                'revoked_by': auth.userId,
              },
              session: session,
            );
          }

          return res;
        });

        if (updateResult.isNotEmpty) {
          return Response.ok(
            jsonEncode({
              'status': 'revoked',
              'invitation_id': updateResult.first[0].toString(),
              'invite_code': updateResult.first[1].toString(),
            }),
            headers: {'content-type': 'application/json'},
          );
        }

        final check = await dbService.withUserContext(auth.userId, (
          session,
        ) async {
          return await session.execute(
            '''
            SELECT accepted_at, revoked_at FROM workspace_invitations
            WHERE workspace_id = \$1::uuid AND (id::text = \$2 OR invite_code = \$2)
            ''',
            parameters: [wsId, targetIdOrCode],
          );
        });

        if (check.isEmpty) {
          return ApiError.notFound('Invitation not found in this workspace.');
        }

        final acceptedAt = check.first[0];
        final revokedAt = check.first[1];

        if (acceptedAt != null) {
          return ApiError.conflict('Cannot revoke an already accepted invitation.');
        }

        if (revokedAt != null) {
          return Response.ok(
            jsonEncode({
              'status': 'already_revoked',
              'message': 'Invitation has already been revoked.',
            }),
            headers: {'content-type': 'application/json'},
          );
        }

        return ApiError.badRequest('Could not revoke invitation.');
      } catch (e) {
        stderr.writeln('[WorkspaceRoutes] Error revoking invitation: $e');
        return ApiError.internal('Failed to revoke invitation.');
      }
    } else {
      Map<String, dynamic>? targetInv;
      String? matchedCode;
      for (final entry in _inMemoryInvitations.entries) {
        if (entry.value['workspace_id'] == wsId &&
            (entry.value['id'] == targetIdOrCode || entry.key == targetIdOrCode)) {
          targetInv = entry.value;
          matchedCode = entry.key;
          break;
        }
      }

      if (targetInv == null) {
        return ApiError.notFound('Invitation not found in this workspace.');
      }

      if (targetInv['accepted_at'] != null) {
        return ApiError.conflict('Cannot revoke an already accepted invitation.');
      }

      targetInv['revoked_at'] = DateTime.now().toIso8601String();

      await auditService.record(
        workspaceId: wsId,
        entityType: 'workspace_invitation',
        entityId: targetInv['id'],
        action: 'REVOKE',
        actorId: auth.userId,
        actorIp: AuditService.extractClientIp(request),
        actorUserAgent: AuditService.extractUserAgent(request),
        changes: {'status': 'active'},
        snapshot: {
          'id': targetInv['id'],
          'status': 'revoked',
          'revoked_by': auth.userId,
        },
      );

      return Response.ok(
        jsonEncode({
          'status': 'revoked',
          'invitation_id': targetInv['id'],
          'invite_code': matchedCode,
        }),
        headers: {'content-type': 'application/json'},
      );
    }
  }
}

class _InvitationException implements Exception {
  final int statusCode;
  final String message;
  _InvitationException(this.statusCode, this.message);
}
