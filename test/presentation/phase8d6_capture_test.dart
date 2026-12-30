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
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/core/sync/sync_websocket_client.dart';
import 'package:udhar_book/core/workspaces/active_workspace_controller.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/presentation/home/record_money_sheet.dart';
import 'package:udhar_book/presentation/udhar_app.dart';
import 'package:udhar_book/presentation/widgets/sync_status_indicator.dart';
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
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async => [];
  @override
  Future<void> save(SharedExpense expense) async {}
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
  _MemRem(List<ScheduledReminder> seed) : items = List.of(seed);
  final List<ScheduledReminder> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((r) => r.id == id);
  @override
  Future<List<ScheduledReminder>> getAll() async => List.of(items);
  @override
  Future<List<ScheduledReminder>> getPendingReminders() async =>
      items.where((r) => r.status == ReminderStatus.scheduled).toList();
  @override
  Future<void> save(ScheduledReminder reminder) async {
    items.removeWhere((r) => r.id == reminder.id);
    items.add(reminder);
  }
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

Future<Widget> _buildApp({
  required GlobalKey key,
  required String tag,
  double textScale = 1.0,
}) async {
  final dir = await Directory.systemTemp.createTemp('udhar_8d6_cap_${tag}_');
  Hive.init(dir.path);
  final cipher =
      await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
          .getCipher();
  final qBox = await Hive.openBox<String>('q_$tag', encryptionCipher: cipher);
  final qrBox = await Hive.openBox<String>('qr_$tag', encryptionCipher: cipher);
  final accBox =
      await Hive.openBox<String>('acc_$tag', encryptionCipher: cipher);

  final people = [
    Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233'),
    Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566'),
    Person(id: 'p-ahmed', name: 'Ahmed Malik', phone: '+923215556677'),
    Person(id: 'p-bilal', name: 'Bilal Ahmed', phone: '+923337778899'),
  ];
  final workspaces = [
    Workspace(id: '11111111-1111-4111-8111-111111111111', name: 'Personal'),
    Workspace(
      id: '22222222-2222-4222-8222-222222222222',
      name: 'Household',
      type: WorkspaceType.household,
    ),
    Workspace(
      id: '33333333-3333-4333-8333-333333333333',
      name: 'Rental',
      type: WorkspaceType.rental,
    ),
  ];
  final txs = [
    LedgerTransaction(
      id: 't1',
      workspaceId: workspaces[0].id,
      type: TransactionType.debtGiven,
      description: 'Dinner at Kolachi',
      amount: Money.fromRupees(4500),
      category: 'Dining',
      date: DateTime.now().subtract(const Duration(hours: 2)),
      parties: [TransactionParty(personId: 'p-ali', role: PartyRole.recipient, amount: Money.fromRupees(4500))],
    ),
    LedgerTransaction(
      id: 't2',
      workspaceId: workspaces[2].id,
      type: TransactionType.repaymentReceived,
      description: 'October rent payment',
      amount: Money.fromRupees(35000),
      category: 'Rent',
      date: DateTime.now().subtract(const Duration(days: 1)),
      parties: [TransactionParty(personId: 'p-ahmed', role: PartyRole.payer, amount: Money.fromRupees(35000))],
    ),
    LedgerTransaction(
      id: 't3',
      workspaceId: workspaces[1].id,
      type: TransactionType.sharedExpense,
      description: 'Groceries & utilities',
      amount: Money.fromRupees(8200),
      category: 'Utilities',
      date: DateTime.now().subtract(const Duration(days: 2)),
      parties: [TransactionParty(personId: 'p-sara', role: PartyRole.participant, amount: Money.fromRupees(4100))],
    ),
    LedgerTransaction(
      id: 't4',
      workspaceId: workspaces[0].id,
      type: TransactionType.debtGiven,
      description: 'Laptop charger loan',
      amount: Money.fromRupees(35000),
      category: 'Personal',
      date: DateTime.now().subtract(const Duration(days: 4)),
      parties: [TransactionParty(personId: 'p-ali', role: PartyRole.recipient, amount: Money.fromRupees(35000))],
    ),
    LedgerTransaction(
      id: 't5',
      workspaceId: workspaces[0].id,
      type: TransactionType.debtReceived,
      description: 'Camera lens deposit',
      amount: Money.fromRupees(15000),
      category: 'Equipment',
      date: DateTime.now().subtract(const Duration(days: 6)),
      parties: [TransactionParty(personId: 'p-bilal', role: PartyRole.payer, amount: Money.fromRupees(15000))],
    ),
  ];
  final reminders = [
    ScheduledReminder(
      id: 'r1',
      workspaceId: workspaces[0].id,
      recipientName: 'Ali Raza',
      amount: Money.fromRupees(4500),
      reason: 'Dinner at Kolachi',
      scheduledDate: DateTime.now().subtract(const Duration(days: 3)),
      intervalLabel: '3 days',
    ),
    ScheduledReminder(
      id: 'r2',
      workspaceId: workspaces[2].id,
      recipientName: 'Ahmed Malik',
      amount: Money.fromRupees(35000),
      reason: 'November rent',
      scheduledDate: DateTime.now(),
      intervalLabel: 'Today',
    ),
  ];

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

  return RepaintBoundary(
    key: key,
    child: MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthSessionService>.value(value: auth),
        ChangeNotifierProvider<WorkspaceAccessController>.value(value: access),
        Provider<SessionSecurityManager>.value(value: sec),
        Provider<SyncEngine>.value(value: engine),
        Provider<ISyncQueue>.value(value: syncQueue),
        Provider<IPersonRepository>.value(value: _MemPerson(people)),
        Provider<ITransactionRepository>.value(value: _MemTx(txs)),
        Provider<IWorkspaceRepository>.value(value: _MemWs(workspaces)),
        Provider<ISharedExpenseRepository>.value(value: _MemExp()),
        Provider<ISettlementRepository>.value(value: _MemSet()),
        Provider<IReminderRepository>.value(value: _MemRem(reminders)),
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
            disableAnimations: true,
          ),
          child: child ?? const SizedBox.shrink(),
        ),
        home: const UdharApp(),
      ),
    ),
  );
}

