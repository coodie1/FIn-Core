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
import 'package:udhar_book/features/shared_expenses/add_shared_expense_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_dedup.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/features/statements/statement_builder_service.dart';
import 'package:udhar_book/features/statements/statement_models.dart';
import 'package:udhar_book/features/statements/whatsapp_statement_service.dart';
import 'package:udhar_book/presentation/udhar_app.dart';

class _MemTxRepo implements ITransactionRepository {
  final List<LedgerTransaction> items = [];
  bool failSave = false;
  bool failDelete = false;
  final List<String> events = [];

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
    events.add('tx.save:${transaction.id}');
    if (failSave) throw StateError('tx local save failed');
    items.removeWhere((e) => e.id == transaction.id);
    items.add(transaction);
  }

  @override
  Future<void> delete(String id) async {
    events.add('tx.delete:$id');
    if (failDelete) throw StateError('tx local delete failed');
    items.removeWhere((e) => e.id == id);
  }
}

class _MemExpRepo implements ISharedExpenseRepository {
  final List<SharedExpense> items = [];
  bool failSave = false;
  bool failDelete = false;
  final List<String> events = [];

  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((e) => e.workspaceId == workspaceId).toList();

  @override
  Future<void> save(SharedExpense expense) async {
    events.add('exp.save:${expense.id}');
    if (failSave) throw StateError('exp local save failed');
    items.removeWhere((e) => e.id == expense.id);
    items.add(expense);
  }

  @override
  Future<void> delete(String id) async {
    events.add('exp.delete:$id');
    if (failDelete) throw StateError('exp local delete failed');
    items.removeWhere((e) => e.id == id);
  }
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

class _ControlledQueue extends InMemorySyncQueue {
  int enqueueCalls = 0;
  int? failOnEnqueueCall;
  void Function(PendingSyncOperation op, int callNumber)? onAfterEnqueue;
  final List<PendingSyncOperation> enqueueOrder = [];

  @override
  Future<void> enqueue(PendingSyncOperation op) async {
    enqueueCalls++;
    if (failOnEnqueueCall == enqueueCalls) {
      throw StateError('Simulated queue enqueue failure #$enqueueCalls');
    }
    await super.enqueue(op);
    enqueueOrder.add(op);
    onAfterEnqueue?.call(op, enqueueCalls);
  }
}

class _RecordingSyncTransport implements ISyncTransport {
  final List<List<Map<String, dynamic>>> pushedBatches = [];
  Map<String, dynamic> Function(List<Map<String, dynamic>> changes)? onPush;

  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async =>
      {
        'entities': <String, dynamic>{},
        'max_version': sinceVersion,
        'has_more': false,
      };

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async {
    pushedBatches.add(changes);
    if (onPush != null) return onPush!(changes);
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
  }
}

void main() {
  const wsId = '11111111-1111-4111-8111-111111111111';
  const otherWsId = '22222222-2222-4222-8222-222222222222';
  const userId = '33333333-3333-4333-8333-333333333333';
  const txId = '44444444-4444-4444-8444-444444444444';
  const expId = '55555555-5555-4555-8555-555555555555';
  const personId = '66666666-6666-4666-8666-666666666666';

  LedgerTransaction makeTx({String id = txId, String workspace = wsId}) =>
      LedgerTransaction(
        id: id,
        workspaceId: workspace,
        type: TransactionType.sharedExpense,
        description: 'Flat Dinner',
        amount: Money.fromPaisa(10000),
        date: DateTime.utc(2026, 5, 10),
        parties: [
          TransactionParty(
            personId: personId,
            role: PartyRole.payer,
            amount: Money.fromPaisa(10000),
          ),
        ],
      );

  SharedExpense makeExp({
    String id = expId,
    String? transactionId = txId,
    String workspace = wsId,
  }) =>
      SharedExpense(
        id: id,
        workspaceId: workspace,
        transactionId: transactionId,
        description: 'Flat Dinner',
        totalAmount: Money.fromPaisa(10000),
        splitMethod: SplitMethod.equal,
        date: DateTime.utc(2026, 5, 10),
        participants: [
          ExpenseParticipant(
            personId: personId,
            assignedShare: Money.fromPaisa(10000),
            actualContribution: Money.fromPaisa(10000),
          ),
        ],
      );

  group('Phase 4R Tasks 1 & 2: Paired save ordering & rollback', () {
    test('persists and queues parent transaction before shared_expense and triggers sync once',
        () async {
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final queue = _ControlledQueue();
      final transport = _RecordingSyncTransport();
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (_, __) async {},
      );
      addTearDown(engine.dispose);

      final txRepo = HybridTransactionRepository(
        localRepo: txLocal,
        syncQueue: queue,
        syncEngine: engine,
        getUserId: () => userId,
      );
      final expRepo = HybridSharedExpenseRepository(
        localRepo: expLocal,
        syncQueue: queue,
        syncEngine: engine,
        getUserId: () => userId,
      );

      await saveSharedExpenseWithTransaction(
        txRepo: txRepo,
        expRepo: expRepo,
        transaction: makeTx(),
        expense: makeExp(),
      );

      // Give fire-and-forget sync a tick to complete.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(queue.enqueueOrder.map((o) => o.entityType).toList(), [
        'transaction',
        'shared_expense',
      ]);
      expect(
        queue.enqueueOrder[0].createdAt.isBefore(queue.enqueueOrder[1].createdAt),
        isTrue,
      );
      expect(queue.enqueueOrder[0].workspaceId, wsId);
      expect(queue.enqueueOrder[1].workspaceId, wsId);
      expect(queue.enqueueOrder[0].userId, userId);
      expect(queue.enqueueOrder[1].userId, userId);
      expect(transport.pushedBatches, hasLength(1));
      expect(
        transport.pushedBatches.single.map((c) => c['entity_type']).toList(),
        ['transaction', 'shared_expense'],
      );
    });

