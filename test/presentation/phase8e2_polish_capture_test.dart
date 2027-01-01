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
import 'package:udhar_book/features/shared_expenses/widgets/success_feedback.dart';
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

class _MemRec implements IRecurringBillRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async => [];
  @override
  Future<RecurringBill?> getById(String id) async => null;
  @override
  Future<void> save(RecurringBill bill) async {}
}

class _MemBud implements IBudgetRepository {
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
  Future<void> lf(String family, List<String> paths) async {
    final loader = FontLoader(family);
    var loaded = false;
    for (final p in paths) {
      final f = File(p);
      if (f.existsSync()) {
        final b = await f.readAsBytes();
        loader.addFont(Future.value(ByteData.view(b.buffer)));
        loaded = true;
      }
    }
    if (loaded) await loader.load();
  }

  await lf('Manrope', ['assets/fonts/Manrope.ttf']);
  final segoe = [
    r'C:\Windows\Fonts\segoeuil.ttf',
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\segoeuib.ttf',
  ];
  await lf('Roboto', segoe);
  await lf('FlutterTest', ['assets/fonts/Manrope.ttf', ...segoe]);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? r'C:\flutter';
  await lf('MaterialIcons', [
    '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    r'C:\src\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
  ]);
}

Future<void> _capturePng(
  WidgetTester tester,
  GlobalKey key,
  String path, {
  double pixelRatio = 1.5,
}) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final img = boundary.toImageSync(pixelRatio: pixelRatio);
  final bytes = await tester.runAsync(
    () => img.toByteData(format: ui.ImageByteFormat.png),
  );
  img.dispose();
  if (bytes == null) return;
  await tester.runAsync(() async {
    final f = File(path);
    if (!f.parent.existsSync()) f.parent.createSync(recursive: true);
    await f.writeAsBytes(bytes.buffer.asUint8List());
  });
}

({
  Workspace apt402,
  List<Person> people,
  List<Person> twelvePeople,
  List<SharedExpense> expenses,
  List<LedgerTransaction> transactions,
}) _seedFixture() {
  final apt402 = Workspace(
    id: 'ws-apt-402',
    name: 'Apartment 402',
    type: WorkspaceType.household,
  );
  final umair = Person(id: 'p-umair', name: 'Umair Arif');
  final ali = Person(id: 'p-ali', name: 'Ali Raza');
  final sara = Person(id: 'p-sara', name: 'Sara Khan');
  final bilal = Person(id: 'p-bilal', name: 'Bilal Ahmed');
  final people = [umair, ali, sara, bilal];

  final twelvePeople = [
    umair,
    Person(id: 'p-ali', name: 'Ali Raza Qureshi'),
    Person(id: 'p-sara', name: 'Sara Khan Siddiqui'),
    Person(id: 'p-bilal', name: 'Bilal Ahmed Malik'),
    Person(id: 'p-5', name: 'Hamza Tariq Mahmood'),
    Person(id: 'p-6', name: 'Ayesha Fatima Noor'),
    Person(id: 'p-7', name: 'Zainab Hussain Shah'),
    Person(id: 'p-8', name: 'Usman Farooq Chaudhry'),
    Person(id: 'p-9', name: 'Hassan Raza Bokhari'),
    Person(id: 'p-10', name: 'Maryam Nawaz Gondal'),
    Person(id: 'p-11', name: 'Faisal Iqbal Dar'),
    Person(id: 'p-12', name: 'Muhammad Abdul Rahman'),
  ];

  SharedExpense mkExp(String id, String txId, String desc, int totalRs,
      Map<String, int> paidRs, DateTime date) {
    final share = totalRs ~/ 4;
    return SharedExpense(
      id: id,
      workspaceId: apt402.id,
      transactionId: txId,
      description: desc,
      totalAmount: Money.fromRupees(totalRs),
      splitMethod: SplitMethod.equal,
      date: date,
      participants: [
        for (final p in people)
          ExpenseParticipant(
            personId: p.id,
            assignedShare: Money.fromRupees(share),
            actualContribution: Money.fromRupees(paidRs[p.id] ?? 0),
          ),
      ],
    );
  }

  LedgerTransaction mkTx(String id, String desc, String cat, int totalRs, DateTime date) =>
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
    mkExp('e-rent', 'tx-rent', 'December apartment rent', 60000, {'p-umair': 30000, 'p-bilal': 30000}, DateTime(2026, 12, 1, 12)),
    mkExp('e-groc', 'tx-groc', 'Monthly groceries', 24000, {'p-sara': 24000}, DateTime(2026, 12, 5, 12)),
    mkExp('e-elec', 'tx-elec', 'Electricity bill', 18000, {'p-ali': 18000}, DateTime(2026, 12, 10, 12)),
    mkExp('e-food', 'tx-food', 'Shared food delivery', 7200, {'p-umair': 7200}, DateTime(2026, 12, 14, 12)),
    mkExp('e-net', 'tx-net', 'Fiber internet', 6000, {'p-umair': 4000, 'p-ali': 2000}, DateTime(2026, 12, 18, 12)),
    mkExp('e-water', 'tx-water', 'Water tanker', 4800, {'p-umair': 3800, 'p-sara': 1000}, DateTime(2026, 12, 22, 12)),
  ];
  final txs = [
    mkTx('tx-rent', 'December apartment rent', 'Rent', 60000, DateTime(2026, 12, 1, 12)),
    mkTx('tx-groc', 'Monthly groceries', 'Groceries', 24000, DateTime(2026, 12, 5, 12)),
    mkTx('tx-elec', 'Electricity bill', 'Electricity', 18000, DateTime(2026, 12, 10, 12)),
    mkTx('tx-food', 'Shared food delivery', 'Food', 7200, DateTime(2026, 12, 14, 12)),
    mkTx('tx-net', 'Fiber internet', 'Internet', 6000, DateTime(2026, 12, 18, 12)),
    mkTx('tx-water', 'Water tanker', 'Water', 4800, DateTime(2026, 12, 22, 12)),
  ];

  return (
    apt402: apt402,
    people: people,
    twelvePeople: twelvePeople,
    expenses: expenses,
    transactions: txs,
  );
}

