import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_analytics_engine.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/add_shared_expense_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/features/statements/statement_builder_service.dart';
import 'package:udhar_book/features/statements/statement_export_dialog.dart';
import 'package:udhar_book/features/statements/statement_models.dart';
import 'package:udhar_book/presentation/udhar_app.dart';

class _InMemoryPersonRepo implements IPersonRepository {
  final List<Person> items = [];
  @override
  Future<List<Person>> getAll() async => List.of(items);
  @override
  Future<Person?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(Person person) async {
    items.removeWhere((e) => e.id == person.id);
    items.add(person);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _InMemoryTxRepo implements ITransactionRepository {
  final List<LedgerTransaction> items = [];
  bool failNextGetAll = false;
  bool failOnSave = false;

  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async {
    if (failNextGetAll) {
      failNextGetAll = false;
      throw StateError('Simulated corrupted storage read failure');
    }
    return workspaceId == null
        ? List.of(items)
        : items.where((e) => e.workspaceId == workspaceId).toList();
  }

  @override
  Future<LedgerTransaction?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;

  @override
  Future<void> save(LedgerTransaction transaction) async {
    if (failOnSave) throw StateError('Simulated transaction write failure');
    items.removeWhere((e) => e.id == transaction.id);
    items.add(transaction);
  }

  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _InMemoryWorkspaceRepo implements IWorkspaceRepository {
  final List<Workspace> items = [];
  @override
  Future<List<Workspace>> getAll() async => List.of(items);
  @override
  Future<Workspace?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(Workspace workspace) async {
    items.removeWhere((e) => e.id == workspace.id);
    items.add(workspace);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _InMemorySharedExpenseRepo implements ISharedExpenseRepository {
  final List<SharedExpense> items = [];
  final List<String> deletedIds = [];

  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((e) => e.workspaceId == workspaceId).toList();

  @override
  Future<void> save(SharedExpense expense) async {
    items.removeWhere((e) => e.id == expense.id);
    items.add(expense);
  }

  @override
  Future<void> delete(String id) async {
    deletedIds.add(id);
    items.removeWhere((e) => e.id == id);
  }
}

class _InMemorySettlementRepo implements ISettlementRepository {
  final List<Settlement> items = [];
  @override
  Future<List<Settlement>> getAll() async => List.of(items);
  @override
  Future<void> save(Settlement settlement) async {
    items.removeWhere((e) => e.id == settlement.id);
    items.add(settlement);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _InMemoryReminderRepo implements IReminderRepository {
  final List<ScheduledReminder> items = [];
  @override
  Future<List<ScheduledReminder>> getAll() async => List.of(items);
  @override
  Future<List<ScheduledReminder>> getPendingReminders() async =>
      items.where((e) => e.status == ReminderStatus.scheduled).toList();
  @override
  Future<void> save(ScheduledReminder reminder) async {
    items.removeWhere((e) => e.id == reminder.id);
    items.add(reminder);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _InMemoryRecurringBillRepo implements IRecurringBillRepository {
  final List<RecurringBill> items = [];
  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((e) => e.workspaceId == workspaceId).toList();
  @override
  Future<RecurringBill?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(RecurringBill bill) async {
    items.removeWhere((e) => e.id == bill.id);
    items.add(bill);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _NoopSyncTransport implements ISyncTransport {
  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async =>
      {'entities': <String, dynamic>{}, 'max_version': sinceVersion, 'has_more': false};

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async =>
      {'accepted': const [], 'conflicts': const [], 'rolled_back': const []};
}

class _InMemoryBudgetRepo implements IBudgetRepository {
  final List<CategoryBudget> items = [];
  @override
  Future<List<CategoryBudget>> getAll({
    String? workspaceId,
    int? month,
    int? year,
  }) async =>
      List.of(items);
  @override
  Future<CategoryBudget?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(CategoryBudget budget) async {
    items.removeWhere((e) => e.id == budget.id);
    items.add(budget);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

void main() {
  group('GAP-07: Corrupt Hive record isolation across all 8 repositories', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('udhar_phase4_hive_');
      Hive.init(tempDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('all 8 Hive repositories skip corrupted JSON and report key', () async {
      final corruptKeys = <String>[];
      void onCorrupt(String id, Object error, StackTrace st) {
        corruptKeys.add(id);
      }

      final personBox = await Hive.openBox<String>('p4_people');
      final personRepo =
          HivePersonRepository(personBox, onCorruptRecord: onCorrupt);
      await personRepo.save(Person(id: 'p-valid', name: 'Ali'));
      await personBox.put('p-bad', '{not-json');
      expect((await personRepo.getAll()).map((e) => e.id), ['p-valid']);
      expect(await personRepo.getById('p-bad'), isNull);

      final txBox = await Hive.openBox<String>('p4_txs');
      final txRepo =
          HiveTransactionRepository(txBox, onCorruptRecord: onCorrupt);
      await txRepo.save(LedgerTransaction(
        id: 't-valid',
        type: TransactionType.expense,
        description: 'Tea',
        amount: Money.fromRupees(50),
      ));
      await txBox.put('t-bad', '{"schemaVersion":99}');
      expect((await txRepo.getAll()).map((e) => e.id), ['t-valid']);
      expect(await txRepo.getById('t-bad'), isNull);

      final wsBox = await Hive.openBox<String>('p4_ws');
      final wsRepo =
          HiveWorkspaceRepository(wsBox, onCorruptRecord: onCorrupt);
      await wsRepo.save(Workspace(id: 'w-valid', name: 'Flat'));
      await wsBox.put('w-bad', '[]');
      expect((await wsRepo.getAll()).map((e) => e.id), ['w-valid']);
      expect(await wsRepo.getById('w-bad'), isNull);

      final expBox = await Hive.openBox<String>('p4_exp');
      final expRepo =
          HiveSharedExpenseRepository(expBox, onCorruptRecord: onCorrupt);
      await expRepo.save(SharedExpense(
        id: 'e-valid',
        description: 'Dinner',
        totalAmount: Money.fromRupees(1000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'p-valid',
            assignedShare: Money.fromRupees(1000),
            actualContribution: Money.fromRupees(1000),
          ),
        ],
      ));
      await expBox.put('e-bad', '{broken');
      expect((await expRepo.getAll()).map((e) => e.id), ['e-valid']);

      final setBox = await Hive.openBox<String>('p4_set');
      final setRepo =
          HiveSettlementRepository(setBox, onCorruptRecord: onCorrupt);
      await setRepo.save(Settlement(
        id: 's-valid',
        fromPersonId: 'p1',
        toPersonId: 'p2',
        amount: Money.fromRupees(200),
      ));
      await setBox.put('s-bad', '{"schemaVersion":1,"amount":"wrong"}');
      expect((await setRepo.getAll()).map((e) => e.id), ['s-valid']);

      final remBox = await Hive.openBox<String>('p4_rem');
      final remRepo = HiveReminderRepository(remBox, onCorruptRecord: onCorrupt);
      await remRepo.save(ScheduledReminder(
        id: 'r-valid',
        recipientName: 'Ali',
        amount: Money.fromRupees(500),
        reason: 'Rent split reminder',
        intervalLabel: '3 days before',
        scheduledDate: DateTime.utc(2026, 12, 1),
      ));
      await remBox.put('r-bad', 'corrupt');
      expect((await remRepo.getAll()).map((e) => e.id), ['r-valid']);

      final billBox = await Hive.openBox<String>('p4_bill');
      final billRepo =
          HiveRecurringBillRepository(billBox, onCorruptRecord: onCorrupt);
      await billRepo.save(RecurringBill(
        id: 'b-valid',
        title: 'Internet',
        category: RecurringCategory.internet,
        totalAmount: Money.fromRupees(3000),
        dueDay: 10,
        nextDueDate: DateTime.utc(2026, 12, 10),
        members: [
          RecurringBillMember(
            personId: 'p-valid',
            shareAmount: Money.fromRupees(3000),
          ),
        ],
      ));
      await billBox.put('b-bad', '{bad-bill');
      expect((await billRepo.getAll()).map((e) => e.id), ['b-valid']);
      expect(await billRepo.getById('b-bad'), isNull);

      final budgetBox = await Hive.openBox<String>('p4_budget');
      final budgetRepo =
          HiveBudgetRepository(budgetBox, onCorruptRecord: onCorrupt);
      await budgetRepo.save(CategoryBudget(
        id: 'bg-valid',
        category: 'Food',
        month: 12,
        year: 2026,
        limitAmount: Money.fromRupees(10000),
      ));
      await budgetBox.put('bg-bad', '{bad-budget');
      expect((await budgetRepo.getAll()).map((e) => e.id), ['bg-valid']);
      expect(await budgetRepo.getById('bg-bad'), isNull);

      expect(
        corruptKeys,
        containsAll([
          'p-bad',
          't-bad',
          'w-bad',
          'e-bad',
          's-bad',
          'r-bad',
          'b-bad',
          'bg-bad',
        ]),
      );
    });

    testWidgets('UdharApp FutureBuilder renders error view and retries',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('RenderFlex overflowed')) {
          return;
        }
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final qBox = await tester.runAsync(() => Hive.openBox<String>('p4_ui_sync_q'));
      final syncQueue = HiveSyncQueue(qBox!);
      final authService = AuthSessionService();
      final securityManager = SessionSecurityManager(
        authService: authService,
        userBoxes: const [],
        syncQueue: syncQueue,
        markerStore: InMemoryCleanupMarkerStore(),
      );
      final syncEngine = SyncEngine(
        queue: syncQueue,
        transport: _NoopSyncTransport(),
        isAuthenticated: () => false,
        getActiveUserId: () => null,
        getActiveSessionId: () => null,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(syncEngine.dispose);

      final txRepo = _InMemoryTxRepo()..failNextGetAll = true;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthSessionService>.value(
              value: authService,
            ),
            Provider<SessionSecurityManager>.value(value: securityManager),
            Provider<SyncEngine>.value(value: syncEngine),
            Provider<ITransactionRepository>.value(value: txRepo),
            Provider<IPersonRepository>.value(value: _InMemoryPersonRepo()),
            Provider<IWorkspaceRepository>.value(
              value: _InMemoryWorkspaceRepo(),
            ),
            Provider<ISharedExpenseRepository>.value(
              value: _InMemorySharedExpenseRepo(),
            ),
            Provider<IReminderRepository>.value(value: _InMemoryReminderRepo()),
            Provider<IRecurringBillRepository>.value(
              value: _InMemoryRecurringBillRepo(),
            ),
            Provider<IBudgetRepository>.value(value: _InMemoryBudgetRepo()),
            Provider<ISettlementRepository>.value(
              value: _InMemorySettlementRepo(),
            ),
          ],
          child: const MaterialApp(home: UdharApp()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Could not load ledger data'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Could not load ledger data'), findsNothing);

      // Drain delayed entrance timers scheduled by freshly built dashboard widgets.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('GAP-15: BudgetAnalyticsEngine dedup & business-date filtering', () {
    test('does not double-count linked shared expenses and uses expense date',
        () {
      final linkedTx = LedgerTransaction(
        id: 'tx-linked-1',
        workspaceId: 'ws-1',
        type: TransactionType.sharedExpense,
        description: 'Electricity Bill',
        amount: Money.fromRupees(6000),
        category: 'Utilities',
        date: DateTime.utc(2026, 5, 10),
        createdAt: DateTime.utc(2026, 5, 10),
      );
      final linkedExpense = SharedExpense(
        id: 'exp-linked-1',
        workspaceId: 'ws-1',
        transactionId: linkedTx.id,
        description: 'Electricity Bill',
        totalAmount: Money.fromRupees(6000),
        splitMethod: SplitMethod.equal,
        date: DateTime.utc(2026, 5, 10),
        createdAt: DateTime.utc(2026, 6, 1), // different createdAt month
        participants: [
          ExpenseParticipant(
            personId: 'p1',
            assignedShare: Money.fromRupees(6000),
            actualContribution: Money.fromRupees(6000),
          ),
        ],
      );
      // Legacy pair without explicit transactionId
      final legacyTx = LedgerTransaction(
        id: 'tx-legacy-1',
        workspaceId: 'ws-1',
        type: TransactionType.sharedExpense,
        description: 'Groceries Run',
        amount: Money.fromRupees(2500),
        category: 'Groceries',
        date: DateTime.utc(2026, 5, 12),
        createdAt: DateTime.utc(2026, 5, 12),
      );
      final legacyExpense = SharedExpense(
        id: 'exp-legacy-1',
        workspaceId: 'ws-1',
        description: 'Groceries Run',
        totalAmount: Money.fromRupees(2500),
        splitMethod: SplitMethod.equal,
        date: DateTime.utc(2026, 5, 12),
        createdAt: DateTime.utc(2026, 5, 12),
        participants: [
          ExpenseParticipant(
            personId: 'p1',
            assignedShare: Money.fromRupees(2500),
            actualContribution: Money.fromRupees(2500),
          ),
        ],
      );
      // Standalone expense dated in May, created in June -> must appear in May, NOT June
      final standaloneMay = SharedExpense(
        id: 'exp-standalone-may',
        workspaceId: 'ws-1',
        description: 'Internet Wi-Fi',
        totalAmount: Money.fromRupees(4000),
        splitMethod: SplitMethod.equal,
        date: DateTime.utc(2026, 5, 20),
        createdAt: DateTime.utc(2026, 6, 2),
        participants: [
          ExpenseParticipant(
            personId: 'p1',
            assignedShare: Money.fromRupees(4000),
            actualContribution: Money.fromRupees(4000),
          ),
        ],
      );

      final mayAnalytics = BudgetAnalyticsEngine.computeAnalytics(
        month: 5,
        year: 2026,
        workspaceId: 'ws-1',
        transactions: [linkedTx, legacyTx],
        sharedExpenses: [linkedExpense, legacyExpense, standaloneMay],
        recurringBills: const [],
        budgets: const [],
        people: [Person(id: 'p1', name: 'Ali')],
      );

      // 6000 + 2500 + 4000 = 12500 Rs (NOT 21000 Rs double-counted!)
      expect(mayAnalytics.totalSpent.paisa, 12500 * 100);
      expect(mayAnalytics.dailyTrends[19].amount.paisa, 4000 * 100);

      final juneAnalytics = BudgetAnalyticsEngine.computeAnalytics(
        month: 6,
        year: 2026,
        workspaceId: 'ws-1',
        transactions: [linkedTx, legacyTx],
        sharedExpenses: [linkedExpense, legacyExpense, standaloneMay],
        recurringBills: const [],
        budgets: const [],
        people: [Person(id: 'p1', name: 'Ali')],
      );
      expect(juneAnalytics.totalSpent.paisa, 0);
    });
  });

  group('GAP-15: AddSharedExpenseDialog rollback on second-write failure', () {
    testWidgets('rolls back saved SharedExpense if transaction save throws',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('RenderFlex overflowed')) {
          return;
        }
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final expRepo = _InMemorySharedExpenseRepo();
      final txRepo = _InMemoryTxRepo()..failOnSave = true;
      final person = Person(id: 'p1', name: 'Ali');
      final ws = Workspace(id: 'ws-1', name: 'Flat');
      var added = false;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ISharedExpenseRepository>.value(value: expRepo),
            Provider<ITransactionRepository>.value(value: txRepo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showAddSharedExpenseDialog(
                    ctx,
                    people: [person],
                    workspaces: [ws],
                    activeWorkspaceName: 'Flat',
                    onExpenseAdded: () => added = true,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(AddSharedExpenseKeys.descField),
        'Shared Gas Bill',
      );
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '1200');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();

      expect(added, isFalse);
      expect(expRepo.items, isEmpty);
      // Phase 4R: parent LedgerTransaction is now saved FIRST, so when
      // txRepo.save throws, SharedExpense is never persisted or deleted.
      expect(expRepo.deletedIds, isEmpty);
      expect(txRepo.items, isEmpty);
    });
  });

  group('GAP-15: Workspace statements and WhatsApp export text', () {
    test('buildWorkspaceStatement includes standalone shared expenses without double-counting and separates unpaid recurring bills',
        () {
      // Phase 4R correction: an unpaid recurring bill is a scheduled future
      // obligation, NOT recorded spending. Previously this test expected an
      // unpaid Monthly Rent bill to inflate totalDebit and closingBalance.
      // It also uses a fixed referenceDate so days 5/6/10 never fall after
      // `now` during the first 10 days of a month.
      final ws = Workspace(id: 'ws-1', name: 'Flat 4B', type: WorkspaceType.household);
      final refDate = DateTime(2026, 5, 25);
      final inMonth = DateTime(2026, 5, 5);

      final linkedTx = LedgerTransaction(
        id: 'tx-1',
        workspaceId: ws.id,
        type: TransactionType.sharedExpense,
        description: 'Dinner Split',
        amount: Money.fromRupees(2000),
        date: inMonth,
      );
      final linkedExp = SharedExpense(
        id: 'exp-1',
        workspaceId: ws.id,
        transactionId: linkedTx.id,
        description: 'Dinner Split',
        totalAmount: Money.fromRupees(2000),
        splitMethod: SplitMethod.equal,
        date: inMonth,
        participants: [
          ExpenseParticipant(
            personId: 'p1',
            assignedShare: Money.fromRupees(2000),
            actualContribution: Money.fromRupees(2000),
          ),
        ],
      );
      final standaloneExp = SharedExpense(
        id: 'exp-2',
        workspaceId: ws.id,
        description: 'Water Bottle Refill',
        totalAmount: Money.fromRupees(500),
        splitMethod: SplitMethod.equal,
        date: DateTime(2026, 5, 6),
        participants: [
          ExpenseParticipant(
            personId: 'p1',
            assignedShare: Money.fromRupees(500),
            actualContribution: Money.fromRupees(500),
          ),
        ],
      );
      final bill = RecurringBill(
        id: 'bill-1',
        workspaceId: ws.id,
        title: 'Monthly Rent',
        category: RecurringCategory.rent,
        totalAmount: Money.fromRupees(30000),
        dueDay: 1,
        nextDueDate: DateTime.utc(2026, 5, 10),
        members: [
          RecurringBillMember(
            personId: 'p1',
            shareAmount: Money.fromRupees(30000),
          ),
        ],
      );

      final report = StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: [linkedTx],
        sharedExpenses: [linkedExp, standaloneExp],
        recurringBills: [bill],
        period: StatementPeriod.thisMonth,
        referenceDate: refDate,
      );

      // Recorded spending: 2000 (linkedTx once) + 500 (standaloneExp) = 2500.
      // Unpaid Monthly Rent (30000) is tracked separately in scheduledObligations.
      expect(report.items, hasLength(2));
      expect(report.totalDebit.paisa, 2500 * 100);
      expect(report.closingBalance.paisa, 2500 * 100);
      expect(
        report.items.any((i) => i.description.contains('Monthly Rent')),
        isFalse,
      );
      expect(
        report.items.any((i) => i.description == 'Water Bottle Refill'),
        isTrue,
      );
      expect(report.scheduledObligations, hasLength(1));
      expect(report.scheduledObligations.single.title, 'Monthly Rent');
      expect(report.scheduledObligations.single.unpaidAmount.paisa, 30000 * 100);
      expect(report.scheduledObligationsTotal.paisa, 30000 * 100);
    });

    testWidgets('StatementExportDialog renders workspace WhatsApp text for workspace statements',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('RenderFlex overflowed')) {
          return;
        }
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final ws = Workspace(id: 'ws-1', name: 'Flat 4B', type: WorkspaceType.household);
      final now = DateTime.now();
      final tx = LedgerTransaction(
        id: 'tx-1',
        workspaceId: ws.id,
        type: TransactionType.expense,
        description: 'Gas Bill',
        amount: Money.fromRupees(1500),
        date: DateTime(now.year, now.month, 3),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showStatementExportDialog(
                  ctx,
                  workspace: ws,
                  transactions: [tx],
                ),
                child: const Text('Export'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('WhatsApp Summary'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Monthly Expense Statement'), findsOneWidget);
      expect(find.textContaining('Assalam-o-Alaikum'), findsNothing);
    });
  });

  group('GAP-15: Transaction edit preserves metadata and party roles', () {
    testWidgets('editing a transaction preserves role, notes, createdAt, and metadata',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('RenderFlex overflowed')) {
          return;
        }
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final qBox = await tester.runAsync(() => Hive.openBox<String>('p4_edit_tx_q'));
      final syncQueue = HiveSyncQueue(qBox!);
      final authService = AuthSessionService();
      final securityManager = SessionSecurityManager(
        authService: authService,
        userBoxes: const [],
        syncQueue: syncQueue,
        markerStore: InMemoryCleanupMarkerStore(),
      );
      final syncEngine = SyncEngine(
        queue: syncQueue,
        transport: _NoopSyncTransport(),
        isAuthenticated: () => false,
        getActiveUserId: () => null,
        getActiveSessionId: () => null,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(syncEngine.dispose);

      final person = Person(id: 'p-edit-1', name: 'Sara');
      final ws = Workspace(id: 'ws-edit-1', name: 'Home');
      final originalCreatedAt = DateTime.utc(2026, 1, 15, 8, 30);
      final originalDate = DateTime.utc(2026, 1, 14, 12, 0);
      final originalTx = LedgerTransaction(
        id: 'tx-edit-1',
        workspaceId: ws.id,
        type: TransactionType.debtGiven,
        description: 'Initial Rent Advance',
        amount: Money.fromRupees(5000),
        date: originalDate,
        paymentMethod: PaymentMethod.bankTransfer,
        status: TransactionStatus.confirmed,
        category: 'Rent',
        createdBy: 'creator-42',
        createdAt: originalCreatedAt,
        updatedAt: originalCreatedAt,
        relatedTransactionId: 'rel-99',
        notes: 'Original memo',
        isDemo: true,
        parties: [
          TransactionParty(
            personId: person.id,
            role: PartyRole.payer,
            amount: Money.fromRupees(5000),
          ),
        ],
      );

      final txRepo = _InMemoryTxRepo()..items.add(originalTx);
      final personRepo = _InMemoryPersonRepo()..items.add(person);
      final wsRepo = _InMemoryWorkspaceRepo()..items.add(ws);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthSessionService>.value(
              value: authService,
            ),
            Provider<SessionSecurityManager>.value(value: securityManager),
            Provider<SyncEngine>.value(value: syncEngine),
            Provider<ITransactionRepository>.value(value: txRepo),
            Provider<IPersonRepository>.value(value: personRepo),
            Provider<IWorkspaceRepository>.value(value: wsRepo),
            Provider<ISharedExpenseRepository>.value(
              value: _InMemorySharedExpenseRepo(),
            ),
            Provider<IReminderRepository>.value(value: _InMemoryReminderRepo()),
            Provider<IRecurringBillRepository>.value(
              value: _InMemoryRecurringBillRepo(),
            ),
            Provider<IBudgetRepository>.value(value: _InMemoryBudgetRepo()),
            Provider<ISettlementRepository>.value(
              value: _InMemorySettlementRepo(),
            ),
          ],
          child: const MaterialApp(home: UdharApp()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('Transactions').first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('Initial Rent Advance'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.enterText(
        find.widgetWithText(TextField, 'Initial Rent Advance'),
        'Updated Rent Advance',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '5000'),
        '6500',
      );
      await tester.tap(find.text('Save Changes'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Drain delayed entrance timers scheduled on rebuild.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));

      expect(txRepo.items, hasLength(1));
      final updated = txRepo.items.single;
      expect(updated.description, 'Updated Rent Advance');
      expect(updated.amount.paisa, 6500 * 100);
      expect(updated.createdAt, originalCreatedAt);
      expect(updated.date, originalDate);
      expect(updated.notes, 'Original memo');
      expect(updated.paymentMethod, PaymentMethod.bankTransfer);
      expect(updated.createdBy, 'creator-42');
      expect(updated.relatedTransactionId, 'rel-99');
      expect(updated.isDemo, isTrue);
      expect(updated.parties, hasLength(1));
      expect(updated.parties.single.personId, person.id);
      expect(updated.parties.single.role, PartyRole.payer);
      expect(updated.parties.single.amount?.paisa, 6500 * 100);
    });
  });
}
