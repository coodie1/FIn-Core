import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';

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
}
