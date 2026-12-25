import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hybrid_repositories.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_analytics_engine.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_dedup.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/features/statements/statement_builder_service.dart';
import 'package:udhar_book/features/statements/statement_models.dart';
import 'package:udhar_book/presentation/udhar_app.dart';

class _MemTxRepo implements ITransactionRepository {
  final List<LedgerTransaction> items = [];
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((e) => e.workspaceId == workspaceId).toList();
  @override
  Future<LedgerTransaction?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(LedgerTransaction transaction) async {
    items.removeWhere((e) => e.id == transaction.id);
    items.add(transaction);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemExpRepo implements ISharedExpenseRepository {
  final List<SharedExpense> items = [];
  bool failSave = false;
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((e) => e.workspaceId == workspaceId).toList();
  @override
  Future<void> save(SharedExpense expense) async {
    if (failSave) throw StateError('Simulated shared expense save failure');
    items.removeWhere((e) => e.id == expense.id);
    items.add(expense);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemPersonRepo implements IPersonRepository {
  final List<Person> items = [];
  @override
  Future<List<Person>> getAll() async => List.of(items);
  @override
  Future<Person?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(Person person) async {
    items.removeWhere((e) => e.id == person.id);
    items.add(person);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemWorkspaceRepo implements IWorkspaceRepository {
  final List<Workspace> items = [];
  @override
  Future<List<Workspace>> getAll() async => List.of(items);
  @override
  Future<Workspace?> getById(String id) async =>
      items.where((e) => e.id == id).firstOrNull;
  @override
  Future<void> save(Workspace workspace) async {
    items.removeWhere((e) => e.id == workspace.id);
    items.add(workspace);
  }
  @override
  Future<void> delete(String id) async => items.removeWhere((e) => e.id == id);
}

class _MemSettlementRepo implements ISettlementRepository {
  @override
  Future<List<Settlement>> getAll() async => const [];
  @override
  Future<void> save(Settlement settlement) async {}
  @override
  Future<void> delete(String id) async {}
}

class _MemReminderRepo implements IReminderRepository {
  @override
  Future<List<ScheduledReminder>> getAll() async => const [];
  @override
  Future<List<ScheduledReminder>> getPendingReminders() async => const [];
  @override
  Future<void> save(ScheduledReminder reminder) async {}
  @override
  Future<void> delete(String id) async {}
}

class _MemRecurringBillRepo implements IRecurringBillRepository {
  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async => const [];
  @override
  Future<RecurringBill?> getById(String id) async => null;
  @override
  Future<void> save(RecurringBill bill) async {}
  @override
  Future<void> delete(String id) async {}
}

class _MemBudgetRepo implements IBudgetRepository {
  @override
  Future<List<CategoryBudget>> getAll({
    String? workspaceId,
    int? month,
    int? year,
  }) async =>
      const [];
  @override
  Future<CategoryBudget?> getById(String id) async => null;
  @override
  Future<void> save(CategoryBudget budget) async {}
  @override
  Future<void> delete(String id) async {}
}

/// Controlled Hive `Box<String>` for deterministic flush/putAll/put failure tests.
class _ControlledHiveBox implements Box<String> {
  final Map<dynamic, String> _data = {};
  int flushFailuresRemaining = 0;
  bool failPut = false;
  String? failDeleteForEntityId;
  bool failDeleteForBoth = false;
  int putAllCalls = 0;
  int deleteAllCalls = 0;
  int flushCalls = 0;

  @override
  bool get isOpen => true;

  @override
  Iterable<dynamic> get keys => List.of(_data.keys);

  @override
  Iterable<String> get values => List.of(_data.values);

  @override
  int get length => _data.length;

  @override
  bool containsKey(dynamic key) => _data.containsKey(key);

  @override
  String? get(dynamic key, {String? defaultValue}) =>
      _data[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, String value) async {
    if (failPut) {
      throw StateError('Simulated Hive put storage failure');
    }
    _data[key] = value;
  }

  @override
  Future<void> putAll(Map<dynamic, String> entries) async {
    putAllCalls++;
    _data.addAll(entries);
  }

  @override
  Future<void> delete(dynamic key) async {
    final raw = _data[key];
    if (failDeleteForBoth && raw != null) {
      throw StateError('Simulated targeted Hive delete failure for $key');
    }
    if (failDeleteForEntityId != null &&
        raw != null &&
        raw.contains('"entity_id":"$failDeleteForEntityId"')) {
      throw StateError(
        'Simulated targeted Hive delete failure for entity $failDeleteForEntityId',
      );
    }
    _data.remove(key);
  }

  @override
  Future<void> deleteAll(Iterable<dynamic> keys) async {
    deleteAllCalls++;
    final keyList = keys.toList();
    for (final k in keyList) {
      final raw = _data[k];
      if (failDeleteForBoth && raw != null) {
        throw StateError('Simulated targeted Hive deleteAll failure for $k');
      }
      if (failDeleteForEntityId != null &&
          raw != null &&
          raw.contains('"entity_id":"$failDeleteForEntityId"')) {
        throw StateError(
          'Simulated targeted Hive deleteAll failure for entity $failDeleteForEntityId',
        );
      }
    }
    for (final k in keyList) {
      _data.remove(k);
    }
  }

  @override
  Future<void> flush() async {
    flushCalls++;
    if (flushFailuresRemaining > 0) {
      flushFailuresRemaining--;
      throw StateError('Simulated Hive flush failure');
    }
  }

  @override
  Future<int> clear() async {
    final n = _data.length;
    _data.clear();
    return n;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Deterministic queue with Completer barriers and failure hooks (no sleeps).
class _BarrierQueue extends InMemorySyncQueue {
  int enqueueCalls = 0;
  int? pauseOnEnqueueCall;
  Completer<void>? enqueuePaused;
  Completer<void>? enqueueRelease;
  bool failAfterRelease = false;
  bool failDequeueForTx = false;
  String? blockedDequeueEntityId;
  final List<PendingSyncOperation> enqueuedOps = [];

  @override
  Future<void> enqueue(PendingSyncOperation op) async {
    enqueueCalls++;
    if (pauseOnEnqueueCall == enqueueCalls) {
      enqueuePaused?.complete();
      await enqueueRelease?.future;
      if (failAfterRelease) {
        throw StateError('Simulated child enqueue failure');
      }
    }
    await super.enqueue(op);
    enqueuedOps.add(op);
  }

  @override
  Future<void> dequeue(List<String> operationIds) async {
    if (failDequeueForTx) {
      final ops = await peekBatch(limit: 10000);
      final hitsBlocked = ops.any(
        (o) =>
            operationIds.contains(o.id) &&
            (blockedDequeueEntityId == null ||
                o.entityId == blockedDequeueEntityId),
      );
      if (hitsBlocked) {
        throw StateError('Simulated dequeue compensation failure');
      }
    }
    await super.dequeue(operationIds);
  }
}

/// Simulated server transport with deterministic pull barrier & record tracking.
class _BarrierServerTransport implements ISyncTransport {
  Completer<void>? pullStarted;
  Completer<void>? pullRelease;
  Completer<void>? onPushCompleted;
  final List<List<Map<String, dynamic>>> pushedBatches = [];
  final Map<String, Map<String, dynamic>> serverEntities = {};
  Map<String, dynamic> Function(List<Map<String, dynamic>> changes)? onPush;

  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async {
    if (pullStarted != null && !pullStarted!.isCompleted) {
      pullStarted!.complete();
    }
    if (pullRelease != null) {
      await pullRelease!.future;
    }
    return {
      'entities': <String, dynamic>{},
      'max_version': sinceVersion,
      'has_more': false,
    };
  }

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async {
    pushedBatches.add(changes);
    if (onPush != null) return onPush!(changes);
    final accepted = <Map<String, dynamic>>[];
    for (final c in changes) {
      final entityId = c['entity_id'] as String;
      final entityType = c['entity_type'] as String;
      final action = c['action'] as String;
      if (action == 'delete') {
        serverEntities.remove('$entityType:$entityId');
      } else {
        serverEntities['$entityType:$entityId'] = c;
      }
      accepted.add({
        'entity_id': entityId,
        'entity_type': entityType,
        'new_version': (c['client_version'] as int? ?? 1),
        'server_version': 1,
      });
    }
    if (onPushCompleted != null && !onPushCompleted!.isCompleted) {
      onPushCompleted!.complete();
    }
    return {
      'accepted': accepted,
      'conflicts': const [],
      'rolled_back': const [],
    };
  }
}

Future<void> _withAppHarness(
  WidgetTester tester, {
  required _MemTxRepo txRepo,
  required _MemExpRepo expRepo,
  required _MemPersonRepo personRepo,
  required _MemWorkspaceRepo wsRepo,
  required String boxName,
  required Future<void> Function() body,
}) async {
  final tempDir = await tester.runAsync(
    () => Directory.systemTemp.createTemp('udhar_p4r2_'),
  );
  await tester.runAsync(() async => Hive.init(tempDir!.path));
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final prevOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('RenderFlex overflowed')) {
      return;
    }
    prevOnError?.call(details);
  };
  addTearDown(() => FlutterError.onError = prevOnError);

  final qBox = await tester.runAsync(() => Hive.openBox<String>(boxName));
  final syncQueue = HiveSyncQueue(qBox!);
  final authService = AuthSessionService();
  final securityManager = SessionSecurityManager(
    authService: authService,
    userBoxes: const [],
    syncQueue: syncQueue,
    markerStore: InMemoryCleanupMarkerStore(),
  );
  final syncEngine = SyncEngine(
    queue: syncQueue,
    transport: _BarrierServerTransport(),
    isAuthenticated: () => false,
    getActiveUserId: () => null,
    getActiveSessionId: () => null,
    onApplyPulledEntities: (type, entities) async {},
  );
  addTearDown(syncEngine.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthSessionService>.value(value: authService),
        Provider<SessionSecurityManager>.value(value: securityManager),
        Provider<SyncEngine>.value(value: syncEngine),
        Provider<ITransactionRepository>.value(value: txRepo),
        Provider<IPersonRepository>.value(value: personRepo),
        Provider<IWorkspaceRepository>.value(value: wsRepo),
        Provider<ISharedExpenseRepository>.value(value: expRepo),
        Provider<IReminderRepository>.value(value: _MemReminderRepo()),
        Provider<IRecurringBillRepository>.value(value: _MemRecurringBillRepo()),
        Provider<IBudgetRepository>.value(value: _MemBudgetRepo()),
        Provider<ISettlementRepository>.value(value: _MemSettlementRepo()),
      ],
      child: const MaterialApp(home: UdharApp()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));

  await body();

  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(() async {
    await Hive.close();
    if (tempDir!.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });
}

void main() {
  const wsId = '11111111-1111-4111-8111-111111111111';
  const otherWsId = '22222222-2222-4222-8222-222222222222';
  const userId = '33333333-3333-4333-8333-333333333333';
  const txId = '44444444-4444-4444-8444-444444444444';
  const expId = '55555555-5555-4555-8555-555555555555';
  const personId = '66666666-6666-4666-8666-666666666666';
  const billId = '77777777-7777-4777-8777-777777777777';

  LedgerTransaction makeTx({
    String id = txId,
    String workspace = wsId,
    String description = 'Lunch',
    int paisa = 10000,
    DateTime? date,
    List<TransactionParty>? parties,
  }) =>
      LedgerTransaction(
        id: id,
        workspaceId: workspace,
        type: TransactionType.sharedExpense,
        description: description,
        amount: Money.fromPaisa(paisa),
        date: date ?? DateTime.utc(2026, 5, 10),
        parties: parties ??
            [
              TransactionParty(
                personId: personId,
                role: PartyRole.payer,
                amount: Money.fromPaisa(paisa),
              ),
            ],
      );

  SharedExpense makeExp({
    String id = expId,
    String? transactionId = txId,
    String workspace = wsId,
    String description = 'Lunch',
    int paisa = 10000,
    DateTime? date,
  }) =>
      SharedExpense(
        id: id,
        workspaceId: workspace,
        transactionId: transactionId,
        description: description,
        totalAmount: Money.fromPaisa(paisa),
        splitMethod: SplitMethod.equal,
        date: date ?? DateTime.utc(2026, 5, 10),
        participants: [
          ExpenseParticipant(
            personId: personId,
            assignedShare: Money.fromPaisa(paisa),
            actualContribution: Money.fromPaisa(paisa),
          ),
        ],
      );

  group('Phase 4R-2 Fix 1: Paired-save publication boundary & race closure', () {
    test('in-flight sync released while child enqueue is pending never dispatches orphan parent; rollback leaves zero orphans',
        () async {
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final queue = _BarrierQueue()
        ..pauseOnEnqueueCall = 2
        ..enqueuePaused = Completer<void>()
        ..enqueueRelease = Completer<void>()
        ..failAfterRelease = true;
      final transport = _BarrierServerTransport()
        ..pullStarted = Completer<void>()
        ..pullRelease = Completer<void>();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      // Start an active sync and pause it inside pull.
      final firstSyncFuture = engine.synchronize(wsId);
      await transport.pullStarted!.future;

      // Start paired save: saves locals, enqueues parent txOp, pauses before child expOp.
      final pairedSaveFuture = saveSharedExpenseWithTransaction(
        txRepo: HybridTransactionRepository(
          localRepo: txLocal,
          syncQueue: queue,
          syncEngine: engine,
          getUserId: () => userId,
        ),
        expRepo: HybridSharedExpenseRepository(
          localRepo: expLocal,
          syncQueue: queue,
          syncEngine: engine,
          getUserId: () => userId,
        ),
        transaction: makeTx(),
        expense: makeExp(),
      );
      await queue.enqueuePaused!.future;

      // Release pull while child enqueue is STILL pending; existing sync completes cleanly.
      transport.pullRelease!.complete();
      final firstResult = await firstSyncFuture;
      expect(firstResult.success, isTrue);
      // Zero incomplete parent dispatches!
      expect(transport.pushedBatches, isEmpty);
      expect(transport.serverEntities, isEmpty);

      // Now fail child enqueue and allow rollback to finish.
      queue.enqueueRelease!.complete();
      PairedSaveException? thrown;
      try {
        await pairedSaveFuture;
      } on PairedSaveException catch (e) {
        thrown = e;
      }
      expect(thrown, isNotNull);
      expect(thrown!.rollbackIncomplete, isFalse);
      expect(thrown.txPersistedLocally, isFalse);
      expect(thrown.expensePersistedLocally, isFalse);
      expect(thrown.txQueued, isFalse);
      expect(thrown.expenseQueued, isFalse);

      expect(txLocal.items, isEmpty);
      expect(expLocal.items, isEmpty);
      expect(await queue.count(), 0);
      expect(transport.serverEntities, isEmpty);

      // Subsequent sync progresses cleanly with zero orphans.
      transport.pullRelease = null;
      final followUp = await engine.synchronize(wsId);
      expect(followUp.success, isTrue);
      expect(transport.pushedBatches, isEmpty);
      expect(transport.serverEntities, isEmpty);
    });

    test('paired save staged while pull is open does not dispatch until published, then drains together while unrelated op still syncs',
        () async {
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final queue = _BarrierQueue()
        ..pauseOnEnqueueCall = 3 // call 1 is unrelated person op
        ..enqueuePaused = Completer<void>()
        ..enqueueRelease = Completer<void>()
        ..failAfterRelease = false;
      final transport = _BarrierServerTransport()
        ..pullStarted = Completer<void>()
        ..pullRelease = Completer<void>();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      // Enqueue an unrelated operation that MUST still sync immediately.
      await queue.enqueue(PendingSyncOperation(
        id: 'unrelated-op-1',
        entityType: 'person',
        entityId: personId,
        action: 'upsert',
        snapshot: {'id': personId, 'name': 'Ali'},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 1),
        workspaceId: wsId,
        userId: userId,
      ));

      final firstSync = engine.synchronize(wsId);
      await transport.pullStarted!.future;

      final saveFuture = saveSharedExpenseWithTransaction(
        txRepo: HybridTransactionRepository(
          localRepo: txLocal,
          syncQueue: queue,
          syncEngine: engine,
          getUserId: () => userId,
        ),
        expRepo: HybridSharedExpenseRepository(
          localRepo: expLocal,
          syncQueue: queue,
          syncEngine: engine,
          getUserId: () => userId,
        ),
        transaction: makeTx(),
        expense: makeExp(),
      );
      await queue.enqueuePaused!.future;

      // Release pull: unrelated op syncs, staged parent txOp is NOT dispatched.
      transport.pullRelease!.complete();
      final firstResult = await firstSync;
      expect(firstResult.success, isTrue);
      expect(transport.pushedBatches, hasLength(1));
      expect(
        transport.pushedBatches.single.map((c) => c['entity_type']).toList(),
        ['person'],
      );
      expect(transport.serverEntities.containsKey('transaction:$txId'), isFalse);

      // Now finish child enqueue; saveSharedExpenseWithTransaction publishes both
      // ops and triggers sync automatically to drain them in dependency order.
      transport.pullRelease = null;
      transport.onPushCompleted = Completer<void>();
      queue.enqueueRelease!.complete();
      await saveFuture;
      await transport.onPushCompleted!.future;

      expect(transport.serverEntities.containsKey('transaction:$txId'), isTrue);
      expect(transport.serverEntities.containsKey('shared_expense:$expId'), isTrue);
      final allDispatched =
          transport.pushedBatches.expand((b) => b).toList();
      final txIdx = allDispatched.indexWhere((c) => c['entity_id'] == txId);
      final expIdx = allDispatched.indexWhere((c) => c['entity_id'] == expId);
      expect(txIdx, greaterThanOrEqualTo(0));
      expect(expIdx, greaterThan(txIdx));
    });

    test('failed dequeue compensation keeps orphan parent blocked from subsequent syncs',
        () async {
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final queue = _BarrierQueue()
        ..pauseOnEnqueueCall = 2
        ..enqueuePaused = Completer<void>()
        ..enqueueRelease = Completer<void>()
        ..failAfterRelease = true
        ..failDequeueForTx = true
        ..blockedDequeueEntityId = txId;
      final transport = _BarrierServerTransport();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      final saveFuture = saveSharedExpenseWithTransaction(
        txRepo: HybridTransactionRepository(
          localRepo: txLocal,
          syncQueue: queue,
          syncEngine: engine,
          getUserId: () => userId,
        ),
        expRepo: HybridSharedExpenseRepository(
          localRepo: expLocal,
          syncQueue: queue,
          syncEngine: engine,
          getUserId: () => userId,
        ),
        transaction: makeTx(),
        expense: makeExp(),
      );
      await queue.enqueuePaused!.future;
      queue.enqueueRelease!.complete();

      PairedSaveException? thrown;
      try {
        await saveFuture;
      } on PairedSaveException catch (e) {
        thrown = e;
      }
      expect(thrown, isNotNull);
      expect(thrown!.rollbackIncomplete, isTrue);
      expect(thrown.txQueued, isTrue);
      expect(thrown.expenseQueued, isFalse);

      // Even after running sync, the blocked parent MUST NOT be dispatched.
      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue);
      expect(transport.pushedBatches, isEmpty);
      expect(transport.serverEntities, isEmpty);
    });

    test('keeps parent transaction ahead of dependent shared_expense across 50-item batch boundary',
        () async {
      final queue = InMemorySyncQueue();
      final transport = _BarrierServerTransport();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      final base = DateTime.utc(2026, 5, 1, 10, 0);
      for (var i = 0; i < 49; i++) {
        await queue.enqueue(PendingSyncOperation(
          id: 'p-$i',
          entityType: 'person',
          entityId: 'person-$i',
          action: 'upsert',
          snapshot: {'id': 'person-$i', 'name': 'User $i'},
          clientVersion: 1,
          createdAt: base.add(Duration(seconds: i)),
          workspaceId: wsId,
          userId: userId,
        ));
      }
      // Deliberately queue child BEFORE parent right across index 49 / 50 boundary.
      await queue.enqueue(PendingSyncOperation(
        id: 'child-op',
        entityType: 'shared_expense',
        entityId: expId,
        action: 'upsert',
        snapshot: makeExp().toJson(),
        clientVersion: 1,
        createdAt: base.add(const Duration(seconds: 49)),
        workspaceId: wsId,
        userId: userId,
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'parent-op',
        entityType: 'transaction',
        entityId: txId,
        action: 'upsert',
        snapshot: makeTx().toJson(),
        clientVersion: 1,
        createdAt: base.add(const Duration(seconds: 50)),
        workspaceId: wsId,
        userId: userId,
      ));

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue);
      final flat = transport.pushedBatches.expand((b) => b).toList();
      final txPos = flat.indexWhere((c) => c['entity_id'] == txId);
      final expPos = flat.indexWhere((c) => c['entity_id'] == expId);
      expect(txPos, greaterThanOrEqualTo(0));
      expect(expPos, greaterThan(txPos));
    });

    test('real HiveSyncQueue: putAll stores both then flush throws once -> cleans up both, preserves unrelated, zero remote dispatch',
        () async {
      final box = _ControlledHiveBox();
      final qBox = _ControlledHiveBox();
      final queue = HiveSyncQueue(box, quarantineBox: qBox);
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final transport = _BarrierServerTransport();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      // Seed an unrelated operation that must remain untouched and still sync.
      final unrelatedOp = PendingSyncOperation(
        id: 'unrelated-hive-op',
        entityType: 'person',
        entityId: personId,
        action: 'upsert',
        snapshot: {'id': personId, 'name': 'Ali'},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 1),
        workspaceId: wsId,
        userId: userId,
      );
      await queue.enqueue(unrelatedOp);

      // Arm a single flush failure AFTER putAll writes both pair entries.
      box.flushFailuresRemaining = 1;

      PairedSaveException? thrown;
      try {
        await saveSharedExpenseWithTransaction(
          txRepo: HybridTransactionRepository(
            localRepo: txLocal,
            syncQueue: queue,
            syncEngine: engine,
            getUserId: () => userId,
          ),
          expRepo: HybridSharedExpenseRepository(
            localRepo: expLocal,
            syncQueue: queue,
            syncEngine: engine,
            getUserId: () => userId,
          ),
          transaction: makeTx(),
          expense: makeExp(),
        );
      } on PairedSaveException catch (e) {
        thrown = e;
      }

      expect(box.putAllCalls, 1);
      expect(thrown, isNotNull);
      expect(thrown!.rollbackIncomplete, isFalse);
      expect(thrown.txQueued, isFalse);
      expect(thrown.expenseQueued, isFalse);
      expect(txLocal.items, isEmpty);
      expect(expLocal.items, isEmpty);
      expect((await queue.peekBatch()).map((o) => o.id).toList(), [unrelatedOp.id]);

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue);
      expect(
        transport.pushedBatches.expand((b) => b).map((c) => c['entity_id']).toList(),
        [personId],
      );
      expect(transport.serverEntities.containsKey('transaction:$txId'), isFalse);
      expect(transport.serverEntities.containsKey('shared_expense:$expId'), isFalse);
    });

    test('real HiveSyncQueue: persistent flush failure keeps both attempted IDs blocked and reports rollbackIncomplete=true',
        () async {
      final box = _ControlledHiveBox();
      final qBox = _ControlledHiveBox();
      final queue = HiveSyncQueue(box, quarantineBox: qBox);
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final transport = _BarrierServerTransport();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      final unrelatedOp = PendingSyncOperation(
        id: 'unrelated-hive-op-2',
        entityType: 'person',
        entityId: personId,
        action: 'upsert',
        snapshot: {'id': personId, 'name': 'Sara'},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 1),
        workspaceId: wsId,
        userId: userId,
      );
      await queue.enqueue(unrelatedOp);

      // Fail flush on enqueueBatch AND both dequeue compensation attempts.
      box.flushFailuresRemaining = 3;

      PairedSaveException? thrown;
      try {
        await saveSharedExpenseWithTransaction(
          txRepo: HybridTransactionRepository(
            localRepo: txLocal,
            syncQueue: queue,
            syncEngine: engine,
            getUserId: () => userId,
          ),
          expRepo: HybridSharedExpenseRepository(
            localRepo: expLocal,
            syncQueue: queue,
            syncEngine: engine,
            getUserId: () => userId,
          ),
          transaction: makeTx(),
          expense: makeExp(),
        );
      } on PairedSaveException catch (e) {
        thrown = e;
      }

      expect(thrown, isNotNull);
      expect(thrown!.rollbackIncomplete, isTrue);
      expect(thrown.txQueued, isTrue);
      expect(thrown.expenseQueued, isTrue);

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue);
      expect(
        transport.pushedBatches.expand((b) => b).map((c) => c['entity_id']).toList(),
        [personId],
      );
      expect(transport.serverEntities.containsKey('transaction:$txId'), isFalse);
      expect(transport.serverEntities.containsKey('shared_expense:$expId'), isFalse);
    });

    test('HiveSyncQueue retry counter storage failures never quarantine valid records as malformed',
        () async {
      final box = _ControlledHiveBox();
      final qBox = _ControlledHiveBox();
      final queue = HiveSyncQueue(box, quarantineBox: qBox);

      final validOp = PendingSyncOperation(
        id: 'valid-op-storage-err',
        entityType: 'transaction',
        entityId: txId,
        action: 'upsert',
        snapshot: makeTx().toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 10),
        workspaceId: wsId,
        userId: userId,
      );
      await queue.enqueue(validOp);

      box.failPut = true;
      await expectLater(
        queue.incrementRetry(validOp.id),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        queue.incrementTransientRetry(validOp.id),
        throwsA(isA<StateError>()),
      );

      expect(await queue.quarantinedCount(), 0);
      expect(box.containsKey(validOp.id), isTrue);
      expect((await queue.peekBatch()).map((o) => o.id).toList(), [validOp.id]);

      // Genuinely malformed JSON is still quarantined cleanly.
      box.failPut = false;
      await box.put('corrupt-key', '{not-json');
      await queue.incrementRetry('corrupt-key');
      expect(await queue.quarantinedCount(), 1);
      expect(box.containsKey('corrupt-key'), isFalse);
      expect(box.containsKey(validOp.id), isTrue);
    });

