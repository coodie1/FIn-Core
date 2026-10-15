// ignore_for_file: annotate_overrides

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/data/services/data_migration_service.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';

class MemoryPeople implements IPersonRepository {
  final Map<String, Person> rows = {};
  @override
  Future<List<Person>> getAll() async => rows.values.toList();
  @override
  Future<Person?> getById(String id) async => rows[id];
  @override
  Future<void> save(Person value) async => rows[value.id] = value;
  @override
  Future<void> delete(String id) async => rows.remove(id);
}

class MemoryTransactions implements ITransactionRepository {
  final Map<String, LedgerTransaction> rows = {};
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async =>
      rows.values
          .where((v) => workspaceId == null || v.workspaceId == workspaceId)
          .toList();
  @override
  Future<LedgerTransaction?> getById(String id) async => rows[id];
  @override
  Future<void> save(LedgerTransaction value) async => rows[value.id] = value;
  @override
  Future<void> delete(String id) async => rows.remove(id);
}

class MemoryWorkspaces implements IWorkspaceRepository {
  final Map<String, Workspace> rows = {};
  @override
  Future<List<Workspace>> getAll() async => rows.values.toList();
  @override
  Future<Workspace?> getById(String id) async => rows[id];
  @override
  Future<void> save(Workspace value) async => rows[value.id] = value;
  @override
  Future<void> delete(String id) async => rows.remove(id);
}

class MemoryExpenses implements ISharedExpenseRepository {
  final Map<String, SharedExpense> rows = {};
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async => rows.values
      .where((v) => workspaceId == null || v.workspaceId == workspaceId)
      .toList();
  @override
  Future<void> save(SharedExpense value) async => rows[value.id] = value;
  @override
  Future<void> delete(String id) async => rows.remove(id);
}

class MemorySettlements implements ISettlementRepository {
  final Map<String, Settlement> rows = {};
  @override
  Future<List<Settlement>> getAll() async => rows.values.toList();
  @override
  Future<void> save(Settlement value) async => rows[value.id] = value;
  @override
  Future<void> delete(String id) async => rows.remove(id);
}

void main() {
  late MemoryPeople people;
  late MemoryTransactions transactions;
  late MemoryWorkspaces workspaces;
  late MemoryExpenses expenses;
  late MemorySettlements settlements;
  late DataMigrationService migration;

  setUp(() async {
    people = MemoryPeople();
    transactions = MemoryTransactions();
    workspaces = MemoryWorkspaces();
    expenses = MemoryExpenses();
    settlements = MemorySettlements();
    migration = DataMigrationService(
        workspaces: workspaces,
        people: people,
        transactions: transactions,
        sharedExpenses: expenses,
        settlements: settlements);
    final workspace = Workspace(name: 'Personal');
    final person = Person(name: 'Ali');
    await workspaces.save(workspace);
    await people.save(person);
    await transactions.save(LedgerTransaction(
        workspaceId: workspace.id,
        type: TransactionType.debtGiven,
        description: 'Dinner',
        amount: Money.fromRupees(2500),
        parties: [
          TransactionParty(personId: person.id, role: PartyRole.recipient)
        ]));
    await expenses.save(SharedExpense(
        workspaceId: workspace.id,
        description: 'Dinner split',
        totalAmount: Money.fromRupees(3000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
              personId: person.id,
              assignedShare: Money.fromRupees(1500),
              actualContribution: Money.fromPaisa(0))
        ]));
    await settlements.save(Settlement(
        fromPersonId: person.id,
        toPersonId: 'local-user',
        amount: Money.fromRupees(100)));
  });

  test('round trips every entity collection through versioned JSON', () async {
    final json = await migration.exportJson();
    expect((jsonDecode(json) as Map<String, dynamic>)['schemaVersion'], 1);
    final other = DataMigrationService(
        workspaces: MemoryWorkspaces(),
        people: MemoryPeople(),
        transactions: MemoryTransactions(),
        sharedExpenses: MemoryExpenses(),
        settlements: MemorySettlements());
    final result = await other.importJson(json);
    expect(result.total, 5);
    expect(result.workspaces, 1);
    expect(result.people, 1);
    expect(result.transactions, 1);
    expect(result.sharedExpenses, 1);
    expect(result.settlements, 1);
    expect(await other.exportJson(), contains('Dinner split'));
  });

  test('rejects unsupported schemas and invalid references before writing',
      () async {
    await expectLater(
        migration.importJson('{"schemaVersion":9}'), throwsFormatException);
    final bad = await migration.createBackupPayload();
    bad['transactions'] = [
      LedgerTransaction(
          type: TransactionType.debtGiven,
          description: 'bad ref',
          amount: Money.fromRupees(1),
          parties: const [
            TransactionParty(personId: 'missing', role: PartyRole.recipient)
          ]).toJson()
    ];
    final countBefore = (await transactions.getAll()).length;
    await expectLater(
        migration.importJson(jsonEncode(bad)), throwsFormatException);
    expect((await transactions.getAll()).length, countBefore);
  });
}
