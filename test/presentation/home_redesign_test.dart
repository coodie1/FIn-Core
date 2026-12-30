import 'dart:io';

import 'package:flutter/material.dart';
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
import 'package:udhar_book/presentation/home/floating_nav_bar.dart';
import 'package:udhar_book/presentation/home/home_dashboard_widgets.dart';
import 'package:udhar_book/presentation/home/more_screen.dart';
import 'package:udhar_book/presentation/home/record_money_sheet.dart';
import 'package:udhar_book/presentation/home/reminders_screen.dart';
import 'package:udhar_book/presentation/home/shared_ui.dart';
import 'package:udhar_book/presentation/udhar_app.dart';
import 'package:udhar_book/theme/app_theme.dart';

class _FakePersonRepo implements IPersonRepository {
  _FakePersonRepo(List<Person> seed) : items = List.of(seed);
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

class _FakeTxRepo implements ITransactionRepository {
  final List<LedgerTransaction> items = [];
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

class _FakeExpRepo implements ISharedExpenseRepository {
  final List<SharedExpense> items = [];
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

class _TestHarness {
  _TestHarness({
    required this.tempDir,
    required this.peopleRepo,
    required this.txRepo,
    required this.wsRepo,
    required this.expRepo,
    required this.setRepo,
    required this.remRepo,
    required this.billRepo,
    required this.budRepo,
    required this.syncQueue,
    required this.syncEngine,
    required this.authService,
    required this.accessCtrl,
    required this.securityManager,
  });

  final Directory tempDir;
  final HivePersonRepository peopleRepo;
  final HiveTransactionRepository txRepo;
  final HiveWorkspaceRepository wsRepo;
  final HiveSharedExpenseRepository expRepo;
  final HiveSettlementRepository setRepo;
  final HiveReminderRepository remRepo;
  final HiveRecurringBillRepository billRepo;
  final HiveBudgetRepository budRepo;
  final HiveSyncQueue syncQueue;
  final SyncEngine syncEngine;
  final AuthSessionService authService;
  final WorkspaceAccessController accessCtrl;
  final SessionSecurityManager securityManager;

  static Future<_TestHarness> create({bool seedSample = true}) async {
    final tempDir = await Directory.systemTemp.createTemp('udhar_home_test_');
    Hive.init(tempDir.path);
    final cipher =
        await HiveEncryptionService(keyStore: InMemorySecureKeyStore())
            .getCipher();
    final peopleBox =
        await Hive.openBox<String>('people_v1', encryptionCipher: cipher);
    final txBox =
        await Hive.openBox<String>('transactions_v1', encryptionCipher: cipher);
    final wsBox =
        await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher);
    final expBox = await Hive.openBox<String>('shared_expenses_v1',
        encryptionCipher: cipher);
    final setBox =
        await Hive.openBox<String>('settlements_v1', encryptionCipher: cipher);
    final remBox =
        await Hive.openBox<String>('reminders_v1', encryptionCipher: cipher);
    final billBox = await Hive.openBox<String>('recurring_bills_v1',
        encryptionCipher: cipher);
    final budBox =
        await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher);
    final queueBox =
        await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
    final quarBox = await Hive.openBox<String>(
      HiveSyncQueue.defaultQuarantineBoxName,
      encryptionCipher: cipher,
    );
    final accessBox = await Hive.openBox<String>(
      HiveWorkspaceAccessStore.defaultBoxName,
      encryptionCipher: cipher,
    );

    final peopleRepo = HivePersonRepository(peopleBox);
    final txRepo = HiveTransactionRepository(txBox);
    final wsRepo = HiveWorkspaceRepository(wsBox);
    final expRepo = HiveSharedExpenseRepository(expBox);
    final setRepo = HiveSettlementRepository(setBox);
    final remRepo = HiveReminderRepository(remBox);
    final billRepo = HiveRecurringBillRepository(billBox);
    final budRepo = HiveBudgetRepository(budBox);

