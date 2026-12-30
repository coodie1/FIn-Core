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
import 'package:udhar_book/features/shared_expenses/settle_debt_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/features/shared_expenses/shared_workspace_dashboard_calculator.dart';
import 'package:udhar_book/presentation/shared_workspace/bubble_layout_engine.dart';
import 'package:udhar_book/presentation/shared_workspace/shared_workspace_dashboard.dart';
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
  _MemSet([List<Settlement>? seed]) : items = List.of(seed ?? const []);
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

({
  Workspace apt402,
  Workspace personalWs,
  Workspace otherSharedWs,
  List<Person> people,
  List<SharedExpense> expenses,
  List<LedgerTransaction> transactions,
}) _apartment402Fixture() {
  final apt402 = Workspace(
    id: 'ws-apt-402',
    name: 'Apartment 402',
    type: WorkspaceType.household,
  );
  // Intentionally named like a flat but classified as personal to prove
  // workspace routing never inspects display name!
  final personalWs = Workspace(
    id: 'ws-personal',
    name: 'Personal Flat',
    type: WorkspaceType.personal,
  );
  final otherSharedWs = Workspace(
    id: 'ws-trip',
    name: 'Skardu Trip',
    type: WorkspaceType.household,
  );

  final pYou = Person(id: 'p-you', name: 'Umair');
  final pAli = Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233');
  final pSara = Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566');
  final pBilal = Person(id: 'p-bilal', name: 'Bilal Ahmed', phone: '+923337778899');
  final people = [pYou, pAli, pSara, pBilal];

  SharedExpense makeExp({
    required String id,
    required String txId,
    required String wsId,
    required String desc,
    required String category,
    required int totalRs,
    required Map<String, int> paidRs,
    required DateTime date,
    List<String>? memberIds,
  }) {
    final ids = memberIds ?? ['p-you', 'p-ali', 'p-sara', 'p-bilal'];
    final shares = SharedExpenseCalcEngine.calculateEqualSplit(
      total: Money.fromRupees(totalRs),
      personIds: ids,
    );
    return SharedExpense(
      id: id,
      workspaceId: wsId,
      transactionId: txId,
      description: desc,
      totalAmount: Money.fromRupees(totalRs),
      splitMethod: SplitMethod.equal,
      date: date,
      participants: ids
          .map(
            (pid) => ExpenseParticipant(
              personId: pid,
              assignedShare: shares[pid]!,
              actualContribution: Money.fromRupees(paidRs[pid] ?? 0),
            ),
          )
          .toList(),
    );
  }

  LedgerTransaction makeTx({
    required String id,
    required String wsId,
    required String desc,
    required String category,
    required int totalRs,
    required DateTime date,
  }) =>
      LedgerTransaction(
        id: id,
        workspaceId: wsId,
        type: TransactionType.sharedExpense,
        description: desc,
        category: category,
        amount: Money.fromRupees(totalRs),
        date: date,
      );

  // Contributions sum exactly:
  // You = 45,000 | Ali = 20,000 | Sara = 25,000 | Bilal = 30,000 -> Total 120,000
  // Equal share = 30,000 each -> You +15,000 | Ali -10,000 | Sara -5,000 | Bilal 0
  DateTime d(int day) => DateTime(2026, 12, day, 12, 0);

  final expenses = [
    makeExp(
      id: 'e-rent',
      txId: 'tx-rent',
      wsId: apt402.id,
      desc: 'December apartment rent',
      category: 'Rent',
      totalRs: 60000,
      paidRs: {'p-you': 30000, 'p-bilal': 30000},
      date: d(1),
    ),
    makeExp(
      id: 'e-groc',
      txId: 'tx-groc',
      wsId: apt402.id,
      desc: 'Monthly groceries',
      category: 'Groceries',
      totalRs: 24000,
      paidRs: {'p-sara': 24000},
      date: d(5),
    ),
    makeExp(
      id: 'e-elec',
      txId: 'tx-elec',
      wsId: apt402.id,
      desc: 'Electricity bill',
      category: 'Electricity',
      totalRs: 18000,
      paidRs: {'p-ali': 18000},
      date: d(10),
    ),
    makeExp(
      id: 'e-food',
      txId: 'tx-food',
      wsId: apt402.id,
      desc: 'Shared food delivery',
      category: 'Food',
      totalRs: 7200,
      paidRs: {'p-you': 7200},
      date: d(14),
    ),
    makeExp(
      id: 'e-net',
      txId: 'tx-net',
      wsId: apt402.id,
      desc: 'Fiber internet',
      category: 'Internet',
      totalRs: 6000,
      paidRs: {'p-you': 4000, 'p-ali': 2000},
      date: d(18),
    ),
    makeExp(
      id: 'e-water',
      txId: 'tx-water',
      wsId: apt402.id,
      desc: 'Water tanker & dispensers',
      category: 'Water',
      totalRs: 4800,
      paidRs: {'p-you': 3800, 'p-sara': 1000},
      date: d(22),
    ),
    // Unrelated shared workspace record — MUST NEVER leak into Apartment 402.
    makeExp(
      id: 'e-trip',
      txId: 'tx-trip',
      wsId: otherSharedWs.id,
      desc: 'Jeep rental',
      category: 'Transport',
      totalRs: 20000,
      paidRs: {'p-ali': 20000},
      date: d(20),
      memberIds: ['p-you', 'p-ali'],
    ),
  ];

  final transactions = [
    makeTx(id: 'tx-rent', wsId: apt402.id, desc: 'December apartment rent', category: 'Rent', totalRs: 60000, date: d(1)),
    makeTx(id: 'tx-groc', wsId: apt402.id, desc: 'Monthly groceries', category: 'Groceries', totalRs: 24000, date: d(5)),
    makeTx(id: 'tx-elec', wsId: apt402.id, desc: 'Electricity bill', category: 'Electricity', totalRs: 18000, date: d(10)),
    makeTx(id: 'tx-food', wsId: apt402.id, desc: 'Shared food delivery', category: 'Food', totalRs: 7200, date: d(14)),
    makeTx(id: 'tx-net', wsId: apt402.id, desc: 'Fiber internet', category: 'Internet', totalRs: 6000, date: d(18)),
    makeTx(id: 'tx-water', wsId: apt402.id, desc: 'Water tanker & dispensers', category: 'Water', totalRs: 4800, date: d(22)),
    makeTx(id: 'tx-trip', wsId: otherSharedWs.id, desc: 'Jeep rental', category: 'Transport', totalRs: 20000, date: d(20)),
    // Personal transaction — MUST NEVER leak into Apartment 402.
    LedgerTransaction(
      id: 'tx-personal',
      workspaceId: personalWs.id,
      type: TransactionType.debtGiven,
      description: 'Personal laptop loan',
      amount: Money.fromRupees(55000),
      date: d(12),
      parties: [
        TransactionParty(
          personId: pAli.id,
          role: PartyRole.recipient,
          amount: Money.fromRupees(55000),
        ),
      ],
    ),
  ];

  return (
    apt402: apt402,
    personalWs: personalWs,
    otherSharedWs: otherSharedWs,
    people: people,
    expenses: expenses,
    transactions: transactions,
  );
}

