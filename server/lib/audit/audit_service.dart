import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';

import '../db/db_service.dart';
import '../sync/sync_service.dart';
import '../validation/validator.dart';

/// Centralized audit logging service for tracking sensitive mutations in UdharBook.
/// Guarantees transactional atomicity with mutations, tenant isolation, and sensitive data minimization.
class AuditService {
  final DbService dbService;
  final SyncService? syncService;

  AuditService({
    required this.dbService,
    this.syncService,
  });

  /// Extracts the client IP address safely from shelf request headers.
  static String? extractClientIp(Request request) {
    final forwarded = request.headers['x-forwarded-for'];
    if (forwarded != null && forwarded.isNotEmpty) {
      final candidate = forwarded.split(',').first.trim();
      if (_isValidIp(candidate)) return candidate;
    }
    final realIp = request.headers['x-real-ip'];
    if (realIp != null && realIp.isNotEmpty) {
      final candidate = realIp.trim();
      if (_isValidIp(candidate)) return candidate;
    }
    return null;
  }

  static bool _isValidIp(String ip) {
    try {
      InternetAddress(ip);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Extracts User-Agent header safely from shelf request.
  static String? extractUserAgent(Request request) {
    final ua = request.headers['user-agent'];
    if (ua != null && ua.trim().isNotEmpty) {
      final trimmed = ua.trim();
      return trimmed.length > 255 ? trimmed.substring(0, 255) : trimmed;
    }
    return null;
  }

  /// Records an audit log entry.
  /// If an active database [session] is provided, executes atomically within that transaction.
  /// Also mirrors into [syncService] in-memory audit store for fallback & testing.
  Future<void> record({
    Session? session,
    required String entityType,
    required String entityId,
    String? workspaceId,
    required String action,
    required String actorId,
    String? actorIp,
    String? actorUserAgent,
    Map<String, dynamic>? changes,
    required Map<String, dynamic> snapshot,
    int? serverVersion,
  }) async {
    // Audit log table requires valid actor UUID referencing users(id)
    if (!Validator.isValidUuid(actorId)) return;
    if (!Validator.isValidUuid(entityId)) return;
    if (workspaceId != null &&
        workspaceId.isNotEmpty &&
        !Validator.isValidUuid(workspaceId)) {
      return;
    }

    final validWorkspaceId =
        (workspaceId != null && workspaceId.trim().isNotEmpty)
            ? workspaceId.trim()
            : null;

    final sanitizedIp = (actorIp != null && _isValidIp(actorIp)) ? actorIp : null;

    if (session != null) {
      await session.execute(
        '''
        INSERT INTO audit_log (
          entity_type, entity_id, workspace_id, action, actor_id, actor_ip, actor_user_agent, changes, snapshot, server_version
        ) VALUES (
          \$1, \$2::uuid, \$3, \$4, \$5::uuid, \$6::inet, \$7, \$8, \$9, COALESCE(\$10, nextval('server_version_seq'))
        )
        ''',
        parameters: [
          entityType,
          entityId,
          validWorkspaceId,
          action,
          actorId,
          sanitizedIp,
          actorUserAgent,
          changes != null ? jsonEncode(changes) : null,
          jsonEncode(snapshot),
          serverVersion,
        ],
      );
    }

    // Mirror in-memory for testing and non-database fallback
    syncService?.recordAuditLog(
      entityType: entityType,
      entityId: entityId,
      workspaceId: validWorkspaceId,
      action: action,
      actorId: actorId,
      actorIp: sanitizedIp,
      actorUserAgent: actorUserAgent,
      changes: changes,
      snapshot: snapshot,
      serverVersion: serverVersion,
    );
  }

  /// Records onboarding audit events for an accepted workspace invitation.
  /// When a DB [session] is active, delegates to `public.record_invitation_acceptance_audit`
  /// so `viewer` recipients can be audited without granting direct `INSERT INTO audit_log`.
  Future<void> recordInvitationAcceptance({
    Session? session,
    required String invitationId,
    required String workspaceId,
    required String actorId,
    required String effectiveRole,
    String? actorIp,
    String? actorUserAgent,
  }) async {
    if (!Validator.isValidUuid(actorId) ||
        !Validator.isValidUuid(invitationId) ||
        !Validator.isValidUuid(workspaceId)) {
      return;
    }

    final sanitizedIp = (actorIp != null && _isValidIp(actorIp)) ? actorIp : null;

    if (session != null) {
      await session.execute(
        '''
        SELECT public.record_invitation_acceptance_audit(
          \$1::uuid, \$2::uuid, \$3::public.workspace_role, \$4, \$5
        )
        ''',
        parameters: [
          invitationId,
          workspaceId,
          effectiveRole,
          sanitizedIp,
          actorUserAgent,
        ],
      );
    }

    syncService?.recordAuditLog(
      entityType: 'workspace_invitation',
      entityId: invitationId,
      workspaceId: workspaceId,
      action: 'UPDATE',
      actorId: actorId,
      actorIp: sanitizedIp,
      actorUserAgent: actorUserAgent,
      changes: {'status': 'pending'},
      snapshot: {
        'id': invitationId,
        'status': 'accepted',
        'accepted_by': actorId,
      },
    );

    syncService?.recordAuditLog(
      entityType: 'workspace_membership',
      entityId: actorId,
      workspaceId: workspaceId,
      action: 'CREATE',
      actorId: actorId,
      actorIp: sanitizedIp,
      actorUserAgent: actorUserAgent,
      snapshot: {
        'workspace_id': workspaceId,
        'user_id': actorId,
        'role': effectiveRole,
        'invitation_id': invitationId,
      },
    );
  }
}