    if (seedSample) {
      final ali = Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233');
      final sara =
          Person(id: 'p-sara', name: 'Sara Khan', phone: '+923004445566');
      final bilal =
          Person(id: 'p-bilal', name: 'Bilal Ahmed', phone: '+923215556677');
      await peopleRepo.save(ali);
      await peopleRepo.save(sara);
      await peopleRepo.save(bilal);

      final personalWs = Workspace(id: 'ws-personal', name: 'Personal');
      final rentalWs = Workspace(
        id: 'ws-rental',
        name: 'Rental',
        type: WorkspaceType.rental,
      );
      await wsRepo.save(personalWs);
      await wsRepo.save(rentalWs);

      await txRepo.save(
        LedgerTransaction(
          id: 't1',
          workspaceId: 'ws-personal',
          type: TransactionType.debtGiven,
          description: 'Dinner bill',
          amount: Money.fromRupees(39500),
          date: DateTime(2026, 12, 29, 14, 0),
          category: 'Dining',
          parties: [
            TransactionParty(
              personId: 'p-ali',
              role: PartyRole.recipient,
              amount: Money.fromRupees(39500),
            ),
          ],
        ),
      );
      await txRepo.save(
        LedgerTransaction(
          id: 't2',
          workspaceId: 'ws-rental',
          type: TransactionType.debtReceived,
          description: 'Electricity deposit',
          amount: Money.fromRupees(15000),
          date: DateTime(2026, 12, 28, 10, 0),
          category: 'Utilities',
          parties: [
            TransactionParty(
              personId: 'p-sara',
              role: PartyRole.payer,
              amount: Money.fromRupees(15000),
            ),
          ],
        ),
      );
      await remRepo.save(
        ScheduledReminder(
          id: 'r1',
          workspaceId: 'ws-personal',
          recipientName: 'Ali Raza',
          amount: Money.fromRupees(4200),
          reason: 'Dinner share',
          scheduledDate: DateTime.now().subtract(const Duration(days: 3)),
          intervalLabel: '3 days',
        ),
      );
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

    return _TestHarness(
      tempDir: tempDir,
      peopleRepo: peopleRepo,
      txRepo: txRepo,
      wsRepo: wsRepo,
      expRepo: expRepo,
      setRepo: setRepo,
      remRepo: remRepo,
      billRepo: billRepo,
      budRepo: budRepo,
      syncQueue: syncQueue,
      syncEngine: syncEngine,
      authService: authService,
      accessCtrl: accessCtrl,
      securityManager: securityManager,
    );
  }

  Widget wrap(
    Widget child, {
    double textScale = 1.0,
    bool disableAnimations = true,
  }) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthSessionService>.value(value: authService),
        ChangeNotifierProvider<WorkspaceAccessController>.value(
            value: accessCtrl),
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
        theme: AppTheme.darkTheme,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    );
  }

  Future<void> dispose() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  }
}