    test('identical createdAt with reverse UUID still orders transaction before shared_expense',
        () async {
      final queue = InMemorySyncQueue();
      final sameTs = DateTime.utc(2026, 5, 10, 12, 0);
      await queue.enqueue(PendingSyncOperation(
        id: '00000000-0000-4000-8000-000000000001', // smaller UUID!
        entityType: 'shared_expense',
        entityId: expId,
        action: 'upsert',
        snapshot: {'id': expId, 'transaction_id': txId},
        clientVersion: 1,
        createdAt: sameTs,
        workspaceId: wsId,
        userId: userId,
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'ffffffff-ffff-4fff-8fff-ffffffffffff', // larger UUID!
        entityType: 'transaction',
        entityId: txId,
        action: 'upsert',
        snapshot: {'id': txId},
        clientVersion: 1,
        createdAt: sameTs,
        workspaceId: wsId,
        userId: userId,
      ));

      final batch = await queue.peekBatch(workspaceId: wsId);
      expect(batch.map((o) => o.entityType).toList(), [
        'transaction',
        'shared_expense',
      ]);
    });

    test('signed-out paired save persists locally and enqueues zero cloud ops',
        () async {
      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final queue = _ControlledQueue();
      final txRepo = HybridTransactionRepository(
        localRepo: txLocal,
        syncQueue: queue,
        getUserId: () => null,
      );
      final expRepo = HybridSharedExpenseRepository(
        localRepo: expLocal,
        syncQueue: queue,
        getUserId: () => null,
      );

      await saveSharedExpenseWithTransaction(
        txRepo: txRepo,
        expRepo: expRepo,
        transaction: makeTx(),
        expense: makeExp(),
      );

      expect(txLocal.items, hasLength(1));
      expect(expLocal.items, hasLength(1));
      expect(await queue.count(), 0);
    });

