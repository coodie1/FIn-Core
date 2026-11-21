import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/sync_models.dart';

void main() {
  late ServerApp app;
  late http.Client client;
  late String serverUrl;
  dynamic serverInstance;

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

  group('T1 & T10: Token Forgery and Tampering Mitigation', () {
    test('rejects forged JWT tokens with 401 Unauthorized', () async {
      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/auth/me'),
        headers: {'authorization': 'Bearer forged.token.signature'},
      );
      expect(res.statusCode, equals(401));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('UNAUTHORIZED'));
    });

    test('rejects tampered tokens with manipulated payload', () async {
      // Validly login User 1
      final loginRes = await client.post(
        Uri.parse('$serverUrl/api/v1/auth/login'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({
          'idToken': 'mock-uid-alice:alice@udharbook.app:Alice',
        }),
      );
      final loginData = jsonDecode(loginRes.body) as Map<String, dynamic>;
      final validToken = loginData['access_token'] as String;

      // Tamper with the token parts
      final parts = validToken.split('.');
      final tamperedPayload = base64Url.encode(
        utf8.encode(
          jsonEncode({
            'uid': 'alice',
            'email': 'alice@udharbook.app',
            'workspaces': {'ws-unauthorized': 'owner'},
          }),
        ),
      );

      final tamperedToken = '${parts[0]}.$tamperedPayload.${parts[2]}';

      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/auth/me'),
        headers: {'authorization': 'Bearer $tamperedToken'},
      );
      expect(res.statusCode, equals(401));
    });
  });

  group('T2: IDOR (Insecure Direct Object Reference) Prevention', () {
    test('rejects access when user attempts to access workspace they do not belong to', () async {
      // Login User who only belongs to 'ws-alice'
      final userClaims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-alice',
          email: 'alice@udharbook.app',
          workspaces: {'ws-alice': 'editor'},
        ),
      );

      final token = userClaims.accessToken;

      // Alice tries to create a transaction in Bob's workspace 'ws-bob'
      final res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/ws-bob/transactions'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'id': 'tx-idor-1',
          'type': 'expense',
          'description': 'Sneaky expense',
          'amount_paisa': 10000,
          'date': DateTime.now().toIso8601String(),
        }),
      );

      // Must be 403 Forbidden
      expect(res.statusCode, equals(403));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('FORBIDDEN'));
    });

    test('rejects sync pull for alien workspace', () async {
      final userClaims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-charlie',
          email: 'charlie@udharbook.app',
          workspaces: {'ws-charlie': 'owner'},
        ),
      );

      final res = await client.get(
        Uri.parse(
          '$serverUrl/api/v1/workspaces/ws-other/sync/pull?since_version=0',
        ),
        headers: {'authorization': 'Bearer ${userClaims.accessToken}'},
      );

      expect(res.statusCode, equals(403));
    });
  });

  group('T4: Privilege Escalation Prevention', () {
    test('viewer role cannot create or modify transactions', () async {
      // User with 'viewer' role in ws-read-only
      final claims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-viewer',
          email: 'viewer@udharbook.app',
          workspaces: {'ws-read-only': 'viewer'},
        ),
      );

      final res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/ws-read-only/transactions'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer ${claims.accessToken}',
        },
        body: jsonEncode({
          'id': 'tx-unauthorized',
          'type': 'expense',
          'description': 'Hacked expense attempt',
          'amount_paisa': 100000,
        }),
      );

      expect(res.statusCode, equals(403));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['error']['code'], equals('FORBIDDEN'));
    });

    test(
      'editor role cannot view audit logs (requires admin or owner)',
      () async {
        // User with 'editor' role
        final claims = app.jwtService.generateTokenPair(
          JwtUserClaims(
            userId: 'user-editor',
            email: 'editor@udharbook.app',
            workspaces: {'ws-active': 'editor'},
          ),
        );

        final res = await client.get(
          Uri.parse('$serverUrl/api/v1/workspaces/ws-active/audit-log'),
          headers: {'authorization': 'Bearer ${claims.accessToken}'},
        );

        expect(res.statusCode, equals(403));
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        expect(body['error']['code'], equals('FORBIDDEN'));
      },
    );

    test('admin role is permitted to view audit logs', () async {
      final claims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-admin',
          email: 'admin@udharbook.app',
          workspaces: {'ws-active': 'admin'},
        ),
      );

      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/ws-active/audit-log'),
        headers: {'authorization': 'Bearer ${claims.accessToken}'},
      );

      expect(res.statusCode, equals(200));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['workspace_id'], equals('ws-active'));
      expect(body['entries'], isA<List>());
    });
  });

  group('T6: SQL Injection Defense', () {
    // Note: Unit/offline smoke test with simulated storage. Full live PostgreSQL 16
    // database-backed integration tests under the unprivileged application role
    // (udharbook_app) are in server/test/postgres_rls_integration_test.dart
    test('handles malicious SQL strings in entity payload safely without injection', () async {
      const workspaceId = '9e0c78c0-6fce-4841-ab2f-e20366b66e65';
      final claims = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'user-admin',
          email: 'admin@udharbook.app',
          workspaces: {workspaceId: 'admin'},
        ),
      );

      const sqlInjectionString = "'; DROP TABLE users; --";

      final res = await client.post(
        Uri.parse('$serverUrl/api/v1/workspaces/$workspaceId/transactions'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer ${claims.accessToken}',
        },
        body: jsonEncode({
          'id': '49e4d580-0a2b-42ef-97b7-5a33118d2777',
          'workspace_id': workspaceId,
          'type': 'expense',
          'description': sqlInjectionString,
          'amount_paisa': 50000,
          'date': DateTime.now().toIso8601String(),
        }),
      );

      // Successfully processed without SQL crashes or table truncation
      expect(res.statusCode, equals(200));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['data']['description'], equals(sqlInjectionString));
    });
  });

  group('SEC-VULN-02: Workspace Audit Log Schema and RLS Compatibility', () {
    const uuid = Uuid();
    final auditWsId = uuid.v4();
    final otherWsId = uuid.v4();
    final ownerUserId = 'user-owner-${uuid.v4()}';
    late String ownerToken;
    late String editorToken;
    late String otherWsOwnerToken;

    setUpAll(() async {
      ownerToken = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: ownerUserId,
              email: 'owner@udharbook.app',
              workspaces: {auditWsId: 'owner'},
            ),
          )
          .accessToken;

      editorToken = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'user-editor-${uuid.v4()}',
              email: 'editor@udharbook.app',
              workspaces: {auditWsId: 'editor'},
            ),
          )
          .accessToken;

      otherWsOwnerToken = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'user-other-${uuid.v4()}',
              email: 'other@udharbook.app',
              workspaces: {otherWsId: 'owner'},
            ),
          )
          .accessToken;

      // Seed audit log records for auditWsId: 1 INSERT, 1 UPDATE, 1 DELETE
      final txnId = uuid.v4();
      final personId = uuid.v4();

      await app.syncService.push(
        workspaceId: auditWsId,
        actorId: ownerUserId,
        changes: [
          SyncChange(
            entityType: 'transaction',
            entityId: txnId,
            action: 'upsert',
            clientVersion: 1,
            data: {
              'id': txnId,
              'workspace_id': auditWsId,
              'type': 'expense',
              'description': 'Office Lunch',
              'amount_paisa': 150000,
              'date': DateTime.now().toUtc().toIso8601String(),
            },
            clientTimestamp: DateTime.now().toUtc(),
          ),
          SyncChange(
            entityType: 'person',
            entityId: personId,
            action: 'upsert',
            clientVersion: 1,
            data: {
              'id': personId,
              'workspace_id': auditWsId,
              'name': 'Bob Supplier',
              'phone': '+923001234567',
            },
            clientTimestamp: DateTime.now().toUtc(),
          ),
        ],
      );

      // Update txn
      await app.syncService.push(
        workspaceId: auditWsId,
        actorId: ownerUserId,
        changes: [
          SyncChange(
            entityType: 'transaction',
            entityId: txnId,
            action: 'upsert',
            clientVersion: 1,
            data: {
              'id': txnId,
              'workspace_id': auditWsId,
              'type': 'expense',
              'description': 'Office Lunch & Coffee',
              'amount_paisa': 175000,
              'date': DateTime.now().toUtc().toIso8601String(),
            },
            clientTimestamp: DateTime.now().toUtc(),
          ),
        ],
      );

      // Delete person
      await app.syncService.push(
        workspaceId: auditWsId,
        actorId: ownerUserId,
        changes: [
          SyncChange(
            entityType: 'person',
            entityId: personId,
            action: 'delete',
            clientVersion: 1,
            data: {},
            clientTimestamp: DateTime.now().toUtc(),
          ),
        ],
      );
    });

    test('retrieves audit log entries containing migration schema keys and backward-compatible aliases', () async {
      final res = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$auditWsId/audit-log'),
        headers: {'authorization': 'Bearer $ownerToken'},
      );

      expect(res.statusCode, equals(200));
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      expect(body['workspace_id'], equals(auditWsId));
      expect(body['count'], greaterThanOrEqualTo(4));
      final entries = body['entries'] as List<dynamic>;
      expect(entries, isNotEmpty);

      // Check the latest entry
      final first = entries.first as Map<String, dynamic>;

      // Official schema keys from migration 004
      expect(first, contains('id'));
      expect(first, contains('entity_type'));
      expect(first, contains('entity_id'));
      expect(first, contains('action'));
      expect(first, contains('actor_id'));
      expect(first, contains('actor_ip'));
      expect(first, contains('actor_user_agent'));
      expect(first, contains('changes'));
      expect(first, contains('snapshot'));
      expect(first, contains('server_version'));
      expect(first, contains('created_at'));

      // Backward-compatible alias keys
      expect(first, contains('table_name'));
      expect(first, contains('record_id'));
      expect(first, contains('changed_by'));
      expect(first, contains('client_ip'));
      expect(first, contains('old_data'));
      expect(first, contains('new_data'));

      expect(first['entity_type'], anyOf(equals('person'), equals('persons')));
      expect(first['table_name'], anyOf(equals('person'), equals('persons')));
      expect(first['entity_id'], equals(first['record_id']));
      expect(first['actor_id'], equals(first['changed_by']));
      expect(first['actor_ip'], equals(first['client_ip']));
    });

    test('supports filtering by entity_type and table_name alias', () async {
      // Filter by entity_type=transaction
      final resEntityType = await client.get(
        Uri.parse(
          '$serverUrl/api/v1/workspaces/$auditWsId/audit-log?entity_type=transaction',
        ),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(resEntityType.statusCode, equals(200));
      final bodyEntityType =
          jsonDecode(resEntityType.body) as Map<String, dynamic>;
      final entriesEntityType = bodyEntityType['entries'] as List<dynamic>;
      expect(entriesEntityType, isNotEmpty);
      for (final e in entriesEntityType) {
        expect(e['entity_type'], equals('transaction'));
      }

      // Filter by table_name=ledger_transactions (alias)
      final resTableName = await client.get(
        Uri.parse(
          '$serverUrl/api/v1/workspaces/$auditWsId/audit-log?table_name=ledger_transactions',
        ),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(resTableName.statusCode, equals(200));
      final bodyTableName =
          jsonDecode(resTableName.body) as Map<String, dynamic>;
      final entriesTableName = bodyTableName['entries'] as List<dynamic>;
      expect(entriesTableName, isNotEmpty);
      for (final e in entriesTableName) {
        expect(
          e['entity_type'],
          anyOf(equals('transaction'), equals('ledger_transactions')),
        );
      }
    });

    test('supports filtering by action (INSERT, UPDATE, DELETE)', () async {
      final resInsert = await client.get(
        Uri.parse(
          '$serverUrl/api/v1/workspaces/$auditWsId/audit-log?action=INSERT',
        ),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(resInsert.statusCode, equals(200));
      final bodyInsert = jsonDecode(resInsert.body) as Map<String, dynamic>;
      final entriesInsert = bodyInsert['entries'] as List<dynamic>;
      expect(entriesInsert, isNotEmpty);
      for (final e in entriesInsert) {
        expect(e['action'], equals('INSERT'));
      }

      final resDelete = await client.get(
        Uri.parse(
          '$serverUrl/api/v1/workspaces/$auditWsId/audit-log?action=DELETE',
        ),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(resDelete.statusCode, equals(200));
      final bodyDelete = jsonDecode(resDelete.body) as Map<String, dynamic>;
      final entriesDelete = bodyDelete['entries'] as List<dynamic>;
      expect(entriesDelete, isNotEmpty);
      for (final e in entriesDelete) {
        expect(e['action'], equals('DELETE'));
      }
    });

    test('supports pagination via limit and offset', () async {
      final resPage1 = await client.get(
        Uri.parse(
          '$serverUrl/api/v1/workspaces/$auditWsId/audit-log?limit=2&offset=0',
        ),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(resPage1.statusCode, equals(200));
      final bodyPage1 = jsonDecode(resPage1.body) as Map<String, dynamic>;
      final entriesPage1 = bodyPage1['entries'] as List<dynamic>;
      expect(entriesPage1.length, equals(2));

      final resPage2 = await client.get(
        Uri.parse(
          '$serverUrl/api/v1/workspaces/$auditWsId/audit-log?limit=2&offset=2',
        ),
        headers: {'authorization': 'Bearer $ownerToken'},
      );
      expect(resPage2.statusCode, equals(200));
      final bodyPage2 = jsonDecode(resPage2.body) as Map<String, dynamic>;
      final entriesPage2 = bodyPage2['entries'] as List<dynamic>;
      expect(entriesPage2.length, greaterThanOrEqualTo(1));
      expect(entriesPage1.first['id'], isNot(equals(entriesPage2.first['id'])));
    });

    test('enforces RBAC and workspace boundaries for audit log', () async {
      // 1. Editor cannot view audit log (403 Forbidden)
      final editorRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$auditWsId/audit-log'),
        headers: {'authorization': 'Bearer $editorToken'},
      );
      expect(editorRes.statusCode, equals(403));

      // 2. User from another workspace cannot view audit log (403 Forbidden)
      final alienRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$auditWsId/audit-log'),
        headers: {'authorization': 'Bearer $otherWsOwnerToken'},
      );
      expect(alienRes.statusCode, equals(403));

      // 3. Unauthenticated request rejected (401 Unauthorized)
      final unauthRes = await client.get(
        Uri.parse('$serverUrl/api/v1/workspaces/$auditWsId/audit-log'),
      );
      expect(unauthRes.statusCode, equals(401));
    });
  });

  group(
    'SEC-VULN-03: Member Removal & Stale JWT Revocation Penetration Tests',
    () {
      test('removes member, revokes access immediately, and prevents stale JWT abuse', () async {
        // 1. Owner creates workspace
        final ownerUserId = const Uuid().v4();
        final ownerToken = app.jwtService
            .generateTokenPair(
              JwtUserClaims(
                userId: ownerUserId,
                email: 'owner-sec03@udharbook.app',
                workspaces: {},
              ),
            )
            .accessToken;

        final createWsRes = await client.post(
          Uri.parse('$serverUrl/api/v1/workspaces'),
          headers: {
            'authorization': 'Bearer $ownerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'name': 'SEC03 Revocation Test WS',
            'type': 'business',
          }),
        );
        expect(createWsRes.statusCode, equals(200));
        final wsData = jsonDecode(createWsRes.body) as Map<String, dynamic>;
        final wsId = wsData['id'] as String;

        // 2. Owner invites a member as editor
        final inviteRes = await client.post(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/invitations'),
          headers: {
            'authorization': 'Bearer $ownerToken',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'email': 'member-sec03@udharbook.app',
            'role': 'editor',
          }),
        );
        expect(inviteRes.statusCode, equals(200));
        final inviteData = jsonDecode(inviteRes.body) as Map<String, dynamic>;
        final inviteCode = inviteData['invite_code'] as String;

        // 3. Member accepts invitation
        final memberUserId = const Uuid().v4();
        final memberToken = app.jwtService
            .generateTokenPair(
              JwtUserClaims(
                userId: memberUserId,
                email: 'member-sec03@udharbook.app',
                workspaces: {wsId: 'editor'},
              ),
            )
            .accessToken;

        final acceptRes = await client.post(
          Uri.parse('$serverUrl/api/v1/invitations/accept'),
          headers: {
            'authorization': 'Bearer $memberToken',
            'content-type': 'application/json',
          },
          body: jsonEncode({'invite_code': inviteCode}),
        );
        expect(acceptRes.statusCode, equals(200));

        // 4. Member can access workspace members list
        final memberListRes1 = await client.get(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/members'),
          headers: {'authorization': 'Bearer $memberToken'},
        );
        expect(memberListRes1.statusCode, equals(200));
        final memberList1 =
            jsonDecode(memberListRes1.body)['members'] as List<dynamic>;
        expect(memberList1.any((m) => m['id'] == memberUserId), isTrue);

        // 5. Member tries to remove owner -> forbidden (403)
        final unauthorizedRemoveRes = await client.delete(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/members/$ownerUserId'),
          headers: {'authorization': 'Bearer $memberToken'},
        );
        expect(unauthorizedRemoveRes.statusCode, equals(403));

        // 6. Owner cannot remove self (workspace owner protection)
        final ownerSelfRemoveRes = await client.delete(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/members/$ownerUserId'),
          headers: {'authorization': 'Bearer $ownerToken'},
        );
        expect(ownerSelfRemoveRes.statusCode, equals(403));

        // 7. Owner removes member
        final removeRes = await client.delete(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/members/$memberUserId'),
          headers: {'authorization': 'Bearer $ownerToken'},
        );
        expect(removeRes.statusCode, equals(200));
        final removeBody = jsonDecode(removeRes.body) as Map<String, dynamic>;
        expect(removeBody['status'], equals('removed'));
        expect(removeBody['member_id'], equals(memberUserId));

        // 8. Revoked member immediately attempts to view members with previously issued valid token
        final memberListRes2 = await client.get(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/members'),
          headers: {'authorization': 'Bearer $memberToken'},
        );
        expect(
          memberListRes2.statusCode,
          equals(403),
          reason: 'Revoked member must be immediately denied access',
        );

        // 9. Revoked member attempts to create transaction with valid token
        final createTxnRes = await client.post(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/transactions'),
          headers: {
            'authorization': 'Bearer $memberToken',
            'content-type': 'application/json',
          },
          body: jsonEncode({
            'id': const Uuid().v4(),
            'type': 'expense',
            'description': 'Disallowed transaction after revocation',
            'amount_paisa': 5000,
            'date': DateTime.now().toUtc().toIso8601String(),
          }),
        );
        expect(createTxnRes.statusCode, equals(403));

        // 10. Owner still has full access
        final ownerListRes = await client.get(
          Uri.parse('$serverUrl/api/v1/workspaces/$wsId/members'),
          headers: {'authorization': 'Bearer $ownerToken'},
        );
        expect(ownerListRes.statusCode, equals(200));
        final ownerList =
            jsonDecode(ownerListRes.body)['members'] as List<dynamic>;
        expect(ownerList.any((m) => m['id'] == ownerUserId), isTrue);
        expect(ownerList.any((m) => m['id'] == memberUserId), isFalse);
      });
    },
  );
}
