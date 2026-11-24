import 'dart:async';
import 'sync_models.dart';
import 'sync_queue.dart';
import 'transaction_sync_wire_adapter.dart';

abstract class ISyncTransport {
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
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
  final bool Function()? isAuthenticated;
  final String? Function()? getActiveUserId;
  final String? Function()? getActiveSessionId;

  final StreamController<SyncStatus> _statusController =
      StreamController<SyncStatus>.broadcast();
  SyncStatus _status = const SyncStatus();
  bool _isSyncing = false;
  bool _isBlocked = false;
  int _syncGeneration = 0;
  bool _isSyncCancelled = false;

  SyncEngine({
    required this.queue,
    required this.transport,
    required this.onApplyPulledEntities,
    this.isAuthenticated,
    this.getActiveUserId,
    this.getActiveSessionId,
  });

  SyncStatus get status => _status;
  Stream<SyncStatus> get statusStream => _statusController.stream;
  bool get isSyncing => _isSyncing;
  bool get isBlocked => _isBlocked;

  /// Immediately blocks new synchronization requests (e.g. during logout teardown).
  void blockSync() {
    _isBlocked = true;
    _updateStatus(_status.copyWith(state: SyncState.idle));
  }

  /// Unblocks synchronization requests (e.g. on new authenticated session).
  void unblockSync() {
    _isBlocked = false;
  }

  /// Cancels any currently executing synchronization loop immediately.
  void cancelInFlightSync() {
    _isSyncCancelled = true;
    _syncGeneration++;
    _isSyncing = false;
  }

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
    if (_isBlocked) {
      return SyncResult(
        success: false,
        error: 'Sync is blocked due to logout/transition',
      );
    }

    if (isAuthenticated != null && !isAuthenticated!()) {
      return SyncResult(
        success: false,
        error: 'Cannot synchronize: unauthenticated session',
      );
    }

    if (_isSyncing) {
      return SyncResult(success: false, error: 'Sync already in progress');
    }

    final startUserId = getActiveUserId?.call();
    if (getActiveUserId != null &&
        (startUserId == null || startUserId.trim().isEmpty)) {
      return SyncResult(
        success: false,
        error:
            'Cannot synchronize: active session has no authenticated user ID',
      );
    }

    _isSyncing = true;
    _isSyncCancelled = false;
    final startGen = _syncGeneration;
    final startSessionId = getActiveSessionId?.call();

    bool isSessionStillValid() {
      if (_isBlocked) return false;
      if (_isSyncCancelled || _syncGeneration != startGen) return false;
      if (isAuthenticated != null && !isAuthenticated!()) return false;
      if (getActiveUserId != null && getActiveUserId!() != startUserId) {
        return false;
      }
      if (getActiveSessionId != null &&
          getActiveSessionId!() != startSessionId) {
        return false;
      }
      return true;
    }

    int itemsPulled = 0;
    int itemsPushed = 0;
    int conflictsCount = 0;

