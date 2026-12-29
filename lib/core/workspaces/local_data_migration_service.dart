import 'dart:convert';
import 'package:uuid/uuid.dart';
import '../../domain/repositories/repositories.dart';
import '../security/encryption_service.dart';
import '../sync/sync_models.dart';
import '../sync/sync_queue.dart';
import 'active_workspace_controller.dart';

/// Secure-storage key recording explicit owner decisions (`keep_local` vs
/// `imported`) for local-only non-demo records per `(accountId, workspaceId)`.
const String kLocalImportDecisionKey = 'udharbook_local_import_decisions_v1';

/// Summary of un-assigned non-demo local records eligible for optional import
/// into a selected cloud workspace.
class LocalDataImportSummary {
  final int peopleCount;
  final int transactionsCount;
  final int sharedExpensesCount;
  final int settlementsCount;
  final int remindersCount;
  final int recurringBillsCount;
  final int budgetsCount;
  final int anonymousQueueOpsCount;

  const LocalDataImportSummary({
    this.peopleCount = 0,
    this.transactionsCount = 0,
    this.sharedExpensesCount = 0,
    this.settlementsCount = 0,
    this.remindersCount = 0,
    this.recurringBillsCount = 0,
    this.budgetsCount = 0,
    this.anonymousQueueOpsCount = 0,
  });

  int get totalRecords =>
      peopleCount +
      transactionsCount +
      sharedExpensesCount +
      settlementsCount +
      remindersCount +
      recurringBillsCount +
      budgetsCount;

  bool get hasEligibleRecords => totalRecords > 0;
}

/// Result of an explicit owner-confirmed import into a cloud workspace.
class LocalDataImportResult {
  final bool success;
  final int enqueuedCount;
  final int skippedAlreadyImported;
  final String? errorMessage;

  const LocalDataImportResult({
    required this.success,
    this.enqueuedCount = 0,
    this.skippedAlreadyImported = 0,
    this.errorMessage,
  });
}

abstract class ILocalImportDecisionStore {
  Future<Set<String>> readDismissedKeys();
  Future<void> markDismissed(String key);
  Future<Set<String>> readImportedIds(String accountId, String workspaceId);
  Future<void> addImportedIds(
    String accountId,
    String workspaceId,
    Iterable<String> entityKeys,
  );
}

class InMemoryLocalImportDecisionStore implements ILocalImportDecisionStore {
  final Set<String> _dismissed = {};
  final Map<String, Set<String>> _imported = {};

  @override
  Future<Set<String>> readDismissedKeys() async => Set.from(_dismissed);

  @override
  Future<void> markDismissed(String key) async {
    _dismissed.add(key);
  }

  @override
  Future<Set<String>> readImportedIds(
    String accountId,
    String workspaceId,
  ) async =>
      Set.from(_imported['$accountId::$workspaceId'] ?? const {});

  @override
  Future<void> addImportedIds(
    String accountId,
    String workspaceId,
    Iterable<String> entityKeys,
  ) async {
    _imported.putIfAbsent('$accountId::$workspaceId', () => {}).addAll(entityKeys);
  }
}

class SecureLocalImportDecisionStore implements ILocalImportDecisionStore {
  final SecureKeyStore keyStore;
  final String storageKey;

  const SecureLocalImportDecisionStore({
    required this.keyStore,
    this.storageKey = kLocalImportDecisionKey,
  });