    test('durable staged residual parent surviving failed cleanup stays blocked across blockSync/unblockSync and fresh queue/engine',
        () async {
      final box = _ControlledHiveBox();
      final qBox = _ControlledHiveBox();
      final queue = HiveSyncQueue(box, quarantineBox: qBox);
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final transport = _BarrierServerTransport();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      // Unrelated valid op in the same non-default workspace.
      final unrelatedOp = PendingSyncOperation(
        id: 'unrelated-durable-op',
        entityType: 'person',
        entityId: personId,
        action: 'upsert',
        snapshot: {'id': personId, 'name': 'Ali'},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 1),
        workspaceId: wsId,
        userId: userId,
      );
      await queue.enqueue(unrelatedOp);

      // Let putAll store both staged ops, throw on first flush, allow child cleanup,
      // and fail deletion ONLY for the parent transaction entity so its upsert survives.
      box.flushFailuresRemaining = 1;
      box.failDeleteForEntityId = txId;

      PairedSaveException? thrown;
      try {
        await saveSharedExpenseWithTransaction(
          txRepo: HybridTransactionRepository(
            localRepo: txLocal,
            syncQueue: queue,
            syncEngine: engine,
            getUserId: () => userId,
          ),
          expRepo: HybridSharedExpenseRepository(
            localRepo: expLocal,
            syncQueue: queue,
            syncEngine: engine,
            getUserId: () => userId,
          ),
          transaction: makeTx(),
          expense: makeExp(),
        );
      } on PairedSaveException catch (e) {
        thrown = e;
      }

      // Restore storage availability.
      box.failDeleteForEntityId = null;

      expect(thrown, isNotNull);
      expect(thrown!.rollbackIncomplete, isTrue);
      expect(thrown.txQueued, isTrue);
      expect(thrown.expenseQueued, isFalse);
      expect(txLocal.items, isEmpty);
      expect(expLocal.items, isEmpty);

      final residualOps = await queue.peekBatch();
      expect(residualOps.map((o) => o.entityId).toSet(), {personId, txId});
      final residualParent =
          residualOps.singleWhere((o) => o.entityId == txId);
      expect(residualParent.staged, isTrue);

      // 1. Original engine does NOT dispatch parent; unrelated op syncs cleanly.
      final r1 = await engine.synchronize(wsId);
      expect(r1.success, isTrue);
      expect(
        transport.pushedBatches.expand((b) => b).map((c) => c['entity_id']).toList(),
        [personId],
      );
      expect(transport.serverEntities.containsKey('transaction:$txId'), isFalse);

      // 2. blockSync -> unblockSync for same owner still MUST NOT dispatch parent.
      engine.blockSync();
      engine.unblockSync();
      await queue.enqueue(unrelatedOp.copyWith());
      final r2 = await engine.synchronize(wsId);
      expect(r2.success, isTrue);
      expect(transport.serverEntities.containsKey('transaction:$txId'), isFalse);

      // 3. Fresh queue wrapper + fresh engine over the retained box data MUST NOT dispatch parent.
      final freshQueue = HiveSyncQueue(box, quarantineBox: qBox);
      final freshTransport = _BarrierServerTransport();
      final freshEngine = SyncEngine(
        queue: freshQueue,
        transport: freshTransport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(freshEngine.dispose);

      // Re-run sync repeatedly: staged parent never leaks, no false quarantine.
      final fr1 = await freshEngine.synchronize(wsId);
      final fr2 = await freshEngine.synchronize(wsId);
      expect(fr1.success, isTrue);
      expect(fr2.success, isTrue);
      expect(freshTransport.pushedBatches, isEmpty);
      expect(freshTransport.serverEntities, isEmpty);
      expect(await freshQueue.quarantinedCount(), 0);
      expect(
        (await freshQueue.peekBatch()).single.entityId,
        txId,
      );
    });

