import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/rbac/roles.dart';
import 'package:server/server_app.dart';

void main() {
  late ServerApp app;
  late http.Client client;
  late String serverUrl;
  dynamic serverInstance;
  const uuid = Uuid();

  setUpAll(() async {
    final config = EnvConfig(
      host: 'localhost',
      port: 0,
      dbHost: 'localhost',
      dbPort: 5432,
      dbName: 'udharbook_test',
      dbUser: 'postgres',
      dbPassword: '',
      dbSsl: false,
      jwtSecret: 'test-secret-key-32-chars-long-security',
      refreshSecret: 'test-refresh-secret-32-chars-long',
      firebaseProjectId: 'udharbook-test',
      enableMockAuth: true,
      environment: 'test',
    );

    app = ServerApp.create(config);
    serverInstance = await shelf_io.serve(app.handler, 'localhost', 0);
    serverUrl = 'http://localhost:${serverInstance.port}';
    client = http.Client();
  });

  tearDownAll(() async {
    client.close();
    await serverInstance.close(force: true);
  });

  String createToken({
    required String userId,
    String? email,
    Map<String, String> workspaces = const {},
  }) {
    return app.jwtService
        .generateTokenPair(
          JwtUserClaims(
            userId: userId,
            email: email,
            workspaces: workspaces,
          ),
        )
        .accessToken;
  }

  group('SEC-P2-03: Workspace Invitation Role Governance & Recipient Binding Suite', () {
    late String ownerId;
    late String ownerToken;
    late String wsId;

    setUp(() async {
      ownerId = uuid.v4();
      ownerToken = createToken(
        userId: ownerId,
        email: 'owner@udharbook.app',
      );

      final wsRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'name': 'Governance Test Workspace',
          'type': 'business',
        }),
      );
      expect(wsRes.statusCode, equals(200));
      final wsData = jsonDecode(wsRes.body) as Map<String, dynamic>;
      wsId = wsData['id'] as String;
    });

    test('1. Unauthorized inviter: non-members, viewers, and editors are forbidden from inviting', () async {
      final outsiderId = uuid.v4();
      final outsiderToken = createToken(
        userId: outsiderId,
        email: 'outsider@udharbook.app',
      );

      // Non-member attempt
      final nonMemberRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $outsiderToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'target@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(nonMemberRes.statusCode, equals(403));
      final nonMemberBody = jsonDecode(nonMemberRes.body) as Map<String, dynamic>;
      expect(nonMemberBody['error']['code'], equals('FORBIDDEN'));

      // Editor member attempt (cannot invite)
      final editorId = uuid.v4();
      app.rbacGuard.addMembership(wsId, editorId, WorkspaceRole.editor);
      final editorToken = createToken(
        userId: editorId,
        email: 'editor@udharbook.app',
        workspaces: {wsId: 'editor'},
      );

      final editorRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $editorToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'target@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(editorRes.statusCode, equals(403));

      // Viewer member attempt (cannot invite)
      final viewerId = uuid.v4();
      app.rbacGuard.addMembership(wsId, viewerId, WorkspaceRole.viewer);
      final viewerToken = createToken(
        userId: viewerId,
        email: 'viewer@udharbook.app',
        workspaces: {wsId: 'viewer'},
      );

      final viewerRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $viewerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'target@udharbook.app',
          'role': 'viewer',
        }),
      );
      expect(viewerRes.statusCode, equals(403));
    });

    test('2. Attempt to assign privileged roles (owner, admin) is strictly forbidden', () async {
      // Attempt to invite as owner
      final ownerInviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'target@udharbook.app',
          'role': 'owner',
        }),
      );
      expect(ownerInviteRes.statusCode, equals(403));
      final ownerInviteBody = jsonDecode(ownerInviteRes.body) as Map<String, dynamic>;
      expect(ownerInviteBody['error']['message'], contains('Privileged roles'));

      // Attempt to invite as admin
      final adminInviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'target@udharbook.app',
          'role': 'admin',
        }),
      );
      expect(adminInviteRes.statusCode, equals(403));
      final adminInviteBody = jsonDecode(adminInviteRes.body) as Map<String, dynamic>;
      expect(adminInviteBody['error']['message'], contains('Privileged roles'));

      // Attempt to invite with invalid / unknown role
      final invalidRoleRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'target@udharbook.app',
          'role': 'super_admin',
        }),
      );
      expect(invalidRoleRes.statusCode, equals(400));
    });

    test('3. Allowed role assignment: editor and viewer roles are successfully assigned', () async {
      // Create editor invitation
      final editorRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'allowed-editor@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(editorRes.statusCode, equals(200));
      final editorData = jsonDecode(editorRes.body) as Map<String, dynamic>;
      expect(editorData['role'], equals('editor'));
      expect(editorData['invite_code'], isNotEmpty);

      // Create viewer invitation
      final viewerRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'allowed-viewer@udharbook.app',
          'role': 'viewer',
        }),
      );
      expect(viewerRes.statusCode, equals(200));
      final viewerData = jsonDecode(viewerRes.body) as Map<String, dynamic>;
      expect(viewerData['role'], equals('viewer'));
      expect(viewerData['invite_code'], isNotEmpty);
    });

    test('4. Recipient mismatch: invitation cannot be claimed by a different authenticated user', () async {
      final inviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'intended-recipient@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteCode = jsonDecode(inviteRes.body)['invite_code'] as String;

      // Alien user attempts to accept
      final alienId = uuid.v4();
      final alienToken = createToken(
        userId: alienId,
        email: 'attacker@udharbook.app',
      );

      final acceptRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $alienToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(acceptRes.statusCode, equals(403));
      final acceptBody = jsonDecode(acceptRes.body) as Map<String, dynamic>;
      expect(acceptBody['error']['message'], contains('recipient mismatch'));

      // Alien tries spoofing recipient email in body -> still rejected
      final spoofBodyRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $alienToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'invite_code': inviteCode,
          'email': 'intended-recipient@udharbook.app',
        }),
      );
      expect(spoofBodyRes.statusCode, equals(403));

      // Confirm alien was NOT added to workspace
      final role = await app.rbacGuard.resolveRole(
        JwtUserClaims(userId: alienId, workspaces: {}),
        wsId,
      );
      expect(role, isNull);
    });

    test('5. Correct recipient acceptance: intended recipient successfully joins workspace', () async {
      final inviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'legit-user@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteCode = jsonDecode(inviteRes.body)['invite_code'] as String;

      final recipientId = uuid.v4();
      final recipientToken = createToken(
        userId: recipientId,
        email: 'legit-user@udharbook.app',
      );

      final acceptRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $recipientToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(acceptRes.statusCode, equals(200));
      final acceptData = jsonDecode(acceptRes.body) as Map<String, dynamic>;
      expect(acceptData['status'], equals('accepted'));
      expect(acceptData['workspace_id'], equals(wsId));
      expect(acceptData['role'], equals('editor'));

      // Confirm recipient now has active editor role in workspace
      final role = await app.rbacGuard.resolveRole(
        JwtUserClaims(userId: recipientId, email: 'legit-user@udharbook.app', workspaces: {}),
        wsId,
      );
      expect(role, equals(WorkspaceRole.editor));
    });

    test('6. Unverified identity handling: unverified or missing contact rejects acceptance', () async {
      final inviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'contact-required@udharbook.app',
          'role': 'viewer',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteCode = jsonDecode(inviteRes.body)['invite_code'] as String;

      // Authenticated user with null email
      final noEmailUser = uuid.v4();
      final noEmailToken = createToken(
        userId: noEmailUser,
        email: null,
      );

      final acceptRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $noEmailToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(acceptRes.statusCode, equals(403));
      final body = jsonDecode(acceptRes.body) as Map<String, dynamic>;
      expect(body['error']['message'], contains('recipient mismatch'));
    });

    test('7. Expired invitations are rejected with 400 Bad Request', () async {
      final expiredCode = 'expired-${uuid.v4().substring(0, 4)}';
      app.workspaceRoutes.inMemoryInvitations[expiredCode] = {
        'id': uuid.v4(),
        'workspace_id': wsId,
        'role': 'editor',
        'expires_at': DateTime.now().subtract(const Duration(days: 1)),
        'accepted_at': null,
        'revoked_at': null,
        'invited_email': 'expired-target@udharbook.app',
        'invited_by': ownerId,
      };

      final userToken = createToken(
        userId: uuid.v4(),
        email: 'expired-target@udharbook.app',
      );

      final acceptRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $userToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': expiredCode}),
      );
      expect(acceptRes.statusCode, equals(400));
      final body = jsonDecode(acceptRes.body) as Map<String, dynamic>;
      expect(body['error']['message'], contains('expired'));
    });

    test('8. Revoked invitations: admin can revoke and subsequent acceptance is rejected', () async {
      final inviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'to-be-revoked@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteData = jsonDecode(inviteRes.body) as Map<String, dynamic>;
      final inviteCode = inviteData['invite_code'] as String;
      final invitationId = inviteData['id'] as String;

      // Unauthorized user cannot revoke
      final strangerToken = createToken(userId: uuid.v4(), email: 'stranger@udharbook.app');
      final unauthRevokeRes = await client.delete(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations/$invitationId'),
        headers: {'authorization': 'Bearer $strangerToken'},
      );
      expect(unauthRevokeRes.statusCode, equals(403));

      // Owner revokes invitation
      final revokeRes = await client.delete(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations/$invitationId'),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(revokeRes.statusCode, equals(200));
      final revokeData = jsonDecode(revokeRes.body) as Map<String, dynamic>;
      expect(revokeData['status'], equals('revoked'));

      // Intended recipient attempts to accept revoked invitation -> rejected
      final recipientToken = createToken(
        userId: uuid.v4(),
        email: 'to-be-revoked@udharbook.app',
      );
      final acceptRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $recipientToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(acceptRes.statusCode, equals(400));
      final acceptBody = jsonDecode(acceptRes.body) as Map<String, dynamic>;
      expect(acceptBody['error']['message'], contains('revoked'));
    });

    test('9. Replay / duplicate acceptance is rejected with 409 Conflict', () async {
      final inviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'replay-test@udharbook.app',
          'role': 'viewer',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteCode = jsonDecode(inviteRes.body)['invite_code'] as String;

      final recipientId = uuid.v4();
      final recipientToken = createToken(
        userId: recipientId,
        email: 'replay-test@udharbook.app',
      );

      // First acceptance succeeds
      final acceptRes1 = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $recipientToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(acceptRes1.statusCode, equals(200));

      // Second acceptance (replay) fails
      final acceptRes2 = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $recipientToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(acceptRes2.statusCode, equals(409));
      final body = jsonDecode(acceptRes2.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('CONFLICT'));
      expect(body['error']['message'], contains('already been accepted'));
    });

    test('10. Concurrent acceptance protection: parallel requests cannot duplicate acceptance', () async {
      final inviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'concurrent@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteCode = jsonDecode(inviteRes.body)['invite_code'] as String;

      final userToken = createToken(
        userId: uuid.v4(),
        email: 'concurrent@udharbook.app',
      );

      // Fire 2 concurrent requests
      final future1 = client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $userToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );

      final future2 = client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $userToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );

      final results = await Future.wait([future1, future2]);
      final statusCodes = results.map((r) => r.statusCode).toList();

      expect(statusCodes, contains(200));
      expect(statusCodes, contains(409));
    });

    test('11. Transactional rollback: failed acceptance preserves unaccepted invitation state and no membership', () async {
      final inviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'rollback-target@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteCode = jsonDecode(inviteRes.body)['invite_code'] as String;

      final wrongUser = uuid.v4();
      final wrongUserToken = createToken(
        userId: wrongUser,
        email: 'wrong-user@udharbook.app',
      );

      final failedRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $wrongUserToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(failedRes.statusCode, equals(403));

      // Verify the invitation record remains unaccepted
      final storedInv = app.workspaceRoutes.inMemoryInvitations[inviteCode];
      expect(storedInv, isNotNull);
      expect(storedInv!['accepted_at'], isNull);
      expect(storedInv['accepted_by'], isNull);

      // Verify legitimate recipient can still accept later
      final legitUser = uuid.v4();
      final legitUserToken = createToken(
        userId: legitUser,
        email: 'rollback-target@udharbook.app',
      );
      final legitRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $legitUserToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(legitRes.statusCode, equals(200));
    });

    test('12. Non-downgrading privilege preservation: active owner/admin rejected with 409, editor retained, viewer upgraded, revoked admin re-onboarded at invited role', () async {
      Future<String> inviteUser(String email, String role) async {
        final invRes = await client.post(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
          headers: {
            'authorization': 'Bearer $ownerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode({'email': email, 'role': role}),
        );
        expect(invRes.statusCode, equals(200));
        return jsonDecode(invRes.body)['invite_code'] as String;
      }

      // a) Active owner cannot be downgraded via viewer or editor invite
      final ownerCode = await inviteUser('owner@udharbook.app', 'viewer');
      final ownerAccept = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $ownerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': ownerCode}),
      );
      expect(ownerAccept.statusCode, equals(409));
      expect(app.rbacGuard.getMembership(wsId, ownerId), equals(WorkspaceRole.owner));
      expect(app.workspaceRoutes.inMemoryInvitations[ownerCode]!['accepted_at'], isNull);

      // b) Active admin cannot be downgraded via editor/viewer invite
      final adminId = uuid.v4();
      final adminToken = createToken(userId: adminId, email: 'admin-keep@udharbook.app');
      app.rbacGuard.addMembership(wsId, adminId, WorkspaceRole.admin);
      final adminCode = await inviteUser('admin-keep@udharbook.app', 'editor');
      final adminAccept = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $adminToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': adminCode}),
      );
      expect(adminAccept.statusCode, equals(409));
      expect(app.rbacGuard.getMembership(wsId, adminId), equals(WorkspaceRole.admin));
      expect(app.workspaceRoutes.inMemoryInvitations[adminCode]!['accepted_at'], isNull);

      // c) Active editor accepting viewer invite retains editor
      final editorId = uuid.v4();
      final editorToken = createToken(userId: editorId, email: 'editor-keep@udharbook.app');
      app.rbacGuard.addMembership(wsId, editorId, WorkspaceRole.editor);
      final editorCode = await inviteUser('editor-keep@udharbook.app', 'viewer');
      final editorAccept = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $editorToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': editorCode}),
      );
      expect(editorAccept.statusCode, equals(200));
      expect(jsonDecode(editorAccept.body)['role'], equals('editor'));
      expect(app.rbacGuard.getMembership(wsId, editorId), equals(WorkspaceRole.editor));

      // d) Active viewer accepting editor invite upgrades to editor
      final viewerId = uuid.v4();
      final viewerToken = createToken(userId: viewerId, email: 'viewer-up@udharbook.app');
      app.rbacGuard.addMembership(wsId, viewerId, WorkspaceRole.viewer);
      final viewerCode = await inviteUser('viewer-up@udharbook.app', 'editor');
      final viewerAccept = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $viewerToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': viewerCode}),
      );
      expect(viewerAccept.statusCode, equals(200));
      expect(jsonDecode(viewerAccept.body)['role'], equals('editor'));
      expect(app.rbacGuard.getMembership(wsId, viewerId), equals(WorkspaceRole.editor));

      // e) Revoked former admin accepting viewer invite receives viewer (never regains admin)
      app.rbacGuard.revokeMembership(wsId, adminId);
      final reInviteCode = await inviteUser('admin-keep@udharbook.app', 'viewer');
      final reAccept = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'authorization': 'Bearer $adminToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'invite_code': reInviteCode}),
      );
      expect(reAccept.statusCode, equals(200));
      expect(jsonDecode(reAccept.body)['role'], equals('viewer'));
      expect(app.rbacGuard.getMembership(wsId, adminId), equals(WorkspaceRole.viewer));
    });
  });
}
