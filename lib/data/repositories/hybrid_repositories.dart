import 'package:uuid/uuid.dart';
import '../../core/domain/entities.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/sync_models.dart';
import '../../core/sync/sync_queue.dart';
import '../../domain/repositories/repositories.dart';
import '../../features/budgeting/budget_models.dart';
import '../../features/reminders/reminder_model.dart';
import '../../features/shared_expenses/shared_expense_models.dart';

class HybridPersonRepository implements IPersonRepository {
  final IPersonRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String activeWorkspaceId;
  final String? Function()? getUserId;

  HybridPersonRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId = 'default-workspace',
    this.getUserId,
  });

  @override
  Future<List<Person>> getAll() => localRepo.getAll();

  @override
  Future<Person?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(Person person) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.save(person);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'person',
      entityId: person.id,
      action: 'upsert',
      snapshot: person.toJson(),
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: activeWorkspaceId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  @override
  Future<void> delete(String id) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.delete(id);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'person',
      entityId: id,
      action: 'delete',
      snapshot: {'id': id, 'is_deleted': true},
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: activeWorkspaceId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  void _safeSync(String workspaceId) {
    syncEngine
        ?.synchronize(workspaceId)
        .catchError((_) => SyncResult(success: false));
  }
}

class HybridTransactionRepository implements ITransactionRepository {
  final ITransactionRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? Function()? getUserId;

  HybridTransactionRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
  });

  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<LedgerTransaction?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(LedgerTransaction transaction) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.save(transaction);
    final wsId = transaction.workspaceId ?? 'default-workspace';

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'transaction',
      entityId: transaction.id,
      action: 'upsert',
      snapshot: transaction.toJson(),
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: wsId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  @override
  Future<void> delete(String id) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    final existing = await localRepo.getById(id);
    final wsId = existing?.workspaceId ?? 'default-workspace';

    await localRepo.delete(id);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'transaction',
      entityId: id,
      action: 'delete',
      snapshot: {'id': id, 'is_deleted': true},
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: wsId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  void _safeSync(String workspaceId) {
    syncEngine
        ?.synchronize(workspaceId)
        .catchError((_) => SyncResult(success: false));
  }
}

class HybridSharedExpenseRepository implements ISharedExpenseRepository {
  final ISharedExpenseRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? Function()? getUserId;

  HybridSharedExpenseRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
  });

  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<void> save(SharedExpense expense) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.save(expense);
    final wsId = expense.workspaceId ?? 'default-workspace';

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'shared_expense',
      entityId: expense.id,
      action: 'upsert',
      snapshot: expense.toJson(),
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: wsId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  @override
  Future<void> delete(String id) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.delete(id);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'shared_expense',
      entityId: id,
      action: 'delete',
      snapshot: {'id': id, 'is_deleted': true},
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: 'default-workspace',
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync('default-workspace');
  }

  void _safeSync(String workspaceId) {
    syncEngine
        ?.synchronize(workspaceId)
        .catchError((_) => SyncResult(success: false));
  }
}

class HybridWorkspaceRepository implements IWorkspaceRepository {
  final IWorkspaceRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? Function()? getUserId;

  HybridWorkspaceRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
  });

  @override
  Future<List<Workspace>> getAll() => localRepo.getAll();

  @override
  Future<Workspace?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(Workspace workspace) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.save(workspace);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'workspace',
      entityId: workspace.id,
      action: 'upsert',
      snapshot: workspace.toJson(),
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: workspace.id,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(workspace.id);
  }

  @override
  Future<void> delete(String id) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.delete(id);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'workspace',
      entityId: id,
      action: 'delete',
      snapshot: {'id': id, 'is_deleted': true},
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: id,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(id);
  }

  void _safeSync(String workspaceId) {
    syncEngine
        ?.synchronize(workspaceId)
        .catchError((_) => SyncResult(success: false));
  }
}

class HybridSettlementRepository implements ISettlementRepository {
  final ISettlementRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String activeWorkspaceId;
  final String? Function()? getUserId;

  HybridSettlementRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId = 'default-workspace',
    this.getUserId,
  });

  @override
  Future<List<Settlement>> getAll() => localRepo.getAll();

  @override
  Future<void> save(Settlement settlement) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.save(settlement);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'settlement',
      entityId: settlement.id,
      action: 'upsert',
      snapshot: settlement.toJson(),
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: activeWorkspaceId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  @override
  Future<void> delete(String id) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.delete(id);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'settlement',
      entityId: id,
      action: 'delete',
      snapshot: {'id': id, 'is_deleted': true},
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: activeWorkspaceId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  void _safeSync(String workspaceId) {
    syncEngine
        ?.synchronize(workspaceId)
        .catchError((_) => SyncResult(success: false));
  }
}

class HybridReminderRepository implements IReminderRepository {
  final IReminderRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String activeWorkspaceId;
  final String? Function()? getUserId;

  HybridReminderRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId = 'default-workspace',
    this.getUserId,
  });

  @override
  Future<List<ScheduledReminder>> getAll() => localRepo.getAll();

  @override
  Future<List<ScheduledReminder>> getPendingReminders() =>
      localRepo.getPendingReminders();

  @override
  Future<void> save(ScheduledReminder reminder) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.save(reminder);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'reminder',
      entityId: reminder.id,
      action: 'upsert',
      snapshot: reminder.toJson(),
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: activeWorkspaceId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  @override
  Future<void> delete(String id) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.delete(id);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'reminder',
      entityId: id,
      action: 'delete',
      snapshot: {'id': id, 'is_deleted': true},
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: activeWorkspaceId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  void _safeSync(String workspaceId) {
    syncEngine
        ?.synchronize(workspaceId)
        .catchError((_) => SyncResult(success: false));
  }
}

class HybridRecurringBillRepository implements IRecurringBillRepository {
  final IRecurringBillRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? Function()? getUserId;
  Future<void> _writeChain = Future.value();

  HybridRecurringBillRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
  });

  Future<T> _serializeLocalWrite<T>(Future<T> Function() action) {
    final next = _writeChain.then((_) => action());
    _writeChain = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<RecurringBill?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(RecurringBill bill) => _serializeLocalWrite(() async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    final existing = await localRepo.getById(bill.id);
    final wsId = bill.workspaceId ?? existing?.workspaceId ?? 'default-workspace';

    final queueInspection = await _inspectAndSupersedeFailedQueueOps(
      entityId: bill.id,
      workspaceId: wsId,
    );
    if (queueInspection.supersededKeys.isNotEmpty) {
      await syncQueue.dequeue(queueInspection.supersededKeys);
    }

    final confirmedVersion = _resolveConfirmedVersion(
      billId: bill.id,
      incoming: bill,
      existing: existing,
    );
    final pendingUpserts = queueInspection.activeUpserts;

    final int clientVersion;
    if (confirmedVersion > 0) {
      clientVersion = confirmedVersion + pendingUpserts;
    } else {
      clientVersion = pendingUpserts == 0 ? 1 : pendingUpserts;
    }

    final int persistedVersion =
        confirmedVersion > bill.version ? confirmedVersion : bill.version;
    final RecurringBill billToSave = confirmedVersion > 0
        ? bill.copyWith(
            version: persistedVersion,
            syncedVersion: confirmedVersion,
          )
        : bill;

    await localRepo.save(billToSave);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'recurring_bill',
      entityId: billToSave.id,
      action: 'upsert',
      snapshot: billToSave.toJson(),
      clientVersion: clientVersion,
      createdAt: _monotonicOperationTime(queueInspection.latestCreatedAt),
      workspaceId: wsId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  });

  @override
  Future<void> delete(String id) => _serializeLocalWrite(() async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    final existing = await localRepo.getById(id);
    final wsId = existing?.workspaceId ?? 'default-workspace';

    final queueInspection = await _inspectAndSupersedeFailedQueueOps(
      entityId: id,
      workspaceId: wsId,
    );
    if (queueInspection.supersededKeys.isNotEmpty) {
      await syncQueue.dequeue(queueInspection.supersededKeys);
    }

    final confirmedVersion = _resolveConfirmedVersion(
      entityIdForDelete: id,
      existing: existing,
    );
    final pendingUpserts = queueInspection.activeUpserts;
    final int clientVersion = confirmedVersion > 0
        ? confirmedVersion + pendingUpserts
        : (pendingUpserts == 0 ? 1 : pendingUpserts);

    await localRepo.delete(id);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'recurring_bill',
      entityId: id,
      action: 'delete',
      snapshot: {'id': id, 'is_deleted': true},
      clientVersion: clientVersion,
      createdAt: _monotonicOperationTime(queueInspection.latestCreatedAt),
      workspaceId: wsId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  });

  int _resolveConfirmedVersion({
    String? billId,
    String? entityIdForDelete,
    RecurringBill? incoming,
    RecurringBill? existing,
  }) {
    final targetId = billId ?? entityIdForDelete!;
    final engineVer =
        syncEngine?.knownEntityVersion('recurring_bill', targetId) ?? 0;
    final storedSynced = existing?.syncedVersion ?? 0;
    final incomingSynced = incoming?.syncedVersion ?? 0;
    final explicitExisting =
        (existing != null && existing.version > 1) ? existing.version : 0;
    final explicitIncoming =
        (incoming != null && incoming.version > 1) ? incoming.version : 0;
    var best = engineVer;
    if (storedSynced > best) best = storedSynced;
    if (incomingSynced > best) best = incomingSynced;
    if (explicitExisting > best) best = explicitExisting;
    if (explicitIncoming > best) best = explicitIncoming;
    return best;
  }

  Future<
      ({
        int activeUpserts,
        List<String> supersededKeys,
        DateTime? latestCreatedAt,
      })> _inspectAndSupersedeFailedQueueOps({
    required String entityId,
    required String workspaceId,
  }) async {
    final queued = await syncQueue.peekBatch(
      limit: 10000,
      workspaceId: workspaceId,
    );
    final supersededKeys = <String>[];
    var activeUpserts = 0;
    var seenFailedOp = false;
    DateTime? latestCreatedAt;
    for (final op in queued) {
      if (latestCreatedAt == null || op.createdAt.isAfter(latestCreatedAt)) {
        latestCreatedAt = op.createdAt;
      }
      if ((op.entityType == 'recurring_bill' ||
              op.entityType == 'recurring_bills') &&
          op.entityId == entityId) {
        final isPendingDequeue =
            syncEngine?.isOperationPendingDequeue(op.effectiveStorageKey) ??
                false;
        if (isPendingDequeue) {
          continue;
        }
        if (op.retryCount > 0) {
          // A newer local save/delete supersedes prior rejected/failed attempts
          // so rejected mutations never advance clientVersion or poison repairs.
          supersededKeys.add(op.effectiveStorageKey);
          seenFailedOp = true;
        } else if (op.action == 'upsert') {
          if (seenFailedOp) {
            // Trailing same-entity upserts built atop a failed attempt hold stale
            // snapshots and speculative versions; replace them with this repair.
            supersededKeys.add(op.effectiveStorageKey);
          } else {
            activeUpserts++;
          }
        }
      }
    }
    return (
      activeUpserts: activeUpserts,
      supersededKeys: supersededKeys,
      latestCreatedAt: latestCreatedAt,
    );
  }

  static DateTime _monotonicOperationTime(DateTime? latestExisting) {
    final now = DateTime.now();
    if (latestExisting != null && !now.isAfter(latestExisting)) {
      return latestExisting.add(const Duration(microseconds: 1));
    }
    return now;
  }

  void _safeSync(String workspaceId) {
    syncEngine
        ?.synchronize(workspaceId)
        .catchError((_) => SyncResult(success: false));
  }
}

class HybridBudgetRepository implements IBudgetRepository {
  final IBudgetRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? Function()? getUserId;

  HybridBudgetRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
  });

  @override
  Future<List<CategoryBudget>> getAll(
          {String? workspaceId, int? month, int? year}) =>
      localRepo.getAll(workspaceId: workspaceId, month: month, year: year);

  @override
  Future<CategoryBudget?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(CategoryBudget budget) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.save(budget);
    final wsId = budget.workspaceId ?? 'default-workspace';

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'category_budget',
      entityId: budget.id,
      action: 'upsert',
      snapshot: budget.toJson(),
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: wsId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  @override
  Future<void> delete(String id) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    final existing = await localRepo.getById(id);
    final wsId = existing?.workspaceId ?? 'default-workspace';

    await localRepo.delete(id);

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'category_budget',
      entityId: id,
      action: 'delete',
      snapshot: {'id': id, 'is_deleted': true},
      clientVersion: 1,
      createdAt: DateTime.now(),
      workspaceId: wsId,
      userId: userId,
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  void _safeSync(String workspaceId) {
    syncEngine
        ?.synchronize(workspaceId)
        .catchError((_) => SyncResult(success: false));
  }
}
