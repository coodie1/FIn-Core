import 'dart:convert';
import 'package:hive/hive.dart';
import 'sync_models.dart';

abstract class ISyncQueue {
  Future<void> enqueue(PendingSyncOperation op);
  Future<List<PendingSyncOperation>> peekBatch({
    int limit = 50,
    String? workspaceId,
  });
  Future<void> dequeue(List<String> operationIds);
  Future<void> incrementRetry(String operationId);
  Future<int> count({String? workspaceId});
  Future<void> clear();
  Future<void> quarantineRecord(
    String storageKey,
    String raw, {
    QuarantineErrorCategory? errorCategory,
    String? errorMessage,
  });
}

/// Structured categories for deserialization / corruption failures.
enum QuarantineErrorCategory {
  corruptedJson,
  missingRequiredFields,
  invalidSchema,
  unattributedLegacyOperation,
  sessionOwnerMismatch,
  unknown,
}

/// Typed model representing a preserved, quarantined sync queue entry.
class QuarantinedSyncOperation {
  final String storageKey;
  final String rawPayload;
  final DateTime quarantinedAt;
  final QuarantineErrorCategory errorCategory;
  final String errorMessage;
  final String? operationId;
  final String? workspaceId;
  final String? entityType;
  final String? action;

  const QuarantinedSyncOperation({
    required this.storageKey,
    required this.rawPayload,
    required this.quarantinedAt,
    required this.errorCategory,
    required this.errorMessage,
    this.operationId,
    this.workspaceId,
    this.entityType,
    this.action,
  });

  Map<String, dynamic> toJson() => {
        'storage_key': storageKey,
        'raw_payload': rawPayload,
        'quarantined_at': quarantinedAt.toIso8601String(),
        'error_category': errorCategory.name,
        'error_message': errorMessage,
        if (operationId != null) 'operation_id': operationId,
        if (workspaceId != null) 'workspace_id': workspaceId,
        if (entityType != null) 'entity_type': entityType,
        if (action != null) 'action': action,
      };

  factory QuarantinedSyncOperation.fromJson(Map<String, dynamic> json) {
    return QuarantinedSyncOperation(
      storageKey: json['storage_key'] as String,
      rawPayload: json['raw_payload'] as String,
      quarantinedAt: DateTime.parse(json['quarantined_at'] as String),
      errorCategory: QuarantineErrorCategory.values.byName(
        json['error_category'] as String? ?? 'unknown',
      ),
      errorMessage: json['error_message'] as String? ?? 'Unknown error',
      operationId: json['operation_id'] as String?,
      workspaceId: json['workspace_id'] as String?,
      entityType: json['entity_type'] as String?,
      action: json['action'] as String?,
    );
  }

  String serialize() => jsonEncode(toJson());

  static QuarantinedSyncOperation deserialize(String jsonStr) =>
      QuarantinedSyncOperation.fromJson(
        jsonDecode(jsonStr) as Map<String, dynamic>,
      );

  static QuarantineErrorCategory categorizeError(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return QuarantineErrorCategory.corruptedJson;
      }
      final map = decoded as Map<String, dynamic>;
      if (!map.containsKey('id') ||
          !map.containsKey('created_at') ||
          !map.containsKey('entity_type') ||
          !map.containsKey('entity_id') ||
          !map.containsKey('action') ||
          !map.containsKey('workspace_id')) {
        return QuarantineErrorCategory.missingRequiredFields;
      }
      return QuarantineErrorCategory.invalidSchema;
    } on FormatException {
      return QuarantineErrorCategory.corruptedJson;
    } catch (_) {
      return QuarantineErrorCategory.unknown;
    }
  }

  static Map<String, String?> extractMetadataSafely(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return {
          'id': decoded['id']?.toString(),
          'workspace_id': decoded['workspace_id']?.toString(),
          'entity_type': decoded['entity_type']?.toString(),
          'action': decoded['action']?.toString(),
        };
      }
    } catch (_) {}
    return const {};
  }
}

int _syncEntityDependencyPriority(String entityType) {
  switch (entityType) {
    case 'person':
    case 'persons':
      return 0;
    case 'transaction':
    case 'transactions':
    case 'ledger_transactions':
      return 1;
    case 'shared_expense':
    case 'shared_expenses':
      return 2;
    default:
      return 1;
  }
}

