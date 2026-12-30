import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/security/encryption_service.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/security/workspace_access_controller.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/data/seed_data.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/presentation/udhar_app.dart';
import 'package:udhar_book/theme/app_theme.dart';

Future<void> _loadFonts({required bool preferManrope}) async {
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
    if (loadedAny) {
      await loader.load();
    }
  }

  if (preferManrope) {
    final manropeFile = File('assets/fonts/Manrope.ttf');
    if (manropeFile.existsSync()) {
      await loadFamily('Manrope', ['assets/fonts/Manrope.ttf']);
    }
  }

  final segoePaths = [
    r'C:\Windows\Fonts\segoeuil.ttf',
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\segoeuisl.ttf',
    r'C:\Windows\Fonts\segoeuib.ttf',
  ];
  await loadFamily('Roboto', segoePaths);
  await loadFamily('Inter', segoePaths);
  await loadFamily('Segoe UI', segoePaths);
  final activeFont = File('assets/fonts/Manrope.ttf').existsSync()
      ? 'Manrope'
      : 'Segoe UI';
  await loadFamily('FlutterTest', segoePaths);
  await loadFamily(
    activeFont,
    File('assets/fonts/Manrope.ttf').existsSync()
        ? ['assets/fonts/Manrope.ttf']
        : segoePaths,
  );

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
  GlobalKey boundaryKey,
  String outPath,
) async {
  // Let animations settle briefly without hanging on repeating controllers.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  final boundary =
      boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = boundary.toImageSync(pixelRatio: 2.0);
  final byteData = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  image.dispose();
  if (byteData == null) {
    throw StateError('Failed to encode PNG bytes for $outPath');
  }
  await tester.runAsync(
    () => File(outPath).writeAsBytes(byteData.buffer.asUint8List(), flush: true),
  );
}

