import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/data/repositories/hybrid_repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';

class MockRealtimeConnection implements IRealtimeConnection {
  bool _isConnected = true;
  int closeCallCount = 0;

  @override
  bool get isConnected => _isConnected;

  @override
  Future<void> close() async {
    _isConnected = false;
    closeCallCount++;
  }
}

class ControlledSyncTransport implements ISyncTransport {
  Completer<Map<String, dynamic>>? pullCompleter;
  Completer<Map<String, dynamic>>? pushCompleter;
  List<Map<String, dynamic>> pushedChanges = [];
  int pullCalls = 0;
  int pushCalls = 0;

  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async {
    pullCalls++;
    if (pullCompleter != null) {
      return pullCompleter!.future;
    }
    return {
      'entities': <String, dynamic>{},
      'max_version': sinceVersion,
      'has_more': false,
    };
  }

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async {
    pushCalls++;
    pushedChanges.addAll(changes);
    if (pushCompleter != null) {
      return pushCompleter!.future;
    }
    return {
      'accepted': changes.map((c) => {'entity_id': c['entity_id']}).toList(),
      'conflicts': [],
      'rolled_back': [],
    };
  }
}

void main() {
  late Directory tempDir;
  late HiveAesCipher cipher;
  late Box<String> peopleBox;
  late Box<String> transactionsBox;
  late Box<String> workspacesBox;
  late Box<String> expensesBox;
  late Box<String> settlementBox;
  late Box<String> remindersBox;
  late Box<String> recurringBillsBox;
  late Box<String> budgetsBox;
  late Box<String> syncQueueBox;
  late Box<String> syncQueueQuarantineBox;

  late HiveSyncQueue syncQueue;
  late AuthSessionService authService;
  late ControlledSyncTransport transport;
  late SyncEngine syncEngine;
  late SessionSecurityManager securityManager;
  late InMemoryCleanupMarkerStore markerStore;

  PendingSyncOperation createOp({
    required String id,
    String entityType = 'transaction',
    String entityId = 'tx-1',
    String action = 'upsert',
    String workspaceId = 'ws-test',
    String? userId,
    Map<String, dynamic>? snapshot,
  }) {
    return PendingSyncOperation(
      id: id,
      entityType: entityType,
      entityId: entityId,
      action: action,
      snapshot: snapshot ?? {'amount': 100},
      clientVersion: 1,
      createdAt: DateTime.now().toUtc(),
      workspaceId: workspaceId,
      userId: userId,
    );
  }

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('sec05_isolation_test_');
    Hive.init(tempDir.path);
    final key = List<int>.generate(32, (i) => (i * 11 + 7) % 256);
    cipher = HiveAesCipher(key);

    peopleBox =
        await Hive.openBox<String>('people_v1', encryptionCipher: cipher);
    transactionsBox =
        await Hive.openBox<String>('transactions_v1', encryptionCipher: cipher);
    workspacesBox =
        await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher);
    expensesBox = await Hive.openBox<String>('shared_expenses_v1',
        encryptionCipher: cipher);
    settlementBox =
        await Hive.openBox<String>('settlements_v1', encryptionCipher: cipher);
    remindersBox =
        await Hive.openBox<String>('reminders_v1', encryptionCipher: cipher);
    recurringBillsBox = await Hive.openBox<String>('recurring_bills_v1',
        encryptionCipher: cipher);
    budgetsBox =
        await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher);
    syncQueueBox =
        await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
    syncQueueQuarantineBox = await Hive.openBox<String>(
        HiveSyncQueue.defaultQuarantineBoxName,
        encryptionCipher: cipher);

    syncQueue = HiveSyncQueue(
      syncQueueBox,
      quarantineBox: syncQueueQuarantineBox,
    );
    authService = AuthSessionService();
    transport = ControlledSyncTransport();

    syncEngine = SyncEngine(
      queue: syncQueue,
      transport: transport,
      isAuthenticated: () => authService.isAuthenticated,
      getActiveUserId: () => authService.currentUser?.id,
      getActiveSessionId: () => authService.sessionId,
      onApplyPulledEntities: (entityType, entities) async {
        for (final item in entities) {
          final id = item['id']?.toString() ?? 'unknown';
          final jsonStr = jsonEncode(item);
          if (entityType.contains('transaction')) {
            await transactionsBox.put(id, jsonStr);
          } else if (entityType.contains('person')) {
            await peopleBox.put(id, jsonStr);
          }
        }
      },
    );

    markerStore = InMemoryCleanupMarkerStore();
    securityManager = SessionSecurityManager(
      authService: authService,
      userBoxes: [
        peopleBox,
        transactionsBox,
        workspacesBox,
        expensesBox,
        settlementBox,
        remindersBox,
        recurringBillsBox,
        budgetsBox,
      ],
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      markerStore: markerStore,
    );
  });

  tearDown(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('SEC-05 Part 1: Logout Cleanup Tests', () {
    test('1. Logout clears all eight financial Hive repositories', () async {
      authService.loginMock(name: 'User A', email: 'usera@udharbook.app');

      // Populate records across all eight repositories
      await HivePersonRepository(peopleBox).save(
        Person(id: 'p-1', name: 'Zaid', phone: '+923001111111'),
      );
      await HiveTransactionRepository(transactionsBox).save(
        LedgerTransaction(
          id: 't-1',
          type: TransactionType.debtGiven,
          description: 'Payment',
          amount: Money.fromRupees(1500),
          date: DateTime.now(),
        ),
      );
      await HiveWorkspaceRepository(workspacesBox).save(
        Workspace(id: 'ws-1', name: 'Work HQ'),
      );
      await HiveSharedExpenseRepository(expensesBox).save(
        SharedExpense(
          id: 'se-1',
          description: 'Team Lunch',
          totalAmount: Money.fromRupees(3000),
          splitMethod: SplitMethod.equal,
          participants: [
            ExpenseParticipant(
              personId: 'p-1',
              assignedShare: Money.fromRupees(3000),
              actualContribution: Money.fromRupees(3000),
            ),
          ],
        ),
      );
      await HiveSettlementRepository(settlementBox).save(
        Settlement(
          id: 'set-1',
          fromPersonId: 'p-1',
          toPersonId: 'p-2',
          amount: Money.fromRupees(500),
        ),
      );
      await HiveReminderRepository(remindersBox).save(
        ScheduledReminder(
          id: 'rem-1',
          recipientName: 'Zaid',
          amount: Money.fromRupees(1500),
          reason: 'Send reminder',
          scheduledDate: DateTime.now(),
          intervalLabel: 'Weekly',
        ),
      );
      await HiveRecurringBillRepository(recurringBillsBox).save(
        RecurringBill(
          id: 'bill-1',
          title: 'Office WiFi',
          totalAmount: Money.fromRupees(5000),
          category: RecurringCategory.internet,
          dueDay: 5,
          members: [],
        ),
      );
      await HiveBudgetRepository(budgetsBox).save(
        CategoryBudget(
          id: 'b-1',
          category: 'Food',
          limitAmount: Money.fromRupees(20000),
          month: 11,
          year: 2026,
        ),
      );

      // Verify all 8 boxes have data
      expect(peopleBox.isNotEmpty, isTrue);
      expect(transactionsBox.isNotEmpty, isTrue);
      expect(workspacesBox.isNotEmpty, isTrue);
      expect(expensesBox.isNotEmpty, isTrue);
      expect(settlementBox.isNotEmpty, isTrue);
      expect(remindersBox.isNotEmpty, isTrue);
      expect(recurringBillsBox.isNotEmpty, isTrue);
      expect(budgetsBox.isNotEmpty, isTrue);

      // Perform logout
      await authService.logout(mode: LogoutMode.clearLocalData);

      // Verify all 8 boxes are strictly empty
      expect(peopleBox.isEmpty, isTrue);
      expect(transactionsBox.isEmpty, isTrue);
      expect(workspacesBox.isEmpty, isTrue);
      expect(expensesBox.isEmpty, isTrue);
      expect(settlementBox.isEmpty, isTrue);
      expect(remindersBox.isEmpty, isTrue);
      expect(recurringBillsBox.isEmpty, isTrue);
      expect(budgetsBox.isEmpty, isTrue);
    });

    test('2. Logout clears active sync queue', () async {
      authService.loginMock();
      await syncQueue.enqueue(createOp(id: 'op-1'));
      await syncQueue.enqueue(createOp(id: 'op-2'));
      expect(await syncQueue.count(), equals(2));

      await authService.logout(mode: LogoutMode.clearLocalData);

      expect(await syncQueue.count(), equals(0));
      expect((await syncQueue.peekBatch()).isEmpty, isTrue);
      expect(syncQueueBox.isEmpty, isTrue);
    });

    test('3. Logout clears quarantine queue', () async {
      authService.loginMock();
      await syncQueueBox.put('corrupt-1', 'invalid json payload');
      // peekBatch triggers quarantine of malformed record
      await syncQueue.peekBatch();
      expect(await syncQueue.quarantinedCount(), equals(1));

      await authService.logout(mode: LogoutMode.clearLocalData);

      expect(await syncQueue.quarantinedCount(), equals(0));
      expect(syncQueueQuarantineBox.isEmpty, isTrue);
    });

    test('4. Logout clears user-specific in-memory state', () async {
      authService.loginMock(name: 'Alice', email: 'alice@udharbook.app');
      expect(authService.isAuthenticated, isTrue);
      expect(authService.currentUser?.displayName, equals('Alice'));
      expect(authService.accessToken, isNotNull);
      expect(authService.sessionId, isNotNull);

      await authService.logout(mode: LogoutMode.clearLocalData);

      expect(authService.isAuthenticated, isFalse);
      expect(authService.currentUser, isNull);
      expect(authService.accessToken, isNull);
      expect(authService.refreshToken, isNull);
      expect(authService.sessionId, isNull);
    });

    test('5. Logout closes authenticated WebSocket connections', () async {
      authService.loginMock();
      final ws1 = MockRealtimeConnection();
      final ws2 = MockRealtimeConnection();

      securityManager.registerRealtimeConnection(ws1);
      securityManager.registerRealtimeConnection(ws2);
      expect(ws1.isConnected, isTrue);
      expect(ws2.isConnected, isTrue);

      await authService.logout(mode: LogoutMode.clearLocalData);

      expect(ws1.isConnected, isFalse);
      expect(ws2.isConnected, isFalse);
      expect(ws1.closeCallCount, equals(1));
      expect(ws2.closeCallCount, equals(1));
    });

    test('6. Logout prevents new sync batches from starting', () async {
      authService.loginMock();
      await authService.logout(mode: LogoutMode.clearLocalData);

      // Sync attempt after logout should immediately reject
      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isFalse);
      expect(result.error, contains('unauthenticated'));
      expect(transport.pullCalls, equals(0));
      expect(transport.pushCalls, equals(0));
    });

    test('7. Cleanup failure prevents a new session from becoming active',
        () async {
      authService.loginMock(name: 'User A');

      // Induce a box failure by closing one of the monitored boxes prematurely
      await transactionsBox.close();

      // Logout should fail and enter cleanupFailed state
      await expectLater(
        authService.logout(mode: LogoutMode.clearLocalData),
        throwsA(isA<SessionSecurityException>()),
      );
      expect(securityManager.isCleanupFailed, isTrue);

      // Attempting to authenticate as User B must fail closed
      expect(
        () => authService.loginMock(name: 'User B'),
        throwsA(isA<SessionSecurityException>()),
      );
      expect(authService.isAuthenticated, isFalse);
    });
  });

  group('SEC-05 Part 2: Cross-User Isolation Tests', () {
    test('8. User A creates offline transactions and logs out', () async {
      authService.loginMock(name: 'User A', email: 'usera@udharbook.app');
      final txRepo = HybridTransactionRepository(
        localRepo: HiveTransactionRepository(transactionsBox),
        syncQueue: syncQueue,
        getUserId: () => authService.currentUser?.id,
      );

      await txRepo.save(
        LedgerTransaction(
          id: 'tx-usera-1',
          type: TransactionType.debtGiven,
          description: 'User A Loan',
          amount: Money.fromRupees(5000),
          date: DateTime.now(),
          workspaceId: 'ws-a',
        ),
      );

      expect(transactionsBox.containsKey('tx-usera-1'), isTrue);
      await authService.logout(mode: LogoutMode.clearLocalData);
      expect(transactionsBox.containsKey('tx-usera-1'), isFalse);
      expect(transactionsBox.isEmpty, isTrue);
    });

    test(
        '9. User B logs in and verifies local storage contains zero User A records',
        () async {
      authService.loginMock(name: 'User A', email: 'usera@udharbook.app');
      final txRepoA = HybridTransactionRepository(
        localRepo: HiveTransactionRepository(transactionsBox),
        syncQueue: syncQueue,
        getUserId: () => authService.currentUser?.id,
      );
      await txRepoA.save(
        LedgerTransaction(
          id: 'tx-usera-secret',
          type: TransactionType.debtGiven,
          description: 'Secret Tax Note for User A',
          amount: Money.fromRupees(75000),
          date: DateTime.now(),
          workspaceId: 'ws-a',
        ),
      );
      await authService.logout(mode: LogoutMode.clearLocalData);

      authService.loginMock(name: 'User B', email: 'userb@udharbook.app');
      expect(authService.isAuthenticated, isTrue);

      final userBTxRepo = HybridTransactionRepository(
        localRepo: HiveTransactionRepository(transactionsBox),
        syncQueue: syncQueue,
        getUserId: () => authService.currentUser?.id,
      );
      final userBRecords = await userBTxRepo.getAll();
      expect(userBRecords.isEmpty, isTrue);
      expect(await userBTxRepo.getById('tx-usera-secret'), isNull);
      expect(transactionsBox.isEmpty, isTrue);
    });

    test('10. User A creates pending operations and logs out', () async {
      authService.loginMock(name: 'User A');
      await syncQueue.enqueue(
        createOp(id: 'op-usera-pending', userId: authService.currentUser?.id),
      );
      expect(await syncQueue.count(), equals(1));

      await authService.logout(mode: LogoutMode.clearLocalData);
      expect(await syncQueue.count(), equals(0));
    });

    test(
        '11. User B logs in and verifies sync queue contains zero User A operations',
        () async {
      authService.loginMock(name: 'User A');
      await syncQueue.enqueue(
        createOp(id: 'op-usera-queue', userId: authService.currentUser?.id),
      );
      expect(await syncQueue.count(), equals(1));
      await authService.logout(mode: LogoutMode.clearLocalData);

      authService.loginMock(name: 'User B');
      expect(await syncQueue.count(), equals(0));
      final batch = await syncQueue.peekBatch();
      expect(batch.isEmpty, isTrue);
    });

    test(
        '12. Verify User A pending operations cannot be sent with User B token',
        () async {
      authService.loginMock(id: 'user-a', name: 'User A');
      final userAId = authService.currentUser!.id;

      // Simulate a pending operation stamped with User A's identity
      final opA = createOp(
        id: 'op-user-a',
        userId: userAId,
        workspaceId: 'ws-shared',
      );
      await syncQueue.enqueue(opA);

      // User A logs out
      await authService.logout(mode: LogoutMode.clearLocalData);
      expect(await syncQueue.count(), equals(0));

      // Even if a compromised/stale queue operation with User A's ID were injected:
      authService.loginMock(id: 'user-b', name: 'User B');
      final userBId = authService.currentUser!.id;
      expect(userBId, isNot(equals(userAId)));

      // Inject operation directly into syncQueue using a custom storage key
      await syncQueueBox.put('injected-op-a', opA.serialize());

      // When User B attempts to synchronize, SyncEngine must detect ownership mismatch and quarantine
      final result = await syncEngine.synchronize('ws-shared');
      expect(result.success, isTrue);

      // Transport was never called with User A's changes under User B's token
      expect(transport.pushedChanges.isEmpty, isTrue);

      // Active Hive record at storage key 'injected-op-a' must be deleted from queue
      expect(syncQueueBox.containsKey('injected-op-a'), isFalse);
      expect(await syncQueue.count(), equals(0));

      // Operation must be safely quarantined with actual storage key and reason
      expect(await syncQueue.quarantinedCount(), equals(1));
      final quarantined = await syncQueue.getQuarantinedOperations();
      expect(quarantined.single.storageKey, equals('injected-op-a'));
      expect(quarantined.single.operationId, equals('op-user-a'));
      expect(
        quarantined.single.errorCategory,
        equals(QuarantineErrorCategory.sessionOwnerMismatch),
      );
    });

    test(
        '13. Verify User A quarantined operations cannot leak into User B session',
        () async {
      authService.loginMock(name: 'User A');

      // Put malformed payload into queue and quarantine it
      await syncQueueBox.put('corrupt-usera-key', 'malformed-user-a-data');
      await syncQueue.peekBatch();
      expect(await syncQueue.quarantinedCount(), equals(1));

      // User A logs out
      await authService.logout(mode: LogoutMode.clearLocalData);

      // User B logs in
      authService.loginMock(name: 'User B');

      // Quarantine must be completely isolated and empty for User B
      expect(await syncQueue.quarantinedCount(), equals(0));
      final userBQuarantined = await syncQueue.getQuarantinedOperations();
      expect(userBQuarantined.isEmpty, isTrue);
    });

    test('14. Verify User B can create and sync their own operations normally',
        () async {
      // User A logs in and logs out
      authService.loginMock(name: 'User A');
      await authService.logout(mode: LogoutMode.clearLocalData);

      // User B logs in
      authService.loginMock(name: 'User B');
      final txRepo = HybridTransactionRepository(
        localRepo: HiveTransactionRepository(transactionsBox),
        syncQueue: syncQueue,
        getUserId: () => authService.currentUser?.id,
      );

      // User B saves a transaction
      await txRepo.save(
        LedgerTransaction(
          id: 'tx-userb-valid',
          type: TransactionType.expense,
          description: 'User B Groceries',
          amount: Money.fromRupees(1200),
          date: DateTime.now(),
          workspaceId: 'ws-b',
        ),
      );

      expect(transactionsBox.containsKey('tx-userb-valid'), isTrue);
      expect(await syncQueue.count(), equals(1));

      // User B executes sync
      final syncResult = await syncEngine.synchronize('ws-b');
      expect(syncResult.success, isTrue);
      expect(syncResult.itemsPushed, equals(1));
      expect(transport.pushedChanges.length, equals(1));
      expect(transport.pushedChanges.single['entity_id'],
          equals('tx-userb-valid'));
      expect(await syncQueue.count(), equals(0));
    });
  });

  group('SEC-05 Part 3: Race Condition & Concurrency Tests', () {
    test(
        '15. Logout while a sync request is in flight cancels and discards network result',
        () async {
      authService.loginMock(name: 'User A');
      transport.pullCompleter = Completer<Map<String, dynamic>>();

      // Trigger synchronize which will pause inside pullCompleter
      final syncFuture = syncEngine.synchronize('ws-test');

      // While in flight, user logs out
      final logoutFuture = authService.logout(mode: LogoutMode.clearLocalData);
      await logoutFuture;

      // Now complete the delayed pull with User A's data
      transport.pullCompleter!.complete({
        'entities': {
          'transaction': [
            {
              'id': 'stale-pulled-tx',
              'description': 'Stale Pulled Transaction',
              'amount_paisa': 900000,
              'date': DateTime.now().toIso8601String(),
            }
          ]
        },
        'max_version': 5,
        'has_more': false,
      });

      final syncResult = await syncFuture;
      expect(syncResult.success, isFalse);
      expect(syncResult.error, contains('session invalidated'));

      // Critical assertion: stale transaction was NOT written into transactionsBox
      expect(transactionsBox.containsKey('stale-pulled-tx'), isFalse);
      expect(transactionsBox.isEmpty, isTrue);
    });

    test(
        '16. Logout while a WebSocket is connected cleanly terminates connection',
        () async {
      authService.loginMock(name: 'User A');
      final connection = MockRealtimeConnection();
      securityManager.registerRealtimeConnection(connection);

      expect(connection.isConnected, isTrue);

      await authService.logout(mode: LogoutMode.clearLocalData);

      expect(connection.isConnected, isFalse);
      expect(connection.closeCallCount, equals(1));
    });

    test('17. Account switch while sync scheduling is active', () async {
      authService.loginMock(name: 'User A');
      transport.pushCompleter = Completer<Map<String, dynamic>>();

      // Queue an operation for User A
      await syncQueue.enqueue(createOp(
        id: 'op-usera-inflight',
        userId: authService.currentUser!.id,
      ));

      // Start synchronize which pauses on pushCompleter
      final syncFuture = syncEngine.synchronize('ws-test');

      // User A logs out
      await authService.logout(mode: LogoutMode.clearLocalData);

      // User B logs in immediately
      authService.loginMock(name: 'User B');

      // Complete the delayed push response
      transport.pushCompleter!.complete({
        'accepted': [
          {'entity_id': 'tx-1'}
        ],
        'conflicts': [],
        'rolled_back': [],
      });

      final syncResult = await syncFuture;
      expect(syncResult.success, isFalse);
      expect(syncResult.error, contains('session invalidated'));

      // Storage remains isolated for User B
      expect(transactionsBox.isEmpty, isTrue);
      expect(await syncQueue.count(), equals(0));
    });

    test('18. A stale asynchronous sync response arrives after logout',
        () async {
      authService.loginMock(name: 'User A');
      transport.pullCompleter = Completer<Map<String, dynamic>>();

      final syncFuture = syncEngine.synchronize('ws-test');
      await authService.logout(mode: LogoutMode.clearLocalData);

      // Deliver stale payload after logout has completed
      transport.pullCompleter!.complete({
        'entities': {
          'person': [
            {'id': 'stale-p-1', 'name': 'Stale Person'}
          ]
        },
        'max_version': 1,
        'has_more': false,
      });

      await syncFuture;

      expect(peopleBox.isEmpty, isTrue);
      expect(peopleBox.containsKey('stale-p-1'), isFalse);
    });

    test(
        '19. Two overlapping logout requests execute cleanly without race conditions',
        () async {
      authService.loginMock(name: 'User A');
      await syncQueue.enqueue(createOp(id: 'op-concurrent'));

      // Fire two concurrent logout calls simultaneously
      final logout1 = authService.logout(mode: LogoutMode.clearLocalData);
      final logout2 = authService.logout(mode: LogoutMode.clearLocalData);

      await Future.wait([logout1, logout2]);

      expect(authService.isAuthenticated, isFalse);
      expect(await syncQueue.count(), equals(0));
      expect(securityManager.state, equals(SessionState.unauthenticated));
    });

    test('20. Cleanup failure during account switching prevents new login',
        () async {
      authService.loginMock(name: 'User A');

      // Corrupt cleanup by closing peopleBox before logout
      await peopleBox.close();

      // Attempting logout will fail verification
      await expectLater(
        authService.logout(mode: LogoutMode.clearLocalData),
        throwsA(isA<SessionSecurityException>()),
      );

      expect(securityManager.isCleanupFailed, isTrue);

      // User B cannot log in while cleanup is marked as failed
      expect(
        () => authService.loginMock(name: 'User B'),
        throwsA(isA<SessionSecurityException>()),
      );
      expect(authService.isAuthenticated, isFalse);
    });
  });

  group('SEC-05 Part 4: Persistent Cleanup & Crash Recovery Tests', () {
    test('21. Marker is written before the first storage deletion', () async {
      authService.loginMock(name: 'User A');
      await transactionsBox.put('tx-1', '{"amount": 500}');
      expect(transactionsBox.isNotEmpty, isTrue);

      bool markerWasPendingDuringTeardown = false;
      // Hook into logout execution: when logout runs, marker must be true
      final logoutFuture = authService.logout(mode: LogoutMode.clearLocalData);
      // Since marker is written synchronously before clearing boxes:
      markerWasPendingDuringTeardown = await markerStore.isCleanupPending();
      await logoutFuture;

      expect(markerWasPendingDuringTeardown, isTrue);
      // And cleared after full verification
      expect(await markerStore.isCleanupPending(), isFalse);
    });

    test('22. Marker survives simulated process restart', () async {
      // Simulate an interrupted logout where marker was persisted
      await markerStore.markCleanupPending();
      await transactionsBox.put('tx-residual', '{"amount": 1000}');

      // Simulate new app process opening: fresh SecurityManager with same markerStore
      final newAuthService = AuthSessionService();
      final freshSecurityManager = SessionSecurityManager(
        authService: newAuthService,
        userBoxes: [
          peopleBox,
          transactionsBox,
          workspacesBox,
          expensesBox,
          settlementBox,
          remindersBox,
          recurringBillsBox,
          budgetsBox,
        ],
        syncQueue: syncQueue,
        syncEngine: syncEngine,
        markerStore: markerStore,
      );

      expect(await markerStore.isCleanupPending(), isTrue);
      expect(freshSecurityManager.state, equals(SessionState.unauthenticated));
    });

    test('23. Startup detects an interrupted logout', () async {
      await markerStore.markCleanupPending();
      await transactionsBox.put('tx-residual', '{"amount": 1000}');

      final newAuthService = AuthSessionService();
      final freshSecurityManager = SessionSecurityManager(
        authService: newAuthService,
        userBoxes: [
          peopleBox,
          transactionsBox,
          workspacesBox,
          expensesBox,
          settlementBox,
          remindersBox,
          recurringBillsBox,
          budgetsBox,
        ],
        syncQueue: syncQueue,
        syncEngine: syncEngine,
        markerStore: markerStore,
      );

      // Startup recovery should detect the marker and complete cleanup
      await freshSecurityManager.performStartupRecovery();

      expect(await markerStore.isCleanupPending(), isFalse);
      expect(transactionsBox.isEmpty, isTrue);
      expect(freshSecurityManager.state, equals(SessionState.unauthenticated));
    });

    test('24. Startup completes partial cleanup', () async {
      // Simulate partial cleanup: peopleBox was cleared, transactionsBox still has data
      await markerStore.markCleanupPending();
      await transactionsBox.put('tx-partial-1', '{"amount": 100}');
      await transactionsBox.put('tx-partial-2', '{"amount": 200}');
      await syncQueue.enqueue(createOp(id: 'op-partial'));
      expect(transactionsBox.length, equals(2));
      expect(await syncQueue.count(), equals(1));

      final newAuthService = AuthSessionService();
      final freshSecurityManager = SessionSecurityManager(
        authService: newAuthService,
        userBoxes: [
          peopleBox,
          transactionsBox,
          workspacesBox,
          expensesBox,
          settlementBox,
          remindersBox,
          recurringBillsBox,
          budgetsBox,
        ],
        syncQueue: syncQueue,
        syncEngine: syncEngine,
        markerStore: markerStore,
      );

      await freshSecurityManager.performStartupRecovery();

      expect(transactionsBox.isEmpty, isTrue);
      expect(await syncQueue.count(), equals(0));
      expect(await markerStore.isCleanupPending(), isFalse);
    });

    test('25. Startup refuses authentication when cleanup fails', () async {
      await markerStore.markCleanupPending();
      await transactionsBox.put('tx-1', '{"amount": 100}');

      // Corrupt a box so recovery clear/verification fails
      await transactionsBox.close();

      final newAuthService = AuthSessionService();
      final freshSecurityManager = SessionSecurityManager(
        authService: newAuthService,
        userBoxes: [
          peopleBox,
          transactionsBox,
          workspacesBox,
          expensesBox,
          settlementBox,
          remindersBox,
          recurringBillsBox,
          budgetsBox,
        ],
        syncQueue: syncQueue,
        syncEngine: syncEngine,
        markerStore: markerStore,
      );

      await expectLater(
        freshSecurityManager.performStartupRecovery(),
        throwsA(isA<SessionSecurityException>()),
      );

      expect(freshSecurityManager.isCleanupFailed, isTrue);
      expect(await markerStore.isCleanupPending(), isTrue);

      // Attempting login after failed startup recovery fails closed
      expect(
        () => newAuthService.loginMock(name: 'User B'),
        throwsA(isA<SessionSecurityException>()),
      );
    });

    test('26. Marker is removed only after successful verification', () async {
      authService.loginMock(name: 'User A');
      await transactionsBox.put('tx-1', '{"amount": 100}');

      expect(await markerStore.isCleanupPending(), isFalse);
      await authService.logout(mode: LogoutMode.clearLocalData);

      // Only after successful teardown and verification is marker cleared
      expect(await markerStore.isCleanupPending(), isFalse);
      expect(transactionsBox.isEmpty, isTrue);
      expect(await syncQueue.count(), equals(0));
    });

    test('27. A failed marker write prevents cleanup from starting', () async {
      authService.loginMock(name: 'User A');
      await transactionsBox.put('tx-secure-1', '{"val": 999}');
      await syncQueue.enqueue(createOp(id: 'op-active-1'));

      markerStore.failMarkPending = true;

      // Logout must abort immediately and throw
      await expectLater(
        authService.logout(mode: LogoutMode.clearLocalData),
        throwsA(isA<SessionSecurityException>()),
      );

      // Storage was not deleted because marker write failed
      expect(transactionsBox.containsKey('tx-secure-1'), isTrue);
      expect(await syncQueue.count(), equals(1));
    });
  });

  group('SEC-05 Part 5: Strict Sync Ownership & Legacy Migration Tests', () {
    test('28. Legacy operation with null user ID is never transmitted',
        () async {
      authService.loginMock(id: 'user-b', name: 'User B');

      // Put legacy operation directly in queue without user_id
      await syncQueue.enqueue(
        PendingSyncOperation(
          id: 'op-legacy-null',
          entityType: 'transaction',
          entityId: 'tx-legacy',
          action: 'upsert',
          snapshot: {'amount': 500},
          clientVersion: 1,
          createdAt: DateTime.now().toUtc(),
          workspaceId: 'ws-test',
          userId: null,
        ),
      );

      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isTrue);
      // Legacy operation was NOT pushed over transport
      expect(transport.pushedChanges.isEmpty, isTrue);
      expect(result.itemsPushed, equals(0));

      // It was safely quarantined instead of transmitted
      expect(await syncQueue.count(), equals(0));
      expect(await syncQueue.quarantinedCount(), equals(1));
      final quarantined = await syncQueue.getQuarantinedOperations();
      expect(quarantined.single.operationId, equals('op-legacy-null'));
      expect(
        quarantined.single.errorCategory,
        equals(QuarantineErrorCategory.unattributedLegacyOperation),
      );
    });

    test('29. Mismatched user ID is never transmitted', () async {
      authService.loginMock(id: 'user-b', name: 'User B');

      // Enqueue operation belonging to User A
      await syncQueue.enqueue(
        createOp(
          id: 'op-usera-foreign',
          userId: 'user-a',
          entityId: 'tx-alien',
        ),
      );

      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isTrue);
      // Mismatched operation was NOT pushed under User B token
      expect(transport.pushedChanges.isEmpty, isTrue);
      expect(result.itemsPushed, equals(0));

      // Quarantined as session owner mismatch
      expect(await syncQueue.count(), equals(0));
      expect(await syncQueue.quarantinedCount(), equals(1));
      final quarantined = await syncQueue.getQuarantinedOperations();
      expect(
        quarantined.single.errorCategory,
        equals(QuarantineErrorCategory.sessionOwnerMismatch),
      );
    });

    test('30. Original raw payload survives quarantine', () async {
      authService.loginMock(id: 'user-b', name: 'User B');

      const rawLegacyJson =
          '{"id":"op-raw-preserved","entity_type":"transaction","entity_id":"tx-pres","action":"upsert","snapshot":{"raw_val":12345},"client_version":1,"created_at":"2026-01-01T00:00:00.000Z","retry_count":0,"workspace_id":"ws-test"}';
      await syncQueueBox.put('op-raw-preserved', rawLegacyJson);
      expect(syncQueueBox.containsKey('op-raw-preserved'), isTrue);

      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isTrue);

      // Verify original raw payload was preserved byte-for-byte in quarantine
      final quarantined = await syncQueue.getQuarantinedOperations();
      expect(quarantined.single.rawPayload, equals(rawLegacyJson));
      expect(syncQueueBox.containsKey('op-raw-preserved'), isFalse);
    });

    test('31. Quarantine failure preserves the active operation', () async {
      authService.loginMock(id: 'user-b', name: 'User B');

      // Close quarantine box to force quarantine write failure
      await syncQueueQuarantineBox.close();

      await syncQueue.enqueue(
        createOp(
          id: 'op-cannot-quarantine',
          userId: null,
        ),
      );

      final result = await syncEngine.synchronize('ws-test');
      // Sync failed closed
      expect(result.success, isFalse);
      expect(result.error, contains('Failed to quarantine'));

      // Active queue record remains preserved on failure
      expect(syncQueueBox.containsKey('op-cannot-quarantine'), isTrue);
    });

    test('32. Valid operations belonging to User B can still sync', () async {
      authService.loginMock(id: 'user-b', name: 'User B');

      // Enqueue 1 legacy operation with null userId
      await syncQueue.enqueue(
        createOp(
          id: 'op-legacy-1',
          entityId: 'tx-legacy-1',
          userId: null,
        ),
      );

      // Enqueue 1 valid operation belonging to active User B
      await syncQueue.enqueue(
        createOp(
          id: 'op-valid-userb',
          entityId: 'tx-valid-userb',
          userId: 'user-b',
        ),
      );

      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isTrue);
      // Valid item was pushed!
      expect(result.itemsPushed, equals(1));
      expect(transport.pushedChanges.length, equals(1));
      expect(
        transport.pushedChanges.single['entity_id'],
        equals('tx-valid-userb'),
      );

      // Legacy item was quarantined
      expect(await syncQueue.count(), equals(0));
      expect(await syncQueue.quarantinedCount(), equals(1));
      final quarantined = await syncQueue.getQuarantinedOperations();
      expect(quarantined.single.operationId, equals('op-legacy-1'));
    });

    test('33. User A operations cannot be sent using User B token', () async {
      // User A enqueued operations before logging out
      await syncQueue.enqueue(
        createOp(
          id: 'op-secret-usera',
          entityId: 'tx-secret-usera',
          userId: 'user-a',
        ),
      );

      // User B logs in
      authService.loginMock(id: 'user-b', name: 'User B');

      // Sync runs
      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isTrue);

      // User A's operation was NOT sent with User B's token
      expect(transport.pushedChanges.isEmpty, isTrue);
      expect(result.itemsPushed, equals(0));

      final quarantined = await syncQueue.getQuarantinedOperations();
      expect(quarantined.single.operationId, equals('op-secret-usera'));
      expect(
        quarantined.single.errorCategory,
        equals(QuarantineErrorCategory.sessionOwnerMismatch),
      );
    });

    test(
        '34. New repository mutations without an authenticated user cannot create ownerless queue entries',
        () async {
      // Ensure completely unauthenticated
      expect(authService.isAuthenticated, isFalse);

      final txRepo = HybridTransactionRepository(
        localRepo: HiveTransactionRepository(transactionsBox),
        syncQueue: syncQueue,
        getUserId: () => authService.currentUser?.id,
      );

      final txn = LedgerTransaction(
        id: 'tx-unauth-attempt',
        workspaceId: 'ws-test',
        description: 'Unauthorized expense',
        amount: Money.fromRupees(500),
        type: TransactionType.expense,
        date: DateTime.now(),
      );

      // Repository mutation must throw StateError
      expect(
        () => txRepo.save(txn),
        throwsA(isA<StateError>()),
      );

      // Local box and sync queue remain strictly untouched
      expect(transactionsBox.containsKey('tx-unauth-attempt'), isFalse);
      expect(await syncQueue.count(), equals(0));
    });

    test(
        '35. Storage key differs from operation ID: original Hive record is deleted and invalid-only batch terminates without spinning',
        () async {
      authService.loginMock(id: 'active-user', name: 'Active User');

      // Put legacy operation without user ID under completely arbitrary storage key
      const rawPayload =
          '{"id":"inner-op-999","entity_type":"transaction","entity_id":"tx-999","action":"upsert","snapshot":{"v":1},"client_version":1,"created_at":"2026-02-01T00:00:00.000Z","workspace_id":"ws-test"}';
      await syncQueueBox.put('arbitrary-storage-key-123', rawPayload);
      expect(syncQueueBox.containsKey('arbitrary-storage-key-123'), isTrue);

      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isTrue);
      expect(result.itemsPushed, equals(0));

      // Active Hive record at 'arbitrary-storage-key-123' must be deleted
      expect(syncQueueBox.containsKey('arbitrary-storage-key-123'), isFalse);
      expect(await syncQueue.count(), equals(0));

      // Quarantined under the actual storage key with exact raw payload preserved
      final quarantined = await syncQueue.getQuarantinedOperations();
      expect(quarantined.length, equals(1));
      expect(
        quarantined.single.storageKey,
        equals('arbitrary-storage-key-123'),
      );
      expect(quarantined.single.operationId, equals('inner-op-999'));
      expect(quarantined.single.rawPayload, equals(rawPayload));
    });

    test(
        '36. Multiple invalid operations with custom storage keys are all quarantined and terminated cleanly',
        () async {
      authService.loginMock(id: 'active-user', name: 'Active User');

      await syncQueueBox.put(
        'key-invalid-1',
        '{"id":"op-inv-1","entity_type":"person","entity_id":"p-1","action":"upsert","snapshot":{},"client_version":1,"created_at":"2026-02-01T00:00:00.000Z","workspace_id":"ws-test"}',
      );
      await syncQueueBox.put(
        'key-invalid-2',
        '{"id":"op-inv-2","entity_type":"person","entity_id":"p-2","action":"upsert","snapshot":{},"client_version":1,"created_at":"2026-02-01T00:00:01.000Z","workspace_id":"ws-test","user_id":"other-user"}',
      );

      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isTrue);
      expect(result.itemsPushed, equals(0));

      // Both deleted from active queue
      expect(syncQueueBox.containsKey('key-invalid-1'), isFalse);
      expect(syncQueueBox.containsKey('key-invalid-2'), isFalse);
      expect(await syncQueue.count(), equals(0));

      // Both quarantined
      expect(await syncQueue.quarantinedCount(), equals(2));
    });

    test(
        '37. Mixed batch: multiple invalid and valid operations correctly separates quarantine and transmission',
        () async {
      authService.loginMock(id: 'active-user', name: 'Active User');

      // 1 invalid legacy op
      await syncQueueBox.put(
        'legacy-key',
        '{"id":"op-legacy","entity_type":"transaction","entity_id":"tx-leg","action":"upsert","snapshot":{"val":1},"client_version":1,"created_at":"2026-02-01T00:00:00.000Z","workspace_id":"ws-test"}',
      );

      // 1 valid op
      await syncQueue.enqueue(
        createOp(
          id: 'op-valid',
          entityId: 'tx-valid',
          userId: 'active-user',
        ),
      );

      final result = await syncEngine.synchronize('ws-test');
      expect(result.success, isTrue);
      expect(result.itemsPushed, equals(1));
      expect(transport.pushedChanges.length, equals(1));
      expect(transport.pushedChanges.single['entity_id'], equals('tx-valid'));

      // Active queue is completely empty
      expect(syncQueueBox.containsKey('legacy-key'), isFalse);
      expect(await syncQueue.count(), equals(0));

      // Legacy op quarantined
      expect(await syncQueue.quarantinedCount(), equals(1));
    });
  });
}
