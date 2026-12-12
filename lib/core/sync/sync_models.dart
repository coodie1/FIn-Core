import 'dart:convert';

enum SyncState {
  idle,
  pulling,
  pushing,
  resolvingConflicts,
  offline,
  error,
}

class PendingSyncOperation {
  final String id;
  final String
      entityType; // 'person', 'transaction', 'shared_expense', 'settlement', 'reminder', 'recurring_bill', 'budget'
  final String entityId;
  final String action; // 'upsert' | 'delete'
  final Map<String, dynamic> snapshot;
  final int clientVersion;
  final DateTime createdAt;
  final int retryCount;
  final String workspaceId;
  final String? userId;
  final String? storageKey;
  final String? rawPayload;

  PendingSyncOperation({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.action,
    required this.snapshot,
    required this.clientVersion,
    required this.createdAt,
    this.retryCount = 0,
    required this.workspaceId,
    this.userId,
    this.storageKey,
    this.rawPayload,
  });

  String get effectiveStorageKey => storageKey ?? id;

  PendingSyncOperation copyWith({
    int? retryCount,
    String? userId,
    String? storageKey,
    String? rawPayload,
  }) {
    return PendingSyncOperation(
      id: id,
      entityType: entityType,
      entityId: entityId,
      action: action,
      snapshot: snapshot,
      clientVersion: clientVersion,
      createdAt: createdAt,
      retryCount: retryCount ?? this.retryCount,
      workspaceId: workspaceId,
      userId: userId ?? this.userId,
      storageKey: storageKey ?? this.storageKey,
      rawPayload: rawPayload ?? this.rawPayload,
    );
  }

  factory PendingSyncOperation.fromJson(Map<String, dynamic> json) {
    return PendingSyncOperation(
      id: json['id'] as String,
      entityType: json['entity_type'] as String,
      entityId: json['entity_id'] as String,
      action: json['action'] as String,
      snapshot: (json['snapshot'] as Map<String, dynamic>?) ?? {},
      clientVersion: json['client_version'] as int? ?? 1,
      createdAt: DateTime.parse(json['created_at'] as String),
      retryCount: json['retry_count'] as int? ?? 0,
      workspaceId: json['workspace_id'] as String,
      userId: json['user_id'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'entity_type': entityType,
        'entity_id': entityId,
        'action': action,
        'snapshot': snapshot,
        'client_version': clientVersion,
        'created_at': createdAt.toIso8601String(),
        'retry_count': retryCount,
        'workspace_id': workspaceId,
        if (userId != null) 'user_id': userId,
      };

  String serialize() => jsonEncode(toJson());

  static PendingSyncOperation deserialize(String jsonStr) =>
      PendingSyncOperation.fromJson(
          jsonDecode(jsonStr) as Map<String, dynamic>);
}

/// Explicit model representing a persisted queue record, preserving the actual
/// Hive storage key, the internal operation ID, and the raw serialized payload.
class SyncQueueEntry {
  final String storageKey;
  final String operationId;
  final String rawPayload;
  final PendingSyncOperation? operation;

  const SyncQueueEntry({
    required this.storageKey,
    required this.operationId,
    required this.rawPayload,
    this.operation,
  });
}

class SyncStatus {
  final SyncState state;
  final DateTime? lastSyncTime;
  final int pendingOperationsCount;
  final int lastSyncVersion;
  final Map<String, int> workspaceSyncVersions;
  final String? lastError;

  const SyncStatus({
    this.state = SyncState.idle,
    this.lastSyncTime,
    this.pendingOperationsCount = 0,
    this.lastSyncVersion = 0,
    this.workspaceSyncVersions = const {},
    this.lastError,
  });

  int versionForWorkspace(String workspaceId) =>
      workspaceSyncVersions[workspaceId] ?? 0;

  SyncStatus copyWith({
    SyncState? state,
    DateTime? lastSyncTime,
    int? pendingOperationsCount,
    int? lastSyncVersion,
    Map<String, int>? workspaceSyncVersions,
    String? lastError,
  }) {
    return SyncStatus(
      state: state ?? this.state,
      lastSyncTime: lastSyncTime ?? this.lastSyncTime,
      pendingOperationsCount:
          pendingOperationsCount ?? this.pendingOperationsCount,
      lastSyncVersion: lastSyncVersion ?? this.lastSyncVersion,
      workspaceSyncVersions:
          workspaceSyncVersions ?? this.workspaceSyncVersions,
      lastError: lastError,
    );
  }
}
