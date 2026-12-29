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
import 'package:udhar_book/data/services/contact_ledger_calculator.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/features/nlp/rule_based_parser.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/presentation/home/home_dashboard_widgets.dart';
import 'package:udhar_book/presentation/home/ledger_screen.dart';
import 'package:udhar_book/presentation/home/people_screen.dart';
import 'package:udhar_book/presentation/home/record_money_sheet.dart';
import 'package:udhar_book/presentation/udhar_app.dart';
import 'package:udhar_book/theme/app_theme.dart';
import 'dart:io';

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
  final List<SharedExpense> items = [];
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async =>
      List.of(items);
  @override
  Future<void> save(SharedExpense expense) async {
    items.removeWhere((e) => e.id == expense.id);
    items.add(expense);
  }
}

class _MemSet implements ISettlementRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<Settlement>> getAll() async => [];
  @override
  Future<void> save(Settlement settlement) async {}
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

class _QaEnv {
  _QaEnv({
    required this.tempDir,
    required this.peopleRepo,
    required this.txRepo,
    required this.wsRepo,
    required this.expRepo,
    required this.syncEngine,
    required this.syncQueue,
    required this.authService,
    required this.accessCtrl,
    required this.secMgr,
  });

  final Directory tempDir;
  final _MemPerson peopleRepo;
  final _MemTx txRepo;
  final _MemWs wsRepo;
  final _MemExp expRepo;
  final SyncEngine syncEngine;
  final HiveSyncQueue syncQueue;
  final AuthSessionService authService;
  final WorkspaceAccessController accessCtrl;
  final SessionSecurityManager secMgr;

  static Future<_QaEnv> create({bool seedPhase8d4 = true}) async {
    final tempDir = await Directory.systemTemp.createTemp('udhar_8d5_qa_');
    Hive.init(tempDir.path);
    final cipher =
        await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
            .getCipher();
    final queueBox =
        await Hive.openBox<String>('q_8d5', encryptionCipher: cipher);
    final quarBox =
        await Hive.openBox<String>('qr_8d5', encryptionCipher: cipher);
    final accessBox =
        await Hive.openBox<String>('ac_8d5', encryptionCipher: cipher);

    final ali = Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233');
    final sara = Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566');
    final ahmed =
        Person(id: 'p-ahmed', name: 'Ahmed Malik', phone: '+923215556677');
    final bilal =
        Person(id: 'p-bilal', name: 'Bilal Ahmed', phone: '+923337778899');

    final personalWs = Workspace(id: 'ws-personal', name: 'Personal');
    final householdWs = Workspace(
      id: 'ws-household',
      name: 'Household',
      type: WorkspaceType.household,
    );
    final rentalWs = Workspace(
      id: 'ws-rental',
      name: 'Rental',
      type: WorkspaceType.rental,
    );

    final txs = seedPhase8d4
        ? <LedgerTransaction>[
            LedgerTransaction(
              id: 't1',
              workspaceId: 'ws-personal',
              type: TransactionType.debtGiven,
              description: 'Dinner at Kolachi',
              amount: Money.fromRupees(4500),
              category: 'Dining',
              date: DateTime.now().subtract(const Duration(hours: 2)),
              parties: [
                TransactionParty(
                  personId: 'p-ali',
                  role: PartyRole.recipient,
                  amount: Money.fromRupees(4500),
                ),
              ],
            ),
            LedgerTransaction(
              id: 't2',
              workspaceId: 'ws-rental',
              type: TransactionType.repaymentReceived,
              description: 'October rent payment',
              amount: Money.fromRupees(35000),
              category: 'Rent',
              date: DateTime.now().subtract(const Duration(days: 1)),
              parties: [
                TransactionParty(
                  personId: 'p-ahmed',
                  role: PartyRole.payer,
                  amount: Money.fromRupees(35000),
                ),
              ],
            ),
            LedgerTransaction(
              id: 't3',
              workspaceId: 'ws-household',
              type: TransactionType.sharedExpense,
              description: 'Groceries & utilities',
              amount: Money.fromRupees(8200),
              category: 'Utilities',
              date: DateTime.now().subtract(const Duration(days: 2)),
              parties: [
                TransactionParty(
                  personId: 'p-sara',
                  role: PartyRole.participant,
                  amount: Money.fromRupees(4100),
                ),
              ],
            ),
            LedgerTransaction(
              id: 't4',
              workspaceId: 'ws-personal',
              type: TransactionType.debtGiven,
              description: 'Laptop charger loan',
              amount: Money.fromRupees(35000),
              category: 'Personal',
              date: DateTime.now().subtract(const Duration(days: 4)),
              parties: [
                TransactionParty(
                  personId: 'p-ali',
                  role: PartyRole.recipient,
                  amount: Money.fromRupees(35000),
                ),
              ],
            ),
            LedgerTransaction(
              id: 't5',
              workspaceId: 'ws-personal',
              type: TransactionType.debtReceived,
              description: 'Camera lens deposit',
              amount: Money.fromRupees(15000),
              category: 'Equipment',
              date: DateTime.now().subtract(const Duration(days: 6)),
              parties: [
                TransactionParty(
                  personId: 'p-bilal',
                  role: PartyRole.payer,
                  amount: Money.fromRupees(15000),
                ),
              ],
            ),
          ]
        : <LedgerTransaction>[];

    final peopleRepo = _MemPerson([ali, sara, ahmed, bilal]);
    final txRepo = _MemTx(txs);
    final wsRepo = _MemWs([personalWs, householdWs, rentalWs]);
    final expRepo = _MemExp();
    final syncQueue = HiveSyncQueue(queueBox, quarantineBox: quarBox);
    final authService = AuthSessionService(apiBaseUrl: 'http://localhost:8080');
    final syncEngine = SyncEngine(
      queue: syncQueue,
      transport: HttpSyncTransport(baseUrl: 'http://localhost:8080'),
      isAuthenticated: () => authService.isAuthenticated,
      getActiveUserId: () => authService.currentUser?.id,
      onApplyPulledEntities: (_, __) async {},
    );
    final accessCtrl = WorkspaceAccessController(
      store: HiveWorkspaceAccessStore(accessBox),
    );
    final secMgr = SessionSecurityManager(
      authService: authService,
      userBoxes: [queueBox],
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      markerStore: InMemoryCleanupMarkerStore(),
    );

    return _QaEnv(
      tempDir: tempDir,
      peopleRepo: peopleRepo,
      txRepo: txRepo,
      wsRepo: wsRepo,
      expRepo: expRepo,
      syncEngine: syncEngine,
      syncQueue: syncQueue,
      authService: authService,
      accessCtrl: accessCtrl,
      secMgr: secMgr,
    );
  }

