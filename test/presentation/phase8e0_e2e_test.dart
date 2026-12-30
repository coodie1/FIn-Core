import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/encryption_service.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/security/workspace_access_controller.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/add_shared_expense_dialog.dart';
import 'package:udhar_book/features/shared_expenses/settle_debt_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/presentation/shared_workspace/shared_workspace_keys.dart';
import 'package:udhar_book/presentation/udhar_app.dart';
import 'package:udhar_book/theme/app_theme.dart';

class _MemPerson implements IPersonRepository {
  _MemPerson(List<Person> seed) : items = List.of(seed);
  final List<Person> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((p) => p.id == id);
  @override
  Future<List<Person>> getAll() async => List.of(items);
  @override
  Future<Person?> getById(String id) async =>
      items.where((p) => p.id == id).firstOrNull;
  @override
  Future<void> save(Person person) async {
    items.removeWhere((p) => p.id == person.id);
    items.add(person);
  }
}

class _MemTx implements ITransactionRepository {
  _MemTx(List<LedgerTransaction> seed) : items = List.of(seed);
  final List<LedgerTransaction> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((t) => t.id == id);
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((t) => t.workspaceId == workspaceId).toList();
  @override
  Future<LedgerTransaction?> getById(String id) async =>
      items.where((t) => t.id == id).firstOrNull;
  @override
  Future<void> save(LedgerTransaction transaction) async {
    items.removeWhere((t) => t.id == transaction.id);
    items.add(transaction);
  }
}

class _MemWs implements IWorkspaceRepository {
  _MemWs(List<Workspace> seed) : items = List.of(seed);
  final List<Workspace> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((w) => w.id == id);
  @override
  Future<List<Workspace>> getAll() async => List.of(items);
  @override
  Future<Workspace?> getById(String id) async =>
      items.where((w) => w.id == id).firstOrNull;
  @override
  Future<void> save(Workspace workspace) async {
    items.removeWhere((w) => w.id == workspace.id);
    items.add(workspace);
  }
}

class _MemExp implements ISharedExpenseRepository {
  _MemExp(List<SharedExpense> seed) : items = List.of(seed);
  final List<SharedExpense> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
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
}

class _MemSet implements ISettlementRepository {
  _MemSet() : items = [];
  final List<Settlement> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((s) => s.id == id);
  @override
  Future<List<Settlement>> getAll() async => List.of(items);
  @override
  Future<void> save(Settlement settlement) async {
    items.removeWhere((s) => s.id == settlement.id);
    items.add(settlement);
  }
}

class _MemRem implements IReminderRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<ScheduledReminder>> getAll() async => [];
  @override
  Future<List<ScheduledReminder>> getPendingReminders() async => [];
  @override
  Future<void> save(ScheduledReminder reminder) async {}
}

class _MemBill implements IRecurringBillRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async => [];
  @override
  Future<RecurringBill?> getById(String id) async => null;
  @override
  Future<void> save(RecurringBill bill) async {}
}

class _MemBudget implements IBudgetRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<CategoryBudget>> getAll(
          {String? workspaceId, int? month, int? year}) async =>
      [];
  @override
  Future<CategoryBudget?> getById(String id) async => null;
  @override
  Future<void> save(CategoryBudget budget) async {}
}

class _E2eEnv {
  _E2eEnv({
    required this.widget,
    required this.apt402,
    required this.personalWs,
    required this.txRepo,
    required this.expRepo,
    required this.setRepo,
    required this.dir,
  });

  final Widget widget;
  final Workspace apt402;
  final Workspace personalWs;
  final _MemTx txRepo;
  final _MemExp expRepo;
  final _MemSet setRepo;
  final Directory dir;

  Future<void> dispose() async {
    await Hive.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  }
}

