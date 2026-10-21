import 'dart:async';
import '../db/db_service.dart';
import '../validation/entity_validators.dart';
import '../validation/validator.dart';
import 'conflict_resolver.dart';
import 'sync_models.dart';

class SyncService {
  final DbService dbService;
  final StreamController<Map<String, dynamic>> _changeStreamController =
      StreamController<Map<String, dynamic>>.broadcast();

  // In-memory entity storage fallback when Postgres is not running
  final Map<String, Map<String, dynamic>> _inMemoryEntities = {};
  int _inMemoryServerVersion = 100;

  SyncService(this.dbService);

  Stream<Map<String, dynamic>> get changeStream => _changeStreamController.stream;

  /// Pull changes across all workspace entities since a given server version cursor
  Future<SyncPullResponse> pull({
    required String workspaceId,
    required int sinceVersion,
    int limit = 200,
  }) async {
    final entityMap = <String, List<Map<String, dynamic>>>{
      'persons': [],
      'transactions': [],
      'shared_expenses': [],
      'settlements': [],
      'reminders': [],
      'recurring_bills': [],
      'category_budgets': [],
    };

    int highestVersion = sinceVersion;

    if (dbService.isAvailable && dbService.pool != null) {
      // 1. Persons
      final pRows = await dbService.pool!.execute(
        '''
        SELECT id, workspace_id, linked_user_id, name, phone, email, notes, is_deleted, version, server_version, updated_at
        FROM persons
        WHERE workspace_id = \$1 AND server_version > \$2
        ORDER BY server_version ASC LIMIT \$3
        ''',
        parameters: [workspaceId, sinceVersion, limit],
      );
      for (final r in pRows) {
        final sv = r[9] as int? ?? 0;
        if (sv > highestVersion) highestVersion = sv;
        entityMap['persons']!.add({
          'id': r[0].toString(),
          'workspace_id': r[1].toString(),
          'linked_user_id': r[2]?.toString(),
          'name': r[3].toString(),
          'phone': r[4]?.toString(),
          'email': r[5]?.toString(),
          'notes': r[6]?.toString(),
          'is_deleted': r[7] as bool? ?? false,
          'version': r[8] as int? ?? 1,
          'server_version': sv,
          'updated_at': r[10]?.toString(),
        });
      }

      // 2. Transactions
      final tRows = await dbService.pool!.execute(
        '''
        SELECT id, workspace_id, type, description, amount_paisa, currency_code, date, payment_method, status, category, notes, is_deleted, version, server_version, updated_at
        FROM ledger_transactions
        WHERE workspace_id = \$1 AND server_version > \$2
        ORDER BY server_version ASC LIMIT \$3
        ''',
        parameters: [workspaceId, sinceVersion, limit],
      );
      for (final r in tRows) {
        final sv = r[13] as int? ?? 0;
        if (sv > highestVersion) highestVersion = sv;
        entityMap['transactions']!.add({
          'id': r[0].toString(),
          'workspace_id': r[1].toString(),
          'type': r[2].toString(),
          'description': r[3].toString(),
          'amount_paisa': r[4] as int? ?? 0,
          'currency_code': r[5]?.toString() ?? 'PKR',
          'date': r[6]?.toString(),
          'payment_method': r[7]?.toString(),
          'status': r[8]?.toString() ?? 'confirmed',
          'category': r[9]?.toString(),
          'notes': r[10]?.toString(),
          'is_deleted': r[11] as bool? ?? false,
          'version': r[12] as int? ?? 1,
          'server_version': sv,
          'updated_at': r[14]?.toString(),
        });
      }

      // 3. Shared expenses
      final seRows = await dbService.pool!.execute(
        '''
        SELECT id, workspace_id, description, total_paisa, currency_code, split_method, date, is_deleted, version, server_version, updated_at
        FROM shared_expenses
        WHERE workspace_id = \$1 AND server_version > \$2
        ORDER BY server_version ASC LIMIT \$3
        ''',
        parameters: [workspaceId, sinceVersion, limit],
      );
      for (final r in seRows) {
        final sv = r[9] as int? ?? 0;
        if (sv > highestVersion) highestVersion = sv;
        entityMap['shared_expenses']!.add({
          'id': r[0].toString(),
          'workspace_id': r[1].toString(),
          'description': r[2].toString(),
          'total_paisa': r[3] as int? ?? 0,
          'currency_code': r[4]?.toString() ?? 'PKR',
          'split_method': r[5]?.toString() ?? 'equal',
          'date': r[6]?.toString(),
          'is_deleted': r[7] as bool? ?? false,
          'version': r[8] as int? ?? 1,
          'server_version': sv,
          'updated_at': r[10]?.toString(),
        });
      }
    } else {
      // In-memory fallback
      for (final e in _inMemoryEntities.values) {
        if (e['workspace_id'] == workspaceId) {
          final sv = e['server_version'] as int? ?? 0;
          if (sv > sinceVersion) {
            if (sv > highestVersion) highestVersion = sv;
            final type = e['entity_type'] as String? ?? 'transactions';
            final key = type.endsWith('s') ? type : '${type}s';
            if (!entityMap.containsKey(key)) entityMap[key] = [];
            entityMap[key]!.add(Map<String, dynamic>.from(e));
          }
        }
      }
    }

    int totalCount = entityMap.values.fold(0, (sum, list) => sum + list.length);

    return SyncPullResponse(
      entities: entityMap,
      maxVersion: highestVersion,
      hasMore: totalCount >= limit,
    );
  }

