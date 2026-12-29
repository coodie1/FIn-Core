import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/workspace_access_controller.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/core/workspaces/active_workspace_controller.dart';
import 'package:udhar_book/core/workspaces/local_data_migration_service.dart';
import 'package:udhar_book/data/repositories/cloud_repositories.dart';
import 'package:udhar_book/data/repositories/hybrid_repositories.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';

class _MemPersonRepo implements IPersonRepository {
  final Map<String, Person> _items = {};
  @override
  Future<void> delete(String id) async => _items.remove(id);
  @override
  Future<List<Person>> getAll() async => _items.values.toList();
  @override
  Future<Person?> getById(String id) async => _items[id];
  @override
  Future<void> save(Person person) async => _items[person.id] = person;
}

class _MemTxRepo implements ITransactionRepository {
  final Map<String, LedgerTransaction> _items = {};
  @override
  Future<void> delete(String id) async => _items.remove(id);
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? _items.values.toList()
          : _items.values.where((t) => t.workspaceId == workspaceId).toList();
  @override
  Future<LedgerTransaction?> getById(String id) async => _items[id];
  @override
  Future<void> save(LedgerTransaction t) async => _items[t.id] = t;
}

class _MemExpenseRepo implements ISharedExpenseRepository {
  final Map<String, SharedExpense> _items = {};
  @override
  Future<void> delete(String id) async => _items.remove(id);
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async =>
      _items.values.toList();
  @override
  Future<void> save(SharedExpense e) async => _items[e.id] = e;
}

class _MemSettlementRepo implements ISettlementRepository {
  final Map<String, Settlement> _items = {};
  @override
  Future<void> delete(String id) async => _items.remove(id);
  @override
  Future<List<Settlement>> getAll() async => _items.values.toList();
  @override
  Future<void> save(Settlement s) async => _items[s.id] = s;
}

class _MemReminderRepo implements IReminderRepository {
  final Map<String, ScheduledReminder> _items = {};
  @override
  Future<void> delete(String id) async => _items.remove(id);
  @override
  Future<List<ScheduledReminder>> getAll() async => _items.values.toList();
  @override
  Future<List<ScheduledReminder>> getPendingReminders() async =>
      _items.values.toList();
  @override
  Future<void> save(ScheduledReminder r) async => _items[r.id] = r;
}

class _MemBillRepo implements IRecurringBillRepository {
  final Map<String, RecurringBill> _items = {};
  @override
  Future<void> delete(String id) async => _items.remove(id);
  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async =>
      _items.values.toList();
  @override
  Future<RecurringBill?> getById(String id) async => _items[id];
  @override
  Future<void> save(RecurringBill b) async => _items[b.id] = b;
}

class _MemBudgetRepo implements IBudgetRepository {
  final Map<String, CategoryBudget> _items = {};
  @override
  Future<void> delete(String id) async => _items.remove(id);
  @override
  Future<List<CategoryBudget>> getAll({
    String? workspaceId,
    int? month,
    int? year,
  }) async =>
      _items.values.toList();
  @override
  Future<CategoryBudget?> getById(String id) async => _items[id];
  @override
  Future<void> save(CategoryBudget b) async => _items[b.id] = b;
}

class _MemWorkspaceRepo implements IWorkspaceRepository {
  final Map<String, Workspace> _items = {};
  @override
  Future<void> delete(String id) async => _items.remove(id);
  @override
  Future<List<Workspace>> getAll() async => _items.values.toList();
  @override
  Future<Workspace?> getById(String id) async => _items[id];
  @override
  Future<void> save(Workspace w) async => _items[w.id] = w;
}

Future<AuthSessionService> _signedInService({
  String userId = '11111111-1111-4111-8111-111111111111',
  String email = 'owner@udharbook.app',
}) async {
  final svc = AuthSessionService(
    apiBaseUrl: 'https://fin-core-api.onrender.com',
  );
  final client = MockClient((req) async {
    return http.Response(
      jsonEncode({
        'access_token': 'acc-tok',
        'refresh_token': 'ref-tok',
        'user': {
          'id': userId,
          'auth_provider_id': 'fb-$userId',
          'email': email,
          'display_name': 'Owner',
          'workspaces': {},
        },
      }),
      200,
    );
  });
  await svc.loginWithIdToken('valid-fb-token', client: client);
  return svc;
}