Future<_E2eEnv> _makeEnv({double textScale = 1.0}) async {
  final dir = await Directory.systemTemp.createTemp('udhar_8e0_e2e_');
  Hive.init(dir.path);
  final cipher =
      await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
          .getCipher();
  final qBox = await Hive.openBox<String>('q_8e0', encryptionCipher: cipher);
  final qrBox = await Hive.openBox<String>('qr_8e0', encryptionCipher: cipher);
  final accBox = await Hive.openBox<String>('acc_8e0', encryptionCipher: cipher);

  final apt402 = Workspace(
    id: '40240240-4024-4402-8402-402402402402',
    name: 'Apartment 402',
    type: WorkspaceType.household,
  );
  final personalWs = Workspace(
    id: '11111111-1111-4111-8111-111111111111',
    name: 'Personal',
    type: WorkspaceType.personal,
  );
  final pYou = Person(id: 'p-umair', name: 'Umair');
  final pAli = Person(id: 'p-ali', name: 'Ali Raza');
  final pSara = Person(id: 'p-sara', name: 'Sara Khan');
  final pBilal = Person(id: 'p-bilal', name: 'Bilal Ahmed');
  final people = [pYou, pAli, pSara, pBilal];
  final ids = ['p-umair', 'p-ali', 'p-sara', 'p-bilal'];

  SharedExpense mkExp(String id, String txId, String desc, int totalRs, Map<String, int> paidRs, int day) {
    final shares = SharedExpenseCalcEngine.calculateEqualSplit(
      total: Money.fromRupees(totalRs),
      personIds: ids,
    );
    return SharedExpense(
      id: id,
      workspaceId: apt402.id,
      transactionId: txId,
      description: desc,
      totalAmount: Money.fromRupees(totalRs),
      splitMethod: SplitMethod.equal,
      date: DateTime(2026, 12, day, 12, 0),
      participants: ids
          .map((pid) => ExpenseParticipant(
                personId: pid,
                assignedShare: shares[pid]!,
                actualContribution: Money.fromRupees(paidRs[pid] ?? 0),
              ))
          .toList(),
    );
  }

  LedgerTransaction mkTx(String id, String desc, String cat, int totalRs, int day) =>
      LedgerTransaction(
        id: id,
        workspaceId: apt402.id,
        type: TransactionType.sharedExpense,
        description: desc,
        category: cat,
        amount: Money.fromRupees(totalRs),
        date: DateTime(2026, 12, day, 12, 0),
      );

  final expenses = [
    mkExp('e-rent', 'tx-rent', 'December apartment rent', 60000, {'p-umair': 30000, 'p-bilal': 30000}, 1),
    mkExp('e-groc', 'tx-groc', 'Monthly groceries', 24000, {'p-sara': 24000}, 5),
    mkExp('e-elec', 'tx-elec', 'Electricity bill', 18000, {'p-ali': 18000}, 10),
    mkExp('e-food', 'tx-food', 'Shared food delivery', 7200, {'p-umair': 7200}, 14),
    mkExp('e-net', 'tx-net', 'Fiber internet', 6000, {'p-umair': 4000, 'p-ali': 2000}, 18),
    mkExp('e-water', 'tx-water', 'Water tanker', 4800, {'p-umair': 3800, 'p-sara': 1000}, 22),
  ];
  final txs = [
    mkTx('tx-rent', 'December apartment rent', 'Rent', 60000, 1),
    mkTx('tx-groc', 'Monthly groceries', 'Groceries', 24000, 5),
    mkTx('tx-elec', 'Electricity bill', 'Electricity', 18000, 10),
    mkTx('tx-food', 'Shared food delivery', 'Food', 7200, 14),
    mkTx('tx-net', 'Fiber internet', 'Internet', 6000, 18),
    mkTx('tx-water', 'Water tanker', 'Water', 4800, 22),
    LedgerTransaction(
      id: 'tx-personal',
      workspaceId: personalWs.id,
      type: TransactionType.debtGiven,
      description: 'Personal loan',
      amount: Money.fromRupees(55000),
      date: DateTime(2026, 12, 12),
      parties: [TransactionParty(personId: pAli.id, role: PartyRole.recipient, amount: Money.fromRupees(55000))],
    ),
  ];

  final txRepo = _MemTx(txs);
  final expRepo = _MemExp(expenses);
  final setRepo = _MemSet();
  final syncQueue = HiveSyncQueue(qBox, quarantineBox: qrBox);
  final auth = AuthSessionService(apiBaseUrl: 'http://localhost:8080');
  final engine = SyncEngine(
    queue: syncQueue,
    transport: HttpSyncTransport(baseUrl: 'http://localhost:8080'),
    isAuthenticated: () => auth.isAuthenticated,
    getActiveUserId: () => auth.currentUser?.id,
    onApplyPulledEntities: (_, __) async {},
  );
  final access = WorkspaceAccessController(
    store: HiveWorkspaceAccessStore(accBox),
  );
  final sec = SessionSecurityManager(
    authService: auth,
    userBoxes: [qBox],
    syncQueue: syncQueue,
    syncEngine: engine,
    markerStore: InMemoryCleanupMarkerStore(),
  );

  final widget = MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthSessionService>.value(value: auth),
      ChangeNotifierProvider<WorkspaceAccessController>.value(value: access),
      Provider<SessionSecurityManager>.value(value: sec),
      Provider<SyncEngine>.value(value: engine),
      Provider<ISyncQueue>.value(value: syncQueue),
      Provider<IPersonRepository>.value(value: _MemPerson(people)),
      Provider<ITransactionRepository>.value(value: txRepo),
      Provider<IWorkspaceRepository>.value(value: _MemWs([personalWs, apt402])),
      Provider<ISharedExpenseRepository>.value(value: expRepo),
      Provider<ISettlementRepository>.value(value: setRepo),
      Provider<IReminderRepository>.value(value: _MemRem()),
      Provider<IRecurringBillRepository>.value(value: _MemBill()),
      Provider<IBudgetRepository>.value(value: _MemBudget()),
      Provider<ILlmGateway>.value(value: MockLlmGateway()),
    ],
    child: MaterialApp(
      theme: AppTheme.darkTheme,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: child ?? const SizedBox.shrink(),
      ),
      home: UdharApp(
        initialWorkspaceName: apt402.name,
        initialSharedMonth: DateTime(2026, 12),
        currentUserPersonId: 'p-umair',
      ),
    ),
  );

  return _E2eEnv(
    widget: widget,
    apt402: apt402,
    personalWs: personalWs,
    txRepo: txRepo,
    expRepo: expRepo,
    setRepo: setRepo,
    dir: dir,
  );
}

