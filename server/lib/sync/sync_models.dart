class SyncChange {
  final String entityType; // 'person', 'transaction', 'shared_expense', 'settlement', 'reminder', 'recurring_bill', 'budget'
  final String entityId;
  final String action; // 'upsert' | 'delete'
  final int clientVersion;
  final Map<String, dynamic> data;
  final DateTime clientTimestamp;

  SyncChange({
    required this.entityType,
    required this.entityId,
    required this.action,
    required this.clientVersion,
    required this.data,
    required this.clientTimestamp,
  });

  factory SyncChange.fromJson(Map<String, dynamic> json) {
    return SyncChange(
      entityType:
          json['entity_type'] as String? ?? json['entityType'] as String? ?? '',
      entityId:
          json['entity_id'] as String? ?? json['entityId'] as String? ?? '',
      action: json['action'] as String? ?? 'upsert',
      clientVersion:
          json['client_version'] as int? ?? json['clientVersion'] as int? ?? 1,
      data: (json['data'] as Map<String, dynamic>?) ?? {},
      clientTimestamp: json['client_timestamp'] != null
          ? DateTime.tryParse(json['client_timestamp'].toString()) ??
                DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'entity_type': entityType,
    'entity_id': entityId,
    'action': action,
    'client_version': clientVersion,
    'data': data,
    'client_timestamp': clientTimestamp.toIso8601String(),
  };
}

class SyncAccepted {
  final String entityId;
  final String entityType;
  final int newVersion;
  final int serverVersion;

  SyncAccepted({
    required this.entityId,
    required this.entityType,
    required this.newVersion,
    required this.serverVersion,
  });

  Map<String, dynamic> toJson() => {
    'entity_id': entityId,
    'entity_type': entityType,
    'new_version': newVersion,
    'server_version': serverVersion,
  };
}

class SyncConflict {
  final String entityId;
  final String entityType;
  final String resolution; // 'server_wins' | 'merged' | 'rejected'
  final Map<String, dynamic> serverState;
  final Map<String, dynamic>? conflictFields;
  final int serverVersion;

  SyncConflict({
    required this.entityId,
    required this.entityType,
    required this.resolution,
    required this.serverState,
    this.conflictFields,
    required this.serverVersion,
  });

  Map<String, dynamic> toJson() => {
    'entity_id': entityId,
    'entity_type': entityType,
    'resolution': resolution,
    'server_state': serverState,
    if (conflictFields != null) 'conflict_fields': conflictFields,
    'server_version': serverVersion,
  };
}

class SyncPushResponse {
  final List<SyncAccepted> accepted;
  final List<SyncConflict> conflicts;
  final List<String> rolledBack;

  SyncPushResponse({
    required this.accepted,
    required this.conflicts,
    this.rolledBack = const [],
  });

  Map<String, dynamic> toJson() => {
    'accepted': accepted.map((a) => a.toJson()).toList(),
    'conflicts': conflicts.map((c) => c.toJson()).toList(),
    'rolled_back': rolledBack,
  };
}

class SyncPullResponse {
  final Map<String, List<Map<String, dynamic>>> entities;
  final int maxVersion;
  final bool hasMore;
  final String? nextCursorId;

  SyncPullResponse({
    required this.entities,
    required this.maxVersion,
    required this.hasMore,
    this.nextCursorId,
  });

  Map<String, dynamic> toJson() => {
    'entities': entities,
    'max_version': maxVersion,
    'has_more': hasMore,
    'next_cursor_id': nextCursorId,
  };
}