    test('durable recovery when BOTH ops survive failed cleanup and across different owner/workspace',
        () async {
      final box = _ControlledHiveBox();
      final qBox = _ControlledHiveBox();
      final queue = HiveSyncQueue(box, quarantineBox: qBox);
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final transport = _BarrierServerTransport();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      box.flushFailuresRemaining = 1;
      box.failDeleteForBoth = true;

      await expectLater(
        saveSharedExpenseWithTransaction(
          txRepo: HybridTransactionRepository(
            localRepo: txLocal,
            syncQueue: queue,
            syncEngine: engine,
            getUserId: () => userId,
          ),
          expRepo: HybridSharedExpenseRepository(
            localRepo: expLocal,
            syncQueue: queue,
            syncEngine: engine,
            getUserId: () => userId,
          ),
          transaction: makeTx(),
          expense: makeExp(),
        ),
        throwsA(
          isA<PairedSaveException>()
              .having((e) => e.rollbackIncomplete, 'rollbackIncomplete', isTrue)
              .having((e) => e.txQueued, 'txQueued', isTrue)
              .having((e) => e.expenseQueued, 'expenseQueued', isTrue),
        ),
      );
      box.failDeleteForBoth = false;

      // Add a valid op in another workspace owned by another user.
      const otherUser = '88888888-8888-4888-8888-888888888888';
      await queue.enqueue(PendingSyncOperation(
        id: 'other-owner-op',
        entityType: 'person',
        entityId: 'p-other',
        action: 'upsert',
        snapshot: {'id': 'p-other', 'name': 'Zain'},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 1),
        workspaceId: otherWsId,
        userId: otherUser,
      ));

      final freshEngineOther = SyncEngine(
        queue: HiveSyncQueue(box, quarantineBox: qBox),
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => otherUser,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(freshEngineOther.dispose);

      final otherRes = await freshEngineOther.synchronize(otherWsId);
      expect(otherRes.success, isTrue);
      expect(
        transport.serverEntities.keys.toSet(),
        {'person:p-other'},
      );

      final freshEngineA = SyncEngine(
        queue: HiveSyncQueue(box, quarantineBox: qBox),
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(freshEngineA.dispose);
      final resA = await freshEngineA.synchronize(wsId);
      expect(resA.success, isTrue);
      expect(transport.serverEntities.containsKey('transaction:$txId'), isFalse);
      expect(transport.serverEntities.containsKey('shared_expense:$expId'), isFalse);
    });

    test('real Hive close/reopen keeps staged residual parent gated while valid published pair syncs in dependency order',
        () async {
      final dir = await Directory.systemTemp.createTemp('udhar_p4r2_real_hive_');
      try {
        Hive.init(dir.path);
        var box = await Hive.openBox<String>('q_durable');
        var qBox = await Hive.openBox<String>('q_durable_quarantine');
        final queue1 = HiveSyncQueue(box, quarantineBox: qBox);

        // Residual staged parent left from an aborted paired save.
        await queue1.enqueue(PendingSyncOperation(
          id: 'staged-orphan-parent',
          entityType: 'transaction',
          entityId: 'tx-aborted',
          action: 'upsert',
          snapshot: makeTx(id: 'tx-aborted').toJson(),
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 5, 1, 9, 0),
          staged: true,
          workspaceId: wsId,
          userId: userId,
        ));

        // Valid published pair saved via real HiveSyncQueue.
        final txLocal = _MemTxRepo();
        final expLocal = _MemExpRepo();
        await saveSharedExpenseWithTransaction(
          txRepo: HybridTransactionRepository(
            localRepo: txLocal,
            syncQueue: queue1,
            getUserId: () => userId,
          ),
          expRepo: HybridSharedExpenseRepository(
            localRepo: expLocal,
            syncQueue: queue1,
            getUserId: () => userId,
          ),
          transaction: makeTx(),
          expense: makeExp(),
        );

        // Malformed `staged` flag must fail closed into quarantine.
        await box.put(
          'bad-staged-flag',
          '{"id":"bad-staged-flag","entity_type":"transaction","entity_id":"t-bad","action":"upsert","snapshot":{},"client_version":1,"created_at":"2026-05-01T00:00:00Z","retry_count":0,"staged":"yes","workspace_id":"$wsId","user_id":"$userId"}',
        );

        await Hive.close();

        // Real reopen with fresh queue wrapper and fresh engine.
        box = await Hive.openBox<String>('q_durable');
        qBox = await Hive.openBox<String>('q_durable_quarantine');
        final queue2 = HiveSyncQueue(box, quarantineBox: qBox);
        final transport = _BarrierServerTransport();
        final engine2 = SyncEngine(
          queue: queue2,
          transport: transport,
          isAuthenticated: () => true,
          getActiveUserId: () => userId,
          onApplyPulledEntities: (type, entities) async {},
        );
        addTearDown(engine2.dispose);

        final res = await engine2.synchronize(wsId);
        expect(res.success, isTrue);

        final dispatched =
            transport.pushedBatches.expand((b) => b).toList();
        expect(
          dispatched.map((c) => c['entity_id']).toList(),
          [txId, expId],
        );
        expect(transport.serverEntities.containsKey('transaction:tx-aborted'), isFalse);
        expect(transport.serverEntities.containsKey('transaction:$txId'), isTrue);
        expect(transport.serverEntities.containsKey('shared_expense:$expId'), isTrue);
        // Malformed staged flag quarantined (fail closed), staged orphan remains untouched.
        expect(await queue2.quarantinedCount(), 1);
        final remaining = await queue2.peekBatch();
        expect(remaining.map((o) => o.id).toList(), ['staged-orphan-parent']);
        expect(remaining.single.staged, isTrue);
      } finally {
        await Hive.close();
        if (dir.existsSync()) {
          await dir.delete(recursive: true);
        }
      }
    });