void main() {
  final outDir = Platform.environment['PHASE8D6_EVIDENCE_DIR'];
  if (outDir == null || outDir.trim().isEmpty) {
    test('phase 8d.6 capture skipped (env unset)', () {});
    return;
  }

  testWidgets('capture all 12 Phase 8D.6 verification screenshots', (tester) async {
    await tester.runAsync(_loadFonts);
    addTearDown(() async => Hive.close());

    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;

    final k = GlobalKey();
    final app = await tester.runAsync(() => _buildApp(key: k, tag: 'main'));
    await tester.pumpWidget(app!);
    await tester.pumpAndSettle();

    expect(find.textContaining('43,600'), findsWidgets);
    expect(find.textContaining('50,000'), findsWidgets);
    expect(find.textContaining('6,400'), findsWidgets);
    await _savePng(tester, k, '$outDir/01_home_integrated.png');

    await tester.tap(find.text('All workspaces').first);
    await tester.pumpAndSettle();
    await _savePng(tester, k, '$outDir/09_workspace_selector.png');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    await _savePng(tester, k, '$outDir/02_people_integrated.png');

    await tester.tap(find.text('Ledger'));
    await tester.pumpAndSettle();
    expect(find.textContaining('97,700'), findsOneWidget);
    await _savePng(tester, k, '$outDir/03_ledger_integrated.png');

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await _savePng(tester, k, '$outDir/07_more_integrated.png');

    await tester.tap(find.text('Reminders').first);
    await tester.pumpAndSettle();
    await _savePng(tester, k, '$outDir/08_reminders_integrated.png');

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Record money'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(RecordMoneySheetKeys.manualAmountField),
      '2500',
    );
    await tester.pump();
    await _savePng(tester, k, '$outDir/04_record_money_manual.png');

    await tester.tap(find.text('Quick entry'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(RecordMoneySheetKeys.quickInputField),
      'Gave Ali Rs 5000 for dinner',
    );
    await tester.pump();
    await _savePng(tester, k, '$outDir/05_record_money_quick.png');

    await tester.enterText(
      find.byKey(RecordMoneySheetKeys.quickInputField),
      'Dinner bill 6000 I paid 4000 Ali paid 2000 split between 3 people',
    );
    await tester.tap(find.byKey(RecordMoneySheetKeys.reviewEntryButton));
    await tester.pumpAndSettle();
    expect(find.text('Person 3 (unnamed)'), findsOneWidget);
    await _savePng(tester, k, '$outDir/06_multi_payer_review.png');

    // 10: Sync status states showcase (all PR #37 states)
    final kStates = GlobalKey();
    const realUuid = '11111111-1111-4111-8111-111111111111';
    final states = [
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: false, activeWorkspaceId: ''),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: false, activeWorkspaceId: '', isSigningIn: true),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: true, activeWorkspaceId: realUuid, workspaceStatus: WorkspaceInitStatus.loading),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: true, activeWorkspaceId: realUuid, workspaceStatus: WorkspaceInitStatus.creating),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: true, activeWorkspaceId: '', workspaceStatus: WorkspaceInitStatus.needsSelection),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: true, activeWorkspaceId: realUuid, realtimeState: RealtimeConnectionState.connecting),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: true, activeWorkspaceId: realUuid, workspaceStatus: WorkspaceInitStatus.sessionExpired),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: true, activeWorkspaceId: realUuid, workspaceStatus: WorkspaceInitStatus.accessRevoked),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: true, activeWorkspaceId: realUuid, workspaceStatus: WorkspaceInitStatus.failed),
      SyncStatusIndicator.resolveDisplay(const SyncStatus(), isAuthenticated: true, activeWorkspaceId: realUuid),
      SyncStatusIndicator.resolveDisplay(SyncStatus(lastSyncTime: DateTime.now(), lastSyncedWorkspaceId: realUuid), isAuthenticated: true, activeWorkspaceId: realUuid),
    ];
    await tester.pumpWidget(
      RepaintBoundary(
        key: kStates,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            backgroundColor: AppTheme.canvas,
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('PR #37 Cloud Sync States (11/11)', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: Colors.white)),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 12,
                      children: states
                          .map((d) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: d.bgColor,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: d.fgColor.withValues(alpha: 0.45)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(d.icon, size: 15, color: d.fgColor),
                                    const SizedBox(width: 6),
                                    Text(d.label, style: TextStyle(color: d.fgColor, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ))
                          .toList(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _savePng(tester, kStates, '$outDir/10_sync_status_states.png');

    // 11: Small device
    tester.view.physicalSize = const Size(320 * 2, 568 * 2);
    final kSmall = GlobalKey();
    final appSmall = await tester.runAsync(() => _buildApp(key: kSmall, tag: 'small'));
    await tester.pumpWidget(appSmall!);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _savePng(tester, kSmall, '$outDir/11_small_device.png');

    // 12: Large text (1.5x)
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    final kText = GlobalKey();
    final appText = await tester.runAsync(() => _buildApp(key: kText, tag: 'text', textScale: 1.5));
    await tester.pumpWidget(appText!);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _savePng(tester, kText, '$outDir/12_large_text.png');

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
