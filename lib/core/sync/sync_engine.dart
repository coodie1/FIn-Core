import 'dart:async';
import '../security/workspace_access_controller.dart';
import 'entity_sync_wire_adapters.dart';
import 'http_sync_transport.dart';
import 'recurring_bill_sync_wire_adapter.dart';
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

class _SkippedRecurringPullInfo {
  final int? documentVersion;
  final int? serverVersion;

  const _SkippedRecurringPullInfo({
    this.documentVersion,
    this.serverVersion,
  });

  _SkippedRecurringPullInfo mergeWith({
    int? nextDocVersion,
    int? nextServerVersion,
  }) {
    final mergedDoc = nextDocVersion ?? documentVersion;
    final currentSv = serverVersion;
    final int? mergedSv;
    if (currentSv == null) {
      mergedSv = nextServerVersion;
    } else if (nextServerVersion == null) {
      mergedSv = currentSv;
    } else {
      mergedSv = nextServerVersion < currentSv ? nextServerVersion : currentSv;
    }
    return _SkippedRecurringPullInfo(
      documentVersion: mergedDoc,
      serverVersion: mergedSv,
    );
  }
}

class _GuardedPullResult {
  final bool cancelled;
  final String? cancelError;
  final int itemsPulled;
  final int cursorVersion;
  final int maxSeenVersion;
  final List<String> corruptErrors;
  final int? lowestFailedServerVersion;
  final Map<String, _SkippedRecurringPullInfo> skippedRecurring;

  const _GuardedPullResult({
    this.cancelled = false,
    this.cancelError,
    this.itemsPulled = 0,
    required this.cursorVersion,
    required this.maxSeenVersion,
    this.corruptErrors = const [],
    this.lowestFailedServerVersion,
    this.skippedRecurring = const {},
  });

  bool get hasCorruption => corruptErrors.isNotEmpty;
}

class SyncEngine {
  static const int defaultMaxRecurringBillRetries = 3;

  final ISyncQueue queue;
  final ISyncCursorStore cursorStore;
  final ISyncTransport transport;
  final EntityMerger onApplyPulledEntities;
  final Future<void> Function(
    String entityType,
    List<Map<String, dynamic>> acceptedEntities,
  )? onEntitiesAccepted;
  final bool Function()? isAuthenticated;
  final String? Function()? getActiveUserId;
  final String? Function()? getActiveSessionId;
  final WorkspaceAccessController? workspaceAccess;
  /// Authoritative membership fetcher returning `workspaceId -> role` for the
  /// currently authenticated user (e.g., `GET /api/v1/workspaces`), or `null`
  /// when unavailable/offline.
  final Future<Map<String, String>?> Function()? fetchAuthoritativeMemberships;
  final int maxRecurringBillRetries;

  final StreamController<SyncStatus> _statusController =
      StreamController<SyncStatus>.broadcast();
  final Map<String, int> _knownEntityVersions = {};
  final Map<String, int> _transientRetryCounts = {};
  final Set<String> _pendingDequeueKeys = {};
  final Set<String> _unpublishedOpIds = {};
  final Set<String> _inFlightOpIds = {};
  final Set<String> _blockedOpIds = {};
  SyncStatus _status = const SyncStatus();
  bool _isSyncing = false;
  bool _isBlocked = false;
  int _syncGeneration = 0;
  bool _isSyncCancelled = false;

  SyncEngine({
    required this.queue,
    ISyncCursorStore? cursorStore,
    required this.transport,
    required this.onApplyPulledEntities,
    this.onEntitiesAccepted,
    this.isAuthenticated,
    this.getActiveUserId,
    this.getActiveSessionId,
    this.workspaceAccess,
    this.fetchAuthoritativeMemberships,
    this.maxRecurringBillRetries = defaultMaxRecurringBillRetries,
  })  : cursorStore = cursorStore ?? InMemorySyncCursorStore(),
        assert(maxRecurringBillRetries >= 1);

  SyncStatus get status => _status;
  Stream<SyncStatus> get statusStream => _statusController.stream;
  bool get isSyncing => _isSyncing;
  bool get isBlocked => _isBlocked;

  Future<int> cursorForWorkspace(String workspaceId) =>
      cursorStore.readCursor(workspaceId);

  Future<void> clearCursors() async {
    await cursorStore.clearCursors();
    _updateStatus(
      _status.copyWith(
        clearLastSync: true,
        lastSyncVersion: 0,
        workspaceSyncVersions: const {},
      ),
    );
  }

  static bool _isRecurringBillType(String entityType) =>
      entityType == 'recurring_bill' || entityType == 'recurring_bills';

  static String _canonicalEntityType(String entityType) =>
      EntitySyncWireDispatcher.canonicalEntityType(entityType) ?? entityType;

  /// Returns true while [storageKey] is server-accepted and queued for removal.
  bool isOperationPendingDequeue(String storageKey) =>
      _pendingDequeueKeys.contains(storageKey);

  /// Marks operation IDs as staged (unpublished) so an in-progress or newly
  /// started sync cannot select or dispatch them until [publishOperations] runs.
  void stageOperations(Iterable<String> operationIds) {
    _unpublishedOpIds.addAll(operationIds);
  }

  /// Publishes previously staged operation IDs for sync selection, unless an
  /// incomplete rollback explicitly blocked them via [blockFailedRollbackOperations].
  void publishOperations(Iterable<String> operationIds) {
    for (final id in operationIds) {
      if (!_blockedOpIds.contains(id)) {
        _unpublishedOpIds.remove(id);
      }
    }
  }

  /// Releases staging holds for operation IDs confirmed absent from the queue.
  void releaseStagedOperations(Iterable<String> operationIds) {
    _unpublishedOpIds.removeAll(operationIds);
  }

  /// Keeps operations permanently unselectable in this session after rollback
  /// compensation fails to remove them from the queue.
  void blockFailedRollbackOperations(Iterable<String> operationIds) {
    for (final id in operationIds) {
      _unpublishedOpIds.remove(id);
      _blockedOpIds.add(id);
    }
  }

  /// Returns true when [operationId] is currently staged or blocked from sync.
  bool isOperationStagedOrBlocked(String operationId) =>
      _unpublishedOpIds.contains(operationId) ||
      _blockedOpIds.contains(operationId);

  /// Returns true if [operationId] has been selected for push dispatch.
  bool isOperationDispatchedOrInFlight(String operationId) =>
      _inFlightOpIds.contains(operationId);

  /// Returns the latest server-acknowledged version tracked for an entity
  /// during pull or push acknowledgements in this session.
  int? knownEntityVersion(String entityType, String entityId) =>
      _knownEntityVersions['${_canonicalEntityType(entityType)}:$entityId'];

  /// Immediately blocks new synchronization requests (e.g. during logout teardown).
  void blockSync() {
    _isBlocked = true;
    _knownEntityVersions.clear();
    _transientRetryCounts.clear();
    _pendingDequeueKeys.clear();
    _inFlightOpIds.clear();
    _unpublishedOpIds.clear();
    _blockedOpIds.clear();
    _updateStatus(
      _status.copyWith(
        state: SyncState.idle,
        clearLastSync: true,
        clearLastError: true,
        lastSyncVersion: 0,
        workspaceSyncVersions: const {},
      ),
    );
  }