    test('signed-out paired save persists locally and enqueues zero operations',
        () async {
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final queue = _BarrierQueue();
      await saveSharedExpenseWithTransaction(
        txRepo: HybridTransactionRepository(
          localRepo: txLocal,
          syncQueue: queue,
          getUserId: () => null,
        ),
        expRepo: HybridSharedExpenseRepository(
          localRepo: expLocal,
          syncQueue: queue,
          getUserId: () => null,
        ),
        transaction: makeTx(),
        expense: makeExp(),
      );
      expect(txLocal.items, hasLength(1));
      expect(expLocal.items, hasLength(1));
      expect(await queue.count(), 0);
    });
  });

  group('Phase 4R-2 Fix 2: Temporary batch failure rollback protection', () {
    test('transaction retryable conflict + recurring_bill delete in rolled_back survives 5 failures and drains cleanly',
        () async {
      final queue = InMemorySyncQueue();
      var failMode = true;
      var permanentBillReject = false;
      final transport = _BarrierServerTransport()
        ..onPush = (changes) {
          if (permanentBillReject) {
            return {
              'accepted': const [],
              'conflicts': [
                {
                  'entity_id': billId,
                  'entity_type': 'recurring_bill',
                  'resolution': 'rejected',
                  'server_state': {'error': 'Permanent validation error'},
                  'server_version': 1,
                },
              ],
              'rolled_back': [txId],
            };
          }
          if (failMode) {
            return {
              'accepted': const [],
              'conflicts': [
                {
                  'entity_id': txId,
                  'entity_type': 'transaction',
                  'resolution': 'retryable',
                  'server_state': {
                    'error': 'Temporary DB error',
                    'retryable': true,
                  },
                  'server_version': 0,
                },
              ],
              'rolled_back': [billId],
            };
          }
          return {
            'accepted': [
              for (final c in changes)
                {
                  'entity_id': c['entity_id'],
                  'entity_type': c['entity_type'],
                  'new_version': 1,
                  'server_version': 1,
                },
            ],
            'conflicts': const [],
            'rolled_back': const [],
          };
        };

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      await queue.enqueue(PendingSyncOperation(
        id: 'op-tx',
        entityType: 'transaction',
        entityId: txId,
        action: 'upsert',
        snapshot: makeTx().toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 10, 1),
        workspaceId: wsId,
        userId: userId,
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'op-bill',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'delete',
        snapshot: {'id': billId, 'is_deleted': true},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 10, 2),
        workspaceId: wsId,
        userId: userId,
      ));

      for (var i = 1; i <= 5; i++) {
        final beforePushes = transport.pushedBatches.length;
        final res = await engine.synchronize(wsId);
        expect(res.success, isFalse);
        // No immediate retry loop within a single synchronize() call.
        expect(transport.pushedBatches.length - beforePushes, 1);
        expect(await queue.count(workspaceId: wsId), 2);
        expect(await queue.quarantinedCount(), 0);
      }

      // Temporary retries must NOT consume the permanent rejection budget:
      // 1 permanent rejection on bill must NOT quarantine it immediately.
      permanentBillReject = true;
      await engine.synchronize(wsId);
      expect(await queue.quarantinedCount(), 0);
      expect(await queue.count(workspaceId: wsId), 2);

      // Restore success and verify both drain cleanly.
      permanentBillReject = false;
      failMode = false;
      final recovered = await engine.synchronize(wsId);
      expect(recovered.success, isTrue);
      expect(await queue.count(workspaceId: wsId), 0);
      expect(await queue.quarantinedCount(), 0);
    });

    test('reversed roles: recurring_bill retryable conflict + transaction in rolled_back survives 5 failures and drains cleanly',
        () async {
      final queue = InMemorySyncQueue();
      var failMode = true;
      final transport = _BarrierServerTransport()
        ..onPush = (changes) {
          if (failMode) {
            return {
              'accepted': const [],
              'conflicts': [
                {
                  'entity_id': billId,
                  'entity_type': 'recurring_bill',
                  'resolution': 'retryable',
                  'server_state': {
                    'error': 'Temporary DB error',
                    'retryable': true,
                  },
                  'server_version': 0,
                },
              ],
              'rolled_back': [txId],
            };
          }
          return {
            'accepted': [
              for (final c in changes)
                {
                  'entity_id': c['entity_id'],
                  'entity_type': c['entity_type'],
                  'new_version': 1,
                  'server_version': 1,
                },
            ],
            'conflicts': const [],
            'rolled_back': const [],
          };
        };

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (type, entities) async {},
      );
      addTearDown(engine.dispose);

      await queue.enqueue(PendingSyncOperation(
        id: 'op-bill-rev',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'delete',
        snapshot: {'id': billId, 'is_deleted': true},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 10, 1),
        workspaceId: wsId,
        userId: userId,
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'op-tx-rev',
        entityType: 'transaction',
        entityId: txId,
        action: 'upsert',
        snapshot: makeTx().toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 10, 2),
        workspaceId: wsId,
        userId: userId,
      ));

      for (var i = 1; i <= 5; i++) {
        final beforePushes = transport.pushedBatches.length;
        final res = await engine.synchronize(wsId);
        expect(res.success, isFalse);
        expect(transport.pushedBatches.length - beforePushes, 1);
        expect(await queue.count(workspaceId: wsId), 2);
        expect(await queue.quarantinedCount(), 0);
      }

      failMode = false;
      final recovered = await engine.synchronize(wsId);
      expect(recovered.success, isTrue);
      expect(await queue.count(workspaceId: wsId), 0);
      expect(await queue.quarantinedCount(), 0);
    });
  });

  group('Phase 4R-2 Fix 3: Legacy expense matching & single-party edit preservation', () {
    test('resolveSharedExpenseLinkForTransaction distinguishes explicit, legacyUnique, ambiguous, and genuine duplicates',
        () {
      final tx = makeTx(id: 'tx-1', description: 'Lunch', paisa: 10000);
      final expLegacy = makeExp(
        id: 'exp-1',
        transactionId: null,
        description: 'Lunch',
        paisa: 10000,
      );
      final expLegacy2 = makeExp(
        id: 'exp-2',
        transactionId: null,
        description: 'Lunch',
        paisa: 10000,
      );
      final expExplicit = makeExp(
        id: 'exp-exp',
        transactionId: 'tx-1',
        description: 'Different Name',
        paisa: 10000,
      );
      final expOtherWs = makeExp(
        id: 'exp-ws',
        transactionId: null,
        workspace: otherWsId,
        description: 'Lunch',
        paisa: 10000,
      );

      expect(
        resolveSharedExpenseLinkForTransaction(
          transaction: tx,
          workspaceExpenses: [expExplicit],
          workspaceTransactions: [tx],
        ).status,
        LegacyExpenseLinkStatus.explicit,
      );
      expect(
        resolveSharedExpenseLinkForTransaction(
          transaction: tx,
          workspaceExpenses: [expLegacy, expOtherWs],
          workspaceTransactions: [tx],
        ).status,
        LegacyExpenseLinkStatus.legacyUnique,
      );
      expect(
        resolveSharedExpenseLinkForTransaction(
          transaction: tx,
          workspaceExpenses: [expLegacy, expLegacy2],
          workspaceTransactions: [tx],
        ).status,
        LegacyExpenseLinkStatus.ambiguous,
      );
      expect(
        resolveSharedExpenseLinkForTransaction(
          transaction: tx,
          workspaceExpenses: [expLegacy],
          workspaceTransactions: [
            tx,
            makeTx(id: 'tx-dup', description: 'Lunch', paisa: 10000),
          ],
        ).status,
        LegacyExpenseLinkStatus.ambiguous,
      );
      expect(
        resolveSharedExpenseLinkForTransaction(
          transaction: tx,
          workspaceExpenses: [
            makeExp(
              id: 'exp-diff',
              transactionId: null,
              description: 'Lunch',
              paisa: 10001,
            ),
          ],
          workspaceTransactions: [tx],
        ).status,
        LegacyExpenseLinkStatus.none,
      );
    });

    testWidgets('legacyUnique paired transaction disables rename cleanly and keeps budgets & statements at 10,000 paisa (distinct duplicate still counts 20,000)',
        (tester) async {
      final ws = Workspace(id: wsId, name: 'Home');
      final person = Person(id: personId, name: 'Ali');
      final legacyTx = makeTx(id: txId, description: 'Lunch', paisa: 10000);
      final legacyExp = makeExp(
        id: expId,
        transactionId: null,
        description: 'Lunch',
        paisa: 10000,
      );

      final txRepo = _MemTxRepo()..items.add(legacyTx);
      final expRepo = _MemExpRepo()..items.add(legacyExp);

      await _withAppHarness(
        tester,
        txRepo: txRepo,
        expRepo: expRepo,
        personRepo: _MemPersonRepo()..items.add(person),
        wsRepo: _MemWorkspaceRepo()..items.add(ws),
        boxName: 'p4r2_legacy_locked',
        body: () async {
          await tester.tap(find.text('Transactions').first);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(find.text('Lunch'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));

          expect(
            find.textContaining('paired with an unlinked shared expense'),
            findsOneWidget,
          );
          final saveBtn = tester.widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save Changes'),
          );
          expect(saveBtn.onPressed, isNull);
        },
      );

      expect(txRepo.items.single.description, 'Lunch');
      expect(expRepo.items.single.transactionId, isNull);

      final analytics = BudgetAnalyticsEngine.computeAnalytics(
        month: 5,
        year: 2026,
        workspaceId: wsId,
        transactions: txRepo.items,
        sharedExpenses: expRepo.items,
        recurringBills: const [],
        budgets: const [],
        people: [person],
      );
      expect(analytics.totalSpent.paisa, 10000);

      final stmt = StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: txRepo.items,
        sharedExpenses: expRepo.items,
        recurringBills: const [],
        period: StatementPeriod.thisMonth,
        referenceDate: DateTime(2026, 5, 25),
      );
      expect(stmt.totalDebit.paisa, 10000);
      expect(stmt.closingBalance.paisa, 10000);

      // Distinct identical standalone expense still counts as 20,000 in both totals.
      final distinctDup = makeExp(
        id: 'exp-distinct-dup',
        transactionId: null,
        description: 'Lunch',
        paisa: 10000,
      );
      final analyticsWithDup = BudgetAnalyticsEngine.computeAnalytics(
        month: 5,
        year: 2026,
        workspaceId: wsId,
        transactions: txRepo.items,
        sharedExpenses: [legacyExp, distinctDup],
        recurringBills: const [],
        budgets: const [],
        people: [person],
      );
      expect(analyticsWithDup.totalSpent.paisa, 20000);

      final stmtWithDup = StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: txRepo.items,
        sharedExpenses: [legacyExp, distinctDup],
        recurringBills: const [],
        period: StatementPeriod.thisMonth,
        referenceDate: DateTime(2026, 5, 25),
      );
      expect(stmtWithDup.totalDebit.paisa, 20000);
    });

    testWidgets('ambiguous legacy match blocks unsafe edits', (tester) async {
      final ws = Workspace(id: wsId, name: 'Home');
      final person = Person(id: personId, name: 'Ali');
      final tx = makeTx(id: txId, description: 'Lunch', paisa: 10000);
      final txRepo = _MemTxRepo()..items.add(tx);
      final expRepo = _MemExpRepo()
        ..items.addAll([
          makeExp(id: 'exp-a', transactionId: null, description: 'Lunch', paisa: 10000),
          makeExp(id: 'exp-b', transactionId: null, description: 'Lunch', paisa: 10000),
        ]);

      await _withAppHarness(
        tester,
        txRepo: txRepo,
        expRepo: expRepo,
        personRepo: _MemPersonRepo()..items.add(person),
        wsRepo: _MemWorkspaceRepo()..items.add(ws),
        boxName: 'p4r2_ambiguous',
        body: () async {
          await tester.tap(find.text('Transactions').first);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(find.text('Lunch'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));

          expect(
            find.textContaining('matches multiple shared expenses'),
            findsOneWidget,
          );
          final saveBtn = tester.widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Save Changes'),
          );
          expect(saveBtn.onPressed, isNull);
        },
      );

      expect(txRepo.items.single.description, 'Lunch');
      expect(expRepo.items.every((e) => e.transactionId == null), isTrue);
    });

    testWidgets('explicitly linked shared-expense transaction still allows description-only rename while locking financial fields',
        (tester) async {
      final ws = Workspace(id: wsId, name: 'Home');
      final person = Person(id: personId, name: 'Ali');
      final explicitTx = makeTx(id: txId, description: 'Lunch', paisa: 10000);
      final explicitExp = makeExp(
        id: expId,
        transactionId: txId,
        description: 'Lunch',
        paisa: 10000,
      );
      final txRepo = _MemTxRepo()..items.add(explicitTx);
      final expRepo = _MemExpRepo()..items.add(explicitExp);

      await _withAppHarness(
        tester,
        txRepo: txRepo,
        expRepo: expRepo,
        personRepo: _MemPersonRepo()..items.add(person),
        wsRepo: _MemWorkspaceRepo()..items.add(ws),
        boxName: 'p4r2_explicit_rename',
        body: () async {
          await tester.tap(find.text('Transactions').first);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(find.text('Lunch'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));

          await tester.enterText(
            find.widgetWithText(TextField, 'Lunch'),
            'Updated Explicit Lunch',
          );
          await tester.tap(find.text('Save Changes'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        },
      );

      expect(txRepo.items.single.description, 'Updated Explicit Lunch');
      expect(txRepo.items.single.amount.paisa, 10000);
      expect(expRepo.items.single.transactionId, txId);

      final analytics = BudgetAnalyticsEngine.computeAnalytics(
        month: 5,
        year: 2026,
        workspaceId: wsId,
        transactions: txRepo.items,
        sharedExpenses: expRepo.items,
        recurringBills: const [],
        budgets: const [],
        people: [person],
      );
      expect(analytics.totalSpent.paisa, 10000);
    });

    testWidgets('description-only single-party edit preserves null allocation and custom allocation != total',
        (tester) async {
      final ws = Workspace(id: wsId, name: 'Home');
      final person = Person(id: personId, name: 'Ali');
      final txNullAlloc = LedgerTransaction(
        id: 'tx-null-alloc',
        workspaceId: wsId,
        type: TransactionType.debtGiven,
        description: 'Loan Null',
        amount: Money.fromPaisa(10000),
        date: DateTime.utc(2026, 5, 10),
        parties: [
          TransactionParty(
            personId: personId,
            role: PartyRole.recipient,
            amount: null,
          ),
        ],
      );
      final txCustomAlloc = LedgerTransaction(
        id: 'tx-custom-alloc',
        workspaceId: wsId,
        type: TransactionType.debtGiven,
        description: 'Loan Custom',
        amount: Money.fromPaisa(10000),
        date: DateTime.utc(2026, 5, 11),
        parties: [
          TransactionParty(
            personId: personId,
            role: PartyRole.recipient,
            amount: Money.fromPaisa(4000),
          ),
        ],
      );
      final txRepo = _MemTxRepo()..items.addAll([txNullAlloc, txCustomAlloc]);

      await _withAppHarness(
        tester,
        txRepo: txRepo,
        expRepo: _MemExpRepo(),
        personRepo: _MemPersonRepo()..items.add(person),
        wsRepo: _MemWorkspaceRepo()..items.add(ws),
        boxName: 'p4r2_single_party',
        body: () async {
          await tester.tap(find.text('Transactions').first);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));

          await tester.tap(find.text('Loan Null'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.enterText(
            find.widgetWithText(TextField, 'Loan Null'),
            'Loan Null Renamed',
          );
          await tester.tap(find.text('Save Changes'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));

          await tester.tap(find.text('Loan Custom'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.enterText(
            find.widgetWithText(TextField, 'Loan Custom'),
            'Loan Custom Renamed',
          );
          await tester.tap(find.text('Save Changes'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        },
      );

      final savedNull = txRepo.items.firstWhere((e) => e.id == 'tx-null-alloc');
      expect(savedNull.description, 'Loan Null Renamed');
      expect(savedNull.parties.single.role, PartyRole.recipient);
      expect(savedNull.parties.single.amount, isNull);

      final savedCustom =
          txRepo.items.firstWhere((e) => e.id == 'tx-custom-alloc');
      expect(savedCustom.description, 'Loan Custom Renamed');
      expect(savedCustom.parties.single.role, PartyRole.recipient);
      expect(savedCustom.parties.single.amount?.paisa, 4000);
    });
  });

  group('Phase 4R-2 Fix 4: Strict Money.tryParsePkr validation', () {
    test('accepts valid integer, 1-2 decimal, and strictly grouped inputs including boundaries',
        () {
      expect(Money.tryParsePkr('0.01')?.paisa, 1);
      expect(Money.tryParsePkr('500')?.paisa, 50000);
      expect(Money.tryParsePkr('1,234.50')?.paisa, 123450);
      expect(Money.tryParsePkr('1,234.5')?.paisa, 123450);
      expect(Money.tryParsePkr('999,999,999.99')?.paisa, Money.maxPaisa);
      expect(Money.tryParsePkr('999999999.99')?.paisa, Money.maxPaisa);
      expect(Money.tryParsePkr('0', allowZero: true)?.paisa, 0);
      expect(Money.tryParsePkr('0.00', allowZero: true)?.paisa, 0);
      expect(Money.tryParsePkr('-0.00', allowZero: true, allowNegative: true)?.paisa, 0);
      expect(Money.tryParsePkr('-1,234.50', allowNegative: true)?.paisa, -123450);
    });

    test('rejects malformed grouping, extra decimals, scientific notation, sign violations, and overflow',
        () {
      const invalid = [
        '',
        '   ',
        '12,34',
        '1,,2',
        ',100',
        '100,',
        '1,23.45',
        '1.2,3',
        '1.234',
        '1e3',
        '1E3',
        '1,000,000,000.00',
        '9999999999.99',
        '0',
        '0.00',
        '-10.00',
        'abc',
      ];
      for (final raw in invalid) {
        expect(Money.tryParsePkr(raw), isNull, reason: 'Should reject "$raw"');
      }
      expect(
        Money.tryParsePkr('-1,000,000,000.00', allowNegative: true),
        isNull,
      );
      expect(Money.tryParsePkr('-0.00', allowZero: true), isNull);
    });
  });
}
