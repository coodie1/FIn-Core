import '../../core/domain/entities.dart';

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
