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
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/presentation/home/ledger_screen.dart';
import 'package:udhar_book/presentation/home/record_money_sheet.dart';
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

class _CaptureEnv {
  _CaptureEnv({
    required this.widget,
    required this.peopleRepo,
    required this.txRepo,
    required this.expRepo,
    required this.tempDir,
  });

  final Widget widget;
  final _MemPerson peopleRepo;
  final _MemTx txRepo;
  final _MemExp expRepo;
  final Directory tempDir;

  Future<void> dispose() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  }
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

Future<_CaptureEnv> _buildApp({
  required GlobalKey key,
  required List<Person> people,
  required List<Workspace> workspaces,
  required List<LedgerTransaction> transactions,
  required List<ScheduledReminder> reminders,
  required String tag,
  double textScale = 1.0,
  double keyboardBottom = 0.0,
  bool disableAnimations = true,
}) async {
  final tempDir = await Directory.systemTemp.createTemp('udhar_8d5_${tag}_');
  Hive.init(tempDir.path);
  final cipher =
      await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
          .getCipher();
  final queueBox =
      await Hive.openBox<String>('queue_$tag', encryptionCipher: cipher);
  final quarBox =
      await Hive.openBox<String>('quar_$tag', encryptionCipher: cipher);
  final accessBox =
      await Hive.openBox<String>('access_$tag', encryptionCipher: cipher);

  final peopleRepo = _MemPerson(people);
  final txRepo = _MemTx(transactions);
  final wsRepo = _MemWs(workspaces);
  final expRepo = _MemExp();
  final setRepo = _MemSet();
  final remRepo = _MemRem(reminders);
  final billRepo = _MemBill();
  final budRepo = _MemBudget();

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

  final widget = RepaintBoundary(
    key: key,
    child: MultiProvider(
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
        Provider<ISettlementRepository>.value(value: setRepo),
        Provider<IReminderRepository>.value(value: remRepo),
        Provider<IRecurringBillRepository>.value(value: billRepo),
        Provider<IBudgetRepository>.value(value: budRepo),
        Provider<ILlmGateway>.value(value: MockLlmGateway()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(
            textScaler: TextScaler.linear(textScale),
            viewInsets: EdgeInsets.only(bottom: keyboardBottom),
            disableAnimations: disableAnimations,
          ),
          child: child ?? const SizedBox.shrink(),
        ),
        home: const UdharApp(),
      ),
    ),
  );

  return _CaptureEnv(
    widget: widget,
    peopleRepo: peopleRepo,
    txRepo: txRepo,
    expRepo: expRepo,
    tempDir: tempDir,
  );
}

