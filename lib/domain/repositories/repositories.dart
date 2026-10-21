import '../../core/domain/entities.dart';
import '../../features/budgeting/budget_models.dart';
import '../../features/reminders/reminder_model.dart';
import '../../features/shared_expenses/shared_expense_models.dart';

abstract interface class IPersonRepository {
  Future<List<Person>> getAll();
  Future<Person?> getById(String id);
  Future<void> save(Person person);
  Future<void> delete(String id);
}

abstract interface class ITransactionRepository {
  Future<List<LedgerTransaction>> getAll({String? workspaceId});
  Future<LedgerTransaction?> getById(String id);
  Future<void> save(LedgerTransaction transaction);
  Future<void> delete(String id);
}

abstract interface class IWorkspaceRepository {
  Future<List<Workspace>> getAll();
  Future<Workspace?> getById(String id);
  Future<void> save(Workspace workspace);
  Future<void> delete(String id);
}

abstract interface class ISharedExpenseRepository {
  Future<List<SharedExpense>> getAll({String? workspaceId});
  Future<void> save(SharedExpense expense);
  Future<void> delete(String id);
}

abstract interface class ISettlementRepository {
  Future<List<Settlement>> getAll();
  Future<void> save(Settlement settlement);
  Future<void> delete(String id);
}

abstract interface class IReminderRepository {
  Future<List<ScheduledReminder>> getAll();
  Future<List<ScheduledReminder>> getPendingReminders();
  Future<void> save(ScheduledReminder reminder);
  Future<void> delete(String id);
}

abstract interface class IRecurringBillRepository {
  Future<List<RecurringBill>> getAll({String? workspaceId});
  Future<RecurringBill?> getById(String id);
  Future<void> save(RecurringBill bill);
  Future<void> delete(String id);
}

abstract interface class IBudgetRepository {
  Future<List<CategoryBudget>> getAll({String? workspaceId, int? month, int? year});
  Future<CategoryBudget?> getById(String id);
  Future<void> save(CategoryBudget budget);
  Future<void> delete(String id);
}