void main() {
  group('Shared UI helpers', () {
    test('avatarInitials handles multi-word, single-word, whitespace, Unicode',
        () {
      expect(avatarInitials('Ali Raza'), 'AR');
      expect(avatarInitials('  Sara   Khan  '), 'SK');
      expect(avatarInitials('Ahmed'), 'A');
      expect(avatarInitials('Muhammad Ali Jinnah'), 'MJ');
      expect(avatarInitials(''), '?');
      expect(avatarInitials('Élodie Noël'), 'ÉN');
    });

    test('findContactSuggestions resolves exact vs ambiguous partial matches',
        () {
      final people = [
        Person(id: '1', name: 'Ali Raza'),
        Person(id: '2', name: 'Ali Khan'),
        Person(id: '3', name: 'Sara Ahmed'),
      ];

      final exact = findContactSuggestions('ali raza', people);
      expect(exact.exactMatch?.id, '1');
      expect(exact.suggestions, isEmpty);

      final ambiguous = findContactSuggestions('Ali', people);
      expect(ambiguous.exactMatch, isNull);
      expect(ambiguous.suggestions.map((p) => p.id), ['1', '2']);

      final singlePartial = findContactSuggestions('Sara', people);
      expect(singlePartial.exactMatch, isNull);
      expect(singlePartial.suggestions.single.id, '3');
    });
  });

  testWidgets('removes promotional clutter and renders exact new hierarchy',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    expect(find.text('FINANCIAL CLARITY'), findsNothing);
    expect(find.text('ZERO AWKWARDNESS'), findsNothing);
    expect(find.text('DRAFT FIRST'), findsNothing);
    expect(find.text('Smart Assistant'), findsNothing);
    expect(find.text('Dispatch Bot Notice'), findsNothing);
    expect(find.textContaining('Automated Bot Reminders'), findsNothing);
    expect(find.textContaining('Every rupee accounted for'), findsNothing);
    expect(find.text('View reminder'), findsNothing); // Replaced by chevron

    expect(find.text('Net balance'), findsOneWidget);
    expect(find.text("You'll receive"), findsOneWidget);
    expect(find.text("You'll pay"), findsOneWidget);
    expect(find.text('Gave'), findsOneWidget);
    expect(find.text('Received'), findsOneWidget);
    expect(find.text('Split bill'), findsOneWidget);
    expect(find.text('Reminders'), findsOneWidget);
    expect(find.text('Recent activity'), findsOneWidget);
    expect(find.text('Upcoming payments'), findsOneWidget);
    expect(find.text('3 days overdue'), findsOneWidget);

    // 2-letter initials avatars
    expect(find.text('AR'), findsOneWidget);
    expect(find.text('SK'), findsOneWidget);

    expect(find.textContaining('24,500'), findsOneWidget);
    expect(find.text('Rs 39,500'), findsWidgets);
    expect(find.text('Rs 15,000'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('privacy toggle conceals net balance, receive, pay, and rows',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Hide balances'));
    await tester.pumpAndSettle();

    expect(find.text('Rs ••••••'), findsOneWidget);
    expect(find.text('••••'), findsWidgets);
    expect(find.textContaining('24,500'), findsNothing);
    expect(find.text('Rs 39,500'), findsNothing);
    expect(find.text('Rs 15,000'), findsNothing);
  });

  testWidgets('returning to Home from People does not replay balance through zero',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h!.wrap(const UdharApp(), disableAnimations: false));
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 80)));
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('24,500'), findsOneWidget);

    await tester.tap(find.text('People'));
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('Home'));
    await tester.pump(const Duration(milliseconds: 50));

    // Must immediately reflect the cached authoritative balance — never 0.
    // (During the crossfade, outgoing and incoming snapshots may both render it.)
    expect(find.textContaining('24,500'), findsWidgets);
    expect(find.text('Rs 0'), findsNothing);
  });

  testWidgets('People screen filters contacts and hides phone from default row',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();

    expect(find.text('Ali Raza'), findsOneWidget);
    expect(find.text('Sara Khan'), findsOneWidget);
    expect(find.text('Bilal Ahmed'), findsOneWidget);
    // Phone numbers stay inside contact details sheet, not default rows.
    expect(find.text('+923001112233'), findsNothing);

    await tester.tap(find.text("You'll receive"));
    await tester.pumpAndSettle();
    expect(find.text('Ali Raza'), findsOneWidget);
    expect(find.text('Sara Khan'), findsNothing);

    await tester.tap(find.text('Settled'));
    await tester.pumpAndSettle();
    expect(find.text('Bilal Ahmed'), findsOneWidget);
    expect(find.text('Ali Raza'), findsNothing);
  });

  testWidgets('Ledger screen uses compact header, filter sheet, and overflow export',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ledger'));
    await tester.pumpAndSettle();

    expect(find.text('Ledger'), findsWidgets);
    expect(find.text('Import Keep / Notes'), findsNothing);
    expect(find.text('Transaction ledger'), findsNothing);

    // Overflow exposes Export Statement / CSV
    await tester.tap(find.byTooltip('Ledger options'));
    await tester.pumpAndSettle();
    expect(find.text('Export Statement / CSV'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Filter sheet opens cleanly
    await tester.tap(find.bySemanticsLabel('Filter ledger'));
    await tester.pumpAndSettle();
    expect(find.text('Filter ledger'), findsOneWidget);
    expect(find.text('DATE RANGE'), findsOneWidget);
    expect(find.text('TRANSACTION TYPE (ALL)'), findsOneWidget);
    expect(find.text('CATEGORY'), findsOneWidget);
    final ex = tester.takeException();
    if (ex != null) {
      debugPrint('LEDGER_EX: $ex');
    }
    expect(ex, isNull);
  });

  testWidgets('Quick entry suggests partial contacts without silent auto-binding',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());
    final people = await tester.runAsync(() => h!.peopleRepo.getAll());
    final wss = await tester.runAsync(() => h!.wsRepo.getAll());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      h!.wrap(
        Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => showRecordMoneySheet(
                  ctx,
                  people: people!,
                  workspaces: wss!,
                  activeWorkspaceName: 'All workspaces',
                  initialMode: RecordMoneyMode.quick,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'Gave Ali Rs 5000 for dinner',
    );
    await tester.tap(find.text('Review entry'));
    await tester.pumpAndSettle();

    expect(find.text('Did you mean:'), findsOneWidget);
    expect(find.text('Ali Raza'), findsOneWidget);

    // Must not allow silent save before explicit contact confirmation.
    final btnBefore =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm & save'));
    expect(btnBefore.onPressed, isNull);

    // Tap explicit suggestion chip.
    await tester.tap(find.text('Ali Raza'));
    await tester.pumpAndSettle();

    final btnAfter =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm & save'));
    expect(btnAfter.onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Quick entry restores multi-payer split breakdown & saves SharedExpense + debts',
      (tester) async {
    final pRepo = _FakePersonRepo([
      Person(id: 'p-ali', name: 'Ali Raza', phone: '+923001112233'),
    ]);
    final tRepo = _FakeTxRepo();
    final eRepo = _FakeExpRepo();
    final ws = Workspace(id: 'ws-personal', name: 'Personal');

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<IPersonRepository>.value(value: pRepo),
          Provider<ITransactionRepository>.value(value: tRepo),
          Provider<ISharedExpenseRepository>.value(value: eRepo),
          Provider<ILlmGateway>.value(value: MockLlmGateway()),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showRecordMoneySheet(
                    ctx,
                    people: pRepo.items,
                    workspaces: [ws],
                    activeWorkspaceName: 'Personal',
                    initialMode: RecordMoneyMode.quick,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'Dinner bill 6000 I paid 4000 Ali paid 2000 split between 3 people',
    );
    await tester.tap(find.text('Review entry'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Split breakdown'), findsOneWidget);
    expect(find.text('People sharing'), findsOneWidget);

    await tester.ensureVisible(find.text('Confirm & save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm & save'));
    await tester.pumpAndSettle();

    expect(eRepo.items, hasLength(1));
    expect(eRepo.items.single.totalAmount.paisa, 600000);
    expect(eRepo.items.single.participants, hasLength(3));
    expect(tRepo.items, hasLength(1));
    expect(tRepo.items.single.type, TransactionType.debtGiven);
    expect(tRepo.items.single.amount.paisa, 200000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MoreScreen final item is scrollable and tappable above floating nav',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();

    for (var i = 0; i < 6; i++) {
      if (find.text('Security & audit trail').evaluate().isNotEmpty) break;
      await tester.drag(find.byType(ListView).first, const Offset(0, -350));
      await tester.pumpAndSettle();
    }
    expect(find.text('Security & audit trail'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('zero RenderFlex overflow across 6 viewports and 4 text scales',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());

    const sizes = <Size>[
      Size(320, 568),
      Size(360, 800),
      Size(390, 844),
      Size(412, 915),
      Size(430, 932),
      Size(600, 960),
    ];
    const scales = <double>[1.0, 1.3, 1.5, 2.0];

    for (final size in sizes) {
      for (final scale in scales) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(h!.wrap(const UdharApp(), textScale: scale));
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow or exception at $size with textScale=$scale',
        );
      }
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('empty Home shows concise empty state and hides Upcoming payments',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create(seedSample: false));
    addTearDown(() => h!.dispose());

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(h!.wrap(const UdharApp()));
    await tester.pumpAndSettle();

    expect(find.text('No transactions yet'), findsOneWidget);
    expect(find.text('Upcoming payments'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RemindersScreen uses clear manual wording and overflow menu',
      (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());
    final rems = await tester.runAsync(() => h!.remRepo.getAll());
    final people = await tester.runAsync(() => h!.peopleRepo.getAll());

    await tester.pumpWidget(
      h!.wrap(
        Scaffold(
          body: RemindersScreen(
            reminders: rems!,
            people: people!,
            wide: false,
            onScheduleNew: () {},
            onSendReminder: (_) {},
            onDispatchReminder: (_) {},
          ),
          bottomNavigationBar: FloatingNavigationBar(
            selectedIndex: 0,
            onSelect: (_) {},
            onAddTap: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Draft message'), findsOneWidget);
    expect(find.text('Mark & send notice'), findsNothing);
    expect(find.text('DUE & OVERDUE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('HomeHeader greeting and UpcomingPayments relative labels are accurate',
      () {
    expect(HomeHeader.greetingForHour(8), 'Good morning');
    expect(HomeHeader.greetingForHour(14), 'Good afternoon');
    expect(HomeHeader.greetingForHour(20), 'Good evening');

    final ref = DateTime(2026, 12, 29);
    expect(
      UpcomingPaymentsSection.relativeDueLabel(DateTime(2026, 12, 29), ref),
      'Due today',
    );
    expect(
      UpcomingPaymentsSection.relativeDueLabel(DateTime(2026, 12, 30), ref),
      'Due tomorrow',
    );
    expect(
      UpcomingPaymentsSection.relativeDueLabel(DateTime(2026, 12, 26), ref),
      '3 days overdue',
    );
  });

  testWidgets('MoreScreen renders cleanly', (tester) async {
    final h = await tester.runAsync(() => _TestHarness.create());
    addTearDown(() => h!.dispose());

    await tester.pumpWidget(
      h!.wrap(
        Scaffold(
          body: MoreScreen(
            wide: false,
            activeWorkspaceName: 'All workspaces',
            isAuthenticated: false,
            backupSupported: false,
            hasSelectedWorkspace: false,
            dueRemindersCount: 1,
            onOpenSharedExpenses: () {},
            onOpenRecurringBills: () {},
            onOpenBudgets: () {},
            onOpenReminders: () {},
            onOpenSettlements: () {},
            onOpenAnalytics: () {},
            onOpenStatements: () {},
            onOpenImportNotes: () {},
            onOpenRentalReceipt: () {},
            onManageWorkspaces: () {},
            onInviteMember: () {},
            onManageMembers: () {},
            onJoinWorkspace: () {},
            onOpenProfile: () {},
            onOpenAuditTrail: () {},
            onOpenSyncStatus: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('MONEY MANAGEMENT'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('ACCOUNT'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('ACCOUNT'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
