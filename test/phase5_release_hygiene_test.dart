import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/seed_data.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/import_notes/screenshot_ocr_service.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/add_shared_expense_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/features/workspaces/audit_log_dialog.dart';
import 'package:udhar_book/theme/app_theme.dart';

class _TrackingClient extends http.BaseClient {
  _TrackingClient(this._handler);
  final Future<http.Response> Function(http.Request request) _handler;
  int closeCalls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final res = await _handler(request as http.Request);
    return http.StreamedResponse(
      Stream.value(res.bodyBytes),
      res.statusCode,
      headers: res.headers,
      request: request,
    );
  }

  @override
  void close() {
    closeCalls++;
    super.close();
  }
}

class _MemPeople implements IPersonRepository {
  final List<Person> items = [];
  @override
  Future<List<Person>> getAll() async => List.of(items);
  @override
  Future<Person?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(Person p) async => items.add(p);
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemTxs implements ITransactionRepository {
  final List<LedgerTransaction> items = [];
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async =>
      List.of(items);
  @override
  Future<LedgerTransaction?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(LedgerTransaction t) async => items.add(t);
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemWs implements IWorkspaceRepository {
  final List<Workspace> items = [];
  @override
  Future<List<Workspace>> getAll() async => List.of(items);
  @override
  Future<Workspace?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(Workspace w) async => items.add(w);
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemExps implements ISharedExpenseRepository {
  final List<SharedExpense> items = [];
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async =>
      List.of(items);
  @override
  Future<void> save(SharedExpense e) async => items.add(e);
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemSettlements implements ISettlementRepository {
  final List<Settlement> items = [];
  @override
  Future<List<Settlement>> getAll() async => List.of(items);
  @override
  Future<void> save(Settlement s) async => items.add(s);
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemBudgets implements IBudgetRepository {
  final List<CategoryBudget> items = [];
  @override
  Future<List<CategoryBudget>> getAll({
    String? workspaceId,
    int? month,
    int? year,
  }) async =>
      List.of(items);
  @override
  Future<CategoryBudget?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(CategoryBudget b) async => items.add(b);
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemReminders implements IReminderRepository {
  final List<ScheduledReminder> items = [];
  @override
  Future<List<ScheduledReminder>> getAll() async => List.of(items);
  @override
  Future<List<ScheduledReminder>> getPendingReminders() async => const [];
  @override
  Future<void> save(ScheduledReminder r) async => items.add(r);
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemBills implements IRecurringBillRepository {
  final List<RecurringBill> items = [];
  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async =>
      List.of(items);
  @override
  Future<RecurringBill?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(RecurringBill b) async => items.add(b);
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _NoopTransport implements ISyncTransport {
  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async =>
      {'entities': <String, dynamic>{}, 'max_version': sinceVersion, 'has_more': false};

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async =>
      {'accepted': const [], 'conflicts': const [], 'rolled_back': const []};
}

void main() {
  group('GAP-14: Truthful errors and no fabricated production data', () {
    test('ScreenshotOcrService throws OcrUnavailableException instead of returning sample notes',
        () {
      final ocr = ScreenshotOcrService();
      expect(
        () => ocr.extractTextFromImageBytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A], 'apple_note.png'),
        throwsA(isA<OcrUnavailableException>()),
      );
      expect(
        () => ocr.extractTextFromImageBytes([0x00, 0x01, 0x02], 'keep.png'),
        throwsA(isA<OcrUnavailableException>()),
      );
    });

    test('DisabledLlmGateway returns null without mock drafts', () async {
      const gw = DisabledLlmGateway();
      expect(await gw.parseComplexPrompt('Ali 500 lunch'), isNull);
    });

    testWidgets('AuditLogDialog shows truthful unavailable error offline with no fake Admin Ali entries',
        (tester) async {
      final authService = AuthSessionService(
        apiBaseUrl: 'http://127.0.0.1:1',
      );
      final failingClient = _TrackingClient(
        (_) async => throw http.ClientException('network unreachable'),
      );
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => AuditLogDialog.show(
                  ctx,
                  workspaceId: 'ws-1',
                  workspaceName: 'Test WS',
                  authService: authService,
                  client: failingClient,
                ),
                child: const Text('Open Audit'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Audit'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Admin Ali'), findsNothing);
      expect(find.textContaining('Karachi Biryani'), findsNothing);
      expect(find.textContaining('unavailable'), findsOneWidget);
      expect(failingClient.closeCalls, 0);
    });
  });

  group('GAP-17: Resource disposal & borrowed client safety', () {
    test('SyncEngine.dispose is idempotent and guards closed status stream', () async {
      final engine = SyncEngine(
        queue: InMemorySyncQueue(),
        transport: _NoopTransport(),
        isAuthenticated: () => false,
        getActiveUserId: () => null,
        onApplyPulledEntities: (t, e) async {},
      );
      engine.dispose();
      engine.dispose(); // idempotent
      engine.blockSync(); // must not throw on closed StreamController
      await engine.clearCursors(); // must not throw on closed StreamController
    });

    test('HttpLlmGateway.close does not close borrowed client', () {
      final borrowed = _TrackingClient((_) async => http.Response('{}', 200));
      final gw = HttpLlmGateway(
        endpoint: Uri.parse('https://example.com/llm'),
        client: borrowed,
      );
      gw.close();
      expect(borrowed.closeCalls, 0);
    });

    test('HttpSyncTransport.close does not close borrowed client', () {
      final borrowed = _TrackingClient((_) async => http.Response('{}', 200));
      final transport = HttpSyncTransport(
        baseUrl: 'https://example.com',
        client: borrowed,
      );
      transport.close();
      expect(borrowed.closeCalls, 0);
    });
  });

  group('Client notes: transport errors, SeedData.reset, and theme fallback', () {
    test('HttpSyncTransport distinguishes HTTP 500 from transport failure and never auto-retries push',
        () async {
      var pushCalls = 0;
      final serverErrClient = MockClient((req) async {
        pushCalls++;
        return http.Response('{"error":"boom"}', 503);
      });
      final t1 = HttpSyncTransport(
        baseUrl: 'https://example.com',
        client: serverErrClient,
      );
      await expectLater(
        t1.push(workspaceId: 'ws-1', changes: const []),
        throwsA(
          isA<SyncHttpException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.isServerError, 'isServerError', isTrue),
        ),
      );
      expect(pushCalls, 1);

      final offlineClient = MockClient(
        (_) async => throw const SocketException('No route to host'),
      );
      final t2 = HttpSyncTransport(
        baseUrl: 'https://example.com',
        client: offlineClient,
      );
      await expectLater(
        t2.pull(workspaceId: 'ws-1', sinceVersion: 0),
        throwsA(isA<SyncNetworkException>()),
      );
    });

    test('SeedData.reset clears existing settlements and old budgets safely',
        () async {
      final people = _MemPeople();
      final txs = _MemTxs();
      final ws = _MemWs();
      final exps = _MemExps();
      final settlements = _MemSettlements();
      final budgets = _MemBudgets();
      final reminders = _MemReminders();
      final bills = _MemBills();

      await settlements.save(Settlement(
        id: 'old-settlement',
        fromPersonId: 'p1',
        toPersonId: 'p2',
        amount: Money.fromRupees(500),
      ));
      await budgets.save(CategoryBudget(
        id: 'old-custom-budget',
        category: 'Obsolete',
        month: 1,
        year: 2025,
        limitAmount: Money.fromRupees(1000),
      ));

      await SeedData.reset(
        people: people,
        transactions: txs,
        workspaces: ws,
        expenses: exps,
        settlements: settlements,
        reminders: reminders,
        recurringBills: bills,
        budgets: budgets,
      );

      expect(settlements.items, isEmpty);
      expect(budgets.items.any((b) => b.id == 'old-custom-budget'), isFalse);
      expect(budgets.items, isNotEmpty);
    });

    test('AppTheme.light builds cleanly with font fallback offline', () {
      TestWidgetsFlutterBinding.ensureInitialized();
      final theme = AppTheme.light;
      expect(theme.textTheme.bodyMedium?.fontFamilyFallback, isNotEmpty);
    });
  });

  group('Task 1 financial dialog double-submit and failure recovery', () {
    testWidgets(
        'AddSharedExpenseDialog ignores duplicate taps while saving and keeps input on failure',
        (tester) async {
      final firstGate = Completer<void>();
      var txSaveCalls = 0;
      var failFirst = true;
      final txs = _ControlledTxRepo(onSave: () async {
        txSaveCalls++;
        if (txSaveCalls == 1) {
          await firstGate.future;
          if (failFirst) {
            throw StateError('disk temporarily full');
          }
        }
      });
      final exps = _MemExps();
      final p1 = Person(id: 'p1', name: 'Ali');
      final p2 = Person(id: 'p2', name: 'Usman');
      final ws = Workspace(id: 'ws-1', name: 'Flat', type: WorkspaceType.household);
      var callbackCount = 0;

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: txs),
            Provider<ISharedExpenseRepository>.value(value: exps),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showAddSharedExpenseDialog(
                    ctx,
                    people: [p1, p2],
                    workspaces: [ws],
                    activeWorkspaceName: 'Flat',
                    onExpenseAdded: () => callbackCount++,
                  ),
                  child: const Text('Open Shared'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Shared'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '2500');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Electricity bill');
      await tester.pumpAndSettle();

      // First tap starts saving; rapid second tap must be ignored.
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton), warnIfMissed: false);
      await tester.pump();
      expect(txSaveCalls, 1);

      // Fail first attempt: sheet stays open with button re-enabled and no callback.
      firstGate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Record expense'), findsOneWidget);
      expect(find.textContaining('Could not save shared expense'), findsOneWidget);
      expect(find.textContaining('disk temporarily full'), findsOneWidget);
      expect(callbackCount, 0);
      expect(txs.items, isEmpty);
      expect(exps.items, isEmpty);

      // Retry succeeds once and closes sheet.
      failFirst = false;
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();
      expect(txSaveCalls, 2);
      expect(txs.items, hasLength(1));
      expect(exps.items, hasLength(1));
      expect(callbackCount, 1);
      expect(find.byKey(AddSharedExpenseKeys.sheetRoot), findsNothing);
      // Allow the post-save confirmation toast auto-dismiss timer to complete.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });
}

class _ControlledTxRepo extends _MemTxs {
  _ControlledTxRepo({required this.onSave});
  final Future<void> Function() onSave;

  @override
  Future<void> save(LedgerTransaction t) async {
    await onSave();
    items.add(t);
  }
}
