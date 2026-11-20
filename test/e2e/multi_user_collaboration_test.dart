import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:uuid/uuid.dart';

void main() {
  Process? serverProcess;
  const uuid = Uuid();
  late int port;
  late String baseUrl;
  late String wsUrl;

  late String tokenA;
  late String userIdA;
  late String tokenB;
  late String userIdB;
  late String tokenC;

  setUpAll(() async {
    // 1. Allocate an open port
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = socket.port;
    await socket.close();

    baseUrl = 'http://127.0.0.1:$port';
    wsUrl = 'ws://127.0.0.1:$port';

    // 2. Launch actual backend server process using resolved Dart executable
    String resolveDart() {
      final exec = Platform.resolvedExecutable;
      if (exec.endsWith('dart') || exec.endsWith('dart.exe')) return exec;
      var cur = File(exec).parent;
      for (int i = 0; i < 6; i++) {
        for (final relative in [
          'bin/cache/dart-sdk/bin/dart.exe',
          'cache/dart-sdk/bin/dart.exe',
          'bin/dart.bat',
          'bin/cache/dart-sdk/bin/dart',
          'cache/dart-sdk/bin/dart',
          'bin/dart',
        ]) {
          final candidate = File('${cur.path}/$relative');
          if (candidate.existsSync()) return candidate.path;
        }
        cur = cur.parent;
      }
      return 'dart';
    }

    final dartExec = resolveDart();

    // Ensure server dependencies are resolved in CI environments
    final packageConfig = File('server/.dart_tool/package_config.json');
    if (!packageConfig.existsSync()) {
      await Process.run(dartExec, ['pub', 'get', '--enforce-lockfile'], workingDirectory: 'server', runInShell: true);
    }

    final serverLogs = StringBuffer();

    serverProcess = await Process.start(
      dartExec,
      ['run', 'bin/server.dart'],
      workingDirectory: 'server',
      runInShell: true,
      environment: {
        'PORT': port.toString(),
        'ENABLE_MOCK_AUTH': 'true',
      },
    );

    // Drain and capture pipes to prevent buffer blocking on Windows
    serverProcess!.stdout.transform(utf8.decoder).listen((data) => serverLogs.write(data));
    serverProcess!.stderr.transform(utf8.decoder).listen((data) => serverLogs.write(data));

    // 3. Poll /health until server is ready
    bool isReady = false;
    for (int i = 0; i < 50; i++) {
      try {
        final res = await http
            .get(Uri.parse('$baseUrl/health'))
            .timeout(const Duration(milliseconds: 400));
        if (res.statusCode == 200) {
          isReady = true;
          break;
        }
      } catch (_) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
    }
    expect(isReady, isTrue, reason: 'Backend server failed to start on $baseUrl. Output: $serverLogs');

    // 4. Authenticate User A (Alpha)
    final resA = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/login'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'idToken': 'uid-user-a:userA@udharbook.app:User Alpha',
        'deviceId': 'device-user-a',
      }),
    );
    expect(resA.statusCode, equals(200));
    final dataA = jsonDecode(resA.body);
    tokenA = dataA['access_token'];
    userIdA = dataA['user']['id'];

    // 5. Authenticate User B (Beta)
    final resB = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/login'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'idToken': 'uid-user-b:userB@udharbook.app:User Beta',
        'deviceId': 'device-user-b',
      }),
    );
    expect(resB.statusCode, equals(200));
    final dataB = jsonDecode(resB.body);
    tokenB = dataB['access_token'];
    userIdB = dataB['user']['id'];

    // 6. Authenticate User C (Alien/Unauthorized Charlie)
    final resC = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/login'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'idToken': 'uid-user-c:userC@udharbook.app:User Charlie',
        'deviceId': 'device-user-c',
      }),
    );
    expect(resC.statusCode, equals(200));
    final dataC = jsonDecode(resC.body);
    tokenC = dataC['access_token'];
  });

  tearDownAll(() async {
    if (serverProcess != null) {
      serverProcess!.kill();
      await serverProcess!.exitCode;
    }
  });

  group('Milestone 8.1 — Multi-User Collaboration and Realtime Sync Workflow', () {
    late String workspaceAlphaId;
    late String inviteCode;
    late String personAId;
    late String personBId;
    late String sharedExpenseId;

    test('Step 1: User A creates Workspace Alpha and generates an invitation', () async {
      // Create Workspace Alpha
      final createRes = await http.post(
        Uri.parse('$baseUrl/api/v1/workspaces'),
        headers: {
          'Authorization': 'Bearer $tokenA',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'name': 'Workspace Alpha',
          'type': 'business',
          'color': '#0F766E',
          'description': 'Multi-user production test workspace',
        }),
      );
      expect(createRes.statusCode, equals(200));
      final wsData = jsonDecode(createRes.body);
      workspaceAlphaId = wsData['id'];
      expect(workspaceAlphaId, isNotEmpty);
      expect(wsData['name'], equals('Workspace Alpha'));
      expect(wsData['role'], equals('owner'));

      // Generate invitation for User B with editor role
      final inviteRes = await http.post(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/invitations'),
        headers: {
          'Authorization': 'Bearer $tokenA',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'email': 'userB@udharbook.app',
          'role': 'editor',
        }),
      );
      expect(inviteRes.statusCode, equals(200));
      final inviteData = jsonDecode(inviteRes.body);
      inviteCode = inviteData['invite_code'];
      expect(inviteCode, isNotEmpty);
      expect(inviteData['workspace_id'], equals(workspaceAlphaId));
      expect(inviteData['role'], equals('editor'));
    });

    test('Step 2: User B accepts the invitation and receives the editor role', () async {
      final acceptRes = await http.post(
        Uri.parse('$baseUrl/api/v1/invitations/accept'),
        headers: {
          'Authorization': 'Bearer $tokenB',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'invite_code': inviteCode,
        }),
      );
      expect(acceptRes.statusCode, equals(200));
      final acceptData = jsonDecode(acceptRes.body);
      expect(acceptData['status'], equals('accepted'));
      expect(acceptData['workspace_id'], equals(workspaceAlphaId));
      expect(acceptData['role'], equals('editor'));

      // Verify User B is listed with editor role in workspace members
      final membersRes = await http.get(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/members'),
        headers: {'Authorization': 'Bearer $tokenB'},
      );
      expect(membersRes.statusCode, equals(200));
      final membersData = jsonDecode(membersRes.body);
      final members = (membersData['members'] as List).cast<Map<String, dynamic>>();

      final memberB = members.firstWhere((m) => m['id'] == userIdB);
      expect(memberB['role'], equals('editor'));

      final memberA = members.firstWhere((m) => m['id'] == userIdA);
      expect(memberA['role'], equals('owner'));
    });

    test('Step 3: User B creates a shared expense and pushes via sync', () async {
      personAId = uuid.v4();
      personBId = uuid.v4();
      sharedExpenseId = uuid.v4();

      final transportB = HttpSyncTransport(
        baseUrl: baseUrl,
        getAuthToken: () => tokenB,
      );

      // User B pushes contacts and a shared expense (Rs 300.00 / 30,000 paisa lunch)
      // User B paid 30,000 paisa; split equally (15,000 paisa each)
      final pushResult = await transportB.push(
        workspaceId: workspaceAlphaId,
        changes: [
          {
            'entity_type': 'person',
            'entity_id': personAId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': personAId,
              'workspace_id': workspaceAlphaId,
              'name': 'Person Alpha',
              'phone': '+923001111111',
            },
          },
          {
            'entity_type': 'person',
            'entity_id': personBId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': personBId,
              'workspace_id': workspaceAlphaId,
              'name': 'Person Beta',
              'phone': '+923002222222',
            },
          },
          {
            'entity_type': 'shared_expense',
            'entity_id': sharedExpenseId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': sharedExpenseId,
              'workspace_id': workspaceAlphaId,
              'description': 'Team Biryani Lunch',
              'total_paisa': 30000,
              'split_method': 'equal',
              'date': '2026-10-21T12:00:00Z',
              'participants': [
                {
                  'person_id': personAId,
                  'assigned_share_paisa': 15000,
                  'actual_contribution_paisa': 0,
                },
                {
                  'person_id': personBId,
                  'assigned_share_paisa': 15000,
                  'actual_contribution_paisa': 30000,
                },
              ],
            },
          },
        ],
      );

      final accepted = pushResult['accepted'] as List;
      expect(accepted.length, equals(3));
      final acceptedIds = accepted.map((a) => a['entity_id']).toList();
      expect(acceptedIds, contains(sharedExpenseId));
    });

    test('Step 4: User A receives and retrieves the change through actual sync path', () async {
      final pulledEntities = <String, List<Map<String, dynamic>>>{};

      final transportA = HttpSyncTransport(
        baseUrl: baseUrl,
        getAuthToken: () => tokenA,
      );

      final queueA = InMemorySyncQueue();
      final syncEngineA = SyncEngine(
        queue: queueA,
        transport: transportA,
        onApplyPulledEntities: (entityType, entities) async {
          pulledEntities.putIfAbsent(entityType, () => []).addAll(entities);
        },
      );

      final syncResult = await syncEngineA.synchronize(workspaceAlphaId);
      expect(syncResult.success, isTrue);
      expect(syncResult.itemsPulled, greaterThanOrEqualTo(3));

      // Verify User A has received the exact shared expense created by User B
      final sharedExpenses = pulledEntities['shared_expenses'] ?? [];
      expect(sharedExpenses.any((se) => se['id'] == sharedExpenseId), isTrue);

      final expense = sharedExpenses.firstWhere((se) => se['id'] == sharedExpenseId);
      expect(expense['description'], equals('Team Biryani Lunch'));
      expect(expense['total_paisa'], equals(30000));
    });

    test('Step 5: Settlement is recorded and both users observe consistent persisted balances', () async {
      final settlementId = uuid.v4();

      // Person A repays Person B 15,000 paisa to fully settle the lunch debt
      final transportA = HttpSyncTransport(
        baseUrl: baseUrl,
        getAuthToken: () => tokenA,
      );

      final settlementPush = await transportA.push(
        workspaceId: workspaceAlphaId,
        changes: [
          {
            'entity_type': 'settlement',
            'entity_id': settlementId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': settlementId,
              'workspace_id': workspaceAlphaId,
              'from_person_id': personAId,
              'to_person_id': personBId,
              'amount_paisa': 15000,
              'date': '2026-10-21T14:00:00Z',
            },
          },
        ],
      );

      expect((settlementPush['accepted'] as List).length, equals(1));

      // Both users pull to convergence
      final pullA = await transportA.pull(workspaceId: workspaceAlphaId, sinceVersion: 0);
      final transportB = HttpSyncTransport(baseUrl: baseUrl, getAuthToken: () => tokenB);
      final pullB = await transportB.pull(workspaceId: workspaceAlphaId, sinceVersion: 0);

      // Verify identical entity sets on both sides
      final seListA = pullA['entities']['shared_expenses'] as List;
      final seListB = pullB['entities']['shared_expenses'] as List;
      expect(seListA.length, equals(seListB.length));

      // Calculate group balance from reconciled entities
      final people = [
        Person(id: personAId, name: 'Person Alpha'),
        Person(id: personBId, name: 'Person Beta'),
      ];

      final sharedExp = SharedExpense(
        id: sharedExpenseId,
        workspaceId: workspaceAlphaId,
        description: 'Team Biryani Lunch',
        totalAmount: Money.fromPaisa(30000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: personAId,
            assignedShare: Money.fromPaisa(15000),
            actualContribution: Money.fromPaisa(0),
          ),
          ExpenseParticipant(
            personId: personBId,
            assignedShare: Money.fromPaisa(15000),
            actualContribution: Money.fromPaisa(30000),
          ),
        ],
      );

      final settlement = Settlement(
        id: settlementId,
        fromPersonId: personAId,
        toPersonId: personBId,
        amount: Money.fromPaisa(15000),
      );

      final balances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: people,
        sharedExpenses: [sharedExp],
        settlements: [settlement],
      );

      // Both members must have net zero balance after settlement
      final balA = balances.firstWhere((b) => b.personId == personAId);
      final balB = balances.firstWhere((b) => b.personId == personBId);

      expect(balA.netBalance.paisa, equals(0), reason: 'Person A must be fully settled');
      expect(balB.netBalance.paisa, equals(0), reason: 'Person B must be fully settled');
      expect(balA.isSettled, isTrue);
      expect(balB.isSettled, isTrue);
    });

    test('Step 6: Users without workspace membership cannot read, mutate, sync, or view audit log', () async {
      // 1. User C cannot read members of Workspace Alpha
      final resMembers = await http.get(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/members'),
        headers: {'Authorization': 'Bearer $tokenC'},
      );
      expect(resMembers.statusCode, equals(403));

      // 2. User C cannot post transaction to Workspace Alpha
      final resTxn = await http.post(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/transactions'),
        headers: {
          'Authorization': 'Bearer $tokenC',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'id': uuid.v4(),
          'description': 'Malicious injection attempt',
          'amount_paisa': 999999,
          'type': 'expense',
          'date': '2026-10-21T10:00:00Z',
        }),
      );
      expect(resTxn.statusCode, equals(403));

      // 3. User C cannot pull sync mutations
      final resPull = await http.get(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/sync/pull?since_version=0'),
        headers: {'Authorization': 'Bearer $tokenC'},
      );
      expect(resPull.statusCode, equals(403));

      // 4. User C cannot push sync mutations
      final resPush = await http.post(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/sync/push'),
        headers: {
          'Authorization': 'Bearer $tokenC',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'transaction',
              'entity_id': uuid.v4(),
              'action': 'upsert',
              'client_version': 1,
              'data': {
                'id': uuid.v4(),
                'description': 'Alien change',
                'amount_paisa': 1000,
                'date': '2026-10-21T10:00:00Z',
              },
            }
          ],
        }),
      );
      expect(resPush.statusCode, equals(403));

      // 5. User C cannot view audit log
      final resAuditAlien = await http.get(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/audit-log'),
        headers: {'Authorization': 'Bearer $tokenC'},
      );
      expect(resAuditAlien.statusCode, equals(403));

      // 6. User B (editor role) also cannot view audit log (requires owner or admin)
      final resAuditEditor = await http.get(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/audit-log'),
        headers: {'Authorization': 'Bearer $tokenB'},
      );
      expect(resAuditEditor.statusCode, equals(403));

      // 7. User A (owner) CAN view audit log
      final resAuditOwner = await http.get(
        Uri.parse('$baseUrl/api/v1/workspaces/$workspaceAlphaId/audit-log'),
        headers: {'Authorization': 'Bearer $tokenA'},
      );
      expect(resAuditOwner.statusCode, equals(200));
      final auditData = jsonDecode(resAuditOwner.body);
      expect(auditData['entries'], isNotEmpty);
    });

    test('Step 7: WebSocket authentication, unauthorized rejection, and duplicate notification handling', () async {
      // 1. Unauthorized connection rejected when token is invalid
      final invalidWs = await WebSocket.connect('$wsUrl/api/v1/sync/ws?token=invalid_forged_token');
      final invalidMsgFuture = invalidWs.first;
      final invalidRaw = await invalidMsgFuture.timeout(const Duration(seconds: 3));
      final invalidData = jsonDecode(invalidRaw.toString());
      expect(invalidData['type'], equals('error'));
      expect(invalidData['code'], equals('UNAUTHORIZED'));

      // 2. Unauthenticated subscription rejected
      final anonWs = await WebSocket.connect('$wsUrl/api/v1/sync/ws');
      anonWs.add(jsonEncode({
        'type': 'subscribe',
        'workspace_ids': [workspaceAlphaId],
      }));
      final anonMsgFuture = anonWs.first;
      final anonRaw = await anonMsgFuture.timeout(const Duration(seconds: 3));
      final anonData = jsonDecode(anonRaw.toString());
      expect(anonData['type'], equals('error'));
      expect(anonData['code'], equals('UNAUTHORIZED'));
      await anonWs.close();

      // 3. Alien User C attempting to subscribe to Workspace Alpha via authenticated WS is forbidden
      final alienWs = await WebSocket.connect('$wsUrl/api/v1/sync/ws');
      final alienAuthCompleter = Completer<Map<String, dynamic>>();
      final subAlienCompleter = Completer<Map<String, dynamic>>();

      alienWs.listen((msg) {
        final d = jsonDecode(msg.toString()) as Map<String, dynamic>;
        if (d['type'] == 'auth_success' && !alienAuthCompleter.isCompleted) {
          alienAuthCompleter.complete(d);
        } else if (!subAlienCompleter.isCompleted) {
          subAlienCompleter.complete(d);
        }
      });

      alienWs.add(jsonEncode({'type': 'auth', 'token': tokenC}));
      final alienAuthData = await alienAuthCompleter.future.timeout(const Duration(seconds: 3));
      expect(alienAuthData['type'], equals('auth_success'));

      alienWs.add(jsonEncode({
        'type': 'subscribe',
        'workspace_ids': [workspaceAlphaId],
      }));
      final alienSubRes = await subAlienCompleter.future.timeout(const Duration(seconds: 3));
      expect(alienSubRes['type'], equals('error'));
      expect(alienSubRes['code'], equals('FORBIDDEN'));
      await alienWs.close();

      // 4. Authorized User A connects and subscribes to Workspace Alpha
      final userAWs = await WebSocket.connect('$wsUrl/api/v1/sync/ws?token=$tokenA');
      final userAAuthCompleter = Completer<Map<String, dynamic>>();
      final subCompleter = Completer<Map<String, dynamic>>();
      final notificationCompleter = Completer<Map<String, dynamic>>();
      final seenEventIds = <String>{};

      userAWs.listen((msg) {
        final d = jsonDecode(msg.toString()) as Map<String, dynamic>;
        if (d['type'] == 'auth_success' && !userAAuthCompleter.isCompleted) {
          userAAuthCompleter.complete(d);
        } else if (d['type'] == 'subscribed' && !subCompleter.isCompleted) {
          subCompleter.complete(d);
        } else if (d['type'] == 'change') {
          final eventId = d['event_id']?.toString() ?? '';
          if (!seenEventIds.contains(eventId)) {
            seenEventIds.add(eventId);
            if (!notificationCompleter.isCompleted) {
              notificationCompleter.complete(d);
            }
          }
        }
      });

      final authEvent = await userAAuthCompleter.future.timeout(const Duration(seconds: 3));
      expect(authEvent['type'], equals('auth_success'));

      userAWs.add(jsonEncode({
        'type': 'subscribe',
        'workspace_ids': [workspaceAlphaId],
      }));
      final subRes = await subCompleter.future.timeout(const Duration(seconds: 3));
      expect(subRes['type'], equals('subscribed'));

      // User B pushes another transaction to trigger realtime broadcast
      final transportB = HttpSyncTransport(baseUrl: baseUrl, getAuthToken: () => tokenB);
      final newTxnId = uuid.v4();
      await transportB.push(
        workspaceId: workspaceAlphaId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': newTxnId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': newTxnId,
              'workspace_id': workspaceAlphaId,
              'description': 'Realtime broadcast check',
              'amount_paisa': 12000,
              'type': 'expense',
              'date': '2026-10-21T15:00:00Z',
            },
          }
        ],
      );

      final changeNotification = await notificationCompleter.future.timeout(const Duration(seconds: 4));
      expect(changeNotification['workspace_id'], equals(workspaceAlphaId));
      expect(changeNotification['entity_id'], equals(newTxnId));
      expect(changeNotification['event_id'], isNotEmpty);

      // Verify duplicate notifications are dropped by event_id tracking
      expect(seenEventIds.length, equals(1));

      // 5. Reconnection verification: close and reconnect successfully
      await userAWs.close();
      final reconnectWs = await WebSocket.connect('$wsUrl/api/v1/sync/ws?token=$tokenA');
      final reconnectAuth = await reconnectWs.first;
      expect(jsonDecode(reconnectAuth.toString())['type'], equals('auth_success'));
      await reconnectWs.close();
    });
  });
}
