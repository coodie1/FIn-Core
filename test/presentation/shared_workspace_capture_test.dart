import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/settle_debt_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/features/shared_expenses/shared_workspace_dashboard_calculator.dart';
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

Future<void> _loadFonts() async {
  Future<void> loadFamily(String family, List<String> paths) async {
    final loader = FontLoader(family);
    var loadedAny = false;
    for (final p in paths) {
      final f = File(p);
      if (f.existsSync()) {
        final bytes = await f.readAsBytes();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
        loadedAny = true;
      }
    }
    if (loadedAny) await loader.load();
  }

  await loadFamily('Manrope', ['assets/fonts/Manrope.ttf']);
  final segoe = [
    r'C:\Windows\Fonts\segoeuil.ttf',
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\segoeuib.ttf',
  ];
  await loadFamily('Roboto', segoe);
  await loadFamily('Segoe UI', segoe);
  await loadFamily('FlutterTest', ['assets/fonts/Manrope.ttf', ...segoe]);

  final iconPaths = [
    r'C:\Users\Umair\AppData\Local\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
    r'C:\src\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
  ];
  final envFlutter = Platform.environment['FLUTTER_ROOT'];
  if (envFlutter != null && envFlutter.isNotEmpty) {
    iconPaths.insert(
      0,
      '$envFlutter\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf',
    );
  }
  await loadFamily('MaterialIcons', iconPaths);
}

Future<void> _savePng(
  WidgetTester tester,
  GlobalKey key,
  String outPath, {
  double pixelRatio = 2.0,
}) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = boundary.toImageSync(pixelRatio: pixelRatio);
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  image.dispose();
  if (bytes == null) throw StateError('PNG encode failed: $outPath');
  await tester.runAsync(() async {
    final file = File(outPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
  });
}

class _CapEnv {
  _CapEnv({
    required this.widget,
    required this.tempDir,
    required this.txRepo,
    required this.expRepo,
    required this.setRepo,
  });

  final Widget widget;
  final Directory tempDir;
  final _MemTx txRepo;
  final _MemExp expRepo;
  final _MemSet setRepo;

  Future<void> dispose() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  }
}

Future<_CapEnv> _buildApp({
  required GlobalKey key,
  required String tag,
  required List<Workspace> workspaces,
  required List<Person> people,
  required List<SharedExpense> expenses,
  required List<LedgerTransaction> transactions,
  List<Settlement> settlements = const [],
  String? initialWorkspaceName,
  DateTime? initialMonth,
  String? currentUserPersonId,
  double textScale = 1.0,
  bool disableAnimations = true,
}) async {
  final dir = await Directory.systemTemp.createTemp('udhar_8e_cap_${tag}_');
  Hive.init(dir.path);
  final cipher =
      await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
          .getCipher();
  final qBox = await Hive.openBox<String>('q_$tag', encryptionCipher: cipher);
  final qrBox = await Hive.openBox<String>('qr_$tag', encryptionCipher: cipher);
  final accBox =
      await Hive.openBox<String>('acc_$tag', encryptionCipher: cipher);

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

  final widget = RepaintBoundary(
    key: key,
    child: MultiProvider(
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
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: child ?? const SizedBox.shrink(),
        ),
        home: UdharApp(
          initialWorkspaceName: initialWorkspaceName,
          initialSharedMonth: initialMonth,
          currentUserPersonId: currentUserPersonId,
        ),
      ),
    ),
  );

  return _CapEnv(
    widget: widget,
    tempDir: dir,
    txRepo: tRepo,
    expRepo: eRepo,
    setRepo: sRepo,
  );
}

