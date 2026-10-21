import 'dart:async';
import 'sync_models.dart';
import 'sync_queue.dart';

abstract class ISyncTransport {
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    int limit = 200,
  });

  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  });
}

typedef EntityMerger = Future<void> Function(
  String entityType,
  List<Map<String, dynamic>> entities,
);

class SyncResult {
  final bool success;
  final int itemsPulled;
  final int itemsPushed;
  final int conflictsCount;
  final String? error;

  SyncResult({
    required this.success,
    this.itemsPulled = 0,
    this.itemsPushed = 0,
    this.conflictsCount = 0,
    this.error,
  });
}

class SyncEngine {
  final ISyncQueue queue;
  final ISyncTransport transport;
  final EntityMerger onApplyPulledEntities;

  final StreamController<SyncStatus> _statusController =
      StreamController<SyncStatus>.broadcast();
  SyncStatus _status = const SyncStatus();
  bool _isSyncing = false;

  SyncEngine({
    required this.queue,
    required this.transport,
    required this.onApplyPulledEntities,
  });

  SyncStatus get status => _status;
  Stream<SyncStatus> get statusStream => _statusController.stream;

  void _updateStatus(SyncStatus newStatus) {
    _status = newStatus;
    _statusController.add(_status);
  }

  /// Enqueue local mutation when offline or working locally
  Future<void> enqueueOperation(PendingSyncOperation op) async {
    await queue.enqueue(op);
    final count = await queue.count(workspaceId: op.workspaceId);
    _updateStatus(_status.copyWith(pendingOperationsCount: count));
  }

  /// Run complete synchronization cycle for a workspace
  Future<SyncResult> synchronize(String workspaceId) async {
    if (_isSyncing) {
      return SyncResult(success: false, error: 'Sync already in progress');
    }

    _isSyncing = true;
    int itemsPulled = 0;
    int itemsPushed = 0;
    int conflictsCount = 0;

    try {
      // -----------------------------------------------------------
      // 1. PULL PHASE
      // -----------------------------------------------------------
      _updateStatus(_status.copyWith(state: SyncState.pulling));

      final pullResponse = await transport.pull(
        workspaceId: workspaceId,
        sinceVersion: _status.lastSyncVersion,
      );

      final entitiesRaw =
          (pullResponse['entities'] as Map?)?.cast<String, dynamic>() ?? {};
      final maxVersion = pullResponse['max_version'] as int? ?? _status.lastSyncVersion;

      // -----------------------------------------------------------
      // 2. MERGE PHASE
      // -----------------------------------------------------------
      _updateStatus(_status.copyWith(state: SyncState.idle));

      for (final entry in entitiesRaw.entries) {
        final list = (entry.value as List<dynamic>?)
                ?.map((e) => e as Map<String, dynamic>)
                .toList() ??
            [];
        if (list.isNotEmpty) {
          itemsPulled += list.length;
          await onApplyPulledEntities(entry.key, list);
        }
      }

      // -----------------------------------------------------------
      // 3. PUSH PHASE (Drain Queue in Batches of 50)
      // -----------------------------------------------------------
      _updateStatus(_status.copyWith(state: SyncState.pushing));

      while (true) {
        final batch = await queue.peekBatch(limit: 50, workspaceId: workspaceId);
        if (batch.isEmpty) break;

        final changes = batch
            .map((op) => {
                  'entity_type': op.entityType,
                  'entity_id': op.entityId,
                  'action': op.action,
                  'client_version': op.clientVersion,
                  'data': op.snapshot,
                  'client_timestamp': op.createdAt.toIso8601String(),
                })
            .toList();

        final pushResponse = await transport.push(
          workspaceId: workspaceId,
          changes: changes,
        );

        final accepted = pushResponse['accepted'] as List<dynamic>? ?? [];
        final conflicts = pushResponse['conflicts'] as List<dynamic>? ?? [];

        itemsPushed += accepted.length;
        conflictsCount += conflicts.length;

        // Dequeue accepted operations
        final acceptedIds = accepted.map((a) => a['entity_id'].toString()).toSet();
        final opsToRemove = batch
            .where((op) => acceptedIds.contains(op.entityId))
            .map((op) => op.id)
            .toList();

        await queue.dequeue(opsToRemove);

        // Handle conflicts
        if (conflicts.isNotEmpty) {
          _updateStatus(_status.copyWith(state: SyncState.resolvingConflicts));
          // Remove conflicting operations from queue to avoid infinite retry loop
          final conflictIds = conflicts.map((c) => c['entity_id'].toString()).toSet();
          final opsWithConflict = batch
              .where((op) => conflictIds.contains(op.entityId))
              .map((op) => op.id)
              .toList();

          await queue.dequeue(opsWithConflict);
        }

        // If batch was smaller than 50 or no progress made, stop drain loop
        if (batch.length < 50 || (accepted.isEmpty && conflicts.isEmpty)) {
          break;
        }
      }

      final remainingPending = await queue.count(workspaceId: workspaceId);

      _updateStatus(_status.copyWith(
        state: SyncState.idle,
        lastSyncTime: DateTime.now(),
        lastSyncVersion: maxVersion,
        pendingOperationsCount: remainingPending,
        lastError: null,
      ));

      return SyncResult(
        success: true,
        itemsPulled: itemsPulled,
        itemsPushed: itemsPushed,
        conflictsCount: conflictsCount,
      );
    } catch (e) {
      _updateStatus(_status.copyWith(
        state: SyncState.error,
        lastError: e.toString(),
      ));
      return SyncResult(success: false, error: e.toString());
    } finally {
      _isSyncing = false;
    }
  }

  void dispose() {
    _statusController.close();
  }
}