  /// Unblocks synchronization requests (e.g. on new authenticated session).
  void unblockSync() {
    _isBlocked = false;
  }

  /// Cancels any currently executing synchronization loop immediately.
  void cancelInFlightSync() {
    _isSyncCancelled = true;
    _syncGeneration++;
    _pendingDequeueKeys.clear();
    _inFlightOpIds.clear();
    _isSyncing = false;
  }

  Future<void> _recordTransientRetry(PendingSyncOperation op) async {
    final key = op.effectiveStorageKey;
    final q = queue;
    if (q is HiveSyncQueue) {
      await q.incrementTransientRetry(key);
    } else if (q is InMemorySyncQueue) {
      await q.incrementTransientRetry(key);
    } else {
      await q.incrementRetry(key);
    }
    _transientRetryCounts[key] = (_transientRetryCounts[key] ?? 0) + 1;
  }

  int _transientRetryCountFor(PendingSyncOperation op) {
    final key = op.effectiveStorageKey;
    final memCount = _transientRetryCounts[key] ?? 0;
    return op.transientRetryCount > memCount ? op.transientRetryCount : memCount;
  }

  void _updateStatus(SyncStatus newStatus) {
    _status = newStatus;
    if (!_statusController.isClosed) {
      _statusController.add(_status);
    }
  }

  /// Enqueue local mutation when offline or working locally
  Future<void> enqueueOperation(PendingSyncOperation op) async {
    await queue.enqueue(op);
    final count = await queue.count(workspaceId: op.workspaceId);
    _updateStatus(_status.copyWith(pendingOperationsCount: count));
  }

