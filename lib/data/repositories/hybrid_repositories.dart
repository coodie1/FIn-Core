import 'package:uuid/uuid.dart';
import '../../core/domain/entities.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/sync_models.dart';
import '../../core/sync/sync_queue.dart';
import '../../core/workspaces/active_workspace_controller.dart';
import '../../domain/repositories/repositories.dart';
import '../../features/budgeting/budget_models.dart';
import '../../features/reminders/reminder_model.dart';
import '../../features/shared_expenses/shared_expense_models.dart';

/// Resolves the workspace ID for cloud sync enqueuing.
///
/// Guarantees:
/// - Rejects placeholder IDs (`'default-workspace'`, `'all'`, empty strings) so
///   synthetic IDs are never enqueued or dispatched to PostgreSQL.
/// - When [requireCloudUuid] is true (live cloud mode wired by `main.dart`),
///   requires a valid RFC-4122 server-issued UUID; otherwise returns `null` so
///   the mutation stays safely saved locally without corrupting the sync queue.
String? _resolveSyncWorkspaceId({
  String? entityWorkspaceId,
  String? Function()? getActiveWorkspaceId,
  String? explicitFallback,
  bool requireCloudUuid = false,
}) {
  final candidates = <String?>[
    entityWorkspaceId,
    getActiveWorkspaceId?.call(),
    explicitFallback,
  ];
  for (final raw in candidates) {
    final trimmed = raw?.trim();
    if (trimmed == null || WorkspaceIdValidator.isPlaceholder(trimmed)) {
      continue;
    }
    if (requireCloudUuid && !WorkspaceIdValidator.isValidUuid(trimmed)) {
      continue;
    }
    return trimmed;
  }
  return null;
}

class HybridPersonRepository implements IPersonRepository {
  final IPersonRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? activeWorkspaceId;
  final String? Function()? getActiveWorkspaceId;
  final String? Function()? getUserId;
  final bool requireCloudUuid;

  HybridPersonRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId,
    this.getActiveWorkspaceId,
    this.getUserId,
    this.requireCloudUuid = false,
  });

  String? _effectiveWorkspaceId() => _resolveSyncWorkspaceId(
        getActiveWorkspaceId: getActiveWorkspaceId,
        explicitFallback: activeWorkspaceId,
        requireCloudUuid: requireCloudUuid,
      );

  @override
  Future<List<Person>> getAll() => localRepo.getAll();

  @override
  Future<Person?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(Person person) async {
    await localRepo.save(person);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _effectiveWorkspaceId();
    if (wsId == null) {
      return;
    }

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'person',
      entityId: person.id,
      action: 'upsert',
      snapshot: person.toJson(),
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
    await localRepo.delete(id);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _effectiveWorkspaceId();
    if (wsId == null) {
      return;
    }

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'person',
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

class HybridTransactionRepository implements ITransactionRepository {
  final ITransactionRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? Function()? getUserId;
  final String? Function()? getActiveWorkspaceId;
  final bool requireCloudUuid;

  HybridTransactionRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
    this.getActiveWorkspaceId,
    this.requireCloudUuid = false,
  });

  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<LedgerTransaction?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(LedgerTransaction transaction) async {
    await localRepo.save(transaction);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: transaction.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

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
    final existing = await localRepo.getById(id);
    await localRepo.delete(id);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: existing?.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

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
  final String? Function()? getActiveWorkspaceId;
  final bool requireCloudUuid;

  HybridSharedExpenseRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
    this.getActiveWorkspaceId,
    this.requireCloudUuid = false,
  });

  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<void> save(SharedExpense expense) async {
    await localRepo.save(expense);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: expense.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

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
    final existing = (await localRepo.getAll())
        .where((e) => e.id == id)
        .firstOrNull;
    await localRepo.delete(id);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: existing?.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'shared_expense',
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
    await localRepo.save(workspace);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }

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
    await localRepo.delete(id);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }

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
  final String? activeWorkspaceId;
  final String? Function()? getActiveWorkspaceId;
  final String? Function()? getUserId;
  final bool requireCloudUuid;

  HybridSettlementRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId,
    this.getActiveWorkspaceId,
    this.getUserId,
    this.requireCloudUuid = false,
  });

  @override
  Future<List<Settlement>> getAll() => localRepo.getAll();

  @override
  Future<void> save(Settlement settlement) async {
    await localRepo.save(settlement);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: settlement.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      explicitFallback: activeWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'settlement',
      entityId: settlement.id,
      action: 'upsert',
      snapshot: settlement.toJson(),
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
    final existing = (await localRepo.getAll())
        .where((s) => s.id == id)
        .firstOrNull;
    await localRepo.delete(id);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: existing?.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      explicitFallback: activeWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'settlement',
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

class HybridReminderRepository implements IReminderRepository {
  final IReminderRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? activeWorkspaceId;
  final String? Function()? getActiveWorkspaceId;
  final String? Function()? getUserId;
  final bool requireCloudUuid;

  HybridReminderRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId,
    this.getActiveWorkspaceId,
    this.getUserId,
    this.requireCloudUuid = false,
  });

  @override
  Future<List<ScheduledReminder>> getAll() => localRepo.getAll();

  @override
  Future<List<ScheduledReminder>> getPendingReminders() =>
      localRepo.getPendingReminders();

  @override
  Future<void> save(ScheduledReminder reminder) async {
    await localRepo.save(reminder);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: reminder.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      explicitFallback: activeWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'reminder',
      entityId: reminder.id,
      action: 'upsert',
      snapshot: reminder.toJson(),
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
    final existing = (await localRepo.getAll())
        .where((r) => r.id == id)
        .firstOrNull;
    await localRepo.delete(id);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: existing?.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      explicitFallback: activeWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'reminder',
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

class HybridRecurringBillRepository implements IRecurringBillRepository {
  final IRecurringBillRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String? Function()? getUserId;
  final String? Function()? getActiveWorkspaceId;
  final bool requireCloudUuid;
  Future<void> _writeChain = Future.value();

  HybridRecurringBillRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
    this.getActiveWorkspaceId,
    this.requireCloudUuid = false,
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
      await localRepo.save(bill);
      return;
    }
    final existing = await localRepo.getById(bill.id);
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: bill.workspaceId ?? existing?.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      await localRepo.save(bill);
      return;
    }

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
      await localRepo.delete(id);
      return;
    }
    final existing = await localRepo.getById(id);
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: existing?.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      await localRepo.delete(id);
      return;
    }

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
  final String? Function()? getActiveWorkspaceId;
  final bool requireCloudUuid;

  HybridBudgetRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
    this.getActiveWorkspaceId,
    this.requireCloudUuid = false,
  });

  @override
  Future<List<CategoryBudget>> getAll(
          {String? workspaceId, int? month, int? year}) =>
      localRepo.getAll(workspaceId: workspaceId, month: month, year: year);

  @override
  Future<CategoryBudget?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(CategoryBudget budget) async {
    await localRepo.save(budget);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: budget.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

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
    final existing = await localRepo.getById(id);
    await localRepo.delete(id);
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      return;
    }
    final wsId = _resolveSyncWorkspaceId(
      entityWorkspaceId: existing?.workspaceId,
      getActiveWorkspaceId: getActiveWorkspaceId,
      requireCloudUuid: requireCloudUuid,
    );
    if (wsId == null) {
      return;
    }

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

/// Thrown when paired persistence of a [LedgerTransaction] and dependent
/// [SharedExpense] fails (including whether rollback compensation completed).
class PairedSaveException implements Exception {
  PairedSaveException({
    required this.message,
    required this.originalError,
    this.compensationErrors = const [],
    this.txPersistedLocally = false,
    this.expensePersistedLocally = false,
    this.txQueued = false,
    this.expenseQueued = false,
  });

  final String message;
  final Object originalError;
  final List<Object> compensationErrors;
  final bool txPersistedLocally;
  final bool expensePersistedLocally;
  final bool txQueued;
  final bool expenseQueued;

  bool get rollbackIncomplete => compensationErrors.isNotEmpty;

  @override
  String toString() => rollbackIncomplete
      ? '$message (rollback incomplete: ${compensationErrors.length} compensation error(s))'
      : message;
}

