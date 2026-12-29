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
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/presentation/udhar_app.dart';
import 'package:udhar_book/theme/app_theme.dart';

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
  bool disableAnimations = true,
}) async {
  final tempDir = await Directory.systemTemp.createTemp('udhar_8d3_${tag}_');
  Hive.init(tempDir.path);
  final cipher =
      await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
          .getCipher();
  final peopleBox =
      await Hive.openBox<String>('people_$tag', encryptionCipher: cipher);
  final txBox =
      await Hive.openBox<String>('tx_$tag', encryptionCipher: cipher);
  final wsBox =
      await Hive.openBox<String>('ws_$tag', encryptionCipher: cipher);
  final expBox =
      await Hive.openBox<String>('exp_$tag', encryptionCipher: cipher);
  final setBox =
      await Hive.openBox<String>('set_$tag', encryptionCipher: cipher);
  final remBox =
      await Hive.openBox<String>('rem_$tag', encryptionCipher: cipher);
  final billBox =
      await Hive.openBox<String>('bill_$tag', encryptionCipher: cipher);
  final budBox =
      await Hive.openBox<String>('bud_$tag', encryptionCipher: cipher);
  final queueBox =
      await Hive.openBox<String>('queue_$tag', encryptionCipher: cipher);
  final quarBox =
      await Hive.openBox<String>('quar_$tag', encryptionCipher: cipher);
  final accessBox =
      await Hive.openBox<String>('access_$tag', encryptionCipher: cipher);

  final peopleRepo = HivePersonRepository(peopleBox);
  final txRepo = HiveTransactionRepository(txBox);
  final wsRepo = HiveWorkspaceRepository(wsBox);
  final expRepo = HiveSharedExpenseRepository(expBox);
  final setRepo = HiveSettlementRepository(setBox);
  final remRepo = HiveReminderRepository(remBox);
  final billRepo = HiveRecurringBillRepository(billBox);
  final budRepo = HiveBudgetRepository(budBox);

  for (final p in people) {
    await peopleRepo.save(p);
  }
  for (final w in workspaces) {
    await wsRepo.save(w);
  }
  for (final t in transactions) {
    await txRepo.save(t);
  }
  for (final r in reminders) {
    await remRepo.save(r);
  }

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
    userBoxes: [
      peopleBox,
      txBox,
      wsBox,
      expBox,
      setBox,
      remBox,
      billBox,
      budBox,
    ],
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
  final outDir = Platform.environment['HOME_REDESIGN_EVIDENCE_DIR'];
  final framesDir = Platform.environment['HOME_REDESIGN_FRAMES_DIR'];
  if ((outDir == null || outDir.trim().isEmpty) &&
      (framesDir == null || framesDir.trim().isEmpty)) {
    test('home redesign capture skipped (env unset)', () {});
    return;
  }

  List<Person> people() => [
        Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233'),
        Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566'),
        Person(id: 'p-ahmed', name: 'Ahmed Malik', phone: '+923215556677'),
        Person(id: 'p-zain', name: 'Zainab Tariq', phone: '+923337778899'),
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
          date: DateTime.now().subtract(const Duration(days: 6)),
          parties: [
            TransactionParty(
              personId: 'p-zain',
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

  testWidgets('capture Phase 8D.3 screenshots & motion frames', (tester) async {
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
        const Offset(0, -520),
      );
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/03_home_scrolled.png');

      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/07_people.png');

      await tester.tap(find.text('Ledger'));
      await tester.pumpAndSettle();
      await _savePng(tester, k, '$outDir/08_ledger.png');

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

      // Empty
      final kEmpty = GlobalKey();
      final appEmpty = await tester.runAsync(() => _buildApp(
            key: kEmpty,
            people: [],
            workspaces: workspaces(),
            transactions: [],
            reminders: [],
            tag: 'empty',
          ));
      await tester.pumpWidget(appEmpty!);
      await tester.pumpAndSettle();
      await _savePng(tester, kEmpty, '$outDir/11_home_empty.png');

      // Large balance
      final kLarge = GlobalKey();
      final appLarge = await tester.runAsync(() => _buildApp(
            key: kLarge,
            people: people(),
            workspaces: workspaces(),
            transactions: [
              LedgerTransaction(
                id: 'tb1',
                workspaceId: 'ws-personal',
                type: TransactionType.debtGiven,
                description: 'Commercial warehouse advance',
                amount: Money.fromPaisa(12548925075),
                date: DateTime.now(),
                parties: [
                  TransactionParty(
                    personId: 'p-ali',
                    role: PartyRole.recipient,
                    amount: Money.fromPaisa(12548925075),
                  ),
                ],
              ),
              LedgerTransaction(
                id: 'tb2',
                workspaceId: 'ws-personal',
                type: TransactionType.debtReceived,
                description: 'Equipment supplier payable',
                amount: Money.fromPaisa(342100050),
                date: DateTime.now().subtract(const Duration(days: 1)),
                parties: [
                  TransactionParty(
                    personId: 'p-sara',
                    role: PartyRole.payer,
                    amount: Money.fromPaisa(342100050),
                  ),
                ],
              ),
            ],
            reminders: reminders(),
            tag: 'large',
          ));
      await tester.pumpWidget(appLarge!);
      await tester.pumpAndSettle();
      await _savePng(tester, kLarge, '$outDir/12_home_large_balance.png');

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
      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;

      final kAnim = GlobalKey();
      final appAnim = await tester.runAsync(() => _buildApp(
            key: kAnim,
            people: people(),
            workspaces: workspaces(),
            transactions: transactions(),
            reminders: reminders(),
            tag: 'anim',
            disableAnimations: false,
          ));
      await tester.pumpWidget(appAnim!);

      var frame = 0;
      Future<void> snap() async {
        await _savePng(
          tester,
          kAnim,
          '$framesDir/frame_${frame.toString().padLeft(4, '0')}.png',
          pixelRatio: 2.0,
        );
        frame++;
      }

      await tester.pump();
      for (var i = 0; i < 28; i++) {
        await snap();
        await tester.pump(const Duration(milliseconds: 40));
      }

      await tester.tap(find.bySemanticsLabel('Record money'));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        await snap();
      }

      await tester.tap(find.text('Quick entry'));
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        await snap();
      }

      await tester.tap(find.byTooltip('Close'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        await snap();
      }

      await tester.tap(find.text('Reminders').first);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        await snap();
      }

      await tester.tap(find.text('More'));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        await snap();
      }

      await tester.tap(find.text('Home'));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        await snap();
      }

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }
  });
}
