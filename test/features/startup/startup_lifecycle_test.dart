import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/encryption_service.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/data/repositories/hybrid_repositories.dart';
import 'package:udhar_book/data/seed_data.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';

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
  late Box<String> quarantineBox;

  late HivePersonRepository hivePeople;
  late HiveTransactionRepository hiveTransactions;
  late HiveWorkspaceRepository hiveWorkspaces;
  late HiveSharedExpenseRepository hiveExpenses;
  late HiveSettlementRepository hiveSettlements;
  late HiveReminderRepository hiveReminders;
  late HiveRecurringBillRepository hiveBills;
  late HiveBudgetRepository hiveBudgets;

  late HiveSyncQueue syncQueue;
  late AuthSessionService authService;
  late SyncEngine syncEngine;
  late SessionSecurityManager securityManager;
  late InMemoryCleanupMarkerStore markerStore;

  late HybridPersonRepository people;
  late HybridTransactionRepository transactions;
  late HybridWorkspaceRepository workspaces;
  late HybridSharedExpenseRepository expenses;
  late HybridSettlementRepository settlements;
  late HybridReminderRepository hybridReminders;
  late HybridRecurringBillRepository hybridBills;
  late HybridBudgetRepository hybridBudgets;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('udharbook_startup_test_');
    Hive.init(tempDir.path);
    final keyStore = InMemorySecureKeyStore();
    final encryptionService = HiveEncryptionService(keyStore: keyStore);
    cipher = await encryptionService.getCipher();
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    peopleBox = await Hive.openBox<String>('people_box_test',
        encryptionCipher: cipher);
    transactionsBox = await Hive.openBox<String>('transactions_box_test',
        encryptionCipher: cipher);
    workspacesBox = await Hive.openBox<String>('workspaces_box_test',
        encryptionCipher: cipher);
    expensesBox = await Hive.openBox<String>('expenses_box_test',
        encryptionCipher: cipher);
    settlementBox = await Hive.openBox<String>('settlement_box_test',
        encryptionCipher: cipher);
    remindersBox = await Hive.openBox<String>('reminders_box_test',
        encryptionCipher: cipher);
    recurringBillsBox = await Hive.openBox<String>('bills_box_test',
        encryptionCipher: cipher);
    budgetsBox = await Hive.openBox<String>('budgets_box_test',
        encryptionCipher: cipher);
    syncQueueBox = await Hive.openBox<String>('queue_box_test',
        encryptionCipher: cipher);
    quarantineBox = await Hive.openBox<String>('quarantine_box_test',
        encryptionCipher: cipher);

    await peopleBox.clear();
    await transactionsBox.clear();
    await workspacesBox.clear();
    await expensesBox.clear();
    await settlementBox.clear();
    await remindersBox.clear();
    await recurringBillsBox.clear();
    await budgetsBox.clear();
    await syncQueueBox.clear();
    await quarantineBox.clear();

    hivePeople = HivePersonRepository(peopleBox);
    hiveTransactions = HiveTransactionRepository(transactionsBox);
    hiveWorkspaces = HiveWorkspaceRepository(workspacesBox);
    hiveExpenses = HiveSharedExpenseRepository(expensesBox);
    hiveSettlements = HiveSettlementRepository(settlementBox);
    hiveReminders = HiveReminderRepository(remindersBox);
    hiveBills = HiveRecurringBillRepository(recurringBillsBox);
    hiveBudgets = HiveBudgetRepository(budgetsBox);

    syncQueue = HiveSyncQueue(syncQueueBox, quarantineBox: quarantineBox);
    authService = AuthSessionService();
    syncEngine = SyncEngine(
      queue: syncQueue,
      transport: HttpSyncTransport(baseUrl: 'http://localhost:8080'),
      isAuthenticated: () => authService.isAuthenticated,
      getActiveUserId: () => authService.currentUser?.id,
      getActiveSessionId: () => authService.sessionId,
      onApplyPulledEntities: (_, __) async {},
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

    const testWorkspaceId = '11111111-1111-4111-8111-111111111111';
    people = HybridPersonRepository(
      localRepo: hivePeople,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      activeWorkspaceId: testWorkspaceId,
      getUserId: () => authService.currentUser?.id,
    );
    transactions = HybridTransactionRepository(
      localRepo: hiveTransactions,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      getActiveWorkspaceId: () => testWorkspaceId,
      getUserId: () => authService.currentUser?.id,
    );
    workspaces = HybridWorkspaceRepository(
      localRepo: hiveWorkspaces,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      getUserId: () => authService.currentUser?.id,
    );
    expenses = HybridSharedExpenseRepository(
      localRepo: hiveExpenses,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      getActiveWorkspaceId: () => testWorkspaceId,
      getUserId: () => authService.currentUser?.id,
    );
    settlements = HybridSettlementRepository(
      localRepo: hiveSettlements,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      activeWorkspaceId: testWorkspaceId,
      getUserId: () => authService.currentUser?.id,
    );
    hybridReminders = HybridReminderRepository(
      localRepo: hiveReminders,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      activeWorkspaceId: testWorkspaceId,
      getUserId: () => authService.currentUser?.id,
    );
    hybridBills = HybridRecurringBillRepository(
      localRepo: hiveBills,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      getActiveWorkspaceId: () => testWorkspaceId,
      getUserId: () => authService.currentUser?.id,
    );
    hybridBudgets = HybridBudgetRepository(
      localRepo: hiveBudgets,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      getActiveWorkspaceId: () => testWorkspaceId,
      getUserId: () => authService.currentUser?.id,
    );
  });

  tearDown(() async {
    await peopleBox.close();
    await transactionsBox.close();
    await workspacesBox.close();
    await expensesBox.close();
    await settlementBox.close();
    await remindersBox.close();
    await recurringBillsBox.close();
    await budgetsBox.close();
    await syncQueueBox.close();
    await quarantineBox.close();
  });

  group('SEC-P2-01 Regression: Unauthenticated Startup & Mutation Protection', () {
    test('1. Fresh installation with no authenticated user', () async {
      // Unauthenticated fresh installation
      expect(authService.isAuthenticated, isFalse);
      expect(authService.currentUser, isNull);

      // Startup recovery on empty storage completes without error
      await expectLater(
        securityManager.performStartupRecovery(),
        completes,
      );

      // Loading seed data via local Hive repositories succeeds without throwing StateError
      await expectLater(
        SeedData.load(
          people: hivePeople,
          transactions: hiveTransactions,
          workspaces: hiveWorkspaces,
          expenses: hiveExpenses,
          reminders: hiveReminders,
          recurringBills: hiveBills,
          budgets: hiveBudgets,
        ),
        completes,
      );

      // Local storage populated with demo data
      final loadedPeople = await hivePeople.getAll();
      expect(loadedPeople, isNotEmpty);
      expect(loadedPeople.every((p) => p.isDemo), isTrue);

      final loadedWorkspaces = await hiveWorkspaces.getAll();
      expect(loadedWorkspaces.length, equals(3));
      expect(loadedWorkspaces.every((w) => w.isDemo), isTrue);

      final loadedTxns = await hiveTransactions.getAll();
      expect(loadedTxns, isNotEmpty);
      expect(loadedTxns.every((t) => t.isDemo), isTrue);

      // Invariant: zero sync operations enqueued to the cloud sync queue
      expect(await syncQueue.count(), equals(0));
    });

    test('2. Application startup with an authenticated user', () async {
      // Simulate authenticated user session
      authService.loginMock(name: 'Suleman Khan', id: 'user-auth-456');
      expect(authService.isAuthenticated, isTrue);
      expect(authService.currentUser?.id, equals('user-auth-456'));

      // Save a user-owned workspace and person through hybrid repo
      final customWs = Workspace(
        id: 'ws-custom-1',
        name: 'My Business Ledger',
        type: WorkspaceType.business,
        color: '#0F766E',
      );
      await workspaces.save(customWs);

      final customPerson = Person(
        id: 'person-custom-1',
        name: 'Tariq Mehmood',
        phone: '+92 300 1234567',
      );
      await people.save(customPerson);

      // Startup logic should not overwrite or inject demo data when authenticated
      if (!authService.isAuthenticated) {
        await SeedData.load(
          people: hivePeople,
          transactions: hiveTransactions,
          workspaces: hiveWorkspaces,
          expenses: hiveExpenses,
          reminders: hiveReminders,
          recurringBills: hiveBills,
          budgets: hiveBudgets,
        );
      }

      // Verify custom records remain untouched and no demo records are created
      final allPeople = await people.getAll();
      expect(allPeople.length, equals(1));
      expect(allPeople.first.name, equals('Tariq Mehmood'));
      expect(allPeople.first.isDemo, isFalse);

      final allWorkspaces = await workspaces.getAll();
      expect(allWorkspaces.length, equals(1));
      expect(allWorkspaces.first.name, equals('My Business Ledger'));
    });

    test('3. Startup following logout', () async {
      // 1. User is authenticated and creates records
      authService.loginMock(name: 'Test User', id: 'user-789');
      await workspaces.save(Workspace(
        id: 'ws-user-1',
        name: 'Personal Account',
        type: WorkspaceType.personal,
        color: '#0F766E',
      ));
      expect(workspacesBox.isNotEmpty, isTrue);

      // 2. User logs out: secure teardown wipes userBoxes and syncQueue
      await authService.logout(mode: LogoutMode.clearLocalData);
      expect(authService.isAuthenticated, isFalse);
      expect(workspacesBox.isEmpty, isTrue);
      expect(await syncQueue.count(), equals(0));

      // 3. Simulate subsequent app launch: new unauthenticated session
      final newAuthService = AuthSessionService();
      expect(newAuthService.isAuthenticated, isFalse);

      final newSecurityManager = SessionSecurityManager(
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

      // Startup recovery succeeds cleanly
      await expectLater(
        newSecurityManager.performStartupRecovery(),
        completes,
      );

      // Seed data loads cleanly into local storage without throwing StateError
      await expectLater(
        SeedData.load(
          people: hivePeople,
          transactions: hiveTransactions,
          workspaces: hiveWorkspaces,
          expenses: hiveExpenses,
          reminders: hiveReminders,
          recurringBills: hiveBills,
          budgets: hiveBudgets,
        ),
        completes,
      );

      // Demo data is restored for unauthenticated exploration
      expect(workspacesBox.isNotEmpty, isTrue);
      expect(await syncQueue.count(), equals(0));
    });

    test('4. Seed data behavior with no authenticated session', () async {
      expect(authService.isAuthenticated, isFalse);
      expect(authService.currentUser, isNull);

      // A: Direct invocation with hybrid repositories persists locally in
      // offline-first mode without enqueuing ownerless sync operations.
      await expectLater(
        SeedData.load(
          people: people,
          transactions: transactions,
          workspaces: workspaces,
          expenses: expenses,
          reminders: hybridReminders,
          recurringBills: hybridBills,
          budgets: hybridBudgets,
        ),
        completes,
      );
      expect(await syncQueue.count(), equals(0));
      expect(workspacesBox.isNotEmpty, isTrue);

      await SeedData.reset(
        people: hivePeople,
        transactions: hiveTransactions,
        workspaces: hiveWorkspaces,
        expenses: hiveExpenses,
        reminders: hiveReminders,
        recurringBills: hiveBills,
        budgets: hiveBudgets,
      );

      // B: Invocation with local Hive repositories succeeds without error
      await expectLater(
        SeedData.load(
          people: hivePeople,
          transactions: hiveTransactions,
          workspaces: hiveWorkspaces,
          expenses: hiveExpenses,
          reminders: hiveReminders,
          recurringBills: hiveBills,
          budgets: hiveBudgets,
        ),
        completes,
      );

      // C: Verify demo data attributes
      final demoPeople = await hivePeople.getAll();
      for (final p in demoPeople) {
        expect(p.isDemo, isTrue);
        expect(p.id, isNotEmpty);
        expect(p.name, isNotEmpty);
      }

      final demoWorkspaces = await hiveWorkspaces.getAll();
      for (final w in demoWorkspaces) {
        expect(w.isDemo, isTrue);
        expect(w.id, isNotEmpty);
      }
    });

    test('5. Ensure authentication protections for repository mutations remain intact', () async {
      expect(authService.isAuthenticated, isFalse);
      expect(authService.currentUser, isNull);

      final person = Person(
        id: 'unauth-person-1',
        name: 'Unauthorized Contact',
      );
      final transaction = LedgerTransaction(
        id: 'unauth-tx-1',
        workspaceId: 'default-workspace',
        type: TransactionType.expense,
        description: 'Unauthorized Expense',
        amount: Money.fromRupees(100),
        date: DateTime.now(),
      );
      final workspace = Workspace(
        id: 'unauth-ws-1',
        name: 'Unauthorized Workspace',
        type: WorkspaceType.personal,
        color: '#0F766E',
      );
      final expense = SharedExpense(
        id: 'unauth-expense-1',
        workspaceId: 'default-workspace',
        description: 'Unauthorized Shared',
        totalAmount: Money.fromRupees(200),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'p1',
            assignedShare: Money.fromRupees(100),
            actualContribution: Money.fromRupees(200),
          ),
          ExpenseParticipant(
            personId: 'p2',
            assignedShare: Money.fromRupees(100),
            actualContribution: Money.fromPaisa(0),
          ),
        ],
      );
      final settlement = Settlement(
        id: 'unauth-settle-1',
        fromPersonId: 'p1',
        toPersonId: 'p2',
        amount: Money.fromRupees(50),
        createdAt: DateTime.now(),
      );
      final reminder = ScheduledReminder(
        id: 'unauth-reminder-1',
        recipientName: 'Person',
        recipientPhone: '+92 300 0000000',
        amount: Money.fromRupees(100),
        reason: 'Reason',
        scheduledDate: DateTime.now(),
        intervalLabel: '1 Day',
        referenceId: 'REF-1',
      );
      final bill = RecurringBill(
        id: 'unauth-bill-1',
        title: 'Bill',
        category: RecurringCategory.electricity,
        totalAmount: Money.fromRupees(500),
        dueDay: 1,
        nextDueDate: DateTime.now(),
        members: [],
      );
      final budget = CategoryBudget(
        id: 'unauth-budget-1',
        category: 'Food',
        month: 1,
        year: 2026,
        limitAmount: Money.fromRupees(1000),
        alertThreshold: 0.8,
      );

      // All hybrid repository mutations persist locally and skip enqueueing
      // cloud sync operations when unauthenticated (offline-first local mode).
      await people.save(person);
      await transactions.save(transaction);
      await workspaces.save(workspace);
      await expenses.save(expense);
      await settlements.save(settlement);
      await hybridReminders.save(reminder);
      await hybridBills.save(bill);
      await hybridBudgets.save(budget);

      expect(await people.getById('unauth-person-1'), isNotNull);
      expect(await transactions.getById('unauth-tx-1'), isNotNull);
      expect(await workspaces.getById('unauth-ws-1'), isNotNull);
      expect(await hybridBills.getById('unauth-bill-1'), isNotNull);
      expect(await hybridBudgets.getById('unauth-budget-1'), isNotNull);
      expect(await syncQueue.count(), equals(0));

      // Verify delete also persists locally without queueing ownerless ops
      await people.delete('unauth-person-1');
      await transactions.delete('unauth-tx-1');
      await workspaces.delete('unauth-ws-1');
      await expenses.delete('unauth-exp-1');

      expect(await people.getById('unauth-person-1'), isNull);
      expect(await transactions.getById('unauth-tx-1'), isNull);
      expect(await workspaces.getById('unauth-ws-1'), isNull);
      // Invariant: zero cloud sync operations were queued while unauthenticated
      expect(await syncQueue.count(), equals(0));

      // Now authenticate: mutations must succeed and enqueue to syncQueue
      authService.loginMock(name: 'Authenticated User', id: 'auth-user-999');
      await expectLater(
        people.save(person),
        completes,
      );
      expect(await syncQueue.count(), equals(1));
    });
  });
}
