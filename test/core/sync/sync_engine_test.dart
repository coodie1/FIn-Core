import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/data/repositories/hybrid_repositories.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:uuid/uuid.dart';

class MockSyncTransport implements ISyncTransport {
  final Map<String, dynamic> pullResponse;
  final Map<String, dynamic> pushResponse;
  List<Map<String, dynamic>> lastPushedChanges = [];

  MockSyncTransport({
    required this.pullResponse,
    required this.pushResponse,
  });

  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async {
    return pullResponse;
  }

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async {
    lastPushedChanges = List.from(changes);
    return pushResponse;
  }
}

class _ProgrammableSyncTransport implements ISyncTransport {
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

  _ProgrammableSyncTransport({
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
      onPush(
        workspaceId: workspaceId,
        changes: changes,
      );
}

void main() {
  group('Sync Queue', () {
    test('enqueues, counts, and peeks FIFO batch', () async {
      final queue = InMemorySyncQueue();
      final now = DateTime.now();

      final op1 = PendingSyncOperation(
        id: 'op-1',
        entityType: 'transaction',
        entityId: 'txn-1',
        action: 'upsert',
        snapshot: {'description': 'Item 1'},
        clientVersion: 1,
        createdAt: now.subtract(const Duration(minutes: 5)),
        workspaceId: 'ws-1',
      );

      final op2 = PendingSyncOperation(
        id: 'op-2',
        entityType: 'transaction',
        entityId: 'txn-2',
        action: 'upsert',
        snapshot: {'description': 'Item 2'},
        clientVersion: 1,
        createdAt: now.subtract(const Duration(minutes: 2)),
        workspaceId: 'ws-1',
      );

      await queue.enqueue(op1);
      await queue.enqueue(op2);

      expect(await queue.count(workspaceId: 'ws-1'), equals(2));

      final batch = await queue.peekBatch(limit: 50, workspaceId: 'ws-1');
      expect(batch.length, equals(2));
      expect(batch[0].id, equals('op-1')); // Oldest first (FIFO)
      expect(batch[1].id, equals('op-2'));

      await queue.dequeue(['op-1']);
      expect(await queue.count(workspaceId: 'ws-1'), equals(1));
    });

    test('serializes and deserializes PendingSyncOperation faithfully', () {
      final op = PendingSyncOperation(
        id: 'op-uuid-999',
        entityType: 'person',
        entityId: 'person-123',
        action: 'upsert',
        snapshot: {'name': 'Usman Ali', 'phone': '+923001234567'},
        clientVersion: 2,
        createdAt: DateTime.parse('2026-10-19T18:00:00Z'),
        retryCount: 1,
        workspaceId: 'ws-alpha',
      );

      final jsonString = op.serialize();
      final revived = PendingSyncOperation.deserialize(jsonString);

      expect(revived.id, equals(op.id));
      expect(revived.entityType, equals(op.entityType));
      expect(revived.entityId, equals(op.entityId));
      expect(revived.snapshot['name'], equals('Usman Ali'));
      expect(revived.clientVersion, equals(2));
      expect(revived.retryCount, equals(1));
      expect(revived.workspaceId, equals('ws-alpha'));
    });
  });

  group('SyncEngine State Machine & Coordination', () {
    test('executes pull then pushes offline queue and clears accepted ops',
        () async {
      final queue = InMemorySyncQueue();
      final appliedEntities = <String, List<Map<String, dynamic>>>{};

      final transport = MockSyncTransport(
        pullResponse: {
          'entities': {
            'transactions': [
              {
                'id': 'txn-cloud-1',
                'description': 'From Cloud',
                'amount_paisa': 50000,
                'server_version': 105,
              }
            ]
          },
          'max_version': 105,
          'has_more': false,
        },
        pushResponse: {
          'accepted': [
            {
              'entity_id': 'txn-local-1',
              'entity_type': 'transaction',
              'new_version': 2,
              'server_version': 106,
            }
          ],
          'conflicts': [],
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        onApplyPulledEntities: (type, list) async {
          appliedEntities[type] = list;
        },
      );

      // Enqueue a local pending mutation
      await engine.enqueueOperation(PendingSyncOperation(
        id: 'pending-op-1',
        entityType: 'transaction',
        entityId: 'txn-local-1',
        action: 'upsert',
        snapshot: {'description': 'Tea Stall', 'amount_paisa': 15000},
        clientVersion: 1,
        createdAt: DateTime.now(),
        workspaceId: 'ws-main',
      ));

      expect(engine.status.pendingOperationsCount, equals(1));

      // Run synchronization
      final result = await engine.synchronize('ws-main');

      expect(result.success, isTrue);
      expect(result.itemsPulled, equals(1));
      expect(result.itemsPushed, equals(1));
      expect(result.conflictsCount, equals(0));

      // Verify pulled entity was applied
      expect(appliedEntities['transactions'], isNotNull);
      expect(
          appliedEntities['transactions']!.first['id'], equals('txn-cloud-1'));

      // Verify queue was drained
      expect(await queue.count(workspaceId: 'ws-main'), equals(0));
      expect(engine.status.pendingOperationsCount, equals(0));
      expect(engine.status.lastSyncVersion, equals(105));
      expect(engine.status.state, equals(SyncState.idle));
    });

    test('handles conflicts returned from server by dequeueing from retry loop',
        () async {
      final queue = InMemorySyncQueue();

      final transport = MockSyncTransport(
        pullResponse: {'entities': {}, 'max_version': 100, 'has_more': false},
        pushResponse: {
          'accepted': [],
          'conflicts': [
            {
              'entity_id': 'txn-conflict-1',
              'entity_type': 'transaction',
              'resolution': 'server_wins',
              'server_version': 101,
            }
          ],
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        onApplyPulledEntities: (_, __) async {},
      );

      await engine.enqueueOperation(PendingSyncOperation(
        id: 'pending-conflict-1',
        entityType: 'transaction',
        entityId: 'txn-conflict-1',
        action: 'upsert',
        snapshot: {'amount_paisa': 999999},
        clientVersion: 1,
        createdAt: DateTime.now(),
        workspaceId: 'ws-main',
      ));

      final result = await engine.synchronize('ws-main');

      expect(result.success, isTrue);
      expect(result.conflictsCount, equals(1));
      expect(await queue.count(workspaceId: 'ws-main'), equals(0));
    });

    test(
      'push batch rollback does not discard valid financial operations and retries them (SEC-04)',
      () async {
        final queue = InMemorySyncQueue();
        int pushCallCount = 0;
        final pushedBatches = <List<Map<String, dynamic>>>[];

        final transport = _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async {
            return {'entities': {}, 'max_version': 100, 'has_more': false};
          },
          onPush: ({required workspaceId, required changes}) async {
            pushCallCount++;
            pushedBatches.add(List.from(changes));
            if (pushCallCount == 1) {
              // First push: batch with valid and invalid item rolls back
              return {
                'accepted': [],
                'conflicts': [
                  {
                    'entity_id': 'invalid-txn-id',
                    'entity_type': 'transaction',
                    'resolution': 'rejected',
                  }
                ],
                'rolled_back': ['valid-txn-id'],
              };
            } else {
              // Second push: retrying the valid item alone succeeds
              return {
                'accepted': [
                  {
                    'entity_id': 'valid-txn-id',
                    'entity_type': 'transaction',
                    'new_version': 2,
                    'server_version': 102,
                  }
                ],
                'conflicts': [],
                'rolled_back': [],
              };
            }
          },
        );

        final engine = SyncEngine(
          queue: queue,
          transport: transport,
          onApplyPulledEntities: (_, __) async {},
        );

        // Enqueue 1 valid financial transaction and 1 invalid transaction
        final opValid = PendingSyncOperation(
          id: 'op-valid',
          entityType: 'transaction',
          entityId: 'valid-txn-id',
          action: 'upsert',
          snapshot: {'description': 'Rent Payment', 'amount_paisa': 5000000},
          clientVersion: 1,
          createdAt: DateTime.now().subtract(const Duration(minutes: 2)),
          workspaceId: 'ws-main',
        );
        final opInvalid = PendingSyncOperation(
          id: 'op-invalid',
          entityType: 'transaction',
          entityId: 'invalid-txn-id',
          action: 'upsert',
          snapshot: {'description': 'Malformed Item', 'amount_paisa': 0},
          clientVersion: 1,
          createdAt: DateTime.now().subtract(const Duration(minutes: 1)),
          workspaceId: 'ws-main',
        );

        await engine.enqueueOperation(opValid);
        await engine.enqueueOperation(opInvalid);
        expect(await queue.count(workspaceId: 'ws-main'), equals(2));

        // Synchronize
        final result = await engine.synchronize('ws-main');

        expect(result.success, isTrue);
        expect(result.conflictsCount, equals(1));
        expect(result.itemsPushed, equals(1));

        // Verify push was called twice:
        // 1st push had both [valid, invalid]
        // 2nd push had only [valid] (retried after invalid was dequeued)
        expect(pushCallCount, equals(2));
        expect(
          pushedBatches[0].map((c) => c['entity_id']),
          containsAll(['valid-txn-id', 'invalid-txn-id']),
        );
        expect(
          pushedBatches[1].map((c) => c['entity_id']),
          equals(['valid-txn-id']),
        );

        // Queue is now completely drained (no financial operations were lost or abandoned)
        expect(await queue.count(workspaceId: 'ws-main'), equals(0));
      },
    );

    test(
      'pull pagination traverses multiple pages using composite cursor progression (SEC-03)',
      () async {
        final queue = InMemorySyncQueue();
        final pulledCalls = <Map<String, dynamic>>[];
        final appliedEntities = <String, List<Map<String, dynamic>>>{};

        final transport = _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async {
            pulledCalls.add({
              'sinceVersion': sinceVersion,
              'afterId': afterId,
            });

            if (afterId == null) {
              // Page 1: returns 2 items sharing version 10 with has_more = true
              return {
                'entities': {
                  'transactions': [
                    {'id': 'tx-1', 'amount_paisa': 1000, 'server_version': 10},
                    {'id': 'tx-2', 'amount_paisa': 2000, 'server_version': 10},
                  ],
                },
                'max_version': 10,
                'has_more': true,
                'next_cursor_id': 'tx-2',
              };
            } else if (afterId == 'tx-2') {
              // Page 2: returns remaining item with same version 10 and has_more = false
              return {
                'entities': {
                  'transactions': [
                    {'id': 'tx-3', 'amount_paisa': 3000, 'server_version': 10},
                  ],
                },
                'max_version': 10,
                'has_more': false,
                'next_cursor_id': null,
              };
            } else {
              return {'entities': {}, 'max_version': 10, 'has_more': false};
            }
          },
          onPush: ({required workspaceId, required changes}) async => {
            'accepted': [],
            'conflicts': [],
          },
        );

        final engine = SyncEngine(
          queue: queue,
          transport: transport,
          onApplyPulledEntities: (type, list) async {
            appliedEntities.putIfAbsent(type, () => []).addAll(list);
          },
        );

        final result = await engine.synchronize('ws-main');

        expect(result.success, isTrue);
        // All 3 items pulled across the 2 pages
        expect(result.itemsPulled, equals(3));
        expect(appliedEntities['transactions']!.length, equals(3));
        expect(
          appliedEntities['transactions']!.map((t) => t['id']),
          equals(['tx-1', 'tx-2', 'tx-3']),
        );

        // Verify cursor progression
        expect(pulledCalls.length, equals(2));
        expect(pulledCalls[0], equals({'sinceVersion': 0, 'afterId': null}));
        expect(pulledCalls[1], equals({'sinceVersion': 10, 'afterId': 'tx-2'}));

        // Verify engine recorded final version
        expect(engine.status.lastSyncVersion, equals(10));
      },
    );
  });

  group('FIN-04A: Recurring Bill Sync Integrity', () {
    const uuid = Uuid();

    test(
        'outbound recurring bill via HybridRecurringBillRepository sends server wire format and updates accepted version',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();
      final pushedPayloads = <List<Map<String, dynamic>>>[];

      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 10, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          pushedPayloads.add(changes);
          final c = changes.first;
          final data = c['data'] as Map<String, dynamic>;
          final nextVer = pushedPayloads.length;
          return {
            'accepted': [
              {
                'entity_id': c['entity_id'],
                'entity_type': 'recurring_bill',
                'new_version': nextVer,
                'server_version': 50 + nextVer,
              }
            ],
            'conflicts': [],
            'rolled_back': [],
            'echo_total': data['total_paisa'],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(box, entities);
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type == 'recurring_bill' || type == 'recurring_bills') {
            await HiveRecurringBillRepository.applyAcceptedVersions(
              box,
              accepted,
            );
          }
        },
      );

      final hybridRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
        syncEngine: engine,
      );

      final bill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Office Fiber',
        category: RecurringCategory.internet,
        totalAmount: Money.fromPaisa(850025),
        frequency: RecurringFrequency.monthly,
        dueDay: 15,
        nextDueDate: DateTime.utc(2026, 12, 15),
        createdAt: DateTime.utc(2026, 11, 20),
        notes: 'PTCL Fiber',
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(850025),
            isPaid: false,
          ),
        ],
      );

      Future<void> waitForBackgroundSync() async {
        await Future<void>.delayed(Duration.zero);
        while (engine.isSyncing) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      }

      // Save 1 (Create) -> _safeSync pushes & server accepts version 1
      await hybridRepo.save(bill);
      await waitForBackgroundSync();
      expect(engine.status.state, equals(SyncState.idle));
      expect(pushedPayloads.length, equals(1));
      expect(pushedPayloads[0].first['client_version'], equals(1));

      final sentWire = pushedPayloads[0].first['data'] as Map<String, dynamic>;
      expect(sentWire['workspace_id'], equals(wsId));
      expect(sentWire['total_paisa'], equals(850025));
      expect(sentWire['total_paisa'], isA<int>());
      expect(sentWire['due_day'], equals(15));
      expect(sentWire['next_due_date'], equals('2026-12-15'));
      expect(sentWire['created_at'], equals('2026-11-20T00:00:00.000Z'));
      expect(sentWire.containsKey('totalAmount'), isFalse);
      final wireMembers = sentWire['members'] as List;
      expect(wireMembers.first['person_id'], equals(p1));
      expect(wireMembers.first['share_paisa'], equals(850025));
      expect(wireMembers.first['is_paid'], isFalse);

      // Save 2 (Update) -> client_version=1 base -> server bumps new_version=2
      final updatedBill = (await hybridRepo.getById(billId))!.copyWith(
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(850025),
            isPaid: true,
            paidDate: DateTime.utc(2026, 12, 1),
            paymentMethod: PaymentMethod.bankTransfer,
          ),
        ],
      );
      await hybridRepo.save(updatedBill);
      await waitForBackgroundSync();
      expect(pushedPayloads.length, equals(2));
      expect(pushedPayloads[1].first['client_version'], equals(1));
      expect((await hybridRepo.getById(billId))!.syncedVersion, equals(2));

      // Save 3 (Subsequent update) -> sends client_version=2 (NOT hardcoded 1!)
      final updatedBill2 = updatedBill.copyWith(title: 'Office Fiber Plus');
      await hybridRepo.save(updatedBill2);
      await waitForBackgroundSync();
      expect(pushedPayloads.length, equals(3));
      expect(pushedPayloads[2].first['client_version'], equals(2));
      expect((await hybridRepo.getById(billId))!.syncedVersion, equals(3));

      // Delete -> uses tracked version 3 (NOT hardcoded 1)
      await hybridRepo.delete(billId);
      await waitForBackgroundSync();
      expect(pushedPayloads.length, equals(4));
      expect(pushedPayloads[3].first['action'], equals('delete'));
      expect(pushedPayloads[3].first['client_version'], equals(3));
    });

    test(
        'offline create plus chained edits and pulled entity version tracking advance client_version accurately',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final pulledId = uuid.v4();
      final p1 = uuid.v4();

      // 1. Offline create + 2 edits queued without calling synchronize yet
      final hybridOffline = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
      );
      final draft = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Offline Rent',
        category: RecurringCategory.rent,
        totalAmount: Money.fromRupees(30000),
        dueDay: 5,
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromRupees(30000),
          ),
        ],
      );
      await hybridOffline.save(draft);
      await hybridOffline.save(draft.copyWith(title: 'Offline Rent v2'));
      await hybridOffline.save(draft.copyWith(title: 'Offline Rent v3'));

      final offlineBatch = await queue.peekBatch(workspaceId: wsId);
      expect(offlineBatch.length, equals(3));
      expect(
        offlineBatch.map((op) => op.clientVersion),
        equals([1, 1, 2]),
      );

      // 2. Pulled bill at server version 5 retains base version 5 for next local edit
      await HiveRecurringBillRepository.applyPulledEntities(box, [
        {
          'id': pulledId,
          'workspace_id': wsId,
          'title': 'Pulled Bill',
          'category': 'gas',
          'total_paisa': 150000,
          'currency_code': 'PKR',
          'frequency': 'monthly',
          'due_day': 10,
          'next_due_date': '2026-12-10',
          'version': 5,
          'server_version': 22,
          'members': [
            {'person_id': p1, 'share_paisa': 150000, 'is_paid': false},
          ],
        },
      ]);

      final pulled = await hybridOffline.getById(pulledId);
      await hybridOffline.save(pulled!.copyWith(title: 'Local Edit on v5'));
      await hybridOffline.save(pulled.copyWith(title: 'Local Edit 2 on v5'));

      final allQueued = await queue.peekBatch(workspaceId: wsId);
      final pulledOps = allQueued.where((o) => o.entityId == pulledId).toList();
      expect(pulledOps.map((o) => o.clientVersion), equals([5, 6]));
    });

    test(
        'rejected recurring-bill operation is NOT silently dequeued, increments retryCount, reports failure, and retries cleanly',
        () async {
      final queue = InMemorySyncQueue();
      final wsId = uuid.v4();
      final billId = uuid.v4();
      var attempts = 0;

      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          attempts++;
          if (attempts == 1) {
            return {
              'accepted': [],
              'conflicts': [
                {
                  'entity_id': billId,
                  'entity_type': 'recurring_bill',
                  'resolution': 'rejected',
                  'server_state': {
                    'validation_errors': [
                      {'field': 'due_day', 'constraint': 'must be 1..31'},
                    ],
                  },
                },
              ],
              'rolled_back': [],
            };
          }
          return {
            'accepted': [
              {
                'entity_id': billId,
                'entity_type': 'recurring_bill',
                'new_version': 1,
                'server_version': 6,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        onApplyPulledEntities: (_, __) async {},
      );

      await engine.enqueueOperation(PendingSyncOperation(
        id: 'op-rej-bill',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'upsert',
        snapshot: {
          'schemaVersion': 1,
          'id': billId,
          'workspaceId': wsId,
          'title': 'Bad Bill',
          'category': 'rent',
          'totalAmount': {
            'amountInPaisa': 50000,
            'currencyCode': 'PKR',
            'schemaVersion': 1,
          },
          'frequency': 'monthly',
          'dueDay': 10,
          'nextDueDate': '2026-12-10T00:00:00.000Z',
          'members': [],
          'createdAt': '2026-11-20T00:00:00.000Z',
        },
        clientVersion: 1,
        createdAt: DateTime.now(),
        workspaceId: wsId,
      ));

      final res1 = await engine.synchronize(wsId);
      expect(res1.success, isFalse);
      expect(res1.conflictsCount, equals(1));
      expect(res1.error, contains(billId));
      expect(engine.status.state, equals(SyncState.error));
      expect(engine.status.lastError, contains('due_day'));

      // Preserved in queue with incremented retryCount for next retry
      final remaining = await queue.peekBatch(workspaceId: wsId);
      expect(remaining.length, equals(1));
      expect(remaining.first.retryCount, equals(1));

      // Retry succeeds when server accepts
      final res2 = await engine.synchronize(wsId);
      expect(res2.success, isTrue);
      expect(res2.itemsPushed, equals(1));
      expect(await queue.count(workspaceId: wsId), equals(0));
    });

    test(
        'partial failure batch rollback retries valid recurring bill while retaining rejected recurring bill',
        () async {
      final queue = InMemorySyncQueue();
      final wsId = uuid.v4();
      final validBillId = uuid.v4();
      final invalidBillId = uuid.v4();
      final pushedIdsPerCall = <List<String>>[];

      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          pushedIdsPerCall
              .add(changes.map((c) => c['entity_id'].toString()).toList());
          if (pushedIdsPerCall.length == 1) {
            return {
              'accepted': [],
              'conflicts': [
                {
                  'entity_id': invalidBillId,
                  'entity_type': 'recurring_bill',
                  'resolution': 'rejected',
                  'server_state': {'error': 'Invalid bill payload'},
                },
              ],
              'rolled_back': [validBillId],
            };
          }
          return {
            'accepted': [
              {
                'entity_id': validBillId,
                'entity_type': 'recurring_bill',
                'new_version': 1,
                'server_version': 12,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        onApplyPulledEntities: (_, __) async {},
      );

      final validBill = RecurringBill(
        id: validBillId,
        workspaceId: wsId,
        title: 'Valid Gas Bill',
        category: RecurringCategory.gas,
        totalAmount: Money.fromRupees(2500),
        dueDay: 12,
        members: const [],
      );

      await engine.enqueueOperation(PendingSyncOperation(
        id: 'op-valid-bill',
        entityType: 'recurring_bill',
        entityId: validBillId,
        action: 'upsert',
        snapshot: validBill.toJson(),
        clientVersion: 1,
        createdAt: DateTime.now().subtract(const Duration(minutes: 2)),
        workspaceId: wsId,
      ));
      await engine.enqueueOperation(PendingSyncOperation(
        id: 'op-invalid-bill',
        entityType: 'recurring_bill',
        entityId: invalidBillId,
        action: 'upsert',
        snapshot: {'id': invalidBillId, 'title': ''},
        clientVersion: 1,
        createdAt: DateTime.now().subtract(const Duration(minutes: 1)),
        workspaceId: wsId,
      ));

      final result = await engine.synchronize(wsId);

      // Valid bill succeeded on retry; invalid bill preserved in queue & error surfaced
      expect(result.success, isFalse);
      expect(result.itemsPushed, equals(1));
      expect(pushedIdsPerCall.length, equals(2));
      expect(pushedIdsPerCall[0], equals([validBillId, invalidBillId]));
      expect(pushedIdsPerCall[1], equals([validBillId]));

      final leftInQueue = await queue.peekBatch(workspaceId: wsId);
      expect(leftInQueue.length, equals(1));
      expect(leftInQueue.single.entityId, equals(invalidBillId));
      expect(leftInQueue.single.retryCount, equals(1));
    });

    test(
        'lost/unacknowledged recurring-bill mutation does not report success and stays retryable',
        () async {
      final queue = InMemorySyncQueue();
      final wsId = uuid.v4();
      final billId = uuid.v4();

      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 1, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async => {
          'accepted': [],
          'conflicts': [],
          'rolled_back': [],
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        onApplyPulledEntities: (_, __) async {},
      );

      final bill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Water Tanker',
        category: RecurringCategory.water,
        totalAmount: Money.fromRupees(4000),
        dueDay: 8,
        members: const [],
      );
      await engine.enqueueOperation(PendingSyncOperation(
        id: 'op-lost-bill',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'upsert',
        snapshot: bill.toJson(),
        clientVersion: 1,
        createdAt: DateTime.now(),
        workspaceId: wsId,
      ));

      final result = await engine.synchronize(wsId);
      expect(result.success, isFalse);
      expect(result.error, contains('not acknowledged'));
      expect(engine.status.state, equals(SyncState.error));
      final left = await queue.peekBatch(workspaceId: wsId);
      expect(left.length, equals(1));
      expect(left.first.retryCount, equals(1));
    });

    test(
        'server_wins recurring-bill conflict applies authoritative server_state locally',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 10, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async => {
          'accepted': [],
          'conflicts': [
            {
              'entity_id': billId,
              'entity_type': 'recurring_bill',
              'resolution': 'server_wins',
              'server_version': 25,
              'server_state': {
                'id': billId,
                'workspace_id': wsId,
                'title': 'Authoritative Rent',
                'category': 'rent',
                'total_paisa': 5000000,
                'currency_code': 'PKR',
                'frequency': 'monthly',
                'due_day': 5,
                'next_due_date': '2026-12-05',
                'version': 3,
                'server_version': 25,
                'members': [
                  {
                    'person_id': p1,
                    'share_paisa': 5000000,
                    'is_paid': true,
                  }
                ],
              },
            },
          ],
          'rolled_back': [],
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(box, entities);
          }
        },
      );

      final staleBill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Stale Rent',
        category: RecurringCategory.rent,
        totalAmount: Money.fromRupees(40000),
        dueDay: 5,
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromRupees(40000),
            isPaid: false,
          ),
        ],
      );
      await engine.enqueueOperation(PendingSyncOperation(
        id: 'op-sw-bill',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'upsert',
        snapshot: staleBill.toJson(),
        clientVersion: 1,
        createdAt: DateTime.now(),
        workspaceId: wsId,
      ));

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue, reason: 'sync error: ${res.error}');
      expect(await queue.count(workspaceId: wsId), equals(0));
      expect(engine.knownEntityVersion('recurring_bill', billId), equals(3));

      final localRepo = HiveRecurringBillRepository(box);
      final saved = await localRepo.getById(billId);
      expect(saved, isNotNull);
      expect(saved!.title, equals('Authoritative Rent'));
      expect(saved.totalAmount.paisa, equals(5000000));
      expect(saved.members.single.isPaid, isTrue);
      expect(saved.version, equals(3));
      expect(saved.syncedVersion, equals(3));
    });

    test(
        'FIN-04A #1a: Pull-before-Push stale v1 does not overwrite offline edit after cold restart and Push ACK advances syncedVersion',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      // Seed local Hive at version 1, syncedVersion 1 (as from prior session)
      final initialBill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Original Server Title',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(4500000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(4500000),
            isPaid: false,
          ),
        ],
      );
      await localRepo.save(initialBill);

      // Offline edit after restart (no syncEngine attached)
      final offlineRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
      );
      final editedOffline = initialBill.copyWith(
        title: 'Edited Offline Title',
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(4500000),
            isPaid: true,
            paymentMethod: PaymentMethod.bankTransfer,
            referenceNote: 'offline-raast',
          ),
        ],
      );
      await offlineRepo.save(editedOffline);

      // Fresh SyncEngine (cold restart: lastSyncVersion=0, _knownEntityVersions empty)
      var applyCalls = 0;
      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {
          'entities': {
            'recurring_bills': [
              {
                'id': billId,
                'workspace_id': wsId,
                'title': 'Original Server Title',
                'category': 'rent',
                'total_paisa': 4500000,
                'currency_code': 'PKR',
                'frequency': 'monthly',
                'due_day': 5,
                'next_due_date': '2026-12-05',
                'version': 1,
                'is_deleted': false,
                'created_at': '2026-11-20T00:00:00.000Z',
                'members': [
                  {
                    'person_id': p1,
                    'share_paisa': 4500000,
                    'currency_code': 'PKR',
                    'is_paid': false,
                  },
                ],
              },
            ],
          },
          'max_version': 10,
          'has_more': false,
        },
        onPush: ({required workspaceId, required changes}) async {
          expect(changes.length, equals(1));
          expect(changes.first['client_version'], equals(1));
          expect(
            (changes.first['data'] as Map<String, dynamic>)['title'],
            equals('Edited Offline Title'),
          );
          return {
            'accepted': [
              {
                'entity_id': billId,
                'entity_type': 'recurring_bill',
                'new_version': 2,
                'server_version': 20,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          applyCalls++;
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(
              box,
              entities,
            );
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(
              box,
              accepted,
            );
          }
        },
      );

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue, reason: 'sync error: ${res.error}');
      expect(applyCalls, equals(0), reason: 'Stale pulled bill must be skipped while pending ops exist');
      expect(await queue.count(workspaceId: wsId), equals(0));

      final stored = await localRepo.getById(billId);
      expect(stored, isNotNull);
      expect(stored!.title, equals('Edited Offline Title'));
      expect(stored.members.single.isPaid, isTrue);
      expect(stored.members.single.referenceNote, equals('offline-raast'));
      expect(stored.version, equals(2));
      expect(stored.syncedVersion, equals(2));
      expect(engine.status.lastSyncVersion, equals(10));
    });

    test(
        'FIN-04A #1b: concurrent server merge triggers post-push reconcile and pending delete is not resurrected by Pull-before-Push',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final offlineRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
      );
      final wsId = uuid.v4();
      final billKeepId = uuid.v4();
      final billDeleteId = uuid.v4();
      final p1 = uuid.v4();

      final baseKeep = RecurringBill(
        id: billKeepId,
        workspaceId: wsId,
        title: 'Water Bill',
        category: RecurringCategory.water,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 10,
        nextDueDate: DateTime.utc(2026, 12, 10),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(100000),
            isPaid: false,
          ),
        ],
      );
      final baseDelete = RecurringBill(
        id: billDeleteId,
        workspaceId: wsId,
        title: 'Canceled Gym',
        category: RecurringCategory.other,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 10,
        nextDueDate: DateTime.utc(2026, 12, 10),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(100000),
            isPaid: false,
          ),
        ],
      );
      await localRepo.save(baseKeep);
      await localRepo.save(baseDelete);

      // Local edit on billKeep (base v1) + local delete on billDelete (base v1)
      await offlineRepo.save(baseKeep.copyWith(title: 'Water Bill Local Title'));
      await offlineRepo.delete(billDeleteId);
      expect(await localRepo.getById(billDeleteId), isNull);

      var pullCount = 0;
      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async {
          pullCount++;
          if (pullCount == 1) {
            // Pull-before-Push: billKeep is ahead on server (v2 with remote note),
            // billDelete still exists non-deleted (v1).
            return {
              'entities': {
                'recurring_bills': [
                  {
                    'id': billKeepId,
                    'workspace_id': wsId,
                    'title': 'Water Bill',
                    'notes': 'Remote merged note',
                    'category': 'water',
                    'total_paisa': 100000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 10,
                    'next_due_date': '2026-12-10',
                    'version': 2,
                    'is_deleted': false,
                    'created_at': '2026-11-20T00:00:00.000Z',
                    'members': [
                      {
                        'person_id': p1,
                        'share_paisa': 100000,
                        'currency_code': 'PKR',
                        'is_paid': false,
                      },
                    ],
                  },
                  {
                    'id': billDeleteId,
                    'workspace_id': wsId,
                    'title': 'Canceled Gym',
                    'category': 'other',
                    'total_paisa': 100000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 10,
                    'next_due_date': '2026-12-10',
                    'version': 1,
                    'is_deleted': false,
                    'created_at': '2026-11-20T00:00:00.000Z',
                    'members': [],
                  },
                ],
              },
              'max_version': 15,
              'has_more': false,
            };
          }
          // Reconcile pull after concurrent merge returns authoritative v3 state
          return {
            'entities': {
              'recurring_bills': [
                {
                  'id': billKeepId,
                  'workspace_id': wsId,
                  'title': 'Water Bill Local Title',
                  'notes': 'Remote merged note',
                  'category': 'water',
                  'total_paisa': 100000,
                  'currency_code': 'PKR',
                  'frequency': 'monthly',
                  'due_day': 10,
                  'next_due_date': '2026-12-10',
                  'version': 3,
                  'is_deleted': false,
                  'created_at': '2026-11-20T00:00:00.000Z',
                  'members': [
                    {
                      'person_id': p1,
                      'share_paisa': 100000,
                      'currency_code': 'PKR',
                      'is_paid': false,
                    },
                  ],
                },
              ],
            },
            'max_version': 22,
            'has_more': false,
          };
        },
        onPush: ({required workspaceId, required changes}) async {
          return {
            'accepted': [
              {
                'entity_id': billKeepId,
                'entity_type': 'recurring_bill',
                'new_version': 3,
                'server_version': 21,
              },
              {
                'entity_id': billDeleteId,
                'entity_type': 'recurring_bill',
                'new_version': 2,
                'server_version': 22,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(
              box,
              entities,
            );
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(
              box,
              accepted,
            );
          }
        },
      );

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue, reason: 'sync error: ${res.error}');
      expect(pullCount, equals(2), reason: 'Concurrent skipped server version > client_version triggers reconcile pull');
      expect(await localRepo.getById(billDeleteId), isNull, reason: 'Deleted bill must not be resurrected');

      final reconciled = await localRepo.getById(billKeepId);
      expect(reconciled, isNotNull);
      expect(reconciled!.title, equals('Water Bill Local Title'));
      expect(reconciled.notes, equals('Remote merged note'));
      expect(reconciled.version, equals(3));
      expect(reconciled.syncedVersion, equals(3));
      expect(engine.status.lastSyncVersion, equals(22));
    });

    test(
        'FIN-04A #2a: superseding failed rejected op preserves confirmed client_version and quarantines permanently invalid op after bounded retries',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      final baseBill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Synced Gas Bill',
        category: RecurringCategory.gas,
        totalAmount: Money.fromPaisa(200000),
        dueDay: 12,
        nextDueDate: DateTime.utc(2026, 12, 12),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(200000),
          ),
        ],
      );
      await localRepo.save(baseBill);

      final offlineRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
      );

      // Enqueue local edit (valid locally; server rejects on first attempt)
      await offlineRepo.save(baseBill.copyWith(dueDay: 28, title: 'Bad Edit'));

      final pushedClientVersions = <int>[];
      var acceptNextPush = false;
      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          final c = changes.first;
          pushedClientVersions.add(c['client_version'] as int);
          if (!acceptNextPush) {
            return {
              'accepted': [],
              'conflicts': [
                {
                  'entity_id': c['entity_id'],
                  'entity_type': 'recurring_bill',
                  'resolution': 'rejected',
                  'server_version': 5,
                  'error': 'Validation error: due_day out of range',
                },
              ],
              'rolled_back': [],
            };
          }
          return {
            'accepted': [
              {
                'entity_id': c['entity_id'],
                'entity_type': 'recurring_bill',
                'new_version': 2,
                'server_version': 6,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        maxRecurringBillRetries: 3,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (_, __) async {},
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(
              box,
              accepted,
            );
          }
        },
      );

      final r1 = await engine.synchronize(wsId);
      expect(r1.success, isFalse);
      expect(pushedClientVersions, equals([1]));
      expect((await queue.peekBatch(workspaceId: wsId)).single.retryCount, equals(1));

      // Repair locally via HybridRecurringBillRepository: supersedes failed op with
      // confirmed client_version=1 (not poisoned version 2!)
      await offlineRepo.save(baseBill.copyWith(dueDay: 14, title: 'Repaired Edit'));
      final queuedAfterRepair = await queue.peekBatch(workspaceId: wsId);
      expect(queuedAfterRepair.length, equals(1));
      expect(queuedAfterRepair.single.clientVersion, equals(1));
      expect(queuedAfterRepair.single.retryCount, equals(0));

      acceptNextPush = true;
      final r2 = await engine.synchronize(wsId);
      expect(r2.success, isTrue);
      expect(pushedClientVersions, equals([1, 1]));
      expect(await queue.count(workspaceId: wsId), equals(0));

      // Now verify bounded retry quarantine after 3 permanent rejections
      final badId = uuid.v4();
      final badBill = RecurringBill(
        id: badId,
        workspaceId: wsId,
        title: 'Permanent Invalid',
        category: RecurringCategory.gas,
        totalAmount: Money.fromPaisa(200000),
        dueDay: 12,
        nextDueDate: DateTime.utc(2026, 12, 12),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: null,
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(200000),
          ),
        ],
      );
      await offlineRepo.save(badBill);
      acceptNextPush = false;

      expect((await engine.synchronize(wsId)).success, isFalse); // retryCount -> 1
      expect(await queue.quarantinedCount(), equals(0));
      expect((await engine.synchronize(wsId)).success, isFalse); // retryCount -> 2
      expect(await queue.quarantinedCount(), equals(0));
      final rQuarantine = await engine.synchronize(wsId); // retryCount reaches 3 -> quarantine
      expect(rQuarantine.success, isFalse);
      expect(await queue.quarantinedCount(), equals(1));
      expect(await queue.count(workspaceId: wsId), equals(0));
      final quarantined = await queue.getQuarantinedOperations();
      expect(quarantined.single.errorMessage, contains('due_day out of range'));
    });

    test(
        'FIN-04A #2b: >50 retained rejected recurring-bill ops do not starve later queued valid operations',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final offlineRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
      );
      final wsId = uuid.v4();
      final p1 = uuid.v4();

      // Enqueue 52 failing recurring bills first
      final badIds = <String>{};
      for (int i = 0; i < 52; i++) {
        final id = uuid.v4();
        badIds.add(id);
        await offlineRepo.save(
          RecurringBill(
            id: id,
            workspaceId: wsId,
            title: 'Invalid Bill $i',
            category: RecurringCategory.other,
            totalAmount: Money.fromPaisa(10000),
            dueDay: 1,
            nextDueDate: DateTime.utc(2026, 12, 1),
            frequency: RecurringFrequency.monthly,
            createdAt: DateTime.utc(2026, 11, 20),
            members: [
              RecurringBillMember(
                personId: p1,
                shareAmount: Money.fromPaisa(10000),
              ),
            ],
          ),
        );
      }

      // Enqueue a valid 53rd bill strictly behind the 52 stuck items
      final validBill53Id = uuid.v4();
      await offlineRepo.save(
        RecurringBill(
          id: validBill53Id,
          workspaceId: wsId,
          title: 'Valid 53rd Bill',
          category: RecurringCategory.rent,
          totalAmount: Money.fromPaisa(500000),
          dueDay: 5,
          nextDueDate: DateTime.utc(2026, 12, 5),
          frequency: RecurringFrequency.monthly,
          createdAt: DateTime.utc(2026, 11, 20),
          members: [
            RecurringBillMember(
              personId: p1,
              shareAmount: Money.fromPaisa(500000),
            ),
          ],
        ),
      );

      final pushedBatches = <List<String>>[];
      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          final batchIds = <String>[];
          final accepted = <Map<String, dynamic>>[];
          final conflicts = <Map<String, dynamic>>[];
          for (final c in changes) {
            final id = c['entity_id'] as String;
            batchIds.add(id);
            if (badIds.contains(id)) {
              conflicts.add({
                'entity_id': id,
                'entity_type': 'recurring_bill',
                'resolution': 'rejected',
                'server_version': 5,
                'error': 'Validation error: bad recurring payload',
              });
            } else {
              accepted.add({
                'entity_id': id,
                'entity_type': 'recurring_bill',
                'new_version': 1,
                'server_version': 60,
              });
            }
          }
          pushedBatches.add(batchIds);
          return {
            'accepted': accepted,
            'conflicts': conflicts,
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        maxRecurringBillRetries: 5,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (_, __) async {},
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(
              box,
              accepted,
            );
          }
        },
      );

      // Cycle 1 pushes first 50 rejected ops in batch 0, then expands peekLimit
      // in batch 1 past all 52 retained rejected ops to push the 53rd valid bill.
      await engine.synchronize(wsId);
      expect(pushedBatches.length, greaterThanOrEqualTo(2));
      expect(pushedBatches.first.contains(validBill53Id), isFalse);
      expect(
        pushedBatches.expand((b) => b).contains(validBill53Id),
        isTrue,
        reason: '53rd valid operation must not be starved behind 52 rejected bills',
      );
      final saved53 = await localRepo.getById(validBill53Id);
      expect(saved53?.syncedVersion, equals(1));

      // Enqueue a 54th valid bill while all 52 failed ops remain at front of queue (retryCount=1)
      final validBill54Id = uuid.v4();
      await offlineRepo.save(
        RecurringBill(
          id: validBill54Id,
          workspaceId: wsId,
          title: 'Valid 54th Bill',
          category: RecurringCategory.rent,
          totalAmount: Money.fromPaisa(600000),
          dueDay: 6,
          nextDueDate: DateTime.utc(2026, 12, 6),
          frequency: RecurringFrequency.monthly,
          createdAt: DateTime.utc(2026, 11, 20),
          members: [
            RecurringBillMember(
              personId: p1,
              shareAmount: Money.fromPaisa(600000),
            ),
          ],
        ),
      );
      final batchCountBeforeCycle2 = pushedBatches.length;
      await engine.synchronize(wsId);
      final cycle2Pushed = pushedBatches.skip(batchCountBeforeCycle2).expand((b) => b);
      expect(cycle2Pushed.contains(validBill54Id), isTrue);
      expect((await localRepo.getById(validBill54Id))?.syncedVersion, equals(1));
    });

    test(
        'FIN-04A #3: same-entity multi-op batch keeps trailing rolled_back op queued when leading op gets server_wins',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      final op1Bill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Conflict Edit 1',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(300000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(300000)),
        ],
      );
      final op2Bill = op1Bill.copyWith(title: 'Trailing RolledBack Edit 2');
      await localRepo.save(op2Bill);

      await queue.enqueue(PendingSyncOperation(
        id: 'op-1-conflict',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'upsert',
        snapshot: op1Bill.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 0),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'op-2-rolledback',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'upsert',
        snapshot: op2Bill.toJson(),
        clientVersion: 2,
        createdAt: DateTime.utc(2026, 11, 20, 10, 1),
        workspaceId: wsId,
        userId: 'user-1',
      ));

      final pushedTitlesByBatch = <List<String>>[];
      var pushCall = 0;
      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          pushCall++;
          pushedTitlesByBatch.add(
            changes
                .map((c) => (c['data'] as Map<String, dynamic>)['title'] as String)
                .toList(),
          );
          if (pushCall == 1) {
            // Entity serialization sends ONLY Op1(billId) in Batch 1 so real-server
            // rollback does not create same-entity ambiguity with trailing Op2(billId).
            expect(changes.length, equals(1));
            return {
              'accepted': [],
              'conflicts': [
                {
                  'entity_id': billId,
                  'entity_type': 'recurring_bill',
                  'resolution': 'server_wins',
                  'server_version': 10,
                  'server_state': {
                    'id': billId,
                    'workspace_id': wsId,
                    'title': 'Authoritative v2',
                    'category': 'rent',
                    'total_paisa': 400000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 5,
                    'next_due_date': '2026-12-05',
                    'version': 2,
                    'is_deleted': false,
                    'created_at': '2026-11-20T00:00:00.000Z',
                    'members': [
                      {
                        'person_id': p1,
                        'share_paisa': 400000,
                        'currency_code': 'PKR',
                        'is_paid': true,
                      },
                    ],
                  },
                },
              ],
              // Real SyncService excludes the conflicted entityId from rolled_back
              'rolled_back': [],
            };
          }
          expect(changes.length, equals(1));
          expect(
            (changes.first['data'] as Map<String, dynamic>)['title'],
            equals('Trailing RolledBack Edit 2'),
          );
          return {
            'accepted': [
              {
                'entity_id': billId,
                'entity_type': 'recurring_bill',
                'new_version': 3,
                'server_version': 11,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(
              box,
              entities,
            );
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(
              box,
              accepted,
            );
          }
        },
      );

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue, reason: 'sync error: ${res.error}');
      // Batch 1 sent Op1 alone; Op1 was dequeued on server_wins (with empty rolled_back)
      // while Op2 remained safely queued (stale server_state deferred), then Batch 2 delivered Op2.
      expect(pushCall, equals(2));
      expect(pushedTitlesByBatch, equals([
        ['Conflict Edit 1'],
        ['Trailing RolledBack Edit 2'],
      ]));
      expect(await queue.count(workspaceId: wsId), equals(0));
      expect(await queue.quarantinedCount(), equals(0));
      final stored = await localRepo.getById(billId);
      expect(stored?.title, equals('Trailing RolledBack Edit 2'));
      expect(stored?.syncedVersion, equals(3));
    });

    test(
        'FIN-04A #7: corrupt recurring-bill pull preserves pre-existing Hive record, saves valid siblings, clamps sync cursor, and stops pagination loop',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final existingBillId = uuid.v4();
      final validSiblingId = uuid.v4();
      final p1 = uuid.v4();

      // Seed valid existing bill in Hive that will receive a corrupt update
      final protectedBill = RecurringBill(
        id: existingBillId,
        workspaceId: wsId,
        title: 'Protected Existing Title',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(4500000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 2,
        syncedVersion: 2,
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(4500000),
          ),
        ],
      );
      await localRepo.save(protectedBill);

      var pullCalls = 0;
      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async {
          pullCalls++;
          return {
            'entities': {
              'recurring_bills': [
                {
                  'id': validSiblingId,
                  'workspace_id': wsId,
                  'title': 'Valid Sibling Utility',
                  'category': 'electricity',
                  'total_paisa': 800000,
                  'currency_code': 'PKR',
                  'frequency': 'monthly',
                  'due_day': 18,
                  'next_due_date': '2026-12-18',
                  'version': 1,
                  'is_deleted': false,
                  'server_version': 50,
                  'created_at': '2026-11-20T00:00:00.000Z',
                  'members': [
                    {
                      'person_id': p1,
                      'share_paisa': 800000,
                      'currency_code': 'PKR',
                      'is_paid': false,
                    },
                  ],
                },
                {
                  'id': existingBillId,
                  'workspace_id': wsId,
                  'title': 99999, // corrupt non-string title
                  'category': 'rent',
                  'total_paisa': 'not-an-int', // corrupt money field
                  'currency_code': 'PKR',
                  'frequency': 'monthly',
                  'due_day': 5,
                  'next_due_date': '2026-12-05',
                  'version': 3,
                  'is_deleted': false,
                  'server_version': 105,
                },
              ],
            },
            'max_version': 200,
            'has_more': true, // Must stop instead of spinning in endless loop
          };
        },
        onPush: ({required workspaceId, required changes}) async => {
          'accepted': [],
          'conflicts': [],
          'rolled_back': [],
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(
              box,
              entities,
            );
          }
        },
      );

      final res = await engine.synchronize(wsId);
      expect(pullCalls, equals(1), reason: 'Must break pagination loop on corrupt page');
      expect(res.success, isFalse);
      expect(engine.status.state, equals(SyncState.error));
      expect(engine.status.lastError, isNotNull);
      expect(engine.status.lastSyncVersion, equals(104));

      // Valid existing bill is preserved untouched; valid sibling is saved
      final preserved = await localRepo.getById(existingBillId);
      expect(preserved?.title, equals('Protected Existing Title'));
      expect(preserved?.totalAmount.paisa, equals(4500000));

      final sibling = await localRepo.getById(validSiblingId);
      expect(sibling?.title, equals('Valid Sibling Utility'));
      expect(sibling?.totalAmount.paisa, equals(800000));
    });

    test(
        'FIN-04A Finding 1a: entity serialization pushes create -> update -> update -> delete strictly 1-per-batch in FIFO order',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final offlineRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
      );
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      final draft = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Seq v1',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(100000)),
        ],
      );
      await offlineRepo.save(draft);
      await offlineRepo.save(draft.copyWith(title: 'Seq v2'));
      await offlineRepo.save(draft.copyWith(title: 'Seq v3'));
      await offlineRepo.delete(billId);

      final batchTrace = <List<String>>[];
      var seqServerVersion = 10;
      var entityServerVersion = 0;

      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          expect(changes.length, equals(1), reason: 'At most 1 op per recurring entity per batch');
          final c = changes.first;
          final action = c['action'] as String;
          final data = c['data'] as Map<String, dynamic>;
          batchTrace.add([
            '$action:${c['client_version']}:${data['title'] ?? 'deleted'}',
          ]);
          entityServerVersion++;
          seqServerVersion++;
          return {
            'accepted': [
              {
                'entity_id': billId,
                'entity_type': 'recurring_bill',
                'new_version': entityServerVersion,
                'server_version': seqServerVersion,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (_, __) async {},
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(box, accepted);
          }
        },
      );

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue, reason: 'sync error: ${res.error}');
      expect(batchTrace, equals([
        ['upsert:1:Seq v1'],
        ['upsert:1:Seq v2'],
        ['upsert:2:Seq v3'],
        ['delete:3:deleted'],
      ]));
      expect(await queue.count(workspaceId: wsId), equals(0));
      expect(await localRepo.getById(billId), isNull);
    });

    test(
        'FIN-04A Finding 1b: mixed rollback (real rolled_back) with trailing sibling preserves FIFO, rebases client_version, never false-quarantines, and avoids >50 same-entity starvation',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final billAId = uuid.v4();
      final billBId = uuid.v4();
      final p1 = uuid.v4();

      // Pre-seed synced bill B at v1
      final billB = RecurringBill(
        id: billBId,
        workspaceId: wsId,
        title: 'Bill B v1',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(350000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(350000)),
        ],
      );
      final billBFollowup = billB.copyWith(title: 'Bill B Followup v2');
      await localRepo.save(billBFollowup);

      // Enqueue: billA (valid create), Op1(billB, cv=1), Op2(billB, speculative cv=2)
      await queue.enqueue(PendingSyncOperation(
        id: 'op-a-1',
        entityType: 'recurring_bill',
        entityId: billAId,
        action: 'upsert',
        snapshot: RecurringBill(
          id: billAId,
          workspaceId: wsId,
          title: 'Bill A Valid',
          category: RecurringCategory.gas,
          totalAmount: Money.fromPaisa(100000),
          dueDay: 10,
          nextDueDate: DateTime.utc(2026, 12, 10),
          frequency: RecurringFrequency.monthly,
          createdAt: DateTime.utc(2026, 11, 20),
          members: [
            RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(100000)),
          ],
        ).toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 0),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'op-b-1',
        entityType: 'recurring_bill',
        entityId: billBId,
        action: 'upsert',
        snapshot: billB.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 1),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'op-b-2',
        entityType: 'recurring_bill',
        entityId: billBId,
        action: 'upsert',
        snapshot: billBFollowup.toJson(),
        clientVersion: 2,
        createdAt: DateTime.utc(2026, 11, 20, 10, 2),
        workspaceId: wsId,
        userId: 'user-1',
      ));

      var pushCalls = 0;
      final sentVersionsForB = <int>[];
      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          pushCalls++;
          if (pushCalls == 1) {
            // Only [billA, Op1(billB)] sent; Op2(billB) serialized out cleanly
            expect(
              changes.map((c) => c['entity_id']),
              equals([billAId, billBId]),
            );
            sentVersionsForB.add(changes[1]['client_version'] as int);
            // Server conflict on B -> rolled_back ONLY contains A (not B!)
            return {
              'accepted': [],
              'conflicts': [
                {
                  'entity_id': billBId,
                  'entity_type': 'recurring_bill',
                  'resolution': 'server_wins',
                  'server_version': 10,
                  'server_state': {
                    'id': billBId,
                    'workspace_id': wsId,
                    'title': 'Server B v2',
                    'category': 'rent',
                    'total_paisa': 500000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 5,
                    'next_due_date': '2026-12-05',
                    'version': 2,
                    'is_deleted': false,
                    'created_at': '2026-11-20T00:00:00.000Z',
                    'members': [
                      {'person_id': p1, 'share_paisa': 500000, 'is_paid': false},
                    ],
                  },
                },
              ],
              'rolled_back': [billAId],
            };
          }
          if (pushCalls == 2) {
            // Batch 2 sends A and Op2(B); Op2(B)'s speculative cv=2 is rebased to 1
            // so server conflict resolver compares against collaborator's v2 (500000 != 350000)!
            expect(changes.map((c) => c['entity_id']), equals([billAId, billBId]));
            sentVersionsForB.add(changes[1]['client_version'] as int);
            // Rebased cv=1 hits server_wins on B -> rolled_back: [billA]
            return {
              'accepted': [],
              'conflicts': [
                {
                  'entity_id': billBId,
                  'entity_type': 'recurring_bill',
                  'resolution': 'server_wins',
                  'server_version': 10,
                  'server_state': {
                    'id': billBId,
                    'workspace_id': wsId,
                    'title': 'Server B v2',
                    'category': 'rent',
                    'total_paisa': 500000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 5,
                    'next_due_date': '2026-12-05',
                    'version': 2,
                    'is_deleted': false,
                    'created_at': '2026-11-20T00:00:00.000Z',
                    'members': [
                      {'person_id': p1, 'share_paisa': 500000, 'is_paid': false},
                    ],
                  },
                },
              ],
              'rolled_back': [billAId],
            };
          }
          // Batch 3 delivers A cleanly
          expect(changes.map((c) => c['entity_id']), equals([billAId]));
          return {
            'accepted': [
              {
                'entity_id': billAId,
                'entity_type': 'recurring_bill',
                'new_version': 1,
                'server_version': 11,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        maxRecurringBillRetries: 3,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(box, entities);
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(box, accepted);
          }
        },
      );

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue, reason: 'sync error: ${res.error}');
      expect(pushCalls, equals(3));
      expect(sentVersionsForB, equals([1, 1]));
      expect(await queue.count(workspaceId: wsId), equals(0));
      expect(await queue.quarantinedCount(), equals(0));
      // Authoritative Server B v2 (500000) is applied only after Op2 settles
      final storedB = await localRepo.getById(billBId);
      expect(storedB?.totalAmount.paisa, equals(500000));
      expect(storedB?.title, equals('Server B v2'));

      // Also verify >50 queued same-entity ops on a locked rejected entity do NOT starve a later valid op
      final stuckId = uuid.v4();
      final trailingValidId = uuid.v4();
      for (int i = 0; i < 60; i++) {
        await queue.enqueue(PendingSyncOperation(
          id: 'stuck-seq-$i',
          entityType: 'recurring_bill',
          entityId: stuckId,
          action: 'upsert',
          snapshot: billB.copyWith(title: 'Stuck $i').toJson(),
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 11, 20, 12, 0, i),
          workspaceId: wsId,
          userId: 'user-1',
        ));
      }
      await queue.enqueue(PendingSyncOperation(
        id: 'trailing-valid-op',
        entityType: 'recurring_bill',
        entityId: trailingValidId,
        action: 'upsert',
        snapshot: RecurringBill(
          id: trailingValidId,
          workspaceId: wsId,
          title: 'Reachable Past 60 Locked Ops',
          category: RecurringCategory.water,
          totalAmount: Money.fromPaisa(80000),
          dueDay: 8,
          nextDueDate: DateTime.utc(2026, 12, 8),
          frequency: RecurringFrequency.monthly,
          createdAt: DateTime.utc(2026, 11, 20),
          members: [
            RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(80000)),
          ],
        ).toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20, 13, 0),
        workspaceId: wsId,
        userId: 'user-1',
      ));

      final pushedOver60 = <String>[];
      final expandTransport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          final accepted = <Map<String, dynamic>>[];
          final conflicts = <Map<String, dynamic>>[];
          for (final c in changes) {
            final id = c['entity_id'] as String;
            pushedOver60.add(id);
            if (id == stuckId) {
              conflicts.add({
                'entity_id': id,
                'entity_type': 'recurring_bill',
                'resolution': 'rejected',
                'server_state': {'error': 'Permanent error'},
              });
            } else {
              accepted.add({
                'entity_id': id,
                'entity_type': 'recurring_bill',
                'new_version': 1,
                'server_version': 12,
              });
            }
          }
          return {
            'accepted': accepted,
            'conflicts': conflicts,
            'rolled_back': [],
          };
        },
      );
      final expandEngine = SyncEngine(
        queue: queue,
        transport: expandTransport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (_, __) async {},
      );
      await expandEngine.synchronize(wsId);
      expect(pushedOver60, contains(trailingValidId));
    });

    test(
        'FIN-04A Finding 2a: Reconcile pull reuses guarded pull across transactions, persons, shared_expenses, tombstones, pending local ops, pagination, and stalls',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final p1 = uuid.v4();
      final billMergedId = uuid.v4();
      final billTombstoneId = uuid.v4();
      final billPendingUpsertId = uuid.v4();
      final billPendingDeleteId = uuid.v4();

      // Seed local state:
      // 1. billMerged (pending offline edit v1, server concurrently at v2)
      // 2. billTombstone (to be deleted by reconcile tombstone)
      // 3. billPendingUpsert (pending local edit blocked on server rejection, must not be overwritten)
      // 4. billPendingDelete (deleted locally, must not be resurrected by reconcile)
      await localRepo.save(RecurringBill(
        id: billMergedId,
        workspaceId: wsId,
        title: 'Local Merged Title',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(100000))],
      ));
      await localRepo.save(RecurringBill(
        id: billTombstoneId,
        workspaceId: wsId,
        title: 'Old To Delete',
        category: RecurringCategory.water,
        totalAmount: Money.fromPaisa(50000),
        dueDay: 1,
        nextDueDate: DateTime.utc(2026, 12, 1),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        members: const [],
      ));
      final blockedUpsertBill = RecurringBill(
        id: billPendingUpsertId,
        workspaceId: wsId,
        title: 'Protected Local Upsert',
        category: RecurringCategory.gas,
        totalAmount: Money.fromPaisa(75000),
        dueDay: 10,
        nextDueDate: DateTime.utc(2026, 12, 10),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        members: [RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(75000))],
      );
      await localRepo.save(blockedUpsertBill);

      await queue.enqueue(PendingSyncOperation(
        id: 'op-merge-bill',
        entityType: 'recurring_bill',
        entityId: billMergedId,
        action: 'upsert',
        snapshot: (await localRepo.getById(billMergedId))!.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 0),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'op-keep-upsert',
        entityType: 'recurring_bill',
        entityId: billPendingUpsertId,
        action: 'upsert',
        snapshot: blockedUpsertBill.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 1),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queue.enqueue(PendingSyncOperation(
        id: 'op-keep-del',
        entityType: 'recurring_bill',
        entityId: billPendingDeleteId,
        action: 'delete',
        snapshot: {'id': billPendingDeleteId, 'is_deleted': true},
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 2),
        workspaceId: wsId,
        userId: 'user-1',
      ));

      final appliedNonRecurring = <String, List<Map<String, dynamic>>>{};
      final pullCalls = <Map<String, dynamic>>[];

      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async {
          pullCalls.add({'since': sinceVersion, 'after': afterId});
          if (pullCalls.length == 1) {
            // Primary pull: billMerged is ahead (v2, sv=10)
            return {
              'entities': {
                'recurring_bills': [
                  {
                    'id': billMergedId,
                    'workspace_id': wsId,
                    'title': 'Server Old Title',
                    'notes': 'Server Merge Note',
                    'category': 'rent',
                    'total_paisa': 100000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 5,
                    'next_due_date': '2026-12-05',
                    'version': 2,
                    'server_version': 10,
                    'created_at': '2026-11-20T00:00:00.000Z',
                    'members': [
                      {'person_id': p1, 'share_paisa': 100000, 'is_paid': false},
                    ],
                  },
                ],
              },
              'max_version': 10,
              'has_more': false,
            };
          }
          if (pullCalls.length == 2) {
            // Reconcile pull Page 1 (contains transactions, persons, shared_expenses,
            // plus pending bills & tombstone; has_more=true with composite cursor)
            return {
              'entities': {
                'transactions': [
                  {'id': 'tx-rec-1', 'amount_paisa': 5000, 'server_version': 14},
                ],
                'persons': [
                  {'id': 'person-rec-1', 'name': 'Bilal', 'server_version': 14},
                ],
                'shared_expenses': [
                  {'id': 'se-rec-1', 'total_paisa': 9000, 'server_version': 14},
                ],
                'recurring_bills': [
                  {
                    'id': billTombstoneId,
                    'is_deleted': true,
                    'server_version': 11,
                  },
                  {
                    'id': billPendingUpsertId,
                    'workspace_id': wsId,
                    'title': 'Stale Server Must Not Overwrite',
                    'category': 'gas',
                    'total_paisa': 99999,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 10,
                    'next_due_date': '2026-12-10',
                    'version': 1,
                    'server_version': 12,
                    'members': [
                      {'person_id': p1, 'share_paisa': 99999, 'is_paid': false},
                    ],
                  },
                  {
                    'id': billPendingDeleteId,
                    'workspace_id': wsId,
                    'title': 'Must Not Resurrect Deleted',
                    'category': 'water',
                    'total_paisa': 20000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 2,
                    'next_due_date': '2026-12-02',
                    'version': 1,
                    'server_version': 13,
                    'members': const [],
                  },
                ],
              },
              'max_version': 14,
              'has_more': true,
              'next_cursor_id': 'se-rec-1',
            };
          }
          // Reconcile pull Page 2: final authoritative merged billMerged (v3, sv=25) + 2nd txn
          return {
            'entities': {
              'transactions': [
                {'id': 'tx-rec-2', 'amount_paisa': 7000, 'server_version': 24},
              ],
              'recurring_bills': [
                {
                  'id': billMergedId,
                  'workspace_id': wsId,
                  'title': 'Local Merged Title',
                  'notes': 'Server Merge Note',
                  'category': 'rent',
                  'total_paisa': 100000,
                  'currency_code': 'PKR',
                  'frequency': 'monthly',
                  'due_day': 5,
                  'next_due_date': '2026-12-05',
                  'version': 3,
                  'server_version': 25,
                  'created_at': '2026-11-20T00:00:00.000Z',
                  'members': [
                    {'person_id': p1, 'share_paisa': 100000, 'is_paid': false},
                  ],
                },
              ],
            },
            'max_version': 25,
            'has_more': false,
          };
        },
        onPush: ({required workspaceId, required changes}) async {
          final accepted = <Map<String, dynamic>>[];
          for (final c in changes) {
            final id = c['entity_id'] as String;
            if (id == billMergedId) {
              accepted.add({
                'entity_id': id,
                'entity_type': 'recurring_bill',
                'new_version': 3,
                'server_version': 25,
              });
            } else {
              accepted.add({
                'entity_id': id,
                'entity_type': 'recurring_bill',
                'new_version': 2,
                'server_version': 26,
              });
            }
          }
          return {'accepted': accepted, 'conflicts': [], 'rolled_back': []};
        },
      );

      // Push billMerged triggers reconcile while op-keep-upsert & op-keep-del
      // remain rejected (pending in queue) during reconcile!
      final guardedTransport = _ProgrammableSyncTransport(
        onPull: transport.onPull,
        onPush: ({required workspaceId, required changes}) async {
          final accepted = <Map<String, dynamic>>[];
          final conflicts = <Map<String, dynamic>>[];
          final id = changes.first['entity_id'] as String;
          if (id == billMergedId) {
            accepted.add({
              'entity_id': id,
              'entity_type': 'recurring_bill',
              'new_version': 3,
              'server_version': 25,
            });
          } else {
            conflicts.add({
              'entity_id': id,
              'entity_type': 'recurring_bill',
              'resolution': 'rejected',
              'server_state': {'error': 'Temporary hold'},
            });
          }
          final rolledBack = conflicts.isEmpty
              ? <String>[]
              : changes
                  .where((c) => c['entity_id'] != conflicts.first['entity_id'])
                  .map((c) => c['entity_id'].toString())
                  .toList();
          return {
            'accepted': accepted,
            'conflicts': conflicts,
            'rolled_back': rolledBack,
          };
        },
      );
      final guardedEngine = SyncEngine(
        queue: queue,
        transport: guardedTransport,
        maxRecurringBillRetries: 5,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(box, entities);
          } else {
            appliedNonRecurring.putIfAbsent(type, () => []).addAll(entities);
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(box, accepted);
          }
        },
      );

      final res = await guardedEngine.synchronize(wsId);
      expect(res.success, isFalse); // keep-ops stayed retained
      expect(pullCalls, equals([
        {'since': 0, 'after': null},
        {'since': 10, 'after': null},
        {'since': 14, 'after': 'se-rec-1'},
      ]));

      // Non-recurring entities across both reconcile pages MUST be applied (never skipped!)
      expect(
        appliedNonRecurring['transactions']?.map((e) => e['id']),
        equals(['tx-rec-1', 'tx-rec-2']),
      );
      expect(
        appliedNonRecurring['persons']?.map((e) => e['id']),
        equals(['person-rec-1']),
      );
      expect(
        appliedNonRecurring['shared_expenses']?.map((e) => e['id']),
        equals(['se-rec-1']),
      );

      // Tombstone applied, pending upsert preserved, pending delete not resurrected, merged v3 applied
      expect(await localRepo.getById(billTombstoneId), isNull);
      expect(
        (await localRepo.getById(billPendingUpsertId))?.title,
        equals('Protected Local Upsert'),
      );
      expect(await localRepo.getById(billPendingDeleteId), isNull);
      final mergedStored = await localRepo.getById(billMergedId);
      expect(mergedStored?.title, equals('Local Merged Title'));
      expect(mergedStored?.notes, equals('Server Merge Note'));
      expect(mergedStored?.version, equals(3));
      // Skipped billPendingUpsertId (sv=12) and billPendingDeleteId (sv=13) remain
      // retained in queue, so cursor safely clamps to sv - 1 = 11 rather than 25.
      expect(guardedEngine.status.lastSyncVersion, equals(11));

      // Verify non-advancing has_more=true cursor stalls safely without infinite loop
      var stuckCalls = 0;
      final stuckCursorTransport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async {
          stuckCalls++;
          return {
            'entities': {},
            'max_version': sinceVersion, // Does NOT advance
            'has_more': true,
            'next_cursor_id': afterId, // Does NOT advance
          };
        },
        onPush: ({required workspaceId, required changes}) async => {
          'accepted': [],
          'conflicts': [],
          'rolled_back': [],
        },
      );
      final stuckQueue = InMemorySyncQueue();
      final stuckEngine = SyncEngine(
        queue: stuckQueue,
        transport: stuckCursorTransport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (_, __) async {},
      );
      final stuckRes = await stuckEngine.synchronize(wsId);
      expect(stuckRes.success, isTrue);
      expect(stuckCalls, equals(1));
    });

    test(
        'FIN-04A Finding 2b: Reconcile pull aborts cleanly on logout and account/session switch without contaminating storage or cursor, and clamps on corrupt reconcile payload',
        () async {
      // Part A: Logout mid-reconcile pull prevents Session A from writing after clear
      final queueA = InMemorySyncQueue();
      final boxA = _TestBox<String>();
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      final draft = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Session A Draft',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(100000))],
      );
      await boxA.put(billId, '{"dummy":false}');
      await queueA.enqueue(PendingSyncOperation(
        id: 'op-sess-a',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'upsert',
        snapshot: draft.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20),
        workspaceId: wsId,
        userId: 'user-A',
      ));

      var isAuth = true;
      const activeUser = 'user-A';
      const activeSession = 'sess-A1';
      var pullStep = 0;
      final reconcileStarted = Completer<void>();
      final releaseReconcile = Completer<void>();
      var writesDuringOrAfterLogout = 0;

      late SyncEngine engineA;
      engineA = SyncEngine(
        queue: queueA,
        transport: _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async {
            pullStep++;
            if (pullStep == 1) {
              return {
                'entities': {
                  'recurring_bills': [
                    {
                      'id': billId,
                      'workspace_id': wsId,
                      'title': 'Old',
                      'category': 'rent',
                      'total_paisa': 100000,
                      'currency_code': 'PKR',
                      'frequency': 'monthly',
                      'due_day': 5,
                      'next_due_date': '2026-12-05',
                      'version': 2,
                      'server_version': 10,
                      'members': [],
                    },
                  ],
                },
                'max_version': 10,
                'has_more': false,
              };
            }
            // In-flight reconcile pull
            reconcileStarted.complete();
            await releaseReconcile.future;
            return {
              'entities': {
                'transactions': [
                  {'id': 'tx-secret-a', 'amount_paisa': 9999, 'server_version': 20},
                ],
                'recurring_bills': [
                  {
                    'id': billId,
                    'workspace_id': wsId,
                    'title': 'Secret Session A Bill',
                    'category': 'rent',
                    'total_paisa': 100000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 5,
                    'next_due_date': '2026-12-05',
                    'version': 3,
                    'server_version': 21,
                    'members': [],
                  },
                ],
              },
              'max_version': 21,
              'has_more': false,
            };
          },
          onPush: ({required workspaceId, required changes}) async => {
            'accepted': [
              {
                'entity_id': billId,
                'entity_type': 'recurring_bill',
                'new_version': 3,
                'server_version': 21,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          },
        ),
        isAuthenticated: () => isAuth,
        getActiveUserId: () => activeUser,
        getActiveSessionId: () => activeSession,
        onApplyPulledEntities: (type, entities) async {
          writesDuringOrAfterLogout++;
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(boxA, entities);
          }
        },
        onEntitiesAccepted: (_, __) async {},
      );

      final syncFutureA = engineA.synchronize(wsId);
      await reconcileStarted.future;

      // Simulate logout clearing storage & revoking session while reconcile pull is in flight
      isAuth = false;
      engineA.blockSync();
      engineA.cancelInFlightSync();
      await boxA.delete(billId);
      releaseReconcile.complete();

      final logoutRes = await syncFutureA;
      expect(logoutRes.success, isFalse);
      expect(writesDuringOrAfterLogout, equals(0));
      expect(boxA.keys, isEmpty, reason: 'Session A cannot repopulate Hive after logout');
      expect(engineA.knownEntityVersion('recurring_bill', billId), isNull);
      expect(engineA.status.lastSyncVersion, equals(0));

      // Part B: Account switch (Session A -> Session B) cannot contaminate Session B's storage
      final queueSwitch = InMemorySyncQueue();
      final sharedBox = _TestBox<String>();
      await queueSwitch.enqueue(PendingSyncOperation(
        id: 'op-switch-a',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'upsert',
        snapshot: draft.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20),
        workspaceId: wsId,
        userId: 'user-A',
      ));

      var currentUser = 'user-A';
      var currentSession = 'sess-A1';
      var switchPullCount = 0;
      final switchReconcileStarted = Completer<void>();
      final releaseSwitchReconcile = Completer<void>();
      var postSwitchWrites = 0;

      final engineSwitch = SyncEngine(
        queue: queueSwitch,
        transport: _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async {
            switchPullCount++;
            if (switchPullCount == 1) {
              return {
                'entities': {
                  'recurring_bills': [
                    {
                      'id': billId,
                      'workspace_id': wsId,
                      'title': 'Old',
                      'category': 'rent',
                      'total_paisa': 100000,
                      'currency_code': 'PKR',
                      'frequency': 'monthly',
                      'due_day': 5,
                      'next_due_date': '2026-12-05',
                      'version': 2,
                      'server_version': 10,
                      'members': [],
                    },
                  ],
                },
                'max_version': 10,
                'has_more': false,
              };
            }
            switchReconcileStarted.complete();
            await releaseSwitchReconcile.future;
            return {
              'entities': {
                'transactions': [
                  {'id': 'tx-user-a-leak', 'amount_paisa': 1234, 'server_version': 15},
                ],
                'recurring_bills': [
                  {
                    'id': billId,
                    'workspace_id': wsId,
                    'title': 'User A Leak Bill',
                    'category': 'rent',
                    'total_paisa': 100000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 5,
                    'next_due_date': '2026-12-05',
                    'version': 3,
                    'server_version': 16,
                    'members': [],
                  },
                ],
              },
              'max_version': 16,
              'has_more': false,
            };
          },
          onPush: ({required workspaceId, required changes}) async => {
            'accepted': [
              {
                'entity_id': billId,
                'entity_type': 'recurring_bill',
                'new_version': 3,
                'server_version': 16,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          },
        ),
        isAuthenticated: () => true,
        getActiveUserId: () => currentUser,
        getActiveSessionId: () => currentSession,
        onApplyPulledEntities: (type, entities) async {
          postSwitchWrites++;
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(sharedBox, entities);
          }
        },
        onEntitiesAccepted: (_, __) async {},
      );

      final switchFuture = engineSwitch.synchronize(wsId);
      await switchReconcileStarted.future;

      // Immediately switch to User B before Session A's reconcile response arrives
      currentUser = 'user-B';
      currentSession = 'sess-B2';
      releaseSwitchReconcile.complete();

      final switchRes = await switchFuture;
      expect(switchRes.success, isFalse);
      expect(postSwitchWrites, equals(0));
      expect(sharedBox.keys, isEmpty, reason: 'User A reconcile data cannot write into User B box');

      // Part C: Corrupt recurring bill inside reconcile pull clamps cursor and halts pagination
      final corruptRecQueue = InMemorySyncQueue();
      final corruptRecBox = _TestBox<String>();
      await corruptRecQueue.enqueue(PendingSyncOperation(
        id: 'op-corrupt-rec',
        entityType: 'recurring_bill',
        entityId: billId,
        action: 'upsert',
        snapshot: draft.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      var cRecPull = 0;
      final corruptRecEngine = SyncEngine(
        queue: corruptRecQueue,
        transport: _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async {
            cRecPull++;
            if (cRecPull == 1) {
              return {
                'entities': {
                  'recurring_bills': [
                    {
                      'id': billId,
                      'workspace_id': wsId,
                      'title': 'V2',
                      'category': 'rent',
                      'total_paisa': 100000,
                      'currency_code': 'PKR',
                      'frequency': 'monthly',
                      'due_day': 5,
                      'next_due_date': '2026-12-05',
                      'version': 2,
                      'server_version': 10,
                      'members': [],
                    },
                  ],
                },
                'max_version': 10,
                'has_more': false,
              };
            }
            return {
              'entities': {
                'recurring_bills': [
                  {
                    'id': uuid.v4(),
                    'workspace_id': wsId,
                    'title': 12345, // Corrupt non-string title
                    'total_paisa': 'bad',
                    'server_version': 15,
                  },
                ],
              },
              'max_version': 30,
              'has_more': true,
            };
          },
          onPush: ({required workspaceId, required changes}) async => {
            'accepted': [
              {
                'entity_id': billId,
                'entity_type': 'recurring_bill',
                'new_version': 3,
                'server_version': 14,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          },
        ),
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(corruptRecBox, entities);
          }
        },
        onEntitiesAccepted: (_, __) async {},
      );

      final corruptRecRes = await corruptRecEngine.synchronize(wsId);
      expect(corruptRecRes.success, isFalse);
      expect(cRecPull, equals(2), reason: 'Corrupt reconcile pull must stop pagination');
      expect(corruptRecEngine.status.state, equals(SyncState.error));
      expect(corruptRecEngine.status.lastSyncVersion, equals(14));
    });

    test(
        'FIN-04A Finding 3: pending skipped bill recovers authoritative server version once quarantined or deleted locally, without full reset',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final offlineRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
      );
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      final localDraft = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Rejected Stale Local',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(100000))],
      );
      await offlineRepo.save(localDraft);

      final pullSinceHistory = <int>[];
      final transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async {
          pullSinceHistory.add(sinceVersion);
          final bills = <Map<String, dynamic>>[];
          final txns = <Map<String, dynamic>>[];
          if (sinceVersion < 50) {
            bills.add({
              'id': billId,
              'workspace_id': wsId,
              'title': 'Authoritative Server Rent v2',
              'category': 'rent',
              'total_paisa': 550000,
              'currency_code': 'PKR',
              'frequency': 'monthly',
              'due_day': 5,
              'next_due_date': '2026-12-05',
              'version': 2,
              'server_version': 50,
              'created_at': '2026-11-20T00:00:00.000Z',
              'members': [
                {'person_id': p1, 'share_paisa': 550000, 'is_paid': true},
              ],
            });
          }
          if (sinceVersion < 80) {
            txns.add({'id': 'tx-80', 'amount_paisa': 2000, 'server_version': 80});
          }
          return {
            'entities': {
              if (bills.isNotEmpty) 'recurring_bills': bills,
              if (txns.isNotEmpty) 'transactions': txns,
            },
            'max_version': 80,
            'has_more': false,
          };
        },
        onPush: ({required workspaceId, required changes}) async => {
          'accepted': [],
          'conflicts': [
            {
              'entity_id': changes.first['entity_id'],
              'entity_type': 'recurring_bill',
              'resolution': 'rejected',
              'server_state': {'error': 'Invalid business rule'},
            },
          ],
          'rolled_back': [],
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        maxRecurringBillRetries: 3,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(box, entities);
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(box, accepted);
          }
        },
      );

      // Simulate cursor already at 40 before this skipped bill at sv=50 arrives
      // by performing an initial pull-to-40 first? No, test directly from 0 -> clamped 49!
      // Cycles 1 & 2: bill rejected & retained -> cursor clamped to 49 (never jumps to 80!)
      expect((await engine.synchronize(wsId)).success, isFalse); // retryCount -> 1
      expect(engine.status.lastSyncVersion, equals(49));
      expect((await localRepo.getById(billId))?.title, equals('Rejected Stale Local'));

      expect((await engine.synchronize(wsId)).success, isFalse); // retryCount -> 2
      expect(engine.status.lastSyncVersion, equals(49));
      expect(await queue.quarantinedCount(), equals(0));

      // Cycle 3: op hits retryCount 3 -> quarantined -> immediate recovery pull from 49 retrieves bill v2 (sv=50)!
      final c3 = await engine.synchronize(wsId);
      expect(c3.success, isFalse); // Quarantined error still reported on Cycle 3
      expect(await queue.quarantinedCount(), equals(1));
      expect(await queue.count(workspaceId: wsId), equals(0));

      final recovered = await localRepo.getById(billId);
      expect(recovered, isNotNull);
      expect(recovered!.title, equals('Authoritative Server Rent v2'));
      expect(recovered.totalAmount.paisa, equals(550000));
      expect(recovered.version, equals(2));
      expect(recovered.syncedVersion, equals(2));
      // Now that skipped bill is reconciled cleanly, cursor advances all the way to 80!
      expect(engine.status.lastSyncVersion, equals(80));
      // Recovery pull targeted 49 (sv - 1), NOT a full reset to 0!
      expect(pullSinceHistory.last, equals(49));

      // Verify local delete path when a previously skipped/rejected bill is deleted offline
      await offlineRepo.save(recovered.copyWith(title: 'Another Local Edit'));
      final q2Transport = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async {
          if (sinceVersion <= 85) {
            return {
              'entities': {
                'recurring_bills': [
                  {
                    'id': billId,
                    'workspace_id': wsId,
                    'title': 'Server v3 Before Delete',
                    'category': 'rent',
                    'total_paisa': 550000,
                    'currency_code': 'PKR',
                    'frequency': 'monthly',
                    'due_day': 5,
                    'next_due_date': '2026-12-05',
                    'version': 3,
                    'server_version': 90,
                    'members': const [],
                  },
                ],
              },
              'max_version': 95,
              'has_more': false,
            };
          }
          return {'entities': {}, 'max_version': 95, 'has_more': false};
        },
        onPush: ({required workspaceId, required changes}) async {
          final c = changes.first;
          if (c['action'] == 'delete') {
            return {
              'accepted': [
                {
                  'entity_id': c['entity_id'],
                  'entity_type': 'recurring_bill',
                  'new_version': 4,
                  'server_version': 96,
                },
              ],
              'conflicts': [],
              'rolled_back': [],
            };
          }
          return {
            'accepted': [],
            'conflicts': [
              {
                'entity_id': c['entity_id'],
                'entity_type': 'recurring_bill',
                'resolution': 'rejected',
                'server_state': {'error': 'Reject edit'},
              },
            ],
            'rolled_back': [],
          };
        },
      );
      final deleteEngine = SyncEngine(
        queue: queue,
        transport: q2Transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(box, entities);
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(box, accepted);
          }
        },
      );

      expect((await deleteEngine.synchronize(wsId)).success, isFalse);
      expect(deleteEngine.status.lastSyncVersion, equals(89)); // Clamped before sv=90
      await offlineRepo.delete(billId);
      final delRes = await deleteEngine.synchronize(wsId);
      expect(delRes.success, isTrue);
      expect(await localRepo.getById(billId), isNull);
      expect(deleteEngine.status.lastSyncVersion, equals(95));
    });

    test(
        'FIN-04A Finding 6: concurrent save during acknowledgement handling receives exact client_version, keeps FIFO, and is not dequeued by prior ACK',
        () async {
      final queue = InMemorySyncQueue();
      final box = _TestBox<String>();
      final localRepo = HiveRecurringBillRepository(box);
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      final pushedChanges = <Map<String, dynamic>>[];
      late SyncEngine engine;
      late HybridRecurringBillRepository hybridRepo;

      final v1Bill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Edit 1',
        category: RecurringCategory.internet,
        totalAmount: Money.fromPaisa(300000),
        dueDay: 15,
        nextDueDate: DateTime.utc(2026, 12, 15),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(300000)),
        ],
      );
      await localRepo.save(v1Bill);

      final offlineWriteOnly = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        getUserId: () => 'user-1',
      );
      await offlineWriteOnly.save(v1Bill);

      var pushNumber = 0;
      var savedDuringAck = false;

      engine = SyncEngine(
        queue: queue,
        transport: _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async =>
              {'entities': {}, 'max_version': 5, 'has_more': false},
          onPush: ({required workspaceId, required changes}) async {
            pushNumber++;
            pushedChanges.add(changes.first);
            return {
              'accepted': [
                {
                  'entity_id': billId,
                  'entity_type': 'recurring_bill',
                  'new_version': pushNumber == 1 ? 2 : 3,
                  'server_version': 50 + pushNumber,
                },
              ],
              'conflicts': [],
              'rolled_back': [],
            };
          },
        ),
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (_, __) async {},
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            // Step 1: persist accepted server version (v2) to Hive FIRST
            await HiveRecurringBillRepository.applyAcceptedVersions(box, accepted);
            // Step 2: simulate user tapping Save concurrently BETWEEN version update
            // and queue.dequeue(Op1) while Op1 is still physically in syncQueue!
            if (!savedDuringAck) {
              savedDuringAck = true;
              await hybridRepo.save(v1Bill.copyWith(title: 'Concurrent Edit 2'));
            }
          }
        },
      );

      hybridRepo = HybridRecurringBillRepository(
        localRepo: localRepo,
        syncQueue: queue,
        syncEngine: engine,
        getUserId: () => 'user-1',
      );

      final res = await engine.synchronize(wsId);
      expect(res.success, isTrue, reason: 'sync error: ${res.error}');
      expect(await queue.count(workspaceId: wsId), equals(0));

      // Push 1 delivered Edit 1 (cv=1 -> v2); Concurrent Edit 2 enqueued during ACK
      // MUST NOT have been deleted by Op1's dequeue, MUST receive client_version=2
      // (not 3!), and was delivered in Push 2 -> v3!
      expect(pushedChanges.length, equals(2));
      expect(pushedChanges[0]['client_version'], equals(1));
      expect(
        (pushedChanges[0]['data'] as Map<String, dynamic>)['title'],
        equals('Edit 1'),
      );
      expect(pushedChanges[1]['client_version'], equals(2));
      expect(
        (pushedChanges[1]['data'] as Map<String, dynamic>)['title'],
        equals('Concurrent Edit 2'),
      );

      final finalBill = await localRepo.getById(billId);
      expect(finalBill?.title, equals('Concurrent Edit 2'));
      expect(finalBill?.version, equals(3));
      expect(finalBill?.syncedVersion, equals(3));
    });

    test(
        'FIN-04A Post-Review Finding 1: repair save/delete supersedes failed head plus trailing deferred upserts while protecting pending-dequeue ops',
        () async {
      // Part A: Failed head (retryCount > 0) + trailing deferred upserts (retryCount == 0)
      final queueA = InMemorySyncQueue();
      final boxA = _TestBox<String>();
      final localRepoA = HiveRecurringBillRepository(boxA);
      final wsId = uuid.v4();
      final p1 = uuid.v4();
      final billIdA = uuid.v4();

      final baseBillA = RecurringBill(
        id: billIdA,
        workspaceId: wsId,
        title: 'Base Rent',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(100000)),
        ],
      );
      await localRepoA.save(baseBillA);

      final offlineRepoA = HybridRecurringBillRepository(
        localRepo: localRepoA,
        syncQueue: queueA,
        getUserId: () => 'user-1',
      );
      await offlineRepoA.save(
        baseBillA.copyWith(
          title: 'Failed Head',
          totalAmount: Money.fromPaisa(150000),
        ),
      );
      await offlineRepoA.save(
        baseBillA.copyWith(
          title: 'Stale Trailing 1',
          totalAmount: Money.fromPaisa(160000),
        ),
      );
      await offlineRepoA.save(
        baseBillA.copyWith(
          title: 'Stale Trailing 2',
          notes: 'stale intermediate note',
        ),
      );

      final pushedBatchesA = <List<Map<String, dynamic>>>[];
      final transportA = _ProgrammableSyncTransport(
        onPull: ({
          required workspaceId,
          required sinceVersion,
          afterId,
          int limit = 200,
        }) async =>
            {'entities': {}, 'max_version': 5, 'has_more': false},
        onPush: ({required workspaceId, required changes}) async {
          pushedBatchesA.add(changes);
          final c = changes.first;
          final data = c['data'] as Map<String, dynamic>;
          if (data['title'] == 'Failed Head') {
            return {
              'accepted': [],
              'conflicts': [
                {
                  'entity_id': c['entity_id'],
                  'entity_type': 'recurring_bill',
                  'resolution': 'rejected',
                  'server_state': {'error': 'Business validation failure'},
                },
              ],
              'rolled_back': [],
            };
          }
          expect(c['client_version'], equals(1));
          return {
            'accepted': [
              {
                'entity_id': c['entity_id'],
                'entity_type': 'recurring_bill',
                'new_version': 2,
                'server_version': 12,
              },
            ],
            'conflicts': [],
            'rolled_back': [],
          };
        },
      );
      final engineA = SyncEngine(
        queue: queueA,
        transport: transportA,
        maxRecurringBillRetries: 3,
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (type, entities) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyPulledEntities(boxA, entities);
          }
        },
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(boxA, accepted);
          }
        },
      );

      final failRes = await engineA.synchronize(wsId);
      expect(failRes.success, isFalse);
      final queuedAfterFail = await queueA.peekBatch(workspaceId: wsId);
      expect(queuedAfterFail.length, equals(3));
      expect(queuedAfterFail[0].retryCount, equals(1));
      expect(queuedAfterFail[1].retryCount, equals(0));
      expect(queuedAfterFail[2].retryCount, equals(0));

      // Repair save must supersede Failed Head + both Stale Trailing upserts
      final repairedBillA = baseBillA.copyWith(
        title: 'Repaired Clean',
        totalAmount: Money.fromPaisa(120000),
      );
      await offlineRepoA.save(repairedBillA);

      final queuedAfterRepair = await queueA.peekBatch(workspaceId: wsId);
      expect(queuedAfterRepair.length, equals(1));
      expect(queuedAfterRepair.single.action, equals('upsert'));
      expect(queuedAfterRepair.single.clientVersion, equals(1));
      expect(queuedAfterRepair.single.snapshot['title'], equals('Repaired Clean'));

      final repairSyncRes = await engineA.synchronize(wsId);
      expect(repairSyncRes.success, isTrue, reason: 'sync error: ${repairSyncRes.error}');
      expect(pushedBatchesA.length, equals(2));
      expect(
        (pushedBatchesA[1].single['data'] as Map<String, dynamic>)['title'],
        equals('Repaired Clean'),
      );
      expect(pushedBatchesA[1].single['client_version'], equals(1));
      expect(await queueA.count(workspaceId: wsId), equals(0));
      final storedA = await localRepoA.getById(billIdA);
      expect(storedA?.title, equals('Repaired Clean'));
      expect(storedA?.syncedVersion, equals(2));

      // Part B: Pending-dequeue operation remains protected while superseding failed head + trailing upserts
      final queueB = InMemorySyncQueue();
      final boxB = _TestBox<String>();
      final localRepoB = HiveRecurringBillRepository(boxB);
      final billIdB = uuid.v4();
      final baseBillB = RecurringBill(
        id: billIdB,
        workspaceId: wsId,
        title: 'Ack v2',
        category: RecurringCategory.internet,
        totalAmount: Money.fromPaisa(200000),
        dueDay: 10,
        nextDueDate: DateTime.utc(2026, 12, 10),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 1,
        syncedVersion: 1,
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(200000)),
        ],
      );
      await localRepoB.save(baseBillB);

      await queueB.enqueue(PendingSyncOperation(
        id: 'op-pending-ack',
        entityType: 'recurring_bill',
        entityId: billIdB,
        action: 'upsert',
        snapshot: baseBillB.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 0),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queueB.enqueue(PendingSyncOperation(
        id: 'op-stale-failed-head',
        entityType: 'recurring_bill',
        entityId: billIdB,
        action: 'upsert',
        snapshot: baseBillB.copyWith(title: 'Failed Head B').toJson(),
        clientVersion: 2,
        retryCount: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 1),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queueB.enqueue(PendingSyncOperation(
        id: 'op-stale-trailing-b',
        entityType: 'recurring_bill',
        entityId: billIdB,
        action: 'upsert',
        snapshot: baseBillB.copyWith(title: 'Trailing B').toJson(),
        clientVersion: 3,
        retryCount: 0,
        createdAt: DateTime.utc(2026, 11, 20, 10, 2),
        workspaceId: wsId,
        userId: 'user-1',
      ));

      final pushedB = <Map<String, dynamic>>[];
      var sawPendingDequeueInSave = false;
      List<String> queueIdsRightAfterConcurrentSave = const [];
      late HybridRecurringBillRepository hybridRepoB;
      late SyncEngine engineB;

      engineB = SyncEngine(
        queue: queueB,
        transport: _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async =>
              {'entities': {}, 'max_version': 5, 'has_more': false},
          onPush: ({required workspaceId, required changes}) async {
            final c = changes.first;
            pushedB.add(c);
            return {
              'accepted': [
                {
                  'entity_id': billIdB,
                  'entity_type': 'recurring_bill',
                  'new_version': pushedB.length == 1 ? 2 : 3,
                  'server_version': 30 + pushedB.length,
                },
              ],
              'conflicts': [],
              'rolled_back': [],
            };
          },
        ),
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (_, __) async {},
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            await HiveRecurringBillRepository.applyAcceptedVersions(boxB, accepted);
            if (!sawPendingDequeueInSave) {
              sawPendingDequeueInSave =
                  engineB.isOperationPendingDequeue('op-pending-ack');
              await hybridRepoB.save(
                baseBillB.copyWith(title: 'Concurrent Repair B'),
              );
              queueIdsRightAfterConcurrentSave = (await queueB.peekBatch(
                workspaceId: wsId,
              ))
                  .map((op) => op.id)
                  .toList();
            }
          }
        },
      );
      hybridRepoB = HybridRecurringBillRepository(
        localRepo: localRepoB,
        syncQueue: queueB,
        syncEngine: engineB,
        getUserId: () => 'user-1',
      );

      final resB = await engineB.synchronize(wsId);
      expect(resB.success, isTrue, reason: 'sync error: ${resB.error}');
      expect(sawPendingDequeueInSave, isTrue);
      // Pending-dequeue op-pending-ack stayed intact for engine dequeue while failed/trailing
      // ops were superseded and the new repair remained queued.
      expect(queueIdsRightAfterConcurrentSave.length, equals(2));
      expect(queueIdsRightAfterConcurrentSave.first, equals('op-pending-ack'));
      expect(pushedB.length, equals(2));
      expect(pushedB[0]['client_version'], equals(1));
      expect(
        (pushedB[0]['data'] as Map<String, dynamic>)['title'],
        equals('Ack v2'),
      );
      expect(pushedB[1]['client_version'], equals(2));
      expect(
        (pushedB[1]['data'] as Map<String, dynamic>)['title'],
        equals('Concurrent Repair B'),
      );
      expect(await queueB.count(workspaceId: wsId), equals(0));

      // Part C: Delete repair supersedes failed head + trailing deferred upserts cleanly
      final queueC = InMemorySyncQueue();
      final boxC = _TestBox<String>();
      final localRepoC = HiveRecurringBillRepository(boxC);
      final billIdC = uuid.v4();
      final baseBillC = RecurringBill(
        id: billIdC,
        workspaceId: wsId,
        title: 'Delete Target',
        category: RecurringCategory.water,
        totalAmount: Money.fromPaisa(80000),
        dueDay: 8,
        nextDueDate: DateTime.utc(2026, 12, 8),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        version: 2,
        syncedVersion: 2,
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(80000)),
        ],
      );
      await localRepoC.save(baseBillC);

      await queueC.enqueue(PendingSyncOperation(
        id: 'op-c-fail',
        entityType: 'recurring_bill',
        entityId: billIdC,
        action: 'upsert',
        snapshot: baseBillC.copyWith(title: 'Failed Head C').toJson(),
        clientVersion: 2,
        retryCount: 1,
        createdAt: DateTime.utc(2026, 11, 20, 10, 0),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queueC.enqueue(PendingSyncOperation(
        id: 'op-c-trail-1',
        entityType: 'recurring_bill',
        entityId: billIdC,
        action: 'upsert',
        snapshot: baseBillC.copyWith(title: 'Trail C1').toJson(),
        clientVersion: 3,
        retryCount: 0,
        createdAt: DateTime.utc(2026, 11, 20, 10, 1),
        workspaceId: wsId,
        userId: 'user-1',
      ));
      await queueC.enqueue(PendingSyncOperation(
        id: 'op-c-trail-2',
        entityType: 'recurring_bill',
        entityId: billIdC,
        action: 'upsert',
        snapshot: baseBillC.copyWith(title: 'Trail C2').toJson(),
        clientVersion: 4,
        retryCount: 0,
        createdAt: DateTime.utc(2026, 11, 20, 10, 2),
        workspaceId: wsId,
        userId: 'user-1',
      ));

      final pushedC = <Map<String, dynamic>>[];
      final offlineRepoC = HybridRecurringBillRepository(
        localRepo: localRepoC,
        syncQueue: queueC,
        getUserId: () => 'user-1',
      );
      await offlineRepoC.delete(billIdC);

      expect(await localRepoC.getById(billIdC), isNull);
      final remainingAfterDelete = await queueC.peekBatch(workspaceId: wsId);
      expect(remainingAfterDelete.length, equals(1));
      expect(remainingAfterDelete.single.action, equals('delete'));
      expect(remainingAfterDelete.single.clientVersion, equals(2));

      final engineC = SyncEngine(
        queue: queueC,
        transport: _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async =>
              {'entities': {}, 'max_version': 5, 'has_more': false},
          onPush: ({required workspaceId, required changes}) async {
            pushedC.addAll(changes);
            return {
              'accepted': [
                {
                  'entity_id': billIdC,
                  'entity_type': 'recurring_bill',
                  'new_version': 3,
                  'server_version': 40,
                },
              ],
              'conflicts': [],
              'rolled_back': [],
            };
          },
        ),
        isAuthenticated: () => true,
        getActiveUserId: () => 'user-1',
        onApplyPulledEntities: (_, __) async {},
      );
      final resC = await engineC.synchronize(wsId);
      expect(resC.success, isTrue, reason: 'sync error: ${resC.error}');
      expect(pushedC.length, equals(1));
      expect(pushedC.single['action'], equals('delete'));
      expect(pushedC.single['client_version'], equals(2));
      expect(await queueC.count(workspaceId: wsId), equals(0));
    });

    test(
        'FIN-04A Post-Review Finding 2: cancelled prior-session finally block does not clear newer session sync or dequeue guards',
        () async {
      final queue = InMemorySyncQueue();
      final wsA = uuid.v4();
      final wsB = uuid.v4();
      final billBId = uuid.v4();
      final p1 = uuid.v4();

      final pullAEntered = Completer<void>();
      final releasePullA = Completer<void>();
      final enteredAckB = Completer<void>();
      final releaseAckB = Completer<void>();

      var activeUser = 'user-A';
      var activeSession = 'sess-A';
      var pullCount = 0;

      late SyncEngine engine;
      engine = SyncEngine(
        queue: queue,
        transport: _ProgrammableSyncTransport(
          onPull: ({
            required workspaceId,
            required sinceVersion,
            afterId,
            int limit = 200,
          }) async {
            pullCount++;
            if (pullCount == 1) {
              pullAEntered.complete();
              await releasePullA.future;
              return {'entities': {}, 'max_version': 5, 'has_more': false};
            }
            return {'entities': {}, 'max_version': 10, 'has_more': false};
          },
          onPush: ({required workspaceId, required changes}) async {
            expect(workspaceId, equals(wsB));
            expect(changes.length, equals(1));
            return {
              'accepted': [
                {
                  'entity_id': billBId,
                  'entity_type': 'recurring_bill',
                  'new_version': 1,
                  'server_version': 20,
                },
              ],
              'conflicts': [],
              'rolled_back': [],
            };
          },
        ),
        isAuthenticated: () => true,
        getActiveUserId: () => activeUser,
        getActiveSessionId: () => activeSession,
        onApplyPulledEntities: (_, __) async {},
        onEntitiesAccepted: (type, accepted) async {
          if (type.contains('recurring_bill')) {
            enteredAckB.complete();
            await releaseAckB.future;
          }
        },
      );

      // 1-2. Start User A sync and suspend on transport.pull
      final syncFutureA = engine.synchronize(wsA);
      await pullAEntered.future;
      expect(engine.isSyncing, isTrue);

      // 3. Cancel User A sync (advancing generation) and switch session to User B
      engine.blockSync();
      engine.cancelInFlightSync();
      activeUser = 'user-B';
      activeSession = 'sess-B';
      engine.unblockSync();

      // 4. Enqueue User B op and start User B sync into [onEntitiesAccepted, dequeue]
      final billB = RecurringBill(
        id: billBId,
        workspaceId: wsB,
        title: 'User B Bill',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(100000),
        dueDay: 5,
        nextDueDate: DateTime.utc(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(100000)),
        ],
      );
      await queue.enqueue(PendingSyncOperation(
        id: 'op-user-b',
        entityType: 'recurring_bill',
        entityId: billBId,
        action: 'upsert',
        snapshot: billB.toJson(),
        clientVersion: 1,
        createdAt: DateTime.utc(2026, 11, 20),
        workspaceId: wsB,
        userId: 'user-B',
      ));

      final syncFutureB = engine.synchronize(wsB);
      await enteredAckB.future;
      expect(engine.isSyncing, isTrue);
      expect(engine.isOperationPendingDequeue('op-user-b'), isTrue);

      // 5. Resolve User A's suspended transport call so User A's finally executes
      releasePullA.complete();
      final resA = await syncFutureA;
      expect(resA.success, isFalse);

      // 6. Verify User A's finally did NOT clear User B's active sync or dequeue guards
      expect(engine.isSyncing, isTrue);
      expect(engine.isOperationPendingDequeue('op-user-b'), isTrue);
      final overlapRes = await engine.synchronize(wsB);
      expect(overlapRes.success, isFalse);
      expect(overlapRes.error, equals('Sync already in progress'));

      // Allow User B's ACK handling & dequeue to finish and verify normal cleanup
      releaseAckB.complete();
      final resB = await syncFutureB;
      expect(resB.success, isTrue, reason: 'sync error: ${resB.error}');
      expect(engine.isSyncing, isFalse);
      expect(engine.isOperationPendingDequeue('op-user-b'), isFalse);
      expect(await queue.count(workspaceId: wsB), equals(0));
    });
  });
}

class _TestBox<T> implements Box<T> {
  final Map<dynamic, T> _storage = {};

  @override
  Iterable<dynamic> get keys => _storage.keys;

  @override
  Iterable<T> get values => _storage.values;

  @override
  T? get(dynamic key, {T? defaultValue}) => _storage[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, T value) async {
    _storage[key] = value;
  }

  @override
  Future<void> delete(dynamic key) async {
    _storage.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
