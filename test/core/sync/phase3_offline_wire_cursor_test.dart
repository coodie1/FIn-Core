import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/encryption_service.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/sync/entity_sync_wire_adapters.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/data/repositories/hybrid_repositories.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/auth/firebase_auth_gateway.dart';
import 'package:udhar_book/features/auth/secure_session_store.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/budgeting/set_budget_dialog.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:uuid/uuid.dart';

class _ThrowingBudgetRepository implements IBudgetRepository {
  @override
  Future<void> delete(String id) async =>
      throw StateError('Simulated budget delete failure');

  @override
  Future<List<CategoryBudget>> getAll(
          {String? workspaceId, int? month, int? year}) async =>
      const [];

  @override
  Future<CategoryBudget?> getById(String id) async => null;

  @override
  Future<void> save(CategoryBudget budget) async =>
      throw StateError('Simulated budget write failure');
}

class _NoopFirebaseGateway implements FirebaseAuthGateway {
  @override
  bool get isInitialized => false;

  @override
  String? get initializationError => null;

  @override
  FirebaseIdentityUser? get currentUser => null;

  @override
  Future<void> initialize() async {}

  @override
  Future<FirebaseIdentityUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) =>
      throw UnimplementedError();

  @override
  Future<FirebaseIdentityUser> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) =>
      throw UnimplementedError();

  @override
  Future<String> getIdToken({bool forceRefresh = false}) =>
      throw UnimplementedError();

  @override
  Future<void> sendEmailVerification() async {}

  @override
  Future<FirebaseIdentityUser?> reloadCurrentUser() async => null;

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {}

  @override
  Future<void> signOut() async {}
}

class _ProgrammableTransport implements ISyncTransport {
  final Future<Map<String, dynamic>> Function({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit,
  }) onPull;

  final Future<Map<String, dynamic>> Function({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) onPush;

  _ProgrammableTransport({
    required this.onPull,
    required this.onPush,
  });

  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) =>
      onPull(
        workspaceId: workspaceId,
        sinceVersion: sinceVersion,
        afterId: afterId,
        limit: limit,
      );

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) =>
      onPush(workspaceId: workspaceId, changes: changes);
}

