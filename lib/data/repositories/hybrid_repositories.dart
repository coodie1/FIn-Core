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

  HybridPersonRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId = 'default-workspace',
  });

  @override
  Future<List<Person>> getAll() => localRepo.getAll();

  @override
  Future<Person?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(Person person) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  @override
  Future<void> delete(String id) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  void _safeSync(String workspaceId) {
    syncEngine?.synchronize(workspaceId).catchError((_) => SyncResult(success: false));
  }
}

class HybridTransactionRepository implements ITransactionRepository {
  final ITransactionRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;

  HybridTransactionRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
  });

  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<LedgerTransaction?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(LedgerTransaction transaction) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  @override
  Future<void> delete(String id) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  void _safeSync(String workspaceId) {
    syncEngine?.synchronize(workspaceId).catchError((_) => SyncResult(success: false));
  }
}

class HybridSharedExpenseRepository implements ISharedExpenseRepository {
  final ISharedExpenseRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;

  HybridSharedExpenseRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
  });

  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<void> save(SharedExpense expense) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  @override
  Future<void> delete(String id) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync('default-workspace');
  }

  void _safeSync(String workspaceId) {
    syncEngine?.synchronize(workspaceId).catchError((_) => SyncResult(success: false));
  }
}

class HybridWorkspaceRepository implements IWorkspaceRepository {
  final IWorkspaceRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;

  HybridWorkspaceRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
  });

  @override
  Future<List<Workspace>> getAll() => localRepo.getAll();

  @override
  Future<Workspace?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(Workspace workspace) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(workspace.id);
  }

  @override
  Future<void> delete(String id) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(id);
  }

  void _safeSync(String workspaceId) {
    syncEngine?.synchronize(workspaceId).catchError((_) => SyncResult(success: false));
  }
}

class HybridSettlementRepository implements ISettlementRepository {
  final ISettlementRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String activeWorkspaceId;

  HybridSettlementRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId = 'default-workspace',
  });

  @override
  Future<List<Settlement>> getAll() => localRepo.getAll();

  @override
  Future<void> save(Settlement settlement) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  @override
  Future<void> delete(String id) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  void _safeSync(String workspaceId) {
    syncEngine?.synchronize(workspaceId).catchError((_) => SyncResult(success: false));
  }
}

class HybridReminderRepository implements IReminderRepository {
  final IReminderRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final String activeWorkspaceId;

  HybridReminderRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
    this.activeWorkspaceId = 'default-workspace',
  });

  @override
  Future<List<ScheduledReminder>> getAll() => localRepo.getAll();

  @override
  Future<List<ScheduledReminder>> getPendingReminders() => localRepo.getPendingReminders();

  @override
  Future<void> save(ScheduledReminder reminder) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  @override
  Future<void> delete(String id) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(activeWorkspaceId);
  }

  void _safeSync(String workspaceId) {
    syncEngine?.synchronize(workspaceId).catchError((_) => SyncResult(success: false));
  }
}

class HybridRecurringBillRepository implements IRecurringBillRepository {
  final IRecurringBillRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;

  HybridRecurringBillRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
  });

  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) =>
      localRepo.getAll(workspaceId: workspaceId);

  @override
  Future<RecurringBill?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(RecurringBill bill) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  @override
  Future<void> delete(String id) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  void _safeSync(String workspaceId) {
    syncEngine?.synchronize(workspaceId).catchError((_) => SyncResult(success: false));
  }
}

class HybridBudgetRepository implements IBudgetRepository {
  final IBudgetRepository localRepo;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;

  HybridBudgetRepository({
    required this.localRepo,
    required this.syncQueue,
    this.syncEngine,
  });

  @override
  Future<List<CategoryBudget>> getAll({String? workspaceId, int? month, int? year}) =>
      localRepo.getAll(workspaceId: workspaceId, month: month, year: year);

  @override
  Future<CategoryBudget?> getById(String id) => localRepo.getById(id);

  @override
  Future<void> save(CategoryBudget budget) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  @override
  Future<void> delete(String id) async {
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
    );

    await syncQueue.enqueue(op);
    _safeSync(wsId);
  }

  void _safeSync(String workspaceId) {
    syncEngine?.synchronize(workspaceId).catchError((_) => SyncResult(success: false));
  }
}
