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
  await lf('MaterialIcons', [
    r'C:\Users\Umair\MAD\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf',
  ]);
}

Future<void> _savePng(
  WidgetTester tester,
  GlobalKey key,
  String outPath, {
  double pixelRatio = 2.0,
}) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final img = boundary.toImageSync(pixelRatio: pixelRatio);
  final bytes = await tester.runAsync(
    () => img.toByteData(format: ui.ImageByteFormat.png),
  );
  img.dispose();
  if (bytes == null) throw StateError('PNG encode failed: $outPath');
  await tester.runAsync(() async {
    final f = File(outPath);
    await f.parent.create(recursive: true);
    await f.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
  });
}

({
  Workspace apt402,
  Workspace personalWs,
  List<Person> people,
  List<SharedExpense> expenses,
  List<LedgerTransaction> transactions,
}) _fixture({int extraPeopleCount = 0}) {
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
    for (var i = 1; i <= extraPeopleCount; i++)
      Person(id: 'p-extra-$i', name: 'Roommate Member $i'),
  ];
  final baseIds = ['p-umair', 'p-ali', 'p-sara', 'p-bilal'];

  SharedExpense mkExp(String id, String txId, String desc, int totalRs, Map<String, int> paidRs, DateTime date) {
    final sh = SharedExpenseCalcEngine.calculateEqualSplit(
      total: Money.fromRupees(totalRs),
      personIds: baseIds,
    );
    return SharedExpense(
      id: id,
      workspaceId: apt402.id,
      transactionId: txId,
      description: desc,
      totalAmount: Money.fromRupees(totalRs),
      splitMethod: SplitMethod.equal,
      date: date,
      participants: baseIds
          .map((pid) => ExpenseParticipant(
                personId: pid,
                assignedShare: sh[pid]!,
                actualContribution: Money.fromRupees(paidRs[pid] ?? 0),
              ))
          .toList(),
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
    LedgerTransaction(
      id: 'tx-personal',
      workspaceId: personalWs.id,
      type: TransactionType.debtGiven,
      description: 'Personal loan',
      category: 'Personal',
      amount: Money.fromRupees(5000),
      date: DateTime(2026, 12, 12, 12),
      parties: [
        TransactionParty(personId: 'p-ali', role: PartyRole.recipient, amount: Money.fromRupees(5000)),
      ],
    ),
  ];

  return (apt402: apt402, personalWs: personalWs, people: people, expenses: expenses, transactions: txs);
}

class _Env {
  _Env(this.widget, this.dir, this.expRepo, this.txRepo, this.setRepo);
  final Widget widget;
  final Directory dir;
  final _MemExp expRepo;
  final _MemTx txRepo;
  final _MemSet setRepo;
  Future<void> dispose() async {
    dismissExpenseRecordedToast();
    await Hive.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  }
}

