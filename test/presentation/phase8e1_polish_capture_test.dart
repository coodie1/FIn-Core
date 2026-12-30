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
  _CapEnv({required this.widget, required this.dir});
  final Widget widget;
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
  final people = [
    Person(id: 'p-umair', name: 'Umair'),
    Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233'),
    Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566'),
    Person(id: 'p-bilal', name: 'Bilal Ahmed', phone: '+923337778899'),
  ];
  final ids = ['p-umair', 'p-ali', 'p-sara', 'p-bilal'];

  SharedExpense mkExp(
    String id,
    String txId,
    String desc,
    int totalRs,
    Map<String, int> paidRs,
    DateTime date,
  ) {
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
      date: date,
      participants: ids
          .map((pid) => ExpenseParticipant(
                personId: pid,
                assignedShare: shares[pid]!,
                actualContribution: Money.fromRupees(paidRs[pid] ?? 0),
              ))
          .toList(),
    );
  }

  LedgerTransaction mkTx(
    String id,
    String desc,
    String cat,
    int totalRs,
    DateTime date,
  ) =>
      LedgerTransaction(
        id: id,
        workspaceId: apt402.id,
        type: TransactionType.sharedExpense,
        description: desc,
        category: cat,
        amount: Money.fromRupees(totalRs),
        date: date,
      );

  final expenses = [
    mkExp('e-rent', 'tx-rent', 'December apartment rent', 60000,
        {'p-umair': 30000, 'p-bilal': 30000}, DateTime(2026, 12, 1, 12)),
    mkExp('e-groc', 'tx-groc', 'Monthly groceries', 24000,
        {'p-sara': 24000}, DateTime(2026, 12, 5, 12)),
    mkExp('e-elec', 'tx-elec', 'Electricity bill', 18000,
        {'p-ali': 18000}, DateTime(2026, 12, 10, 12)),
    mkExp('e-food', 'tx-food', 'Shared food delivery', 7200,
        {'p-umair': 7200}, DateTime(2026, 12, 14, 12)),
    mkExp('e-net', 'tx-net', 'Fiber internet', 6000,
        {'p-umair': 4000, 'p-ali': 2000}, DateTime(2026, 12, 18, 12)),
    mkExp('e-water', 'tx-water', 'Water tanker', 4800,
        {'p-umair': 3800, 'p-sara': 1000}, DateTime(2026, 12, 22, 12)),
    // Completely settled November 2026 (must NOT trigger carry-forward badge in Dec 2026!)
    mkExp('e-nov-rent', 'tx-nov-rent', 'November rent', 40000,
        {'p-umair': 10000, 'p-ali': 10000, 'p-sara': 10000, 'p-bilal': 10000},
        DateTime(2026, 11, 2, 12)),
    mkExp('e-nov-elec', 'tx-nov-elec', 'November electricity', 12000,
        {'p-umair': 3000, 'p-ali': 3000, 'p-sara': 3000, 'p-bilal': 3000},
        DateTime(2026, 11, 14, 12)),
  ];
  final txs = [
    mkTx('tx-rent', 'December apartment rent', 'Rent', 60000, DateTime(2026, 12, 1, 12)),
    mkTx('tx-groc', 'Monthly groceries', 'Groceries', 24000, DateTime(2026, 12, 5, 12)),
    mkTx('tx-elec', 'Electricity bill', 'Electricity', 18000, DateTime(2026, 12, 10, 12)),
    mkTx('tx-food', 'Shared food delivery', 'Food', 7200, DateTime(2026, 12, 14, 12)),
    mkTx('tx-net', 'Fiber internet', 'Internet', 6000, DateTime(2026, 12, 18, 12)),
    mkTx('tx-water', 'Water tanker', 'Water', 4800, DateTime(2026, 12, 22, 12)),
    mkTx('tx-nov-rent', 'November rent', 'Rent', 40000, DateTime(2026, 11, 2, 12)),
    mkTx('tx-nov-elec', 'November electricity', 'Electricity', 12000, DateTime(2026, 11, 14, 12)),
  ];
  return (
    apt402: apt402,
    personalWs: personalWs,
    people: people,
    expenses: expenses,
    transactions: txs,
  );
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
  bool disableAnimations = false,
}) async {
  final dir = await Directory.systemTemp.createTemp('udhar_8e1p_cap_${tag}_');
  Hive.init(dir.path);
  final cipher =
      await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
          .getCipher();
  final qBox = await Hive.openBox<String>('q_$tag', encryptionCipher: cipher);
  final qrBox = await Hive.openBox<String>('qr_$tag', encryptionCipher: cipher);
  final accBox = await Hive.openBox<String>('acc_$tag', encryptionCipher: cipher);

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
        Provider<ITransactionRepository>.value(value: _MemTx(transactions)),
        Provider<IWorkspaceRepository>.value(value: _MemWs(workspaces)),
        Provider<ISharedExpenseRepository>.value(value: _MemExp(expenses)),
        Provider<ISettlementRepository>.value(value: _MemSet(settlements)),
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

  return _CapEnv(widget: widget, dir: dir);
}