({
  Workspace apt402,
  Workspace personalWs,
  List<Person> people,
  List<SharedExpense> expenses,
  List<LedgerTransaction> transactions,
}) _apartment402() {
  final apt402 = Workspace(
    id: 'ws-apt-402',
    name: 'Apartment 402',
    type: WorkspaceType.household,
  );
  final personalWs = Workspace(
    id: 'ws-personal',
    name: 'Personal',
    type: WorkspaceType.personal,
  );
  final pYou = Person(id: 'p-you', name: 'Umair');
  final pAli = Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233');
  final pSara = Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566');
  final pBilal = Person(id: 'p-bilal', name: 'Bilal Ahmed', phone: '+923337778899');
  final people = [pYou, pAli, pSara, pBilal];
  final ids = ['p-you', 'p-ali', 'p-sara', 'p-bilal'];

  SharedExpense makeExp(String id, String txId, String desc, int totalRs, Map<String, int> paidRs, int day) {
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

  LedgerTransaction makeTx(String id, String desc, String cat, int totalRs, int day) =>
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
    makeExp('e-rent', 'tx-rent', 'December apartment rent', 60000, {'p-you': 30000, 'p-bilal': 30000}, 1),
    makeExp('e-groc', 'tx-groc', 'Monthly groceries', 24000, {'p-sara': 24000}, 5),
    makeExp('e-elec', 'tx-elec', 'Electricity bill', 18000, {'p-ali': 18000}, 10),
    makeExp('e-food', 'tx-food', 'Shared food delivery', 7200, {'p-you': 7200}, 14),
    makeExp('e-net', 'tx-net', 'Fiber internet', 6000, {'p-you': 4000, 'p-ali': 2000}, 18),
    makeExp('e-water', 'tx-water', 'Water tanker & dispensers', 4800, {'p-you': 3800, 'p-sara': 1000}, 22),
  ];
  final transactions = [
    makeTx('tx-rent', 'December apartment rent', 'Rent', 60000, 1),
    makeTx('tx-groc', 'Monthly groceries', 'Groceries', 24000, 5),
    makeTx('tx-elec', 'Electricity bill', 'Electricity', 18000, 10),
    makeTx('tx-food', 'Shared food delivery', 'Food', 7200, 14),
    makeTx('tx-net', 'Fiber internet', 'Internet', 6000, 18),
    makeTx('tx-water', 'Water tanker & dispensers', 'Water', 4800, 22),
    LedgerTransaction(
      id: 'tx-personal-1',
      workspaceId: personalWs.id,
      type: TransactionType.debtGiven,
      description: 'Dinner at Kolachi',
      category: 'Dining',
      amount: Money.fromRupees(4500),
      date: DateTime(2026, 12, 20, 12, 0),
      parties: [
        TransactionParty(
          personId: pAli.id,
          role: PartyRole.recipient,
          amount: Money.fromRupees(4500),
        ),
      ],
    ),
  ];

  return (
    apt402: apt402,
    personalWs: personalWs,
    people: people,
    expenses: expenses,
    transactions: transactions,
  );
}