    try {
      // -----------------------------------------------------------
      // 1. PULL PHASE (with multi-page cursor continuation)
      // -----------------------------------------------------------
      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated before pull',
        );
      }

      _updateStatus(_status.copyWith(state: SyncState.pulling));

      int currentSinceVersion = _status.lastSyncVersion;
      String? currentAfterId;
      int maxVersion = currentSinceVersion;

      while (true) {
        if (!isSessionStillValid()) {
          return SyncResult(
            success: false,
            error: 'Sync cancelled: session invalidated during pull',
          );
        }

        final pullResponse = await transport.pull(
          workspaceId: workspaceId,
          sinceVersion: currentSinceVersion,
          afterId: currentAfterId,
        );

        if (!isSessionStillValid()) {
          return SyncResult(
            success: false,
            error: 'Sync cancelled: session invalidated after pull response',
          );
        }

        final entitiesRaw =
            (pullResponse['entities'] as Map?)?.cast<String, dynamic>() ?? {};
        maxVersion = pullResponse['max_version'] as int? ?? currentSinceVersion;
        final hasMore = pullResponse['has_more'] as bool? ?? false;
        final nextCursorId = pullResponse['next_cursor_id'] as String?;

        for (final entry in entitiesRaw.entries) {
          if (!isSessionStillValid()) {
            return SyncResult(
              success: false,
              error:
                  'Sync cancelled: session invalidated before applying entities',
            );
          }

          final list = (entry.value as List<dynamic>?)
                  ?.map((e) => e as Map<String, dynamic>)
                  .toList() ??
              [];
          if (list.isNotEmpty) {
            itemsPulled += list.length;
            await onApplyPulledEntities(entry.key, list);
          }
        }

        if (!hasMore) {
          break;
        }

        currentSinceVersion = maxVersion;
        currentAfterId = nextCursorId;
      }

      // -----------------------------------------------------------
      // 2. MERGE PHASE
      // -----------------------------------------------------------
      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated before merge phase',
        );
      }
      _updateStatus(_status.copyWith(state: SyncState.idle));

      // -----------------------------------------------------------
      // 3. PUSH PHASE (Drain Queue in Batches of 50)
      // -----------------------------------------------------------
      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated before push phase',
        );
      }
      _updateStatus(_status.copyWith(state: SyncState.pushing));

      final seenStorageKeys = <String>{};

      while (true) {
        if (!isSessionStillValid()) {
          return SyncResult(
            success: false,
            error: 'Sync cancelled: session invalidated in push loop',
          );
        }

        final batch =
            await queue.peekBatch(limit: 50, workspaceId: workspaceId);
        if (batch.isEmpty) break;

        // Strict Ownership Enforcement: Quarantine unattributed or mismatched operations
        final validOps = <PendingSyncOperation>[];
        var quarantinedThisBatch = 0;

        for (final op in batch) {
          final storageKey = op.storageKey ?? op.id;

          if (getActiveUserId != null &&
              (op.userId == null || op.userId != startUserId)) {
            // Progress safeguard: detect and abort if the exact same storage key repeats
            if (seenStorageKeys.contains(storageKey)) {
              return SyncResult(
                success: false,
                error:
                    'Sync loop detected: storage key "$storageKey" was already processed but remains in queue.',
                itemsPulled: itemsPulled,
                itemsPushed: itemsPushed,
                conflictsCount: conflictsCount,
              );
            }
            seenStorageKeys.add(storageKey);

            final isLegacy = op.userId == null;
            final category = isLegacy
                ? QuarantineErrorCategory.unattributedLegacyOperation
                : QuarantineErrorCategory.sessionOwnerMismatch;
            final message = isLegacy
                ? 'Legacy operation lacks user ownership (unattributed_legacy_operation)'
                : 'Session user "$startUserId" does not match operation owner "${op.userId}" (session_owner_mismatch)';

            final raw = op.rawPayload ??
                (queue is HiveSyncQueue
                    ? (queue as HiveSyncQueue).box.get(storageKey)
                    : null) ??
                op.serialize();

            try {
              await queue.quarantineRecord(
                storageKey,
                raw,
                errorCategory: category,
                errorMessage: message,
              );
              quarantinedThisBatch++;
            } catch (e) {
              // Quarantine failure: preserve active queue record and abort affected sync
              return SyncResult(
                success: false,
                error:
                    'Failed to quarantine operation $storageKey with invalid ownership: $e',
                itemsPulled: itemsPulled,
                itemsPushed: itemsPushed,
                conflictsCount: conflictsCount,
              );
            }
          } else {
            validOps.add(op);
          }
        }

        if (validOps.isEmpty) {
          // All peeked operations in this batch were quarantined.
          // Progress safeguard: ensure progress was made and active queue was drained
          if (quarantinedThisBatch == 0) {
            return SyncResult(
              success: false,
              error: 'Sync engine stalled: no progress made on queue',
              itemsPulled: itemsPulled,
              itemsPushed: itemsPushed,
              conflictsCount: conflictsCount,
            );
          }

          final remaining = await queue.count(workspaceId: workspaceId);
          if (remaining == 0) {
            break;
          }
          continue;
        }

        final changes = validOps
            .map((op) {
              Map<String, dynamic> data = op.snapshot;
              if (op.action != 'delete' &&
                  (op.entityType == 'transaction' ||
                      op.entityType == 'transactions' ||
                      op.entityType == 'ledger_transactions')) {
                final fallbackWs = op.workspaceId.isNotEmpty
                    ? op.workspaceId
                    : workspaceId;
                data = TransactionSyncWireAdapter.normalizeOutbound(
                  op.snapshot,
                  fallbackWorkspaceId: fallbackWs,
                  fallbackEntityId: op.entityId,
                  fallbackTimestamp: op.createdAt,
                );
              }
              return {
                'entity_type': op.entityType,
                'entity_id': op.entityId,
                'action': op.action,
                'client_version': op.clientVersion,
                'data': data,
                'client_timestamp': op.createdAt.toIso8601String(),
              };
            })
            .toList();

        if (!isSessionStillValid()) {
          return SyncResult(
            success: false,
            error: 'Sync cancelled: session invalidated before push dispatch',
          );
        }

        final pushResponse = await transport.push(
          workspaceId: workspaceId,
          changes: changes,
        );

        if (!isSessionStillValid()) {
          return SyncResult(
            success: false,
            error: 'Sync cancelled: session invalidated after push dispatch',
          );
        }

        final accepted = pushResponse['accepted'] as List<dynamic>? ?? [];
        final conflicts = pushResponse['conflicts'] as List<dynamic>? ?? [];
        final rolledBack = (pushResponse['rolled_back'] as List<dynamic>?)
                ?.map((e) => e.toString())
                .toList() ??
            [];

        itemsPushed += accepted.length;
        conflictsCount += conflicts.length;

        // Dequeue accepted operations by actual storage key
        final acceptedIds =
            accepted.map((a) => a['entity_id'].toString()).toSet();
        final opsToRemove = validOps
            .where((op) => acceptedIds.contains(op.entityId))
            .map((op) => op.storageKey ?? op.id)
            .toList();

        await queue.dequeue(opsToRemove);

        // Handle conflicts
        var dequeuedConflictCount = 0;
        if (conflicts.isNotEmpty) {
          _updateStatus(_status.copyWith(state: SyncState.resolvingConflicts));
          final conflictIds =
              conflicts.map((c) => c['entity_id'].toString()).toSet();
          final opsWithConflict = validOps
              .where((op) => conflictIds.contains(op.entityId))
              .map((op) => op.storageKey ?? op.id)
              .toList();

          dequeuedConflictCount = opsWithConflict.length;
          await queue.dequeue(opsWithConflict);
        }

        if (opsToRemove.isEmpty && dequeuedConflictCount == 0) {
          break;
        }

        if (validOps.length < 50 && rolledBack.isEmpty) {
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