void main() {
  final shotsDir = Platform.environment['PHASE8E1P_SHOTS_DIR'];
  final video1Dir = Platform.environment['PHASE8E1P_VIDEO1_DIR'];
  final video2Dir = Platform.environment['PHASE8E1P_VIDEO2_DIR'];
  if ((shotsDir == null || shotsDir.isEmpty) &&
      (video1Dir == null || video1Dir.isEmpty) &&
      (video2Dir == null || video2Dir.isEmpty)) {
    test('phase 8e.1 polish capture skipped (env unset)', () {});
    return;
  }

  testWidgets('capture Phase 8E.1-Polish screenshots and 30fps demo videos', (tester) async {
    await tester.runAsync(_loadFonts);

    if (shotsDir != null && shotsDir.isNotEmpty) {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final f = _fixture();
      final k = GlobalKey();
      final env = await tester.runAsync(() => _buildApp(
            key: k,
            tag: 'shots',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: false,
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);
      await tester.pumpAndSettle();

      // 01: Expenses dashboard
      await _savePng(tester, k, '$shotsDir/01_expenses_dashboard.png');

      // 03, 04, 05: Early / Mid / Late continuous morph
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pump(const Duration(milliseconds: 55));
      await _savePng(tester, k, '$shotsDir/03_early_morph.png');
      await tester.pump(const Duration(milliseconds: 115)); // ~170ms
      await _savePng(tester, k, '$shotsDir/04_mid_morph.png');
      await tester.pump(const Duration(milliseconds: 140)); // ~310ms
      await _savePng(tester, k, '$shotsDir/05_late_morph.png');
      await tester.pumpAndSettle();

      // 02: Roommates dashboard
      await _savePng(tester, k, '$shotsDir/02_roommates_dashboard.png');

      // Add Group dinner Rs 6,000 via real UI
      await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await tester.pump();
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();

      // Switch to Roommates, partial settlement Ali -> You Rs 4,000
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ali Raza → You'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await tester.pump();
      await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
      await tester.pump();
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      // Wait for async persistence + dialog dismissal, then capture mid-animation
      // frame of the synchronized 420ms financial timeline!
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('Saving...').evaluate().isEmpty &&
            find.text('Record Debt Settlement').evaluate().isEmpty) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 80));
      await _savePng(tester, k, '$shotsDir/06_synchronized_repayment_mid.png');

      // 07: Partial settlement completed (NO "Includes prior months"!)
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(SharedWorkspaceKeys.dashboard), const Offset(0, 260));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/07_partial_settlement_completed.png');

      // 08: Individual fully settled (Bilal coral -> mint + checkmark)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bilal Ahmed → You'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(SharedWorkspaceKeys.dashboard), const Offset(0, 260));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/08_individual_fully_settled.png');

      // 09: Entire workspace fully settled (Ali Rs 7,500 + Sara Rs 6,500)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ali Raza → You'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(SharedWorkspaceKeys.dashboard), const Offset(0, 260));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/09_entire_workspace_settled.png');

      // 10: Genuine prior-month carry-forward (Jan 2027 showing unpaid Dec 2026 balance!)
      final kJan = GlobalKey();
      final envJan = await tester.runAsync(() => _buildApp(
            key: kJan,
            tag: 'jan',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2027, 1),
            currentUserPersonId: 'p-umair',
            disableAnimations: true,
          ));
      addTearDown(() => envJan!.dispose());
      await tester.pumpWidget(envJan!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      await _savePng(tester, kJan, '$shotsDir/10_genuine_prior_month_carryforward.png');

      // 11: Small device (320x568) scrolled cleanly above floating bottom navigation
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      final kSm = GlobalKey();
      final envSm = await tester.runAsync(() => _buildApp(
            key: kSm,
            tag: 'sm',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: true,
          ));
      addTearDown(() => envSm!.dispose());
      await tester.pumpWidget(envSm!.widget);
      await tester.pumpAndSettle();
      await tester.drag(find.byKey(SharedWorkspaceKeys.dashboard), const Offset(0, -1000));
      await tester.pumpAndSettle();
      await _savePng(tester, kSm, '$shotsDir/11_small_device_scrolled_clear.png');

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    if (video1Dir != null && video1Dir.isNotEmpty) {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;
      final f = _fixture();
      final k = GlobalKey();
      final env = await tester.runAsync(() => _buildApp(
            key: k,
            tag: 'v1',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: false,
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);

      var frame = 0;
      String? lastPath;
      Future<void> snap() async {
        final path = '$video1Dir/frame_${frame.toString().padLeft(4, '0')}.png';
        await _savePng(tester, k, path, pixelRatio: 1.5);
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
            await src.copy('$video1Dir/frame_${frame.toString().padLeft(4, '0')}.png');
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

      await tester.pump();
      await anim(26);
      await dwell(52);

      // Drag + neighbor push + spring back
      final rentCenter = tester.getCenter(find.byKey(SharedWorkspaceKeys.expenseBubble('cat:rent')));
      final drag = await tester.startGesture(rentCenter);
      await anim(20);
      for (var i = 0; i < 16; i++) {
        await drag.moveBy(const Offset(4.0, 2.2));
        await tester.pump(const Duration(milliseconds: 33));
        await snap();
      }
      await drag.up();
      await anim(32);
      await dwell(42);

      // Refined Expenses -> Roommates progressive morph
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(24);
      await dwell(70);

      // Roommates -> Expenses progressive morph
      await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
      await anim(24);
      await dwell(54);

      // Rapid interrupted tab switches
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(6);
      await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
      await anim(6);
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(7);
      await tester.tap(find.byKey(SharedWorkspaceKeys.expensesTabButton));
      await anim(24);
      await dwell(64);

      // Month transition
      await tester.tap(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await anim(12);
      await tester.tap(find.text('Nov'));
      await anim(22);
      await dwell(50);
      await tester.tap(find.byKey(SharedWorkspaceKeys.monthSelectorButton));
      await anim(12);
      await tester.tap(find.text('Dec'));
      await anim(22);
      await dwell(60);

      expect(tester.takeException(), isNull);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    if (video2Dir != null && video2Dir.isNotEmpty) {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;
      final f = _fixture();
      final k = GlobalKey();
      final env = await tester.runAsync(() => _buildApp(
            key: k,
            tag: 'v2',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: false,
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);

      var frame = 0;
      String? lastPath;
      Future<void> snap() async {
        final path = '$video2Dir/frame_${frame.toString().padLeft(4, '0')}.png';
        await _savePng(tester, k, path, pixelRatio: 1.5);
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
            await src.copy('$video2Dir/frame_${frame.toString().padLeft(4, '0')}.png');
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

      await tester.pump();
      await anim(26);
      await dwell(52);

      // 1. Add Group dinner Rs 6,000
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await anim(14);
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await anim(6);
      await dwell(36);
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await anim(24);
      await dwell(90);

      // 2. Morph to Roommates
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await anim(24);
      await dwell(70);

      // 3. Synchronized partial settlement Ali -> You Rs 4,000
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await anim(12);
      await tester.tap(find.text('Ali Raza → You'));
      await anim(12);
      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await anim(6);
      await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
      await anim(6);
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await anim(26);
      await dwell(85);

      // 4. Individual settlement Bilal -> You Rs 1,500
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await anim(12);
      await tester.tap(find.text('Bilal Ahmed → You'));
      await anim(12);
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await anim(26);
      await dwell(80);

      // 5. Complete workspace settlement (Ali Rs 7,500 + Sara Rs 6,500)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await anim(12);
      await tester.tap(find.text('Ali Raza → You'));
      await anim(12);
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await anim(24);

      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await anim(12);
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await anim(26);
      await dwell(120);

      expect(tester.takeException(), isNull);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  });
}
