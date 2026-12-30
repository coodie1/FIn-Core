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
  await loadFamily('FlutterTest', ['assets/fonts/Manrope.ttf', ...segoe]);

  final iconPaths = [
    r'C:\Users\Umair\MAD\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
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
    required this.txRepo,
    required this.expRepo,
    required this.setRepo,
    required this.dir,
  });

  final Widget widget;
  final _MemTx txRepo;
  final _MemExp expRepo;
  final _MemSet setRepo;
  final Directory dir;

  Future<void> dispose() async {
    await Hive.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  }
}

({
  Workspace apt402,
  Workspace personalWs,
  List<Person> people,
  List<SharedExpense> expenses,
  List<LedgerTransaction> transactions,
}) _fixture() {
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
  final pAli = Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233');
  final pSara = Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566');
  final pBilal = Person(id: 'p-bilal', name: 'Bilal Ahmed', phone: '+923337778899');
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
      description: 'Dinner at Kolachi',
      category: 'Dining',
      amount: Money.fromRupees(4500),
      date: DateTime(2026, 12, 20, 12, 0),
      parties: [TransactionParty(personId: pAli.id, role: PartyRole.recipient, amount: Money.fromRupees(4500))],
    ),
  ];
  return (apt402: apt402, personalWs: personalWs, people: people, expenses: expenses, transactions: txs);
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
  final dir = await Directory.systemTemp.createTemp('udhar_8e0_cap_${tag}_');
  Hive.init(dir.path);
  final cipher =
      await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
          .getCipher();
  final qBox = await Hive.openBox<String>('q_$tag', encryptionCipher: cipher);
  final qrBox = await Hive.openBox<String>('qr_$tag', encryptionCipher: cipher);
  final accBox = await Hive.openBox<String>('acc_$tag', encryptionCipher: cipher);

  final txRepo = _MemTx(transactions);
  final expRepo = _MemExp(expenses);
  final setRepo = _MemSet(settlements);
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
        Provider<IPersonRepository>.value(value: _MemPerson(people)),
        Provider<ITransactionRepository>.value(value: txRepo),
        Provider<IWorkspaceRepository>.value(value: _MemWs(workspaces)),
        Provider<ISharedExpenseRepository>.value(value: expRepo),
        Provider<ISettlementRepository>.value(value: setRepo),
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

  return _CapEnv(widget: widget, txRepo: txRepo, expRepo: expRepo, setRepo: setRepo, dir: dir);
}