int _compareSyncOperations(PendingSyncOperation a, PendingSyncOperation b) {
  final comp = a.createdAt.compareTo(b.createdAt);
  if (comp != 0) return comp;
  // When timestamps match, keep parent entities (persons, transactions)
  // ahead of dependent entities (shared_expenses) regardless of UUID order.
  final prioComp = _syncEntityDependencyPriority(a.entityType)
      .compareTo(_syncEntityDependencyPriority(b.entityType));
  if (prioComp != 0) return prioComp;
  return a.id.compareTo(b.id);
}

class HiveSyncQueue implements ISyncQueue {
  static const String defaultQuarantineBoxName = 'sync_queue_quarantine_v1';

  final Box<String> box;
  final Box<String>? quarantineBox;

  HiveSyncQueue(this.box, {this.quarantineBox});

  Box<String>? get _effectiveQuarantineBox {
    if (quarantineBox != null) return quarantineBox;
    if (Hive.isBoxOpen(defaultQuarantineBoxName)) {
      return Hive.box<String>(defaultQuarantineBoxName);
    }
    return null;
  }

  @override
  Future<void> enqueue(PendingSyncOperation op) async {
    await box.put(op.id, op.serialize());
  }

  /// Writes multiple dependent operations together into the Hive box before
  /// flushing so observers never see a partial pair persisted in-memory.
  Future<void> enqueueBatch(List<PendingSyncOperation> ops) async {
    if (ops.isEmpty) return;
    await box.putAll({for (final op in ops) op.id: op.serialize()});
    await box.flush();
  }

  /// Atomically marks previously staged operations as published (`staged: false`)
  /// and flushes them so valid pairs survive restarts while incomplete/rolled-back
  /// operations stay durably gated across session transitions and new engines.
  Future<void> publishBatch(List<PendingSyncOperation> ops) async {
    if (ops.isEmpty) return;
    await box.putAll({
      for (final op in ops) op.id: op.copyWith(staged: false).serialize(),
    });
    await box.flush();
  }

  @override
  Future<List<PendingSyncOperation>> peekBatch({
    int limit = 50,
    String? workspaceId,
  }) async {
    final validOps = <PendingSyncOperation>[];
    final malformedEntries = <String, String>{};

    for (final key in box.keys) {
      final storageKey = key.toString();
      final raw = box.get(key);
      if (raw == null) continue;

      try {
        final op = PendingSyncOperation.deserialize(raw);
        final opWithKey = op.copyWith(
          storageKey: storageKey,
          rawPayload: raw,
        );
        if (workspaceId == null || opWithKey.workspaceId == workspaceId) {
          validOps.add(opWithKey);
        }
      } catch (e) {
        malformedEntries[storageKey] = raw;
      }
    }

    // Safely quarantine any detected malformed entries
    if (malformedEntries.isNotEmpty) {
      for (final entry in malformedEntries.entries) {
        await _quarantineEntry(entry.key, entry.value);
      }
    }

    // Strict FIFO ordering: createdAt ascending, dependency order, then operation ID
    validOps.sort(_compareSyncOperations);

    return validOps.take(limit).toList();
  }

  @override
  Future<void> dequeue(List<String> operationIds) async {
    await box.deleteAll(operationIds);
    await box.flush();
  }

  @override
  Future<void> incrementRetry(String operationId) async {
    final raw = box.get(operationId);
    if (raw == null) return;
    final PendingSyncOperation op;
    try {
      op = PendingSyncOperation.deserialize(raw);
    } catch (_) {
      await _quarantineEntry(operationId, raw);
      return;
    }
    final updated = op.copyWith(retryCount: op.retryCount + 1);
    // Let storage write failures propagate so valid records are never falsely
    // quarantined as malformed.
    await box.put(operationId, updated.serialize());
  }

  /// Records a temporary/transient retry attempt separately from the permanent
  /// rejection budget while still advancing [PendingSyncOperation.retryCount].
  Future<void> incrementTransientRetry(String operationId) async {
    final raw = box.get(operationId);
    if (raw == null) return;
    final PendingSyncOperation op;
    try {
      op = PendingSyncOperation.deserialize(raw);
    } catch (_) {
      await _quarantineEntry(operationId, raw);
      return;
    }
    final updated = op.copyWith(
      retryCount: op.retryCount + 1,
      transientRetryCount: op.transientRetryCount + 1,
    );
    // Let storage write failures propagate so valid records are never falsely
    // quarantined as malformed.
    await box.put(operationId, updated.serialize());
  }

