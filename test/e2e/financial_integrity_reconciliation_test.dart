import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/data/services/settlement_service.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:uuid/uuid.dart';

// In-memory repositories for test verification
class TestTxnRepo implements ITransactionRepository {
  final Map<String, LedgerTransaction> items = {};

  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async =>
      items.values.where((t) => workspaceId == null || t.workspaceId == workspaceId).toList();

  @override
  Future<LedgerTransaction?> getById(String id) async => items[id];

  @override
  Future<void> save(LedgerTransaction transaction) async {
    items[transaction.id] = transaction;
  }

  @override
  Future<void> delete(String id) async {
    items.remove(id);
  }
}

class TestSettlementRepo implements ISettlementRepository {
  final Map<String, Settlement> items = {};

  @override
  Future<List<Settlement>> getAll() async => items.values.toList();

  @override
  Future<void> save(Settlement settlement) async {
    items[settlement.id] = settlement;
  }

  @override
  Future<void> delete(String id) async {
    items.remove(id);
  }
}

void main() {
  const uuid = Uuid();
  Process? serverProcess;
  late int port;
  late String baseUrl;
  late String userToken;

  setUpAll(() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = socket.port;
    await socket.close();

    baseUrl = 'http://127.0.0.1:$port';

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

    serverProcess!.stdout.transform(utf8.decoder).listen((data) => serverLogs.write(data));
    serverProcess!.stderr.transform(utf8.decoder).listen((data) => serverLogs.write(data));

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
    expect(isReady, isTrue, reason: 'Backend server failed to start: $serverLogs');

    // Authenticate test user
    final loginRes = await http.post(
      Uri.parse('$baseUrl/api/v1/auth/login'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'idToken': 'fin-integrity-user:finance@udharbook.app:Finance Officer',
        'deviceId': 'device-fin-1',
      }),
    );
    expect(loginRes.statusCode, equals(200));
    final loginData = jsonDecode(loginRes.body);
    userToken = loginData['access_token'];
  });

  tearDownAll(() async {
    if (serverProcess != null) {
      serverProcess!.kill();
      await serverProcess!.exitCode;
    }
  });

  group('Milestone 8.2 — Financial Integrity and Ledger Reconciliation', () {
    test('1. Exact integer-paisa allocation for 3-, 7-, and 13-participant splits (zero-paisa drift)', () {
      // -------------------------------------------------------------
      // 3 Participants
      // -------------------------------------------------------------
      final threePeople = ['p1', 'p2', 'p3'];

      final testAmounts3 = [
        Money.fromPaisa(10000),   // Rs 100.00 -> 3334, 3333, 3333
        Money.fromPaisa(10001),   // Rs 100.01 -> 3334, 3334, 3333
        Money.fromPaisa(123457),  // Rs 1,234.57 -> odd remainder
        Money.fromPaisa(99999999),// Rs 999,999.99
      ];

      for (final total in testAmounts3) {
        final split = SharedExpenseCalcEngine.calculateEqualSplit(
          total: total,
          personIds: threePeople,
        );
        expect(split.length, equals(3));
        final sumPaisa = split.values.fold<int>(0, (sum, m) => sum + m.paisa);
        expect(sumPaisa, equals(total.paisa),
            reason: '3-way split of ${total.paisa} must sum exactly to total with zero drift');
      }

      // -------------------------------------------------------------
      // 7 Participants
      // -------------------------------------------------------------
      final sevenPeople = List.generate(7, (i) => 'p$i');

      final testAmounts7 = [
        Money.fromPaisa(50000),    // Rs 500.00
        Money.fromPaisa(99999),    // Rs 999.99
        Money.fromPaisa(1000003),  // Rs 10,000.03
        Money.fromPaisa(7777777),  // Rs 77,777.77
      ];

      for (final total in testAmounts7) {
        final split = SharedExpenseCalcEngine.calculateEqualSplit(
          total: total,
          personIds: sevenPeople,
        );
        expect(split.length, equals(7));
        final sumPaisa = split.values.fold<int>(0, (sum, m) => sum + m.paisa);
        expect(sumPaisa, equals(total.paisa),
            reason: '7-way split of ${total.paisa} must sum exactly to total with zero drift');
      }

      // -------------------------------------------------------------
      // 13 Participants
      // -------------------------------------------------------------
      final thirteenPeople = List.generate(13, (i) => 'p$i');

      final testAmounts13 = [
        Money.fromPaisa(100000),   // Rs 1,000.00
        Money.fromPaisa(250007),   // Rs 2,500.07
        Money.fromPaisa(1300011),  // Rs 13,000.11
        Money.fromPaisa(54321987), // Rs 543,219.87
      ];

      for (final total in testAmounts13) {
        final split = SharedExpenseCalcEngine.calculateEqualSplit(
          total: total,
          personIds: thirteenPeople,
        );
        expect(split.length, equals(13));
        final sumPaisa = split.values.fold<int>(0, (sum, m) => sum + m.paisa);
        expect(sumPaisa, equals(total.paisa),
            reason: '13-way split of ${total.paisa} must sum exactly to total with zero drift');
      }
    });

    test('2. Reconciliation of total receivables and payables across group members (Checksum Proof)', () {
      final members = List.generate(5, (i) => Person(id: 'member-$i', name: 'Member $i'));

      // Create 6 varied shared expenses with different payers and allocations
      final expenses = [
        SharedExpense(
          description: 'Office Snacks',
          totalAmount: Money.fromPaisa(50000), // Rs 500
          splitMethod: SplitMethod.equal,
          participants: [
            ExpenseParticipant(personId: 'member-0', assignedShare: Money.fromPaisa(10000), actualContribution: Money.fromPaisa(50000)),
            ExpenseParticipant(personId: 'member-1', assignedShare: Money.fromPaisa(10000), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-2', assignedShare: Money.fromPaisa(10000), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-3', assignedShare: Money.fromPaisa(10000), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-4', assignedShare: Money.fromPaisa(10000), actualContribution: Money.fromPaisa(0)),
          ],
        ),
        SharedExpense(
          description: 'Internet Bill',
          totalAmount: Money.fromPaisa(60000), // Rs 600
          splitMethod: SplitMethod.unequal,
          participants: [
            ExpenseParticipant(personId: 'member-0', assignedShare: Money.fromPaisa(15000), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-1', assignedShare: Money.fromPaisa(15000), actualContribution: Money.fromPaisa(60000)),
            ExpenseParticipant(personId: 'member-2', assignedShare: Money.fromPaisa(15000), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-3', assignedShare: Money.fromPaisa(15000), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-4', assignedShare: Money.fromPaisa(0), actualContribution: Money.fromPaisa(0)),
          ],
        ),
        SharedExpense(
          description: 'Cleaning Supplies',
          totalAmount: Money.fromPaisa(24000), // Rs 240
          splitMethod: SplitMethod.equal,
          participants: [
            ExpenseParticipant(personId: 'member-0', assignedShare: Money.fromPaisa(4800), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-1', assignedShare: Money.fromPaisa(4800), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-2', assignedShare: Money.fromPaisa(4800), actualContribution: Money.fromPaisa(24000)),
            ExpenseParticipant(personId: 'member-3', assignedShare: Money.fromPaisa(4800), actualContribution: Money.fromPaisa(0)),
            ExpenseParticipant(personId: 'member-4', assignedShare: Money.fromPaisa(4800), actualContribution: Money.fromPaisa(0)),
          ],
        ),
      ];

      final balances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: members,
        sharedExpenses: expenses,
        settlements: [],
      );

      // Verify Mathematical Checksum: Total Receivables == Total Payables
      int totalReceivables = 0;
      int totalPayables = 0;
      int netSum = 0;

      for (final b in balances) {
        final bal = b.netBalance.paisa;
        netSum += bal;
        if (bal > 0) totalReceivables += bal;
        if (bal < 0) totalPayables += bal.abs();
      }

      expect(netSum, equals(0), reason: 'Sum of all net balances must be zero');
      expect(totalReceivables, equals(totalPayables),
          reason: 'Total Receivables must exactly match Total Payables with 0 paisa drift');

      // Now execute simplified debt transfers to bring everyone to 0
      final transfers = SharedExpenseCalcEngine.calculateSimplifiedDebts(memberBalances: balances);
      final settlements = transfers
          .map((t) => Settlement(
                fromPersonId: t.fromPersonId,
                toPersonId: t.toPersonId,
                amount: t.amount,
              ))
          .toList();

      final settledBalances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: members,
        sharedExpenses: expenses,
        settlements: settlements,
      );

      // Every member must have net zero balance after simplified transfers
      for (final sb in settledBalances) {
        expect(sb.netBalance.paisa, equals(0));
        expect(sb.isSettled, isTrue);
      }
    });

    test('3. Partial settlement lifecycle transitions: confirmed -> partially settled -> settled', () {
      // Principal debt: Rs 1,500.00 (150,000 paisa)
      final initialAmount = Money.fromPaisa(150000);
      var currentDebt = initialAmount;
      var status = TransactionStatus.confirmed;

      expect(status, equals(TransactionStatus.confirmed));

      // Partial Payment 1: Rs 500.00 (50,000 paisa)
      final payment1 = Money.fromPaisa(50000);
      currentDebt = currentDebt - payment1;
      expect(currentDebt.paisa, equals(100000));
      if (currentDebt.paisa > 0 && currentDebt.paisa < initialAmount.paisa) {
        status = TransactionStatus.partiallySettled;
      }
      expect(status, equals(TransactionStatus.partiallySettled));

      // Partial Payment 2: Rs 600.00 (60,000 paisa)
      final payment2 = Money.fromPaisa(60000);
      currentDebt = currentDebt - payment2;
      expect(currentDebt.paisa, equals(40000));
      if (currentDebt.paisa > 0 && currentDebt.paisa < initialAmount.paisa) {
        status = TransactionStatus.partiallySettled;
      }
      expect(status, equals(TransactionStatus.partiallySettled));

      // Final Payment 3: Rs 400.00 (40,000 paisa)
      final payment3 = Money.fromPaisa(40000);
      currentDebt = currentDebt - payment3;
      expect(currentDebt.paisa, equals(0));
      if (currentDebt.isZero) {
        status = TransactionStatus.settled;
      }
      expect(status, equals(TransactionStatus.settled));

      // Verification of zero loss across all partial payments
      final totalPaid = payment1 + payment2 + payment3;
      expect(totalPaid.paisa, equals(initialAmount.paisa));
      expect((initialAmount - totalPaid).isZero, isTrue);
    });

    test('4. Multiple payers, unequal shares, and repeated settlement attempts', () async {
      // Multi-payer expense:
      // Total: Rs 2,000.00 (200,000 paisa)
      // Alice pays 120,000; Bob pays 80,000
      // Alice consumes 40,000; Bob consumes 70,000; Charlie consumes 50,000; David consumes 40,000
      final alice = Person(id: 'alice', name: 'Alice');
      final bob = Person(id: 'bob', name: 'Bob');
      final charlie = Person(id: 'charlie', name: 'Charlie');
      final david = Person(id: 'david', name: 'David');

      final expense = SharedExpense(
        description: 'Joint Department Equipment',
        totalAmount: Money.fromPaisa(200000),
        splitMethod: SplitMethod.unequal,
        participants: [
          ExpenseParticipant(personId: 'alice', assignedShare: Money.fromPaisa(40000), actualContribution: Money.fromPaisa(120000)),
          ExpenseParticipant(personId: 'bob', assignedShare: Money.fromPaisa(70000), actualContribution: Money.fromPaisa(80000)),
          ExpenseParticipant(personId: 'charlie', assignedShare: Money.fromPaisa(50000), actualContribution: Money.fromPaisa(0)),
          ExpenseParticipant(personId: 'david', assignedShare: Money.fromPaisa(40000), actualContribution: Money.fromPaisa(0)),
        ],
      );

      final balances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: [alice, bob, charlie, david],
        sharedExpenses: [expense],
        settlements: [],
      );

      final balAlice = balances.firstWhere((b) => b.personId == 'alice');
      final balBob = balances.firstWhere((b) => b.personId == 'bob');
      final balCharlie = balances.firstWhere((b) => b.personId == 'charlie');
      final balDavid = balances.firstWhere((b) => b.personId == 'david');

      expect(balAlice.netBalance.paisa, equals(80000));  // Creditor (+800)
      expect(balBob.netBalance.paisa, equals(10000));    // Creditor (+100)
      expect(balCharlie.netBalance.paisa, equals(-50000)); // Debtor (-500)
      expect(balDavid.netBalance.paisa, equals(-40000));   // Debtor (-400)

      // Test repeated settlement protection with SettlementService
      final txnRepo = TestTxnRepo();
      final settlementRepo = TestSettlementRepo();
      final settlementService = SettlementService(
        transactions: txnRepo,
        settlements: settlementRepo,
        currentUserId: 'alice',
      );

      // Record a debt given from Alice to Charlie of Rs 500
      await txnRepo.save(LedgerTransaction(
        type: TransactionType.debtGiven,
        amount: Money.fromPaisa(50000),
        description: 'Charlie share of equipment',
        parties: [const TransactionParty(personId: 'charlie', role: PartyRole.recipient)],
      ));

      // Balance check: Charlie owes Alice 50,000 paisa
      final outstanding = await settlementService.balanceFor('charlie');
      expect(outstanding.paisa, equals(50000));

      // Settle full balance
      final res = await settlementService.settle('charlie', outstanding);
      expect(res.settlement.amount.paisa, equals(50000));

      // Re-check balance: now exactly zero
      final balanceAfter = await settlementService.balanceFor('charlie');
      expect(balanceAfter.isZero, isTrue);

      // Attempt repeated settlement on zero balance -> throws ArgumentError
      expect(
        () async => await settlementService.settle('charlie', balanceAfter),
        throwsArgumentError,
      );
    });

    test('5. Duplicate mutation UUIDs and idempotent retries (server API integration)', () async {
      // 1. Create a dedicated workspace for testing idempotency
      final wsRes = await http.post(
        Uri.parse('$baseUrl/api/v1/workspaces'),
        headers: {
          'Authorization': 'Bearer $userToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'name': 'Idempotency Test Ledger',
          'type': 'business',
          'color': '#0F766E',
        }),
      );
      expect(wsRes.statusCode, equals(200));
      final wsId = jsonDecode(wsRes.body)['id'];

      final transport = HttpSyncTransport(
        baseUrl: baseUrl,
        getAuthToken: () => userToken,
      );

      final txnId = uuid.v4();
      final mutationData = {
        'id': txnId,
        'workspace_id': wsId,
        'description': 'Hardware Procurement',
        'amount_paisa': 450000, // Rs 4,500.00
        'type': 'expense',
        'date': '2026-10-21T09:00:00Z',
      };

      // Push mutation 1st time
      final push1 = await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 1,
            'data': mutationData,
          }
        ],
      );
      final accepted1 = push1['accepted'] as List;
      expect(accepted1.length, equals(1));
      final serverVer1 = accepted1[0]['server_version'];

      // Push duplicate mutation (exact same UUID, version, and data - network retry scenario)
      final push2 = await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 1,
            'data': mutationData,
          }
        ],
      );
      final accepted2 = push2['accepted'] as List;
      expect(accepted2.length, equals(1));
      expect(accepted2[0]['entity_id'], equals(txnId));
      expect(accepted2[0]['server_version'], equals(serverVer1),
          reason: 'Idempotent retry must return existing server version without duplicate mutation');

      // Pull transactions from server: verify exactly 1 transaction exists
      final pull = await transport.pull(workspaceId: wsId, sinceVersion: 0);
      final txns = (pull['entities']['transactions'] as List).cast<Map<String, dynamic>>();
      final matching = txns.where((t) => t['id'] == txnId).toList();
      expect(matching.length, equals(1), reason: 'Duplicate push must never create redundant financial records');
    });

    test('6. Out-of-order mutations, conflict handling, and deletion tombstone propagation', () async {
      // 1. Create workspace
      final wsRes = await http.post(
        Uri.parse('$baseUrl/api/v1/workspaces'),
        headers: {
          'Authorization': 'Bearer $userToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'name': 'Conflict & Tombstone Ledger',
          'type': 'personal',
          'color': '#0F766E',
        }),
      );
      final wsId = jsonDecode(wsRes.body)['id'];

      final transport = HttpSyncTransport(baseUrl: baseUrl, getAuthToken: () => userToken);

      // Push initial transaction at version 1
      final txnId = uuid.v4();
      await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': txnId,
              'workspace_id': wsId,
              'description': 'Authoritative Amount',
              'amount_paisa': 75000, // Authoritative: Rs 750.00
              'type': 'expense',
              'date': '2026-10-21T10:00:00Z',
            },
          }
        ],
      );

      // Advance server version by updating metadata (version becomes 2)
      await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': txnId,
              'description': 'Updated Note to advance version',
              'notes': 'Bill attached',
            },
          }
        ],
      );

      // Lagging client attempts to mutate financial amount with outdated client_version 1
      final lagPush = await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 1, // Stale version
            'data': {
              'id': txnId,
              'amount_paisa': 99999999, // Unsynchronized amount change
            },
          }
        ],
      );

      // Verify serverWins resolution enforces authoritative server amount
      final conflicts = lagPush['conflicts'] as List;
      expect(conflicts.length, equals(1));
      expect(conflicts[0]['resolution'], equals('server_wins'));
      expect(conflicts[0]['server_state']['amount_paisa'], equals(75000));

      // 2. Deletion tombstone propagation
      final delPush = await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'delete',
            'client_version': 2,
            'data': {
              'id': txnId,
              'is_deleted': true,
            },
          }
        ],
      );
      expect((delPush['accepted'] as List).length, equals(1));

      // Pull with since_version: verify deletion tombstone is returned
      final pullAfterDelete = await transport.pull(workspaceId: wsId, sinceVersion: 0);
      final txnsAfter = (pullAfterDelete['entities']['transactions'] as List).cast<Map<String, dynamic>>();
      final tombstone = txnsAfter.firstWhere((t) => t['id'] == txnId);
      expect(tombstone['is_deleted'], isTrue);

      // Verify resurrection attempt is rejected
      final resurrectPush = await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 3,
            'data': {
              'id': txnId,
              'description': 'Zombie record resurrection',
            },
          }
        ],
      );
      final resConflicts = resurrectPush['conflicts'] as List;
      expect(resConflicts.length, equals(1));
      expect(resConflicts[0]['resolution'], equals('rejected'));
    });

    test('7. Preservation of historical audit records after reversals or deletions', () async {
      // 1. Create workspace
      final wsRes = await http.post(
        Uri.parse('$baseUrl/api/v1/workspaces'),
        headers: {
          'Authorization': 'Bearer $userToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'name': 'Audit Trail Integrity Ledger',
          'type': 'business',
          'color': '#0F766E',
        }),
      );
      final wsId = jsonDecode(wsRes.body)['id'];

      final transport = HttpSyncTransport(baseUrl: baseUrl, getAuthToken: () => userToken);
      final txnId = uuid.v4();

      // Step A: INSERT
      await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': txnId,
              'workspace_id': wsId,
              'description': 'Tax Payment Phase 1',
              'amount_paisa': 500000,
              'type': 'expense',
              'date': '2026-10-21T10:00:00Z',
            },
          }
        ],
      );

      // Step B: UPDATE
      await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': txnId,
              'description': 'Tax Payment Phase 1 (Revised Challan)',
              'notes': 'Challan #CH-998877',
            },
          }
        ],
      );

      // Step C: DELETE
      await transport.push(
        workspaceId: wsId,
        changes: [
          {
            'entity_type': 'transaction',
            'entity_id': txnId,
            'action': 'delete',
            'client_version': 2,
            'data': {
              'id': txnId,
              'is_deleted': true,
            },
          }
        ],
      );

      // Query workspace audit log
      final auditRes = await http.get(
        Uri.parse('$baseUrl/api/v1/workspaces/$wsId/audit-log'),
        headers: {'Authorization': 'Bearer $userToken'},
      );
      expect(auditRes.statusCode, equals(200));

      final auditData = jsonDecode(auditRes.body);
      final entries = (auditData['entries'] as List).cast<Map<String, dynamic>>();

      // Verify all 3 lifecycle operations are preserved in audit trail
      final txnEntries = entries.where((e) => e['record_id'] == txnId).toList();
      expect(txnEntries.length, equals(3), reason: 'Audit log must retain all 3 mutation records');

      final actions = txnEntries.map((e) => e['action']).toList();
      expect(actions, contains('INSERT'));
      expect(actions, contains('UPDATE'));
      expect(actions, contains('DELETE'));

      // Verify historical data before deletion was not destroyed
      final insertEntry = txnEntries.firstWhere((e) => e['action'] == 'INSERT');
      expect(insertEntry['new_data']['description'], equals('Tax Payment Phase 1'));
      expect(insertEntry['new_data']['amount_paisa'], equals(500000));

      final deleteEntry = txnEntries.firstWhere((e) => e['action'] == 'DELETE');
      expect(deleteEntry['new_data']['is_deleted'], isTrue);
    });
  });
}