void main() {
  final outputDir = Platform.environment['THEME_PREVIEW_DIR'];
  if (outputDir == null || outputDir.trim().isEmpty) {
    test('theme preview capture skipped (THEME_PREVIEW_DIR unset)', () {});
    return;
  }

  testWidgets('capture real Flutter theme preview screenshots', (tester) async {
    await tester.runAsync(() async {
      await Directory(outputDir).create(recursive: true);
      await _loadFonts(preferManrope: File('assets/fonts/Manrope-Regular.ttf').existsSync());
    });

    final tempDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('udhar_theme_preview_'),
    );
    addTearDown(() async {
      await Hive.close();
      if (tempDir != null && await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    late Box<String> peopleBox;
    late Box<String> txBox;
    late Box<String> wsBox;
    late Box<String> expBox;
    late Box<String> setBox;
    late Box<String> remBox;
    late Box<String> billBox;
    late Box<String> budBox;
    late Box<String> queueBox;
    late Box<String> quarBox;
    late Box<String> accessBox;

    await tester.runAsync(() async {
      Hive.init(tempDir!.path);
      final cipher =
          await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
              .getCipher();
      peopleBox = await Hive.openBox<String>('people_v1', encryptionCipher: cipher);
      txBox = await Hive.openBox<String>('transactions_v1', encryptionCipher: cipher);
      wsBox = await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher);
      expBox = await Hive.openBox<String>('shared_expenses_v1', encryptionCipher: cipher);
      setBox = await Hive.openBox<String>('settlements_v1', encryptionCipher: cipher);
      remBox = await Hive.openBox<String>('reminders_v1', encryptionCipher: cipher);
      billBox = await Hive.openBox<String>('recurring_bills_v1', encryptionCipher: cipher);
      budBox = await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher);
      queueBox = await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      quarBox = await Hive.openBox<String>(HiveSyncQueue.defaultQuarantineBoxName, encryptionCipher: cipher);
      accessBox = await Hive.openBox<String>(HiveWorkspaceAccessStore.defaultBoxName, encryptionCipher: cipher);

      await SeedData.load(
        people: HivePersonRepository(peopleBox),
        transactions: HiveTransactionRepository(txBox),
        workspaces: HiveWorkspaceRepository(wsBox),
        expenses: HiveSharedExpenseRepository(expBox),
        reminders: HiveReminderRepository(remBox),
        recurringBills: HiveRecurringBillRepository(billBox),
        budgets: HiveBudgetRepository(budBox),
      );
    });

    final peopleRepo = HivePersonRepository(peopleBox);
    final txRepo = HiveTransactionRepository(txBox);
    final wsRepo = HiveWorkspaceRepository(wsBox);
    final expRepo = HiveSharedExpenseRepository(expBox);
    final setRepo = HiveSettlementRepository(setBox);
    final remRepo = HiveReminderRepository(remBox);
    final billRepo = HiveRecurringBillRepository(billBox);
    final budRepo = HiveBudgetRepository(budBox);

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
    final securityManager = SessionSecurityManager(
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

    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthSessionService>.value(value: authService),
            ChangeNotifierProvider<WorkspaceAccessController>.value(value: accessCtrl),
            Provider<SessionSecurityManager>.value(value: securityManager),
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
            title: 'Udhar Book',
            theme: AppTheme.light.copyWith(
              textTheme: AppTheme.light.textTheme.apply(
                fontFamily: File('assets/fonts/Manrope.ttf').existsSync()
                    ? 'Manrope'
                    : 'Segoe UI',
              ),
            ),
            home: const UdharApp(),
          ),
        ),
      ),
    );

    // 1. Dashboard (Home)
    await _savePng(tester, boundaryKey, '$outputDir\\dashboard.png');

    // 2. Record Money (Smart Assistant + Draft Transaction Review)
    final recordBtn = find.text('Record money');
    if (recordBtn.evaluate().isNotEmpty) {
      await tester.ensureVisible(recordBtn.first);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(recordBtn.first, warnIfMissed: false);
      await _savePng(tester, boundaryKey, '$outputDir\\record_money.png');
    }

    // 3. Authentication modal
    final authIcon = find.text('U');
    if (authIcon.evaluate().isNotEmpty) {
      await tester.tap(authIcon.last, warnIfMissed: false);
      await _savePng(tester, boundaryKey, '$outputDir\\authentication.png');
      await tester.binding.handlePopRoute();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
    }

    // 4. Settings popup menu
    final settingsBtn = find.byIcon(Icons.settings_outlined);
    if (settingsBtn.evaluate().isNotEmpty) {
      await tester.tap(settingsBtn.last, warnIfMissed: false);
      await _savePng(tester, boundaryKey, '$outputDir\\settings.png');
      await tester.tapAt(const Offset(20, 20));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
    }

    // 5. Contacts (People tab) — exact descendant inside bottom nav BackdropFilter
    final navFilter = find.byType(BackdropFilter);
    final peopleNav = find.descendant(
      of: navFilter,
      matching: find.byIcon(Icons.people_outline),
    );
    if (peopleNav.evaluate().isNotEmpty) {
      await tester.tap(peopleNav.last, warnIfMissed: false);
      await _savePng(tester, boundaryKey, '$outputDir\\contacts.png');
    }

    // 6. Ledger tab
    final ledgerNav = find.descendant(
      of: navFilter,
      matching: find.byIcon(Icons.receipt_long_outlined),
    );
    if (ledgerNav.evaluate().isNotEmpty) {
      await tester.tap(ledgerNav.last, warnIfMissed: false);
      await _savePng(tester, boundaryKey, '$outputDir\\ledger.png');
    }

    // 7. Splits / Shared Expenses tab
    final splitsNav = find.descendant(
      of: navFilter,
      matching: find.byIcon(Icons.call_split_outlined),
    );
    if (splitsNav.evaluate().isNotEmpty) {
      await tester.tap(splitsNav.last, warnIfMissed: false);
      await _savePng(tester, boundaryKey, '$outputDir\\splits.png');
    }

    syncEngine.dispose();
  });
}