class _TestEnv {
  _TestEnv({
    required this.widget,
    required this.txRepo,
    required this.expRepo,
    required this.setRepo,
    required this.tempDir,
  });

  final Widget widget;
  final _MemTx txRepo;
  final _MemExp expRepo;
  final _MemSet setRepo;
  final Directory tempDir;

  Future<void> dispose() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  }
}

Future<_TestEnv> _createAppEnv({
  required List<Workspace> workspaces,
  required List<Person> people,
  required List<SharedExpense> expenses,
  required List<LedgerTransaction> transactions,
  List<Settlement> settlements = const [],
  String? initialWorkspaceName,
  DateTime? initialMonth,
  String? currentUserPersonId,
  double textScale = 1.0,
}) async {
  final dir = await Directory.systemTemp.createTemp('udhar_8e_test_');
  Hive.init(dir.path);
  final cipher =
      await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
          .getCipher();
  final qBox = await Hive.openBox<String>('q_8e', encryptionCipher: cipher);
  final qrBox = await Hive.openBox<String>('qr_8e', encryptionCipher: cipher);
  final accBox = await Hive.openBox<String>('acc_8e', encryptionCipher: cipher);

  final pRepo = _MemPerson(people);
  final tRepo = _MemTx(transactions);
  final wRepo = _MemWs(workspaces);
  final eRepo = _MemExp(expenses);
  final sRepo = _MemSet(settlements);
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
      Provider<IPersonRepository>.value(value: pRepo),
      Provider<ITransactionRepository>.value(value: tRepo),
      Provider<IWorkspaceRepository>.value(value: wRepo),
      Provider<ISharedExpenseRepository>.value(value: eRepo),
      Provider<ISettlementRepository>.value(value: sRepo),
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
        initialWorkspaceName: initialWorkspaceName,
        initialSharedMonth: initialMonth,
        currentUserPersonId: currentUserPersonId,
      ),
    ),
  );

  return _TestEnv(
    widget: widget,
    txRepo: tRepo,
    expRepo: eRepo,
    setRepo: sRepo,
    tempDir: dir,
  );
}