void main() {
  final outDir = Platform.environment['PHASE8E_EVIDENCE_DIR'];
  final framesDir = Platform.environment['PHASE8E_FRAMES_DIR'];
  if ((outDir == null || outDir.trim().isEmpty) &&
      (framesDir == null || framesDir.trim().isEmpty)) {
    test('phase 8e capture skipped (env unset)', () {});
    return;
  }

  testWidgets('capture all 17 Phase 8E screenshots & 48s 30fps demo video',
      (tester) async {
    await tester.runAsync(_loadFonts);

    if (outDir != null && outDir.isNotEmpty) {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      // 01: Personal home unchanged
      final f = _apartment402();
      final k1 = GlobalKey();
      final env1 = await tester.runAsync(() => _buildApp(
            key: k1,
            tag: 's1',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.personalWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-you',
          ));
      addTearDown(() => env1!.dispose());
      await tester.pumpWidget(env1!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k1, '$outDir/01_personal_home_unchanged.png');

      // Switch to Apartment 402 -> 03 Expenses dashboard
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apartment 402').last);
      await tester.pumpAndSettle();
      expect(find.byKey(SharedWorkspaceKeys.dashboard), findsOneWidget);
      await _savePng(tester, k1, '$outDir/03_flat_expenses_dashboard.png');

      // 02: Workspace selector sheet from shared dashboard
      await tester.tap(find.byKey(SharedWorkspaceKeys.workspaceSelectorButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k1, '$outDir/02_workspace_selector.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 05: Category details (Rent)
      await tester.tap(find.byKey(SharedWorkspaceKeys.expenseBubble('cat:rent')));
      await tester.pumpAndSettle();
      expect(find.text('December apartment rent'), findsOneWidget);
      await _savePng(tester, k1, '$outDir/05_category_details.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 10: Month selector sheet
      await tester.tap(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k1, '$outDir/10_month_selector.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 07: Add shared expense dialog
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k1, '$outDir/07_add_shared_expense.png');
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pumpAndSettle();

      // 04: Roommates dashboard
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      expect(find.text('Settled'), findsOneWidget);
      await _savePng(tester, k1, '$outDir/04_flat_roommates_dashboard.png');

      // 06: Roommate details (Ali Raza)
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommateBubble('p-ali')));
      await tester.pumpAndSettle();
      expect(find.text('SETTLEMENT ACTIONS'), findsOneWidget);
      await _savePng(tester, k1, '$outDir/06_roommate_details.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 08: Settle up picker
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k1, '$outDir/08_settle_up.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 09: After partial settlement (Ali pays Rs 4,000 -> Ali owes Rs 6,000, You receive Rs 11,000)
      final calc = SharedWorkspaceDashboardCalculator.compute(
        workspace: f.apt402,
        selectedMonth: DateTime(2026, 12),
        people: f.people,
        sharedExpenses: f.expenses,
        transactions: env1.txRepo.items,
        settlements: env1.setRepo.items,
        currentUserPersonId: 'p-you',
      );
      final aliTr = calc.simplifiedTransfers.firstWhere((t) => t.fromPersonId == 'p-ali');
      final partial = await SettleDebtDialogHelper.recordGroupSettlement(
        transactionRepository: env1.txRepo,
        settlementRepository: env1.setRepo,
        transfer: aliTr,
        amount: Money.fromRupees(4000),
        workspaceId: f.apt402.id,
        paymentMethod: PaymentMethod.bankTransfer,
      );
      expect(partial.settlement.workspaceId, f.apt402.id);
      await tester.pumpWidget(const SizedBox.shrink());
      final k9 = GlobalKey();
      final env9 = await tester.runAsync(() => _buildApp(
            key: k9,
            tag: 's9',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: env1.txRepo.items,
            settlements: env1.setRepo.items,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-you',
          ));
      addTearDown(() => env9!.dispose());
      await tester.pumpWidget(env9!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      expect(find.text('Rs 11,000'), findsWidgets);
      expect(find.text('Rs 6,000'), findsWidgets);
      await _savePng(tester, k9, '$outDir/09_after_partial_settlement.png');

      // 11: Empty workspace
      final emptyWs = Workspace(id: 'ws-empty', name: 'New Flat', type: WorkspaceType.household);
      final k11 = GlobalKey();
      final env11 = await tester.runAsync(() => _buildApp(
            key: k11,
            tag: 's11',
            workspaces: [emptyWs],
            people: const [],
            expenses: const [],
            transactions: const [],
            initialWorkspaceName: emptyWs.name,
            initialMonth: DateTime(2026, 12),
          ));
      addTearDown(() => env11!.dispose());
      await tester.pumpWidget(env11!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k11, '$outDir/11_empty_workspace.png');

      // 12: Many categories (10 categories grouped cleanly into 6 + Others)
      final manyWs = Workspace(id: 'ws-many', name: 'Big Villa', type: WorkspaceType.household);
      final manyNames = ['Rent', 'Groceries', 'Electricity', 'Food', 'Internet', 'Water', 'Gas', 'Cleaning', 'Transport', 'Repairs'];
      final manyTx = <LedgerTransaction>[];
      final manyExp = <SharedExpense>[];
      for (var i = 0; i < manyNames.length; i++) {
        final amt = (10 - i) * 1500;
        manyTx.add(LedgerTransaction(
          id: 'mtx-$i',
          workspaceId: manyWs.id,
          type: TransactionType.sharedExpense,
          description: '${manyNames[i]} bill',
          category: manyNames[i],
          amount: Money.fromRupees(amt),
          date: DateTime(2026, 12, i + 1),
        ));
        final sh = SharedExpenseCalcEngine.calculateEqualSplit(
          total: Money.fromRupees(amt),
          personIds: ['p-you', 'p-ali'],
        );
        manyExp.add(SharedExpense(
          id: 'me-$i',
          workspaceId: manyWs.id,
          transactionId: 'mtx-$i',
          description: '${manyNames[i]} bill',
          totalAmount: Money.fromRupees(amt),
          splitMethod: SplitMethod.equal,
          date: DateTime(2026, 12, i + 1),
          participants: [
            ExpenseParticipant(personId: 'p-you', assignedShare: sh['p-you']!, actualContribution: Money.fromRupees(amt)),
            ExpenseParticipant(personId: 'p-ali', assignedShare: sh['p-ali']!, actualContribution: Money.fromRupees(0)),
          ],
        ));
      }
      final k12 = GlobalKey();
      final env12 = await tester.runAsync(() => _buildApp(
            key: k12,
            tag: 's12',
            workspaces: [manyWs],
            people: f.people.take(2).toList(),
            expenses: manyExp,
            transactions: manyTx,
            initialWorkspaceName: manyWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-you',
          ));
      addTearDown(() => env12!.dispose());
      await tester.pumpWidget(env12!.widget);
      await tester.pumpAndSettle();
      expect(find.text('Others'), findsOneWidget);
      await _savePng(tester, k12, '$outDir/12_many_categories.png');

      // 13: Many roommates (10 roommates auto-switching to clean accessible list view)
      final hostWs = Workspace(id: 'ws-hostel', name: 'Hostel Wing B', type: WorkspaceType.household);
      final hPeople = List.generate(10, (i) => Person(id: 'hp-$i', name: i == 0 ? 'Umair' : 'Member $i'));
      final hShares = SharedExpenseCalcEngine.calculateEqualSplit(
        total: Money.fromRupees(100000),
        personIds: hPeople.map((p) => p.id).toList(),
      );
      final hExp = SharedExpense(
        id: 'he-1',
        workspaceId: hostWs.id,
        description: 'Hostel rent & mess',
        totalAmount: Money.fromRupees(100000),
        splitMethod: SplitMethod.equal,
        date: DateTime(2026, 12, 3),
        participants: hPeople
            .map((p) => ExpenseParticipant(
                  personId: p.id,
                  assignedShare: hShares[p.id]!,
                  actualContribution: p.id == 'hp-0' ? Money.fromRupees(100000) : Money.fromRupees(0),
                ))
            .toList(),
      );
      final k13 = GlobalKey();
      final env13 = await tester.runAsync(() => _buildApp(
            key: k13,
            tag: 's13',
            workspaces: [hostWs],
            people: hPeople,
            expenses: [hExp],
            transactions: const [],
            initialWorkspaceName: hostWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'hp-0',
          ));
      addTearDown(() => env13!.dispose());
      await tester.pumpWidget(env13!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k13, '$outDir/13_many_roommates.png');

      // 14: Small device (320 x 568)
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      final k14 = GlobalKey();
      final env14 = await tester.runAsync(() => _buildApp(
            key: k14,
            tag: 's14',
            workspaces: [f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-you',
          ));
      addTearDown(() => env14!.dispose());
      await tester.pumpWidget(env14!.widget);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, k14, '$outDir/14_small_device.png');

      // 15: Large text (390 x 844 @ 1.5x)
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      final k15 = GlobalKey();
      final env15 = await tester.runAsync(() => _buildApp(
            key: k15,
            tag: 's15',
            workspaces: [f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-you',
            textScale: 1.5,
          ));
      addTearDown(() => env15!.dispose());
      await tester.pumpWidget(env15!.widget);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _savePng(tester, k15, '$outDir/15_large_text.png');

      // 16: Large amounts & decimals
      final bigWs = Workspace(id: 'ws-big', name: 'Office Floor 9', type: WorkspaceType.household);
      final bigExp = SharedExpense(
        id: 'be-1',
        workspaceId: bigWs.id,
        description: 'Annual lease & fitout',
        totalAmount: Money.fromPaisa(9876543210),
        splitMethod: SplitMethod.equal,
        date: DateTime(2026, 12, 2),
        participants: [
          ExpenseParticipant(personId: 'p-you', assignedShare: Money.fromPaisa(4938271605), actualContribution: Money.fromPaisa(9876543210)),
          ExpenseParticipant(personId: 'p-ali', assignedShare: Money.fromPaisa(4938271605), actualContribution: Money.fromPaisa(0)),
        ],
      );
      final k16 = GlobalKey();
      final env16 = await tester.runAsync(() => _buildApp(
            key: k16,
            tag: 's16',
            workspaces: [bigWs],
            people: f.people.take(2).toList(),
            expenses: [bigExp],
            transactions: const [],
            initialWorkspaceName: bigWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-you',
          ));
      addTearDown(() => env16!.dispose());
      await tester.pumpWidget(env16!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k16, '$outDir/16_large_amounts.png');

      // 17: Fully settled workspace
      final settled = [
        Settlement(id: 'fs-1', workspaceId: f.apt402.id, fromPersonId: 'p-ali', toPersonId: 'p-you', amount: Money.fromRupees(10000)),
        Settlement(id: 'fs-2', workspaceId: f.apt402.id, fromPersonId: 'p-sara', toPersonId: 'p-you', amount: Money.fromRupees(5000)),
      ];
      final k17 = GlobalKey();
      final env17 = await tester.runAsync(() => _buildApp(
            key: k17,
            tag: 's17',
            workspaces: [f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            settlements: settled,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-you',
          ));
      addTearDown(() => env17!.dispose());
      await tester.pumpWidget(env17!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      expect(find.text('All settled'), findsOneWidget);
      await _savePng(tester, k17, '$outDir/17_fully_settled.png');

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    if (framesDir != null && framesDir.isNotEmpty) {
      // 48s 30 FPS demo video (1,440 frames) walking every requested journey.
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final f = _apartment402();
      final kV = GlobalKey();
      final env = await tester.runAsync(() => _buildApp(
            key: kV,
            tag: 'video',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.personalWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-you',
            disableAnimations: false,
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);

      var frame = 0;
      String? lastPath;
      Future<void> snap() async {
        final path = '$framesDir/frame_${frame.toString().padLeft(4, '0')}.png';
        await _savePng(tester, kV, path, pixelRatio: 1.5);
        lastPath = path;
        frame++;
      }

      Future<void> dwell(int frames) async {
        if (lastPath == null) {
          await snap();
          frames--;
        }
        final src = File(lastPath!);
        await tester.runAsync(() async {
          for (var i = 0; i < frames; i++) {
            await src.copy('$framesDir/frame_${frame.toString().padLeft(4, '0')}.png');
            frame++;
          }
        });
      }

      Future<void> anim(int count, {int stepMs = 33}) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(Duration(milliseconds: stepMs));
          await snap();
        }
      }

      // 1. Personal dashboard unchanged (~3.0s = 90f)
      await tester.pump();
      await anim(28);
      await dwell(62);

      // 2. Open workspace selector (~2.5s = 75f)
      await tester.tap(find.text('Personal').first);
      await anim(12);
      await dwell(63);

      // 3. Enter Apartment 402 + bubble entrance animation (~4.5s = 135f)
      await tester.tap(find.text('Apartment 402').last);
      await anim(28);
      expect(find.text('Rs 120,000'), findsOneWidget);
      await dwell(107);

      // 4. Open Rent category details (~4.0s = 120f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.expenseBubble('cat:rent')));
      await anim(14);
      await dwell(106);
      await tester.tapAt(const Offset(10, 10));
      await anim(10);

      // 5. Switch to Roommates tab (~4.5s = 135f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(24);
      expect(find.text('Rs 15,000'), findsWidgets);
      await dwell(111);

      // 6. Open Ali Raza roommate details (~4.0s = 120f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommateBubble('p-ali')));
      await anim(14);
      await dwell(106);
      await tester.tapAt(const Offset(10, 10));
      await anim(10);

      // 7. Open month selector & preview empty Jan 2027, then back to Dec 2026 (~5.5s = 165f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await anim(12);
      await dwell(55);
      await tester.tap(find.byTooltip('Next year'));
      await anim(6);
      await tester.tap(find.text('Jan'));
      await anim(14);
      await dwell(65);
      await tester.tap(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await anim(10);
      await tester.tap(find.byTooltip('Previous year'));
      await anim(4);
      await tester.tap(find.text('Dec'));
      await anim(14);
      await dwell(30);

      // 8. Open Add shared expense dialog (~3.5s = 105f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await anim(14);
      await dwell(85);
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await anim(10);

      // 9. Open Settle up picker & Ali Raza settle dialog (~3.5s = 105f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await anim(12);
      await dwell(48);
      await tester.tapAt(const Offset(10, 10));
      await anim(10);

      // 10. Record real partial settlement (Rs 4,000) & rebuild to show live updated balances (~5.5s = 165f)
      final calc = SharedWorkspaceDashboardCalculator.compute(
        workspace: f.apt402,
        selectedMonth: DateTime(2026, 12),
        people: f.people,
        sharedExpenses: f.expenses,
        transactions: env.txRepo.items,
        settlements: env.setRepo.items,
        currentUserPersonId: 'p-you',
      );
      final aliTr = calc.simplifiedTransfers.firstWhere((t) => t.fromPersonId == 'p-ali');
      await SettleDebtDialogHelper.recordGroupSettlement(
        transactionRepository: env.txRepo,
        settlementRepository: env.setRepo,
        transfer: aliTr,
        amount: Money.fromRupees(4000),
        workspaceId: f.apt402.id,
        paymentMethod: PaymentMethod.bankTransfer,
      );
      await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
      await anim(14);
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(20);
      await dwell(110);

      // 11. Return to Personal workspace (~6.0s = 180f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.workspaceSelectorButton));
      await anim(10);
      await tester.tap(find.text('Personal').last);
      await anim(24);
      expect(find.text('Net balance'), findsOneWidget);
      await dwell(146);

      expect(tester.takeException(), isNull);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  });
}
