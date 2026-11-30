import 'package:hive/hive.dart';
import 'dart:convert';
import 'dart:developer' as developer;
import '../../core/domain/entities.dart';
import '../../core/sync/recurring_bill_sync_wire_adapter.dart';
import '../../core/sync/transaction_sync_wire_adapter.dart';
import '../../domain/repositories/repositories.dart';
import '../../features/reminders/reminder_model.dart';
import '../../features/shared_expenses/shared_expense_models.dart';
import '../../features/budgeting/budget_models.dart';

class HivePersonRepository implements IPersonRepository {
  HivePersonRepository(this.box);
  final Box<String> box;
  @override
  Future<List<Person>> getAll() async =>
      box.values.map((s) => Person.fromJson(_decode(s))).toList();
  @override
  Future<Person?> getById(String id) async {
    final s = box.get(id);
    return s == null ? null : Person.fromJson(_decode(s));
  }

  @override
  Future<void> save(Person person) async =>
      box.put(person.id, _encode(person.toJson()));
  @override
  Future<void> delete(String id) async => box.delete(id);
}

class HiveTransactionRepository implements ITransactionRepository {
  HiveTransactionRepository(this.box);
  final Box<String> box;
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async {
    final list = <LedgerTransaction>[];
    for (final s in box.values) {
      try {
        final decoded = _decode(s);
        final tx = TransactionSyncWireAdapter.isWirePayload(decoded)
            ? TransactionSyncWireAdapter.wireToLocal(decoded)
            : LedgerTransaction.fromJson(decoded);
        if (workspaceId == null || tx.workspaceId == workspaceId) {
          list.add(tx);
        }
      } catch (_) {
        // Skip malformed records defensively so startup is never blocked
      }
    }
    return list..sort((a, b) => b.date.compareTo(a.date));
  }

  @override
  Future<LedgerTransaction?> getById(String id) async {
    final s = box.get(id);
    if (s == null) return null;
    try {
      final decoded = _decode(s);
      return TransactionSyncWireAdapter.isWirePayload(decoded)
          ? TransactionSyncWireAdapter.wireToLocal(decoded)
          : LedgerTransaction.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(LedgerTransaction transaction) async =>
      box.put(transaction.id, _encode(transaction.toJson()));

  @override
  Future<void> delete(String id) async => box.delete(id);
}

class HiveWorkspaceRepository implements IWorkspaceRepository {
  HiveWorkspaceRepository(this.box);
  final Box<String> box;
  @override
  Future<List<Workspace>> getAll() async =>
      box.values.map((s) => Workspace.fromJson(_decode(s))).toList();
  @override
  Future<Workspace?> getById(String id) async {
    final s = box.get(id);
    return s == null ? null : Workspace.fromJson(_decode(s));
  }

  @override
  Future<void> save(Workspace workspace) async =>
      box.put(workspace.id, _encode(workspace.toJson()));
  @override
  Future<void> delete(String id) async => box.delete(id);
}

class HiveSharedExpenseRepository implements ISharedExpenseRepository {
  HiveSharedExpenseRepository(this.box);
  final Box<String> box;
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async => box.values
      .map((s) => SharedExpense.fromJson(_decode(s)))
      .where((e) => workspaceId == null || e.workspaceId == workspaceId)
      .toList();
  @override
  Future<void> save(SharedExpense expense) async =>
      box.put(expense.id, _encode(expense.toJson()));
  @override
  Future<void> delete(String id) async => box.delete(id);
}

class HiveSettlementRepository implements ISettlementRepository {
  HiveSettlementRepository(this.box);
  final Box<String> box;
  @override
  Future<List<Settlement>> getAll() async =>
      box.values.map((s) => Settlement.fromJson(_decode(s))).toList();
  @override
  Future<void> save(Settlement settlement) async =>
      box.put(settlement.id, _encode(settlement.toJson()));
  @override
  Future<void> delete(String id) async => box.delete(id);
}

class HiveReminderRepository implements IReminderRepository {
  HiveReminderRepository(this.box);
  final Box<String> box;

  @override
  Future<List<ScheduledReminder>> getAll() async => box.values
      .map((s) => ScheduledReminder.fromJson(_decode(s)))
      .toList()
    ..sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));

  @override
  Future<List<ScheduledReminder>> getPendingReminders() async {
    final all = await getAll();
    return all.where((r) => r.status == ReminderStatus.scheduled).toList();
  }

  @override
  Future<void> save(ScheduledReminder reminder) async =>
      box.put(reminder.id, _encode(reminder.toJson()));

  @override
  Future<void> delete(String id) async => box.delete(id);
}

typedef CorruptRecordCallback = void Function(
  String recordId,
  Object error,
  StackTrace stackTrace,
);

