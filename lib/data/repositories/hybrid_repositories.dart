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

  HybridRecurringBillRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.getUserId,
  });

  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<RecurringBill?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(RecurringBill bill) async {
    final userId = getUserId?.call();
    if (userId == null || userId.trim().isEmpty) {
      throw StateError(
        'Cannot perform mutation: active session has no authenticated user ID.',
      );
    }
    await localRepo.save(bill);
    final wsId = bill.workspaceId ?? 'default-workspace';

    final op = PendingSyncOperation(
      id: const Uuid().v4(),
      entityType: 'recurring_bill',
      entityId: bill.id,
      action: 'upsert',
      snapshot: bill.toJson(),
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
      entityType: 'recurring_bill',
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
