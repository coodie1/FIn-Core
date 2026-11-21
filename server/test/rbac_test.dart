import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/rbac/roles.dart';
import 'package:test/test.dart';

void main() {
  group('RBAC Roles & Permissions Matrix', () {
    test('Owner has all 16 permissions', () {
      final owner = WorkspaceRole.owner;
      for (final p in Permission.values) {
        expect(owner.canPerform(p), isTrue, reason: 'Owner should have $p');
      }
    });

    test('Admin has 14 permissions (cannot delete workspace or transfer ownership)', () {
      final admin = WorkspaceRole.admin;
      expect(admin.canPerform(Permission.viewWorkspace), isTrue);
      expect(admin.canPerform(Permission.inviteMembers), isTrue);
      expect(admin.canPerform(Permission.manageTransactions), isTrue);
      expect(admin.canPerform(Permission.viewAuditLog), isTrue);

      expect(admin.canPerform(Permission.deleteWorkspace), isFalse);
      expect(admin.canPerform(Permission.transferOwnership), isFalse);
    });

    test(
      'Editor can manage entities but cannot invite or modify workspace',
      () {
        final editor = WorkspaceRole.editor;
        expect(editor.canPerform(Permission.viewWorkspace), isTrue);
        expect(editor.canPerform(Permission.manageTransactions), isTrue);
        expect(editor.canPerform(Permission.managePersons), isTrue);
        expect(editor.canPerform(Permission.manageSharedExpenses), isTrue);
        expect(editor.canPerform(Permission.manageSettlements), isTrue);
        expect(editor.canPerform(Permission.exportReports), isTrue);

        expect(editor.canPerform(Permission.inviteMembers), isFalse);
        expect(editor.canPerform(Permission.changeRoles), isFalse);
        expect(editor.canPerform(Permission.removeMembers), isFalse);
        expect(editor.canPerform(Permission.editSettings), isFalse);
        expect(editor.canPerform(Permission.viewAuditLog), isFalse);
      },
    );

    test('Viewer is read-only (can only view workspace and export)', () {
      final viewer = WorkspaceRole.viewer;
      expect(viewer.canPerform(Permission.viewWorkspace), isTrue);
      expect(viewer.canPerform(Permission.exportReports), isTrue);

      expect(viewer.canPerform(Permission.manageTransactions), isFalse);
      expect(viewer.canPerform(Permission.managePersons), isFalse);
      expect(viewer.canPerform(Permission.manageSharedExpenses), isFalse);
      expect(viewer.canPerform(Permission.manageSettlements), isFalse);
      expect(viewer.canPerform(Permission.inviteMembers), isFalse);
    });
  });

  group('RBAC Guard Middleware', () {
    final guard = RbacGuard();

    Response testHandler(Request req) {
      return Response.ok(
        jsonEncode({'success': true}),
        headers: {'content-type': 'application/json'},
      );
    }

    test('blocks user when user is not a member of the workspace', () async {
      final auth = JwtUserClaims(
        userId: 'user-1',
        workspaces: {'other-ws': 'owner'},
      );

      final handler = guard.requirePermission(
        'target-ws',
        Permission.manageTransactions,
        testHandler,
      );
      final req = Request(
        'POST',
        Uri.parse('http://localhost/action'),
      ).change(context: {'auth': auth});

      final res = await handler(req);
      expect(res.statusCode, equals(403));

      final body = jsonDecode(await res.readAsString());
      expect(body['error']['code'], equals('FORBIDDEN'));
      expect(body['error']['message'], contains('not an active member'));
    });

    test('blocks user when user has insufficient role (viewer trying to manageTransactions)', () async {
      final auth = JwtUserClaims(
        userId: 'user-2',
        workspaces: {'target-ws': 'viewer'},
      );

      final handler = guard.requirePermission(
        'target-ws',
        Permission.manageTransactions,
        testHandler,
      );
      final req = Request(
        'POST',
        Uri.parse('http://localhost/action'),
      ).change(context: {'auth': auth});

      final res = await handler(req);
      expect(res.statusCode, equals(403));

      final body = jsonDecode(await res.readAsString());
      expect(body['error']['code'], equals('FORBIDDEN'));
      expect(body['error']['message'], contains('Insufficient permissions'));
    });

    test('allows user when role satisfies permission (editor managing transactions)', () async {
      final auth = JwtUserClaims(
        userId: 'user-3',
        workspaces: {'target-ws': 'editor'},
      );

      final handler = guard.requirePermission(
        'target-ws',
        Permission.manageTransactions,
        testHandler,
      );
      final req = Request(
        'POST',
        Uri.parse('http://localhost/action'),
      ).change(context: {'auth': auth});

      final res = await handler(req);
      expect(res.statusCode, equals(200));
    });
  });

  group('SEC-VULN-03: Workspace Membership Revocation & Authoritative Resolution', () {
    test(
      'immediately denies revoked member holding valid non-expired JWT token',
      () async {
        final guard = RbacGuard();
        const wsId = 'ws-test-1';
        const userId = 'user-revoked';

        // 1. Initial state: user has token claim 'admin'
        final auth = JwtUserClaims(userId: userId, workspaces: {wsId: 'admin'});

        // Verify initial access allowed via token claim
        final roleBefore = await guard.resolveRole(auth, wsId);
        expect(roleBefore, equals(WorkspaceRole.admin));

        // 2. Admin revokes user membership
        guard.revokeMembership(wsId, userId);
        expect(guard.isRevoked(wsId, userId), isTrue);

        // 3. User attempts access with identical valid unexpired JWT token
        final roleAfter = await guard.resolveRole(auth, wsId);
        expect(
          roleAfter,
          isNull,
          reason:
              'Revoked membership must fail closed and deny role resolution',
        );

        // 4. Guard middleware blocks request with 403 Forbidden
        Response dummyHandler(Request req) => Response.ok('{"ok":true}');
        final handler = guard.requirePermission(
          wsId,
          Permission.manageTransactions,
          dummyHandler,
        );
        final req = Request(
          'POST',
          Uri.parse('http://localhost/action'),
        ).change(context: {'auth': auth});
        final res = await handler(req);

        expect(res.statusCode, equals(403));
        final body =
            jsonDecode(await res.readAsString()) as Map<String, dynamic>;
        expect(body['error']['code'], equals('FORBIDDEN'));
        expect(body['error']['message'], contains('not an active member'));
      },
    );

    test(
      'revocation in workspace A does not affect active access in workspace B',
      () async {
        final guard = RbacGuard();
        const wsA = 'ws-alpha';
        const wsB = 'ws-beta';
        const userId = 'user-multi';

        final auth = JwtUserClaims(
          userId: userId,
          workspaces: {wsA: 'editor', wsB: 'admin'},
        );

        // Revoke only in workspace A
        guard.revokeMembership(wsA, userId);

        expect(await guard.resolveRole(auth, wsA), isNull);
        expect(await guard.resolveRole(auth, wsB), equals(WorkspaceRole.admin));
      },
    );

    test(
      're-adding membership clears revoked state and restores active access',
      () async {
        final guard = RbacGuard();
        const wsId = 'ws-restore';
        const userId = 'user-restored';

        final auth = JwtUserClaims(
          userId: userId,
          workspaces: {wsId: 'viewer'},
        );

        guard.revokeMembership(wsId, userId);
        expect(await guard.resolveRole(auth, wsId), isNull);

        // Re-add user with new role
        guard.addMembership(wsId, userId, WorkspaceRole.editor);
        expect(guard.isRevoked(wsId, userId), isFalse);

        final roleRestored = await guard.resolveRole(auth, wsId);
        expect(roleRestored, equals(WorkspaceRole.editor));
      },
    );

    test(
      'tracked in-memory membership takes precedence over stale JWT claim',
      () async {
        final guard = RbacGuard();
        const wsId = 'ws-override';
        const userId = 'user-downgraded';

        // User token says 'owner' (stale), but tracked state in system is 'viewer'
        final staleAuth = JwtUserClaims(
          userId: userId,
          workspaces: {wsId: 'owner'},
        );

        guard.addMembership(wsId, userId, WorkspaceRole.viewer);

        final effectiveRole = await guard.resolveRole(staleAuth, wsId);
        expect(
          effectiveRole,
          equals(WorkspaceRole.viewer),
          reason:
              'Tracked membership state must be authoritative over stale JWT',
        );
      },
    );
  });
}