/// Persists a linked [LedgerTransaction] and dependent [SharedExpense] in
/// dependency-safe order (parent transaction before child shared expense),
/// preventing premature sync triggers between the two records and rolling back
/// cleanly on partial-write failure without touching unrelated records.
///
/// UI callbacks and navigation must run AFTER this future completes so a UI
/// exception can never roll back committed financial records.
Future<void> saveSharedExpenseWithTransaction({
  required ITransactionRepository txRepo,
  required ISharedExpenseRepository expRepo,
  required LedgerTransaction transaction,
  required SharedExpense expense,
}) async {
  if (transaction.id.trim().isEmpty || expense.id.trim().isEmpty) {
    throw ArgumentError('Both transaction and shared expense require non-empty IDs.');
  }
  if (expense.transactionId != transaction.id) {
    throw ArgumentError(
      'SharedExpense.transactionId (${expense.transactionId}) must match LedgerTransaction.id (${transaction.id}).',
    );
  }
  if (transaction.workspaceId != null &&
      expense.workspaceId != null &&
      transaction.workspaceId != expense.workspaceId) {
    throw ArgumentError(
      'Linked records must belong to the same workspace (${transaction.workspaceId} != ${expense.workspaceId}).',
    );
  }

  final isHybridPair = txRepo is HybridTransactionRepository &&
      expRepo is HybridSharedExpenseRepository;

  if (!isHybridPair) {
    var txSaved = false;
    var expSaved = false;
    try {
      await txRepo.save(transaction);
      txSaved = true;
      await expRepo.save(expense);
      expSaved = true;
    } catch (e) {
      final compErrors = <Object>[];
      if (expSaved) {
        try {
          await expRepo.delete(expense.id);
        } catch (ce) {
          compErrors.add(ce);
        }
      }
      if (txSaved) {
        try {
          await txRepo.delete(transaction.id);
        } catch (ce) {
          compErrors.add(ce);
        }
      }
      throw PairedSaveException(
        message: 'Could not save shared expense pair: $e',
        originalError: e,
        compensationErrors: compErrors,
        txPersistedLocally: txSaved && compErrors.isNotEmpty,
        expensePersistedLocally: expSaved && compErrors.isNotEmpty,
      );
    }
    return;
  }

  final wsId = _resolveSyncWorkspaceId(
    entityWorkspaceId: transaction.workspaceId ?? expense.workspaceId,
    getActiveWorkspaceId:
        expRepo.getActiveWorkspaceId ?? txRepo.getActiveWorkspaceId,
    requireCloudUuid: expRepo.requireCloudUuid || txRepo.requireCloudUuid,
  );
  final txLocal = txRepo.localRepo;
  final expLocal = expRepo.localRepo;
  final queue = txRepo.syncQueue;
  final expQueue = expRepo.syncQueue;
  final syncEngine = expRepo.syncEngine ?? txRepo.syncEngine;
  final userId = expRepo.getUserId?.call() ?? txRepo.getUserId?.call();
  final isAuthenticated = userId != null && userId.trim().isNotEmpty;

  final supportsDurableStagingTx =
      queue is HiveSyncQueue || queue is InMemorySyncQueue;
  final supportsDurableStagingExp =
      expQueue is HiveSyncQueue || expQueue is InMemorySyncQueue;
  var txSavedLocally = false;
  var expSavedLocally = false;
  var txQueueAttempted = false;
  var expQueueAttempted = false;
  var txQueued = false;
  var expQueued = false;
  var txStillQueuedOnFailure = false;
  var expStillQueuedOnFailure = false;
  var staged = false;
  PendingSyncOperation? txOp;
  PendingSyncOperation? expOp;

  Future<bool> isOpPresent(ISyncQueue q, String opId) async {
    if (q is HiveSyncQueue && q.box.containsKey(opId)) {
      return true;
    }
    final ops = await q.peekBatch(limit: 10000, workspaceId: wsId);
    return ops.any((o) => o.id == opId);
  }

  try {
    // 1. Local writes: parent transaction FIRST, then dependent shared expense.
    await txLocal.save(transaction);
    txSavedLocally = true;
    await expLocal.save(expense);
    expSavedLocally = true;

    // 2. Signed-out local-only mode OR no authorized cloud workspace ID yet:
    //    persist locally and never enqueue placeholder IDs.
    if (!isAuthenticated || wsId == null) {
      return;
    }

    // 3. Monotonic timestamps strictly after any existing queued op in workspace
    //    so parent transaction always sorts ahead of child shared expense.
    DateTime baseTs = DateTime.now();
    final existingOps = await queue.peekBatch(limit: 10000, workspaceId: wsId);
    for (final existing in existingOps) {
      if (!baseTs.isAfter(existing.createdAt)) {
        baseTs = existing.createdAt.add(const Duration(microseconds: 1));
      }
    }
    final txTs = baseTs;
    final expTs = txTs.add(const Duration(microseconds: 1));

    const uuidGen = Uuid();
    txOp = PendingSyncOperation(
      id: uuidGen.v4(),
      entityType: 'transaction',
      entityId: transaction.id,
      action: 'upsert',
      snapshot: transaction.toJson(),
      clientVersion: 1,
      createdAt: txTs,
      staged: supportsDurableStagingTx,
      workspaceId: wsId,
      userId: userId,
    );
    expOp = PendingSyncOperation(
      id: uuidGen.v4(),
      entityType: 'shared_expense',
      entityId: expense.id,
      action: 'upsert',
      snapshot: expense.toJson(),
      clientVersion: 1,
      createdAt: expTs,
      staged: supportsDurableStagingExp,
      workspaceId: wsId,
      userId: userId,
    );

    // Stage BOTH operation IDs BEFORE either write becomes visible to SyncEngine.
    // Zero network waits occur while operations are staged.
    if (syncEngine != null) {
      syncEngine.stageOperations([txOp.id, expOp.id]);
      staged = true;
    }

    // Use atomic Hive putAll batch write when both repos share a plain HiveSyncQueue;
    // otherwise enqueue sequentially under both durable `staged: true` and the
    // SyncEngine publication boundary. Mark attempted BEFORE awaiting so a
    // post-write flush error still cleans up or durably gates both IDs.
    if (identical(queue, expQueue) && queue.runtimeType == HiveSyncQueue) {
      txQueueAttempted = true;
      expQueueAttempted = true;
      await (queue as HiveSyncQueue).enqueueBatch([txOp, expOp]);
      txQueued = true;
      expQueued = true;
      await queue.publishBatch([txOp, expOp]);
    } else {
      txQueueAttempted = true;
      await queue.enqueue(txOp);
      txQueued = true;
      expQueueAttempted = true;
      await expQueue.enqueue(expOp);
      expQueued = true;
      if (identical(queue, expQueue)) {
        if (queue is HiveSyncQueue) {
          await queue.publishBatch([txOp, expOp]);
        } else if (queue is InMemorySyncQueue) {
          await queue.publishBatch([txOp, expOp]);
        }
      } else {
        if (queue is HiveSyncQueue) {
          await queue.publishBatch([txOp]);
        } else if (queue is InMemorySyncQueue) {
          await queue.publishBatch([txOp]);
        }
        if (expQueue is HiveSyncQueue) {
          await expQueue.publishBatch([expOp]);
        } else if (expQueue is InMemorySyncQueue) {
          await expQueue.publishBatch([expOp]);
        }
      }
    }

    // Publish BOTH operations in-memory only after durable publish succeeded.
    if (staged && syncEngine != null) {
      syncEngine.publishOperations([txOp.id, expOp.id]);
      staged = false;
    }
  } catch (e) {
    final compErrors = <Object>[];

    // Remove any attempted/queued child upsert (including post-write flush errors)
    // so stale operations can never recreate rolled-back records.
    if (expQueueAttempted && expOp != null) {
      try {
        if (expQueued || await isOpPresent(expQueue, expOp.id)) {
          await expQueue.dequeue([expOp.id]);
          if (await isOpPresent(expQueue, expOp.id)) {
            throw StateError(
              'Shared expense operation ${expOp.id} remained queued after dequeue.',
            );
          }
        }
        syncEngine?.releaseStagedOperations([expOp.id]);
      } catch (ce) {
        compErrors.add(ce);
        expStillQueuedOnFailure = true;
        // Best-effort ensure residual entry remains durably staged on disk.
        try {
          if (expQueue is HiveSyncQueue && expQueue.box.containsKey(expOp.id)) {
            await expQueue.box.put(expOp.id, expOp.copyWith(staged: true).serialize());
          }
        } catch (_) {}
        syncEngine?.blockFailedRollbackOperations([expOp.id]);
      }
    } else if (expOp != null) {
      syncEngine?.releaseStagedOperations([expOp.id]);
    }

    if (txQueueAttempted && txOp != null) {
      final wasDispatched = syncEngine != null &&
          syncEngine.isOperationDispatchedOrInFlight(txOp.id);
      if (staged && syncEngine != null && !wasDispatched) {
        // Parent op was staged (unpublished) and never dispatched by SyncEngine.
        // Check/remove even when enqueue/enqueueBatch threw after storing to box.
        try {
          if (txQueued || await isOpPresent(queue, txOp.id)) {
            await queue.dequeue([txOp.id]);
            if (await isOpPresent(queue, txOp.id)) {
              throw StateError(
                'Transaction operation ${txOp.id} remained queued after dequeue.',
              );
            }
          }
          syncEngine.releaseStagedOperations([txOp.id]);
        } catch (ce) {
          compErrors.add(ce);
          txStillQueuedOnFailure = true;
          // Best-effort ensure residual entry remains durably staged on disk.
          try {
            if (queue is HiveSyncQueue && queue.box.containsKey(txOp.id)) {
              await queue.box.put(txOp.id, txOp.copyWith(staged: true).serialize());
            }
          } catch (_) {}
          // Keep blocked so a subsequent sync cannot publish the orphaned parent.
          syncEngine.blockFailedRollbackOperations([txOp.id]);
        }
      } else {
        try {
          final stillQueued = await isOpPresent(queue, txOp.id);
          if (stillQueued) {
            await queue.dequeue([txOp.id]);
            if (await isOpPresent(queue, txOp.id)) {
              throw StateError(
                'Transaction operation ${txOp.id} remained queued after dequeue.',
              );
            }
            syncEngine?.releaseStagedOperations([txOp.id]);
          } else if (txQueued && !supportsDurableStagingTx) {
            // An external drain or already-dispatched sync consumed an unstaged txOp;
            // enqueue a workspace-scoped compensating delete so the server keeps no orphan.
            await queue.enqueue(
              PendingSyncOperation(
                id: const Uuid().v4(),
                entityType: 'transaction',
                entityId: transaction.id,
                action: 'delete',
                snapshot: {'id': transaction.id, 'is_deleted': true},
                clientVersion: 2,
                createdAt: DateTime.now().add(const Duration(microseconds: 2)),
                workspaceId: txOp.workspaceId,
                userId: userId,
              ),
            );
            syncEngine?.releaseStagedOperations([txOp.id]);
          } else if (txQueued && wasDispatched) {
            await queue.enqueue(
              PendingSyncOperation(
                id: const Uuid().v4(),
                entityType: 'transaction',
                entityId: transaction.id,
                action: 'delete',
                snapshot: {'id': transaction.id, 'is_deleted': true},
                clientVersion: 2,
                createdAt: DateTime.now().add(const Duration(microseconds: 2)),
                workspaceId: txOp.workspaceId,
                userId: userId,
              ),
            );
            syncEngine.releaseStagedOperations([txOp.id]);
          } else {
            // Enqueue failed before writing txOp or external drain removed a
            // staged op that was never dispatched.
            syncEngine?.releaseStagedOperations([txOp.id]);
          }
        } catch (ce) {
          compErrors.add(ce);
          txStillQueuedOnFailure = true;
          try {
            if (queue is HiveSyncQueue && queue.box.containsKey(txOp.id)) {
              await queue.box.put(txOp.id, txOp.copyWith(staged: true).serialize());
            }
          } catch (_) {}
          syncEngine?.blockFailedRollbackOperations([txOp.id]);
        }
      }
    } else if (txOp != null) {
      syncEngine?.releaseStagedOperations([txOp.id]);
    }

    // Reverse local writes (child first, then parent).
    if (expSavedLocally) {
      try {
        await expLocal.delete(expense.id);
      } catch (ce) {
        compErrors.add(ce);
      }
    }
    if (txSavedLocally) {
      try {
        await txLocal.delete(transaction.id);
      } catch (ce) {
        compErrors.add(ce);
      }
    }

    final rollbackIncomplete = compErrors.isNotEmpty;
    throw PairedSaveException(
      message: rollbackIncomplete
          ? 'Could not save shared expense and rollback was incomplete. Please review your recent transactions: $e'
          : 'Could not save shared expense: $e',
      originalError: e,
      compensationErrors: compErrors,
      txPersistedLocally: txSavedLocally && rollbackIncomplete,
      expensePersistedLocally: expSavedLocally && rollbackIncomplete,
      txQueued: txStillQueuedOnFailure,
      expenseQueued: expStillQueuedOnFailure,
    );
  }

  // Trigger sync ONCE only after both local writes and both queue writes succeeded.
  // A sync failure must never delete committed local financial records.
  syncEngine
      ?.synchronize(wsId)
      .catchError((_) => SyncResult(success: false));
}
