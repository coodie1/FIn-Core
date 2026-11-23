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

  group('SEC-P2-05: Sensitive REST Mutation Audit Logging Unit & API Suite', () {
    final ownerId = uuid.v4();
    final adminId = uuid.v4();
    final editorId = uuid.v4();
    final viewerId = uuid.v4();
    final externalUserId = uuid.v4();

    late String wsId;
    late String ownerToken;
    late String adminToken;
    late String editorToken;
    late String viewerToken;
    late String externalToken;

    setUp(() async {
      // 1. Create workspace via API as owner
      ownerToken = createToken(
        userId: ownerId,
        email: 'owner@udharbook.test',
      );

      final wsRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $ownerToken',
        },
        body: jsonEncode({
          'name': 'Audit Log Test Workspace',
          'type': 'business',
          'color': '#0F766E',
          'description': 'Workspace for audit log testing',
        }),
      );
      expect(wsRes.statusCode, equals(200));
      final wsData = jsonDecode(wsRes.body) as Map<String, dynamic>;
      wsId = wsData['id'] as String;

      // Setup other users and memberships
      app.rbacGuard.addMembership(wsId, ownerId, WorkspaceRole.owner);
      app.rbacGuard.addMembership(wsId, adminId, WorkspaceRole.admin);
      app.rbacGuard.addMembership(wsId, editorId, WorkspaceRole.editor);
      app.rbacGuard.addMembership(wsId, viewerId, WorkspaceRole.viewer);

      ownerToken = createToken(
        userId: ownerId,
        email: 'owner@udharbook.test',
        workspaces: {wsId: 'owner'},
      );
      adminToken = createToken(
        userId: adminId,
        email: 'admin@udharbook.test',
        workspaces: {wsId: 'admin'},
      );
      editorToken = createToken(
        userId: editorId,
        email: 'editor@udharbook.test',
        workspaces: {wsId: 'editor'},
      );
      viewerToken = createToken(
        userId: viewerId,
        email: 'viewer@udharbook.test',
        workspaces: {wsId: 'viewer'},
      );
      externalToken = createToken(
        userId: externalUserId,
        email: 'external@udharbook.test',
      );
    });

    test('Workspace creation produces audit log record', () async {
      final auditRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=workspace'),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(auditRes.statusCode, equals(200));
      final body = jsonDecode(auditRes.body) as Map<String, dynamic>;
      final entries = body['entries'] as List;
      expect(entries.isNotEmpty, isTrue);

      final wsEntry = entries.firstWhere((e) => e['entity_type'] == 'workspace');
      expect(wsEntry['action'], equals('CREATE'));
      expect(wsEntry['entity_id'], equals(wsId));
      expect(wsEntry['actor_id'], equals(ownerId));
      expect(wsEntry['snapshot'], isNotNull);
      expect(wsEntry['snapshot']['name'], equals('Audit Log Test Workspace'));
    });

    test('Person creation produces audit log record', () async {
      final personRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/persons'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({
          'name': 'Rahul Sharma',
          'phone': '+919876543210',
          'notes': 'Test contact',
        }),
      );
      expect(personRes.statusCode, anyOf([200, 201]));
      final personData = jsonDecode(personRes.body) as Map<String, dynamic>;
      final personId = (personData['id'] ?? personData['data']?['id']) as String;

      final auditRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=person'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(auditRes.statusCode, equals(200));
      final body = jsonDecode(auditRes.body) as Map<String, dynamic>;
      final entries = body['entries'] as List;

      final personEntry = entries.firstWhere((e) => e['entity_id'] == personId);
      expect(personEntry['entity_type'], equals('person'));
      expect(personEntry['action'], equals('CREATE'));
      expect(personEntry['actor_id'], equals(editorId));
      expect(personEntry['snapshot']['name'], equals('Rahul Sharma'));
      expect(personEntry['snapshot']['has_phone'], equals(true));
    });

    test('Financial transaction create & delete produces audit log records', () async {
      // 1. Create person
      final personRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/persons'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({
          'name': 'Amit Verma',
          'phone': '+919876543211',
        }),
      );
      expect(personRes.statusCode, anyOf([200, 201]));
      final personData = jsonDecode(personRes.body) as Map<String, dynamic>;
      final personId = (personData['id'] ?? personData['data']?['id']) as String;

      // 2. Create financial transaction
      final txRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/transactions'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({
          'description': 'Advance payment',
          'amount_paisa': 500000, // 5000.00 INR
          'type': 'debtGiven',
          'date': DateTime.now().toIso8601String(),
          'payment_method': 'cash',
          'category': 'General',
          'notes': 'Advance payment note',
          'parties': [
            {'person_id': personId, 'role': 'recipient', 'amount_paisa': 500000}
          ],
        }),
      );
      expect(txRes.statusCode, anyOf([200, 201]));
      final txData = jsonDecode(txRes.body) as Map<String, dynamic>;
      final txId = (txData['id'] ?? txData['data']?['id']) as String;

      // Verify transaction CREATE audit
      final auditCreateRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=transaction&action=CREATE'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(auditCreateRes.statusCode, equals(200));
      final createBody = jsonDecode(auditCreateRes.body) as Map<String, dynamic>;
      final createEntries = createBody['entries'] as List;

      final txCreateEntry = createEntries.firstWhere((e) => e['entity_id'] == txId);
      expect(txCreateEntry['entity_type'], equals('transaction'));
      expect(txCreateEntry['action'], equals('CREATE'));
      expect(txCreateEntry['actor_id'], equals(editorId));
      expect(txCreateEntry['snapshot']['amount_paisa'], equals(500000));
      expect(txCreateEntry['snapshot']['type'], equals('debtGiven'));

      // 3. Delete financial transaction
      final delTxRes = await client.delete(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/transactions/$txId'),
        headers: {'authorization': 'Bearer $editorToken'},
      );
      expect(delTxRes.statusCode, equals(200));

      // Verify transaction DELETE audit
      final auditDelRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=transaction&action=DELETE'),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(auditDelRes.statusCode, equals(200));
      final delBody = jsonDecode(auditDelRes.body) as Map<String, dynamic>;
      final delEntries = delBody['entries'] as List;

      final txDelEntry = delEntries.firstWhere((e) => e['entity_id'] == txId);
      expect(txDelEntry['entity_type'], equals('transaction'));
      expect(txDelEntry['action'], equals('DELETE'));
      expect(txDelEntry['actor_id'], equals(editorId));
      expect(txDelEntry['snapshot']['is_deleted'], equals(true));
    });

    test('Shared expense creation produces audit log record with participant breakdown', () async {
      // 1. Create two persons for the expense
      final p1Res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/persons'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({'name': 'Alice'}),
      );
      expect(p1Res.statusCode, anyOf([200, 201]));
      final p1Data = jsonDecode(p1Res.body) as Map<String, dynamic>;
      final p1Id = (p1Data['id'] ?? p1Data['data']?['id']) as String;

      final p2Res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/persons'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({'name': 'Bob'}),
      );
      expect(p2Res.statusCode, anyOf([200, 201]));
      final p2Data = jsonDecode(p2Res.body) as Map<String, dynamic>;
      final p2Id = (p2Data['id'] ?? p2Data['data']?['id']) as String;

      // 2. Create shared expense
      final expRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/shared-expenses'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({
          'description': 'Team Lunch',
          'total_paisa': 200000,
          'split_method': 'equal',
          'date': DateTime.now().toIso8601String(),
          'participants': [
            {'person_id': p1Id, 'assigned_share_paisa': 100000},
            {'person_id': p2Id, 'assigned_share_paisa': 100000},
          ],
        }),
      );
      expect(expRes.statusCode, anyOf([200, 201]));
      final expData = jsonDecode(expRes.body) as Map<String, dynamic>;
      final expId = (expData['id'] ?? expData['data']?['id']) as String;

      // Verify shared expense audit
      final auditRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=shared_expense'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(auditRes.statusCode, equals(200));
      final entries = (jsonDecode(auditRes.body) as Map<String, dynamic>)['entries'] as List;

      final expEntry = entries.firstWhere((e) => e['entity_id'] == expId);
      expect(expEntry['entity_type'], equals('shared_expense'));
      expect(expEntry['action'], equals('CREATE'));
      expect(expEntry['actor_id'], equals(editorId));
      expect(expEntry['snapshot']['total_paisa'], equals(200000));
      expect(expEntry['snapshot']['participant_count'], equals(2));
    });

    test('Settlement creation produces audit log record', () async {
      // 1. Create two persons
      final p1Res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/persons'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({'name': 'Suresh'}),
      );
      expect(p1Res.statusCode, anyOf([200, 201]));
      final p1Data = jsonDecode(p1Res.body) as Map<String, dynamic>;
      final p1Id = (p1Data['id'] ?? p1Data['data']?['id']) as String;

      final p2Res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/persons'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({'name': 'Ramesh'}),
      );
      expect(p2Res.statusCode, anyOf([200, 201]));
      final p2Data = jsonDecode(p2Res.body) as Map<String, dynamic>;
      final p2Id = (p2Data['id'] ?? p2Data['data']?['id']) as String;

      // 2. Create settlement
      final stRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/settlements'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $editorToken',
        },
        body: jsonEncode({
          'from_person_id': p1Id,
          'to_person_id': p2Id,
          'amount_paisa': 150000,
          'payment_method': 'mobileWallet',
          'date': DateTime.now().toIso8601String(),
          'notes': 'Cleared split balance',
        }),
      );
      expect(stRes.statusCode, anyOf([200, 201]));
      final stData = jsonDecode(stRes.body) as Map<String, dynamic>;
      final stId = (stData['id'] ?? stData['data']?['id']) as String;

      // Verify settlement audit
      final auditRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=settlement'),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(auditRes.statusCode, equals(200));
      final entries = (jsonDecode(auditRes.body) as Map<String, dynamic>)['entries'] as List;

      final stEntry = entries.firstWhere((e) => e['entity_id'] == stId);
      expect(stEntry['entity_type'], equals('settlement'));
      expect(stEntry['action'], equals('CREATE'));
      expect(stEntry['actor_id'], equals(editorId));
      expect(stEntry['snapshot']['amount_paisa'], equals(150000));
      expect(stEntry['snapshot']['from_person_id'], equals(p1Id));
      expect(stEntry['snapshot']['to_person_id'], equals(p2Id));
    });

    test('Workspace invitation lifecycle (create, revoke, accept) produces audit logs', () async {
      // 1. Create invitation
      final inviteRes = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $adminToken',
        },
        body: jsonEncode({
          'email': 'newmember@udharbook.test',
          'role': 'editor',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteData = jsonDecode(inviteRes.body) as Map<String, dynamic>;
      final inviteId = inviteData['id'] as String;
      final inviteCode = inviteData['invite_code'] as String;

      // Verify invitation CREATE audit
      final auditRes1 = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=workspace_invitation&action=CREATE'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(auditRes1.statusCode, equals(200));
      final entries1 = (jsonDecode(auditRes1.body) as Map<String, dynamic>)['entries'] as List;
      final createEntry = entries1.firstWhere((e) => e['entity_id'] == inviteId);
      expect(createEntry['action'], equals('CREATE'));
      expect(createEntry['actor_id'], equals(adminId));
      expect(createEntry['snapshot']['invited_email'], equals('newmember@udharbook.test'));
      expect(createEntry['snapshot']['role'], equals('editor'));

      // 2. Accept invitation as new member
      final newMemberId = uuid.v4();
      final newMemberToken = createToken(
        userId: newMemberId,
        email: 'newmember@udharbook.test',
      );

      final acceptRes = await client.post(
        Uri.parse('$serverUrl/api/v1/invitations/accept'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $newMemberToken',
        },
        body: jsonEncode({'invite_code': inviteCode}),
      );
      expect(acceptRes.statusCode, equals(200));

      // Verify acceptance audits: workspace_invitation UPDATE + workspace_membership CREATE
      final auditAcceptRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?action=UPDATE'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(auditAcceptRes.statusCode, equals(200));
      final updateEntries = (jsonDecode(auditAcceptRes.body) as Map<String, dynamic>)['entries'] as List;
      final acceptEntry = updateEntries.firstWhere((e) => e['entity_id'] == inviteId);
      expect(acceptEntry['entity_type'], equals('workspace_invitation'));
      expect(acceptEntry['action'], equals('UPDATE'));
      expect(acceptEntry['actor_id'], equals(newMemberId));
      expect(acceptEntry['snapshot']['status'], equals('accepted'));

      // 3. Create another invitation and revoke it
      final invite2Res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $adminToken',
        },
        body: jsonEncode({
          'email': 'revokeme@udharbook.test',
          'role': 'viewer',
        }),
      );
      expect(invite2Res.statusCode, equals(200));
      final invite2Id = (jsonDecode(invite2Res.body) as Map<String, dynamic>)['id'] as String;

      final revokeRes = await client.delete(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations/$invite2Id'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(revokeRes.statusCode, equals(200));

      // Verify revocation audit
      final auditRevokeRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?action=REVOKE'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(auditRevokeRes.statusCode, equals(200));
      final revokeEntries = (jsonDecode(auditRevokeRes.body) as Map<String, dynamic>)['entries'] as List;
      final revokeEntry = revokeEntries.firstWhere((e) => e['entity_id'] == invite2Id);
      expect(revokeEntry['entity_type'], equals('workspace_invitation'));
      expect(revokeEntry['action'], equals('REVOKE'));
      expect(revokeEntry['actor_id'], equals(adminId));
      expect(revokeEntry['snapshot']['status'], equals('revoked'));
    });

    test('Member role change and member removal produce audit records', () async {
      // 1. Update member role (change editorId to viewer)
      final updateRoleRes = await client.put(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/members/$editorId/role'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $adminToken',
        },
        body: jsonEncode({'role': 'viewer'}),
      );
      expect(updateRoleRes.statusCode, equals(200));

      // Verify member role update audit
      final auditRoleRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=workspace_membership&action=UPDATE'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(auditRoleRes.statusCode, equals(200));
      final roleEntries = (jsonDecode(auditRoleRes.body) as Map<String, dynamic>)['entries'] as List;
      final roleEntry = roleEntries.firstWhere((e) => e['entity_id'] == editorId);
      expect(roleEntry['action'], equals('UPDATE'));
      expect(roleEntry['actor_id'], equals(adminId));
      expect(roleEntry['changes']['role'], equals('editor'));
      expect(roleEntry['snapshot']['role'], equals('viewer'));

      // 2. Remove member
      final removeRes = await client.delete(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/members/$editorId'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(removeRes.statusCode, equals(200));

      // Verify member DELETE audit
      final auditDelRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?entity_type=workspace_membership&action=DELETE'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(auditDelRes.statusCode, equals(200));
      final delEntries = (jsonDecode(auditDelRes.body) as Map<String, dynamic>)['entries'] as List;
      final delEntry = delEntries.firstWhere((e) => e['entity_id'] == editorId);
      expect(delEntry['action'], equals('DELETE'));
      expect(delEntry['actor_id'], equals(adminId));
      expect(delEntry['snapshot']['is_active'], equals(false));
    });

    test('Authentication session revocation produces user-level audit log without workspace_id', () async {
      final userXId = uuid.v4();
      final userXTokenPair = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: userXId,
          email: 'userx@udharbook.test',
          deviceId: 'device-test-1',
          workspaces: const {},
        ),
      );

      // Record refresh token
      await app.authRoutes.recordRefreshToken(
        userId: userXId,
        refreshToken: userXTokenPair.refreshToken,
        deviceId: 'device-test-1',
      );

      // 1. Revoke single session
      final delSessionRes = await client.delete(
        Uri.parse('$serverUrl/api/v1/auth/sessions/device-test-1'),
        headers: {
          'authorization': 'Bearer ${userXTokenPair.accessToken}',
        },
      );
      // If found by id or device
      expect(delSessionRes.statusCode, anyOf([200, 404]));

      // 2. Revoke all sessions
      final revokeAllRes = await client.post(
        Uri.parse('$serverUrl/api/v1/auth/sessions/revoke-all'),
        headers: {
          'authorization': 'Bearer ${userXTokenPair.accessToken}',
        },
      );
      expect(revokeAllRes.statusCode, equals(200));

      // Inspect in-memory audit log for userX
      final userAudit = app.syncService.getAuditLog(
        workspaceId: '',
        tableName: 'session',
      );
      expect(userAudit.isNotEmpty, isTrue);
      final revokeAllAudit = userAudit.firstWhere(
        (e) => e['actor_id'] == userXId && e['action'] == 'REVOKE',
      );
      expect(revokeAllAudit['entity_type'], equals('session'));
      expect(revokeAllAudit['workspace_id'], isNull);
    });

    test('Sensitive data minimization: logs never contain passwords, tokens, or private secrets', () async {
      final auditRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log?limit=200'),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(auditRes.statusCode, equals(200));
      final rawBody = auditRes.body.toLowerCase();

      // Verify no sensitive tokens or passwords leaked
      expect(rawBody.contains('refreshtoken'), isFalse);
      expect(rawBody.contains('refresh_token'), isFalse);
      expect(rawBody.contains('idtoken'), isFalse);
      expect(rawBody.contains('id_token'), isFalse);
      expect(rawBody.contains('password'), isFalse);
      expect(rawBody.contains('secret'), isFalse);
    });

    test('RBAC authorization on audit-log endpoint', () async {
      // 1. Viewer cannot view audit log -> 403 Forbidden
      final viewerRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log'),
        headers: {'authorization': 'Bearer $viewerToken'},
      );
      expect(viewerRes.statusCode, equals(403));

      // 2. Editor cannot view audit log -> 403 Forbidden
      final editorRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log'),
        headers: {'authorization': 'Bearer $editorToken'},
      );
      expect(editorRes.statusCode, equals(403));

      // 3. External user cannot view audit log -> 403 Forbidden
      final externalRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log'),
        headers: {'authorization': 'Bearer $externalToken'},
      );
      expect(externalRes.statusCode, equals(403));

      // 4. Admin and Owner can view audit log -> 200 OK
      final adminRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log'),
        headers: {'authorization': 'Bearer $adminToken'},
      );
      expect(adminRes.statusCode, equals(200));

      final ownerRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$wsId/audit-log'),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(ownerRes.statusCode, equals(200));
    });
  });
}