class HiveRecurringBillRepository implements IRecurringBillRepository {
  HiveRecurringBillRepository(this.box, {this.onCorruptRecord});
  final Box<String> box;
  final CorruptRecordCallback? onCorruptRecord;

  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async {
    final list = <RecurringBill>[];
    for (final key in box.keys) {
      final raw = box.get(key);
      if (raw == null) continue;
      try {
        final decoded = _decode(raw);
        final bill = RecurringBillSyncWireAdapter.wireToLocal(decoded);
        if (workspaceId == null || bill.workspaceId == workspaceId) {
          list.add(bill);
        }
      } catch (e, st) {
        final recordId = key.toString();
        developer.log(
          'Corrupt or unreadable recurring bill record "$recordId": $e',
          name: 'HiveRecurringBillRepository',
          error: e,
          stackTrace: st,
        );
        onCorruptRecord?.call(recordId, e, st);
      }
    }
    return list..sort((a, b) => a.nextDueDate.compareTo(b.nextDueDate));
  }

  @override
  Future<RecurringBill?> getById(String id) async {
    final raw = box.get(id);
    if (raw == null) return null;
    try {
      final decoded = _decode(raw);
      return RecurringBillSyncWireAdapter.wireToLocal(decoded);
    } catch (e, st) {
      developer.log(
        'Corrupt or unreadable recurring bill record "$id": $e',
        name: 'HiveRecurringBillRepository',
        error: e,
        stackTrace: st,
      );
      onCorruptRecord?.call(id, e, st);
      return null;
    }
  }

  @override
  Future<void> save(RecurringBill bill) async =>
      box.put(bill.id, _encode(bill.toJson()));

  @override
  Future<void> delete(String id) async => box.delete(id);

  /// Normalizes and applies pulled recurring-bill payloads into [box].
  ///
  /// Deletes tombstoned entries, normalizes server wire or legacy payloads into
  /// canonical local format without double conversion, and reports corrupt
  /// payloads via [onCorruptRecord] without overwriting valid local data.
  static Future<void> applyPulledEntities(
    Box<String> box,
    List<Map<String, dynamic>> entities, {
    Set<String> skipEntityIds = const {},
    CorruptRecordCallback? onCorruptRecord,
  }) async {
    for (final item in entities) {
      final id = item['id']?.toString().trim();
      if (id == null || id.isEmpty) {
        final err = const FormatException('Pulled recurring bill missing id.');
        developer.log(
          'Skipping pulled recurring bill with missing id',
          name: 'HiveRecurringBillRepository',
          error: err,
        );
        onCorruptRecord?.call('<missing-id>', err, StackTrace.current);
        continue;
      }

      if (skipEntityIds.contains(id)) {
        continue;
      }

      if (item['is_deleted'] == true) {
        await box.delete(id);
        continue;
      }

      try {
        final localJson = RecurringBillSyncWireAdapter.wireToLocalJson(item);
        await box.put(id, jsonEncode(localJson));
      } catch (e, st) {
        developer.log(
          'Failed to normalize pulled recurring bill "$id": $e',
          name: 'HiveRecurringBillRepository',
          error: e,
          stackTrace: st,
        );
        onCorruptRecord?.call(id, e, st);
      }
    }
  }

  /// Updates persisted `version` and `syncedVersion` on locally stored
  /// recurring bills after the server accepts outbound mutations.
  static Future<void> applyAcceptedVersions(
    Box<String> box,
    List<Map<String, dynamic>> acceptedEntities,
  ) async {
    for (final item in acceptedEntities) {
      final id = item['entity_id']?.toString().trim();
      final newVer = item['new_version'];
      if (id == null || id.isEmpty || newVer is! int || newVer < 1) {
        continue;
      }
      final raw = box.get(id);
      if (raw == null) continue;
      try {
        final decoded = _decode(raw);
        final bill = RecurringBillSyncWireAdapter.wireToLocal(decoded);
        final nextSyncedVer =
            (bill.syncedVersion != null && bill.syncedVersion! > newVer)
                ? bill.syncedVersion!
                : newVer;
        final nextVersion =
            bill.version > nextSyncedVer ? bill.version : nextSyncedVer;
        final updated = bill.copyWith(
          version: nextVersion,
          syncedVersion: nextSyncedVer,
        );
        await box.put(id, _encode(updated.toJson()));
      } catch (_) {
        // Leave corrupted entry untouched; read path logs corruption
      }
    }
  }
}

class HiveBudgetRepository implements IBudgetRepository {
  HiveBudgetRepository(this.box);
  final Box<String> box;

  @override
  Future<List<CategoryBudget>> getAll({
    String? workspaceId,
    int? month,
    int? year,
  }) async {
    return box.values
        .map((s) => CategoryBudget.fromJson(_decode(s)))
        .where((b) {
          if (workspaceId != null &&
              workspaceId != 'all' &&
              b.workspaceId != null &&
              b.workspaceId != workspaceId) {
            return false;
          }
          if (month != null && b.month != month) return false;
          if (year != null && b.year != year) return false;
          return true;
        })
        .toList();
  }

  @override
  Future<CategoryBudget?> getById(String id) async {
    final s = box.get(id);
    return s == null ? null : CategoryBudget.fromJson(_decode(s));
  }

  @override
  Future<void> save(CategoryBudget budget) async =>
      box.put(budget.id, _encode(budget.toJson()));

  @override
  Future<void> delete(String id) async => box.delete(id);
}

Map<String, dynamic> _decode(String value) {
  final decoded = jsonDecode(value);
  return Map<String, dynamic>.from(decoded as Map);
}

String _encode(Map<String, Object?> json) => jsonEncode(json);