  Widget wrap(Widget child) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthSessionService>.value(value: authService),
        ChangeNotifierProvider<WorkspaceAccessController>.value(
            value: accessCtrl),
        Provider<SessionSecurityManager>.value(value: secMgr),
        Provider<SyncEngine>.value(value: syncEngine),
        Provider<ISyncQueue>.value(value: syncQueue),
        Provider<IPersonRepository>.value(value: peopleRepo),
        Provider<ITransactionRepository>.value(value: txRepo),
        Provider<IWorkspaceRepository>.value(value: wsRepo),
        Provider<ISharedExpenseRepository>.value(value: expRepo),
        Provider<ISettlementRepository>.value(value: _MemSet()),
        Provider<IReminderRepository>.value(value: _MemRem()),
        Provider<IRecurringBillRepository>.value(value: _MemBill()),
        Provider<IBudgetRepository>.value(value: _MemBudget()),
        Provider<ILlmGateway>.value(value: MockLlmGateway()),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        home: child,
      ),
    );
  }

  Future<void> dispose() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  }
}

void main() {
  testWidgets(
      'Modal input isolation: Record Money opened from Home, People, Ledger, More never leaks into background fields',
      (tester) async {
    final env = await tester.runAsync(() => _QaEnv.create());
    addTearDown(() => env!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(env!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    // Open central Add modal from EVERY primary destination.
    for (final tab in ['Home', 'People', 'Ledger', 'More']) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();

      // Seed tab-local search query right before opening modal so we verify
      // the live background TextField is never mutated by the modal overlay.
      if (tab == 'Ledger') {
        await tester.enterText(
          find.byKey(LedgerScreen.searchFieldKey),
          'Kolachi',
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(LedgerScreen.searchFieldKey))
              .controller!
              .text,
          'Kolachi',
        );
      }
      if (tab == 'People') {
        await tester.enterText(find.byKey(PeopleScreen.searchFieldKey), 'Sara');
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(PeopleScreen.searchFieldKey))
              .controller!
              .text,
          'Sara',
        );
      }

      await tester.tap(find.bySemanticsLabel('Record money'));
      await tester.pumpAndSettle();

      // Manual entry amount & desc
      await tester.enterText(
        find.byKey(RecordMoneySheetKeys.manualAmountField),
        '2500',
      );
      await tester.pump();

      // Switch to Quick entry and type NLP sentence
      await tester.tap(find.text('Quick entry'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(RecordMoneySheetKeys.quickInputField),
        'Gave Ali Rs 5000 for dinner',
      );
      await tester.pump();

      // Quick entry helperText hides once user enters meaningful text.
      expect(
        find.textContaining('e.g. Dinner 6000'),
        findsNothing,
        reason: 'Helper text should hide once Quick entry has text ($tab)',
      );

      // Verify background Ledger search field is COMPLETELY unchanged.
      if (tab == 'Ledger') {
        expect(
          tester
              .widget<TextField>(find.byKey(LedgerScreen.searchFieldKey))
              .controller!
              .text,
          'Kolachi',
        );
      }
      if (tab == 'People') {
        expect(
          tester
              .widget<TextField>(find.byKey(PeopleScreen.searchFieldKey))
              .controller!
              .text,
          'Sara',
        );
      }

      // Verify Quick entry received the exact text.
      expect(
        tester
            .widget<TextField>(find.byKey(RecordMoneySheetKeys.quickInputField))
            .controller!
            .text,
        'Gave Ali Rs 5000 for dinner',
      );

      // Dismiss modal cleanly.
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Re-assert background Ledger/People search preserved after dismissal.
      if (tab == 'Ledger') {
        expect(
          tester
              .widget<TextField>(find.byKey(LedgerScreen.searchFieldKey))
              .controller!
              .text,
          'Kolachi',
        );
      }
      if (tab == 'People') {
        expect(
          tester
              .widget<TextField>(find.byKey(PeopleScreen.searchFieldKey))
              .controller!
              .text,
          'Sara',
        );
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Single-transaction Quick entry: explicit contact selection, double-tap guard, balance & ledger update',
      (tester) async {
    final env = await tester.runAsync(() => _QaEnv.create());
    addTearDown(() => env!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(env!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    // Baseline Home balance: Receivable 43,600 - Payable 50,000 = -6,400
    expect(find.textContaining('6,400'), findsOneWidget);
    final initialCount = env.txRepo.items.length;

    await tester.tap(find.bySemanticsLabel('Record money'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quick entry'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(RecordMoneySheetKeys.quickInputField),
      'Gave Ali Rs 5000 for dinner',
    );
    await tester.tap(find.byKey(RecordMoneySheetKeys.reviewEntryButton));
    await tester.pumpAndSettle();

    // Confirm button MUST be disabled until explicit contact selection.
    final disabledBtn = tester.widget<FilledButton>(
      find.byKey(RecordMoneySheetKeys.confirmSaveButton),
    );
    expect(disabledBtn.onPressed, isNull);

    // Word-start match suggests ONLY Ali Raza (never Ahmed Malik).
    expect(find.text('Ali Raza'), findsWidgets);
    expect(find.text('Ahmed Malik'), findsNothing);

    await tester.tap(find.text('Ali Raza').last);
    await tester.pumpAndSettle();

    final enabledBtn = tester.widget<FilledButton>(
      find.byKey(RecordMoneySheetKeys.confirmSaveButton),
    );
    expect(enabledBtn.onPressed, isNotNull);

    // Rapid double tap must NOT create duplicate transactions.
    await tester.tap(find.byKey(RecordMoneySheetKeys.confirmSaveButton));
    await tester.tap(
      find.byKey(RecordMoneySheetKeys.confirmSaveButton),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    expect(env.txRepo.items.length, initialCount + 1);
    final added = env.txRepo.items.last;
    expect(added.type, TransactionType.debtGiven);
    expect(added.amount.paisa, 500000);
    expect(added.parties.single.personId, 'p-ali');
    expect(added.parties.single.role, PartyRole.recipient);

    // Updated Home balance: Receivable 48,600 - Payable 50,000 = -1,400
    expect(find.textContaining('1,400'), findsOneWidget);
    expect(find.text('Rs 48,600'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Multi-payer NLP split math & Phase 8D.4 financial reconciliation audit',
      () {
    // 1. Exact multi-payer equal-share calculation (integer paisa).
    final parsed = RuleBasedParser().parse(
      'Dinner bill 6000 I paid 4000 Ali paid 2000 split between 3 people',
    );
    expect(parsed.multiPayerSplit, isNotNull);
    final split = parsed.multiPayerSplit!;
    final result = split.calculateSettlement()!;
    expect(result.totalAmount.paisa, 600000);
    expect(result.participantCount, 3);
    expect(result.userNetBalance.paisa, 200000);
    final ali = result.participants.firstWhere((p) => p.name == 'Ali');
    expect(ali.amountPaid.paisa, 200000);
    expect(ali.fairShare.paisa, 200000);
    expect(ali.netBalance.paisa, 0);
    final p3 = result.participants.firstWhere((p) => p.name == 'Person 3');
    expect(p3.amountPaid.paisa, 0);
    expect(p3.fairShare.paisa, 200000);
    expect(p3.netBalance.paisa, -200000);

    // 2. Reconcile exact Phase 8D.4 screenshot figures: 43,600 / 50,000 / -6,400
    final txs = [
      LedgerTransaction(
        id: 't1',
        workspaceId: 'ws-personal',
        type: TransactionType.debtGiven,
        description: 'Dinner at Kolachi',
        amount: Money.fromRupees(4500),
        parties: [
          TransactionParty(
            personId: 'p-ali',
            role: PartyRole.recipient,
            amount: Money.fromRupees(4500),
          ),
        ],
      ),
      LedgerTransaction(
        id: 't2',
        workspaceId: 'ws-rental',
        type: TransactionType.repaymentReceived,
        description: 'October rent payment',
        amount: Money.fromRupees(35000),
        parties: [
          TransactionParty(
            personId: 'p-ahmed',
            role: PartyRole.payer,
            amount: Money.fromRupees(35000),
          ),
        ],
      ),
      LedgerTransaction(
        id: 't3',
        workspaceId: 'ws-household',
        type: TransactionType.sharedExpense,
        description: 'Groceries & utilities',
        amount: Money.fromRupees(8200),
        parties: [
          TransactionParty(
            personId: 'p-sara',
            role: PartyRole.participant,
            amount: Money.fromRupees(4100),
          ),
        ],
      ),
      LedgerTransaction(
        id: 't4',
        workspaceId: 'ws-personal',
        type: TransactionType.debtGiven,
        description: 'Laptop charger loan',
        amount: Money.fromRupees(35000),
        parties: [
          TransactionParty(
            personId: 'p-ali',
            role: PartyRole.recipient,
            amount: Money.fromRupees(35000),
          ),
        ],
      ),
      LedgerTransaction(
        id: 't5',
        workspaceId: 'ws-personal',
        type: TransactionType.debtReceived,
        description: 'Camera lens deposit',
        amount: Money.fromRupees(15000),
        parties: [
          TransactionParty(
            personId: 'p-bilal',
            role: PartyRole.payer,
            amount: Money.fromRupees(15000),
          ),
        ],
      ),
    ];

    final allMetrics = ContactLedgerCalculator.calculateReceivableAndPayable(
      personIds: ['p-ali', 'p-ahmed', 'p-sara', 'p-bilal'],
      transactions: txs,
    );
    expect(allMetrics.receivablePaisa, 4360000);
    expect(allMetrics.payablePaisa, 5000000);
    expect(allMetrics.receivablePaisa - allMetrics.payablePaisa, -640000);

    // Workspace-scoped reconciliation (Personal only).
    final personalMetrics =
        ContactLedgerCalculator.calculateReceivableAndPayable(
      personIds: ['p-ali', 'p-ahmed', 'p-sara', 'p-bilal'],
      transactions: txs.where((t) => t.workspaceId == 'ws-personal'),
    );
    expect(personalMetrics.receivablePaisa, 3950000);
    expect(personalMetrics.payablePaisa, 1500000);

    // Partial repayment, complete settlement, refund, adjustment, fractional paisa.
    final mixed = [
      LedgerTransaction(
        type: TransactionType.debtGiven,
        description: 'Loan',
        amount: Money.fromPaisa(100050),
        parties: [
          TransactionParty(
            personId: 'x',
            role: PartyRole.recipient,
            amount: Money.fromPaisa(100050),
          ),
        ],
      ),
      LedgerTransaction(
        type: TransactionType.repaymentReceived,
        description: 'Partial',
        amount: Money.fromPaisa(40025),
        parties: [
          TransactionParty(
            personId: 'x',
            role: PartyRole.payer,
            amount: Money.fromPaisa(40025),
          ),
        ],
      ),
    ];
    expect(
      ContactLedgerCalculator.calculateNetPaisa(
        personId: 'x',
        transactions: mixed,
      ),
      60025,
    );

    // Input parsing edge cases.
    expect(Money.tryParsePkr('0'), isNull);
    expect(Money.tryParsePkr('-500'), isNull);
    expect(Money.tryParsePkr('abc'), isNull);
    expect(Money.tryParsePkr('123.45')?.paisa, 12345);
    expect(Money.tryParsePkr('125,000,000.50')?.paisa, 12500000050);
  });

  testWidgets('HomeHeader shows preferred first name or natural fallback',
      (tester) async {
    final env = await tester.runAsync(() => _QaEnv.create());
    addTearDown(() => env!.dispose());

    await tester.pumpWidget(
      env!.wrap(
        Scaffold(
          body: HomeHeader(
            displayName: 'Umair Arif',
            workspaces: env.wsRepo.items,
            activeWorkspaceName: 'All workspaces',
            onWorkspaceChanged: (_) {},
            syncEngine: env.syncEngine,
            isAuthenticated: true,
            activeWorkspaceId: 'ws-personal',
            onAvatarTap: () {},
            now: DateTime(2026, 12, 30, 20, 0),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Good evening, Umair'), findsOneWidget);
    expect(find.text('UA'), findsOneWidget);

    await tester.pumpWidget(
      env.wrap(
        Scaffold(
          body: HomeHeader(
            displayName: '',
            workspaces: env.wsRepo.items,
            activeWorkspaceName: 'All workspaces',
            onWorkspaceChanged: (_) {},
            syncEngine: env.syncEngine,
            isAuthenticated: false,
            activeWorkspaceId: 'ws-personal',
            onAvatarTap: () {},
            now: DateTime(2026, 12, 30, 20, 0),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Good evening'), findsOneWidget);
    expect(find.textContaining('Umair'), findsNothing);
  });

  testWidgets(
      'Ledger hides redundant dates inside date groups & filter sheet scrolls Category above Apply',
      (tester) async {
    final env = await tester.runAsync(() => _QaEnv.create());
    addTearDown(() => env!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(env!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ledger'));
    await tester.pumpAndSettle();

    // Subtitle shows contact & workspace WITHOUT repeating "Today"/"Yesterday".
    expect(find.text('Ali Raza · Personal'), findsNWidgets(2));
    expect(find.textContaining('Ali Raza · Personal · Today'), findsNothing);
    expect(
      find.textContaining('Ali Raza · Personal · Yesterday'),
      findsNothing,
    );

    // Open filter sheet: transaction types start collapsed so Category is visible immediately.
    await tester.tap(find.bySemanticsLabel('Filter ledger'));
    await tester.pumpAndSettle();
    expect(find.text('TRANSACTION TYPE (ALL)'), findsOneWidget);
    expect(find.text('CATEGORY'), findsOneWidget);
    expect(find.text('Dining'), findsOneWidget);
    expect(find.text('Apply filters'), findsOneWidget);

    // Expand transaction types — all types remain accessible.
    await tester.tap(find.text('TRANSACTION TYPE (ALL)'));
    await tester.pumpAndSettle();
    expect(find.text('All types'), findsOneWidget);
    expect(find.text('Refund'), findsOneWidget);
    expect(find.text('Adjustment'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Hive repository persistence survives reopening across restarts',
      () async {
    final dir = await Directory.systemTemp.createTemp('udhar_8d5_persist_');
    try {
      Hive.init(dir.path);
      final keyStore = InMemorySecureKeyStore();
      final cipher = await HiveEncryptionService(keyStore: keyStore).getCipher();

      final box1 =
          await Hive.openBox<String>('tx_persist_v1', encryptionCipher: cipher);
      final repo1 = HiveTransactionRepository(box1);
      final tx = LedgerTransaction(
        id: 'persist-tx-1',
        workspaceId: 'ws-personal',
        type: TransactionType.debtGiven,
        description: 'Gave Ali Rs 5000 for dinner',
        amount: Money.fromRupees(5000),
        parties: [
          TransactionParty(
            personId: 'p-ali',
            role: PartyRole.recipient,
            amount: Money.fromRupees(5000),
          ),
        ],
      );
      await repo1.save(tx);
      await box1.flush();
      await box1.close();

      // Reopen fresh box with same encryption cipher.
      final box2 =
          await Hive.openBox<String>('tx_persist_v1', encryptionCipher: cipher);
      final repo2 = HiveTransactionRepository(box2);
      final reloaded = await repo2.getById('persist-tx-1');
      expect(reloaded, isNotNull);
      expect(reloaded!.amount.paisa, 500000);
      expect(reloaded.type, TransactionType.debtGiven);
      expect(reloaded.parties.single.personId, 'p-ali');
      await box2.close();
    } finally {
      await Hive.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    }
  });
}