void main() {
  final outDir = Platform.environment['PHASE8E0_EVIDENCE_DIR'];
  final framesDir = Platform.environment['PHASE8E0_FRAMES_DIR'];
  if ((outDir == null || outDir.trim().isEmpty) &&
      (framesDir == null || framesDir.trim().isEmpty)) {
    test('phase 8e.0 capture skipped (env unset)', () {});
    return;
  }

  testWidgets('capture 20 Phase 8E.0 screenshots & real-UI 65s 30fps video', (tester) async {
    await tester.runAsync(_loadFonts);

    if (outDir != null && outDir.isNotEmpty) {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final f = _fixture();
      final k = GlobalKey();
      final env = await tester.runAsync(() => _buildApp(
            key: k,
            tag: 'main',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.personalWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/01_personal_home_preserved.png');

      // Switch to Apartment 402
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/02_workspace_selector.png');
      await tester.tap(find.text('Apartment 402').last);
      await tester.pumpAndSettle();
      expect(find.text('Rs 120,000'), findsOneWidget);
      await _savePng(tester, k, '$outDir/03_shared_expenses_integrated.png');

      // Category details
      await tester.tap(find.byKey(SharedWorkspaceKeys.expenseBubble('cat:rent')));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/05_category_details.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Roommates integrated (verifies Umair initial 'U'!)
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      expect(find.text('U'), findsOneWidget);
      await _savePng(tester, k, '$outDir/04_roommates_integrated.png');

      // Participant details
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommateBubble('p-ali')));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/06_participant_details.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // REAL UI: Add Group dinner Rs 6,000
      await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await tester.pump();
      await _savePng(tester, k, '$outDir/07_add_expense_filled.png');
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();
      expect(find.text('Rs 126,000'), findsOneWidget);
      expect(find.text('Rs 19,500'), findsOneWidget);
      await _savePng(tester, k, '$outDir/08_expense_saved_126000.png');

      // Updated roommates Rs 19,500
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      expect(find.text('Rs 11,500'), findsWidgets);
      await _savePng(tester, k, '$outDir/09_updated_roommates_19500.png');

      // REAL UI: Partial settlement Ali Raza Rs 4,000
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ali Raza → You'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
      await tester.pump();
      await _savePng(tester, k, '$outDir/10_settlement_confirmation.png');
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();
      expect(find.text('Rs 15,500'), findsWidgets);
      await _savePng(tester, k, '$outDir/11_partial_settlement_15500.png');

      // 13: Next month carry-forward (Jan 2027 shows Rs 0 expenses + Rs 15,500 carried over!)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next year'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jan'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/13_next_month_carry_forward.png');

      // Back to Dec 2026 & settle all remaining balances via real UI -> 12
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Previous year'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dec'));
      await tester.pumpAndSettle();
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
      }
      expect(find.text('All settled'), findsOneWidget);
      await _savePng(tester, k, '$outDir/12_fully_settled.png');

      // 19: Return to Personal dashboard
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.workspaceSelectorButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.workspaceSelectorButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').last);
      await tester.pumpAndSettle();
      expect(find.text('Net balance'), findsOneWidget);
      await _savePng(tester, k, '$outDir/19_personal_workspace_return.png');

      // 20: Reopened app showing persisted settled state (from live repo items)
      final k20 = GlobalKey();
      final env20 = await tester.runAsync(() => _buildApp(
            key: k20,
            tag: 'reopen',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: env.expRepo.items,
            transactions: env.txRepo.items,
            settlements: env.setRepo.items,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
          ));
      addTearDown(() => env20!.dispose());
      await tester.pumpWidget(env20!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      expect(find.text('All settled'), findsOneWidget);
      await _savePng(tester, k20, '$outDir/20_after_restart.png');

      // 14: Clean empty workspace (single empty state, single Add expense button)
      final emptyWs = Workspace(id: 'ws-e', name: 'New Flat', type: WorkspaceType.household);
      final k14 = GlobalKey();
      final env14 = await tester.runAsync(() => _buildApp(
            key: k14,
            tag: 'empty',
            workspaces: [emptyWs],
            people: const [],
            expenses: const [],
            transactions: const [],
            initialWorkspaceName: emptyWs.name,
            initialMonth: DateTime(2026, 12),
          ));
      addTearDown(() => env14!.dispose());
      await tester.pumpWidget(env14!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k14, '$outDir/14_empty_workspace_clean.png');

      // 15: Small device (320 x 568)
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      final k15 = GlobalKey();
      final env15 = await tester.runAsync(() => _buildApp(
            key: k15,
            tag: 'small',
            workspaces: [f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
          ));
      addTearDown(() => env15!.dispose());
      await tester.pumpWidget(env15!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k15, '$outDir/15_small_device.png');

      // 16: Large text (2.0x auto-list & stacked metrics!)
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      final k16 = GlobalKey();
      final env16 = await tester.runAsync(() => _buildApp(
            key: k16,
            tag: 'ltext',
            workspaces: [f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            textScale: 2.0,
          ));
      addTearDown(() => env16!.dispose());
      await tester.pumpWidget(env16!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k16, '$outDir/16_large_text.png');

      // 17: Large amounts & decimals
      final bigWs = Workspace(id: 'ws-big', name: 'Office Floor 9', type: WorkspaceType.household);
      final bigExp = SharedExpense(
        id: 'be-1',
        workspaceId: bigWs.id,
        description: 'Annual lease',
        totalAmount: Money.fromPaisa(9876543210),
        splitMethod: SplitMethod.equal,
        date: DateTime(2026, 12, 2),
        participants: [
          ExpenseParticipant(personId: 'p-umair', assignedShare: Money.fromPaisa(4938271605), actualContribution: Money.fromPaisa(9876543210)),
          ExpenseParticipant(personId: 'p-ali', assignedShare: Money.fromPaisa(4938271605), actualContribution: Money.fromPaisa(0)),
        ],
      );
      final k17 = GlobalKey();
      final env17 = await tester.runAsync(() => _buildApp(
            key: k17,
            tag: 'big',
            workspaces: [bigWs],
            people: f.people.take(2).toList(),
            expenses: [bigExp],
            transactions: const [],
            initialWorkspaceName: bigWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
          ));
      addTearDown(() => env17!.dispose());
      await tester.pumpWidget(env17!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k17, '$outDir/17_large_amounts.png');

      // 18: Many participants (10 roommates)
      final hostWs = Workspace(id: 'ws-host', name: 'Hostel Wing B', type: WorkspaceType.household);
      final hPeople = List.generate(10, (i) => Person(id: 'hp-$i', name: i == 0 ? 'Umair' : 'Member $i'));
      final hShares = SharedExpenseCalcEngine.calculateEqualSplit(total: Money.fromRupees(100000), personIds: hPeople.map((p) => p.id).toList());
      final hExp = SharedExpense(
        id: 'he-1',
        workspaceId: hostWs.id,
        description: 'Hostel rent & mess',
        totalAmount: Money.fromRupees(100000),
        splitMethod: SplitMethod.equal,
        date: DateTime(2026, 12, 3),
        participants: hPeople.map((p) => ExpenseParticipant(personId: p.id, assignedShare: hShares[p.id]!, actualContribution: p.id == 'hp-0' ? Money.fromRupees(100000) : Money.fromPaisa(0))).toList(),
      );
      final k18 = GlobalKey();
      final env18 = await tester.runAsync(() => _buildApp(
            key: k18,
            tag: 'many',
            workspaces: [hostWs],
            people: hPeople,
            expenses: [hExp],
            transactions: const [],
            initialWorkspaceName: hostWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'hp-0',
          ));
      addTearDown(() => env18!.dispose());
      await tester.pumpWidget(env18!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k18, '$outDir/18_many_participants.png');

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    if (framesDir != null && framesDir.isNotEmpty) {
      // ~64s 30 FPS demo video (1,920 frames) exercising 100% REAL UI submissions!
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final f = _fixture();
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
            currentUserPersonId: 'p-umair',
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

      // 1. Personal dashboard (~3.0s = 90f)
      await tester.pump();
      await anim(28);
      await dwell(62);

      // 2. Switch to Apartment 402 (~4.5s = 135f)
      await tester.tap(find.text('Personal').first);
      await anim(12);
      await dwell(48);
      await tester.tap(find.text('Apartment 402').last);
      await anim(26);
      expect(find.text('Rs 120,000'), findsOneWidget);
      await dwell(90);

      // 3. Category details (~3.5s = 105f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.expenseBubble('cat:rent')));
      await anim(14);
      await dwell(85);
      await tester.tapAt(const Offset(10, 10));
      await anim(10);

      // 4. Switch to Roommates (~4.0s = 120f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(22);
      expect(find.text('Rs 15,000'), findsWidgets);
      await dwell(98);

      // 5. Participant details (~3.5s = 105f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommateBubble('p-ali')));
      await anim(14);
      await dwell(85);
      await tester.tapAt(const Offset(10, 10));
      await anim(10);

      // 6. REAL UI: Add Group dinner Rs 6,000 & submit through Record Expense (~6.0s = 180f)
      await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
      await anim(16);
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await anim(14);
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await anim(8);
      await dwell(60);
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await anim(24);
      expect(find.text('Rs 126,000'), findsOneWidget);
      expect(find.text('Rs 19,500'), findsOneWidget);
      await dwell(120);

      // 7. Show updated Roommates balances (Rs 19,500 / 11,500 / 6,500 / 1,500) (~4.5s = 135f)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(22);
      expect(find.text('Rs 11,500'), findsWidgets);
      await dwell(120);

      // 8. REAL UI: Settle up -> Ali Raza -> Partial Repayment -> 4000 -> Confirm Settlement (~8.0s = 240f)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await anim(12);
      await dwell(48);
      await tester.tap(find.text('Ali Raza → You'));
      await anim(14);
      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await anim(8);
      await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
      await anim(8);
      await dwell(70);
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await anim(24);
      expect(find.text('Rs 15,500'), findsWidgets);
      expect(find.text('Rs 7,500'), findsWidgets);
      expect(find.text('Rs 6,500'), findsWidgets);
      expect(find.text('Rs 1,500'), findsWidgets);
      await dwell(150);

      // 9. Navigate away to Personal dashboard & return to verify persistence (~7.5s = 225f)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.workspaceSelectorButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.workspaceSelectorButton));
      await anim(10);
      await tester.tap(find.text('Personal').last);
      await anim(20);
      expect(find.text('Net balance'), findsOneWidget);
      await dwell(75);
      await tester.tap(find.text('Personal').first);
      await anim(10);
      await tester.tap(find.text('Apartment 402').last);
      await anim(20);
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(20);
      expect(find.text('Rs 15,500'), findsWidgets);
      await dwell(120);

      // 10. Return to Personal dashboard (~9.0s = 270f)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.workspaceSelectorButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.workspaceSelectorButton));
      await anim(10);
      await tester.tap(find.text('Personal').last);
      await anim(22);
      expect(find.text('Net balance'), findsOneWidget);
      await dwell(238);

      expect(tester.takeException(), isNull);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  });
}