Future<Widget> _buildApp({
  required GlobalKey key,
  required String tag,
  required List<Workspace> workspaces,
  required List<Person> people,
  required List<SharedExpense> expenses,
  required List<LedgerTransaction> transactions,
  List<Settlement> settlements = const [],
  double textScale = 1.0,
  EdgeInsets viewInsets = EdgeInsets.zero,
}) async {
  final dir = await Directory.systemTemp.createTemp('u_8e2p_${tag}_');
  Hive.init(dir.path);
  final cipher = await HiveEncryptionService(keyStore: InMemorySecureKeyStore()).getCipher();
  final qBox = await Hive.openBox<String>('q_$tag', encryptionCipher: cipher);
  final qrBox = await Hive.openBox<String>('qr_$tag', encryptionCipher: cipher);
  final accBox = await Hive.openBox<String>('a_$tag', encryptionCipher: cipher);
  addTearDown(() async {
    dismissExpenseRecordedToast();
    await Hive.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  final auth = AuthSessionService(apiBaseUrl: 'http://localhost:8080');
  final queue = HiveSyncQueue(qBox, quarantineBox: qrBox);
  final engine = SyncEngine(
    queue: queue,
    transport: HttpSyncTransport(baseUrl: 'http://localhost:8080'),
    isAuthenticated: () => auth.isAuthenticated,
    getActiveUserId: () => auth.currentUser?.id,
    onApplyPulledEntities: (_, __) async {},
  );
  final acc = WorkspaceAccessController(store: HiveWorkspaceAccessStore(accBox));
  final sec = SessionSecurityManager(
    authService: auth,
    userBoxes: [qBox],
    syncQueue: queue,
    syncEngine: engine,
    markerStore: InMemoryCleanupMarkerStore(),
  );

  return RepaintBoundary(
    key: key,
    child: MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthSessionService>.value(value: auth),
        ChangeNotifierProvider<WorkspaceAccessController>.value(value: acc),
        Provider<SessionSecurityManager>.value(value: sec),
        Provider<SyncEngine>.value(value: engine),
        Provider<ISyncQueue>.value(value: queue),
        Provider<IPersonRepository>.value(value: _MemPerson(people)),
        Provider<ITransactionRepository>.value(value: _MemTx(transactions)),
        Provider<IWorkspaceRepository>.value(value: _MemWs(workspaces)),
        Provider<ISharedExpenseRepository>.value(value: _MemExp(expenses)),
        Provider<ISettlementRepository>.value(value: _MemSet(settlements)),
        Provider<IReminderRepository>.value(value: _MemRem()),
        Provider<IRecurringBillRepository>.value(value: _MemRec()),
        Provider<IBudgetRepository>.value(value: _MemBud()),
        Provider<ILlmGateway>.value(value: MockLlmGateway()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(
            textScaler: TextScaler.linear(textScale),
            viewInsets: viewInsets,
          ),
          child: child ?? const SizedBox.shrink(),
        ),
        home: UdharApp(
          initialWorkspaceName: 'Apartment 402',
          initialSharedMonth: DateTime(2026, 12),
          currentUserPersonId: 'p-umair',
        ),
      ),
    ),
  );
}

