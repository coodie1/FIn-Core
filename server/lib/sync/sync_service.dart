import 'dart:async';
import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../db/db_service.dart';
import '../validation/entity_validators.dart';
import '../validation/validator.dart';
import 'conflict_resolver.dart';
import 'sync_models.dart';

class _BatchRollbackException implements Exception {
  final SyncConflict conflict;
  _BatchRollbackException(this.conflict);
}

class SyncService {
  final DbService dbService;
  final bool isProduction;
  final StreamController<Map<String, dynamic>> _changeStreamController =
      StreamController<Map<String, dynamic>>.broadcast();

  // In-memory entity storage fallback when Postgres is not running (dev/test only)
  final Map<String, Map<String, dynamic>> _inMemoryEntities = {};
  final Map<String, int> _workspaceServerVersions = {};
  final List<Map<String, dynamic>> _inMemoryAuditLog = [];

  Map<String, Map<String, dynamic>> get inMemoryEntities => _inMemoryEntities;

  SyncService(this.dbService, {this.isProduction = false});

  bool get isDatabaseAvailable =>
      dbService.isAvailable && dbService.pool != null;

  Stream<Map<String, dynamic>> get changeStream =>
      _changeStreamController.stream;

  /// Pull changes across all workspace entities since a given server version cursor.
  /// Uses a unified cursor query across all 7 synced tables ordered by server_version ASC
  /// to ensure consistent multi-table cursor pagination without skipped changes.
  Future<SyncPullResponse> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
    String? userId,
  }) async {
    if (isProduction && !isDatabaseAvailable) {
      throw StateError(
        'PostgreSQL persistence is unavailable. Sync operation rejected in production mode.',
      );
    }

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
    bool hasMore = false;
    String? nextCursorId;

    if (dbService.isAvailable && dbService.pool != null) {
      Future<void> runPullQueries(Session session) async {
        final hasAfterId = afterId != null && afterId.isNotEmpty;
        final filter = hasAfterId
            ? 'workspace_id = \$1 AND (server_version > \$2 OR (server_version = \$2 AND id > \$3::uuid))'
            : 'workspace_id = \$1 AND server_version > \$2';
        final params = hasAfterId
            ? [workspaceId, sinceVersion, afterId, limit]
            : [workspaceId, sinceVersion, limit];
        final limitParam = hasAfterId ? '\$4' : '\$3';

        final cursorRows = await session.execute('''
          SELECT entity_type, id::text, server_version
          FROM (
              SELECT 'persons' AS entity_type, id, server_version FROM persons WHERE $filter
              UNION ALL
              SELECT 'transactions' AS entity_type, id, server_version FROM ledger_transactions WHERE $filter
              UNION ALL
              SELECT 'shared_expenses' AS entity_type, id, server_version FROM shared_expenses WHERE $filter
              UNION ALL
              SELECT 'settlements' AS entity_type, id, server_version FROM settlements WHERE $filter
              UNION ALL
              SELECT 'reminders' AS entity_type, id, server_version FROM reminders WHERE $filter
              UNION ALL
              SELECT 'recurring_bills' AS entity_type, id, server_version FROM recurring_bills WHERE $filter
              UNION ALL
              SELECT 'category_budgets' AS entity_type, id, server_version FROM category_budgets WHERE $filter
          ) combined
          ORDER BY server_version ASC, id ASC
          LIMIT $limitParam
          ''', parameters: params);

        if (cursorRows.isEmpty) {
          highestVersion = sinceVersion;
          hasMore = false;
          nextCursorId = null;
          return;
        }

        hasMore = cursorRows.length >= limit;
        highestVersion = cursorRows.last[2] as int;
        nextCursorId = hasMore ? cursorRows.last[1].toString() : null;

        final personIds = <String>[];
        final txIds = <String>[];
        final seIds = <String>[];
        final settlementIds = <String>[];
        final reminderIds = <String>[];
        final billIds = <String>[];
        final budgetIds = <String>[];

        for (final r in cursorRows) {
          final type = r[0] as String;
          final id = r[1].toString();
          switch (type) {
            case 'persons':
              personIds.add(id);
              break;
            case 'transactions':
              txIds.add(id);
              break;
            case 'shared_expenses':
              seIds.add(id);
              break;
            case 'settlements':
              settlementIds.add(id);
              break;
            case 'reminders':
              reminderIds.add(id);
              break;
            case 'recurring_bills':
              billIds.add(id);
              break;
            case 'category_budgets':
              budgetIds.add(id);
              break;
          }
        }

        // 1. Persons
        if (personIds.isNotEmpty) {
          final pRows = await session.execute(
            '''
            SELECT id, workspace_id, linked_user_id, name, phone, email, notes, is_deleted, version, server_version, updated_at
            FROM persons
            WHERE id = ANY(\$1::uuid[])
            ORDER BY server_version ASC
            ''',
            parameters: [personIds],
          );
          for (final r in pRows) {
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
              'server_version': r[9] as int? ?? 0,
              'updated_at': r[10]?.toString(),
            });
          }
        }

        // 2. Transactions
        if (txIds.isNotEmpty) {
          final tRows = await session.execute(
            '''
            SELECT id, workspace_id, type, description, amount_paisa, currency_code, date, payment_method, status, category, related_transaction_id, notes, is_deleted, version, server_version, updated_at
            FROM ledger_transactions
            WHERE id = ANY(\$1::uuid[])
            ORDER BY server_version ASC
            ''',
            parameters: [txIds],
          );
          final txList = <Map<String, dynamic>>[];
          for (final r in tRows) {
            final txId = r[0].toString();
            txList.add({
              'id': txId,
              'workspace_id': r[1].toString(),
              'type': r[2].toString(),
              'description': r[3].toString(),
              'amount_paisa': r[4] as int? ?? 0,
              'currency_code': r[5]?.toString() ?? 'PKR',
              'date': r[6]?.toString(),
              'payment_method': r[7]?.toString(),
              'status': r[8]?.toString() ?? 'confirmed',
              'category': r[9]?.toString(),
              'related_transaction_id': r[10]?.toString(),
              'notes': r[11]?.toString(),
              'is_deleted': r[12] as bool? ?? false,
              'version': r[13] as int? ?? 1,
              'server_version': r[14] as int? ?? 0,
              'updated_at': r[15]?.toString(),
              'parties': <Map<String, dynamic>>[],
            });
          }

          final partiesRows = await session.execute(
            '''
            SELECT transaction_id, person_id, role, amount_paisa, currency_code
            FROM transaction_parties
            WHERE transaction_id = ANY(\$1::uuid[])
            ''',
            parameters: [txIds],
          );
          final partiesByTx = <String, List<Map<String, dynamic>>>{};
          for (final pr in partiesRows) {
            final tId = pr[0].toString();
            partiesByTx.putIfAbsent(tId, () => []).add({
              'person_id': pr[1].toString(),
              'role': pr[2].toString(),
              'amount_paisa': pr[3] as int?,
              'currency_code': pr[4]?.toString() ?? 'PKR',
            });
          }
          for (final tx in txList) {
            final tId = tx['id'] as String;
            if (partiesByTx.containsKey(tId)) {
              tx['parties'] = partiesByTx[tId]!;
            }
          }
          entityMap['transactions']!.addAll(txList);
        }

        // 3. Shared expenses
        if (seIds.isNotEmpty) {
          final seRows = await session.execute(
            '''
            SELECT id, workspace_id, transaction_id, description, total_paisa, currency_code, split_method, date, is_deleted, version, server_version, updated_at
            FROM shared_expenses
            WHERE id = ANY(\$1::uuid[])
            ORDER BY server_version ASC
            ''',
            parameters: [seIds],
          );
          final seList = <Map<String, dynamic>>[];
          for (final r in seRows) {
            final seId = r[0].toString();
            seList.add({
              'id': seId,
              'workspace_id': r[1].toString(),
              'transaction_id': r[2]?.toString(),
              'description': r[3].toString(),
              'total_paisa': r[4] as int? ?? 0,
              'currency_code': r[5]?.toString() ?? 'PKR',
              'split_method': r[6]?.toString() ?? 'equal',
              'date': r[7]?.toString(),
              'is_deleted': r[8] as bool? ?? false,
              'version': r[9] as int? ?? 1,
              'server_version': r[10] as int? ?? 0,
              'updated_at': r[11]?.toString(),
              'participants': <Map<String, dynamic>>[],
            });
          }

          final partRows = await session.execute(
            '''
            SELECT shared_expense_id, person_id, assigned_share_paisa, actual_contribution_paisa, currency_code
            FROM expense_participants
            WHERE shared_expense_id = ANY(\$1::uuid[])
            ''',
            parameters: [seIds],
          );
          final partsBySe = <String, List<Map<String, dynamic>>>{};
          for (final pr in partRows) {
            final sId = pr[0].toString();
            partsBySe.putIfAbsent(sId, () => []).add({
              'person_id': pr[1].toString(),
              'assigned_share_paisa': pr[2] as int? ?? 0,
              'actual_contribution_paisa': pr[3] as int? ?? 0,
              'currency_code': pr[4]?.toString() ?? 'PKR',
            });
          }
          for (final se in seList) {
            final sId = se['id'] as String;
            if (partsBySe.containsKey(sId)) {
              se['participants'] = partsBySe[sId]!;
            }
          }
          entityMap['shared_expenses']!.addAll(seList);
        }

        // 4. Settlements
        if (settlementIds.isNotEmpty) {
          final setRows = await session.execute(
            '''
            SELECT id, workspace_id, from_person_id, to_person_id, amount_paisa, currency_code, is_deleted, version, server_version, updated_at
            FROM settlements
            WHERE id = ANY(\$1::uuid[])
            ORDER BY server_version ASC
            ''',
            parameters: [settlementIds],
          );
          for (final r in setRows) {
            entityMap['settlements']!.add({
              'id': r[0].toString(),
              'workspace_id': r[1].toString(),
              'from_person_id': r[2].toString(),
              'to_person_id': r[3].toString(),
              'amount_paisa': r[4] as int? ?? 0,
              'currency_code': r[5]?.toString() ?? 'PKR',
              'is_deleted': r[6] as bool? ?? false,
              'version': r[7] as int? ?? 1,
              'server_version': r[8] as int? ?? 0,
              'updated_at': r[9]?.toString(),
            });
          }
        }

        // 5. Reminders
        if (reminderIds.isNotEmpty) {
          final remRows = await session.execute(
            '''
            SELECT id, workspace_id, recipient_name, recipient_phone, amount_paisa, currency_code, reason, scheduled_date, interval_label, reference_id, status, is_deleted, version, server_version, updated_at
            FROM reminders
            WHERE id = ANY(\$1::uuid[])
            ORDER BY server_version ASC
            ''',
            parameters: [reminderIds],
          );
          for (final r in remRows) {
            entityMap['reminders']!.add({
              'id': r[0].toString(),
              'workspace_id': r[1].toString(),
              'recipient_name': r[2].toString(),
              'recipient_phone': r[3]?.toString(),
              'amount_paisa': r[4] as int? ?? 0,
              'currency_code': r[5]?.toString() ?? 'PKR',
              'reason': r[6].toString(),
              'scheduled_date': r[7]?.toString(),
              'interval_label': r[8].toString(),
              'reference_id': r[9].toString(),
              'status': r[10].toString(),
              'is_deleted': r[11] as bool? ?? false,
              'version': r[12] as int? ?? 1,
              'server_version': r[13] as int? ?? 0,
              'updated_at': r[14]?.toString(),
            });
          }
        }

        // 6. Recurring bills
        if (billIds.isNotEmpty) {
          final billRows = await session.execute(
            '''
            SELECT id, workspace_id, title, category, total_paisa, currency_code, frequency, due_day, next_due_date, notes, is_deleted, version, server_version, updated_at, created_at
            FROM recurring_bills
            WHERE id = ANY(\$1::uuid[])
            ORDER BY server_version ASC
            ''',
            parameters: [billIds],
          );
          final billList = <Map<String, dynamic>>[];
          for (final r in billRows) {
            final bId = r[0].toString();
            billList.add({
              'id': bId,
              'workspace_id': r[1].toString(),
              'title': r[2].toString(),
              'category': r[3].toString(),
              'total_paisa': r[4] as int? ?? 0,
              'currency_code': r[5]?.toString() ?? 'PKR',
              'frequency': r[6]?.toString() ?? 'monthly',
              'due_day': r[7] as int? ?? 1,
              'next_due_date': _formatDateValue(r[8]),
              'notes': r[9]?.toString(),
              'is_deleted': r[10] as bool? ?? false,
              'version': r[11] as int? ?? 1,
              'server_version': r[12] as int? ?? 0,
              'updated_at': _formatDateValue(r[13]),
              'created_at': _formatDateValue(r[14]),
              'members': <Map<String, dynamic>>[],
            });
          }

          final mRows = await session.execute(
            '''
            SELECT bill_id, person_id, share_paisa, currency_code, is_paid, paid_date, payment_method, reference_note
            FROM recurring_bill_members
            WHERE bill_id = ANY(\$1::uuid[])
            ORDER BY person_id ASC
            ''',
            parameters: [billIds],
          );
          final membersByBill = <String, List<Map<String, dynamic>>>{};
          for (final mr in mRows) {
            final bId = mr[0].toString();
            membersByBill.putIfAbsent(bId, () => []).add({
              'person_id': mr[1].toString(),
              'share_paisa': mr[2] as int? ?? 0,
              'currency_code': mr[3]?.toString() ?? 'PKR',
              'is_paid': mr[4] as bool? ?? false,
              'paid_date': _formatDateValue(mr[5]),
              'payment_method': mr[6]?.toString(),
              'reference_note': mr[7]?.toString(),
            });
          }
          for (final b in billList) {
            final bId = b['id'] as String;
            if (membersByBill.containsKey(bId)) {
              b['members'] = membersByBill[bId]!;
            }
          }
          entityMap['recurring_bills']!.addAll(billList);
        }

        // 7. Category budgets
        if (budgetIds.isNotEmpty) {
          final budRows = await session.execute(
            '''
            SELECT id, workspace_id, category, month, year, limit_paisa, currency_code, alert_threshold, is_deleted, version, server_version, updated_at
            FROM category_budgets
            WHERE id = ANY(\$1::uuid[])
            ORDER BY server_version ASC
            ''',
            parameters: [budgetIds],
          );
          for (final r in budRows) {
            entityMap['category_budgets']!.add({
              'id': r[0].toString(),
              'workspace_id': r[1].toString(),
              'category': r[2].toString(),
              'month': r[3] as int? ?? 1,
              'year': r[4] as int? ?? 2026,
              'limit_paisa': r[5] as int? ?? 0,
              'currency_code': r[6]?.toString() ?? 'PKR',
              'alert_threshold':
                  double.tryParse(r[7]?.toString() ?? '0.80') ?? 0.80,
              'is_deleted': r[8] as bool? ?? false,
              'version': r[9] as int? ?? 1,
              'server_version': r[10] as int? ?? 0,
              'updated_at': r[11]?.toString(),
            });
          }
        }
      }

      if (userId != null && userId.isNotEmpty) {
        await dbService.withUserContext(
          userId,
          (session) => runPullQueries(session),
        );
      } else {
        await dbService.pool!.withConnection((conn) => runPullQueries(conn));
      }

      return SyncPullResponse(
        entities: entityMap,
        maxVersion: highestVersion,
        hasMore: hasMore,
        nextCursorId: nextCursorId,
      );
    } else {
      // In-memory fallback
      final matching = <Map<String, dynamic>>[];
      for (final e in _inMemoryEntities.values) {
        if (e['workspace_id'] == workspaceId) {
          final sv = e['server_version'] as int? ?? 0;
          final eid = e['id']?.toString() ?? '';
          if (afterId != null && afterId.isNotEmpty) {
            if (sv > sinceVersion ||
                (sv == sinceVersion && eid.compareTo(afterId) > 0)) {
              matching.add(e);
            }
          } else {
            if (sv > sinceVersion) {
              matching.add(e);
            }
          }
        }
      }

      matching.sort((a, b) {
        final svA = a['server_version'] as int? ?? 0;
        final svB = b['server_version'] as int? ?? 0;
        final svComp = svA.compareTo(svB);
        if (svComp != 0) return svComp;
        final idA = a['id']?.toString() ?? '';
        final idB = b['id']?.toString() ?? '';
        return idA.compareTo(idB);
      });

      final page = matching.take(limit).toList();
      String? inMemNextCursorId;
      if (page.isNotEmpty) {
        highestVersion = page.last['server_version'] as int? ?? sinceVersion;
      }
      hasMore = matching.length > page.length;
      if (hasMore && page.isNotEmpty) {
        inMemNextCursorId = page.last['id']?.toString();
      }

      for (final e in page) {
        final type = e['entity_type'] as String? ?? 'transactions';
        final key = _pluralKey(type);
        if (!entityMap.containsKey(key)) entityMap[key] = [];
        entityMap[key]!.add(Map<String, dynamic>.from(e));
      }

      return SyncPullResponse(
        entities: entityMap,
        maxVersion: highestVersion,
        hasMore: hasMore,
        nextCursorId: inMemNextCursorId,
      );
    }
  }

  void recordAuditLog({
    required String entityType,
    required String entityId,
    String? workspaceId,
    required String action,
    required String actorId,
    String? actorIp,
    String? actorUserAgent,
    Map<String, dynamic>? changes,
    required Map<String, dynamic> snapshot,
    int? serverVersion,
  }) {
    final sv = serverVersion ?? (_inMemoryAuditLog.length + 1);
    final entry = {
      'id': 'audit-${_inMemoryAuditLog.length + 1}',
      'entity_type': entityType,
      'table_name': _tableNameFor(entityType),
      'entity_id': entityId,
      'record_id': entityId,
      'workspace_id': (workspaceId != null && workspaceId.isNotEmpty)
          ? workspaceId
          : null,
      'action': action,
      'actor_id': actorId,
      'changed_by': actorId,
      'actor_ip': actorIp,
      'client_ip': actorIp,
      'actor_user_agent': actorUserAgent,
      'changes': changes,
      'old_data': changes,
      'snapshot': snapshot,
      'new_data': snapshot,
      'server_version': sv,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    };
    _inMemoryAuditLog.add(entry);
  }

  List<Map<String, dynamic>> getAuditLog({
    String? workspaceId,
    String? tableName,
    String? action,
    int limit = 50,
    int offset = 0,
  }) {
    var filtered = _inMemoryAuditLog.where((e) {
      if (workspaceId != null && workspaceId.isNotEmpty) {
        return e['workspace_id'] == workspaceId;
      }
      return true;
    }).toList();
    if (tableName != null && tableName.isNotEmpty) {
      filtered = filtered
          .where(
            (e) =>
                e['table_name'] == tableName ||
                e['entity_type'] == tableName ||
                _tableNameFor(e['entity_type']?.toString() ?? '') == tableName,
          )
          .toList();
    }
    if (action != null && action.isNotEmpty) {
      filtered = filtered.where((e) => e['action'] == action).toList();
    }
    filtered.sort(
      (a, b) => (b['server_version'] as int? ?? 0).compareTo(
        a['server_version'] as int? ?? 0,
      ),
    );
    final start = offset.clamp(0, filtered.length);
    final end = (start + limit).clamp(0, filtered.length);
    return filtered.sublist(start, end);
  }

  bool _isIdempotentRetry(SyncChange change, Map<String, dynamic> existing) {
    if (change.action == 'delete') {
      return false;
    }
    if (change.clientVersion > (existing['version'] as int? ?? 1)) {
      return false;
    }
    final data = change.data;
    if (data.containsKey('amount_paisa') &&
        data['amount_paisa'] != existing['amount_paisa']) {
      return false;
    }
    if (data.containsKey('total_paisa') &&
        data['total_paisa'] != existing['total_paisa']) {
      return false;
    }
    if (data.containsKey('description') &&
        data['description'] != existing['description']) {
      return false;
    }
    if (data.containsKey('name') && data['name'] != existing['name']) {
      return false;
    }

    if (change.entityType == 'recurring_bill' ||
        change.entityType == 'recurring_bills') {
      for (final field in const ['title', 'category', 'frequency', 'due_day']) {
        if (data.containsKey(field) && data[field] != existing[field]) {
          return false;
        }
      }
      if (data.containsKey('currency_code') &&
          (data['currency_code'] ?? 'PKR') !=
              (existing['currency_code'] ?? 'PKR')) {
        return false;
      }
      if (data.containsKey('notes')) {
        final dNotes = data['notes']?.toString().trim();
        final eNotes = existing['notes']?.toString().trim();
        final normD = (dNotes == null || dNotes.isEmpty) ? null : dNotes;
        final normE = (eNotes == null || eNotes.isEmpty) ? null : eNotes;
        if (normD != normE) {
          return false;
        }
      }
      if (data.containsKey('next_due_date')) {
        final dDue = _parseDateOnlyUtc(data['next_due_date']);
        final eDue = _parseDateOnlyUtc(existing['next_due_date']);
        if (dDue != null && eDue != null) {
          if (dDue.year != eDue.year ||
              dDue.month != eDue.month ||
              dDue.day != eDue.day) {
            return false;
          }
        } else if (data['next_due_date'] != existing['next_due_date']) {
          return false;
        }
      }
      if (data.containsKey('members') &&
          !_billMembersEqual(data['members'], existing['members'])) {
        return false;
      }
    }

    return true;
  }

  bool _billMembersEqual(dynamic a, dynamic b) {
    final listA = a is List ? a : const <dynamic>[];
    final listB = b is List ? b : const <dynamic>[];
    if (listA.length != listB.length) return false;

    Map<String, dynamic>? normalizeMember(dynamic raw) {
      if (raw is! Map) return null;
      final refRaw = raw['reference_note']?.toString().trim();
      final methodRaw = raw['payment_method']?.toString().trim();
      return {
        'person_id': raw['person_id']?.toString() ?? '',
        'share_paisa': raw['share_paisa'],
        'currency_code': raw['currency_code']?.toString() ?? 'PKR',
        'is_paid': raw['is_paid'] == true,
        'payment_method':
            (methodRaw == null || methodRaw.isEmpty) ? null : methodRaw,
        'reference_note': (refRaw == null || refRaw.isEmpty) ? null : refRaw,
        'paid_date': _parseDate(raw['paid_date'])?.toUtc(),
      };
    }

    final normA = <Map<String, dynamic>>[];
    final normB = <Map<String, dynamic>>[];
    for (int i = 0; i < listA.length; i++) {
      final na = normalizeMember(listA[i]);
      final nb = normalizeMember(listB[i]);
      if (na == null || nb == null) return false;
      normA.add(na);
      normB.add(nb);
    }

    int cmpMembers(Map<String, dynamic> x, Map<String, dynamic> y) {
      final pCmp = (x['person_id'] as String).compareTo(y['person_id'] as String);
      if (pCmp != 0) return pCmp;
      final sCmp = ((x['share_paisa'] as num?) ?? 0)
          .compareTo((y['share_paisa'] as num?) ?? 0);
      if (sCmp != 0) return sCmp;
      final paidCmp =
          (x['is_paid'] == true ? 1 : 0).compareTo(y['is_paid'] == true ? 1 : 0);
      if (paidCmp != 0) return paidCmp;
      final cCmp = (x['currency_code']?.toString() ?? '')
          .compareTo(y['currency_code']?.toString() ?? '');
      if (cCmp != 0) return cCmp;
      final pdCmp = (x['paid_date']?.toString() ?? '')
          .compareTo(y['paid_date']?.toString() ?? '');
      if (pdCmp != 0) return pdCmp;
      final mCmp = (x['payment_method']?.toString() ?? '')
          .compareTo(y['payment_method']?.toString() ?? '');
      if (mCmp != 0) return mCmp;
      return (x['reference_note']?.toString() ?? '')
          .compareTo(y['reference_note']?.toString() ?? '');
    }

    normA.sort(cmpMembers);
    normB.sort(cmpMembers);

    for (int i = 0; i < normA.length; i++) {
      final ma = normA[i];
      final mb = normB[i];
      if (ma['person_id'] != mb['person_id'] ||
          ma['share_paisa'] != mb['share_paisa'] ||
          ma['currency_code'] != mb['currency_code'] ||
          ma['is_paid'] != mb['is_paid'] ||
          ma['payment_method'] != mb['payment_method'] ||
          ma['reference_note'] != mb['reference_note'] ||
          ma['paid_date'] != mb['paid_date']) {
        return false;
      }
    }
    return true;
  }

  /// Classifies a database/infrastructure exception into a safe, stable client
  /// message and whether the failed operation is transient (safe to retry).
  static ({String message, bool retryable}) _classifyBatchException(
    Object error,
  ) {
    if (error is TimeoutException) {
      return (
        message: 'Temporary database timeout. Please retry synchronization.',
        retryable: true,
      );
    }
    if (error is ServerException) {
      final code = error.code ?? '';
      // Connection, serialization, deadlock, insufficient resources, shutdown.
      const transientPrefixes = ['08', '53', '57P'];
      const transientExact = {'40001', '40P01'};
      final isTransient = transientExact.contains(code) ||
          transientPrefixes.any(code.startsWith);
      if (isTransient) {
        return (
          message: 'Temporary database error. Please retry synchronization.',
          retryable: true,
        );
      }
      if (code == '23503') {
        return (
          message: 'Referenced record is missing or not yet synchronized.',
          retryable: true,
        );
      }
      if (code == '23505') {
        return (
          message: 'Duplicate record conflict detected.',
          retryable: false,
        );
      }
      if (code.startsWith('22') || code.startsWith('23')) {
        return (
          message: 'Record violates database integrity constraints.',
          retryable: false,
        );
      }
    }
    return (
      message: 'Temporary database error. Please retry synchronization.',
      retryable: true,
    );
  }

  /// Push client mutations with atomic batch semantics, optimistic locking,
  /// and conflict resolution.
  /// When PostgreSQL is available, the entire batch executes within a single database
  /// transaction scoped to the authenticated actor via DbService.withUserContext(),
  /// with a workspace row lock acquired once per batch.
  /// If any mutation fails, the transaction is rolled back and all database changes
  /// from the batch are discarded.
  Future<SyncPushResponse> push({
    required String workspaceId,
    required String actorId,
    required List<SyncChange> changes,
  }) async {
    if (isProduction && !isDatabaseAvailable) {
      throw StateError(
        'PostgreSQL persistence is unavailable. Sync operation rejected in production mode.',
      );
    }

    if (changes.isEmpty) {
      return SyncPushResponse(accepted: [], conflicts: [], rolledBack: []);
    }

    // 1. Pre-validation pass (structural UUIDs & supported sync entity types)
    final preValidationConflicts = <SyncConflict>[];
    for (final change in changes) {
      if (!Validator.isValidUuid(change.entityId)) {
        preValidationConflicts.add(
          SyncConflict(
            entityId: change.entityId,
            entityType: change.entityType,
            resolution: 'rejected',
            serverState: {'error': 'entity_id must be a valid UUID v4'},
            serverVersion: 0,
          ),
        );
        continue;
      }
      if (_syncTableNameOrNull(change.entityType) == null) {
        preValidationConflicts.add(
          SyncConflict(
            entityId: change.entityId,
            entityType: change.entityType,
            resolution: 'rejected',
            serverState: {
              'error': 'Unsupported or unknown entity_type: ${change.entityType}',
              'validation_errors': [
                {
                  'field': 'entity_type',
                  'constraint': 'unsupported or unknown entity_type',
                  'value': change.entityType,
                },
              ],
            },
            serverVersion: 0,
          ),
        );
      }
    }

    if (preValidationConflicts.isNotEmpty) {
      final conflictEntityIds = preValidationConflicts
          .map((c) => c.entityId)
          .toSet();
      final rolledBackIds = changes
          .where((c) => !conflictEntityIds.contains(c.entityId))
          .map((c) => c.entityId)
          .toList();
      return SyncPushResponse(
        accepted: [],
        conflicts: preValidationConflicts,
        rolledBack: rolledBackIds,
      );
    }

    // 2. PostgreSQL persistence path (single transaction for the entire batch)
    if (dbService.isAvailable && dbService.pool != null) {
      final stagedAccepted = <SyncAccepted>[];
      final stagedNotifications = <void Function()>[];
      SyncChange? currentProcessingChange;

      try {
        await dbService.withUserContext(actorId, (session) async {
          // Explicitly acquire row lock on workspace sync state once per batch to serialize concurrent writers
          final wsLock = await session.execute(
            'SELECT public.lock_workspace_sync_state(\$1)',
            parameters: [workspaceId],
          );
          if (wsLock.isEmpty) {
            throw StateError(
              'Workspace not found or access denied for actor: $actorId',
            );
          }

          for (final change in changes) {
            currentProcessingChange = change;
            change.data['id'] = change.entityId;
            change.data['workspace_id'] = workspaceId;

            final tableName = _syncTableNameOrNull(change.entityType)!;

            // Fetch existing record scoped to this workspace
            Map<String, dynamic>? existing;
            final existingRes = await session.execute(
              'SELECT row_to_json(t) FROM (SELECT * FROM $tableName WHERE id = \$1 AND workspace_id = \$2) t',
              parameters: [change.entityId, workspaceId],
            );
            if (existingRes.isNotEmpty && existingRes.first[0] != null) {
              existing = Map<String, dynamic>.from(existingRes.first[0] as Map);
              // Attach child relations if applicable
              if (tableName == 'shared_expenses') {
                final pRes = await session.execute(
                  '''
                  SELECT person_id, assigned_share_paisa, actual_contribution_paisa, currency_code
                  FROM expense_participants
                  WHERE shared_expense_id = \$1
                  ''',
                  parameters: [change.entityId],
                );
                existing['participants'] = pRes
                    .map(
                      (pr) => {
                        'person_id': pr[0].toString(),
                        'assigned_share_paisa': pr[1] as int? ?? 0,
                        'actual_contribution_paisa': pr[2] as int? ?? 0,
                        'currency_code': pr[3]?.toString() ?? 'PKR',
                      },
                    )
                    .toList();
              } else if (tableName == 'ledger_transactions') {
                final partRes = await session.execute(
                  '''
                  SELECT person_id, role, amount_paisa, currency_code
                  FROM transaction_parties
                  WHERE transaction_id = \$1
                  ''',
                  parameters: [change.entityId],
                );
                existing['parties'] = partRes
                    .map(
                      (pr) => {
                        'person_id': pr[0].toString(),
                        'role': pr[1].toString(),
                        'amount_paisa': pr[2] as int?,
                        'currency_code': pr[3]?.toString() ?? 'PKR',
                      },
                    )
                    .toList();
              } else if (tableName == 'recurring_bills') {
                final mRes = await session.execute(
                  '''
                  SELECT person_id, share_paisa, currency_code, is_paid, paid_date, payment_method, reference_note
                  FROM recurring_bill_members
                  WHERE bill_id = \$1
                  ORDER BY person_id ASC
                  ''',
                  parameters: [change.entityId],
                );
                existing['members'] = mRes
                    .map(
                      (mr) => {
                        'person_id': mr[0].toString(),
                        'share_paisa': mr[1] as int? ?? 0,
                        'currency_code': mr[2]?.toString() ?? 'PKR',
                        'is_paid': mr[3] as bool? ?? false,
                        'paid_date': _formatDateValue(mr[4]),
                        'payment_method': mr[5]?.toString(),
                        'reference_note': mr[6]?.toString(),
                      },
                    )
                    .toList();
              }
            }

            // Soft-delete action
            if (change.action == 'delete' ||
                change.data['is_deleted'] == true) {
              if (existing != null) {
                if (existing['is_deleted'] == true) {
                  // Already deleted -- idempotent delete
                  stagedAccepted.add(
                    SyncAccepted(
                      entityId: change.entityId,
                      entityType: change.entityType,
                      newVersion: existing['version'] as int? ?? 1,
                      serverVersion: existing['server_version'] as int? ?? 0,
                    ),
                  );
                  continue;
                }

                final delRes = await session.execute(
                  '''
                  UPDATE $tableName
                  SET is_deleted = TRUE, version = version + 1
                  WHERE id = \$1 AND workspace_id = \$2
                  RETURNING version, server_version
                  ''',
                  parameters: [change.entityId, workspaceId],
                );
                final row = delRes.first;
                final newVer = row[0] as int;
                final newServerVer = row[1] as int;

                await _recordAuditLogDb(
                  session: session,
                  workspaceId: workspaceId,
                  entityType: change.entityType,
                  entityId: change.entityId,
                  action: 'DELETE',
                  actorId: actorId,
                  changes: {'is_deleted': true},
                  snapshot: Map<String, dynamic>.from(existing)
                    ..['is_deleted'] = true,
                  serverVersion: newServerVer,
                );

                stagedAccepted.add(
                  SyncAccepted(
                    entityId: change.entityId,
                    entityType: change.entityType,
                    newVersion: newVer,
                    serverVersion: newServerVer,
                  ),
                );

                stagedNotifications.add(
                  () => _notifyChange(
                    workspaceId,
                    change.entityType,
                    change.entityId,
                    'DELETE',
                    newServerVer,
                    actorId,
                  ),
                );
              } else {
                // Deleting non-existent record -- accept gracefully
                stagedAccepted.add(
                  SyncAccepted(
                    entityId: change.entityId,
                    entityType: change.entityType,
                    newVersion: 1,
                    serverVersion: 0,
                  ),
                );
              }
              continue;
            }

            // Idempotent retry
            if (existing != null && _isIdempotentRetry(change, existing)) {
              stagedAccepted.add(
                SyncAccepted(
                  entityId: change.entityId,
                  entityType: change.entityType,
                  newVersion: existing['version'] as int? ?? 1,
                  serverVersion: existing['server_version'] as int? ?? 1,
                ),
              );
              continue;
            }

            // Create new entity
            if (existing == null) {
              final valResult = _validate(change.entityType, change.data);
              if (!valResult.isValid) {
                final conflict = SyncConflict(
                  entityId: change.entityId,
                  entityType: change.entityType,
                  resolution: 'rejected',
                  serverState: {
                    'validation_errors': valResult.errors
                        .map((e) => e.toJson())
                        .toList(),
                  },
                  serverVersion: 0,
                );
                throw _BatchRollbackException(conflict);
              }

              final insertResult = await _insertEntityDb(
                session: session,
                tableName: tableName,
                entityType: change.entityType,
                entityId: change.entityId,
                workspaceId: workspaceId,
                actorId: actorId,
                data: change.data,
              );

              final newVer = insertResult['version'] as int;
              final newServerVer = insertResult['server_version'] as int;

              await _recordAuditLogDb(
                session: session,
                workspaceId: workspaceId,
                entityType: change.entityType,
                entityId: change.entityId,
                action: 'CREATE',
                actorId: actorId,
                changes: null,
                snapshot: Map<String, dynamic>.from(change.data)
                  ..['version'] = newVer
                  ..['server_version'] = newServerVer,
                serverVersion: newServerVer,
              );

              stagedAccepted.add(
                SyncAccepted(
                  entityId: change.entityId,
                  entityType: change.entityType,
                  newVersion: newVer,
                  serverVersion: newServerVer,
                ),
              );

              stagedNotifications.add(
                () => _notifyChange(
                  workspaceId,
                  change.entityType,
                  change.entityId,
                  'INSERT',
                  newServerVer,
                  actorId,
                ),
              );
              continue;
            }

            // Update existing entity (Optimistic concurrency + Conflict resolution)
            final currentServerVer = existing['server_version'] as int? ?? 1;
            final resolution = ConflictResolver.resolve(
              clientChange: change,
              serverState: existing,
              currentServerVersion: currentServerVer,
            );

            if (resolution.type == ResolutionType.accepted ||
                resolution.type == ResolutionType.merged) {
              final valResult = _validate(
                change.entityType,
                resolution.finalData,
              );
              if (!valResult.isValid) {
                final conflict = SyncConflict(
                  entityId: change.entityId,
                  entityType: change.entityType,
                  resolution: 'rejected',
                  serverState: {
                    'validation_errors': valResult.errors
                        .map((e) => e.toJson())
                        .toList(),
                  },
                  serverVersion: currentServerVer,
                );
                throw _BatchRollbackException(conflict);
              }

              final updateResult = await _updateEntityDb(
                session: session,
                tableName: tableName,
                entityType: change.entityType,
                entityId: change.entityId,
                workspaceId: workspaceId,
                data: resolution.finalData,
                expectedVersion: (existing['version'] as int? ?? 1) + 1,
              );

              final newVer = updateResult['version'] as int;
              final newServerVer = updateResult['server_version'] as int;

              await _recordAuditLogDb(
                session: session,
                workspaceId: workspaceId,
                entityType: change.entityType,
                entityId: change.entityId,
                action: 'UPDATE',
                actorId: actorId,
                changes: change.data,
                snapshot: Map<String, dynamic>.from(resolution.finalData)
                  ..['version'] = newVer
                  ..['server_version'] = newServerVer,
                serverVersion: newServerVer,
              );

              stagedAccepted.add(
                SyncAccepted(
                  entityId: change.entityId,
                  entityType: change.entityType,
                  newVersion: newVer,
                  serverVersion: newServerVer,
                ),
              );

              stagedNotifications.add(
                () => _notifyChange(
                  workspaceId,
                  change.entityType,
                  change.entityId,
                  'UPDATE',
                  newServerVer,
                  actorId,
                ),
              );
            } else {
              // Abort batch on conflict resolution failure
              final conflict = SyncConflict(
                entityId: change.entityId,
                entityType: change.entityType,
                resolution: resolution.type == ResolutionType.rejected
                    ? 'rejected'
                    : 'server_wins',
                serverState: existing,
                conflictFields: resolution.conflictFields,
                serverVersion: currentServerVer,
              );
              throw _BatchRollbackException(conflict);
            }
          }
        });
      } on _BatchRollbackException catch (e) {
        final failingId = e.conflict.entityId;
        final rolledBackIds = changes
            .where((c) => c.entityId != failingId)
            .map((c) => c.entityId)
            .toList();
        return SyncPushResponse(
          accepted: [],
          conflicts: [e.conflict],
          rolledBack: rolledBackIds,
        );
      } catch (e) {
        final classified = _classifyBatchException(e);
        // Log only safe diagnostics server-side (never credentials, tokens, SQL,
        // or raw financial payloads).
        // ignore: avoid_print
        print(
          '[ERROR] Sync push batch failed (workspace=$workspaceId, '
          'type=${e.runtimeType}, retryable=${classified.retryable})',
        );
        final failingChange = currentProcessingChange ?? changes.first;
        final conflict = SyncConflict(
          entityId: failingChange.entityId,
          entityType: failingChange.entityType,
          resolution: classified.retryable ? 'retryable' : 'rejected',
          serverState: {
            'error': classified.message,
            'retryable': classified.retryable,
          },
          serverVersion: 0,
        );
        final rolledBackIds = changes
            .where((c) => c.entityId != failingChange.entityId)
            .map((c) => c.entityId)
            .toList();
        return SyncPushResponse(
          accepted: [],
          conflicts: [conflict],
          rolledBack: rolledBackIds,
        );
      }

      // Transaction committed successfully; emit notifications
      for (final notify in stagedNotifications) {
        notify();
      }

      return SyncPushResponse(
        accepted: stagedAccepted,
        conflicts: [],
        rolledBack: [],
      );
    }

    // -------------------------------------------------------------
    // IN-MEMORY FALLBACK (when PostgreSQL daemon is offline)
    // -------------------------------------------------------------
    final stagedEntities = <String, Map<String, dynamic>>{};
    final stagedAuditLogs = <Map<String, dynamic>>[];
    final stagedNotifications = <void Function()>[];
    final stagedAccepted = <SyncAccepted>[];
    var tempVersion = _workspaceServerVersions[workspaceId] ?? 0;

    for (final change in changes) {
      change.data['id'] = change.entityId;
      change.data['workspace_id'] = workspaceId;

      final tableName = _syncTableNameOrNull(change.entityType)!;
      String entityKey = '${change.entityType}:${change.entityId}';
      const aliasesByTable = <String, List<String>>{
        'persons': ['person', 'persons'],
        'ledger_transactions': ['transaction', 'transactions', 'ledger_transactions'],
        'shared_expenses': ['shared_expense', 'shared_expenses'],
        'settlements': ['settlement', 'settlements'],
        'reminders': ['reminder', 'reminders'],
        'recurring_bills': ['recurring_bill', 'recurring_bills'],
        'category_budgets': ['budget', 'category_budget', 'category_budgets'],
      };
      for (final alias in aliasesByTable[tableName] ?? const <String>[]) {
        final candidateKey = '$alias:${change.entityId}';
        if (stagedEntities.containsKey(candidateKey) ||
            _inMemoryEntities.containsKey(candidateKey)) {
          entityKey = candidateKey;
          break;
        }
      }
      final existing =
          stagedEntities[entityKey] ?? _inMemoryEntities[entityKey];

      // Deletion action
      if (change.action == 'delete' || change.data['is_deleted'] == true) {
        tempVersion++;
        final deletedRecord = Map<String, dynamic>.from(
          existing ?? change.data,
        );
        deletedRecord['id'] = change.entityId;
        deletedRecord['workspace_id'] = workspaceId;
        deletedRecord['is_deleted'] = true;
        deletedRecord['version'] = (existing?['version'] as int? ?? 0) + 1;
        deletedRecord['server_version'] = tempVersion;
        deletedRecord['created_by'] = actorId;
        deletedRecord['updated_at'] = DateTime.now().toIso8601String();
        deletedRecord['entity_type'] = change.entityType;

        stagedEntities[entityKey] = deletedRecord;

        stagedAccepted.add(
          SyncAccepted(
            entityId: change.entityId,
            entityType: change.entityType,
            newVersion: deletedRecord['version'] as int,
            serverVersion: tempVersion,
          ),
        );

        stagedAuditLogs.add({
          'id':
              'audit-${_inMemoryAuditLog.length + stagedAuditLogs.length + 1}',
          'table_name': _tableNameFor(change.entityType),
          'entity_type': change.entityType,
          'record_id': change.entityId,
          'entity_id': change.entityId,
          'workspace_id': workspaceId,
          'action': 'DELETE',
          'old_data': existing,
          'changes': {'is_deleted': true},
          'new_data': deletedRecord,
          'snapshot': deletedRecord,
          'changed_by': actorId,
          'actor_id': actorId,
          'client_ip': '127.0.0.1',
          'actor_ip': '127.0.0.1',
          'server_version': tempVersion,
          'created_at': DateTime.now().toIso8601String(),
        });

        final finalVer = tempVersion;
        stagedNotifications.add(
          () => _notifyChange(
            workspaceId,
            change.entityType,
            change.entityId,
            'DELETE',
            finalVer,
            actorId,
          ),
        );
        continue;
      }

      // Idempotent retry
      if (existing != null && _isIdempotentRetry(change, existing)) {
        stagedAccepted.add(
          SyncAccepted(
            entityId: change.entityId,
            entityType: change.entityType,
            newVersion: existing['version'] as int? ?? 1,
            serverVersion: existing['server_version'] as int? ?? tempVersion,
          ),
        );
        continue;
      }

      if (existing == null) {
        final crossWsConflict = _validatePersonWorkspaceInMemory(
          workspaceId: workspaceId,
          change: change,
          stagedEntities: stagedEntities,
        );
        if (crossWsConflict != null) {
          final rolledBack = changes
              .where((c) => c.entityId != change.entityId)
              .map((c) => c.entityId)
              .toList();
          return SyncPushResponse(
            accepted: [],
            conflicts: [crossWsConflict],
            rolledBack: rolledBack,
          );
        }

        final valResult = _validate(change.entityType, change.data);
        if (!valResult.isValid) {
          final conflict = SyncConflict(
            entityId: change.entityId,
            entityType: change.entityType,
            resolution: 'rejected',
            serverState: {
              'validation_errors': valResult.errors
                  .map((e) => e.toJson())
                  .toList(),
            },
            serverVersion: 0,
          );
          final rolledBack = changes
              .where((c) => c.entityId != change.entityId)
              .map((c) => c.entityId)
              .toList();
          return SyncPushResponse(
            accepted: [],
            conflicts: [conflict],
            rolledBack: rolledBack,
          );
        }

        tempVersion++;
        final record = Map<String, dynamic>.from(change.data);
        record['id'] = change.entityId;
        record['workspace_id'] = workspaceId;
        record['version'] = 1;
        record['server_version'] = tempVersion;
        record['created_by'] = actorId;
        record['updated_at'] = DateTime.now().toIso8601String();
        record['entity_type'] = change.entityType;

        stagedEntities[entityKey] = record;

        stagedAccepted.add(
          SyncAccepted(
            entityId: change.entityId,
            entityType: change.entityType,
            newVersion: 1,
            serverVersion: tempVersion,
          ),
        );

        stagedAuditLogs.add({
          'id':
              'audit-${_inMemoryAuditLog.length + stagedAuditLogs.length + 1}',
          'table_name': _tableNameFor(change.entityType),
          'entity_type': change.entityType,
          'record_id': change.entityId,
          'entity_id': change.entityId,
          'workspace_id': workspaceId,
          'action': 'INSERT',
          'old_data': null,
          'changes': null,
          'new_data': record,
          'snapshot': record,
          'changed_by': actorId,
          'actor_id': actorId,
          'client_ip': '127.0.0.1',
          'actor_ip': '127.0.0.1',
          'server_version': tempVersion,
          'created_at': DateTime.now().toIso8601String(),
        });

        final finalVer = tempVersion;
        stagedNotifications.add(
          () => _notifyChange(
            workspaceId,
            change.entityType,
            change.entityId,
            'INSERT',
            finalVer,
            actorId,
          ),
        );
      } else {
        final currentServerVer = existing['server_version'] as int? ?? 1;
        final resolution = ConflictResolver.resolve(
          clientChange: change,
          serverState: existing,
          currentServerVersion: currentServerVer,
        );

        if (resolution.type == ResolutionType.accepted ||
            resolution.type == ResolutionType.merged) {
          final crossWsConflict = _validatePersonWorkspaceInMemory(
            workspaceId: workspaceId,
            change: change,
            stagedEntities: stagedEntities,
          );
          if (crossWsConflict != null) {
            final rolledBack = changes
                .where((c) => c.entityId != change.entityId)
                .map((c) => c.entityId)
                .toList();
            return SyncPushResponse(
              accepted: [],
              conflicts: [crossWsConflict],
              rolledBack: rolledBack,
            );
          }

          final valResult = _validate(change.entityType, resolution.finalData);
          if (!valResult.isValid) {
            final conflict = SyncConflict(
              entityId: change.entityId,
              entityType: change.entityType,
              resolution: 'rejected',
              serverState: {
                'validation_errors': valResult.errors
                    .map((e) => e.toJson())
                    .toList(),
              },
              serverVersion: currentServerVer,
            );
            final rolledBack = changes
                .where((c) => c.entityId != change.entityId)
                .map((c) => c.entityId)
                .toList();
            return SyncPushResponse(
              accepted: [],
              conflicts: [conflict],
              rolledBack: rolledBack,
            );
          }

          tempVersion++;
          final updated = Map<String, dynamic>.from(resolution.finalData);
          updated['server_version'] = tempVersion;
          updated['updated_at'] = DateTime.now().toIso8601String();
          updated['entity_type'] = change.entityType;

          stagedEntities[entityKey] = updated;

          stagedAccepted.add(
            SyncAccepted(
              entityId: change.entityId,
              entityType: change.entityType,
              newVersion: updated['version'] as int,
              serverVersion: tempVersion,
            ),
          );

          stagedAuditLogs.add({
            'id':
                'audit-${_inMemoryAuditLog.length + stagedAuditLogs.length + 1}',
            'table_name': _tableNameFor(change.entityType),
            'entity_type': change.entityType,
            'record_id': change.entityId,
            'entity_id': change.entityId,
            'workspace_id': workspaceId,
            'action': 'UPDATE',
            'old_data': existing,
            'changes': change.data,
            'new_data': updated,
            'snapshot': updated,
            'changed_by': actorId,
            'actor_id': actorId,
            'client_ip': '127.0.0.1',
            'actor_ip': '127.0.0.1',
            'server_version': tempVersion,
            'created_at': DateTime.now().toIso8601String(),
          });

          final finalVer = tempVersion;
          stagedNotifications.add(
            () => _notifyChange(
              workspaceId,
              change.entityType,
              change.entityId,
              'UPDATE',
              finalVer,
              actorId,
            ),
          );
        } else {
          // Abort entire in-memory batch on conflict resolution failure
          final conflict = SyncConflict(
            entityId: change.entityId,
            entityType: change.entityType,
            resolution: resolution.type == ResolutionType.rejected
                ? 'rejected'
                : 'server_wins',
            serverState: existing,
            conflictFields: resolution.conflictFields,
            serverVersion: currentServerVer,
          );
          final rolledBack = changes
              .where((c) => c.entityId != change.entityId)
              .map((c) => c.entityId)
              .toList();
          return SyncPushResponse(
            accepted: [],
            conflicts: [conflict],
            rolledBack: rolledBack,
          );
        }
      }
    }

    // All in-memory mutations succeeded: commit staged state
    _workspaceServerVersions[workspaceId] = tempVersion;
    _inMemoryEntities.addAll(stagedEntities);
    _inMemoryAuditLog.addAll(stagedAuditLogs);

    for (final notify in stagedNotifications) {
      notify();
    }

    return SyncPushResponse(
      accepted: stagedAccepted,
      conflicts: [],
      rolledBack: [],
    );
  }

  /// Insert entity and its child relations into PostgreSQL
  Future<Map<String, dynamic>> _insertEntityDb({
    required Session session,
    required String tableName,
    required String entityType,
    required String entityId,
    required String workspaceId,
    required String actorId,
    required Map<String, dynamic> data,
  }) async {
    switch (tableName) {
      case 'persons':
        final res = await session.execute(
          '''
          INSERT INTO persons (id, workspace_id, linked_user_id, name, phone, email, notes, is_deleted, created_by, version)
          VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, false, \$8, 1)
          RETURNING version, server_version
          ''',
          parameters: [
            entityId,
            workspaceId,
            _normalizeOptionalUuid(data['linked_user_id']),
            data['name'],
            data['phone'],
            data['email'],
            data['notes'],
            actorId,
          ],
        );
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'ledger_transactions':
        final res = await session.execute(
          '''
          INSERT INTO ledger_transactions (id, workspace_id, type, description, amount_paisa, currency_code, date, payment_method, status, category, related_transaction_id, notes, is_deleted, created_by, version)
          VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8, \$9, \$10, \$11, \$12, false, \$13, 1)
          RETURNING version, server_version
          ''',
          parameters: [
            entityId,
            workspaceId,
            data['type'],
            data['description'],
            data['amount_paisa'],
            data['currency_code'] ?? 'PKR',
            _parseDate(data['date']) ?? DateTime.now().toUtc(),
            data['payment_method'],
            data['status'] ?? 'confirmed',
            data['category'],
            _normalizeOptionalUuid(data['related_transaction_id']),
            data['notes'],
            actorId,
          ],
        );

        if (data['parties'] is List) {
          for (final p in data['parties'] as List) {
            if (p is Map) {
              await session.execute(
                '''
                INSERT INTO transaction_parties (transaction_id, person_id, role, amount_paisa, currency_code)
                VALUES (\$1, \$2, \$3, \$4, \$5)
                ON CONFLICT (transaction_id, person_id, role) DO UPDATE
                SET amount_paisa = EXCLUDED.amount_paisa, currency_code = EXCLUDED.currency_code
                ''',
                parameters: [
                  entityId,
                  p['person_id'],
                  p['role'],
                  p['amount_paisa'],
                  p['currency_code'] ?? 'PKR',
                ],
              );
            }
          }
        }
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'shared_expenses':
        final res = await session.execute(
          '''
          INSERT INTO shared_expenses (id, workspace_id, transaction_id, description, total_paisa, currency_code, split_method, date, is_deleted, created_by, version)
          VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8, false, \$9, 1)
          RETURNING version, server_version
          ''',
          parameters: [
            entityId,
            workspaceId,
            _normalizeOptionalUuid(data['transaction_id']),
            data['description'],
            data['total_paisa'],
            data['currency_code'] ?? 'PKR',
            data['split_method'] ?? 'equal',
            _parseDate(data['date']) ?? DateTime.now().toUtc(),
            actorId,
          ],
        );

        if (data['participants'] is List) {
          for (final p in data['participants'] as List) {
            if (p is Map) {
              await session.execute(
                '''
                INSERT INTO expense_participants (shared_expense_id, person_id, assigned_share_paisa, actual_contribution_paisa, currency_code)
                VALUES (\$1, \$2, \$3, \$4, \$5)
                ON CONFLICT (shared_expense_id, person_id) DO UPDATE
                SET assigned_share_paisa = EXCLUDED.assigned_share_paisa,
                    actual_contribution_paisa = EXCLUDED.actual_contribution_paisa,
                    currency_code = EXCLUDED.currency_code
                ''',
                parameters: [
                  entityId,
                  p['person_id'],
                  p['assigned_share_paisa'],
                  p['actual_contribution_paisa'] ?? 0,
                  p['currency_code'] ?? 'PKR',
                ],
              );
            }
          }
        }
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'settlements':
        final res = await session.execute(
          '''
          INSERT INTO settlements (id, workspace_id, from_person_id, to_person_id, amount_paisa, currency_code, is_deleted, created_by, version)
          VALUES (\$1, \$2, \$3, \$4, \$5, \$6, false, \$7, 1)
          RETURNING version, server_version
          ''',
          parameters: [
            entityId,
            workspaceId,
            data['from_person_id'],
            data['to_person_id'],
            data['amount_paisa'],
            data['currency_code'] ?? 'PKR',
            actorId,
          ],
        );
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'reminders':
        final res = await session.execute(
          '''
          INSERT INTO reminders (id, workspace_id, recipient_name, recipient_phone, amount_paisa, currency_code, reason, scheduled_date, interval_label, reference_id, status, is_deleted, created_by, version)
          VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8, \$9, \$10, \$11, false, \$12, 1)
          RETURNING version, server_version
          ''',
          parameters: [
            entityId,
            workspaceId,
            data['recipient_name'],
            data['recipient_phone'],
            data['amount_paisa'],
            data['currency_code'] ?? 'PKR',
            data['reason'] ?? '',
            _parseDate(data['scheduled_date']) ?? DateTime.now().toUtc(),
            data['interval_label'] ?? 'none',
            data['reference_id'] ?? entityId,
            data['status'] ?? 'scheduled',
            actorId,
          ],
        );
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'recurring_bills':
        final insertedCreatedAt =
            _parseDate(data['created_at']) ?? DateTime.now().toUtc();
        final res = await session.execute(
          '''
          INSERT INTO recurring_bills (id, workspace_id, title, category, total_paisa, currency_code, frequency, due_day, next_due_date, notes, is_deleted, created_by, created_at, version)
          VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8, \$9, \$10, false, \$11, \$12, 1)
          RETURNING version, server_version
          ''',
          parameters: [
            entityId,
            workspaceId,
            data['title'],
            data['category'],
            data['total_paisa'],
            data['currency_code'] ?? 'PKR',
            data['frequency'] ?? 'monthly',
            data['due_day'],
            _parseDateOnlyUtc(data['next_due_date']) ?? DateTime.now().toUtc(),
            data['notes'],
            actorId,
            insertedCreatedAt,
          ],
        );

        if (data['members'] is List) {
          for (final m in data['members'] as List) {
            if (m is Map) {
              await session.execute(
                '''
                INSERT INTO recurring_bill_members (bill_id, person_id, share_paisa, currency_code, is_paid, paid_date, payment_method, reference_note)
                VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8)
                ON CONFLICT (bill_id, person_id) DO UPDATE
                SET share_paisa = EXCLUDED.share_paisa,
                    currency_code = EXCLUDED.currency_code,
                    is_paid = EXCLUDED.is_paid,
                    paid_date = EXCLUDED.paid_date,
                    payment_method = EXCLUDED.payment_method,
                    reference_note = EXCLUDED.reference_note
                ''',
                parameters: [
                  entityId,
                  m['person_id'],
                  m['share_paisa'],
                  m['currency_code'] ?? 'PKR',
                  m['is_paid'] ?? false,
                  _parseDate(m['paid_date']),
                  m['payment_method'],
                  m['reference_note'],
                ],
              );
            }
          }
        }
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'category_budgets':
        final res = await session.execute(
          '''
          INSERT INTO category_budgets (id, workspace_id, category, month, year, limit_paisa, currency_code, alert_threshold, is_deleted, created_by, version)
          VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8, false, \$9, 1)
          RETURNING version, server_version
          ''',
          parameters: [
            entityId,
            workspaceId,
            data['category'],
            data['month'],
            data['year'],
            data['limit_paisa'],
            data['currency_code'] ?? 'PKR',
            data['alert_threshold'] ?? 0.80,
            actorId,
          ],
        );
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      default:
        throw ArgumentError('Unsupported table for insert: $tableName');
    }
  }

  /// Update existing entity in PostgreSQL
  Future<Map<String, dynamic>> _updateEntityDb({
    required Session session,
    required String tableName,
    required String entityType,
    required String entityId,
    required String workspaceId,
    required Map<String, dynamic> data,
    required int expectedVersion,
  }) async {
    switch (tableName) {
      case 'persons':
        final res = await session.execute(
          '''
          UPDATE persons
          SET name = \$1, phone = \$2, email = \$3, notes = \$4, linked_user_id = \$5, is_deleted = \$6, version = \$7
          WHERE id = \$8 AND workspace_id = \$9
          RETURNING version, server_version
          ''',
          parameters: [
            data['name'],
            data['phone'],
            data['email'],
            data['notes'],
            _normalizeOptionalUuid(data['linked_user_id']),
            data['is_deleted'] ?? false,
            expectedVersion,
            entityId,
            workspaceId,
          ],
        );
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'ledger_transactions':
        final res = await session.execute(
          '''
          UPDATE ledger_transactions
          SET type = \$1, description = \$2, amount_paisa = \$3, currency_code = \$4, date = \$5, payment_method = \$6, status = \$7, category = \$8, related_transaction_id = \$9, notes = \$10, is_deleted = \$11, version = \$12
          WHERE id = \$13 AND workspace_id = \$14
          RETURNING version, server_version
          ''',
          parameters: [
            data['type'],
            data['description'],
            data['amount_paisa'],
            data['currency_code'] ?? 'PKR',
            _parseDate(data['date']) ?? DateTime.now().toUtc(),
            data['payment_method'],
            data['status'] ?? 'confirmed',
            data['category'],
            _normalizeOptionalUuid(data['related_transaction_id']),
            data['notes'],
            data['is_deleted'] ?? false,
            expectedVersion,
            entityId,
            workspaceId,
          ],
        );

        if (data['parties'] is List) {
          await session.execute(
            'DELETE FROM transaction_parties WHERE transaction_id = \$1',
            parameters: [entityId],
          );
          for (final p in data['parties'] as List) {
            if (p is Map) {
              await session.execute(
                '''
                INSERT INTO transaction_parties (transaction_id, person_id, role, amount_paisa, currency_code)
                VALUES (\$1, \$2, \$3, \$4, \$5)
                ''',
                parameters: [
                  entityId,
                  p['person_id'],
                  p['role'],
                  p['amount_paisa'],
                  p['currency_code'] ?? 'PKR',
                ],
              );
            }
          }
        }
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'shared_expenses':
        final res = await session.execute(
          '''
          UPDATE shared_expenses
          SET transaction_id = \$1, description = \$2, total_paisa = \$3, currency_code = \$4, split_method = \$5, date = \$6, is_deleted = \$7, version = \$8
          WHERE id = \$9 AND workspace_id = \$10
          RETURNING version, server_version
          ''',
          parameters: [
            _normalizeOptionalUuid(data['transaction_id']),
            data['description'],
            data['total_paisa'],
            data['currency_code'] ?? 'PKR',
            data['split_method'] ?? 'equal',
            _parseDate(data['date']) ?? DateTime.now().toUtc(),
            data['is_deleted'] ?? false,
            expectedVersion,
            entityId,
            workspaceId,
          ],
        );

        if (data['participants'] is List) {
          await session.execute(
            'DELETE FROM expense_participants WHERE shared_expense_id = \$1',
            parameters: [entityId],
          );
          for (final p in data['participants'] as List) {
            if (p is Map) {
              await session.execute(
                '''
                INSERT INTO expense_participants (shared_expense_id, person_id, assigned_share_paisa, actual_contribution_paisa, currency_code)
                VALUES (\$1, \$2, \$3, \$4, \$5)
                ''',
                parameters: [
                  entityId,
                  p['person_id'],
                  p['assigned_share_paisa'],
                  p['actual_contribution_paisa'] ?? 0,
                  p['currency_code'] ?? 'PKR',
                ],
              );
            }
          }
        }
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'settlements':
        final res = await session.execute(
          '''
          UPDATE settlements
          SET from_person_id = \$1, to_person_id = \$2, amount_paisa = \$3, currency_code = \$4, is_deleted = \$5, version = \$6
          WHERE id = \$7 AND workspace_id = \$8
          RETURNING version, server_version
          ''',
          parameters: [
            data['from_person_id'],
            data['to_person_id'],
            data['amount_paisa'],
            data['currency_code'] ?? 'PKR',
            data['is_deleted'] ?? false,
            expectedVersion,
            entityId,
            workspaceId,
          ],
        );
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'reminders':
        final res = await session.execute(
          '''
          UPDATE reminders
          SET recipient_name = \$1, recipient_phone = \$2, amount_paisa = \$3, currency_code = \$4, reason = \$5, scheduled_date = \$6, interval_label = \$7, reference_id = \$8, status = \$9, is_deleted = \$10, version = \$11
          WHERE id = \$12 AND workspace_id = \$13
          RETURNING version, server_version
          ''',
          parameters: [
            data['recipient_name'],
            data['recipient_phone'],
            data['amount_paisa'],
            data['currency_code'] ?? 'PKR',
            data['reason'] ?? '',
            _parseDate(data['scheduled_date']) ?? DateTime.now().toUtc(),
            data['interval_label'] ?? 'none',
            data['reference_id'] ?? entityId,
            data['status'] ?? 'scheduled',
            data['is_deleted'] ?? false,
            expectedVersion,
            entityId,
            workspaceId,
          ],
        );
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'recurring_bills':
        final res = await session.execute(
          '''
          UPDATE recurring_bills
          SET title = \$1, category = \$2, total_paisa = \$3, currency_code = \$4, frequency = \$5, due_day = \$6, next_due_date = \$7, notes = \$8, is_deleted = \$9, version = \$10
          WHERE id = \$11 AND workspace_id = \$12
          RETURNING version, server_version
          ''',
          parameters: [
            data['title'],
            data['category'],
            data['total_paisa'],
            data['currency_code'] ?? 'PKR',
            data['frequency'] ?? 'monthly',
            data['due_day'],
            _parseDateOnlyUtc(data['next_due_date']) ?? DateTime.now().toUtc(),
            data['notes'],
            data['is_deleted'] ?? false,
            expectedVersion,
            entityId,
            workspaceId,
          ],
        );

        if (data['members'] is List) {
          await session.execute(
            'DELETE FROM recurring_bill_members WHERE bill_id = \$1',
            parameters: [entityId],
          );
          for (final m in data['members'] as List) {
            if (m is Map) {
              await session.execute(
                '''
                INSERT INTO recurring_bill_members (bill_id, person_id, share_paisa, currency_code, is_paid, paid_date, payment_method, reference_note)
                VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8)
                ON CONFLICT (bill_id, person_id) DO UPDATE
                SET share_paisa = EXCLUDED.share_paisa,
                    currency_code = EXCLUDED.currency_code,
                    is_paid = EXCLUDED.is_paid,
                    paid_date = EXCLUDED.paid_date,
                    payment_method = EXCLUDED.payment_method,
                    reference_note = EXCLUDED.reference_note
                ''',
                parameters: [
                  entityId,
                  m['person_id'],
                  m['share_paisa'],
                  m['currency_code'] ?? 'PKR',
                  m['is_paid'] ?? false,
                  _parseDate(m['paid_date']),
                  m['payment_method'],
                  m['reference_note'],
                ],
              );
            }
          }
        }
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      case 'category_budgets':
        final res = await session.execute(
          '''
          UPDATE category_budgets
          SET category = \$1, month = \$2, year = \$3, limit_paisa = \$4, currency_code = \$5, alert_threshold = \$6, is_deleted = \$7, version = \$8
          WHERE id = \$9 AND workspace_id = \$10
          RETURNING version, server_version
          ''',
          parameters: [
            data['category'],
            data['month'],
            data['year'],
            data['limit_paisa'],
            data['currency_code'] ?? 'PKR',
            data['alert_threshold'] ?? 0.80,
            data['is_deleted'] ?? false,
            expectedVersion,
            entityId,
            workspaceId,
          ],
        );
        return {
          'version': res.first[0] as int,
          'server_version': res.first[1] as int,
        };

      default:
        throw ArgumentError('Unsupported table for update: $tableName');
    }
  }

  /// Record immutable audit log entry in PostgreSQL
  Future<void> _recordAuditLogDb({
    required Session session,
    required String workspaceId,
    required String entityType,
    required String entityId,
    required String action,
    required String actorId,
    Map<String, dynamic>? changes,
    required Map<String, dynamic> snapshot,
    required int serverVersion,
  }) async {
    // Audit log table requires valid actor UUID referencing users(id)
    if (!Validator.isValidUuid(actorId)) return;

    await session.execute(
      '''
      INSERT INTO audit_log (entity_type, entity_id, workspace_id, action, actor_id, changes, snapshot, server_version)
      VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8)
      ''',
      parameters: [
        entityType,
        entityId,
        workspaceId,
        action,
        actorId,
        changes != null ? jsonEncode(changes) : null,
        jsonEncode(snapshot),
        serverVersion,
      ],
    );
  }

  DateTime? _parseDate(dynamic val) {
    if (val == null) return null;
    if (val is DateTime) return val;
    final s = val.toString().trim();
    if (s.isEmpty) return null;
    final dateOnly = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
    if (dateOnly != null) {
      return DateTime.utc(
        int.parse(dateOnly.group(1)!),
        int.parse(dateOnly.group(2)!),
        int.parse(dateOnly.group(3)!),
      );
    }
    return DateTime.tryParse(s);
  }

  DateTime? _parseDateOnlyUtc(dynamic val) {
    if (val == null) return null;
    if (val is DateTime) {
      if (!val.isUtc &&
          val.hour == 0 &&
          val.minute == 0 &&
          val.second == 0 &&
          val.millisecond == 0 &&
          val.microsecond == 0) {
        return DateTime.utc(val.year, val.month, val.day);
      }
      final utc = val.toUtc();
      return DateTime.utc(utc.year, utc.month, utc.day);
    }
    final s = val.toString().trim();
    if (s.isEmpty) return null;
    // Preserve literal calendar date for YYYY-MM-DD and midnight ISO strings
    // with explicit offsets (e.g. '2026-12-05T00:00:00+05:00') so timezone
    // conversions east of UTC do not shift the calendar day backward.
    final literalMidnight = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})(?:[T ]00:00:00(?:\.0+)?(?:Z|[+-]\d{2}:?\d{2})?)?$',
    ).firstMatch(s);
    if (literalMidnight != null) {
      return DateTime.utc(
        int.parse(literalMidnight.group(1)!),
        int.parse(literalMidnight.group(2)!),
        int.parse(literalMidnight.group(3)!),
      );
    }
    final parsed = _parseDate(val);
    if (parsed == null) return null;
    final utc = parsed.toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day);
  }

  String? _formatDateValue(dynamic val) {
    if (val == null) return null;
    if (val is DateTime) return val.toUtc().toIso8601String();
    final parsed = _parseDate(val);
    return parsed != null ? parsed.toUtc().toIso8601String() : val.toString();
  }

  String? _normalizeOptionalUuid(dynamic val) {
    if (val == null) return null;
    final s = val.toString().trim();
    if (s.isEmpty) return null;
    return Validator.isValidUuid(s) ? s : null;
  }

  String _pluralKey(String entityType) {
    switch (entityType) {
      case 'person':
      case 'persons':
        return 'persons';
      case 'transaction':
      case 'transactions':
        return 'transactions';
      case 'shared_expense':
      case 'shared_expenses':
        return 'shared_expenses';
      case 'settlement':
      case 'settlements':
        return 'settlements';
      case 'reminder':
      case 'reminders':
        return 'reminders';
      case 'recurring_bill':
      case 'recurring_bills':
        return 'recurring_bills';
      case 'budget':
      case 'category_budget':
      case 'category_budgets':
        return 'category_budgets';
      default:
        return entityType.endsWith('s') ? entityType : '${entityType}s';
    }
  }

  /// Emits a workspace-scoped realtime change event after a write commits.
  /// No-op if the stream has already been closed during shutdown.
  void notifyEntityChange({
    required String workspaceId,
    required String entityType,
    required String entityId,
    required String action,
    required int serverVersion,
    required String actorId,
  }) {
    _notifyChange(
      workspaceId,
      entityType,
      entityId,
      action,
      serverVersion,
      actorId,
    );
  }

  void _notifyChange(
    String workspaceId,
    String entityType,
    String entityId,
    String action,
    int serverVersion,
    String actorId,
  ) {
    if (_changeStreamController.isClosed) return;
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

  static String? _syncTableNameOrNull(String entityType) {
    switch (entityType.trim()) {
      case 'person':
      case 'persons':
        return 'persons';
      case 'transaction':
      case 'transactions':
      case 'ledger_transactions':
        return 'ledger_transactions';
      case 'shared_expense':
      case 'shared_expenses':
        return 'shared_expenses';
      case 'settlement':
      case 'settlements':
        return 'settlements';
      case 'reminder':
      case 'reminders':
        return 'reminders';
      case 'recurring_bill':
      case 'recurring_bills':
        return 'recurring_bills';
      case 'budget':
      case 'category_budget':
      case 'category_budgets':
        return 'category_budgets';
      default:
        return null;
    }
  }

  String _tableNameFor(String entityType) {
    final syncTable = _syncTableNameOrNull(entityType);
    if (syncTable != null) return syncTable;
    switch (entityType.trim()) {
      case 'workspace':
      case 'workspaces':
        return 'workspaces';
      case 'invitation':
      case 'invitations':
      case 'workspace_invitation':
      case 'workspace_invitations':
        return 'workspace_invitations';
      case 'membership':
      case 'memberships':
      case 'workspace_membership':
      case 'workspace_memberships':
      case 'member':
      case 'members':
        return 'workspace_memberships';
      case 'session':
      case 'sessions':
        return 'sessions';
      default:
        final trimmed = entityType.trim();
        return trimmed.isEmpty ? 'unknown' : trimmed;
    }
  }

  ValidationResult _validate(String entityType, Map<String, dynamic> data) {
    switch (_syncTableNameOrNull(entityType)) {
      case 'persons':
        return EntityValidators.validatePerson(data);
      case 'ledger_transactions':
        return EntityValidators.validateTransaction(data);
      case 'shared_expenses':
        return EntityValidators.validateSharedExpense(data);
      case 'settlements':
        return EntityValidators.validateSettlement(data);
      case 'reminders':
        return EntityValidators.validateReminder(data);
      case 'recurring_bills':
        return EntityValidators.validateRecurringBill(data);
      case 'category_budgets':
        return EntityValidators.validateCategoryBudget(data);
      default:
        final result = ValidationResult();
        result.addError(
          'entity_type',
          'unsupported or unknown entity_type',
          entityType,
        );
        return result;
    }
  }

  /// In-memory validation to reject cross-workspace person references
  SyncConflict? _validatePersonWorkspaceInMemory({
    required String workspaceId,
    required SyncChange change,
    required Map<String, Map<String, dynamic>> stagedEntities,
  }) {
    if (change.action == 'delete' || change.data['is_deleted'] == true) {
      return null;
    }

    final data = change.data;
    final tableName = _syncTableNameOrNull(change.entityType);

    // Check if attempting to move an existing person across workspaces
    if (tableName == 'persons') {
      final existingKey = 'person:${change.entityId}';
      final existingKeyPlural = 'persons:${change.entityId}';
      final existing =
          stagedEntities[existingKey] ??
          stagedEntities[existingKeyPlural] ??
          _inMemoryEntities[existingKey] ??
          _inMemoryEntities[existingKeyPlural];
      if (existing != null) {
        final existingWs = existing['workspace_id']?.toString();
        if (existingWs != null &&
            existingWs.isNotEmpty &&
            existingWs != workspaceId) {
          return SyncConflict(
            entityId: change.entityId,
            entityType: change.entityType,
            resolution: 'rejected',
            serverState: {
              'error':
                  'Cross-workspace person transfer rejected: person belongs to workspace $existingWs',
            },
            serverVersion: 0,
          );
        }
      }
      return null;
    }

    final personIdsToCheck = <String>[];

    if (tableName == 'ledger_transactions') {
      final parties = data['parties'];
      if (parties is List) {
        for (final p in parties) {
          if (p is Map && p['person_id'] != null) {
            personIdsToCheck.add(p['person_id'].toString());
          }
        }
      }
    } else if (tableName == 'shared_expenses') {
      final participants = data['participants'];
      if (participants is List) {
        for (final p in participants) {
          if (p is Map && p['person_id'] != null) {
            personIdsToCheck.add(p['person_id'].toString());
          }
        }
      }
    } else if (tableName == 'recurring_bills') {
      final members = data['members'];
      if (members is List) {
        for (final m in members) {
          if (m is Map && m['person_id'] != null) {
            personIdsToCheck.add(m['person_id'].toString());
          }
        }
      }
    } else if (tableName == 'settlements') {
      if (data['from_person_id'] != null) {
        personIdsToCheck.add(data['from_person_id'].toString());
      }
      if (data['to_person_id'] != null) {
        personIdsToCheck.add(data['to_person_id'].toString());
      }
    }

    for (final personId in personIdsToCheck) {
      final person =
          stagedEntities['person:$personId'] ??
          stagedEntities['persons:$personId'] ??
          _inMemoryEntities['person:$personId'] ??
          _inMemoryEntities['persons:$personId'];

      if (person != null) {
        final pWs = person['workspace_id']?.toString();
        if (pWs != null && pWs.isNotEmpty && pWs != workspaceId) {
          return SyncConflict(
            entityId: change.entityId,
            entityType: change.entityType,
            resolution: 'rejected',
            serverState: {
              'error':
                  'Cross-workspace person reference rejected: person $personId (workspace $pWs) does not belong to workspace $workspaceId',
            },
            serverVersion: 0,
          );
        }
      }
    }

    return null;
  }

  void dispose() {
    if (!_changeStreamController.isClosed) {
      _changeStreamController.close();
    }
  }
}