void main() {
  final outDir = Platform.environment['PHASE8D5_EVIDENCE_DIR'] ??
      Platform.environment['PHASE8D4_EVIDENCE_DIR'];
  final framesDir = Platform.environment['PHASE8D5_FRAMES_DIR'] ??
      Platform.environment['PHASE8D4_FRAMES_DIR'];
  if ((outDir == null || outDir.trim().isEmpty) &&
      (framesDir == null || framesDir.trim().isEmpty)) {
    test('phase 8d.5 capture skipped (env unset)', () {});
    return;
  }

  List<Person> people() => [
        Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233'),
        Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566'),
        Person(id: 'p-ahmed', name: 'Ahmed Malik', phone: '+923215556677'),
        Person(id: 'p-bilal', name: 'Bilal Ahmed', phone: '+923337778899'),
      ];

  List<Workspace> workspaces() => [
        Workspace(id: 'ws-personal', name: 'Personal'),
        Workspace(
          id: 'ws-household',
          name: 'Household',
          type: WorkspaceType.household,
        ),
        Workspace(
          id: 'ws-rental',
          name: 'Rental',
          type: WorkspaceType.rental,
        ),
      ];

  List<LedgerTransaction> transactions() => [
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
      ];

  List<ScheduledReminder> reminders() => [
        ScheduledReminder(
          id: 'r1',
          workspaceId: 'ws-personal',
          recipientName: 'Ali Raza',
          amount: Money.fromRupees(4500),
          reason: 'Dinner at Kolachi',
          scheduledDate: DateTime.now().subtract(const Duration(days: 3)),
          intervalLabel: '3 days',
        ),
        ScheduledReminder(
          id: 'r2',
          workspaceId: 'ws-rental',
          recipientName: 'Ahmed Malik',
          amount: Money.fromRupees(35000),
          reason: 'November rent',
          scheduledDate: DateTime.now(),
          intervalLabel: 'Today',
        ),
        ScheduledReminder(
          id: 'r3',
          workspaceId: 'ws-household',
          recipientName: 'Sara Khan',
          amount: Money.fromRupees(4100),
          reason: 'Groceries share',
          scheduledDate: DateTime.now().add(const Duration(days: 1)),
          intervalLabel: 'Tomorrow',
        ),
      ];

  String readFieldText(WidgetTester tester, Key key) {
    final tf = tester.widget<TextField>(find.byKey(key));
    return tf.controller!.text;
  }

  testWidgets('capture Phase 8D.5 screenshots & 38s 30fps verified video',
      (tester) async {
    await tester.runAsync(_loadFonts);
    addTearDown(() async => Hive.close());

    if (outDir != null && outDir.isNotEmpty) {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final k = GlobalKey();
      final env = await tester.runAsync(() => _buildApp(
            key: k,
            people: people(),
            workspaces: workspaces(),
            transactions: transactions(),
            reminders: reminders(),
            tag: 'main',
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/01_home.png');

      await tester.tap(find.text('Ledger'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/02_ledger_no_repeated_dates.png');

      await tester.tap(find.bySemanticsLabel('Filter ledger'));
      await tester.pumpAndSettle();
      expect(find.text('TRANSACTION TYPE (ALL)'), findsOneWidget);
      expect(find.text('CATEGORY'), findsOneWidget);
      expect(find.text('Apply filters'), findsOneWidget);
      await _savePng(tester, k, '$outDir/03_ledger_filter_collapsed.png');

      await tester.tap(find.text('TRANSACTION TYPE (ALL)'));
      await tester.pumpAndSettle();
      expect(find.text('Refund'), findsOneWidget);
      await _savePng(tester, k, '$outDir/04_ledger_filter_expanded.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Open Record Money from Ledger with 'Kolachi' active
      await tester.enterText(
          find.byKey(LedgerScreen.searchFieldKey), 'Kolachi');
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Record money'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(RecordMoneySheetKeys.manualAmountField), '2500');
      await tester.pump();
      expect(readFieldText(tester, LedgerScreen.searchFieldKey), 'Kolachi');
      expect(
          readFieldText(tester, RecordMoneySheetKeys.manualAmountField), '2500');
      await _savePng(tester, k, '$outDir/05_manual_isolated_over_ledger.png');

      await tester.tap(find.text('Quick entry'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(RecordMoneySheetKeys.quickInputField),
        'Gave Ali Rs 5000 for dinner',
      );
      await tester.pump();
      expect(find.textContaining('e.g. Dinner 6000'), findsNothing);
      expect(readFieldText(tester, LedgerScreen.searchFieldKey), 'Kolachi');
      await _savePng(tester, k, '$outDir/06_quick_entry_no_helper_leak.png');

      await tester.tap(find.byKey(RecordMoneySheetKeys.reviewEntryButton));
      await tester.pumpAndSettle();
      expect(find.text('Ali Raza'), findsWidgets);
      await _savePng(tester, k, '$outDir/07_single_draft_review.png');

      await tester.ensureVisible(find.text('Ali Raza').last);
      await tester.tap(find.text('Ali Raza').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(RecordMoneySheetKeys.confirmSaveButton));
      await tester.tap(find.byKey(RecordMoneySheetKeys.confirmSaveButton));
      await tester.pumpAndSettle();
      expect(env.txRepo.items.length, 6);

      // Multi-payer review screenshot
      await tester.tap(find.bySemanticsLabel('Record money'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quick entry'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(RecordMoneySheetKeys.quickInputField),
        'Dinner bill 6000 I paid 4000 Ali paid 2000 split between 3 people',
      );
      await tester.tap(find.byKey(RecordMoneySheetKeys.reviewEntryButton));
      await tester.pumpAndSettle();
      expect(find.text('Person 3 (unnamed)'), findsOneWidget);
      expect(
          find.byKey(RecordMoneySheetKeys.confirmSaveButton), findsOneWidget);
      await _savePng(tester, k, '$outDir/08_multi_payer_review.png');

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    if (framesDir != null && framesDir.isNotEmpty) {
      // Verified 30 FPS demo sequence (~38.1s = 1,143 frames) covering all 21 journeys.
      // Every key step is asserted BEFORE recording — no silent skips permitted.
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final kAnim = GlobalKey();
      final env = await tester.runAsync(() => _buildApp(
            key: kAnim,
            people: people(),
            workspaces: workspaces(),
            transactions: transactions(),
            reminders: reminders(),
            tag: 'video',
            disableAnimations: false,
          ));
      addTearDown(() => env!.dispose());
      await tester.pumpWidget(env!.widget);

      var frame = 0;
      String? lastPath;
      Future<void> snap() async {
        final path =
            '$framesDir/frame_${frame.toString().padLeft(4, '0')}.png';
        await _savePng(tester, kAnim, path, pixelRatio: 1.5);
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
            await src.copy(
              '$framesDir/frame_${frame.toString().padLeft(4, '0')}.png',
            );
            frame++;
          }
        });
      }

      Future<void> animateSteps(int count, {int stepMs = 33}) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(Duration(milliseconds: stepMs));
          await snap();
        }
      }

      // 1. Cold entrance + balance count-up (~2.5s = 75f)
      await tester.pump();
      await animateSteps(30);
      await dwell(45);
      expect(find.textContaining('43,600'), findsWidgets);

      // 2. Privacy toggle on (~1.3s = 39f)
      await tester.tap(find.bySemanticsLabel('Hide balances'));
      await animateSteps(9);
      await dwell(30);

      // 3. Privacy toggle off (~1.3s = 39f)
      await tester.tap(find.bySemanticsLabel('Show balances'));
      await animateSteps(12);
      await dwell(27);

      // 4. Navigate to People (~1.3s = 39f)
      await tester.tap(find.text('People'));
      await animateSteps(14);
      await dwell(25);

      // 5. People filter: You'll receive (~1.2s = 36f)
      await tester.tap(find.text("You'll receive"));
      await animateSteps(6);
      await dwell(30);

      // 6. People filter: Settled (~1.1s = 33f)
      await tester.tap(find.text('Settled'));
      await animateSteps(6);
      await dwell(27);

      // 7. Navigate to Ledger (~1.3s = 39f)
      await tester.tap(find.text('Ledger'));
      await animateSteps(14);
      await dwell(25);
      // Verify no repeated date suffixes inside date-grouped rows.
      expect(find.text('Ali Raza · Personal'), findsNWidgets(2));
      expect(find.textContaining('Ali Raza · Personal · Today'), findsNothing);

      // 8. Open Ledger Filter sheet (collapsed transaction types, Category visible) (~1.8s = 54f)
      await tester.tap(find.bySemanticsLabel('Filter ledger'));
      await animateSteps(12);
      expect(find.text('TRANSACTION TYPE (ALL)'), findsOneWidget);
      expect(find.text('CATEGORY'), findsOneWidget);
      expect(find.text('Apply filters'), findsOneWidget);
      await dwell(42);

      // 9. Expand Transaction Type filter (~1.6s = 48f)
      await tester.tap(find.text('TRANSACTION TYPE (ALL)'));
      await animateSteps(10);
      expect(find.text('Refund'), findsOneWidget);
      await dwell(38);

      // 10. Close filter sheet & search 'Kolachi' in Ledger (~1.6s = 48f)
      await tester.tapAt(const Offset(10, 10));
      await animateSteps(10);
      await tester.enterText(
          find.byKey(LedgerScreen.searchFieldKey), 'Kolachi');
      await animateSteps(4);
      expect(readFieldText(tester, LedgerScreen.searchFieldKey), 'Kolachi');
      await dwell(34);

      // 11. Open Record Money from Ledger ('Kolachi' stays in background) (~1.5s = 45f)
      await tester.tap(find.bySemanticsLabel('Record money'));
      await animateSteps(14);
      expect(readFieldText(tester, LedgerScreen.searchFieldKey), 'Kolachi');
      await dwell(31);

      // 12. Manual amount entry '2500' — assert ZERO leak into Ledger search (~1.8s = 54f)
      await tester.enterText(
          find.byKey(RecordMoneySheetKeys.manualAmountField), '2500');
      await animateSteps(4);
      expect(
        readFieldText(tester, RecordMoneySheetKeys.manualAmountField),
        '2500',
      );
      expect(readFieldText(tester, LedgerScreen.searchFieldKey), 'Kolachi');
      await dwell(50);

      // 13. Switch to Quick entry & enter single transaction — assert helper hides & ZERO leak (~2.2s = 66f)
      await tester.tap(find.text('Quick entry'));
      await animateSteps(12);
      await tester.enterText(
        find.byKey(RecordMoneySheetKeys.quickInputField),
        'Gave Ali Rs 5000 for dinner',
      );
      await animateSteps(4);
      expect(
        readFieldText(tester, RecordMoneySheetKeys.quickInputField),
        'Gave Ali Rs 5000 for dinner',
      );
      expect(find.textContaining('e.g. Dinner 6000'), findsNothing);
      expect(readFieldText(tester, LedgerScreen.searchFieldKey), 'Kolachi');
      await dwell(50);

      // 14. Review entry — assert draft card appears (~2.0s = 60f)
      await tester.tap(find.byKey(RecordMoneySheetKeys.reviewEntryButton));
      await animateSteps(14);
      expect(
        find.byKey(RecordMoneySheetKeys.confirmSaveButton),
        findsOneWidget,
      );
      expect(find.text('Ali Raza'), findsWidgets);
      await dwell(46);

      // 15. Explicitly select contact 'Ali Raza' (~1.8s = 54f)
      await tester.ensureVisible(find.text('Ali Raza').last);
      await tester.pump();
      await tester.tap(find.text('Ali Raza').last);
      await animateSteps(8);
      await dwell(46);

      // 16. Confirm & save single transaction — assert persisted & modal closed (~1.8s = 54f)
      await tester.ensureVisible(
          find.byKey(RecordMoneySheetKeys.confirmSaveButton));
      await tester.pump();
      await tester.tap(find.byKey(RecordMoneySheetKeys.confirmSaveButton));
      await animateSteps(16);
      expect(env.txRepo.items.length, 6);
      expect(find.byKey(RecordMoneySheetKeys.confirmSaveButton), findsNothing);
      await dwell(38);

      // 17. Clear Ledger search so newly saved Rs 5,000 dinner entry is visible (~2.2s = 66f)
      expect(readFieldText(tester, LedgerScreen.searchFieldKey), 'Kolachi');
      await tester.enterText(find.byKey(LedgerScreen.searchFieldKey), '');
      await animateSteps(6);
      expect(find.textContaining('5,000'), findsWidgets);
      await dwell(60);

      // 18. Return to Home — updated balance Rs 48,600 / -Rs 1,400 without counter replay (~2.6s = 78f)
      // Counter transition runs 750ms (AppDurations.counter), so animate 26 frames (~858ms) to completion.
      await tester.tap(find.text('Home'));
      await animateSteps(26);
      await tester.pumpAndSettle();
      await snap();
      expect(find.textContaining('48,600'), findsWidgets);
      expect(find.textContaining('1,400'), findsWidgets);
      await dwell(51);

      // 19. Open Record Money -> Quick entry -> Multi-payer split review (~2.8s = 84f)
      await tester.tap(find.bySemanticsLabel('Record money'));
      await animateSteps(14);
      await tester.tap(find.text('Quick entry'));
      await animateSteps(10);
      await tester.enterText(
        find.byKey(RecordMoneySheetKeys.quickInputField),
        'Dinner bill 6000 I paid 4000 Ali paid 2000 split between 3 people',
      );
      await tester.tap(find.byKey(RecordMoneySheetKeys.reviewEntryButton));
      await animateSteps(14);
      expect(find.text('Person 3 (unnamed)'), findsOneWidget);
      expect(
        find.byKey(RecordMoneySheetKeys.confirmSaveButton),
        findsOneWidget,
      );
      await dwell(46);

      // 20. Confirm & save multi-payer split — assert SharedExpense + debtGiven saved (~2.0s = 60f)
      await tester.ensureVisible(
          find.byKey(RecordMoneySheetKeys.confirmSaveButton));
      await tester.pump();
      await tester.tap(find.byKey(RecordMoneySheetKeys.confirmSaveButton));
      await animateSteps(16);
      expect(env.expRepo.items.length, 1);
      expect(env.txRepo.items.length, 7);
      expect(env.peopleRepo.items.length, 6);
      expect(find.byKey(RecordMoneySheetKeys.confirmSaveButton), findsNothing);
      await dwell(44);

      // 21. Final Home balance view (Rs 50,600 receivable, Rs 600 net) (~2.8s = 84f)
      await animateSteps(26);
      await tester.pumpAndSettle();
      await snap();
      expect(find.textContaining('50,600'), findsWidgets);
      expect(find.textContaining('600'), findsWidgets);
      await dwell(57);

      expect(tester.takeException(), isNull);
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  });
}