void main() {
  final shotsDir = Platform.environment['PHASE8E2_POLISH_SHOTS_DIR'];
  final v1Dir = Platform.environment['PHASE8E2_POLISH_V1_DIR'];
  final v2Dir = Platform.environment['PHASE8E2_POLISH_V2_DIR'];

  if ((shotsDir == null || shotsDir.isEmpty) &&
      (v1Dir == null || v1Dir.isEmpty) &&
      (v2Dir == null || v2Dir.isEmpty)) {
    test('phase 8e.2 polish capture skipped (env unset)', () {});
    return;
  }

  tearDown(() => dismissExpenseRecordedToast(immediate: true));

  testWidgets('phase 8e.2 polish capture', (tester) async {
    await tester.runAsync(_loadFonts);
    final seed = _seedFixture();

    Future<void> setSize(Size s) async {
      tester.view.physicalSize = Size(s.width * 2, s.height * 2);
      tester.view.devicePixelRatio = 2.0;
      await tester.binding.setSurfaceSize(s);
    }

    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.binding.setSurfaceSize(null);
    });

    if (shotsDir != null && shotsDir.isNotEmpty) {
      Directory(shotsDir).createSync(recursive: true);
      await setSize(const Size(390, 844));
      final key = GlobalKey();
      final app = await tester.runAsync(
        () => _buildApp(
          key: key,
          tag: 'shots',
          workspaces: [seed.apt402],
          people: seed.people,
          expenses: seed.expenses,
          transactions: seed.transactions,
        ),
      );
      await tester.pumpWidget(app!);
      await tester.pumpAndSettle();

      // 02_zero_amount_disabled
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await _capturePng(tester, key, '$shotsDir/02_zero_amount_disabled.png');

      // 01_refined_add_expense (3-4 complete participant rows visible!)
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _capturePng(tester, key, '$shotsDir/01_refined_add_expense.png');

      // 03_multiple_payer_validation (missing Ali amount — NO red Remaining Rs 0!)
      await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.paidByRow));
      await tester.tap(find.byKey(AddSharedExpenseKeys.paidByRow));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerMultipleTab));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerRow('p-ali')));
      await tester.pumpAndSettle();
      await _capturePng(tester, key, '$shotsDir/03_multiple_payer_validation.png');

      // 04_multiple_payer_valid
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-umair')), '4000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-ali')), '2000');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _capturePng(tester, key, '$shotsDir/04_multiple_payer_valid.png');

      await tester.tap(find.byKey(AddSharedExpenseKeys.payerDoneButton));
      await tester.pumpAndSettle();

      // 05_incomplete_split_disabled
      await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.openSplitButton));
      await tester.tap(find.byKey(AddSharedExpenseKeys.openSplitButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.unequal)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-umair')), '2400');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-ali')), '1800');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-sara')), '1200');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '100');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _capturePng(tester, key, '$shotsDir/05_incomplete_split_disabled.png');

      // 06_overallocation_disabled (pure blue bars + coral outline/marker!)
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '1000');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _capturePng(tester, key, '$shotsDir/06_overallocation_disabled.png');

      // Cancel split & save valid expense -> 08_expense_success_clear (top toast!)
      await tester.tap(find.byKey(AddSharedExpenseKeys.closeButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();
      await _capturePng(tester, key, '$shotsDir/08_expense_success_clear.png');
      dismissExpenseRecordedToast(immediate: true);
      await tester.pumpAndSettle();

      // 07_equal_thirds (isolated dialog with Rs 100 / 3 => 33.3% labels!)
      final k3 = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: _MemTx(const [])),
            Provider<ISharedExpenseRepository>.value(value: _MemExp(const [])),
            Provider<ISettlementRepository>.value(value: _MemSet()),
          ],
          child: RepaintBoundary(
            key: k3,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              home: Scaffold(
                backgroundColor: const Color(0xFF0A0F16),
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () => showAddSharedExpenseDialog(
                        ctx,
                        people: seed.people.take(3).toList(),
                        workspaces: [seed.apt402],
                        activeWorkspaceName: seed.apt402.name,
                        currentUserPersonId: 'p-umair',
                        onExpenseAdded: () {},
                      ),
                      child: const Text('OPEN'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '100');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Tea split');
      await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.openSplitButton));
      await tester.tap(find.byKey(AddSharedExpenseKeys.openSplitButton));
      await tester.pumpAndSettle();
      await _capturePng(tester, k3, '$shotsDir/07_equal_thirds.png');

      // 09_twelve_participants & 10_last_participant_reachable
      final k12 = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: _MemTx(const [])),
            Provider<ISharedExpenseRepository>.value(value: _MemExp(const [])),
            Provider<ISettlementRepository>.value(value: _MemSet()),
          ],
          child: RepaintBoundary(
            key: k12,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              home: Scaffold(
                backgroundColor: const Color(0xFF0A0F16),
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () => showAddSharedExpenseDialog(
                        ctx,
                        people: seed.twelvePeople,
                        workspaces: [seed.apt402],
                        activeWorkspaceName: seed.apt402.name,
                        currentUserPersonId: 'p-umair',
                        onExpenseAdded: () {},
                      ),
                      child: const Text('OPEN12'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPEN12'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '12000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'House Retreat');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _capturePng(tester, k12, '$shotsDir/09_twelve_participants.png');

      final last12 = find.byKey(AddSharedExpenseKeys.participantRow('p-12'));
      await tester.ensureVisible(last12);
      await tester.pumpAndSettle();
      await tester.tap(last12);
      await tester.pumpAndSettle();
      await _capturePng(tester, k12, '$shotsDir/10_last_participant_reachable.png');

      // 11_small_device_keyboard (320x568 with keyboard inset)
      await setSize(const Size(320, 568));
      final kSmall = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: _MemTx(const [])),
            Provider<ISharedExpenseRepository>.value(value: _MemExp(const [])),
            Provider<ISettlementRepository>.value(value: _MemSet()),
          ],
          child: RepaintBoundary(
            key: kSmall,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              builder: (ctx, child) => MediaQuery(
                data: const MediaQueryData(
                  size: Size(320, 568),
                  viewInsets: EdgeInsets.only(bottom: 220),
                ),
                child: child ?? const SizedBox.shrink(),
              ),
              home: Scaffold(
                backgroundColor: const Color(0xFF0A0F16),
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () => showAddSharedExpenseDialog(
                        ctx,
                        people: seed.people,
                        workspaces: [seed.apt402],
                        activeWorkspaceName: seed.apt402.name,
                        currentUserPersonId: 'p-umair',
                        onExpenseAdded: () {},
                      ),
                      child: const Text('OPENS'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPENS'));
      await tester.pumpAndSettle();
      await _capturePng(tester, kSmall, '$shotsDir/11_small_device_keyboard.png');

      // 12_large_text (390x844 @ 1.5x)
      await setSize(const Size(390, 844));
      final kLarge = GlobalKey();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: _MemTx(const [])),
            Provider<ISharedExpenseRepository>.value(value: _MemExp(const [])),
            Provider<ISettlementRepository>.value(value: _MemSet()),
          ],
          child: RepaintBoundary(
            key: kLarge,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              builder: (ctx, child) => MediaQuery(
                data: const MediaQueryData(
                  size: Size(390, 844),
                  textScaler: TextScaler.linear(1.5),
                ),
                child: child ?? const SizedBox.shrink(),
              ),
              home: Scaffold(
                backgroundColor: const Color(0xFF0A0F16),
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () => showAddSharedExpenseDialog(
                        ctx,
                        people: seed.people,
                        workspaces: [seed.apt402],
                        activeWorkspaceName: seed.apt402.name,
                        currentUserPersonId: 'p-umair',
                        onExpenseAdded: () {},
                      ),
                      child: const Text('OPENL'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPENL'));
      await tester.pumpAndSettle();
      await _capturePng(tester, kLarge, '$shotsDir/12_large_text.png');

      // 13_invalid_settlement_disabled & 14_successful_settlement
      final kSet = GlobalKey();
      final transfer = SimplifiedDebtTransfer(
        fromPersonId: 'p-ali',
        fromPersonName: 'Ali Raza',
        toPersonId: 'p-umair',
        toPersonName: 'Umair',
        amount: Money.fromRupees(11500),
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: _MemTx(const [])),
            Provider<ISharedExpenseRepository>.value(value: _MemExp(const [])),
            Provider<ISettlementRepository>.value(value: _MemSet()),
          ],
          child: RepaintBoundary(
            key: kSet,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              home: Scaffold(
                backgroundColor: const Color(0xFF0A0F16),
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () => showSettleDebtDialog(
                        ctx,
                        transfer: transfer,
                        workspaceId: seed.apt402.id,
                        currentUserPersonId: 'p-umair',
                        userCurrentNet: Money.fromRupees(19500),
                        onSettled: () {},
                      ),
                      child: const Text('SETTLE'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('SETTLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(SettleDebtKeys.amountField), '50000');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _capturePng(tester, kSet, '$shotsDir/13_invalid_settlement_disabled.png');

      await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();
      await _capturePng(tester, kSet, '$shotsDir/14_successful_settlement.png');
    }

    Future<void> recordVideo({
      required String dir,
      required String tag,
      required Future<void> Function(
        Future<void> Function(int frames) anim,
        Future<void> Function(int frames) dwell,
      ) script,
    }) async {
      await tester.runAsync(() async => Directory(dir).createSync(recursive: true));
      await setSize(const Size(390, 844));
      final key = GlobalKey();
      final app = await tester.runAsync(
        () => _buildApp(
          key: key,
          tag: tag,
          workspaces: [seed.apt402],
          people: seed.people,
          expenses: seed.expenses,
          transactions: seed.transactions,
        ),
      );
      await tester.pumpWidget(app!);
      await tester.pumpAndSettle();

      var idx = 0;
      Future<void> snap() async {
        final name = '${idx.toString().padLeft(4, '0')}.png';
        await _capturePng(tester, key, '$dir/$name', pixelRatio: 1.5);
        idx++;
      }

      Future<void> anim(int frames) async {
        for (var i = 0; i < frames; i++) {
          await tester.pump(const Duration(milliseconds: 33));
          await snap();
        }
      }

      Future<void> dwell(int frames) async {
        await snap();
        final lastPath = '$dir/${(idx - 1).toString().padLeft(4, '0')}.png';
        await tester.runAsync(() async {
          for (var i = 1; i < frames; i++) {
            File(lastPath).copySync('$dir/${idx.toString().padLeft(4, '0')}.png');
            idx++;
          }
        });
      }

      await dwell(10);
      await script(anim, dwell);
      dismissExpenseRecordedToast(immediate: true);
    }

    if (v1Dir != null && v1Dir.isNotEmpty) {
      await recordVideo(
        dir: v1Dir,
        tag: 'v1',
        script: (anim, dwell) async {
          await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
          await anim(14);
          await dwell(18);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
          await anim(6);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
          FocusManager.instance.primaryFocus?.unfocus();
          await anim(10);
          await dwell(22);
          await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.paidByRow));
          await tester.tap(find.byKey(AddSharedExpenseKeys.paidByRow));
          await anim(12);
          await tester.tap(find.byKey(AddSharedExpenseKeys.payerMultipleTab));
          await anim(12);
          await tester.tap(find.byKey(AddSharedExpenseKeys.payerRow('p-ali')));
          await anim(10);
          await dwell(18);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-umair')), '4000');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-ali')), '2000');
          FocusManager.instance.primaryFocus?.unfocus();
          await anim(14);
          await dwell(24);
          await tester.tap(find.byKey(AddSharedExpenseKeys.payerDoneButton));
          await anim(12);
          await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
          await anim(18);
          await dwell(42);
        },
      );
    }

    if (v2Dir != null && v2Dir.isNotEmpty) {
      await recordVideo(
        dir: v2Dir,
        tag: 'v2',
        script: (anim, dwell) async {
          // 1. Zero-amount disabled state
          await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
          await anim(14);
          await dwell(24);

          // 2. Enter valid amount + desc -> Record expense enables!
          await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Utilities');
          FocusManager.instance.primaryFocus?.unfocus();
          await anim(10);
          await dwell(18);

          // 3. Split expense -> incomplete disabled -> over-allocated blue-only bar disabled!
          await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.openSplitButton));
          await tester.tap(find.byKey(AddSharedExpenseKeys.openSplitButton));
          await anim(12);
          await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.unequal)));
          await anim(12);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '100');
          FocusManager.instance.primaryFocus?.unfocus();
          await anim(14);
          await dwell(24);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '2500');
          FocusManager.instance.primaryFocus?.unfocus();
          await anim(14);
          await dwell(28);

          // 4. Fix to valid exact split -> Apply split enables!
          await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '1500');
          FocusManager.instance.primaryFocus?.unfocus();
          await anim(14);
          await dwell(22);
          await tester.tap(find.byKey(AddSharedExpenseKeys.splitApplyButton));
          await anim(12);
          await dwell(18);
          await tester.tap(find.byKey(AddSharedExpenseKeys.closeButton));
          await anim(10);
        },
      );
    }
  });
}
