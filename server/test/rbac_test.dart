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

    test('SEC-VULN-03: rejects user immediately when membership is revoked even with valid JWT claims', () async {
      final activeAuth = JwtUserClaims(
        userId: 'user-revoked',
        workspaces: {'revoked-ws': 'editor'},
      );

      // Register membership initially
      guard.addMembership('revoked-ws', 'user-revoked', WorkspaceRole.editor);

      final handler = guard.requirePermission(
        'revoked-ws',
        Permission.manageTransactions,
        testHandler,
      );
      final req1 = Request(
        'POST',
        Uri.parse('http://localhost/action'),
      ).change(context: {'auth': activeAuth});
      final res1 = await handler(req1);
      expect(res1.statusCode, equals(200));

      // Revoke membership
      guard.revokeMembership('revoked-ws', 'user-revoked');

      // Subsequent request with the same valid JWT token must be rejected immediately
      final req2 = Request(
        'POST',
        Uri.parse('http://localhost/action'),
      ).change(context: {'auth': activeAuth});
      final res2 = await handler(req2);
      expect(res2.statusCode, equals(403));

      final body = jsonDecode(await res2.readAsString());
      expect(body['error']['code'], equals('FORBIDDEN'));
      expect(body['error']['message'], contains('not an active member'));
    });

    test('SEC-VULN-03: rejects access to tracked workspace when user is not an active member', () async {
      final guardTracked = RbacGuard();
      guardTracked.addMembership(
        'tracked-ws',
        'legit-owner',
        WorkspaceRole.owner,
      );

      // Attacker forges/has token claiming admin in tracked-ws
      final attackerAuth = JwtUserClaims(
        userId: 'attacker-1',
        workspaces: {'tracked-ws': 'admin'},
      );

      final handler = guardTracked.requirePermission(
        'tracked-ws',
        Permission.manageTransactions,
        testHandler,
      );
      final req = Request(
        'POST',
        Uri.parse('http://localhost/action'),
      ).change(context: {'auth': attackerAuth});
      final res = await handler(req);
      expect(res.statusCode, equals(403));
    });
  });
}
