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

Future<Widget> _buildApp({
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
  final tempDir = await Directory.systemTemp.createTemp('udhar_8d4_${tag}_');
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

  return RepaintBoundary(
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
}

void main() {
  final outDir = Platform.environment['PHASE8D4_EVIDENCE_DIR'];
  final framesDir = Platform.environment['PHASE8D4_FRAMES_DIR'];
  if ((outDir == null || outDir.trim().isEmpty) &&
      (framesDir == null || framesDir.trim().isEmpty)) {
    test('phase 8d.4 capture skipped (env unset)', () {});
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

  testWidgets('capture Phase 8D.4 screenshots & 22s 30fps video frames',
      (tester) async {
    await tester.runAsync(_loadFonts);
    addTearDown(() async => Hive.close());

    if (outDir != null && outDir.isNotEmpty) {
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final k = GlobalKey();
      final app = await tester.runAsync(() => _buildApp(
            key: k,
            people: people(),
            workspaces: workspaces(),
            transactions: transactions(),
            reminders: reminders(),
            tag: 'main',
          ));
      await tester.pumpWidget(app!);
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/02_home_after.png');

      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -480),
      );
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/03_home_scrolled.png');

      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/07_people.png');

      await tester.tap(find.text('Ledger'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/08_ledger.png');

      await tester.tap(find.bySemanticsLabel('Filter ledger'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/08b_ledger_filter_sheet.png');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/09_more.png');

      await tester.tap(find.text('Reminders').first);
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/10_reminders.png');

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Record money'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/04_record_money_manual.png');

      await tester.tap(find.text('Quick entry'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/05_record_money_quick_entry.png');

      await tester.enterText(
        find.byType(TextField),
        'Gave Ali Rs 5000 for dinner',
      );
      await tester.tap(find.text('Review entry'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/06_quick_entry_review.png');

      await tester.enterText(
        find.byType(TextField),
        'Dinner bill 6000 I paid 4000 Ali paid 2000 split between 3 people',
      );
      await tester.tap(find.text('Review entry'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/06b_multi_payer_review.png');

      // Keyboard visible state on Record money
      final kKb = GlobalKey();
      final appKb = await tester.runAsync(() => _buildApp(
            key: kKb,
            people: people(),
            workspaces: workspaces(),
            transactions: transactions(),
            reminders: reminders(),
            tag: 'kb',
            keyboardBottom: 280,
          ));
      await tester.pumpWidget(appKb!);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Record money'));
      await tester.pumpAndSettle();
      await _savePng(tester, kKb, '$outDir/15_record_money_keyboard.png');

      // Small device (320 x 568)
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      final kSmall = GlobalKey();
      final appSmall = await tester.runAsync(() => _buildApp(
            key: kSmall,
            people: people(),
            workspaces: workspaces(),
            transactions: transactions(),
            reminders: reminders(),
            tag: 'small',
          ));
      await tester.pumpWidget(appSmall!);
      await tester.pumpAndSettle();
      await _savePng(tester, kSmall, '$outDir/13_home_small_device.png');

      // Large text (390 x 844, 1.5x)
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      final kText = GlobalKey();
      final appText = await tester.runAsync(() => _buildApp(
            key: kText,
            people: people(),
            workspaces: workspaces(),
            transactions: transactions(),
            reminders: reminders(),
            tag: 'text',
            textScale: 1.5,
          ));
      await tester.pumpWidget(appText!);
      await tester.pumpAndSettle();
      await _savePng(tester, kText, '$outDir/14_home_large_text.png');

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    if (framesDir != null && framesDir.isNotEmpty) {
      // 30 FPS demo sequence covering all 15 user journeys (~22 seconds = 660 frames).
      // Identical dwell frames are duplicated directly on disk for fast deterministic encoding.
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final kAnim = GlobalKey();
      final appAnim = await tester.runAsync(() => _buildApp(
            key: kAnim,
            people: people(),
            workspaces: workspaces(),
            transactions: transactions(),
            reminders: reminders(),
            tag: 'video',
            disableAnimations: false,
          ));
      await tester.pumpWidget(appAnim!);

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

      // 1-2. Home initial entrance + balance count-up completion (~2.6s)
      await tester.pump();
      await animateSteps(30); // 1.0s entrance + counter
      await dwell(48); // 1.6s dwell

      // 3. Privacy toggle (~1.2s)
      await tester.tap(find.bySemanticsLabel('Hide balances'));
      await animateSteps(6);
      await dwell(30);

      // 4. Privacy restoration (~1.2s)
      await tester.tap(find.bySemanticsLabel('Show balances'));
      await animateSteps(12);
      await dwell(24);

      // 5-6. People navigation + filtering (~3.2s)
      await tester.tap(find.text('People'));
      await animateSteps(14);
      await dwell(26);
      await tester.tap(find.text("You'll receive"));
      await animateSteps(6);
      await dwell(24);
      await tester.tap(find.text('Settled'));
      await animateSteps(6);
      await dwell(20);

      // 7-8. Ledger navigation + filter sheet (~3.0s)
      await tester.tap(find.text('Ledger'));
      await animateSteps(14);
      await dwell(24);
      await tester.tap(find.bySemanticsLabel('Filter ledger'));
      await animateSteps(12);
      await dwell(24);
      await tester.tapAt(const Offset(10, 10));
      await animateSteps(10);

      // 9. Manual entry (~2.0s)
      await tester.tap(find.bySemanticsLabel('Record money'));
      await animateSteps(14);
      await dwell(28);
      await tester.enterText(find.byType(TextField).first, '2500');
      await tester.pump();
      await snap();
      await dwell(18);

      // 10-11. Quick entry parsing + draft review (~2.6s)
      await tester.tap(find.text('Quick entry'));
      await animateSteps(12);
      await tester.enterText(
        find.byType(TextField).first,
        'Gave Ali Rs 5000 for dinner',
      );
      await tester.tap(find.text('Review entry'));
      await animateSteps(12);
      await dwell(34);
      if (find.text('Ali Raza').evaluate().isNotEmpty) {
        await tester.ensureVisible(find.text('Ali Raza').last);
        await tester.pump();
        await tester.tap(find.text('Ali Raza').last);
        await animateSteps(6);
        await dwell(16);
      }

      // 12. Multi-payer transaction review (~2.4s)
      await tester.enterText(
        find.byType(TextField).first,
        'Dinner bill 6000 I paid 4000 Ali paid 2000 split between 3 people',
      );
      await tester.tap(find.text('Review entry'));
      await animateSteps(12);
      await dwell(38);

      // 13-14. Confirm & save isolated multi-payer split + updated balance (~2.0s)
      if (find.text('Confirm & save').evaluate().isNotEmpty) {
        await tester.ensureVisible(find.text('Confirm & save').last);
        await tester.pump();
        await tester.tap(find.text('Confirm & save').last);
      }
      await animateSteps(16);
      await dwell(20);
      if (find.byTooltip('Close').evaluate().isNotEmpty) {
        await tester.tap(find.byTooltip('Close').last);
        await animateSteps(10);
      }
      await dwell(16);

      // 15. Return to Home — smooth balance transition without counter replay through zero (~2.4s)
      await tester.tap(find.text('Home'));
      await animateSteps(18);
      await dwell(54);

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  });
}