Future<_Env> _makeEnv({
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
  EdgeInsets viewInsets = EdgeInsets.zero,
}) async {
  final dir = await Directory.systemTemp.createTemp('u_8e2c_${tag}_');
  Hive.init(dir.path);
  final cipher = await HiveEncryptionService(keyStore: InMemorySecureKeyStore()).getCipher();
  final qBox = await Hive.openBox<String>('q_$tag', encryptionCipher: cipher);
  final qrBox = await Hive.openBox<String>('qr_$tag', encryptionCipher: cipher);
  final accBox = await Hive.openBox<String>('a_$tag', encryptionCipher: cipher);

  final txRepo = _MemTx(transactions);
  final expRepo = _MemExp(expenses);
  final setRepo = _MemSet(settlements);
  final q = HiveSyncQueue(qBox, quarantineBox: qrBox);
  final auth = AuthSessionService(apiBaseUrl: 'http://localhost:8080');
  final eng = SyncEngine(
    queue: q,
    transport: HttpSyncTransport(baseUrl: 'http://localhost:8080'),
    isAuthenticated: () => auth.isAuthenticated,
    getActiveUserId: () => auth.currentUser?.id,
    onApplyPulledEntities: (_, __) async {},
  );
  final acc = WorkspaceAccessController(store: HiveWorkspaceAccessStore(accBox));
  final sec = SessionSecurityManager(
    authService: auth,
    userBoxes: [qBox],
    syncQueue: q,
    syncEngine: eng,
    markerStore: InMemoryCleanupMarkerStore(),
  );

  final widget = RepaintBoundary(
    key: key,
    child: MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthSessionService>.value(value: auth),
        ChangeNotifierProvider<WorkspaceAccessController>.value(value: acc),
        Provider<SessionSecurityManager>.value(value: sec),
        Provider<SyncEngine>.value(value: eng),
        Provider<ISyncQueue>.value(value: q),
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
            viewInsets: viewInsets,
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

  return _Env(widget, dir, expRepo, txRepo, setRepo);
}

void main() {
  final shotsDir = Platform.environment['PHASE8E2_SHOTS_DIR'];
  final v1Dir = Platform.environment['PHASE8E2_V1_DIR'];
  final v2Dir = Platform.environment['PHASE8E2_V2_DIR'];
  final v3Dir = Platform.environment['PHASE8E2_V3_DIR'];

  if ([shotsDir, v1Dir, v2Dir, v3Dir].every((e) => e == null || e.isEmpty)) {
    test('phase 8e.2 capture skipped (env unset)', () {});
    return;
  }

  tearDown(dismissExpenseRecordedToast);

  testWidgets('capture Phase 8E.2 screenshots and 30fps MP4 videos', (tester) async {
    await tester.runAsync(_loadFonts);

    if (shotsDir != null && shotsDir.isNotEmpty) {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final f = _fixture();
      final k = GlobalKey();
      final env = await tester.runAsync(() => _makeEnv(
            key: k,
            tag: 'main',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);
      await tester.pumpAndSettle();

      // 02: Premium Add expense sheet
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/02_premium_add_expense_after.png');

      // 03: Amount input focused
      await tester.tap(find.byKey(AddSharedExpenseKeys.amountField));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/03_amount_input_focused.png');

      // 04: Single payer
      await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.paidByRow));
      await tester.tap(find.byKey(AddSharedExpenseKeys.paidByRow));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/04_single_payer.png');

      // 05: Multiple payers (You 4,000, Ali 2,000, 67%/33% bar, Paid in full)
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerMultipleTab));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.payerRow('p-ali')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-umair')), '4000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-ali')), '2000');
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/05_multiple_payers.png');
      // Cancel back to Single payer (You pays full 6,000 for Scenario B!).
      await tester.tap(find.byKey(AddSharedExpenseKeys.closeButton));
      await tester.pumpAndSettle();

      // 06: Equal split
      await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.openSplitButton));
      await tester.tap(find.byKey(AddSharedExpenseKeys.openSplitButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/06_equal_split.png');

      // 07: Participant redistribution (remove Bilal -> 2,000 each)
      await tester.tap(find.byKey(AddSharedExpenseKeys.participantRow('p-bilal')));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/07_participant_redistribution.png');
      await tester.tap(find.byKey(AddSharedExpenseKeys.participantRow('p-bilal')));
      await tester.pumpAndSettle();

      // 08: Unequal split (2400 / 1800 / 1200 / 600)
      await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.unequal)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-umair')), '2400');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-ali')), '1800');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-sara')), '1200');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '600');
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/08_unequal_split.png');

      // 11: Incomplete allocation (500 remaining)
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '100');
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/11_incomplete_allocation.png');

      // 12: Over-allocation (400 over)
      await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '1000');
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/12_over_allocation.png');

      // 09: Percent split (40 / 30 / 20 / 10)
      await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.percentage)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.percentField('p-umair')), '40');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.percentField('p-ali')), '30');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.percentField('p-sara')), '20');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.percentField('p-bilal')), '10');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/09_percentage_split.png');

      // 10: Shares split (2 / 2 / 1 / 1)
      await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.shares)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.sharePlus('p-umair')));
      await tester.tap(find.byKey(AddSharedExpenseKeys.sharePlus('p-ali')));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/10_shares_split.png');

      // Switch back to Equal & apply -> Record Group dinner Rs 6,000!
      await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.equal)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.splitApplyButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();

      // 13: Expense recorded confirmation toast
      await _savePng(tester, k, '$shotsDir/13_expense_recorded.png');

      // Dismiss toast and capture 14: Updated dashboard Rs 126,000
      if (find.byTooltip('Dismiss confirmation').evaluate().isNotEmpty) {
        await tester.tap(find.byTooltip('Dismiss confirmation'));
        await tester.pumpAndSettle();
      }
      await _savePng(tester, k, '$shotsDir/14_updated_dashboard_126000.png');

      // 15: Updated Roommates Rs 19,500
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/15_updated_roommates_19500.png');

      // 16: Full settlement mode
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ali Raza → You'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/16_full_settlement_mode.png');

      // 17: Partial settlement mode (Rs 4,000 -> Remaining Rs 7,500)
      await tester.tap(find.byKey(SettleDebtKeys.partialChip));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/17_partial_settlement_mode.png');

      // 18: Settlement recorded confirmation
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/18_settlement_recorded.png');

      // 19: Updated Roommates Rs 15,500
      await tester.tap(find.byKey(SettleDebtKeys.doneButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/19_updated_roommates_15500.png');

      // 20: Individual settled (Bilal -> mint)
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bilal Ahmed → You'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettleDebtKeys.doneButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$shotsDir/20_individual_settled.png');

      // 21: Entire workspace settled
      for (final label in ['Ali Raza → You', 'Sara Khan → You']) {
        await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
        await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
        await tester.pumpAndSettle();
        if (find.text(label).evaluate().isNotEmpty) {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(SettleDebtKeys.doneButton));
        await tester.pumpAndSettle();
      }
      await _savePng(tester, k, '$shotsDir/21_entire_workspace_settled.png');

      // 28: After restart (fresh UdharApp mounted with persisted repos!)
      final kR = GlobalKey();
      final envR = await tester.runAsync(() => _makeEnv(
            key: kR,
            tag: 'restart',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: env.expRepo.items,
            transactions: env.txRepo.items,
            settlements: env.setRepo.items,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: true,
          ));
      addTearDown(() => envR!.dispose());
      await tester.pumpWidget(envR!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
      await tester.pumpAndSettle();
      await _savePng(tester, kR, '$shotsDir/28_after_restart.png');

      // 22: Small device (320x568) with keyboard open
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      final k22 = GlobalKey();
      final e22 = await tester.runAsync(() => _makeEnv(
            key: k22,
            tag: 's22',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: true,
            viewInsets: const EdgeInsets.only(bottom: 210),
          ));
      addTearDown(() => e22!.dispose());
      await tester.pumpWidget(e22!.widget);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k22, '$shotsDir/22_small_device_keyboard.png');

      // 23: Large text (2.0x)
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      final k23 = GlobalKey();
      final e23 = await tester.runAsync(() => _makeEnv(
            key: k23,
            tag: 's23',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            textScale: 2.0,
            disableAnimations: true,
          ));
      addTearDown(() => e23!.dispose());
      await tester.pumpWidget(e23!.widget);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k23, '$shotsDir/23_large_text.png');

      // 24: Many participants (8 people)
      final fMany = _fixture(extraPeopleCount: 4);
      final k24 = GlobalKey();
      final e24 = await tester.runAsync(() => _makeEnv(
            key: k24,
            tag: 's24',
            workspaces: [fMany.personalWs, fMany.apt402],
            people: fMany.people,
            expenses: fMany.expenses,
            transactions: fMany.transactions,
            initialWorkspaceName: fMany.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: true,
          ));
      addTearDown(() => e24!.dispose());
      await tester.pumpWidget(e24!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '12000');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'House supplies');
      await tester.pumpAndSettle();
      await _savePng(tester, k24, '$shotsDir/24_many_participants.png');

      // 25: Large amount (Rs 12,500,000.50)
      final k25 = GlobalKey();
      final e25 = await tester.runAsync(() => _makeEnv(
            key: k25,
            tag: 's25',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: true,
          ));
      addTearDown(() => e25!.dispose());
      await tester.pumpWidget(e25!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '12500000.50');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Annual lease');
      await tester.pumpAndSettle();
      await _savePng(tester, k25, '$shotsDir/25_large_amount.png');

      // 26: Reduced motion
      final k26 = GlobalKey();
      final e26 = await tester.runAsync(() => _makeEnv(
            key: k26,
            tag: 's26',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: true,
          ));
      addTearDown(() => e26!.dispose());
      await tester.pumpWidget(e26!.widget);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
      await tester.pumpAndSettle();
      await _savePng(tester, k26, '$shotsDir/26_reduced_motion.png');

      // 27: Personal workspace regression
      final k27 = GlobalKey();
      final e27 = await tester.runAsync(() => _makeEnv(
            key: k27,
            tag: 's27',
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.personalWs.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
            disableAnimations: true,
          ));
      addTearDown(() => e27!.dispose());
      await tester.pumpWidget(e27!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k27, '$shotsDir/27_personal_workspace_regression.png');

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    Future<void> recordVideo({
      required String dir,
      required String tag,
      required Future<void> Function(
        WidgetTester tester,
        Future<void> Function(int count) anim,
        Future<void> Function(int frames) dwell,
      ) script,
    }) async {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;
      final f = _fixture();
      final k = GlobalKey();
      final env = await tester.runAsync(() => _makeEnv(
            key: k,
            tag: tag,
            workspaces: [f.personalWs, f.apt402],
            people: f.people,
            expenses: f.expenses,
            transactions: f.transactions,
            initialWorkspaceName: f.apt402.name,
            initialMonth: DateTime(2026, 12),
            currentUserPersonId: 'p-umair',
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);

      var frame = 0;
      String? lastPath;
      Future<void> snap() async {
        final p = '$dir/frame_${frame.toString().padLeft(4, '0')}.png';
        await _savePng(tester, k, p, pixelRatio: 1.5);
        lastPath = p;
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
            await src.copy('$dir/frame_${frame.toString().padLeft(4, '0')}.png');
            frame++;
          }
        });
      }

      Future<void> anim(int count) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 33));
          await snap();
        }
      }

      await tester.pump();
      await anim(18);
      await script(tester, anim, dwell);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    if (v1Dir != null && v1Dir.isNotEmpty) {
      await recordVideo(
        dir: v1Dir,
        tag: 'vid1',
        script: (tester, anim, dwell) async {
          await dwell(28);
          await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
          await anim(16);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
          await anim(6);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
          await anim(6);
          await dwell(32);
          await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.paidByRow));
          await tester.tap(find.byKey(AddSharedExpenseKeys.paidByRow));
          await anim(12);
          await dwell(26);
          await tester.tap(find.byKey(AddSharedExpenseKeys.payerMultipleTab));
          await anim(12);
          await tester.tap(find.byKey(AddSharedExpenseKeys.payerRow('p-ali')));
          await anim(8);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-umair')), '4000');
          await anim(6);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.payerAmountField('p-ali')), '2000');
          await anim(14);
          await dwell(42);
        },
      );
    }

    if (v2Dir != null && v2Dir.isNotEmpty) {
      await recordVideo(
        dir: v2Dir,
        tag: 'vid2',
        script: (tester, anim, dwell) async {
          await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
          await anim(14);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
          await anim(6);
          await tester.ensureVisible(find.byKey(AddSharedExpenseKeys.openSplitButton));
          await tester.tap(find.byKey(AddSharedExpenseKeys.openSplitButton));
          await anim(12);
          await dwell(24);
          await tester.tap(find.byKey(AddSharedExpenseKeys.participantRow('p-bilal')));
          await anim(14);
          await dwell(20);
          await tester.tap(find.byKey(AddSharedExpenseKeys.participantRow('p-bilal')));
          await anim(12);
          await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.unequal)));
          await anim(12);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-umair')), '2400');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-ali')), '1800');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-sara')), '1200');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.unequalField('p-bilal')), '600');
          await anim(14);
          await dwell(26);
          await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.percentage)));
          await anim(12);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.percentField('p-umair')), '40');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.percentField('p-ali')), '30');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.percentField('p-sara')), '20');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.percentField('p-bilal')), '10');
          await anim(14);
          await dwell(26);
          await tester.tap(find.byKey(AddSharedExpenseKeys.splitTab(AdvancedSplitType.shares)));
          await anim(12);
          await tester.tap(find.byKey(AddSharedExpenseKeys.sharePlus('p-umair')));
          await anim(10);
          await tester.tap(find.byKey(AddSharedExpenseKeys.sharePlus('p-ali')));
          await anim(14);
          await dwell(36);
        },
      );
    }

    if (v3Dir != null && v3Dir.isNotEmpty) {
      await recordVideo(
        dir: v3Dir,
        tag: 'vid3',
        script: (tester, anim, dwell) async {
          await tester.tap(find.byKey(SharedWorkspaceKeys.addExpenseButton));
          await anim(14);
          await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '6000');
          await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Group dinner');
          await anim(6);
          await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
          await anim(18);
          await dwell(42);
          if (find.byTooltip('Dismiss confirmation').evaluate().isNotEmpty) {
            await tester.tap(find.byTooltip('Dismiss confirmation'));
            await anim(8);
          }
          await tester.tap(find.byKey(SharedWorkspaceKeys.roommatesTabButton));
          await anim(20);
          await dwell(36);
          await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
          await anim(12);
          await tester.tap(find.text('Ali Raza → You'));
          await anim(12);
          await tester.tap(find.byKey(SettleDebtKeys.partialChip));
          await anim(8);
          await tester.enterText(find.byKey(SettleDebtKeys.amountField), '4000');
          await anim(12);
          await dwell(22);
          await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
          await anim(22);
          await dwell(44);
          await tester.tap(find.byKey(SettleDebtKeys.doneButton));
          await anim(20);
          await dwell(40);
          await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
          await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
          await anim(10);
          await tester.tap(find.text('Bilal Ahmed → You'));
          await anim(10);
          await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
          await anim(20);
          await dwell(30);
          await tester.tap(find.byKey(SettleDebtKeys.doneButton));
          await anim(20);
          await dwell(40);
          for (final label in ['Ali Raza → You', 'Sara Khan → You']) {
            await tester.ensureVisible(find.byKey(SharedWorkspaceKeys.settleUpButton));
            await tester.tap(find.byKey(SharedWorkspaceKeys.settleUpButton));
            await anim(10);
            if (find.text(label).evaluate().isNotEmpty) {
              await tester.tap(find.text(label));
              await anim(10);
            }
            await tester.tap(find.byKey(SettleDebtKeys.confirmButton));
            await anim(18);
            await tester.tap(find.byKey(SettleDebtKeys.doneButton));
            await anim(18);
          }
          await dwell(60);
        },
      );
    }
  });
}