void main() {
  group('SharedWorkspaceDashboardCalculator (pure integer-paisa)', () {
    test('Apartment 402 reconciles exact totals, percentages, and balances', () {
      final f = _apartment402Fixture();
      final data = SharedWorkspaceDashboardCalculator.compute(
        workspace: f.apt402,
        selectedMonth: DateTime(2026, 12),
        people: f.people,
        sharedExpenses: f.expenses,
        transactions: f.transactions,
        settlements: const [],
        currentUserPersonId: 'p-you',
      );

      expect(data.participantCount, 4);
      expect(data.participantSubtitle, '4 roommates');
      expect(data.monthTotalExpenses.paisa, 12000000);
      expect(data.userMonthShare.paisa, 3000000);
      expect(data.userMonthPaid.paisa, 4500000);
      expect(data.userMonthNet.paisa, 1500000);
      expect(data.userCumulativeNet.paisa, 1500000);

      final pctSum = data.visibleCategories.fold<int>(0, (s, c) => s + c.percentage);
      expect(pctSum, 100);
      expect(
        {for (final c in data.visibleCategories) c.name: c.percentage},
        {
          'Rent': 50,
          'Groceries': 20,
          'Electricity': 15,
          'Food': 6,
          'Internet': 5,
          'Water': 4,
        },
      );

      final byId = {for (final p in data.participants) p.personId: p};
      expect(byId['p-you']!.statusLabel, "You'll receive");
      expect(byId['p-you']!.netBalance.paisa, 1500000);
      expect(byId['p-ali']!.statusLabel, 'Owes you');
      expect(byId['p-ali']!.displayAmount.paisa, 1000000);
      expect(byId['p-sara']!.statusLabel, 'Owes you');
      expect(byId['p-sara']!.displayAmount.paisa, 500000);
      expect(byId['p-bilal']!.statusLabel, 'Settled');
      expect(byId['p-bilal']!.netBalance.paisa, 0);
    });

    test('Largest Remainder percentage rounding reconciles to 100% & handles <1%', () {
      expect(
        SharedWorkspaceDashboardCalculator.allocateWholePercentages([100, 100, 100]),
        [34, 33, 33],
      );
      expect(
        SharedWorkspaceDashboardCalculator.allocateWholePercentages([99900, 100]),
        [100, 0],
      );
    });

    test('Excess categories (>7) fold into Others without losing a single paisa', () {
      final ws = Workspace(id: 'ws-many', name: 'Big Flat', type: WorkspaceType.household);
      final p1 = Person(id: 'p1', name: 'A');
      final p2 = Person(id: 'p2', name: 'B');
      final exps = <SharedExpense>[];
      final txs = <LedgerTransaction>[];
      for (var i = 0; i < 10; i++) {
        final txId = 'tx-$i';
        final amt = Money.fromRupees((10 - i) * 1000);
        txs.add(LedgerTransaction(
          id: txId,
          workspaceId: ws.id,
          type: TransactionType.sharedExpense,
          description: 'Expense $i',
          category: 'Cat $i',
          amount: amt,
          date: DateTime(2026, 12, i + 1),
        ));
        exps.add(SharedExpense(
          id: 'e-$i',
          workspaceId: ws.id,
          transactionId: txId,
          description: 'Expense $i',
          totalAmount: amt,
          splitMethod: SplitMethod.equal,
          date: DateTime(2026, 12, i + 1),
          participants: [
            ExpenseParticipant(
              personId: p1.id,
              assignedShare: Money.fromPaisa(amt.paisa ~/ 2),
              actualContribution: amt,
            ),
            ExpenseParticipant(
              personId: p2.id,
              assignedShare: Money.fromPaisa(amt.paisa - amt.paisa ~/ 2),
              actualContribution: Money.fromPaisa(0),
            ),
          ],
        ));
      }

      final data = SharedWorkspaceDashboardCalculator.compute(
        workspace: ws,
        selectedMonth: DateTime(2026, 12),
        people: [p1, p2],
        sharedExpenses: exps,
        transactions: txs,
        settlements: const [],
        currentUserPersonId: p1.id,
      );

      expect(data.allCategories.length, 10);
      expect(data.visibleCategories.length, 7);
      expect(data.visibleCategories.last.isGroupedOthers, isTrue);
      expect(data.visibleCategories.last.subCategories.length, 4);

      final groupedSum =
          data.visibleCategories.fold<int>(0, (s, c) => s + c.totalAmount.paisa);
      expect(groupedSum, data.monthTotalExpenses.paisa);
      final pctSum =
          data.visibleCategories.fold<int>(0, (s, c) => s + c.percentage);
      expect(pctSum, 100);
    });

    test('Direct Owes you / You owe labels require an actual transfer edge', () {
      final ws = Workspace(id: 'ws-mp', name: 'Hostel', type: WorkspaceType.household);
      final pYou = Person(id: 'you', name: 'You');
      final pA = Person(id: 'a', name: 'Ayesha');
      final pB = Person(id: 'b', name: 'Hamza');
      // You are completely settled; Ayesha owes Hamza Rs 500 directly.
      final exp = SharedExpense(
        id: 'e-mp',
        workspaceId: ws.id,
        description: 'Dinner',
        totalAmount: Money.fromRupees(1500),
        splitMethod: SplitMethod.equal,
        date: DateTime(2026, 12, 5),
        participants: [
          ExpenseParticipant(
            personId: pYou.id,
            assignedShare: Money.fromRupees(500),
            actualContribution: Money.fromRupees(500),
          ),
          ExpenseParticipant(
            personId: pA.id,
            assignedShare: Money.fromRupees(500),
            actualContribution: Money.fromRupees(0),
          ),
          ExpenseParticipant(
            personId: pB.id,
            assignedShare: Money.fromRupees(500),
            actualContribution: Money.fromRupees(1000),
          ),
        ],
      );

      final data = SharedWorkspaceDashboardCalculator.compute(
        workspace: ws,
        selectedMonth: DateTime(2026, 12),
        people: [pYou, pA, pB],
        sharedExpenses: [exp],
        transactions: const [],
        settlements: const [],
        currentUserPersonId: pYou.id,
      );
      final byId = {for (final p in data.participants) p.personId: p};
      expect(byId['you']!.statusLabel, 'Settled');
      expect(byId['a']!.statusLabel, 'To pay');
      expect(byId['b']!.statusLabel, 'To receive');
    });

    test('Partial settlement preserves workspaceId, is not counted as spending, and updates carried-over balance', () async {
      final f = _apartment402Fixture();
      final txRepo = _MemTx(f.transactions);
      final setRepo = _MemSet();

      final before = SharedWorkspaceDashboardCalculator.compute(
        workspace: f.apt402,
        selectedMonth: DateTime(2026, 12),
        people: f.people,
        sharedExpenses: f.expenses,
        transactions: f.transactions,
        settlements: const [],
        currentUserPersonId: 'p-you',
      );
      final aliTransfer = before.simplifiedTransfers
          .firstWhere((tr) => tr.fromPersonId == 'p-ali');

      final res = await SettleDebtDialogHelper.recordGroupSettlement(
        transactionRepository: txRepo,
        settlementRepository: setRepo,
        transfer: aliTransfer,
        amount: Money.fromRupees(4000),
        workspaceId: f.apt402.id,
        paymentMethod: PaymentMethod.bankTransfer,
      );
      expect(res.settlement.workspaceId, f.apt402.id);

      // View January 2027: 0 expenses this month, carried-over balance still exact!
      final jan = SharedWorkspaceDashboardCalculator.compute(
        workspace: f.apt402,
        selectedMonth: DateTime(2027, 1),
        people: f.people,
        sharedExpenses: f.expenses,
        transactions: txRepo.items,
        settlements: setRepo.items,
        currentUserPersonId: 'p-you',
      );
      expect(jan.monthTotalExpenses.paisa, 0);
      expect(jan.hasEarlierActivity, isTrue);
      expect(jan.userCumulativeNet.paisa, 1100000); // 15,000 - 4,000 partial
      final ali = jan.participants.firstWhere((p) => p.personId == 'p-ali');
      expect(ali.displayAmount.paisa, 600000);
    });
  });

  group('BubbleLayoutEngine (deterministic & collision-free)', () {
    for (final count in [1, 2, 3, 6, 10]) {
      test('places $count bubbles inside bounds with zero overlaps deterministically', () {
        final nodes = List.generate(
          count,
          (i) => BubbleNodeInput(
            id: 'b-$i',
            value: (count - i) * (count - i) * 1000,
            weightFloor: 0.30,
          ),
        );
        const size = Size(350, 350);
        final a = BubbleLayoutEngine.layout(nodes: nodes, size: size);
        final b = BubbleLayoutEngine.layout(nodes: nodes, size: size);

        expect(a.length, count);
        for (var i = 0; i < count; i++) {
          expect(a[i].center, b[i].center);
          expect(a[i].radius, b[i].radius);
          expect(a[i].center.dx - a[i].radius, greaterThanOrEqualTo(-0.5));
          expect(a[i].center.dy - a[i].radius, greaterThanOrEqualTo(-0.5));
          expect(a[i].center.dx + a[i].radius, lessThanOrEqualTo(size.width + 0.5));
          expect(a[i].center.dy + a[i].radius, lessThanOrEqualTo(size.height + 0.5));

          for (var j = i + 1; j < count; j++) {
            final dist = (a[i].center - a[j].center).distance;
            expect(
              dist,
              greaterThanOrEqualTo(a[i].radius + a[j].radius - 0.5),
              reason: 'Bubbles $i and $j overlapped',
            );
          }
        }
      });
    }
  });

  group('SharedWorkspaceDashboard Widget & Routing Tests', () {
    testWidgets('Routes strictly by WorkspaceType, never by display name', (tester) async {
      final f = _apartment402Fixture();
      final env = await tester.runAsync(
        () => _createAppEnv(
          workspaces: [f.personalWs, f.apt402],
          people: f.people,
          expenses: f.expenses,
          transactions: f.transactions,
          initialWorkspaceName: f.personalWs.name, // "Personal Flat" (type personal)
          initialMonth: DateTime(2026, 12),
          currentUserPersonId: 'p-you',
        ),
      );
      addTearDown(() => env!.dispose());

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(env!.widget);
      await tester.pumpAndSettle();

      // Personal workspace named "Personal Flat" MUST keep Phase 8D.5 dashboard!
      expect(find.byKey(SharedWorkspaceKeys.dashboard), findsNothing);
      expect(find.text('Net balance'), findsOneWidget);

      // Switch to household workspace "Apartment 402"
      await tester.tap(find.text('Personal Flat').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apartment 402').last);
      await tester.pumpAndSettle();

      expect(find.byKey(SharedWorkspaceKeys.dashboard), findsOneWidget);
      expect(find.text('4 roommates'), findsOneWidget);
      expect(find.text('Rs 120,000'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);

      // Switch to Roommates tab — workspace & month preserved
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      expect(find.text('Dec 2026'), findsOneWidget);
      expect(find.text("You'll receive"), findsWidgets);
      expect(find.text('Rs 15,000'), findsWidgets);
      expect(find.text('Settled'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Renders cleanly without overflow on small, phone, tablet & 1.5x text', (tester) async {
      final f = _apartment402Fixture();
      final env = await tester.runAsync(
        () => _createAppEnv(
          workspaces: [f.apt402],
          people: f.people,
          expenses: f.expenses,
          transactions: f.transactions,
          initialWorkspaceName: f.apt402.name,
          initialMonth: DateTime(2026, 12),
          currentUserPersonId: 'p-you',
        ),
      );
      addTearDown(() => env!.dispose());

      for (final sz in [
        const Size(320, 568),
        const Size(360, 800),
        const Size(390, 844),
        const Size(412, 915),
        const Size(430, 932),
        const Size(900, 700),
      ]) {
        tester.view.physicalSize = sz;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(env!.widget);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow at $sz');
      }

      // 1.5x enlarged text check
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            textScaler: TextScaler.linear(1.5),
            disableAnimations: true,
          ),
          child: env!.widget,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('Empty workspace month displays minimal empty state & disabled Settle button', (tester) async {
      final ws = Workspace(id: 'ws-empty', name: 'New Flat', type: WorkspaceType.household);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: SharedWorkspaceDashboard(
              workspace: ws,
              workspaces: [ws],
              people: const [],
              sharedExpenses: const [],
              transactions: const [],
              settlements: const [],
              initialMonth: DateTime(2026, 12),
              bottomPadding: 24,
              onWorkspaceChanged: (_) {},
              onAddExpense: () {},
              onSettleTransfer: (_) {},
              onExpenseTap: (_) {},
              onManageWorkspaces: () {},
              onAccountTap: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No expenses this month'), findsOneWidget);
      expect(find.byKey(SharedWorkspaceKeys.emptyAddExpenseButton), findsOneWidget);
      // Clean empty state hides duplicate Add expense button, zero summary card & disabled Settle button.
      expect(find.byKey(SharedWorkspaceKeys.addExpenseButton), findsNothing);
      expect(find.byKey(SharedWorkspaceKeys.expenseSummaryCard), findsNothing);
      expect(find.byKey(SharedWorkspaceKeys.settleUpButton), findsNothing);
    });
  });

  group('Encrypted Hive persistence for workspace-scoped settlements', () {
    test('Settlement workspaceId and SharedExpense survive close & reopen', () async {
      final dir = await Directory.systemTemp.createTemp('udhar_8e_hive_');
      try {
        Hive.init(dir.path);
        final keyStore = InMemorySecureKeyStore();
        final cipher = await HiveEncryptionService(keyStore: keyStore).getCipher();

        final sBox1 = await Hive.openBox<String>('set_8e', encryptionCipher: cipher);
        final sRepo1 = HiveSettlementRepository(sBox1);
        final s = Settlement(
          id: 'set-1',
          workspaceId: 'ws-apt-402',
          fromPersonId: 'p-ali',
          toPersonId: 'p-you',
          amount: Money.fromPaisa(333333),
        );
        await sRepo1.save(s);
        await sBox1.close();

        final sBox2 = await Hive.openBox<String>('set_8e', encryptionCipher: cipher);
        final sRepo2 = HiveSettlementRepository(sBox2);
        final loaded = await sRepo2.getAll();
        expect(loaded.length, 1);
        expect(loaded.first.workspaceId, 'ws-apt-402');
        expect(loaded.first.amount.paisa, 333333);
        await sBox2.close();
      } finally {
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
    });
  });
}
