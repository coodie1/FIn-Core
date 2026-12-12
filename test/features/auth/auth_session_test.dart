import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/cloud_repositories.dart';
import 'package:udhar_book/data/repositories/hybrid_repositories.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/features/workspaces/invitation_dialogs.dart';

class MockInMemoryTransactionRepository implements ITransactionRepository {
  final Map<String, LedgerTransaction> _store = {};

  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async {
    return _store.values
        .where((t) => workspaceId == null || t.workspaceId == workspaceId)
        .toList();
  }

  @override
  Future<LedgerTransaction?> getById(String id) async => _store[id];

  @override
  Future<void> save(LedgerTransaction transaction) async {
    _store[transaction.id] = transaction;
  }

  @override
  Future<void> delete(String id) async {
    _store.remove(id);
  }
}

class MockInMemoryPersonRepository implements IPersonRepository {
  final Map<String, Person> _store = {};

  @override
  Future<List<Person>> getAll() async => _store.values.toList();

  @override
  Future<Person?> getById(String id) async => _store[id];

  @override
  Future<void> save(Person person) async {
    _store[person.id] = person;
  }

  @override
  Future<void> delete(String id) async {
    _store.remove(id);
  }
}

class MockInMemoryWorkspaceRepository implements IWorkspaceRepository {
  final Map<String, Workspace> _store = {};

  @override
  Future<List<Workspace>> getAll() async => _store.values.toList();

  @override
  Future<Workspace?> getById(String id) async => _store[id];

  @override
  Future<void> save(Workspace workspace) async {
    _store[workspace.id] = workspace;
  }

  @override
  Future<void> delete(String id) async {
    _store.remove(id);
  }
}

class MockInMemorySettlementRepository implements ISettlementRepository {
  final Map<String, Settlement> _store = {};

  @override
  Future<List<Settlement>> getAll() async => _store.values.toList();

  @override
  Future<void> save(Settlement settlement) async {
    _store[settlement.id] = settlement;
  }

  @override
  Future<void> delete(String id) async {
    _store.remove(id);
  }
}

class MockInMemoryReminderRepository implements IReminderRepository {
  final Map<String, ScheduledReminder> _store = {};

  @override
  Future<List<ScheduledReminder>> getAll() async => _store.values.toList();

  @override
  Future<List<ScheduledReminder>> getPendingReminders() async =>
      _store.values.where((r) => r.isDue).toList();

  @override
  Future<void> save(ScheduledReminder reminder) async {
    _store[reminder.id] = reminder;
  }

  @override
  Future<void> delete(String id) async {
    _store.remove(id);
  }
}

class MockInMemoryRecurringBillRepository implements IRecurringBillRepository {
  final Map<String, RecurringBill> _store = {};

  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async =>
      _store.values
          .where((b) => workspaceId == null || b.workspaceId == workspaceId)
          .toList();

  @override
  Future<RecurringBill?> getById(String id) async => _store[id];

  @override
  Future<void> save(RecurringBill bill) async {
    _store[bill.id] = bill;
  }

  @override
  Future<void> delete(String id) async {
    _store.remove(id);
  }
}

class MockInMemoryBudgetRepository implements IBudgetRepository {
  final Map<String, CategoryBudget> _store = {};

  @override
  Future<List<CategoryBudget>> getAll(
          {String? workspaceId, int? month, int? year}) async =>
      _store.values
          .where((b) =>
              (workspaceId == null || b.workspaceId == workspaceId) &&
              (month == null || b.month == month) &&
              (year == null || b.year == year))
          .toList();

  @override
  Future<CategoryBudget?> getById(String id) async => _store[id];

  @override
  Future<void> save(CategoryBudget budget) async {
    _store[budget.id] = budget;
  }

  @override
  Future<void> delete(String id) async {
    _store.remove(id);
  }
}