void main() {
  testWidgets('E2E Test A: Partial settlement through real UI updates bubbles, summary, and carry-forward', (tester) async {
    final env = await tester.runAsync(_makeEnv);
    addTearDown(() => env!.dispose());
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(env!.widget);
    await tester.pumpAndSettle();

    // Baseline check
    expect(find.text('Rs 120,000'), findsOneWidget);
    expect(find.text('Rs 30,000'), findsOneWidget);
    expect(find.text('Rs 45,000'), findsOneWidget);
    expect(find.text('Rs 15,000'), findsOneWidget);

    // Switch to Roommates & verify real profile initial 'U' for Umair (not 'Y').
    await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
    await tester.pumpAndSettle();
    expect(find.text('U'), findsOneWidget);
    expect(find.text('Y'), findsNothing);

    // Open Settle up -> Ali Raza -> Partial Rs 4,000 -> Confirm Settlement
    await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
    await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ali Raza → You'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SettleDebtKeys.partialChip));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
    await tester.pump();
    await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
    await tester.pumpAndSettle();
    expect(find.byKey(SettleDebtKeys.successView), findsOneWidget);
    await tester.tap(find.byKey(SettleDebtKeys.doneButton));
    await tester.pumpAndSettle();

    expect(env.setRepo.items.length, 1);
    expect(env.setRepo.items.first.workspaceId, env.apt402.id);
    expect(env.setRepo.items.first.amount.paisa, 400000);
    expect(find.text('Rs 11,000'), findsWidgets);
    expect(find.text('Rs 6,000'), findsWidgets);
    expect(find.text('Rs 5,000'), findsWidgets);

    // Monthly expenses remain untouched (settlement is NOT spending).
    await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
    await tester.pumpAndSettle();
    expect(find.text('Rs 120,000'), findsOneWidget);

    // Switch month to Jan 2027 -> Rs 0 monthly expenses, carried-over Rs 11,000 preserved!
    await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next year'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jan'));
    await tester.pumpAndSettle();
    expect(find.text('No expenses this month'), findsOneWidget);
    await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
    await tester.pumpAndSettle();
    expect(find.text('Rs 11,000'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('E2E Test B & C: Add Group dinner Rs 6,000 -> Partial Ali Rs 4,000 -> Full settle all via real UI', (tester) async {
    final env = await tester.runAsync(_makeEnv);
    addTearDown(() => env!.dispose());
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(env!.widget);
    await tester.pumpAndSettle();

    // Test B: Open Add expense -> confirm promotional subtitle removed -> save Group dinner Rs 6,000
    await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.addExpenseButton));
    await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
    await tester.pumpAndSettle();
    expect(
      find.text('Equal, unequal, %, or shares with exact paisa math'),
      findsNothing,
    );
    await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
    await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
    await tester.pump();
    await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
    await tester.pumpAndSettle();

    expect(env.expRepo.items.length, 7);
    expect(env.txRepo.items.length, 8);
    expect(find.text('Rs 126,000'), findsOneWidget);
    expect(find.text('Rs 31,500'), findsOneWidget);
    expect(find.text('Rs 51,000'), findsOneWidget);
    expect(find.text('Rs 19,500'), findsOneWidget);
    // Dismiss confirmation toast cleanly so Roommates / Settle up are unobstructed.
    if (find.byTooltip('Dismiss confirmation').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Dismiss confirmation'));
      await tester.pumpAndSettle();
    }

    // Verify Roommates updated balances
    await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
    await tester.pumpAndSettle();
    expect(find.text('Rs 19,500'), findsWidgets);
    expect(find.text('Rs 11,500'), findsWidgets);
    expect(find.text('Rs 6,500'), findsWidgets);
    expect(find.text('Rs 1,500'), findsWidgets);

    // Test C step 1: Partial repayment Rs 4,000 from Ali Raza
    await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
    await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ali Raza → You'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(SettleDebtKeys.partialChip));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
    await tester.pump();
    await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
    await tester.pumpAndSettle();
    expect(find.byKey(SettleDebtKeys.successView), findsOneWidget);
    await tester.tap(find.byKey(SettleDebtKeys.doneButton));
    await tester.pumpAndSettle();

    expect(find.text('Rs 15,500'), findsWidgets);
    expect(find.text('Rs 7,500'), findsWidgets);
    expect(find.text('Rs 6,500'), findsWidgets);
    expect(find.text('Rs 1,500'), findsWidgets);

    // Test C step 2: Full settle all remaining balances via UI
    for (final label in ['Ali Raza → You', 'Sara Khan → You', 'Bilal Ahmed → You']) {
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      if (find.text(label).evaluate().isNotEmpty) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();
      if (find.byKey(SettleDebtKeys.doneButton).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(SettleDebtKeys.doneButton));
        await tester.pumpAndSettle();
      }
    }

    expect(find.text('All settled'), findsOneWidget);
    expect(find.text('Rs 0'), findsOneWidget);

    // Monthly expenses remain intact at Rs 126,000!
    await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
    await tester.pumpAndSettle();
    expect(find.text('Rs 126,000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2.0x text scale auto-switches to list view & stacks metrics cleanly', (tester) async {
    final env = await tester.runAsync(() => _makeEnv(textScale: 2.0));
    addTearDown(() => env!.dispose());
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(env!.widget);
    await tester.pumpAndSettle();
    expect(find.text('Bubbles'), findsOneWidget);
    expect(find.text('Your share'), findsOneWidget);
    expect(find.text('You paid'), findsOneWidget);
    expect(find.text("You'll receive"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Encrypted Hive persistence keeps shared expense & workspace-scoped settlement', () async {
    final dir = await Directory.systemTemp.createTemp('udhar_8e0_persist_');
    try {
      Hive.init(dir.path);
      final cipher =
          await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
              .getCipher();
      final eBox1 = await Hive.openBox<String>('exp_8e0', encryptionCipher: cipher);
      final sBox1 = await Hive.openBox<String>('set_8e0', encryptionCipher: cipher);
      await HiveSharedExpenseRepository(eBox1).save(
        SharedExpense(
          id: 'e-persist',
          workspaceId: '40240240-4024-4402-8402-402402402402',
          description: 'Group dinner',
          totalAmount: Money.fromRupees(6000),
          splitMethod: SplitMethod.equal,
          participants: [
            ExpenseParticipant(
              personId: 'p-umair',
              assignedShare: Money.fromRupees(3000),
              actualContribution: Money.fromRupees(6000),
            ),
            ExpenseParticipant(
              personId: 'p-ali',
              assignedShare: Money.fromRupees(3000),
              actualContribution: Money.fromRupees(0),
            ),
          ],
        ),
      );
      await HiveSettlementRepository(sBox1).save(
        Settlement(
          id: 's-persist',
          workspaceId: '40240240-4024-4402-8402-402402402402',
          fromPersonId: 'p-ali',
          toPersonId: 'p-umair',
          amount: Money.fromRupees(4000),
        ),
      );
      await eBox1.close();
      await sBox1.close();

      final eBox2 = await Hive.openBox<String>('exp_8e0', encryptionCipher: cipher);
      final sBox2 = await Hive.openBox<String>('set_8e0', encryptionCipher: cipher);
      final loadedExp = await HiveSharedExpenseRepository(eBox2).getAll();
      final loadedSet = await HiveSettlementRepository(sBox2).getAll();
      expect(loadedExp.single.totalAmount.paisa, 600000);
      expect(loadedSet.single.workspaceId, '40240240-4024-4402-8402-402402402402');
      expect(loadedSet.single.amount.paisa, 400000);
      await eBox2.close();
      await sBox2.close();
    } finally {
      if (dir.existsSync()) await dir.delete(recursive: true);
    }
  });
}