void main() {
  const wsA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const wsB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

  group('ActiveWorkspaceController initialization & safety', () {
    test('NEVER creates a workspace on GET failure, timeout, 401, 500, or bad JSON', () async {
      for (final mode in ['500', '401', 'timeout', 'malformed', 'non_list']) {
        var postCalls = 0;
        final auth = await _signedInService();
        final client = MockClient((req) async {
          if (req.method == 'POST') {
            postCalls++;
            return http.Response('{}', 200);
          }
          if (mode == '500') return http.Response('err', 500);
          if (mode == '401') return http.Response('unauth', 401);
          if (mode == 'timeout') throw TimeoutException('timeout');
          if (mode == 'malformed') return http.Response('not-json', 200);
          return http.Response(jsonEncode({'unexpected': true}), 200);
        });

        final ctrl = ActiveWorkspaceController(authService: auth, client: client);
        await ctrl.initializeForCurrentSession();

        expect(postCalls, 0, reason: 'mode=$mode must never POST');
        expect(ctrl.activeWorkspaceId, isNull);
        expect(ctrl.isReadyForCloudSync, isFalse);
      }
    });

    test('creates exactly one workspace on verified empty 200 list (single-flight)', () async {
      var getCalls = 0;
      var postCalls = 0;
      final auth = await _signedInService();
      final client = MockClient((req) async {
        if (req.method == 'GET') {
          getCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return http.Response(jsonEncode({'workspaces': []}), 200);
        }
        postCalls++;
        return http.Response(
          jsonEncode({
            'id': wsA,
            'name': 'Personal Ledger',
            'type': 'personal',
            'color': '#0F766E',
            'role': 'owner',
          }),
          200,
        );
      });

      final localWs = _MemWorkspaceRepo();
      final ctrl = ActiveWorkspaceController(
        authService: auth,
        client: client,
        localWorkspaceRepo: localWs,
      );

      await Future.wait([
        ctrl.initializeForCurrentSession(),
        ctrl.initializeForCurrentSession(),
      ]);

      expect(getCalls, 1);
      expect(postCalls, 1);
      expect(ctrl.status, WorkspaceInitStatus.ready);
      expect(ctrl.activeWorkspaceId, wsA);
      expect(ctrl.isReadyForCloudSync, isTrue);
      expect((await localWs.getById(wsA))?.name, 'Personal Ledger');
    });

    test('adopts workspace if ambiguous POST timeout actually committed on server', () async {
      var getCalls = 0;
      var postCalls = 0;
      final auth = await _signedInService();
      final client = MockClient((req) async {
        if (req.method == 'GET') {
          getCalls++;
          if (getCalls == 1) {
            return http.Response(jsonEncode({'workspaces': []}), 200);
          }
          return http.Response(
            jsonEncode({
              'workspaces': [
                {'id': wsA, 'name': 'Personal Ledger', 'role': 'owner'},
              ],
            }),
            200,
          );
        }
        postCalls++;
        throw TimeoutException('dropped after commit');
      });

      final ctrl = ActiveWorkspaceController(authService: auth, client: client);
      await ctrl.initializeForCurrentSession();

      expect(postCalls, 1);
      expect(getCalls, 2);
      expect(ctrl.status, WorkspaceInitStatus.ready);
      expect(ctrl.activeWorkspaceId, wsA);
    });

    test('auto-selects single workspace and requires selection when multiple exist', () async {
      final auth = await _signedInService();
      final multiClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'workspaces': [
              {'id': wsA, 'name': 'Home', 'role': 'owner'},
              {'id': wsB, 'name': 'Shop', 'role': 'editor'},
            ],
          }),
          200,
        );
      });

      final store = InMemoryActiveWorkspaceStore();
      final ctrl = ActiveWorkspaceController(
        authService: auth,
        store: store,
        client: multiClient,
      );
      await ctrl.initializeForCurrentSession();

      expect(ctrl.status, WorkspaceInitStatus.needsSelection);
      expect(ctrl.activeWorkspaceId, isNull);
      expect(await ctrl.selectWorkspace('default-workspace'), isFalse);
      expect(await ctrl.selectWorkspace(wsB), isTrue);
      expect(ctrl.activeWorkspaceId, wsB);

      // Next session restores previously selected authorized workspace for same account.
      final ctrl2 = ActiveWorkspaceController(
        authService: auth,
        store: store,
        client: multiClient,
      );
      await ctrl2.initializeForCurrentSession();
      expect(ctrl2.status, WorkspaceInitStatus.ready);
      expect(ctrl2.activeWorkspaceId, wsB);
    });

    test('handles revocation safely without falling back to default-workspace', () async {
      final auth = await _signedInService();
      final ac = WorkspaceAccessController();
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'workspaces': [
              {'id': wsA, 'name': 'Solo Workspace', 'role': 'owner'},
            ],
          }),
          200,
        );
      });

      final ctrl = ActiveWorkspaceController(
        authService: auth,
        accessController: ac,
        client: client,
      );
      await ctrl.initializeForCurrentSession();
      expect(ctrl.activeWorkspaceId, wsA);

      await ctrl.handleWorkspaceRevoked(wsA);
      expect(ctrl.status, WorkspaceInitStatus.accessRevoked);
      expect(ctrl.activeWorkspaceId, isNull);
      expect(ctrl.isReadyForCloudSync, isFalse);
    });
  });

  group('Placeholder elimination & UUID propagation', () {
    test('HybridPersonRepository saves locally and skips enqueue without valid UUID', () async {
      final local = _MemPersonRepo();
      final queue = InMemorySyncQueue();
      final repo = HybridPersonRepository(
        localRepo: local,
        syncQueue: queue,
        getUserId: () => '11111111-1111-4111-8111-111111111111',
        getActiveWorkspaceId: () => 'default-workspace',
        requireCloudUuid: true,
      );

      final person = Person(name: 'Ali Raza');
      await repo.save(person);

      expect(await local.getById(person.id), isNotNull);
      expect(await queue.count(), 0);
    });

    test('CloudTransactionRepository refuses placeholder workspace IDs', () async {
      final repo = CloudTransactionRepository(
        baseUrl: 'https://fin-core-api.onrender.com',
        getAuthToken: () => 'tok',
      );
      expect(
        () => repo.getAll(workspaceId: 'default-workspace'),
        throwsArgumentError,
      );
      expect(
        () => repo.save(
          LedgerTransaction(
            type: TransactionType.expense,
            description: 'Tea',
            amount: Money.fromPaisa(10000),
          ),
        ),
        throwsArgumentError,
      );
    });
  });

  group('LocalDataMigrationService preservation & explicit import', () {
    test('skips demo records, supports Keep Local, and imports idempotently', () async {
      final people = _MemPersonRepo();
      final txs = _MemTxRepo();
      final exps = _MemExpenseRepo();
      final sets = _MemSettlementRepo();
      final rems = _MemReminderRepo();
      final bills = _MemBillRepo();
      final budgets = _MemBudgetRepo();
      final queue = InMemorySyncQueue();
      final service = LocalDataMigrationService(
        peopleRepo: people,
        transactionsRepo: txs,
        expensesRepo: exps,
        settlementsRepo: sets,
        remindersRepo: rems,
        recurringBillsRepo: bills,
        budgetsRepo: budgets,
        syncQueue: queue,
      );

      await people.save(Person(id: 'demo-p', name: 'Demo Person', isDemo: true));
      await people.save(Person(id: 'real-p', name: 'Real Contact', isDemo: false));
      await txs.save(
        LedgerTransaction(
          id: 'real-tx',
          workspaceId: 'default-workspace',
          type: TransactionType.debtGiven,
          description: 'Loan',
          amount: Money.fromPaisa(500000),
          isDemo: false,
        ),
      );
      await txs.save(
        LedgerTransaction(
          id: 'demo-tx',
          workspaceId: null,
          type: TransactionType.expense,
          description: 'Sample Coffee',
          amount: Money.fromPaisa(20000),
          isDemo: true,
        ),
      );

      const acct = '11111111-1111-4111-8111-111111111111';
      final summary = await service.inspectEligibleLocalData(
        accountId: acct,
        targetWorkspaceId: wsA,
      );
      expect(summary.peopleCount, 1);
      expect(summary.transactionsCount, 1);
      expect(summary.totalRecords, 2);

      // First explicit import enqueues real records only under wsA.
      final res1 = await service.importToCloudWorkspace(
        accountId: acct,
        targetWorkspaceId: wsA,
      );
      expect(res1.success, isTrue);
      expect(res1.enqueuedCount, 2);
      final ops = await queue.peekBatch(limit: 10);
      expect(ops.every((o) => o.workspaceId == wsA), isTrue);
      expect(ops.map((o) => o.entityId).toSet(), {'real-p', 'real-tx'});
      // Local original preserved!
      expect(await txs.getById('real-tx'), isNotNull);

      // Re-running import is strictly idempotent.
      final res2 = await service.importToCloudWorkspace(
        accountId: acct,
        targetWorkspaceId: wsA,
      );
      expect(res2.enqueuedCount, 0);
      expect(res2.skippedAlreadyImported, 2);
    });
  });
}