void main() {
  const uuid = Uuid();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('phase3_sync_test_');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<
      ({
        HiveAesCipher cipher,
        Box<String> peopleBox,
        Box<String> txBox,
        Box<String> wsBox,
        Box<String> expBox,
        Box<String> setBox,
        Box<String> remBox,
        Box<String> billBox,
        Box<String> budBox,
        Box<String> queueBox,
        Box<String> quarBox,
        Box<String> cursorBox,
      })> openBoxes(InMemorySecureKeyStore keyStore) async {
    final cipher = await HiveEncryptionService(keyStore: keyStore).getCipher();
    return (
      cipher: cipher,
      peopleBox: await Hive.openBox<String>('people_v1', encryptionCipher: cipher),
      txBox: await Hive.openBox<String>('transactions_v1', encryptionCipher: cipher),
      wsBox: await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher),
      expBox: await Hive.openBox<String>('shared_expenses_v1', encryptionCipher: cipher),
      setBox: await Hive.openBox<String>('settlements_v1', encryptionCipher: cipher),
      remBox: await Hive.openBox<String>('reminders_v1', encryptionCipher: cipher),
      billBox: await Hive.openBox<String>('recurring_bills_v1', encryptionCipher: cipher),
      budBox: await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher),
      queueBox: await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher),
      quarBox: await Hive.openBox<String>(HiveSyncQueue.defaultQuarantineBoxName, encryptionCipher: cipher),
      cursorBox: await Hive.openBox<String>(HiveSyncCursorStore.defaultBoxName, encryptionCipher: cipher),
    );
  }

  group('GAP-03: Offline-first local mode in Hybrid*Repository', () {
    test('unauthenticated CRUD across all 8 Hybrid repositories persists locally and skips queue', () async {
      final keyStore = InMemorySecureKeyStore();
      final b = await openBoxes(keyStore);
      final queue = HiveSyncQueue(b.queueBox, quarantineBox: b.quarBox);

      String? activeUserId;
      String? getUserId() => activeUserId;

      final pId = uuid.v4();
      final p2Id = uuid.v4();
      final wsId = uuid.v4();
      final txId = uuid.v4();
      final expId = uuid.v4();
      final setId = uuid.v4();
      final remId = uuid.v4();
      final billId = uuid.v4();
      final budId = uuid.v4();

      final personRepo = HybridPersonRepository(
        localRepo: HivePersonRepository(b.peopleBox),
        syncQueue: queue,
        getUserId: getUserId,
        activeWorkspaceId: wsId,
      );
      final txRepo = HybridTransactionRepository(
        localRepo: HiveTransactionRepository(b.txBox),
        syncQueue: queue,
        getUserId: getUserId,
        getActiveWorkspaceId: () => wsId,
      );
      final expRepo = HybridSharedExpenseRepository(
        localRepo: HiveSharedExpenseRepository(b.expBox),
        syncQueue: queue,
        getUserId: getUserId,
        getActiveWorkspaceId: () => wsId,
      );
      final wsRepo = HybridWorkspaceRepository(
        localRepo: HiveWorkspaceRepository(b.wsBox),
        syncQueue: queue,
        getUserId: getUserId,
      );
      final setRepo = HybridSettlementRepository(
        localRepo: HiveSettlementRepository(b.setBox),
        syncQueue: queue,
        getUserId: getUserId,
        activeWorkspaceId: wsId,
      );
      final remRepo = HybridReminderRepository(
        localRepo: HiveReminderRepository(b.remBox),
        syncQueue: queue,
        getUserId: getUserId,
        activeWorkspaceId: wsId,
      );
      final billRepo = HybridRecurringBillRepository(
        localRepo: HiveRecurringBillRepository(b.billBox),
        syncQueue: queue,
        getUserId: getUserId,
        getActiveWorkspaceId: () => wsId,
      );
      final budRepo = HybridBudgetRepository(
        localRepo: HiveBudgetRepository(b.budBox),
        syncQueue: queue,
        getUserId: getUserId,
        getActiveWorkspaceId: () => wsId,
      );

      // Unauthenticated (null userId) CRUD succeeds locally without StateError
      await wsRepo.save(Workspace(id: wsId, name: 'Offline Shop'));
      await personRepo.save(Person(id: pId, name: 'Offline Contact'));
      await txRepo.save(LedgerTransaction(
        id: txId,
        workspaceId: wsId,
        type: TransactionType.expense,
        description: 'Offline tea',
        amount: Money.fromPaisa(15000),
      ));
      await expRepo.save(SharedExpense(
        id: expId,
        workspaceId: wsId,
        description: 'Offline Lunch',
        totalAmount: Money.fromPaisa(50000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: pId,
            assignedShare: Money.fromPaisa(50000),
            actualContribution: Money.fromPaisa(50000),
          ),
        ],
      ));
      await setRepo.save(Settlement(
        id: setId,
        fromPersonId: pId,
        toPersonId: p2Id,
        amount: Money.fromPaisa(20000),
      ));
      await remRepo.save(ScheduledReminder(
        id: remId,
        recipientName: 'Offline Contact',
        amount: Money.fromPaisa(10000),
        reason: 'Milk bill',
        scheduledDate: DateTime.utc(2026, 12, 20),
        intervalLabel: '3 Days',
        referenceId: 'UB-OFF1',
      ));
      await billRepo.save(RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Offline Wi-Fi',
        category: RecurringCategory.internet,
        totalAmount: Money.fromPaisa(350000),
        dueDay: 10,
        members: [
          RecurringBillMember(
            personId: pId,
            shareAmount: Money.fromPaisa(350000),
          ),
        ],
      ));
      await budRepo.save(CategoryBudget(
        id: budId,
        workspaceId: wsId,
        category: 'Utilities',
        month: 12,
        year: 2026,
        limitAmount: Money.fromPaisa(1000000),
      ));

      expect((await wsRepo.getById(wsId))?.name, 'Offline Shop');
      expect((await personRepo.getById(pId))?.name, 'Offline Contact');
      expect((await txRepo.getById(txId))?.amount.paisa, 15000);
      expect((await expRepo.getAll(workspaceId: wsId)).length, 1);
      expect((await setRepo.getAll()).length, 1);
      expect((await remRepo.getAll()).length, 1);
      expect((await billRepo.getById(billId))?.title, 'Offline Wi-Fi');
      expect((await budRepo.getById(budId))?.limitAmount.paisa, 1000000);
      expect(await queue.count(), 0);

      // Unauthenticated deletes also succeed locally with 0 sync ops
      await budRepo.delete(budId);
      await billRepo.delete(billId);
      await remRepo.delete(remId);
      await setRepo.delete(setId);
      await expRepo.delete(expId);
      await txRepo.delete(txId);
      await personRepo.delete(pId);
      await wsRepo.delete(wsId);

      expect(await wsRepo.getById(wsId), isNull);
      expect(await personRepo.getById(pId), isNull);
      expect(await txRepo.getById(txId), isNull);
      expect(await expRepo.getAll(workspaceId: wsId), isEmpty);
      expect(await setRepo.getAll(), isEmpty);
      expect(await remRepo.getAll(), isEmpty);
      expect(await billRepo.getById(billId), isNull);
      expect(await budRepo.getById(budId), isNull);
      expect(await queue.count(), 0);

      // Authenticated saves still enqueue sync ops cleanly
      activeUserId = 'user-auth-1';
      await personRepo.save(Person(id: pId, name: 'Online Contact'));
      await txRepo.save(LedgerTransaction(
        id: txId,
        workspaceId: wsId,
        type: TransactionType.income,
        description: 'Client payment',
        amount: Money.fromPaisa(250000),
      ));
      await budRepo.save(CategoryBudget(
        id: budId,
        workspaceId: wsId,
        category: 'Food',
        month: 12,
        year: 2026,
        limitAmount: Money.fromPaisa(500000),
      ));
      expect(await queue.count(), 3);
    });

    testWidgets('UI mutation call site catches repository errors and surfaces a SnackBar cleanly', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        Provider<IBudgetRepository>.value(
          value: _ThrowingBudgetRepository(),
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showSetBudgetDialog(
                    ctx,
                    defaultCategory: 'Utilities',
                    month: 12,
                    year: 2026,
                    onBudgetSaved: () {},
                  ),
                  child: const Text('Open Budget'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Budget'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '2500');
      await tester.tap(find.text('Save Budget Target'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Could not save budget'), findsOneWidget);
    });
  });

  group('GAP-04: Wire adapters for remaining 6 entity types', () {
    test('round-trips all 6 entity types between local Hive schema and server snake_case wire format', () {
      final wsId = uuid.v4();
      final p1Id = uuid.v4();
      final p2Id = uuid.v4();
      final txnId = uuid.v4();

      final person = Person(
        id: p1Id,
        name: 'Bilal Tariq',
        phone: '+923001112233',
        email: 'bilal@udharbook.app',
        notes: 'Wholesale supplier',
        createdAt: DateTime.utc(2026, 5, 1, 9, 30),
        updatedAt: DateTime.utc(2026, 5, 2, 10, 15),
      );
      final personWire = PersonSyncWireAdapter.localToWire(
        person,
        fallbackWorkspaceId: wsId,
      );
      expect(personWire['workspace_id'], wsId);
      expect(personWire['created_at'], '2026-05-01T09:30:00.000Z');
      final personLocalJson = PersonSyncWireAdapter.wireToLocalJson(personWire);
      expect(personLocalJson['schemaVersion'], 1);
      final personRevived = Person.fromJson(personLocalJson);
      expect(personRevived.name, 'Bilal Tariq');
      expect(personRevived.phone, '+923001112233');

      final shared = SharedExpense(
        id: uuid.v4(),
        workspaceId: wsId,
        transactionId: txnId,
        description: 'Generator Diesel',
        totalAmount: Money.fromPaisa(300003),
        splitMethod: SplitMethod.unequal,
        date: DateTime.utc(2026, 6, 1, 12, 0),
        createdAt: DateTime.utc(2026, 6, 1, 12, 1),
        participants: [
          ExpenseParticipant(
            personId: p1Id,
            assignedShare: Money.fromPaisa(150002),
            actualContribution: Money.fromPaisa(300003),
          ),
          ExpenseParticipant(
            personId: p2Id,
            assignedShare: Money.fromPaisa(150001),
            actualContribution: Money.fromPaisa(0),
          ),
        ],
      );
      final sharedWire = SharedExpenseSyncWireAdapter.localToWire(shared);
      expect(sharedWire['total_paisa'], 300003);
      expect(sharedWire['split_method'], 'unequal');
      expect((sharedWire['participants'] as List).first['assigned_share_paisa'], 150002);
      final sharedLocalJson = SharedExpenseSyncWireAdapter.wireToLocalJson(sharedWire);
      expect(sharedLocalJson['schemaVersion'], 1);
      final sharedRevived = SharedExpense.fromJson(sharedLocalJson);
      expect(sharedRevived.totalAmount.paisa, 300003);
      expect(sharedRevived.participants[1].assignedShare.paisa, 150001);

      final ws = Workspace(
        id: wsId,
        name: 'Karachi Warehouse',
        type: WorkspaceType.business,
        color: '#178B72',
        description: 'Main outlet',
        createdAt: DateTime.utc(2026, 4, 10, 8, 0),
      );
      final wsWire = WorkspaceSyncWireAdapter.localToWire(ws);
      expect(wsWire['created_at'], '2026-04-10T08:00:00.000Z');
      final wsLocalJson = WorkspaceSyncWireAdapter.wireToLocalJson(wsWire);
      expect(wsLocalJson['schemaVersion'], 1);
      final wsRevived = Workspace.fromJson(wsLocalJson);
      expect(wsRevived.name, 'Karachi Warehouse');
      expect(wsRevived.type, WorkspaceType.business);

      final settlement = Settlement(
        id: uuid.v4(),
        fromPersonId: p1Id,
        toPersonId: p2Id,
        amount: Money.fromPaisa(125050),
        createdAt: DateTime.utc(2026, 6, 5, 14, 20),
      );
      final setWire = SettlementSyncWireAdapter.localToWire(
        settlement,
        fallbackWorkspaceId: wsId,
      );
      expect(setWire['amount_paisa'], 125050);
      expect(setWire['from_person_id'], p1Id);
      final setLocalJson = SettlementSyncWireAdapter.wireToLocalJson(setWire);
      expect(setLocalJson['schemaVersion'], 1);
      final setRevived = Settlement.fromJson(setLocalJson);
      expect(setRevived.amount.paisa, 125050);
      expect(setRevived.toPersonId, p2Id);

      final reminder = ScheduledReminder(
        id: uuid.v4(),
        recipientName: 'Sara Malik',
        recipientPhone: '+923009998877',
        amount: Money.fromPaisa(85000),
        reason: 'Monthly Maintenance',
        scheduledDate: DateTime.utc(2026, 7, 1, 9, 0),
        intervalLabel: '1 Week',
        referenceId: 'UB-7712',
        status: ReminderStatus.due,
        createdAt: DateTime.utc(2026, 6, 20, 9, 0),
      );
      final remWire = ReminderSyncWireAdapter.localToWire(
        reminder,
        fallbackWorkspaceId: wsId,
      );
      expect(remWire['amount_paisa'], 85000);
      expect(remWire['recipient_name'], 'Sara Malik');
      final remLocalJson = ReminderSyncWireAdapter.wireToLocalJson(remWire);
      expect(remLocalJson['schemaVersion'], 1);
      final remRevived = ScheduledReminder.fromJson(remLocalJson);
      expect(remRevived.amount.paisa, 85000);
      expect(remRevived.status, ReminderStatus.due);

      final budget = CategoryBudget(
        id: uuid.v4(),
        workspaceId: wsId,
        category: 'Groceries',
        month: 11,
        year: 2026,
        limitAmount: Money.fromPaisa(4500000),
        alertThreshold: 0.75,
      );
      final budWire = BudgetSyncWireAdapter.localToWire(budget);
      expect(budWire['limit_paisa'], 4500000);
      final budLocalJson = BudgetSyncWireAdapter.wireToLocalJson(budWire);
      expect(budLocalJson['schemaVersion'], 1);
      final budRevived = CategoryBudget.fromJson(budLocalJson);
      expect(budRevived.limitAmount.paisa, 4500000);
      expect(budRevived.alertThreshold, 0.75);

      // Malformed / invalid values fail strictly
      expect(
        () => BudgetSyncWireAdapter.wireToLocal({
          'id': uuid.v4(),
          'category': 'Food',
          'month': 13,
          'year': 2026,
          'limit_paisa': 1000,
        }),
        throwsRangeError,
      );
      expect(
        () => SettlementSyncWireAdapter.wireToLocal({
          'id': uuid.v4(),
          'from_person_id': p1Id,
          'to_person_id': p1Id,
          'amount_paisa': 1000,
        }),
        throwsFormatException,
      );
      expect(
        () => SharedExpenseSyncWireAdapter.wireToLocal({
          'id': uuid.v4(),
          'description': 'Bad',
          'total_paisa': 100.5,
          'split_method': 'equal',
          'date': '2026-06-01T00:00:00Z',
          'participants': [
            {'person_id': p1Id, 'assigned_share_paisa': 100},
          ],
        }),
        throwsFormatException,
      );
    });

    test('applyPulledEntities normalizes server snake_case payloads so Hive*Repository.getAll() reads them cleanly and rejects unknown entity types', () async {
      final keyStore = InMemorySecureKeyStore();
      final b = await openBoxes(keyStore);
      final wsId = uuid.v4();
      final p1 = uuid.v4();
      final p2 = uuid.v4();
      final personDelId = uuid.v4();

      final boxesByType = {
        'person': b.peopleBox,
        'transaction': b.txBox,
        'shared_expense': b.expBox,
        'workspace': b.wsBox,
        'settlement': b.setBox,
        'reminder': b.remBox,
        'recurring_bill': b.billBox,
        'category_budget': b.budBox,
      };
      final loggedErrors = <String>[];

      await EntitySyncWireDispatcher.applyPulledEntities(
        entityType: 'persons',
        entities: [
          {
            'id': p1,
            'workspace_id': wsId,
            'name': 'Ali Raza',
            'phone': '+923001234567',
            'updated_at': '2026-07-01T10:00:00Z',
          },
          {
            'id': personDelId,
            'workspace_id': wsId,
            'name': 'Deleted Person',
            'is_deleted': true,
          },
        ],
        boxesByCanonicalType: boxesByType,
        onError: (id, err, _) => loggedErrors.add('$id:$err'),
      );

      await EntitySyncWireDispatcher.applyPulledEntities(
        entityType: 'shared_expenses',
        entities: [
          {
            'id': uuid.v4(),
            'workspace_id': wsId,
            'description': 'Cloud Electricity',
            'total_paisa': 600000,
            'currency_code': 'PKR',
            'split_method': 'equal',
            'date': '2026-07-02T12:00:00Z',
            'participants': [
              {
                'person_id': p1,
                'assigned_share_paisa': 300000,
                'actual_contribution_paisa': 600000,
              },
              {
                'person_id': p2,
                'assigned_share_paisa': 300000,
                'actual_contribution_paisa': 0,
              },
            ],
          },
        ],
        boxesByCanonicalType: boxesByType,
        onError: (id, err, _) => loggedErrors.add('$id:$err'),
      );

      await EntitySyncWireDispatcher.applyPulledEntities(
        entityType: 'workspaces',
        entities: [
          {
            'id': wsId,
            'name': 'Cloud Flatmates',
            'type': 'household',
            'color': '#0F766E',
            'updated_at': '2026-07-01T08:00:00Z',
          },
        ],
        boxesByCanonicalType: boxesByType,
        onError: (id, err, _) => loggedErrors.add('$id:$err'),
      );

      await EntitySyncWireDispatcher.applyPulledEntities(
        entityType: 'settlements',
        entities: [
          {
            'id': uuid.v4(),
            'workspace_id': wsId,
            'from_person_id': p2,
            'to_person_id': p1,
            'amount_paisa': 300000,
            'updated_at': '2026-07-03T11:00:00Z',
          },
        ],
        boxesByCanonicalType: boxesByType,
        onError: (id, err, _) => loggedErrors.add('$id:$err'),
      );

      await EntitySyncWireDispatcher.applyPulledEntities(
        entityType: 'reminders',
        entities: [
          {
            'id': uuid.v4(),
            'workspace_id': wsId,
            'recipient_name': 'Bilal',
            'amount_paisa': 125000,
            'reason': 'Rent share',
            'scheduled_date': '2026-07-10T09:00:00Z',
            'interval_label': '1 Week',
            'reference_id': 'UB-9910',
            'status': 'scheduled',
          },
        ],
        boxesByCanonicalType: boxesByType,
        onError: (id, err, _) => loggedErrors.add('$id:$err'),
      );

      await EntitySyncWireDispatcher.applyPulledEntities(
        entityType: 'category_budgets',
        entities: [
          {
            'id': uuid.v4(),
            'workspace_id': wsId,
            'category': 'Utilities',
            'month': 7,
            'year': 2026,
            'limit_paisa': 2500000,
            'alert_threshold': 0.85,
          },
        ],
        boxesByCanonicalType: boxesByType,
        onError: (id, err, _) => loggedErrors.add('$id:$err'),
      );

      // Unknown entity type is rejected and logged without writing anything
      await EntitySyncWireDispatcher.applyPulledEntities(
        entityType: 'unknown_evil_table',
        entities: [
          {'id': uuid.v4(), 'foo': 'bar'},
        ],
        boxesByCanonicalType: boxesByType,
        onError: (id, err, _) => loggedErrors.add('$id:$err'),
      );

      expect(loggedErrors.length, 1);
      expect(loggedErrors.single, contains('unknown_evil_table'));

      expect((await HivePersonRepository(b.peopleBox).getAll()).single.name, 'Ali Raza');
      expect((await HiveSharedExpenseRepository(b.expBox).getAll()).single.totalAmount.paisa, 600000);
      expect((await HiveWorkspaceRepository(b.wsBox).getAll()).single.name, 'Cloud Flatmates');
      expect((await HiveSettlementRepository(b.setBox).getAll()).single.amount.paisa, 300000);
      expect((await HiveReminderRepository(b.remBox).getAll()).single.amount.paisa, 125000);
      expect((await HiveBudgetRepository(b.budBox).getAll()).single.limitAmount.paisa, 2500000);
    });

    test('SyncEngine outbound push normalizes camelCase snapshots for all 6 entity types to snake_case wire format', () async {
      final keyStore = InMemorySecureKeyStore();
      final b = await openBoxes(keyStore);
      final queue = HiveSyncQueue(b.queueBox, quarantineBox: b.quarBox);
      final wsId = uuid.v4();
      final p1 = uuid.v4();
      final p2 = uuid.v4();

      final pushedChanges = <Map<String, dynamic>>[];
      final transport = _ProgrammableTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 1, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          pushedChanges.addAll(changes);
          return {
            'accepted': [
              for (final c in changes)
                {
                  'entity_id': c['entity_id'],
                  'entity_type': c['entity_type'],
                  'new_version': 1,
                  'server_version': 2,
                },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        cursorStore: HiveSyncCursorStore(b.cursorBox),
        transport: transport,
        onApplyPulledEntities: (_, __) async {},
      );

      final ops = [
        PendingSyncOperation(
          id: uuid.v4(),
          entityType: 'person',
          entityId: p1,
          action: 'upsert',
          snapshot: Person(id: p1, name: 'Tariq').toJson(),
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 7, 1, 10, 0),
          workspaceId: wsId,
        ),
        PendingSyncOperation(
          id: uuid.v4(),
          entityType: 'shared_expense',
          entityId: uuid.v4(),
          action: 'upsert',
          snapshot: SharedExpense(
            workspaceId: wsId,
            description: 'Tea',
            totalAmount: Money.fromPaisa(4000),
            splitMethod: SplitMethod.equal,
            participants: [
              ExpenseParticipant(
                personId: p1,
                assignedShare: Money.fromPaisa(4000),
                actualContribution: Money.fromPaisa(4000),
              ),
            ],
          ).toJson(),
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 7, 1, 10, 1),
          workspaceId: wsId,
        ),
        PendingSyncOperation(
          id: uuid.v4(),
          entityType: 'workspace',
          entityId: wsId,
          action: 'upsert',
          snapshot: Workspace(id: wsId, name: 'Outlet').toJson(),
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 7, 1, 10, 2),
          workspaceId: wsId,
        ),
        PendingSyncOperation(
          id: uuid.v4(),
          entityType: 'settlement',
          entityId: uuid.v4(),
          action: 'upsert',
          snapshot: Settlement(
            fromPersonId: p1,
            toPersonId: p2,
            amount: Money.fromPaisa(9000),
          ).toJson(),
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 7, 1, 10, 3),
          workspaceId: wsId,
        ),
        PendingSyncOperation(
          id: uuid.v4(),
          entityType: 'reminder',
          entityId: uuid.v4(),
          action: 'upsert',
          snapshot: ScheduledReminder(
            recipientName: 'Tariq',
            amount: Money.fromPaisa(5000),
            reason: 'Dues',
            scheduledDate: DateTime.utc(2026, 7, 5),
            intervalLabel: '3 Days',
            referenceId: 'UB-1111',
          ).toJson(),
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 7, 1, 10, 4),
          workspaceId: wsId,
        ),
        PendingSyncOperation(
          id: uuid.v4(),
          entityType: 'category_budget',
          entityId: uuid.v4(),
          action: 'upsert',
          snapshot: CategoryBudget(
            workspaceId: wsId,
            category: 'Rent',
            month: 7,
            year: 2026,
            limitAmount: Money.fromPaisa(1500000),
          ).toJson(),
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 7, 1, 10, 5),
          workspaceId: wsId,
        ),
      ];
      for (final op in ops) {
        await engine.enqueueOperation(op);
      }

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue);
      expect(res.itemsPushed, 6);
      expect(pushedChanges.length, 6);
      expect(pushedChanges[0]['data']['workspace_id'], wsId);
      expect(pushedChanges[1]['data']['total_paisa'], 4000);
      expect(pushedChanges[2]['data']['created_at'], isA<String>());
      expect(pushedChanges[3]['data']['amount_paisa'], 9000);
      expect(pushedChanges[4]['data']['recipient_name'], 'Tariq');
      expect(pushedChanges[5]['data']['limit_paisa'], 1500000);
    });
  });

  group('GAP-08: Per-workspace persisted cursor & conflict/rollback handling', () {
    test('per-workspace cursor persists across SyncEngine recreation, isolates A vs B, and clears on LogoutMode.clearLocalData', () async {
      final keyStore = InMemorySecureKeyStore();
      final b = await openBoxes(keyStore);
      final queue = HiveSyncQueue(b.queueBox, quarantineBox: b.quarBox);
      final cursorStore = HiveSyncCursorStore(b.cursorBox);
      final sessionStore = SecureSessionStore(keyStore: keyStore);
      final auth = AuthSessionService(
        firebaseGateway: _NoopFirebaseGateway(),
        sessionStore: sessionStore,
      );

      final pullRequests = <({String wsId, int sinceVersion})>[];
      final transport = _ProgrammableTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async {
          pullRequests.add((wsId: workspaceId, sinceVersion: sinceVersion));
          if (workspaceId == 'ws-a') {
            return {
              'entities': {},
              'max_version': 42,
              'has_more': false,
            };
          }
          return {
            'entities': {},
            'max_version': 7,
            'has_more': false,
          };
        },
        onPush: ({required workspaceId, required changes}) async => {
          'accepted': [],
          'conflicts': [],
          'rolled_back': [],
        },
      );

      final engine1 = SyncEngine(
        queue: queue,
        cursorStore: cursorStore,
        transport: transport,
        onApplyPulledEntities: (_, __) async {},
      );

      // Sync Workspace A -> cursor advances to 42; Workspace B still starts at 0
      await engine1.synchronize('ws-a');
      expect(await engine1.cursorForWorkspace('ws-a'), 42);
      expect(await engine1.cursorForWorkspace('ws-b'), 0);

      await engine1.synchronize('ws-b');
      expect(pullRequests[0], (wsId: 'ws-a', sinceVersion: 0));
      expect(pullRequests[1], (wsId: 'ws-b', sinceVersion: 0));
      expect(await engine1.cursorForWorkspace('ws-b'), 7);

      // Recreate SyncEngine (cold restart) with same encrypted cursor box
      final engine2 = SyncEngine(
        queue: queue,
        cursorStore: HiveSyncCursorStore(b.cursorBox),
        transport: transport,
        onApplyPulledEntities: (_, __) async {},
      );
      await engine2.synchronize('ws-a');
      await engine2.synchronize('ws-b');
      expect(pullRequests[2], (wsId: 'ws-a', sinceVersion: 42));
      expect(pullRequests[3], (wsId: 'ws-b', sinceVersion: 7));

      // LogoutMode.keepLocalData preserves cursors; clearLocalData wipes cursors
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: [
          b.peopleBox,
          b.txBox,
          b.wsBox,
          b.expBox,
          b.setBox,
          b.remBox,
          b.billBox,
          b.budBox,
        ],
        syncQueue: queue,
        syncEngine: engine2,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: keyStore),
        sessionStore: sessionStore,
      );
      await secMgr.logout(mode: LogoutMode.keepLocalData);
      expect(await cursorStore.readCursor('ws-a'), 42);
      expect(await cursorStore.readCursor('ws-b'), 7);

      await secMgr.logout(mode: LogoutMode.clearLocalData);
      expect(await cursorStore.readCursor('ws-a'), 0);
      expect(await cursorStore.readCursor('ws-b'), 0);
    });

    test('non-recurring server_wins applies server_state, non-recurring rejected quarantines with error, and rolled-back recurring op records retry/error', () async {
      final keyStore = InMemorySecureKeyStore();
      final b = await openBoxes(keyStore);
      final queue = HiveSyncQueue(b.queueBox, quarantineBox: b.quarBox);
      final cursorStore = HiveSyncCursorStore(b.cursorBox);
      final appliedServerWins = <Map<String, dynamic>>[];

      final wsId = uuid.v4();
      final txWinId = uuid.v4();
      final txRejId = uuid.v4();
      final billRollId = uuid.v4();

      // 1. Non-recurring server_wins applies authoritative server_state locally
      final transport1 = _ProgrammableTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async => {
          'accepted': [],
          'conflicts': [
            {
              'entity_id': txWinId,
              'entity_type': 'transaction',
              'resolution': 'server_wins',
              'server_version': 5,
              'server_state': {
                'id': txWinId,
                'workspace_id': wsId,
                'type': 'expense',
                'description': 'Server Authoritative Expense',
                'amount_paisa': 90000,
                'date': '2026-07-01T10:00:00Z',
                'version': 3,
              },
            },
            {
              'entity_id': txRejId,
              'entity_type': 'transaction',
              'resolution': 'rejected',
              'server_state': {
                'error': 'Server validation failed: negative party balance',
              },
            },
          ],
          'rolled_back': [],
        },
      );

      final engine1 = SyncEngine(
        queue: queue,
        cursorStore: cursorStore,
        transport: transport1,
        onApplyPulledEntities: (type, list) async {
          if (type == 'transaction') {
            appliedServerWins.addAll(list);
          }
        },
      );

      await engine1.enqueueOperation(PendingSyncOperation(
        id: 'op-win',
        entityType: 'transaction',
        entityId: txWinId,
        action: 'upsert',
        snapshot: {
          'id': txWinId,
          'workspace_id': wsId,
          'type': 'expense',
          'description': 'Stale Local Amount',
          'amount_paisa': 10000,
          'date': '2026-07-01T10:00:00Z',
        },
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 7, 1, 10, 0),
        workspaceId: wsId,
      ));
      await engine1.enqueueOperation(PendingSyncOperation(
        id: 'op-rej',
        entityType: 'transaction',
        entityId: txRejId,
        action: 'upsert',
        snapshot: {
          'id': txRejId,
          'workspace_id': wsId,
          'type': 'expense',
          'description': 'Rejected Op',
          'amount_paisa': 20000,
          'date': '2026-07-01T10:01:00Z',
        },
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 7, 1, 10, 1),
        workspaceId: wsId,
      ));

      final res1 = await engine1.synchronize(wsId);
      expect(res1.conflictsCount, 2);
      expect(appliedServerWins.length, 1);
      expect(appliedServerWins.single['amount_paisa'], 90000);
      expect(await queue.count(workspaceId: wsId), 0);
      // Rejected non-recurring op was quarantined with error, NOT silently discarded
      final quarantined = await queue.getQuarantinedOperations();
      expect(quarantined.length, 1);
      expect(quarantined.single.operationId, 'op-rej');
      expect(quarantined.single.errorMessage, contains('negative party balance'));
      expect(engine1.status.lastError, contains('negative party balance'));

      // 2. Rolled-back recurring op records retryCount and surfaces failure
      final bill = RecurringBill(
        id: billRollId,
        workspaceId: wsId,
        title: 'Rolled Back Bill',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 5,
        members: const [],
      );
      await queue.enqueue(PendingSyncOperation(
        id: 'op-bill-rollback',
        entityType: 'recurring_bill',
        entityId: billRollId,
        action: 'upsert',
        snapshot: bill.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 7, 1, 11, 0),
        workspaceId: wsId,
      ));

      final transport2 = _ProgrammableTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async => {
          'accepted': [],
          'conflicts': [],
          'rolled_back': [billRollId],
        },
      );
      final engine2 = SyncEngine(
        queue: queue,
        cursorStore: cursorStore,
        transport: transport2,
        onApplyPulledEntities: (_, __) async {},
      );
      final res2 = await engine2.synchronize(wsId);
      expect(res2.success, isFalse);
      expect(res2.error, contains('rolled back'));
      final left = await queue.peekBatch(workspaceId: wsId);
      expect(left.length, 1);
      expect(left.single.retryCount, 1);
    });
  });
}