    test('partial-write failure matrix cleans up locals and queue without touching unrelated ops',
        () async {
      final unrelatedOp = PendingSyncOperation(
        id: '99999999-9999-4999-8999-999999999999',
        entityType: 'person',
        entityId: personId,
        action: 'upsert',
        snapshot: {'id': personId, 'name': 'Ali'},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 1),
        workspaceId: wsId,
        userId: userId,
      );

      // 1. First local write fails
      {
        final txLocal = _MemTxRepo()..failSave = true;
        final expLocal = _MemExpRepo();
        final queue = _ControlledQueue();
        await queue.enqueue(unrelatedOp);
        await expectLater(
          saveSharedExpenseWithTransaction(
            txRepo: HybridTransactionRepository(
                localRepo: txLocal, syncQueue: queue, getUserId: () => userId),
            expRepo: HybridSharedExpenseRepository(
                localRepo: expLocal, syncQueue: queue, getUserId: () => userId),
            transaction: makeTx(),
            expense: makeExp(),
          ),
          throwsA(isA<PairedSaveException>()),
        );
        expect(txLocal.items, isEmpty);
        expect(expLocal.items, isEmpty);
        expect((await queue.peekBatch()).map((o) => o.id), [unrelatedOp.id]);
      }

      // 2. Second local write fails -> rolls back parent tx
      {
        final txLocal = _MemTxRepo();
        final expLocal = _MemExpRepo()..failSave = true;
        final queue = _ControlledQueue();
        await queue.enqueue(unrelatedOp);
        await expectLater(
          saveSharedExpenseWithTransaction(
            txRepo: HybridTransactionRepository(
                localRepo: txLocal, syncQueue: queue, getUserId: () => userId),
            expRepo: HybridSharedExpenseRepository(
                localRepo: expLocal, syncQueue: queue, getUserId: () => userId),
            transaction: makeTx(),
            expense: makeExp(),
          ),
          throwsA(isA<PairedSaveException>()),
        );
        expect(txLocal.items, isEmpty);
        expect(expLocal.items, isEmpty);
        expect((await queue.peekBatch()).map((o) => o.id), [unrelatedOp.id]);
      }

      // 3. First queue insert fails -> rolls back both locals
      {
        final txLocal = _MemTxRepo();
        final expLocal = _MemExpRepo();
        final queue = _ControlledQueue();
        await queue.enqueue(unrelatedOp);
        queue.failOnEnqueueCall = 2;
        await expectLater(
          saveSharedExpenseWithTransaction(
            txRepo: HybridTransactionRepository(
                localRepo: txLocal, syncQueue: queue, getUserId: () => userId),
            expRepo: HybridSharedExpenseRepository(
                localRepo: expLocal, syncQueue: queue, getUserId: () => userId),
            transaction: makeTx(),
            expense: makeExp(),
          ),
          throwsA(isA<PairedSaveException>()),
        );
        expect(txLocal.items, isEmpty);
        expect(expLocal.items, isEmpty);
        expect((await queue.peekBatch()).map((o) => o.id), [unrelatedOp.id]);
      }

      // 4. Second queue insert fails (txOp still queued) -> dequeues txOp, rolls back both locals
      {
        final txLocal = _MemTxRepo();
        final expLocal = _MemExpRepo();
        final queue = _ControlledQueue();
        await queue.enqueue(unrelatedOp);
        queue.failOnEnqueueCall = 3;
        await expectLater(
          saveSharedExpenseWithTransaction(
            txRepo: HybridTransactionRepository(
                localRepo: txLocal, syncQueue: queue, getUserId: () => userId),
            expRepo: HybridSharedExpenseRepository(
                localRepo: expLocal, syncQueue: queue, getUserId: () => userId),
            transaction: makeTx(),
            expense: makeExp(),
          ),
          throwsA(isA<PairedSaveException>()),
        );
        expect(txLocal.items, isEmpty);
        expect(expLocal.items, isEmpty);
        expect((await queue.peekBatch()).map((o) => o.id), [unrelatedOp.id]);
      }

      // 5. Second queue insert fails after durably staged txOp disappears externally ->
      //    txOp was persisted with staged=true so no SyncEngine could dispatch it;
      //    no spurious compensating delete is emitted and unrelated op remains intact.
      {
        final txLocal = _MemTxRepo();
        final expLocal = _MemExpRepo();
        final queue = _ControlledQueue();
        await queue.enqueue(unrelatedOp);
        bool? sawStagedParent;
        queue.onAfterEnqueue = (op, call) {
          if (call == 2) {
            sawStagedParent = op.staged;
            queue.dequeue([op.id]);
          }
        };
        queue.failOnEnqueueCall = 3;
        await expectLater(
          saveSharedExpenseWithTransaction(
            txRepo: HybridTransactionRepository(
                localRepo: txLocal, syncQueue: queue, getUserId: () => userId),
            expRepo: HybridSharedExpenseRepository(
                localRepo: expLocal, syncQueue: queue, getUserId: () => userId),
            transaction: makeTx(),
            expense: makeExp(),
          ),
          throwsA(isA<PairedSaveException>()),
        );
        expect(sawStagedParent, isTrue);
        expect(txLocal.items, isEmpty);
        expect(expLocal.items, isEmpty);
        final remaining = await queue.peekBatch();
        expect(remaining.map((o) => o.id).toList(), [unrelatedOp.id]);
      }

      // 5b. HybridTransactionRepository.delete uses actual non-default workspaceId
      {
        final txLocal = _MemTxRepo();
        final tx = makeTx(workspace: otherWsId);
        await txLocal.save(tx);
        final queue = _ControlledQueue();
        final repo = HybridTransactionRepository(
          localRepo: txLocal,
          syncQueue: queue,
          getUserId: () => userId,
        );
        await repo.delete(tx.id);
        final ops = await queue.peekBatch();
        expect(ops, hasLength(1));
        expect(ops.single.action, 'delete');
        expect(ops.single.entityType, 'transaction');
        expect(ops.single.entityId, tx.id);
        expect(ops.single.workspaceId, otherWsId);
        expect(ops.single.workspaceId, isNot('default-workspace'));
      }

      // 6. Compensation failure reports rollbackIncomplete == true
      {
        final txLocal = _MemTxRepo()..failDelete = true;
        final expLocal = _MemExpRepo()..failSave = true;
        final queue = _ControlledQueue();
        await expectLater(
          saveSharedExpenseWithTransaction(
            txRepo: HybridTransactionRepository(
                localRepo: txLocal, syncQueue: queue, getUserId: () => userId),
            expRepo: HybridSharedExpenseRepository(
                localRepo: expLocal, syncQueue: queue, getUserId: () => userId),
            transaction: makeTx(),
            expense: makeExp(),
          ),
          throwsA(
            isA<PairedSaveException>()
                .having((e) => e.rollbackIncomplete, 'rollbackIncomplete', isTrue),
          ),
        );
        expect(txLocal.items, hasLength(1));
      }
    });

    test('HybridSharedExpenseRepository.delete uses actual non-default workspaceId',
        () async {
      final expLocal = _MemExpRepo();
      await expLocal.save(makeExp(workspace: otherWsId));
      final queue = _ControlledQueue();
      final repo = HybridSharedExpenseRepository(
        localRepo: expLocal,
        syncQueue: queue,
        getUserId: () => userId,
      );

      await repo.delete(expId);
      final ops = await queue.peekBatch();
      expect(ops, hasLength(1));
      expect(ops.single.action, 'delete');
      expect(ops.single.workspaceId, otherWsId);
    });

    test('transient retryable server conflict retains operation instead of quarantining',
        () async {
      final queue = InMemorySyncQueue();
      final transport = _RecordingSyncTransport()
        ..onPush = (changes) => {
              'accepted': const [],
              'conflicts': [
                {
                  'entity_id': changes.first['entity_id'],
                  'entity_type': changes.first['entity_type'],
                  'resolution': 'retryable',
                  'server_state': {
                    'error': 'Temporary database error. Please retry synchronization.',
                    'retryable': true,
                  },
                  'server_version': 0,
                },
              ],
              'rolled_back': const [],
            };
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => userId,
        onApplyPulledEntities: (_, __) async {},
      );
      addTearDown(engine.dispose);

      await queue.enqueue(PendingSyncOperation(
        id: '77777777-7777-4777-8777-777777777777',
        entityType: 'transaction',
        entityId: txId,
        action: 'upsert',
        snapshot: makeTx().toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 5, 10),
        workspaceId: wsId,
        userId: userId,
      ));

      await engine.synchronize(wsId);
      expect(await queue.quarantinedCount(), 0);
      final remaining = await queue.peekBatch(workspaceId: wsId);
      expect(remaining, hasLength(1));
      expect(remaining.single.retryCount, 1);
    });

    testWidgets('UI callback exception after save never rolls back committed data',
        (tester) async {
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

      final txLocal = _MemTxRepo();
      final expLocal = _MemExpRepo();
      final person = Person(id: personId, name: 'Ali');
      final ws = Workspace(id: wsId, name: 'Flat 4B');

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ITransactionRepository>.value(value: txLocal),
            Provider<ISharedExpenseRepository>.value(value: expLocal),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showAddSharedExpenseDialog(
                    ctx,
                    people: [person],
                    workspaces: [ws],
                    activeWorkspaceName: 'Flat 4B',
                    onExpenseAdded: () =>
                        throw StateError('Simulated UI callback failure'),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(AddSharedExpenseKeys.amountField), '1200');
      await tester.enterText(find.byKey(AddSharedExpenseKeys.descField), 'Shared Dinner');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(AddSharedExpenseKeys.submitButton));
      await tester.pumpAndSettle();

      // Consume the expected UI callback exception.
      expect(tester.takeException(), isA<StateError>());
      expect(txLocal.items, hasLength(1));
      expect(expLocal.items, hasLength(1));
      expect(expLocal.events.where((e) => e.startsWith('exp.delete')), isEmpty);
      expect(txLocal.events.where((e) => e.startsWith('tx.delete')), isEmpty);
      // Allow the post-save confirmation toast auto-dismiss timer to complete.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });

  group('Phase 4R Task 3: One-to-one expense deduplication', () {
    final day = DateTime.utc(2025, 5, 10);
    final txT = LedgerTransaction(
      id: 'tx-T',
      workspaceId: wsId,
      type: TransactionType.sharedExpense,
      description: 'Lunch',
      amount: Money.fromPaisa(10000),
      date: day,
    );
    final expA = SharedExpense(
      id: 'exp-A',
      workspaceId: wsId,
      transactionId: 'tx-T',
      description: 'Lunch',
      totalAmount: Money.fromPaisa(10000),
      splitMethod: SplitMethod.equal,
      date: day,
      participants: [
        ExpenseParticipant(
          personId: 'P1',
          assignedShare: Money.fromPaisa(10000),
          actualContribution: Money.fromPaisa(10000),
        ),
      ],
    );
    final expB = SharedExpense(
      id: 'exp-B',
      workspaceId: wsId,
      description: 'Lunch',
      totalAmount: Money.fromPaisa(10000),
      splitMethod: SplitMethod.equal,
      date: day,
      participants: [
        ExpenseParticipant(
          personId: 'P2',
          assignedShare: Money.fromPaisa(10000),
          actualContribution: Money.fromPaisa(10000),
        ),
      ],
    );

    test('explicit pair + identical standalone expense counts 20,000 paisa regardless of order',
        () {
      final ws = Workspace(id: wsId, name: 'Flat');
      for (final ordered in [
        [expA, expB],
        [expB, expA],
      ]) {
        final standalone = selectStandaloneSharedExpenses(
          expenses: ordered,
          transactions: [txT],
        );
        expect(standalone.map((e) => e.id).toList(), ['exp-B']);

        final analytics = BudgetAnalyticsEngine.computeAnalytics(
          month: 5,
          year: 2025,
          workspaceId: wsId,
          transactions: [txT],
          sharedExpenses: ordered,
          recurringBills: const [],
          budgets: const [],
          people: [Person(id: 'P1', name: 'P1'), Person(id: 'P2', name: 'P2')],
        );
        expect(analytics.totalSpent.paisa, 20000);

        final stmt = StatementBuilderService.buildWorkspaceStatement(
          workspace: ws,
          allTransactions: [txT],
          sharedExpenses: ordered,
          recurringBills: const [],
          period: StatementPeriod.thisMonth,
          referenceDate: DateTime(2025, 5, 25),
        );
        expect(stmt.totalDebit.paisa, 20000);
        expect(stmt.closingBalance.paisa, 20000);
      }
    });

    test('rejects cross-workspace, different date/amount, and preserves missing explicit link',
        () {
      final crossWsExp = makeExp(id: 'cross-ws', transactionId: txT.id, workspace: otherWsId);
      final diffDateExp = SharedExpense(
        id: 'diff-date',
        workspaceId: wsId,
        description: 'Lunch',
        totalAmount: Money.fromPaisa(10000),
        splitMethod: SplitMethod.equal,
        date: DateTime.utc(2025, 5, 11),
        participants: expB.participants,
      );
      final diffAmtExp = SharedExpense(
        id: 'diff-amt',
        workspaceId: wsId,
        description: 'Lunch',
        totalAmount: Money.fromPaisa(10001),
        splitMethod: SplitMethod.equal,
        date: day,
        participants: expB.participants,
      );
      final missingRefExp = makeExp(id: 'missing-ref', transactionId: 'no-such-tx');

      final standalone = selectStandaloneSharedExpenses(
        expenses: [crossWsExp, diffDateExp, diffAmtExp, missingRefExp],
        transactions: [txT],
      );
      expect(
        standalone.map((e) => e.id).toSet(),
        {'cross-ws', 'diff-date', 'diff-amt', 'missing-ref'},
      );
    });

    test('two identical genuine standalone expenses remain distinct', () {
      final s1 = SharedExpense(
        id: 's1',
        workspaceId: wsId,
        description: 'Tea',
        totalAmount: Money.fromPaisa(10000),
        splitMethod: SplitMethod.equal,
        date: day,
        participants: expB.participants,
      );
      final s2 = SharedExpense(
        id: 's2',
        workspaceId: wsId,
        description: 'Tea',
        totalAmount: Money.fromPaisa(10000),
        splitMethod: SplitMethod.equal,
        date: day,
        participants: expB.participants,
      );
      final standalone = selectStandaloneSharedExpenses(
        expenses: [s1, s2],
        transactions: const [],
      );
      expect(standalone, hasLength(2));
    });
  });

  group('Phase 4R Task 4: Exact paisa parsing & allocation preservation', () {
    test('Money.toDecimalString and tryParsePkr preserve exact paisa and reject invalid inputs',
        () {
      expect(Money.fromPaisa(12345).toDecimalString(), '123.45');
      expect(Money.fromPaisa(50099).toDecimalString(), '500.99');
      expect(Money.fromPaisa(1).toDecimalString(), '0.01');
      expect(Money.fromPaisa(50000).toDecimalString(), '500');

      expect(Money.tryParsePkr('123.45')?.paisa, 12345);
      expect(Money.tryParsePkr('500.99')?.paisa, 50099);
      expect(Money.tryParsePkr('0.01')?.paisa, 1);
      expect(Money.tryParsePkr('500')?.paisa, 50000);
      expect(Money.tryParsePkr('1,234.50')?.paisa, 123450);

      expect(Money.tryParsePkr('12.345'), isNull);
      expect(Money.tryParsePkr('0'), isNull);
      expect(Money.tryParsePkr('-5.00'), isNull);
      expect(Money.tryParsePkr('abc'), isNull);
      expect(Money.tryParsePkr('9999999999.99'), isNull);
    });

    testWidgets('description-only edit on PKR 123.45 preserves exact paisa and metadata',
        (tester) async {
      final tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('udhar_p4r_edit_'),
      );
      await tester.runAsync(() async {
        Hive.init(tempDir!.path);
      });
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

      final qBox = await tester.runAsync(() => Hive.openBox<String>('p4r_edit_q'));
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
        transport: _RecordingSyncTransport(),
        isAuthenticated: () => false,
        getActiveUserId: () => null,
        getActiveSessionId: () => null,
        onApplyPulledEntities: (_, __) async {},
      );
      addTearDown(syncEngine.dispose);

      final p1 = Person(id: 'p-1', name: 'Ali');
      final p2 = Person(id: 'p-2', name: 'Sara');
      final ws = Workspace(id: wsId, name: 'Home');
      final tx = LedgerTransaction(
        id: 'tx-paisa',
        workspaceId: wsId,
        type: TransactionType.sharedExpense,
        description: 'Grocery Split',
        amount: Money.fromPaisa(12345),
        date: DateTime.utc(2026, 5, 10),
        paymentMethod: PaymentMethod.cash,
        notes: 'Keep me',
        createdBy: 'creator-1',
        parties: [
          TransactionParty(
              personId: p1.id, role: PartyRole.payer, amount: Money.fromPaisa(12345)),
          TransactionParty(
              personId: p2.id, role: PartyRole.participant, amount: Money.fromPaisa(6172)),
        ],
      );

      final txRepo = _MemTxRepo()..items.add(tx);
      final personRepo = _MemPersonRepo()..items.addAll([p1, p2]);
      final wsRepo = _MemWorkspaceRepo()..items.add(ws);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthSessionService>.value(value: authService),
            Provider<SessionSecurityManager>.value(value: securityManager),
            Provider<SyncEngine>.value(value: syncEngine),
            Provider<ITransactionRepository>.value(value: txRepo),
            Provider<IPersonRepository>.value(value: personRepo),
            Provider<IWorkspaceRepository>.value(value: wsRepo),
            Provider<ISharedExpenseRepository>.value(value: _MemExpRepo()),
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
      await tester.tap(find.text('Transactions').first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Grocery Split'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('123.45'), findsOneWidget);
      expect(
        find.textContaining('multiple parties'),
        findsOneWidget,
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'Grocery Split'),
        'Grocery Split Updated',
      );
      await tester.tap(find.text('Save Changes'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));

      await tester.runAsync(() async {
        await Hive.close();
        if (tempDir!.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final saved = txRepo.items.single;
      expect(saved.description, 'Grocery Split Updated');
      expect(saved.amount.paisa, 12345);
      expect(saved.parties, hasLength(2));
      expect(saved.parties[0].amount?.paisa, 12345);
      expect(saved.parties[0].role, PartyRole.payer);
      expect(saved.parties[1].amount?.paisa, 6172);
      expect(saved.parties[1].role, PartyRole.participant);
      expect(saved.notes, 'Keep me');
      expect(saved.createdBy, 'creator-1');
    });
  });

  group('Phase 4R Task 5: Recurring bill statement accounting', () {
    test('unpaid and partially paid bills remain informational and never inflate spending',
        () {
      final ws = Workspace(id: wsId, name: 'Flat 4B', type: WorkspaceType.household);
      final bill = RecurringBill(
        id: 'bill-rent',
        workspaceId: wsId,
        title: 'Monthly Rent',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(3000000),
        dueDay: 10,
        nextDueDate: DateTime.utc(2026, 5, 10),
        members: [
          RecurringBillMember(
            personId: 'p1',
            shareAmount: Money.fromPaisa(1500000),
            isPaid: true,
          ),
          RecurringBillMember(
            personId: 'p2',
            shareAmount: Money.fromPaisa(1500000),
            isPaid: false,
          ),
        ],
      );
      final otherWsBill = RecurringBill(
        id: 'bill-other',
        workspaceId: otherWsId,
        title: 'Other Flat Wifi',
        category: RecurringCategory.internet,
        totalAmount: Money.fromPaisa(500000),
        dueDay: 10,
        nextDueDate: DateTime.utc(2026, 5, 10),
        members: [
          RecurringBillMember(
            personId: 'p1',
            shareAmount: Money.fromPaisa(500000),
          ),
        ],
      );

      final stmt = StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: const [],
        sharedExpenses: const [],
        recurringBills: [bill, otherWsBill],
        period: StatementPeriod.thisMonth,
        referenceDate: DateTime(2026, 5, 25),
      );

      expect(stmt.items, isEmpty);
      expect(stmt.totalDebit.paisa, 0);
      expect(stmt.totalCredit.paisa, 0);
      expect(stmt.closingBalance.paisa, 0);
      expect(stmt.scheduledObligations, hasLength(1));
      expect(stmt.scheduledObligations.single.title, 'Monthly Rent');
      expect(stmt.scheduledObligations.single.unpaidAmount.paisa, 1500000);
      expect(stmt.scheduledObligations.single.paidMembersCount, 1);

      final analytics = BudgetAnalyticsEngine.computeAnalytics(
        month: 5,
        year: 2026,
        workspaceId: wsId,
        transactions: const [],
        sharedExpenses: const [],
        recurringBills: [bill, otherWsBill],
        budgets: const [],
        people: const [],
      );
      expect(analytics.totalSpent.paisa, 0);
      expect(analytics.upcomingBillsObligation.paisa, 1500000);

      final waText = WhatsAppStatementService.generateWorkspaceWhatsAppText(stmt);
      expect(waText, contains('Total Group Spending: Rs 0'));
      expect(waText, contains('Scheduled Obligations (not included in spending)'));
      expect(waText, contains('Monthly Rent'));
    });
  });
}