  Future<_GuardedPullResult> _executeGuardedPull({
    required String workspaceId,
    required int initialSinceVersion,
    required bool Function() isSessionStillValid,
    String cancelContext = 'pull',
  }) async {
    int currentSinceVersion = initialSinceVersion;
    String? currentAfterId;
    int maxSeenVersion = initialSinceVersion;
    int pulledCount = 0;

    final skippedRecurring = <String, _SkippedRecurringPullInfo>{};
    final corruptErrors = <String>[];
    int? lowestFailedServerVersion;

    void recordFailure(String reason, dynamic rawServerVer) {
      corruptErrors.add(reason);
      if (rawServerVer is int && rawServerVer >= 1) {
        if (lowestFailedServerVersion == null ||
            rawServerVer < lowestFailedServerVersion!) {
          lowestFailedServerVersion = rawServerVer;
        }
      }
    }

    _GuardedPullResult cancelledResult(String stage) => _GuardedPullResult(
          cancelled: true,
          cancelError: 'Sync cancelled: session invalidated $stage ($cancelContext)',
          itemsPulled: pulledCount,
          cursorVersion: initialSinceVersion,
          maxSeenVersion: maxSeenVersion,
          corruptErrors: corruptErrors,
          lowestFailedServerVersion: lowestFailedServerVersion,
          skippedRecurring: skippedRecurring,
        );

    while (true) {
      if (!isSessionStillValid()) {
        return cancelledResult('before pull request');
      }

      final pullResponse = await transport.pull(
        workspaceId: workspaceId,
        sinceVersion: currentSinceVersion,
        afterId: currentAfterId,
      );

      if (!isSessionStillValid()) {
        return cancelledResult('after pull response');
      }

      final entitiesRaw =
          (pullResponse['entities'] as Map?)?.cast<String, dynamic>() ?? {};
      final pageMaxVersion =
          pullResponse['max_version'] as int? ?? currentSinceVersion;
      if (pageMaxVersion > maxSeenVersion) {
        maxSeenVersion = pageMaxVersion;
      }
      final hasMore = pullResponse['has_more'] as bool? ?? false;
      final nextCursorId = pullResponse['next_cursor_id'] as String?;

      final pendingQueueOps = await queue.peekBatch(
        limit: 10000,
        workspaceId: workspaceId,
      );
      if (!isSessionStillValid()) {
        return cancelledResult('before applying entities');
      }
      final pendingRecurringIds = <String>{
        for (final op in pendingQueueOps)
          if (_isRecurringBillType(op.entityType)) op.entityId,
      };

      for (final entry in entitiesRaw.entries) {
        if (!isSessionStillValid()) {
          return cancelledResult('before applying ${entry.key}');
        }

        final rawValue = entry.value;
        if (rawValue is! List) {
          if (rawValue != null && _isRecurringBillType(entry.key)) {
            recordFailure(
              'Pulled ${entry.key} payload is not a List',
              null,
            );
          }
          continue;
        }
        if (rawValue.isEmpty) continue;

        if (_isRecurringBillType(entry.key)) {
          final applyList = <Map<String, dynamic>>[];
          for (final rawItem in rawValue) {
            if (rawItem is! Map) {
              recordFailure(
                'Pulled recurring bill entry is not a Map',
                null,
              );
              continue;
            }
            final item = Map<String, dynamic>.from(rawItem);
            final id = item['id']?.toString().trim();
            if (id == null || id.isEmpty) {
              recordFailure(
                'Pulled recurring bill missing id',
                item['server_version'],
              );
              continue;
            }
            final rawDocVer = item['version'];
            final docVer =
                (rawDocVer is int && rawDocVer >= 1) ? rawDocVer : null;
            final rawSv = item['server_version'];
            final sv = (rawSv is int && rawSv >= 1) ? rawSv : null;

            if (pendingRecurringIds.contains(id)) {
              final prev = skippedRecurring[id];
              skippedRecurring[id] = prev == null
                  ? _SkippedRecurringPullInfo(
                      documentVersion: docVer,
                      serverVersion: sv,
                    )
                  : prev.mergeWith(
                      nextDocVersion: docVer,
                      nextServerVersion: sv,
                    );
              if (docVer != null && isSessionStillValid()) {
                _knownEntityVersions['recurring_bill:$id'] = docVer;
              }
              continue;
            }

            if (item['is_deleted'] == true) {
              if (!isSessionStillValid()) {
                return cancelledResult('before recurring tombstone apply');
              }
              _knownEntityVersions.remove('recurring_bill:$id');
              applyList.add(item);
              pulledCount++;
              continue;
            }

            try {
              final parsedBill =
                  RecurringBillSyncWireAdapter.wireToLocal(item);
              if (!isSessionStillValid()) {
                return cancelledResult('after recurring validation');
              }
              _knownEntityVersions['recurring_bill:$id'] = parsedBill.version;
              applyList.add(item);
              pulledCount++;
            } catch (e) {
              recordFailure(
                'Pulled recurring bill $id corrupt: $e',
                sv,
              );
            }
          }

          if (applyList.isNotEmpty) {
            if (!isSessionStillValid()) {
              return cancelledResult('before writing recurring bills');
            }
            await onApplyPulledEntities(entry.key, applyList);
            if (!isSessionStillValid()) {
              return cancelledResult('after writing recurring bills');
            }
          }
        } else {
          final validList = <Map<String, dynamic>>[];
          for (final rawItem in rawValue) {
            if (rawItem is! Map) {
              recordFailure(
                'Pulled ${entry.key} entry is not a Map',
                null,
              );
              continue;
            }
            validList.add(Map<String, dynamic>.from(rawItem));
          }
          if (validList.isEmpty) continue;

          if (!isSessionStillValid()) {
            return cancelledResult('before applying ${entry.key}');
          }
          for (final item in validList) {
            final id = item['id']?.toString().trim();
            if (id == null || id.isEmpty) continue;
            if (item['is_deleted'] == true) {
              _knownEntityVersions
                  .remove('${_canonicalEntityType(entry.key)}:$id');
            } else if (item['version'] is int &&
                (item['version'] as int) >= 1) {
              _knownEntityVersions['${_canonicalEntityType(entry.key)}:$id'] =
                  item['version'] as int;
            }
          }
          await onApplyPulledEntities(entry.key, validList);
          if (!isSessionStillValid()) {
            return cancelledResult('after applying ${entry.key}');
          }
          pulledCount += validList.length;
        }
      }

      if (!hasMore || corruptErrors.isNotEmpty) {
        break;
      }

      // Guard against broken servers or mocks returning has_more=true without
      // advancing either version or composite tie-breaker cursor.
      if (pageMaxVersion <= currentSinceVersion &&
          nextCursorId == currentAfterId) {
        break;
      }

      currentSinceVersion = pageMaxVersion;
      currentAfterId = nextCursorId;
    }

    if (!isSessionStillValid()) {
      return cancelledResult('before finalizing pull cursor');
    }

    final int safeCursorVersion;
    if (corruptErrors.isNotEmpty) {
      if (lowestFailedServerVersion != null) {
        final beforeFailed = lowestFailedServerVersion! - 1;
        if (beforeFailed < initialSinceVersion) {
          safeCursorVersion = initialSinceVersion;
        } else if (beforeFailed > maxSeenVersion) {
          safeCursorVersion = maxSeenVersion;
        } else {
          safeCursorVersion = beforeFailed;
        }
      } else {
        safeCursorVersion = initialSinceVersion;
      }
    } else {
      safeCursorVersion = maxSeenVersion;
    }

    return _GuardedPullResult(
      cancelled: false,
      itemsPulled: pulledCount,
      cursorVersion: safeCursorVersion,
      maxSeenVersion: maxSeenVersion,
      corruptErrors: corruptErrors,
      lowestFailedServerVersion: lowestFailedServerVersion,
      skippedRecurring: skippedRecurring,
    );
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
    var observedAccessGeneration = (startUserId != null && workspaceAccess != null)
        ? workspaceAccess!.generationFor(startUserId, workspaceId)
        : 0;

    if (startUserId != null &&
        workspaceAccess != null &&
        workspaceAccess!.isWorkspaceRestricted(
          workspaceId,
          accountId: startUserId,
        )) {
      // Never leave a restricted workspace permanently stuck: probe the
      // authoritative membership endpoint when available before staying paused.
      if (fetchAuthoritativeMemberships != null) {
        await reconcileRestrictedWorkspaces();
      }
      if (workspaceAccess!.isWorkspaceRestricted(
        workspaceId,
        accountId: startUserId,
      )) {
        _isSyncing = false;
        const msg =
            'Workspace membership revoked. Local records are preserved and sync is paused.';
        _updateStatus(_status.copyWith(
          state: SyncState.error,
          lastError: msg,
        ));
        return SyncResult(success: false, error: msg);
      }
      // Re-read generation after readmission so a subsequent revocation in this
      // same sync cycle is never discarded as stale.
      observedAccessGeneration =
          workspaceAccess!.generationFor(startUserId, workspaceId);
    }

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
      // 1. PULL PHASE (via reusable guarded pull pipeline)
      // -----------------------------------------------------------
      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated before pull',
        );
      }

      _updateStatus(_status.copyWith(state: SyncState.pulling));

      final int pullStartVersion = await cursorStore.readCursor(workspaceId);
      final primaryPull = await _executeGuardedPull(
        workspaceId: workspaceId,
        initialSinceVersion: pullStartVersion,
        isSessionStillValid: isSessionStillValid,
        cancelContext: 'primary pull',
      );

      if (primaryPull.cancelled) {
        return SyncResult(
          success: false,
          error: primaryPull.cancelError,
        );
      }

      itemsPulled += primaryPull.itemsPulled;
      int maxVersion = primaryPull.cursorVersion;
      final unreconciledSkipped = Map<String, _SkippedRecurringPullInfo>.from(
        primaryPull.skippedRecurring,
      );
      final corruptPullErrors = List<String>.from(primaryPull.corruptErrors);
      int? lowestFailedServerVersion = primaryPull.lowestFailedServerVersion;

      // -----------------------------------------------------------
      // 2. MERGE PHASE
      // -----------------------------------------------------------
      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated before merge phase',
        );
      }
      _updateStatus(
      _status.copyWith(
        state: SyncState.idle,
        clearLastSync: true,
        clearLastError: true,
        lastSyncVersion: 0,
        workspaceSyncVersions: const {},
      ),
    );

      // -----------------------------------------------------------
      // 3. PUSH PHASE (Entity-serialized for recurring bills, batches of 50)
      // -----------------------------------------------------------
      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated before push phase',
        );
      }
      _updateStatus(_status.copyWith(state: SyncState.pushing));

      final seenStorageKeys = <String>{};
      final retainedRejectedRecurringKeys = <String>{};
      final retainedRejectedRecurringEntityIds = <String>{};
      final retainedTxUpsertEntityIds = <String>{};
      final retainedRejectedRecurringErrors = <String>[];
      final lostRecurringErrors = <String>[];
      final nonRecurringConflictWarnings = <String>[];
      final rolledBackPendingRecurringOps = <String, PendingSyncOperation>{};
      final rolledBackPendingRecurringRetryable = <String>{};
      final serverWinsRebasedClientVersion = <String, int>{};
      bool needsPostPushReconcile = false;

      Future<int> handleFailedRecurringOp(
        PendingSyncOperation op,
        String errorMessage, {
        bool allowQuarantine = true,
        bool isTransient = false,
      }) async {
        final key = op.effectiveStorageKey;
        rolledBackPendingRecurringOps.remove(key);
        rolledBackPendingRecurringRetryable.remove(key);
        final transientSoFar = _transientRetryCountFor(op);
        final rawPermanentAttempts = (op.retryCount - transientSoFar) + 1;
        final permanentAttempt =
            rawPermanentAttempts < 1 ? 1 : rawPermanentAttempts;
        if (allowQuarantine &&
            !isTransient &&
            permanentAttempt >= maxRecurringBillRetries) {
          final raw = op.rawPayload ??
              (queue is HiveSyncQueue
                  ? (queue as HiveSyncQueue).box.get(key)
                  : null) ??
              op.serialize();
          try {
            await queue.quarantineRecord(
              key,
              raw,
              errorCategory: QuarantineErrorCategory.invalidSchema,
              errorMessage: errorMessage,
            );
            _transientRetryCounts.remove(key);
            retainedRejectedRecurringKeys.remove(key);
            retainedRejectedRecurringEntityIds.add(op.entityId);
            retainedRejectedRecurringErrors.add(
              '$errorMessage (quarantined after $permanentAttempt permanent attempts)',
            );
            return 1;
          } catch (_) {
            // Quarantine failed: fall through to non-destructive retry retention
          }
        }

        if (isTransient) {
          await _recordTransientRetry(op);
        } else {
          await queue.incrementRetry(key);
        }
        final isNew = retainedRejectedRecurringKeys.add(key);
        retainedRejectedRecurringEntityIds.add(op.entityId);
        retainedRejectedRecurringErrors.add(errorMessage);
        return isNew ? 1 : 0;
      }

      final canPushWorkspace = startUserId == null ||
          workspaceAccess == null ||
          workspaceAccess!.canPushToWorkspace(
            workspaceId,
            accountId: startUserId,
          );

      while (canPushWorkspace) {
        if (!isSessionStillValid()) {
          return SyncResult(
            success: false,
            error: 'Sync cancelled: session invalidated in push loop',
          );
        }

        int scanLimit = 50 + retainedRejectedRecurringKeys.length;
        late List<PendingSyncOperation> pushCandidates;
        var quarantinedOwnershipCount = 0;

        while (true) {
          final batch = await queue.peekBatch(
            limit: scanLimit,
            workspaceId: workspaceId,
          );
          if (batch.isEmpty) {
            pushCandidates = const [];
            break;
          }

          final validOps = <PendingSyncOperation>[];
          var quarantinedThisScan = 0;

          for (final op in batch) {
            final storageKey = op.storageKey ?? op.id;

            if (getActiveUserId != null &&
                (op.userId == null || op.userId != startUserId)) {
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
                quarantinedThisScan++;
                quarantinedOwnershipCount++;
              } catch (e) {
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

          if (validOps.isEmpty && quarantinedThisScan > 0) {
            final remaining = await queue.count(workspaceId: workspaceId);
            if (remaining == 0) {
              pushCandidates = const [];
              break;
            }
            continue;
          }

          // Filter unpublished/blocked paired-save ops, locked/retained items,
          // and serialize same-entity recurring-bill mutations so at most ONE
          // mutation per recurring bill entity enters any single push batch.
          // Also keep parent transaction upserts ahead of dependent shared_expense
          // upserts — even across a 50-item batch boundary.
          bool isTxUpsert(PendingSyncOperation op) =>
              op.action != 'delete' &&
              (op.entityType == 'transaction' ||
                  op.entityType == 'transactions' ||
                  op.entityType == 'ledger_transactions');

          final pendingTxUpsertIds = <String>{
            for (final op in validOps)
              if (isTxUpsert(op)) op.entityId,
            ...retainedTxUpsertEntityIds,
          };
          final stagedOrBlockedTxIds = <String>{
            for (final op in validOps)
              if (isTxUpsert(op) &&
                  (op.staged ||
                      isOperationStagedOrBlocked(op.id) ||
                      isOperationStagedOrBlocked(op.effectiveStorageKey)))
                op.entityId,
          };
          final batchIncludedTxIds = <String>{};
          final batchRecurringEntityIds = <String>{};
          final selected = <PendingSyncOperation>[];
          var needExpandForParentScan = false;
          for (final op in validOps) {
            final opKey = op.effectiveStorageKey;
            if (op.staged ||
                isOperationStagedOrBlocked(op.id) ||
                isOperationStagedOrBlocked(opKey)) {
              continue;
            }
            if (retainedRejectedRecurringKeys.contains(opKey) ||
                retainedRejectedRecurringEntityIds.contains(op.entityId)) {
              continue;
            }
            if (_isRecurringBillType(op.entityType) &&
                !batchRecurringEntityIds.add(op.entityId)) {
              continue;
            }
            if (op.action != 'delete' &&
                (op.entityType == 'shared_expense' ||
                    op.entityType == 'shared_expenses')) {
              final linkedTxId = (op.snapshot['transaction_id'] ??
                      op.snapshot['transactionId'])
                  ?.toString()
                  .trim();
              if (linkedTxId != null && linkedTxId.isNotEmpty) {
                if (stagedOrBlockedTxIds.contains(linkedTxId) ||
                    retainedTxUpsertEntityIds.contains(linkedTxId)) {
                  continue;
                }
                if (pendingTxUpsertIds.contains(linkedTxId) &&
                    !batchIncludedTxIds.contains(linkedTxId)) {
                  // Defer dependent shared_expense until its parent transaction
                  // is either accepted or placed earlier in this same batch.
                  continue;
                }
                if (!batchIncludedTxIds.contains(linkedTxId) &&
                    batch.length >= scanLimit) {
                  // A parent transaction upsert could be sitting beyond scanLimit.
                  needExpandForParentScan = true;
                  continue;
                }
              }
            }
            selected.add(op);
            if (isTxUpsert(op)) {
              batchIncludedTxIds.add(op.entityId);
            }
            if (selected.length >= 50) {
              break;
            }
          }

          // If batch selection skipped deferred/locked items or could miss a
          // parent transaction upsert beyond scanLimit, expand the scan window.
          if ((needExpandForParentScan || selected.length < 50) &&
              batch.length >= scanLimit) {
            scanLimit += 50;
            continue;
          }

          pushCandidates = selected;
          break;
        }

        if (pushCandidates.isEmpty) {
          if (quarantinedOwnershipCount > 0) {
            // Queue might still contain valid ops scanned after quarantine
            final remaining = await queue.count(workspaceId: workspaceId);
            if (remaining > 0 &&
                retainedRejectedRecurringKeys.length < remaining) {
              continue;
            }
          }
          break;
        }

        final preparedOps = <PendingSyncOperation>[];
        final changes = <Map<String, dynamic>>[];
        var newlyResolvedOrRetainedThisRound = 0;

        for (final op in pushCandidates) {
          if (preparedOps.length >= 50) {
            break;
          }
          Map<String, dynamic> data = op.snapshot;
          var effectiveClientVersion = op.clientVersion;
          if (op.action != 'delete' &&
              _isRecurringBillType(op.entityType) &&
              serverWinsRebasedClientVersion.containsKey(op.entityId)) {
            final rebased = serverWinsRebasedClientVersion[op.entityId]!;
            if (effectiveClientVersion > rebased) {
              effectiveClientVersion = rebased;
            }
          }

          if (op.action != 'delete' &&
              (op.entityType == 'transaction' ||
                  op.entityType == 'transactions' ||
                  op.entityType == 'ledger_transactions')) {
            final fallbackWs =
                op.workspaceId.isNotEmpty ? op.workspaceId : workspaceId;
            data = TransactionSyncWireAdapter.normalizeOutbound(
              op.snapshot,
              fallbackWorkspaceId: fallbackWs,
              fallbackEntityId: op.entityId,
              fallbackTimestamp: op.createdAt,
            );
          } else if (op.action != 'delete' &&
              _isRecurringBillType(op.entityType)) {
            final fallbackWs =
                op.workspaceId.isNotEmpty ? op.workspaceId : workspaceId;
            try {
              data = RecurringBillSyncWireAdapter.normalizeOutbound(
                op.snapshot,
                fallbackWorkspaceId: fallbackWs,
                fallbackEntityId: op.entityId,
                fallbackTimestamp: op.createdAt,
              );
            } catch (e) {
              newlyResolvedOrRetainedThisRound += await handleFailedRecurringOp(
                op,
                'Recurring bill ${op.entityId} normalization failed: $e',
              );
              continue;
            }
          } else if (op.action != 'delete' &&
              EntitySyncWireDispatcher.canonicalEntityType(op.entityType) !=
                  null) {
            final fallbackWs =
                op.workspaceId.isNotEmpty ? op.workspaceId : workspaceId;
            try {
              data = EntitySyncWireDispatcher.normalizeOutbound(
                entityType: op.entityType,
                payload: op.snapshot,
                fallbackWorkspaceId: fallbackWs,
                fallbackEntityId: op.entityId,
                fallbackTimestamp: op.createdAt,
              );
            } catch (e) {
              final key = op.effectiveStorageKey;
              final raw = op.rawPayload ??
                  (queue is HiveSyncQueue
                      ? (queue as HiveSyncQueue).box.get(key)
                      : null) ??
                  op.serialize();
              final errMsg =
                  '${op.entityType} ${op.entityId} normalization failed: $e';
              try {
                await queue.quarantineRecord(
                  key,
                  raw,
                  errorCategory: QuarantineErrorCategory.invalidSchema,
                  errorMessage: errMsg,
                );
                nonRecurringConflictWarnings.add(errMsg);
                newlyResolvedOrRetainedThisRound++;
              } catch (_) {
                await queue.incrementRetry(key);
                retainedRejectedRecurringErrors.add(errMsg);
                newlyResolvedOrRetainedThisRound++;
              }
              continue;
            }
          }
          preparedOps.add(op);
          changes.add({
            'entity_type': op.entityType,
            'entity_id': op.entityId,
            'action': op.action,
            'client_version': effectiveClientVersion,
            'data': data,
            'client_timestamp': op.createdAt.toIso8601String(),
          });
        }

        if (changes.isEmpty) {
          if (newlyResolvedOrRetainedThisRound == 0) {
            break;
          }
          continue;
        }

        if (!isSessionStillValid()) {
          return SyncResult(
            success: false,
            error: 'Sync cancelled: session invalidated before push dispatch',
          );
        }

        _inFlightOpIds.addAll(preparedOps.map((o) => o.id));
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
                ?.map((e) => e is Map
                    ? (e['entity_id']?.toString() ?? '')
                    : e.toString())
                .where((id) => id.isNotEmpty)
                .toList() ??
            [];

        itemsPushed += accepted.length;
        conflictsCount += conflicts.length;

        // Track acknowledged counts per entity_id
        final acceptedCountsById = <String, int>{};
        final acceptedNewVersionById = <String, int>{};
        final acceptedRecurring = <Map<String, dynamic>>[];
        for (final rawItem in accepted) {
          if (rawItem is! Map) continue;
          final map = Map<String, dynamic>.from(rawItem);
          final entityId = map['entity_id']?.toString();
          if (entityId == null || entityId.isEmpty) continue;
          acceptedCountsById[entityId] =
              (acceptedCountsById[entityId] ?? 0) + 1;
          final entityType = map['entity_type']?.toString() ?? '';
          final newVer = map['new_version'];
          if (newVer is int && newVer >= 1 && entityType.isNotEmpty) {
            _knownEntityVersions[
                '${_canonicalEntityType(entityType)}:$entityId'] = newVer;
            acceptedNewVersionById[entityId] = newVer;
            if (_isRecurringBillType(entityType)) {
              acceptedRecurring.add(map);
            }
          }
        }

        final acceptedConsumed = <String, int>{};
        final opsToRemove = <String>[];
        final acceptedOpKeys = <String>{};
        final acceptedRecurringEntityOps = <PendingSyncOperation>[];
        for (final op in preparedOps) {
          final allowedCount = acceptedCountsById[op.entityId] ?? 0;
          final used = acceptedConsumed[op.entityId] ?? 0;
          if (used < allowedCount) {
            acceptedConsumed[op.entityId] = used + 1;
            final key = op.effectiveStorageKey;
            opsToRemove.add(key);
            acceptedOpKeys.add(key);
            rolledBackPendingRecurringOps.remove(key);
            rolledBackPendingRecurringRetryable.remove(key);
            _transientRetryCounts.remove(key);
            if (_isRecurringBillType(op.entityType)) {
              acceptedRecurringEntityOps.add(op);
              if (op.action == 'delete') {
                _knownEntityVersions.remove('recurring_bill:${op.entityId}');
                unreconciledSkipped.remove(op.entityId);
              } else {
                final skippedInfo = unreconciledSkipped[op.entityId];
                final skippedDocVer = skippedInfo?.documentVersion;
                final newVer = acceptedNewVersionById[op.entityId];
                final hadConcurrentMerge =
                    (skippedDocVer != null && skippedDocVer > op.clientVersion) ||
                        (newVer != null &&
                            newVer > op.clientVersion + 1 &&
                            op.clientVersion >= 1);
                if (hadConcurrentMerge) {
                  needsPostPushReconcile = true;
                }
                unreconciledSkipped.remove(op.entityId);
              }
            }
          }
        }

        // Guard accepted keys across both version persistence & dequeue so a
        // concurrent save between them cannot double-count the accepted op or
        // assign a stale client_version.
        _pendingDequeueKeys.addAll(opsToRemove);
        try {
          if (acceptedRecurring.isNotEmpty && onEntitiesAccepted != null) {
            await onEntitiesAccepted!('recurring_bill', acceptedRecurring);
          }
          if (opsToRemove.isNotEmpty) {
            await queue.dequeue(opsToRemove);
          }
        } finally {
          _pendingDequeueKeys.removeAll(opsToRemove);
        }

        if (!isSessionStillValid()) {
          return SyncResult(
            success: false,
            error: 'Sync cancelled: session invalidated after push ack',
          );
        }

        // Check whether any recurring entity whose upsert was accepted STILL has
        // subsequent local edits queued (so reconcile waits until queue drains).
        if (acceptedRecurringEntityOps.isNotEmpty) {
          final remainingOps = await queue.peekBatch(
            limit: 10000,
            workspaceId: workspaceId,
          );
          final remainingIds = <String>{
            for (final q in remainingOps)
              if (_isRecurringBillType(q.entityType)) q.entityId,
          };
          for (final op in acceptedRecurringEntityOps) {
            if (remainingIds.contains(op.entityId)) {
              // Another local mutation is still pending for this entity
              unreconciledSkipped.putIfAbsent(
                op.entityId,
                () => _SkippedRecurringPullInfo(
                  documentVersion: acceptedNewVersionById[op.entityId],
                ),
              );
            }
          }
        }

        // Detect whether any conflict in this atomic batch is temporary/retryable
        // so rolled-back sibling operations are protected from quarantine.
        final batchHadRetryableConflict = conflicts.any((rawConflict) {
          if (rawConflict is! Map) return false;
          final res = rawConflict['resolution']?.toString();
          final st = rawConflict['server_state'];
          return res == 'retryable' || (st is Map && st['retryable'] == true);
        });

        // Handle conflicts strictly 1-to-1 per conflict record
        var dequeuedConflictCount = 0;
        final handledConflictOpKeys = <String>{};
        if (conflicts.isNotEmpty) {
          _updateStatus(_status.copyWith(state: SyncState.resolvingConflicts));

          final conflictsByEntityId = <String, List<Map<String, dynamic>>>{};
          for (final rawConflict in conflicts) {
            if (rawConflict is! Map) continue;
            final cMap = Map<String, dynamic>.from(rawConflict);
            final cid = cMap['entity_id']?.toString();
            if (cid != null && cid.isNotEmpty) {
              conflictsByEntityId.putIfAbsent(cid, () => []).add(cMap);
            }
          }

          final opsWithConflict = <String>[];
          final candidateServerWinsStates = <String, Map<String, dynamic>>{};
          final nonRecurringServerWinsByType =
              <String, Map<String, Map<String, dynamic>>>{};

          for (int i = 0; i < preparedOps.length; i++) {
            final op = preparedOps[i];
            final key = op.effectiveStorageKey;
            if (acceptedOpKeys.contains(key)) continue;
            final entityConflicts = conflictsByEntityId[op.entityId];
            if (entityConflicts == null || entityConflicts.isEmpty) continue;

            final conflict = entityConflicts.removeAt(0);
            final cType = conflict['entity_type']?.toString() ?? op.entityType;
            final isRecurring = _isRecurringBillType(cType) ||
                _isRecurringBillType(op.entityType);
            final resolution =
                conflict['resolution']?.toString() ?? 'rejected';

            if (!isRecurring) {
              handledConflictOpKeys.add(key);
              final rawServerState = conflict['server_state'];
              final isRetryable = resolution == 'retryable' ||
                  (rawServerState is Map && rawServerState['retryable'] == true);
              if (isRetryable) {
                // Transient infrastructure error: retain valid financial op for
                // retry separately from permanent rejection budgets.
                await _recordTransientRetry(op);
                retainedRejectedRecurringKeys.add(key);
                if (op.action != 'delete' &&
                    (op.entityType == 'transaction' ||
                        op.entityType == 'transactions' ||
                        op.entityType == 'ledger_transactions')) {
                  retainedTxUpsertEntityIds.add(op.entityId);
                }
                retainedRejectedRecurringErrors.add(
                  _formatEntityConflictError(
                    op.entityType,
                    op.entityId,
                    conflict,
                  ),
                );
                newlyResolvedOrRetainedThisRound++;
                continue;
              }
              if (resolution == 'server_wins') {
                opsWithConflict.add(key);
                final serverState = rawServerState;
                if (serverState is Map &&
                    (serverState['id'] != null ||
                        serverState['is_deleted'] == true)) {
                  final stateMap = Map<String, dynamic>.from(serverState);
                  final canonical = _canonicalEntityType(cType);
                  if (stateMap['version'] is int &&
                      (stateMap['version'] as int) >= 1) {
                    _knownEntityVersions['$canonical:${op.entityId}'] =
                        stateMap['version'] as int;
                  }
                  nonRecurringServerWinsByType
                      .putIfAbsent(canonical, () => {})[op.entityId] = stateMap;
                } else {
                  needsPostPushReconcile = true;
                }
              } else {
                final conflictErr = _formatEntityConflictError(
                  op.entityType,
                  op.entityId,
                  conflict,
                );
                final raw = op.rawPayload ??
                    (queue is HiveSyncQueue
                        ? (queue as HiveSyncQueue).box.get(key)
                        : null) ??
                    op.serialize();
                try {
                  await queue.quarantineRecord(
                    key,
                    raw,
                    errorCategory: QuarantineErrorCategory.invalidSchema,
                    errorMessage: conflictErr,
                  );
                  nonRecurringConflictWarnings.add(conflictErr);
                  newlyResolvedOrRetainedThisRound++;
                } catch (_) {
                  await queue.incrementRetry(key);
                  retainedRejectedRecurringErrors.add(conflictErr);
                  newlyResolvedOrRetainedThisRound++;
                }
              }
              continue;
            }

            if (resolution == 'server_wins') {
              opsWithConflict.add(key);
              handledConflictOpKeys.add(key);
              rolledBackPendingRecurringOps.remove(key);
              final prevRebased = serverWinsRebasedClientVersion[op.entityId];
              if (prevRebased == null || op.clientVersion < prevRebased) {
                serverWinsRebasedClientVersion[op.entityId] = op.clientVersion;
              }
              final serverState = conflict['server_state'];
              if (serverState is Map && serverState['id'] != null) {
                final stateMap = Map<String, dynamic>.from(serverState);
                if (stateMap['version'] is int &&
                    (stateMap['version'] as int) >= 1) {
                  _knownEntityVersions['recurring_bill:${op.entityId}'] =
                      stateMap['version'] as int;
                }
                candidateServerWinsStates[op.entityId] = stateMap;
              }
            } else {
              handledConflictOpKeys.add(key);
              final rawServerState = conflict['server_state'];
              final isRetryable = resolution == 'retryable' ||
                  (rawServerState is Map && rawServerState['retryable'] == true);
              newlyResolvedOrRetainedThisRound += await handleFailedRecurringOp(
                op,
                _formatConflictError(op.entityId, conflict),
                allowQuarantine: !isRetryable,
                isTransient: isRetryable,
              );
            }
          }

          dequeuedConflictCount = opsWithConflict.length;
          if (opsWithConflict.isNotEmpty) {
            await queue.dequeue(opsWithConflict);
          }

          if ((candidateServerWinsStates.isNotEmpty ||
                  nonRecurringServerWinsByType.isNotEmpty) &&
              isSessionStillValid()) {
            final afterConflictQueue = await queue.peekBatch(
              limit: 10000,
              workspaceId: workspaceId,
            );
            final stillPendingRecurringIds = <String>{
              for (final q in afterConflictQueue)
                if (_isRecurringBillType(q.entityType)) q.entityId,
            };
            final serverWinsToApply = <Map<String, dynamic>>[];
            for (final entry in candidateServerWinsStates.entries) {
              if (stillPendingRecurringIds.contains(entry.key)) {
                // Trailing operation(s) still queued locally; defer applying
                // server_state until remaining operations settle.
                continue;
              }
              final stateMap = entry.value;
              if (stateMap['is_deleted'] == true ||
                  RecurringBillSyncWireAdapter.tryWireToLocal(stateMap) !=
                      null) {
                serverWinsToApply.add(stateMap);
                unreconciledSkipped.remove(entry.key);
              }
            }
            if (serverWinsToApply.isNotEmpty && isSessionStillValid()) {
              await onApplyPulledEntities(
                'recurring_bills',
                serverWinsToApply,
              );
            }

            for (final typeEntry in nonRecurringServerWinsByType.entries) {
              if (!isSessionStillValid()) break;
              final stillPendingTypedIds = <String>{
                for (final q in afterConflictQueue)
                  if (_canonicalEntityType(q.entityType) == typeEntry.key)
                    q.entityId,
              };
              final toApply = <Map<String, dynamic>>[
                for (final entityEntry in typeEntry.value.entries)
                  if (!stillPendingTypedIds.contains(entityEntry.key))
                    entityEntry.value,
              ];
              if (toApply.isNotEmpty) {
                await onApplyPulledEntities(typeEntry.key, toApply);
              }
            }
          }
        }

        // Explicitly flag any unacknowledged or silently dropped ops, and protect
        // all rolled-back siblings of a temporary/retryable batch failure.
        final rolledBackSet = rolledBack.toSet();
        for (final op in preparedOps) {
          final key = op.effectiveStorageKey;
          if (!_isRecurringBillType(op.entityType)) {
            if (batchHadRetryableConflict &&
                rolledBackSet.contains(op.entityId) &&
                !acceptedOpKeys.contains(key) &&
                !handledConflictOpKeys.contains(key)) {
              await _recordTransientRetry(op);
              retainedRejectedRecurringKeys.add(key);
              if (op.action != 'delete' &&
                  (op.entityType == 'transaction' ||
                      op.entityType == 'transactions' ||
                      op.entityType == 'ledger_transactions')) {
                retainedTxUpsertEntityIds.add(op.entityId);
              }
              retainedRejectedRecurringErrors.add(
                '${op.entityType} ${op.entityId} rolled back due to retryable batch error.',
              );
              newlyResolvedOrRetainedThisRound++;
            }
            continue;
          }
          if (acceptedOpKeys.contains(key) ||
              handledConflictOpKeys.contains(key)) {
            rolledBackPendingRecurringOps.remove(key);
            rolledBackPendingRecurringRetryable.remove(key);
            continue;
          }
          if (rolledBackSet.contains(op.entityId)) {
            rolledBackPendingRecurringOps[key] = op;
            if (batchHadRetryableConflict) {
              rolledBackPendingRecurringRetryable.add(key);
              final countDelta = await handleFailedRecurringOp(
                op,
                'Recurring bill ${op.entityId} rolled back due to retryable batch error.',
                allowQuarantine: false,
                isTransient: true,
              );
              newlyResolvedOrRetainedThisRound += countDelta;
            } else if (opsToRemove.isEmpty &&
                dequeuedConflictCount == 0 &&
                newlyResolvedOrRetainedThisRound == 0) {
              final countDelta = await handleFailedRecurringOp(
                op,
                'Recurring bill ${op.entityId} rolled back without conflict details.',
              );
              newlyResolvedOrRetainedThisRound += countDelta;
              lostRecurringErrors.add(
                'Recurring bill ${op.entityId} rolled back without conflict details.',
              );
            }
            continue;
          }
          final countDelta = await handleFailedRecurringOp(
            op,
            'Recurring bill ${op.entityId} was not acknowledged by sync server.',
          );
          newlyResolvedOrRetainedThisRound += countDelta;
          lostRecurringErrors.add(
            'Recurring bill ${op.entityId} was not acknowledged by sync server.',
          );
        }

        if (opsToRemove.isEmpty &&
            dequeuedConflictCount == 0 &&
            newlyResolvedOrRetainedThisRound == 0) {
          break;
        }
      }

      if (rolledBackPendingRecurringOps.isNotEmpty) {
        for (final op in rolledBackPendingRecurringOps.values.toList()) {
          final isTransient =
              rolledBackPendingRecurringRetryable.contains(op.effectiveStorageKey);
          await handleFailedRecurringOp(
            op,
            isTransient
                ? 'Recurring bill ${op.entityId} rolled back due to retryable batch error.'
                : 'Recurring bill ${op.entityId} rolled back without conflict details.',
            allowQuarantine: !isTransient,
            isTransient: isTransient,
          );
          if (!isTransient) {
            lostRecurringErrors.add(
              'Recurring bill ${op.entityId} rolled back without conflict details.',
            );
          }
        }
      }

      // -----------------------------------------------------------
      // 4. POST-PUSH RECONCILIATION PHASE (Shared Guarded Pull Pipeline)
      // -----------------------------------------------------------
      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated before reconcile phase',
        );
      }

      final postPushOps = await queue.peekBatch(
        limit: 10000,
        workspaceId: workspaceId,
      );
      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated checking post-push queue',
        );
      }
      final postPushPendingRecurringIds = <String>{
        for (final op in postPushOps)
          if (_isRecurringBillType(op.entityType)) op.entityId,
      };

      // Trigger reconcile pull whenever:
      // 1) An accepted mutation concurrently merged with a newer server version, OR
      // 2) A skipped recurring bill had its blocking queue op removed/quarantined
      //    so its server update can now be safely applied.
      int? reconcileSinceVersion;
      if (corruptPullErrors.isEmpty && isSessionStillValid()) {
        if (needsPostPushReconcile) {
          reconcileSinceVersion = primaryPull.maxSeenVersion;
        }
        for (final entry in unreconciledSkipped.entries) {
          if (!postPushPendingRecurringIds.contains(entry.key)) {
            final sv = entry.value.serverVersion;
            final recoveryFloor = (sv != null && sv >= 1)
                ? (sv - 1 < pullStartVersion ? pullStartVersion : sv - 1)
                : pullStartVersion;
            if (reconcileSinceVersion == null ||
                recoveryFloor < reconcileSinceVersion) {
              reconcileSinceVersion = recoveryFloor;
            }
          }
        }
      }

      if (reconcileSinceVersion != null) {
        final reconcilePull = await _executeGuardedPull(
          workspaceId: workspaceId,
          initialSinceVersion: reconcileSinceVersion,
          isSessionStillValid: isSessionStillValid,
          cancelContext: 'post-push reconcile pull',
        );

        if (reconcilePull.cancelled) {
          return SyncResult(
            success: false,
            error: reconcilePull.cancelError,
          );
        }

        itemsPulled += reconcilePull.itemsPulled;

        for (final entry in reconcilePull.skippedRecurring.entries) {
          final existing = unreconciledSkipped[entry.key];
          unreconciledSkipped[entry.key] = existing == null
              ? entry.value
              : existing.mergeWith(
                  nextDocVersion: entry.value.documentVersion,
                  nextServerVersion: entry.value.serverVersion,
                );
        }

        if (reconcilePull.hasCorruption) {
          corruptPullErrors.addAll(reconcilePull.corruptErrors);
          final reconcileLowest = reconcilePull.lowestFailedServerVersion;
          if (reconcileLowest != null &&
              (lowestFailedServerVersion == null ||
                  reconcileLowest < lowestFailedServerVersion)) {
            lowestFailedServerVersion = reconcileLowest;
          }
          if (reconcilePull.cursorVersion < maxVersion ||
              reconcileSinceVersion >= primaryPull.maxSeenVersion) {
            maxVersion = reconcilePull.cursorVersion;
          }
        } else {
          // Every previously unblocked skipped bill is now reconciled
          unreconciledSkipped.removeWhere(
            (id, _) =>
                !postPushPendingRecurringIds.contains(id) &&
                !reconcilePull.skippedRecurring.containsKey(id),
          );
          if (reconcilePull.cursorVersion > maxVersion) {
            maxVersion = reconcilePull.cursorVersion;
          }
        }
      }

      final remainingPending = await queue.count(workspaceId: workspaceId);
      final allErrors = [
        ...corruptPullErrors,
        ...retainedRejectedRecurringErrors,
        ...lostRecurringErrors,
      ];

      // -----------------------------------------------------------
      // 5. FINAL CURSOR COMPUTATION (Never skip corrupt or unapplied records)
      // -----------------------------------------------------------
      int effectiveLastSyncVersion = maxVersion;
      if (corruptPullErrors.isNotEmpty) {
        if (lowestFailedServerVersion != null) {
          final beforeFailed = lowestFailedServerVersion - 1;
          effectiveLastSyncVersion = beforeFailed < pullStartVersion
              ? pullStartVersion
              : (beforeFailed > maxVersion ? maxVersion : beforeFailed);
        } else {
          effectiveLastSyncVersion = pullStartVersion;
        }
      }

      // Never advance saved cursor past skipped recurring bills whose pending op
      // remains unacknowledged/retained (could later be quarantined or deleted).
      for (final entry in unreconciledSkipped.entries) {
        final sv = entry.value.serverVersion;
        if (sv != null && sv >= 1) {
          final beforeSkipped =
              (sv - 1) < pullStartVersion ? pullStartVersion : (sv - 1);
          if (beforeSkipped < effectiveLastSyncVersion) {
            effectiveLastSyncVersion = beforeSkipped;
          }
        } else if (retainedRejectedRecurringEntityIds.contains(entry.key) ||
            !postPushPendingRecurringIds.contains(entry.key)) {
          if (pullStartVersion < effectiveLastSyncVersion) {
            effectiveLastSyncVersion = pullStartVersion;
          }
        }
      }

      if (!isSessionStillValid()) {
        return SyncResult(
          success: false,
          error: 'Sync cancelled: session invalidated before status update',
        );
      }

      final persistedCursor = effectiveLastSyncVersion > pullStartVersion
          ? effectiveLastSyncVersion
          : pullStartVersion;
      await cursorStore.writeCursor(workspaceId, persistedCursor);
      final updatedCursors = await cursorStore.readAllCursors();

      if (allErrors.isNotEmpty) {
        final combinedError = allErrors.join('; ');
        _updateStatus(_status.copyWith(
          state: SyncState.error,
          lastSyncVersion: persistedCursor,
          workspaceSyncVersions: updatedCursors,
          pendingOperationsCount: remainingPending,
          lastError: combinedError,
        ));
        return SyncResult(
          success: false,
          itemsPulled: itemsPulled,
          itemsPushed: itemsPushed,
          conflictsCount: conflictsCount,
          error: combinedError,
        );
      }

      _updateStatus(_status.copyWith(
        state: SyncState.idle,
        lastSyncTime: DateTime.now(),
        lastSyncedWorkspaceId: workspaceId,
        lastSyncVersion: persistedCursor,
        workspaceSyncVersions: updatedCursors,
        pendingOperationsCount: remainingPending,
        lastError: nonRecurringConflictWarnings.isNotEmpty
            ? nonRecurringConflictWarnings.join('; ')
            : null,
        clearLastError: nonRecurringConflictWarnings.isEmpty,
      ));

      return SyncResult(
        success: true,
        itemsPulled: itemsPulled,
        itemsPushed: itemsPushed,
        conflictsCount: conflictsCount,
      );
    } on SyncHttpException catch (e) {
      if (e.isWorkspaceMembershipRevoked &&
          startUserId != null &&
          startUserId.trim().isNotEmpty &&
          isSessionStillValid()) {
        await workspaceAccess?.markRevoked(
          accountId: startUserId,
          workspaceId: workspaceId,
          observedGeneration: observedAccessGeneration,
        );
        const msg =
            'Workspace membership revoked. Local records are preserved and sync is paused.';
        _updateStatus(_status.copyWith(
          state: SyncState.error,
          lastError: msg,
        ));
        return SyncResult(success: false, error: msg);
      }
      _updateStatus(_status.copyWith(
        state: SyncState.error,
        lastError: e.toString(),
      ));
      return SyncResult(success: false, error: e.toString());
    } catch (e) {
      _updateStatus(_status.copyWith(
        state: SyncState.error,
        lastError: e.toString(),
      ));
      return SyncResult(success: false, error: e.toString());
    } finally {
      if (_syncGeneration == startGen) {
        _pendingDequeueKeys.clear();
        _inFlightOpIds.clear();
        _isSyncing = false;
      }
    }
  }

  static String _formatConflictError(
    String entityId,
    Map<String, dynamic> conflict,
  ) =>
      _formatEntityConflictError('Recurring bill', entityId, conflict);

  static String _formatEntityConflictError(
    String entityLabel,
    String entityId,
    Map<String, dynamic> conflict,
  ) {
    final serverState = conflict['server_state'];
    if (serverState is Map) {
      if (serverState['validation_errors'] is List) {
        final msgs = (serverState['validation_errors'] as List)
            .whereType<Map>()
            .map((e) => '${e['field']}: ${e['constraint']}')
            .join(', ');
        if (msgs.isNotEmpty) {
          return '$entityLabel $entityId rejected ($msgs)';
        }
      }
      final err = serverState['error']?.toString();
      if (err != null && err.isNotEmpty) {
        return '$entityLabel $entityId rejected ($err)';
      }
    }
    final topErr = conflict['error']?.toString();
    if (topErr != null && topErr.isNotEmpty) {
      return '$entityLabel $entityId rejected ($topErr)';
    }
    final res = conflict['resolution']?.toString() ?? 'rejected';
    return '$entityLabel $entityId sync conflict ($res)';
  }

  /// Queries [fetchAuthoritativeMemberships] for the active account and invokes
  /// [restoreWorkspaceAccessAfterVerification] for any restricted workspace that
  /// the server now authoritatively confirms with an active role.
  ///
  /// Uses monotonic generation guards and session-identity checks so stale
  /// responses can never override a newer revocation or cross account boundaries.
  Future<int> reconcileRestrictedWorkspaces() async {
    if (_isBlocked || (isAuthenticated != null && !isAuthenticated!())) {
      return 0;
    }
    final fetcher = fetchAuthoritativeMemberships;
    final access = workspaceAccess;
    final userId = getActiveUserId?.call();
    if (fetcher == null ||
        access == null ||
        userId == null ||
        userId.trim().isEmpty) {
      return 0;
    }
    final restricted = access.restrictedWorkspaceIdsFor(userId);
    if (restricted.isEmpty) return 0;

    final startSessionId = getActiveSessionId?.call();
    final observedGenerations = <String, int>{
      for (final wsId in restricted) wsId: access.generationFor(userId, wsId),
    };

    final Map<String, String>? memberships;
    try {
      memberships = await fetcher();
    } catch (_) {
      return 0; // Transient/offline failure: preserve restriction safely.
    }
    if (memberships == null) return 0;

    // Re-verify session identity after async call.
    if (_isBlocked || (isAuthenticated != null && !isAuthenticated!())) {
      return 0;
    }
    if (getActiveUserId != null && getActiveUserId!() != userId) return 0;
    if (getActiveSessionId != null && getActiveSessionId!() != startSessionId) {
      return 0;
    }

    var restored = 0;
    for (final entry in observedGenerations.entries) {
      final role = memberships[entry.key];
      if (role == null || role.trim().isEmpty) continue;
      final ok = await restoreWorkspaceAccessAfterVerification(
        workspaceId: entry.key,
        verifiedRole: role,
        observedGeneration: entry.value,
      );
      if (ok) restored++;
    }
    return restored;
  }

  /// Restores workspace access ONLY after authoritative confirmation from the
  /// server that the active authenticated account holds [verifiedRole].
  Future<bool> restoreWorkspaceAccessAfterVerification({
    required String workspaceId,
    required String verifiedRole,
    required int observedGeneration,
  }) async {
    if (_isBlocked || (isAuthenticated != null && !isAuthenticated!())) {
      return false;
    }
    final userId = getActiveUserId?.call();
    if (userId == null || userId.trim().isEmpty || workspaceAccess == null) {
      return false;
    }
    return workspaceAccess!.restoreAccess(
      accountId: userId,
      workspaceId: workspaceId,
      observedGeneration: observedGeneration,
      verifiedRole: verifiedRole,
    );
  }

  void dispose() {
    cancelInFlightSync();
    if (!_statusController.isClosed) {
      _statusController.close();
    }
  }
}