  @override
  Future<int> count({String? workspaceId}) async {
    int validCount = 0;
    for (final key in box.keys) {
      final raw = box.get(key);
      if (raw == null) continue;
      try {
        final op = PendingSyncOperation.deserialize(raw);
        if (workspaceId == null || op.workspaceId == workspaceId) {
          validCount++;
        }
      } catch (_) {
        // Malformed records are not counted as valid operations
      }
    }
    return validCount;
  }

  @override
  Future<void> clear() async {
    await box.clear();
  }

  /// Explicitly quarantines a malformed or unauthorized queue record.
  /// Durably writes the quarantine entry before removing it from the queue.
  @override
  Future<void> quarantineRecord(
    String storageKey,
    String raw, {
    QuarantineErrorCategory? errorCategory,
    String? errorMessage,
  }) =>
      _quarantineEntry(
        storageKey,
        raw,
        errorCategory: errorCategory,
        errorMessage: errorMessage,
      );

  Future<void> _quarantineEntry(
    String storageKey,
    String raw, {
    QuarantineErrorCategory? errorCategory,
    String? errorMessage,
  }) async {
    final targetBox = _effectiveQuarantineBox;
    if (targetBox == null) {
      // Quarantine box not configured; do not delete original record from queue
      return;
    }

    String chosenQuarantineKey = storageKey;

    if (targetBox.containsKey(storageKey)) {
      final existingRaw = targetBox.get(storageKey);
      QuarantinedSyncOperation? existingRecord;
      if (existingRaw != null) {
        try {
          existingRecord = QuarantinedSyncOperation.deserialize(existingRaw);
        } catch (_) {
          existingRecord = null;
        }
      }

      if (existingRecord != null && existingRecord.rawPayload == raw) {
        // Idempotency: exact same payload already quarantined in an earlier cycle;
        // safely delete the leftover active record to unblock queue processing.
        await box.delete(storageKey);
        await box.flush();
        return;
      }

      // Existing entry differs or is unreadable/corrupted.
      // Do NOT overwrite existing quarantine entry and do NOT delete the active record yet.
      // Allocate a distinct, collision-safe quarantine key.
      var disambiguationIndex = 1;
      chosenQuarantineKey =
          '${storageKey}_collision_${DateTime.now().microsecondsSinceEpoch}';
      while (targetBox.containsKey(chosenQuarantineKey)) {
        chosenQuarantineKey =
            '${storageKey}_collision_${DateTime.now().microsecondsSinceEpoch}_$disambiguationIndex';
        disambiguationIndex++;
      }
    }

    final metadata = QuarantinedSyncOperation.extractMetadataSafely(raw);
    final category =
        errorCategory ?? QuarantinedSyncOperation.categorizeError(raw);
    final message = errorMessage ?? 'Failed to deserialize queue entry';
    final record = QuarantinedSyncOperation(
      storageKey: chosenQuarantineKey,
      rawPayload: raw,
      quarantinedAt: DateTime.now().toUtc(),
      errorCategory: category,
      errorMessage: message,
      operationId: metadata['id'],
      workspaceId: metadata['workspace_id'],
      entityType: metadata['entity_type'],
      action: metadata['action'],
    );

    // Durably write to quarantine box first
    await targetBox.put(chosenQuarantineKey, record.serialize());
    await targetBox.flush();

    // Verify it was durably written and readable before deleting from main queue
    final verified = targetBox.get(chosenQuarantineKey);
    if (verified != null && targetBox.containsKey(chosenQuarantineKey)) {
      await box.delete(storageKey);
      await box.flush();
      if (box.containsKey(storageKey)) {
        throw StateError(
          'Failed to verify deletion of active queue record for storageKey: $storageKey',
        );
      }
    } else {
      throw StateError(
        'Failed to verify quarantine persistence for key: $chosenQuarantineKey',
      );
    }
  }

