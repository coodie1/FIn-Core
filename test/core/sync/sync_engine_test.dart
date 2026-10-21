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
    test('executes pull then pushes offline queue and clears accepted ops', () async {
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
      expect(appliedEntities['transactions']!.first['id'], equals('txn-cloud-1'));

      // Verify queue was drained
      expect(await queue.count(workspaceId: 'ws-main'), equals(0));
      expect(engine.status.pendingOperationsCount, equals(0));
      expect(engine.status.lastSyncVersion, equals(105));
      expect(engine.status.state, equals(SyncState.idle));
    });

    test('handles conflicts returned from server by dequeueing from retry loop', () async {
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
  });
}