  // In-memory audit log
  final List<Map<String, dynamic>> _inMemoryAuditLog = [];

  List<Map<String, dynamic>> getAuditLog({
    required String workspaceId,
    String? tableName,
    String? action,
    int limit = 50,
    int offset = 0,
  }) {
    var filtered = _inMemoryAuditLog.where((e) => e['workspace_id'] == workspaceId).toList();
    if (tableName != null && tableName.isNotEmpty) {
      filtered = filtered.where((e) => e['table_name'] == tableName || e['entity_type'] == tableName).toList();
    }
    if (action != null && action.isNotEmpty) {
      filtered = filtered.where((e) => e['action'] == action).toList();
    }
    filtered.sort((a, b) => (b['server_version'] as int? ?? 0).compareTo(a['server_version'] as int? ?? 0));
    final start = offset.clamp(0, filtered.length);
    final end = (start + limit).clamp(0, filtered.length);
    return filtered.sublist(start, end);
  }

  void _recordAuditLog({
    required String workspaceId,
    required String entityType,
    required String entityId,
    required String action,
    required String actorId,
    Map<String, dynamic>? oldData,
    Map<String, dynamic>? newData,
    required int serverVersion,
  }) {
    _inMemoryAuditLog.add({
      'id': 'audit-${_inMemoryAuditLog.length + 1}',
      'table_name': _tableNameFor(entityType),
      'entity_type': entityType,
      'record_id': entityId,
      'workspace_id': workspaceId,
      'action': action,
      'old_data': oldData,
      'new_data': newData,
      'changed_by': actorId,
      'client_ip': '127.0.0.1',
      'server_version': serverVersion,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  bool _isIdempotentRetry(SyncChange change, Map<String, dynamic> existing) {
    if (change.action == 'delete') return false;
    if (change.clientVersion > (existing['version'] as int? ?? 1)) return false;
    final data = change.data;
    if (data.containsKey('amount_paisa') && data['amount_paisa'] != existing['amount_paisa']) return false;
    if (data.containsKey('total_paisa') && data['total_paisa'] != existing['total_paisa']) return false;
    if (data.containsKey('description') && data['description'] != existing['description']) return false;
    if (data.containsKey('name') && data['name'] != existing['name']) return false;
    return true;
  }

  /// Push client mutations with optimistic locking and conflict resolution
  Future<SyncPushResponse> push({
    required String workspaceId,
    required String actorId,
    required List<SyncChange> changes,
  }) async {
    final accepted = <SyncAccepted>[];
    final conflicts = <SyncConflict>[];

    for (final change in changes) {
      final entityKey = '${change.entityType}:${change.entityId}';
      Map<String, dynamic>? existing;

      if (dbService.isAvailable && dbService.pool != null) {
        // Query DB by entity type
        final tableName = _tableNameFor(change.entityType);
        final result = await dbService.pool!.execute(
          'SELECT row_to_json(t) FROM (SELECT * FROM $tableName WHERE id = \$1) t',
          parameters: [change.entityId],
        );
        if (result.isNotEmpty && result.first[0] != null) {
          existing = result.first[0] as Map<String, dynamic>;
        }
      } else {
        existing = _inMemoryEntities[entityKey];
      }

      // Check for deletion action / tombstone
      if (change.action == 'delete' || change.data['is_deleted'] == true) {
        final newServerVer = ++_inMemoryServerVersion;
        final deletedRecord = Map<String, dynamic>.from(existing ?? change.data);
        deletedRecord['id'] = change.entityId;
        deletedRecord['workspace_id'] = workspaceId;
        deletedRecord['is_deleted'] = true;
        deletedRecord['version'] = (existing?['version'] as int? ?? 0) + 1;
        deletedRecord['server_version'] = newServerVer;
        deletedRecord['created_by'] = actorId;
        deletedRecord['updated_at'] = DateTime.now().toIso8601String();
        deletedRecord['entity_type'] = change.entityType;

        _inMemoryEntities[entityKey] = deletedRecord;

        accepted.add(SyncAccepted(
          entityId: change.entityId,
          entityType: change.entityType,
          newVersion: deletedRecord['version'] as int,
          serverVersion: newServerVer,
        ));

        _recordAuditLog(
          workspaceId: workspaceId,
          entityType: change.entityType,
          entityId: change.entityId,
          action: 'DELETE',
          actorId: actorId,
          oldData: existing,
          newData: deletedRecord,
          serverVersion: newServerVer,
        );

        _notifyChange(workspaceId, change.entityType, change.entityId, 'DELETE', newServerVer, actorId);
        continue;
      }

      // Check for idempotent retry
      if (existing != null && _isIdempotentRetry(change, existing)) {
        accepted.add(SyncAccepted(
          entityId: change.entityId,
          entityType: change.entityType,
          newVersion: existing['version'] as int? ?? 1,
          serverVersion: existing['server_version'] as int? ?? _inMemoryServerVersion,
        ));
        continue;
      }

      if (existing == null) {
        // CREATE / NEW ENTITY
        // 1. Validate payload
        final valResult = _validate(change.entityType, change.data);
        if (!valResult.isValid) {
          conflicts.add(SyncConflict(
            entityId: change.entityId,
            entityType: change.entityType,
            resolution: 'rejected',
            serverState: {'validation_errors': valResult.errors.map((e) => e.toJson()).toList()},
            serverVersion: 0,
          ));
          continue;
        }

        final newServerVer = ++_inMemoryServerVersion;
        final record = Map<String, dynamic>.from(change.data);
        record['id'] = change.entityId;
        record['workspace_id'] = workspaceId;
        record['version'] = 1;
        record['server_version'] = newServerVer;
        record['created_by'] = actorId;
        record['updated_at'] = DateTime.now().toIso8601String();
        record['entity_type'] = change.entityType;

        _inMemoryEntities[entityKey] = record;

        accepted.add(SyncAccepted(
          entityId: change.entityId,
          entityType: change.entityType,
          newVersion: 1,
          serverVersion: newServerVer,
        ));

        _recordAuditLog(
          workspaceId: workspaceId,
          entityType: change.entityType,
          entityId: change.entityId,
          action: 'INSERT',
          actorId: actorId,
          oldData: null,
          newData: record,
          serverVersion: newServerVer,
        );

        // Broadcast realtime change
        _notifyChange(workspaceId, change.entityType, change.entityId, 'INSERT', newServerVer, actorId);
      } else {
        // UPDATE / EXISTING ENTITY -> Run Conflict Resolver
        final currentServerVer = existing['server_version'] as int? ?? 1;
        final resolution = ConflictResolver.resolve(
          clientChange: change,
          serverState: existing,
          currentServerVersion: currentServerVer,
        );

        if (resolution.type == ResolutionType.accepted || resolution.type == ResolutionType.merged) {
          final newServerVer = ++_inMemoryServerVersion;
          final updated = Map<String, dynamic>.from(resolution.finalData);
          updated['server_version'] = newServerVer;
          updated['updated_at'] = DateTime.now().toIso8601String();
          updated['entity_type'] = change.entityType;

          _inMemoryEntities[entityKey] = updated;

          accepted.add(SyncAccepted(
            entityId: change.entityId,
            entityType: change.entityType,
            newVersion: updated['version'] as int,
            serverVersion: newServerVer,
          ));

          _recordAuditLog(
            workspaceId: workspaceId,
            entityType: change.entityType,
            entityId: change.entityId,
            action: 'UPDATE',
            actorId: actorId,
            oldData: existing,
            newData: updated,
            serverVersion: newServerVer,
          );

          _notifyChange(workspaceId, change.entityType, change.entityId, 'UPDATE', newServerVer, actorId);
        } else {
          // Conflict / Rejected
          conflicts.add(SyncConflict(
            entityId: change.entityId,
            entityType: change.entityType,
            resolution: resolution.type == ResolutionType.rejected ? 'rejected' : 'server_wins',
            serverState: existing,
            conflictFields: resolution.conflictFields,
            serverVersion: currentServerVer,
          ));
        }
      }
    }

    return SyncPushResponse(accepted: accepted, conflicts: conflicts);
  }

  void _notifyChange(
    String workspaceId,
    String entityType,
    String entityId,
    String action,
    int serverVersion,
    String actorId,
  ) {
    _changeStreamController.add({
      'type': 'change',
      'workspace_id': workspaceId,
      'entity_type': entityType,
      'entity_id': entityId,
      'server_version': serverVersion,
      'action': action,
      'actor_id': actorId,
      'timestamp': DateTime.now().toIso8601String(),
    });
  }

  String _tableNameFor(String entityType) {
    switch (entityType) {
      case 'person':
        return 'persons';
      case 'transaction':
        return 'ledger_transactions';
      case 'shared_expense':
        return 'shared_expenses';
      case 'settlement':
        return 'settlements';
      case 'reminder':
        return 'reminders';
      case 'recurring_bill':
        return 'recurring_bills';
      case 'budget':
        return 'category_budgets';
      default:
        return 'ledger_transactions';
    }
  }

  ValidationResult _validate(String entityType, Map<String, dynamic> data) {
    switch (entityType) {
      case 'person':
        return EntityValidators.validatePerson(data);
      case 'transaction':
        return EntityValidators.validateTransaction(data);
      case 'shared_expense':
        return EntityValidators.validateSharedExpense(data);
      case 'settlement':
        return EntityValidators.validateSettlement(data);
      case 'reminder':
        return EntityValidators.validateReminder(data);
      case 'recurring_bill':
        return EntityValidators.validateRecurringBill(data);
      case 'budget':
        return EntityValidators.validateCategoryBudget(data);
      default:
        return ValidationResult();
    }
  }

  void dispose() {
    _changeStreamController.close();
  }
}