  /// Returns all currently quarantined operations.
  Future<List<QuarantinedSyncOperation>> getQuarantinedOperations() async {
    final targetBox = _effectiveQuarantineBox;
    if (targetBox == null) return const [];
    final list = <QuarantinedSyncOperation>[];
    for (final raw in targetBox.values) {
      try {
        list.add(QuarantinedSyncOperation.deserialize(raw));
      } catch (_) {}
    }
    return list;
  }

  /// Returns a quarantined operation by storage key.
  Future<QuarantinedSyncOperation?> getQuarantinedOperation(
    String storageKey,
  ) async {
    final targetBox = _effectiveQuarantineBox;
    if (targetBox == null) return null;
    final raw = targetBox.get(storageKey);
    if (raw == null) return null;
    try {
      return QuarantinedSyncOperation.deserialize(raw);
    } catch (_) {
      return null;
    }
  }

  /// Explicit recovery: reinserts a repaired operation into the active queue
  /// and removes it from quarantine.
  Future<void> restoreQuarantinedOperation(
    String storageKey,
    PendingSyncOperation repairedOp,
  ) async {
    final targetBox = _effectiveQuarantineBox;
    if (box.containsKey(repairedOp.id)) {
      throw StateError(
        'Cannot restore operation: active queue already contains an operation with id "${repairedOp.id}".',
      );
    }
    await enqueue(repairedOp);
    if (targetBox != null) {
      await targetBox.delete(storageKey);
    }
  }

  /// Explicit discard: permanently deletes a quarantined operation after review.
  Future<void> deleteQuarantinedOperation(String storageKey) async {
    final targetBox = _effectiveQuarantineBox;
    if (targetBox != null) {
      await targetBox.delete(storageKey);
    }
  }

  /// Count of currently quarantined operations.
  Future<int> quarantinedCount() async {
    final targetBox = _effectiveQuarantineBox;
    return targetBox?.length ?? 0;
  }

  /// Clears all quarantined operations.
  Future<void> clearQuarantine() async {
    final targetBox = _effectiveQuarantineBox;
    if (targetBox != null) {
      await targetBox.clear();
    }
  }
}

class InMemorySyncQueue implements ISyncQueue {
  final Map<String, PendingSyncOperation> _items = {};
  final Map<String, QuarantinedSyncOperation> _quarantined = {};
  bool failQuarantine = false;

  @override
  Future<void> enqueue(PendingSyncOperation op) async {
    _items[op.id] = op;
  }

  /// Inserts multiple dependent operations synchronously into the queue map.
  Future<void> enqueueBatch(List<PendingSyncOperation> ops) async {
    for (final op in ops) {
      _items[op.id] = op;
    }
  }

  /// Marks previously staged operations as published (`staged: false`).
  Future<void> publishBatch(List<PendingSyncOperation> ops) async {
    for (final op in ops) {
      final existing = _items[op.id];
      if (existing != null) {
        _items[op.id] = existing.copyWith(staged: false);
      }
    }
  }

  @override
  Future<List<PendingSyncOperation>> peekBatch({
    int limit = 50,
    String? workspaceId,
  }) async {
    final ops = _items.entries
        .where((e) => workspaceId == null || e.value.workspaceId == workspaceId)
        .map((e) => e.value.copyWith(
              storageKey: e.key,
              rawPayload: e.value.serialize(),
            ))
        .toList();
    ops.sort(_compareSyncOperations);
    return ops.take(limit).toList();
  }

  @override
  Future<void> dequeue(List<String> operationIds) async {
    for (final id in operationIds) {
      _items.remove(id);
    }
  }

  @override
  Future<void> incrementRetry(String operationId) async {
    final op = _items[operationId];
    if (op != null) {
      _items[operationId] = op.copyWith(retryCount: op.retryCount + 1);
    }
  }

  /// Records a temporary/transient retry attempt separately from the permanent
  /// rejection budget while still advancing [PendingSyncOperation.retryCount].
  Future<void> incrementTransientRetry(String operationId) async {
    final op = _items[operationId];
    if (op != null) {
      _items[operationId] = op.copyWith(
        retryCount: op.retryCount + 1,
        transientRetryCount: op.transientRetryCount + 1,
      );
    }
  }

  @override
  Future<int> count({String? workspaceId}) async {
    if (workspaceId == null) return _items.length;
    return _items.values.where((op) => op.workspaceId == workspaceId).length;
  }