  Future<Map<String, dynamic>> _readDoc() async {
    try {
      final raw = await keyStore.read(storageKey);
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeDoc(Map<String, dynamic> doc) async {
    await keyStore.write(storageKey, jsonEncode(doc));
  }

  @override
  Future<Set<String>> readDismissedKeys() async {
    final doc = await _readDoc();
    final raw = doc['dismissed'];
    if (raw is List) {
      return raw.whereType<String>().toSet();
    }
    return {};
  }

  @override
  Future<void> markDismissed(String key) async {
    final doc = await _readDoc();
    final dismissed = (doc['dismissed'] is List)
        ? (doc['dismissed'] as List).whereType<String>().toSet()
        : <String>{};
    dismissed.add(key);
    doc['dismissed'] = dismissed.toList()..sort();
    await _writeDoc(doc);
  }

  @override
  Future<Set<String>> readImportedIds(
    String accountId,
    String workspaceId,
  ) async {
    final doc = await _readDoc();
    final importedMap = doc['imported'];
    if (importedMap is Map) {
      final raw = importedMap['$accountId::$workspaceId'];
      if (raw is List) {
        return raw.whereType<String>().toSet();
      }
    }
    return {};
  }

  @override
  Future<void> addImportedIds(
    String accountId,
    String workspaceId,
    Iterable<String> entityKeys,
  ) async {
    final doc = await _readDoc();
    final importedMap = (doc['imported'] is Map)
        ? Map<String, dynamic>.from(doc['imported'] as Map)
        : <String, dynamic>{};
    final mapKey = '$accountId::$workspaceId';
    final existing = (importedMap[mapKey] is List)
        ? (importedMap[mapKey] as List).whereType<String>().toSet()
        : <String>{};
    existing.addAll(entityKeys);
    importedMap[mapKey] = existing.toList()..sort();
    doc['imported'] = importedMap;
    await _writeDoc(doc);
  }
}

/// Preserves local-only non-demo financial records during cloud sign-in and
/// performs explicit, idempotent, recoverable import ONLY when authorized by
/// the owner.
///
/// Guarantees:
/// - NEVER uploads `isDemo == true` seed records.
/// - NEVER silently reassigns or uploads local-only records on login.
/// - NEVER mutates or uploads anonymous pending sync operations automatically.
/// - Rejects placeholder workspace IDs (`'default-workspace'`, etc.).
/// - Tracks imported `(entityType:entityId)` keys so repeated runs are safe
///   and idempotent.
class LocalDataMigrationService {
  final IPersonRepository peopleRepo;
  final ITransactionRepository transactionsRepo;
  final ISharedExpenseRepository expensesRepo;
  final ISettlementRepository settlementsRepo;
  final IReminderRepository remindersRepo;
  final IRecurringBillRepository recurringBillsRepo;
  final IBudgetRepository budgetsRepo;
  final ISyncQueue syncQueue;
  final ILocalImportDecisionStore decisionStore;

  LocalDataMigrationService({
    required this.peopleRepo,
    required this.transactionsRepo,
    required this.expensesRepo,
    required this.settlementsRepo,
    required this.remindersRepo,
    required this.recurringBillsRepo,
    required this.budgetsRepo,
    required this.syncQueue,
    ILocalImportDecisionStore? decisionStore,
  }) : decisionStore = decisionStore ?? InMemoryLocalImportDecisionStore();

  static bool _isLocalOnlyWorkspace(String? workspaceId) =>
      WorkspaceIdValidator.isPlaceholder(workspaceId);

  Future<bool> isPromptDismissed({
    required String accountId,
    required String targetWorkspaceId,
  }) async {
    final dismissed = await decisionStore.readDismissedKeys();
    return dismissed.contains('$accountId::$targetWorkspaceId');
  }

  Future<void> keepLocal({
    required String accountId,
    required String targetWorkspaceId,
  }) async {
    await decisionStore.markDismissed('$accountId::$targetWorkspaceId');
  }

  /// Counts eligible non-demo local-only records that have not yet been
  /// imported into [targetWorkspaceId] for [accountId].
  Future<LocalDataImportSummary> inspectEligibleLocalData({
    required String accountId,
    required String targetWorkspaceId,
  }) async {
    if (!WorkspaceIdValidator.isValidUuid(targetWorkspaceId)) {
      return const LocalDataImportSummary();
    }
    final imported = await decisionStore.readImportedIds(
      accountId,
      targetWorkspaceId,
    );

    final people = (await peopleRepo.getAll())
        .where((p) => !p.isDemo && !imported.contains('person:${p.id}'))
        .length;
    final txs = (await transactionsRepo.getAll())
        .where(
          (t) =>
              !t.isDemo &&
              _isLocalOnlyWorkspace(t.workspaceId) &&
              !imported.contains('transaction:${t.id}'),
        )
        .length;
    final exps = (await expensesRepo.getAll())
        .where(
          (e) =>
              !e.isDemo &&
              _isLocalOnlyWorkspace(e.workspaceId) &&
              !imported.contains('shared_expense:${e.id}'),
        )
        .length;
    final sets = (await settlementsRepo.getAll())
        .where(
          (s) =>
              !s.isDemo &&
              _isLocalOnlyWorkspace(s.workspaceId) &&
              !imported.contains('settlement:${s.id}'),
        )
        .length;
    final rems = (await remindersRepo.getAll())
        .where(
          (r) =>
              _isLocalOnlyWorkspace(r.workspaceId) &&
              !imported.contains('reminder:${r.id}'),
        )
        .length;
    final bills = (await recurringBillsRepo.getAll())
        .where(
          (b) =>
              !b.isDemo &&
              _isLocalOnlyWorkspace(b.workspaceId) &&
              !imported.contains('recurring_bill:${b.id}'),
        )
        .length;
    final budgets = (await budgetsRepo.getAll())
        .where(
          (b) =>
              !b.isDemo &&
              _isLocalOnlyWorkspace(b.workspaceId) &&
              !imported.contains('category_budget:${b.id}'),
        )
        .length;

    final queuedOps = await syncQueue.peekBatch(limit: 10000);
    final anonOps = queuedOps
        .where(
          (op) =>
              op.userId == null ||
              op.userId!.trim().isEmpty ||
              WorkspaceIdValidator.isPlaceholder(op.workspaceId),
        )
        .length;

    return LocalDataImportSummary(
      peopleCount: people,
      transactionsCount: txs,
      sharedExpensesCount: exps,
      settlementsCount: sets,
      remindersCount: rems,
      recurringBillsCount: bills,
      budgetsCount: budgets,
      anonymousQueueOpsCount: anonOps,
    );
  }

  /// Explicitly enqueues idempotent upsert operations for non-demo local-only
  /// records into [targetWorkspaceId] without deleting local originals.
  ///
  /// Dependency order: `person` -> `transaction` -> `shared_expense` ->
  /// `settlement` -> `recurring_bill` -> `category_budget` -> `reminder`.
  Future<LocalDataImportResult> importToCloudWorkspace({
    required String accountId,
    required String targetWorkspaceId,
  }) async {
    final trimmedAcct = accountId.trim();
    final trimmedWs = targetWorkspaceId.trim();
    if (trimmedAcct.isEmpty || !WorkspaceIdValidator.isValidUuid(trimmedWs)) {
      return const LocalDataImportResult(
        success: false,
        errorMessage: 'A valid authenticated cloud workspace UUID is required.',
      );
    }

    try {
      final imported = await decisionStore.readImportedIds(
        trimmedAcct,
        trimmedWs,
      );
      final newlyImportedKeys = <String>[];
      var skipped = 0;
      var baseTs = DateTime.now().toUtc();
      DateTime nextTs() {
        baseTs = baseTs.add(const Duration(microseconds: 1));
        return baseTs;
      }

      const uuid = Uuid();
      final opsToEnqueue = <PendingSyncOperation>[];

      void queueIfNeeded({
        required String entityType,
        required String entityId,
        required Map<String, dynamic> snapshot,
      }) {
        final key = '$entityType:$entityId';
        if (imported.contains(key)) {
          skipped++;
          return;
        }
        opsToEnqueue.add(
          PendingSyncOperation(
            id: uuid.v4(),
            entityType: entityType,
            entityId: entityId,
            action: 'upsert',
            snapshot: snapshot,
            clientVersion: 1,
            createdAt: nextTs(),
            workspaceId: trimmedWs,
            userId: trimmedAcct,
          ),
        );
        newlyImportedKeys.add(key);
      }

      for (final p in await peopleRepo.getAll()) {
        if (p.isDemo) continue;
        queueIfNeeded(
          entityType: 'person',
          entityId: p.id,
          snapshot: p.toJson(),
        );
      }
      for (final t in await transactionsRepo.getAll()) {
        if (t.isDemo || !_isLocalOnlyWorkspace(t.workspaceId)) continue;
        queueIfNeeded(
          entityType: 'transaction',
          entityId: t.id,
          snapshot: {...t.toJson(), 'workspaceId': trimmedWs},
        );
      }
      for (final e in await expensesRepo.getAll()) {
        if (e.isDemo || !_isLocalOnlyWorkspace(e.workspaceId)) continue;
        queueIfNeeded(
          entityType: 'shared_expense',
          entityId: e.id,
          snapshot: {...e.toJson(), 'workspaceId': trimmedWs},
        );
      }
      for (final s in await settlementsRepo.getAll()) {
        if (s.isDemo || !_isLocalOnlyWorkspace(s.workspaceId)) continue;
        queueIfNeeded(
          entityType: 'settlement',
          entityId: s.id,
          snapshot: {...s.toJson(), 'workspaceId': trimmedWs},
        );
      }
      for (final b in await recurringBillsRepo.getAll()) {
        if (b.isDemo || !_isLocalOnlyWorkspace(b.workspaceId)) continue;
        queueIfNeeded(
          entityType: 'recurring_bill',
          entityId: b.id,
          snapshot: {...b.toJson(), 'workspaceId': trimmedWs},
        );
      }
      for (final b in await budgetsRepo.getAll()) {
        if (b.isDemo || !_isLocalOnlyWorkspace(b.workspaceId)) continue;
        queueIfNeeded(
          entityType: 'category_budget',
          entityId: b.id,
          snapshot: {...b.toJson(), 'workspaceId': trimmedWs},
        );
      }
      for (final r in await remindersRepo.getAll()) {
        if (!_isLocalOnlyWorkspace(r.workspaceId)) continue;
        queueIfNeeded(
          entityType: 'reminder',
          entityId: r.id,
          snapshot: {...r.toJson(), 'workspaceId': trimmedWs},
        );
      }

      for (final op in opsToEnqueue) {
        await syncQueue.enqueue(op);
      }
      if (newlyImportedKeys.isNotEmpty) {
        await decisionStore.addImportedIds(
          trimmedAcct,
          trimmedWs,
          newlyImportedKeys,
        );
      }
      await decisionStore.markDismissed('$trimmedAcct::$trimmedWs');

      return LocalDataImportResult(
        success: true,
        enqueuedCount: opsToEnqueue.length,
        skippedAlreadyImported: skipped,
      );
    } catch (_) {
      return const LocalDataImportResult(
        success: false,
        errorMessage:
            'Could not prepare local records for import. Your existing local data was preserved unchanged.',
      );
    }
  }
}