void main() {
  group('AuthSessionService', () {
    test('loginMock sets currentUser, tokens and notifies listeners', () {
      final auth = AuthSessionService();
      bool notified = false;
      auth.addListener(() => notified = true);

      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);

      auth.loginMock(
        name: 'Fatima Noor',
        email: 'fatima@udharbook.app',
        role: 'editor',
        workspaceId: 'ws-design',
      );

      expect(notified, isTrue);
      expect(auth.isAuthenticated, isTrue);
      expect(auth.currentUser?.displayName, equals('Fatima Noor'));
      expect(auth.currentUser?.email, equals('fatima@udharbook.app'));
      expect(auth.currentUser?.workspaces['ws-design'], equals('editor'));
      expect(auth.accessToken, isNotEmpty);

      // Logout
      auth.logout();
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
    });

    test(
        'loginWithIdToken fails safely on SocketException without creating mock session',
        () async {
      final mockClient = MockClient((request) async {
        throw const SocketException('Failed host lookup: api.udharbook.app');
      });

      final auth = AuthSessionService();
      expect(auth.isLoading, isFalse);

      final success = await auth.loginWithIdToken(
        'mock-token-xyz',
        client: mockClient,
      );

      expect(success, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
      expect(auth.refreshToken, isNull);
      expect(auth.isLoading, isFalse);
    });

    test(
        'loginWithIdToken fails safely on TimeoutException without creating mock session',
        () async {
      final mockClient = MockClient((request) async {
        throw TimeoutException('Connection timed out');
      });

      final auth = AuthSessionService();
      final success = await auth.loginWithIdToken(
        'mock-token-xyz',
        client: mockClient,
      );

      expect(success, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
      expect(auth.isLoading, isFalse);
    });

    test('loginWithIdToken fails closed on HTTP 401 Unauthorized response',
        () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'UNAUTHORIZED',
              'message': 'Invalid Firebase ID token',
            }
          }),
          401,
          headers: {'content-type': 'application/json'},
        );
      });

      final auth = AuthSessionService();
      final success = await auth.loginWithIdToken(
        'rejected-token',
        client: mockClient,
      );

      expect(success, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
      expect(auth.isLoading, isFalse);
    });

    test('loginWithIdToken fails closed on HTTP 500 Server Error response',
        () async {
      final mockClient = MockClient((request) async {
        return http.Response('Internal Server Error', 500);
      });

      final auth = AuthSessionService();
      final success = await auth.loginWithIdToken(
        'token-500',
        client: mockClient,
      );

      expect(success, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
      expect(auth.isLoading, isFalse);
    });

    test('loginWithIdToken fails closed on malformed response payload',
        () async {
      final mockClient = MockClient((request) async {
        return http.Response('{"not-valid-json":', 200);
      });

      final auth = AuthSessionService();
      final success = await auth.loginWithIdToken(
        'token-malformed',
        client: mockClient,
      );

      expect(success, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
      expect(auth.isLoading, isFalse);
    });

    test(
        'loginWithIdToken fails closed on HTTP 200 response containing empty object',
        () async {
      final mockClient = MockClient((request) async {
        return http.Response('{}', 200,
            headers: {'content-type': 'application/json'});
      });

      final auth = AuthSessionService();
      final success = await auth.loginWithIdToken(
        'token-empty-json',
        client: mockClient,
      );

      expect(success, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
      expect(auth.isLoading, isFalse);
    });

    test(
        'loginWithIdToken fails closed on HTTP 200 response containing empty access_token',
        () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': '',
            'refresh_token': 'refresh-token-xyz',
            'user': {
              'id': 'user-1',
              'display_name': 'Test User',
              'email': 'test@udharbook.app',
              'workspaces': {'ws-1': 'editor'},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final auth = AuthSessionService();
      final success = await auth.loginWithIdToken(
        'token-empty-access-token',
        client: mockClient,
      );

      expect(success, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
      expect(auth.isLoading, isFalse);
    });

    test(
        'loginWithIdToken successfully authenticates on valid HTTP 200 response',
        () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'verified-access-token-12345',
            'refresh_token': 'verified-refresh-token-67890',
            'user': {
              'id': 'real-user-uuid',
              'display_name': 'Zainab Qasim',
              'email': 'zainab@udharbook.app',
              'workspaces': {'ws-lahore': 'editor'},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final auth = AuthSessionService();
      final success = await auth.loginWithIdToken(
        'valid-firebase-token',
        client: mockClient,
      );

      expect(success, isTrue);
      expect(auth.isAuthenticated, isTrue);
      expect(auth.accessToken, equals('verified-access-token-12345'));
      expect(auth.refreshToken, equals('verified-refresh-token-67890'));
      expect(auth.currentUser?.id, equals('real-user-uuid'));
      expect(auth.currentUser?.displayName, equals('Zainab Qasim'));
      expect(auth.currentUser?.email, equals('zainab@udharbook.app'));
      expect(auth.currentUser?.workspaces['ws-lahore'], equals('editor'));
      expect(auth.isLoading, isFalse);
    });

    test(
        'loginWithIdToken resets isLoading and notifies listeners on both success and failure',
        () async {
      final auth = AuthSessionService();
      final loadingStates = <bool>[];
      auth.addListener(() => loadingStates.add(auth.isLoading));

      final failingClient = MockClient((request) async {
        throw const SocketException('Offline');
      });

      await auth.loginWithIdToken('token', client: failingClient);
      expect(loadingStates, containsAllInOrder([true, false]));
      expect(auth.isLoading, isFalse);
    });
  });

  group('Hybrid Repositories Local-First Sync Enqueueing', () {
    test(
        'HybridTransactionRepository writes to local store and enqueues to offline queue',
        () async {
      final localRepo = MockInMemoryTransactionRepository();
      final syncQueue = InMemorySyncQueue();

      final hybridRepo = HybridTransactionRepository(
        localRepo: localRepo,
        syncQueue: syncQueue,
        getUserId: () => 'mock-user-1',
      );

      final txn = LedgerTransaction(
        id: 'txn-101',
        workspaceId: 'ws-lahore',
        description: 'Karachi Biryani Treat',
        amount: Money.fromRupees(1500),
        type: TransactionType.expense,
        date: DateTime.now(),
      );

      await hybridRepo.save(txn);

      final local = await localRepo.getById('txn-101');
      expect(local, isNotNull);
      expect(local!.description, equals('Karachi Biryani Treat'));

      expect(await syncQueue.count(workspaceId: 'ws-lahore'), equals(1));
      final batch = await syncQueue.peekBatch(workspaceId: 'ws-lahore');
      expect(batch.first.entityId, equals('txn-101'));
      expect(batch.first.action, equals('upsert'));
      expect((batch.first.snapshot['amount'] as Map)['amountInPaisa'],
          equals(150000));
    });

    test(
        'HybridPersonRepository writes to local store and enqueues to offline queue',
        () async {
      final localRepo = MockInMemoryPersonRepository();
      final syncQueue = InMemorySyncQueue();

      final hybridRepo = HybridPersonRepository(
        localRepo: localRepo,
        syncQueue: syncQueue,
        activeWorkspaceId: 'ws-market',
        getUserId: () => 'mock-user-1',
      );

      final person = Person(
        id: 'p-202',
        name: 'Zubair Cloth House',
        phone: '+923219876543',
      );

      await hybridRepo.save(person);

      final local = await localRepo.getById('p-202');
      expect(local?.name, equals('Zubair Cloth House'));

      final batch = await syncQueue.peekBatch(workspaceId: 'ws-market');
      expect(batch.length, equals(1));
      expect(batch.first.entityType, equals('person'));
      expect(batch.first.entityId, equals('p-202'));
    });

    test('HybridWorkspaceRepository writes and enqueues workspace mutations',
        () async {
      final localRepo = MockInMemoryWorkspaceRepository();
      final syncQueue = InMemorySyncQueue();

      final hybridRepo = HybridWorkspaceRepository(
        localRepo: localRepo,
        syncQueue: syncQueue,
        getUserId: () => 'mock-user-1',
      );

      final ws = Workspace(
        id: 'ws-new-york',
        name: 'NYC Branch',
        type: WorkspaceType.business,
      );

      await hybridRepo.save(ws);

      final local = await localRepo.getById('ws-new-york');
      expect(local?.name, equals('NYC Branch'));

      final batch = await syncQueue.peekBatch(workspaceId: 'ws-new-york');
      expect(batch.length, equals(1));
      expect(batch.first.entityType, equals('workspace'));
      expect(batch.first.entityId, equals('ws-new-york'));
    });

    test('HybridSettlementRepository writes and enqueues settlement mutations',
        () async {
      final localRepo = MockInMemorySettlementRepository();
      final syncQueue = InMemorySyncQueue();

      final hybridRepo = HybridSettlementRepository(
        localRepo: localRepo,
        syncQueue: syncQueue,
        activeWorkspaceId: 'ws-settle',
        getUserId: () => 'mock-user-1',
      );

      final settlement = Settlement(
        id: 'set-101',
        fromPersonId: 'p-1',
        toPersonId: 'p-2',
        amount: Money.fromRupees(500),
      );

      await hybridRepo.save(settlement);

      final list = await localRepo.getAll();
      expect(list.length, equals(1));

      final batch = await syncQueue.peekBatch(workspaceId: 'ws-settle');
      expect(batch.length, equals(1));
      expect(batch.first.entityType, equals('settlement'));
    });

    test('HybridReminderRepository writes and enqueues reminder mutations',
        () async {
      final localRepo = MockInMemoryReminderRepository();
      final syncQueue = InMemorySyncQueue();

      final hybridRepo = HybridReminderRepository(
        localRepo: localRepo,
        syncQueue: syncQueue,
        activeWorkspaceId: 'ws-rem',
        getUserId: () => 'mock-user-1',
      );

      final reminder = ScheduledReminder(
        id: 'rem-101',
        recipientName: 'Kamran Textiles',
        amount: Money.fromRupees(12000),
        reason: 'Monthly shipment balance',
        scheduledDate: DateTime.now().add(const Duration(days: 3)),
        intervalLabel: '3 Days',
      );

      await hybridRepo.save(reminder);

      final list = await localRepo.getAll();
      expect(list.length, equals(1));

      final batch = await syncQueue.peekBatch(workspaceId: 'ws-rem');
      expect(batch.length, equals(1));
      expect(batch.first.entityType, equals('reminder'));
    });

    test(
        'HybridRecurringBillRepository writes and enqueues recurring bill mutations',
        () async {
      final localRepo = MockInMemoryRecurringBillRepository();
      final syncQueue = InMemorySyncQueue();

      final hybridRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: syncQueue,
        getUserId: () => 'mock-user-1',
      );

      final bill = RecurringBill(
        id: 'bill-101',
        workspaceId: 'ws-office',
        title: 'High-speed Fiber Internet',
        category: RecurringCategory.internet,
        totalAmount: Money.fromRupees(8500),
        dueDay: 15,
        members: [
          RecurringBillMember(
            personId: 'p-1',
            shareAmount: Money.fromRupees(4250),
          ),
          RecurringBillMember(
            personId: 'p-2',
            shareAmount: Money.fromRupees(4250),
          ),
        ],
      );

      await hybridRepo.save(bill);

      final local = await localRepo.getById('bill-101');
      expect(local?.title, equals('High-speed Fiber Internet'));

      final batch = await syncQueue.peekBatch(workspaceId: 'ws-office');
      expect(batch.length, equals(1));
      expect(batch.first.entityType, equals('recurring_bill'));
    });

    test('HybridBudgetRepository writes and enqueues category budget mutations',
        () async {
      final localRepo = MockInMemoryBudgetRepository();
      final syncQueue = InMemorySyncQueue();

      final hybridRepo = HybridBudgetRepository(
        localRepo: localRepo,
        syncQueue: syncQueue,
        getUserId: () => 'mock-user-1',
      );

      final budget = CategoryBudget(
        id: 'bgt-101',
        workspaceId: 'ws-home',
        category: 'Groceries',
        month: 10,
        year: 2026,
        limitAmount: Money.fromRupees(45000),
      );

      await hybridRepo.save(budget);

      final local = await localRepo.getById('bgt-101');
      expect(local?.category, equals('Groceries'));

      final batch = await syncQueue.peekBatch(workspaceId: 'ws-home');
      expect(batch.length, equals(1));
      expect(batch.first.entityType, equals('category_budget'));
    });
  });

  group('Cloud Repositories Direct REST Integration', () {
    test(
        'CloudTransactionRepository fetches and maps transactions from cloud API',
        () async {
      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/transactions')) {
          final body = jsonEncode([
            {
              'id': 'cloud-tx-1',
              'workspace_id': 'ws-1',
              'type': 'expense',
              'description': 'Cloud Server Hosting',
              'amount_paisa': 650000,
              'date': '2026-10-20T12:00:00.000Z',
              'category': 'Infrastructure',
            }
          ]);
          return http.Response(body, 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('Not Found', 404);
      });

      final cloudRepo = CloudTransactionRepository(
        baseUrl: 'https://api.udharbook.app',
        getAuthToken: () => 'mock-token',
        client: mockClient,
      );

      final txs = await cloudRepo.getAll(workspaceId: 'ws-1');
      expect(txs.length, equals(1));
      expect(txs.first.id, equals('cloud-tx-1'));
      expect(txs.first.description, equals('Cloud Server Hosting'));
      expect(txs.first.amount.paisa, equals(650000));
    });

    test('CloudWorkspaceRepository fetches and maps workspaces from cloud API',
        () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/workspaces') {
          final body = jsonEncode([
            {
              'id': 'ws-karachi',
              'name': 'Karachi HQ',
              'type': 'business',
              'color': '#0F766E',
            }
          ]);
          return http.Response(body, 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('Not Found', 404);
      });

      final cloudRepo = CloudWorkspaceRepository(
        baseUrl: 'https://api.udharbook.app',
        getAuthToken: () => 'mock-token',
        client: mockClient,
      );

      final workspaces = await cloudRepo.getAll();
      expect(workspaces.length, equals(1));
      expect(workspaces.first.name, equals('Karachi HQ'));
    });
  });

  group('Workspace Members & Roles Management', () {
    test('WorkspaceMemberItem role updates correctly', () {
      final member = WorkspaceMemberItem(
        id: 'mem-1',
        name: 'Tariq Jamil',
        email: 'tariq@udharbook.app',
        role: 'viewer',
      );

      expect(member.role, equals('viewer'));
      member.role = 'editor';
      expect(member.role, equals('editor'));
      member.role = 'admin';
      expect(member.role, equals('admin'));
    });
  });

  group('SEC-P2-04: Client AuthSessionService Server Logout and Refresh Rotation Suite', () {
    test('logout on authenticated session calls /api/v1/auth/logout with tokens', () async {
      String? recordedPath;
      String? recordedAuthHeader;
      Map<String, dynamic>? recordedBody;

      final mockClient = MockClient((request) async {
        recordedPath = request.url.path;
        recordedAuthHeader = request.headers['authorization'];
        recordedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'status': 'ok'}), 200,
            headers: {'content-type': 'application/json'});
      });

      // Log in with loginWithIdToken using a mock HTTP client
      final loginClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'real-access-token',
            'refresh_token': 'real-refresh-token',
            'user': {
              'id': 'user-123',
              'display_name': 'Real User',
              'email': 'real@udharbook.app',
              'workspaces': {'ws-1': 'owner'},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final auth = AuthSessionService();
      final loginSuccess = await auth.loginWithIdToken('fb-token', client: loginClient);
      expect(loginSuccess, isTrue);
      expect(auth.isAuthenticated, isTrue);
      expect(auth.accessToken, equals('real-access-token'));
      expect(auth.refreshToken, equals('real-refresh-token'));
      expect(auth.isMockSession, isFalse);

      // Execute logout
      await auth.logout(allDevices: true, client: mockClient);

      expect(recordedPath, equals('/api/v1/auth/logout'));
      expect(recordedAuthHeader, equals('Bearer real-access-token'));
      expect(recordedBody?['refreshToken'], equals('real-refresh-token'));
      expect(recordedBody?['allDevices'], isTrue);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.currentUser, isNull);
      expect(auth.accessToken, isNull);
      expect(auth.refreshToken, isNull);
    });

    test('refreshSession successfully updates token pair on 200 response', () async {
      final auth = AuthSessionService();
      final loginClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'initial-access-token',
            'refresh_token': 'initial-refresh-token',
            'user': {
              'id': 'user-123',
              'display_name': 'Real User',
              'email': 'real@udharbook.app',
              'workspaces': {},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      await auth.loginWithIdToken('fb-token', client: loginClient);

      String? recordedPath;
      Map<String, dynamic>? recordedBody;
      final refreshClient = MockClient((request) async {
        recordedPath = request.url.path;
        recordedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'access_token': 'rotated-access-token',
            'refresh_token': 'rotated-refresh-token',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      bool notified = false;
      auth.addListener(() => notified = true);

      final result = await auth.refreshSession(deviceId: 'dev-client-1', client: refreshClient);

      expect(result, isTrue);
      expect(recordedPath, equals('/api/v1/auth/refresh'));
      expect(recordedBody?['refreshToken'], equals('initial-refresh-token'));
      expect(recordedBody?['deviceId'], equals('dev-client-1'));
      expect(auth.accessToken, equals('rotated-access-token'));
      expect(auth.refreshToken, equals('rotated-refresh-token'));
      expect(notified, isTrue);
    });

    test('refreshSession handles rejected or network failure gracefully', () async {
      final auth = AuthSessionService();
      // No refresh token: returns false immediately
      expect(await auth.refreshSession(), isFalse);

      final loginClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'access_token': 'tok-1',
            'refresh_token': 'ref-1',
            'user': {'id': 'u1', 'display_name': 'U1', 'email': 'u1@app.com'},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      await auth.loginWithIdToken('fb-token', client: loginClient);

      // Transient network failure preserves existing tokens
      final offlineClient = MockClient((request) async {
        throw const SocketException('Network down');
      });
      final offlineResult = await auth.refreshSession(client: offlineClient);
      expect(offlineResult, isFalse);
      expect(auth.isAuthenticated, isTrue);
      expect(auth.accessToken, equals('tok-1'));
      expect(auth.refreshToken, equals('ref-1'));

      // Explicit rejection (401) MUST clear tokens and transition out of authenticated state
      final rejectClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'error': {'message': 'Token revoked'}}),
          401,
          headers: {'content-type': 'application/json'},
        );
      });
      final rejectResult = await auth.refreshSession(client: rejectClient);
      expect(rejectResult, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.accessToken, isNull);
      expect(auth.refreshToken, isNull);
    });
  });
}