  @override
  Future<void> clear() async {
    _items.clear();
  }

  @override
  Future<void> quarantineRecord(
    String storageKey,
    String raw, {
    QuarantineErrorCategory? errorCategory,
    String? errorMessage,
  }) async {
    if (failQuarantine) {
      throw StateError('Simulated quarantine failure for key $storageKey');
    }
    final metadata = QuarantinedSyncOperation.extractMetadataSafely(raw);
    _quarantined[storageKey] = QuarantinedSyncOperation(
      storageKey: storageKey,
      rawPayload: raw,
      quarantinedAt: DateTime.now().toUtc(),
      errorCategory: errorCategory ?? QuarantineErrorCategory.unknown,
      errorMessage: errorMessage ?? 'Quarantined operation',
      operationId: metadata['id'] ?? storageKey,
      workspaceId: metadata['workspace_id'],
      entityType: metadata['entity_type'],
      action: metadata['action'],
    );
    _items.remove(storageKey);
  }

  Future<int> quarantinedCount() async => _quarantined.length;
  Future<List<QuarantinedSyncOperation>> getQuarantinedOperations() async =>
      _quarantined.values.toList();
  Future<void> clearQuarantine() async => _quarantined.clear();
}

/// Persists per-workspace incremental pull cursors so syncing Workspace A
/// never advances or skips changes in Workspace B.
abstract class ISyncCursorStore {
  Future<int> readCursor(String workspaceId);
  Future<void> writeCursor(String workspaceId, int version);
  Future<Map<String, int>> readAllCursors();
  Future<void> clearCursors();
}

/// Encrypted Hive-backed per-workspace sync cursor store.
class HiveSyncCursorStore implements ISyncCursorStore {
  static const String defaultBoxName = 'sync_cursors_v1';
  static const String _keyPrefix = 'cursor::';

  final Box<String> box;

  HiveSyncCursorStore(this.box);

  String _storageKey(String workspaceId) => '$_keyPrefix${workspaceId.trim()}';

  @override
  Future<int> readCursor(String workspaceId) async {
    final trimmed = workspaceId.trim();
    if (trimmed.isEmpty || !box.isOpen) return 0;
    final raw = box.get(_storageKey(trimmed));
    if (raw == null) return 0;
    final parsed = int.tryParse(raw.trim());
    return (parsed != null && parsed > 0) ? parsed : 0;
  }

  @override
  Future<void> writeCursor(String workspaceId, int version) async {
    final trimmed = workspaceId.trim();
    if (trimmed.isEmpty || !box.isOpen) return;
    final safeVersion = version < 0 ? 0 : version;
    await box.put(_storageKey(trimmed), safeVersion.toString());
    await box.flush();
  }

  @override
  Future<Map<String, int>> readAllCursors() async {
    if (!box.isOpen) return const {};
    final result = <String, int>{};
    for (final key in box.keys) {
      final k = key.toString();
      if (!k.startsWith(_keyPrefix)) continue;
      final wsId = k.substring(_keyPrefix.length);
      final raw = box.get(key);
      final parsed = raw != null ? int.tryParse(raw.trim()) : null;
      if (wsId.isNotEmpty && parsed != null && parsed >= 0) {
        result[wsId] = parsed;
      }
    }
    return Map.unmodifiable(result);
  }

  @override
  Future<void> clearCursors() async {
    if (!box.isOpen) return;
    await box.clear();
    await box.flush();
  }
}

/// In-memory fallback cursor store for isolated unit tests.
class InMemorySyncCursorStore implements ISyncCursorStore {
  final Map<String, int> _cursors = {};

  @override
  Future<int> readCursor(String workspaceId) async {
    final trimmed = workspaceId.trim();
    if (trimmed.isEmpty) return 0;
    return _cursors[trimmed] ?? 0;
  }

  @override
  Future<void> writeCursor(String workspaceId, int version) async {
    final trimmed = workspaceId.trim();
    if (trimmed.isEmpty) return;
    _cursors[trimmed] = version < 0 ? 0 : version;
  }

  @override
  Future<Map<String, int>> readAllCursors() async => Map.unmodifiable(_cursors);

  @override
  Future<void> clearCursors() async => _cursors.clear();
}
