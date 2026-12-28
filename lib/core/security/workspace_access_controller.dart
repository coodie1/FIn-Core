import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import 'encryption_service.dart';

/// Machine-readable server error code emitted strictly on confirmed
/// removed/inactive workspace membership (never on outages or action denials).
const String kWorkspaceMembershipRevokedCode = 'WORKSPACE_MEMBERSHIP_REVOKED';

/// Single secure-storage backup marker key written if Hive persistence fails
/// while recording a workspace membership revocation.
const String kWorkspaceAccessPendingKey = 'udharbook_ws_access_pending_v1';

/// Persisted access restriction entry scoped to one `(accountId, workspaceId)`.
class WorkspaceAccessRecord {
  final bool restricted;
  final int generation;
  final String? reason;
  final String? verifiedRole;
  final DateTime updatedAt;

  const WorkspaceAccessRecord({
    required this.restricted,
    required this.generation,
    this.reason,
    this.verifiedRole,
    required this.updatedAt,
  });

  bool get canWrite {
    if (restricted) return false;
    final r = verifiedRole?.trim().toLowerCase();
    if (r == null || r.isEmpty) return true; // role not pinned yet
    return r == 'owner' || r == 'admin' || r == 'editor';
  }

  Map<String, dynamic> toJson() => {
        'restricted': restricted,
        'generation': generation,
        if (reason != null) 'reason': reason,
        if (verifiedRole != null) 'verifiedRole': verifiedRole,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory WorkspaceAccessRecord.fromJson(Map<String, dynamic> json) {
    final restricted = json['restricted'];
    final generation = json['generation'];
    final updatedAt = json['updatedAt'];
    if (restricted is! bool || generation is! int || updatedAt is! String) {
      throw const FormatException('Malformed WorkspaceAccessRecord JSON.');
    }
    return WorkspaceAccessRecord(
      restricted: restricted,
      generation: generation,
      reason: json['reason'] as String?,
      verifiedRole: json['verifiedRole'] as String?,
      updatedAt: DateTime.parse(updatedAt).toUtc(),
    );
  }
}

/// Abstract persistence boundary for workspace access restrictions.
abstract class IWorkspaceAccessStore {
  Map<String, Map<String, WorkspaceAccessRecord>> readAll();
  Future<void> writeAccount(
    String accountId,
    Map<String, WorkspaceAccessRecord> records,
  );
}

/// Optional interface allowing stores to report unreadable/corrupted account
/// keys without silently failing open.
abstract class CorruptibleWorkspaceAccessStore implements IWorkspaceAccessStore {
  Map<String, Object> get lastCorruptedAccounts;
}

/// In-memory store for unit/widget tests.
class InMemoryWorkspaceAccessStore implements IWorkspaceAccessStore {
  final Map<String, Map<String, WorkspaceAccessRecord>> _data = {};
  bool failWrites = false;

  @override
  Map<String, Map<String, WorkspaceAccessRecord>> readAll() => {
        for (final entry in _data.entries)
          entry.key: Map<String, WorkspaceAccessRecord>.from(entry.value),
      };

  @override
  Future<void> writeAccount(
    String accountId,
    Map<String, WorkspaceAccessRecord> records,
  ) async {
    if (failWrites) {
      throw StateError('Simulated workspace access persistence failure.');
    }
    _data[accountId] = Map<String, WorkspaceAccessRecord>.from(records);
  }
}

/// Encrypted Hive-backed store (opened with the device's `HiveAesCipher`).
/// Reads synchronously during startup so restricted financial records cannot
/// flash into the UI before access metadata finishes loading.
class HiveWorkspaceAccessStore implements CorruptibleWorkspaceAccessStore {
  static const String defaultBoxName = 'workspace_access_v1';
  final Box<String> box;
  final void Function(String accountId, Object error)? onCorruptRecord;
  final Map<String, Object> _lastCorruptedAccounts = {};
  bool failWrites = false;

  HiveWorkspaceAccessStore(this.box, {this.onCorruptRecord});

  @override
  Map<String, Object> get lastCorruptedAccounts =>
      Map.unmodifiable(_lastCorruptedAccounts);

  @override
  Map<String, Map<String, WorkspaceAccessRecord>> readAll() {
    _lastCorruptedAccounts.clear();
    final result = <String, Map<String, WorkspaceAccessRecord>>{};
    for (final rawKey in box.keys) {
      final accountId = rawKey.toString();
      final raw = box.get(rawKey);
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          throw const FormatException('Expected account access map.');
        }
        final wsMap = <String, WorkspaceAccessRecord>{};
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (value is! Map) {
            throw const FormatException('Expected workspace access record map.');
          }
          wsMap[entry.key.toString()] = WorkspaceAccessRecord.fromJson(
            Map<String, dynamic>.from(value),
          );
        }
        result[accountId] = wsMap;
      } catch (e) {
        _lastCorruptedAccounts[accountId] = e;
        onCorruptRecord?.call(accountId, e);
      }
    }
    return result;
  }

  @override
  Future<void> writeAccount(
    String accountId,
    Map<String, WorkspaceAccessRecord> records,
  ) async {
    if (failWrites) {
      throw StateError('Simulated Hive workspace access write failure.');
    }
    final payload = {
      for (final entry in records.entries) entry.key: entry.value.toJson(),
    };
    await box.put(accountId, jsonEncode(payload));
    await box.flush();
  }
}

/// Tracks confirmed server-authoritative workspace membership revocations.
///
/// Invariants:
/// - Scoped strictly by stable `(accountId, workspaceId)` — never display names.
/// - Offline-first access is preserved while revocation is unknown.
/// - Restrictions persist across app restarts in encrypted Hive storage, with an
///   independent OS secure-storage backup marker (`backupMarkerStore`) written
///   whenever Hive persistence fails.
/// - If both primary Hive storage and backup marker storage fail, the
///   restriction stays active in memory and [isRestrictionDurable] returns
///   `false` (never claiming durability when writes failed).
/// - If persisted access metadata for an account is unreadable/corrupted,
///   [isAccountMetadataCorrupted] returns `true` so callers fail closed for
///   workspace-scoped records without deleting underlying financial data.
/// - Stale async updates with `observedGeneration < currentGeneration` are ignored.
/// - Signed-out (`accountId == null`) local-only records are never restricted.
class WorkspaceAccessController extends ChangeNotifier {
  final IWorkspaceAccessStore store;
  final SecureKeyStore? backupMarkerStore;
  final Map<String, Map<String, WorkspaceAccessRecord>> _byAccount = {};
  final Map<String, Set<String>> _backupPendingByAccount = {};
  final Map<String, Set<String>> _nonDurableByAccount = {};
  final Set<String> _corruptedAccounts = {};
  bool _backupMarkerCorrupted = false;
  Object? _lastPersistenceError;

  WorkspaceAccessController({
    IWorkspaceAccessStore? store,
    this.backupMarkerStore,
  }) : store = store ?? InMemoryWorkspaceAccessStore() {
    _byAccount.addAll(this.store.readAll());
    if (this.store is CorruptibleWorkspaceAccessStore) {
      final corrupted =
          (this.store as CorruptibleWorkspaceAccessStore).lastCorruptedAccounts;
      if (corrupted.isNotEmpty) {
        _corruptedAccounts.addAll(corrupted.keys);
        _lastPersistenceError = corrupted.values.first;
      }
    }
  }

  Object? get lastPersistenceError => _lastPersistenceError;
  bool get isBackupMarkerCorrupted => _backupMarkerCorrupted;

  /// True only when no confirmed restriction failed both primary and backup writes.
  bool get hasNonDurableRestriction =>
      _nonDurableByAccount.values.any((wsSet) => wsSet.isNotEmpty);

  bool isRestrictionDurable(String workspaceId, {required String accountId}) {
    return !(_nonDurableByAccount[accountId.trim()]?.contains(workspaceId.trim()) ??
        false);
  }

  bool isAccountMetadataCorrupted(String? accountId) {
    final trimmed = accountId?.trim();
    if (trimmed == null || trimmed.isEmpty) return false;
    return _backupMarkerCorrupted || _corruptedAccounts.contains(trimmed);
  }

  /// Loads any backup pending-revocation markers written to secure storage after
  /// a prior Hive write failure. Call once on startup before rendering UI.
  Future<void> loadBackupMarkers() async {
    final markerStore = backupMarkerStore;
    if (markerStore == null) return;
    try {
      final raw = await markerStore.read(kWorkspaceAccessPendingKey);
      if (raw == null || raw.trim().isEmpty) {
        _backupMarkerCorrupted = false;
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('Expected map for backup access markers.');
      }
      var changed = false;
      _backupMarkerCorrupted = false;
      for (final entry in decoded.entries) {
        final acct = entry.key.toString().trim();
        if (acct.isEmpty) continue;
        final list = entry.value;
        if (list is! List) {
          throw const FormatException('Expected list of workspace IDs.');
        }
        final wsIds = {
          for (final item in list)
            if (item is String && item.trim().isNotEmpty) item.trim(),
        };
        if (wsIds.isEmpty) continue;
        _backupPendingByAccount[acct] = wsIds;
        final wsMap = _byAccount.putIfAbsent(acct, () => {});
        for (final ws in wsIds) {
          final current = wsMap[ws];
          if (current == null || !current.restricted) {
            wsMap[ws] = WorkspaceAccessRecord(
              restricted: true,
              generation: (current?.generation ?? 0) + 1,
              reason: kWorkspaceMembershipRevokedCode,
              verifiedRole: null,
              updatedAt: DateTime.now().toUtc(),
            );
            changed = true;
          }
        }
      }
      if (changed) notifyListeners();
    } catch (e) {
      // Fail closed when backup metadata cannot be read/parsed.
      _backupMarkerCorrupted = true;
      _lastPersistenceError = e;
      notifyListeners();
    }
  }

  Future<bool> _persistBackupMarkers() async {
    final markerStore = backupMarkerStore;
    if (markerStore == null) return false;
    final cleanMap = <String, List<String>>{};
    for (final entry in _backupPendingByAccount.entries) {
      if (entry.value.isNotEmpty) {
        cleanMap[entry.key] = entry.value.toList()..sort();
      }
    }
    try {
      if (cleanMap.isEmpty && markerStore is DeletableSecureKeyStore) {
        await markerStore.delete(kWorkspaceAccessPendingKey);
      } else {
        await markerStore.write(
          kWorkspaceAccessPendingKey,
          jsonEncode(cleanMap),
        );
      }
      return true;
    } catch (e) {
      _lastPersistenceError = e;
      return false;
    }
  }

  /// Returns all workspace IDs currently restricted for [accountId].
  Set<String> restrictedWorkspaceIdsFor(String? accountId) {
    final trimmed = accountId?.trim();
    if (trimmed == null || trimmed.isEmpty) return const {};
    final wsMap = _byAccount[trimmed];
    if (wsMap == null || wsMap.isEmpty) return const {};
    return {
      for (final entry in wsMap.entries)
        if (entry.value.restricted) entry.key,
    };
  }

  /// Returns true when [workspaceId] is explicitly restricted OR when
  /// [accountId]'s persisted access metadata is corrupted/unreadable.
  /// Signed-out local-only mode (`accountId == null`) is never restricted.
  bool isWorkspaceRestricted(String workspaceId, {required String? accountId}) {
    final trimmedAccount = accountId?.trim();
    final trimmedWs = workspaceId.trim();
    if (trimmedAccount == null || trimmedAccount.isEmpty || trimmedWs.isEmpty) {
      return false;
    }
    if (isAccountMetadataCorrupted(trimmedAccount)) {
      return true;
    }
    return _byAccount[trimmedAccount]?[trimmedWs]?.restricted == true;
  }

  /// Returns the current monotonic generation for `(accountId, workspaceId)`.
  int generationFor(String accountId, String workspaceId) {
    return _byAccount[accountId.trim()]?[workspaceId.trim()]?.generation ?? 0;
  }

  /// Returns the last authoritatively verified role, if recorded.
  String? verifiedRoleFor(String? accountId, String workspaceId) {
    final trimmedAccount = accountId?.trim();
    if (trimmedAccount == null || trimmedAccount.isEmpty) return null;
    return _byAccount[trimmedAccount]?[workspaceId.trim()]?.verifiedRole;
  }

  /// Returns false if restricted, metadata is corrupted, or a readmitted
  /// workspace has a read-only role (`viewer`) that must not push mutations.
  bool canPushToWorkspace(String workspaceId, {required String? accountId}) {
    final trimmedAccount = accountId?.trim();
    if (trimmedAccount == null || trimmedAccount.isEmpty) return false;
    if (isAccountMetadataCorrupted(trimmedAccount)) return false;
    final rec = _byAccount[trimmedAccount]?[workspaceId.trim()];
    if (rec == null) return true;
    return rec.canWrite;
  }

  /// Marks `(accountId, workspaceId)` restricted after authoritative revocation.
  /// Returns true if the state was applied, false if ignored as stale.
  Future<bool> markRevoked({
    required String accountId,
    required String workspaceId,
    required int observedGeneration,
    String reason = kWorkspaceMembershipRevokedCode,
  }) async {
    final acct = accountId.trim();
    final ws = workspaceId.trim();
    if (acct.isEmpty || ws.isEmpty) return false;

    final wsMap = _byAccount.putIfAbsent(acct, () => {});
    final current = wsMap[ws];
    final currentGen = current?.generation ?? 0;
    if (observedGeneration < currentGen) {
      return false; // Ignore stale async response from earlier generation.
    }

    final nextRecord = WorkspaceAccessRecord(
      restricted: true,
      generation: currentGen + 1,
      reason: reason,
      verifiedRole: null,
      updatedAt: DateTime.now().toUtc(),
    );
    wsMap[ws] = nextRecord;
    notifyListeners();

    try {
      await store.writeAccount(acct, wsMap);
      _lastPersistenceError = null;
      _nonDurableByAccount[acct]?.remove(ws);
      final removed = _backupPendingByAccount[acct]?.remove(ws) ?? false;
      if (removed) {
        await _persistBackupMarkers();
      }
    } catch (e) {
      // Primary Hive write failed: immediately write durable backup marker in
      // OS secure storage so restriction survives restart without deleting data.
      _lastPersistenceError = e;
      _backupPendingByAccount.putIfAbsent(acct, () => {}).add(ws);
      final backupSaved = await _persistBackupMarkers();
      if (backupSaved) {
        _nonDurableByAccount[acct]?.remove(ws);
      } else {
        _nonDurableByAccount.putIfAbsent(acct, () => {}).add(ws);
      }
      notifyListeners();
    }
    return true;
  }

  /// Restores access ONLY after authoritative server confirmation that the
  /// exact same account holds an active valid role in [workspaceId].
  Future<bool> restoreAccess({
    required String accountId,
    required String workspaceId,
    required int observedGeneration,
    required String verifiedRole,
  }) async {
    final acct = accountId.trim();
    final ws = workspaceId.trim();
    final role = verifiedRole.trim().toLowerCase();
    if (acct.isEmpty || ws.isEmpty || role.isEmpty) return false;
    if (role != 'owner' &&
        role != 'admin' &&
        role != 'editor' &&
        role != 'viewer') {
      return false;
    }

    final wsMap = _byAccount.putIfAbsent(acct, () => {});
    final current = wsMap[ws];
    final currentGen = current?.generation ?? 0;
    if (observedGeneration < currentGen) {
      return false; // Ignore stale readmission response.
    }

    final nextRecord = WorkspaceAccessRecord(
      restricted: false,
      generation: currentGen + 1,
      reason: null,
      verifiedRole: role,
      updatedAt: DateTime.now().toUtc(),
    );
    wsMap[ws] = nextRecord;
    notifyListeners();

    try {
      await store.writeAccount(acct, wsMap);
      _lastPersistenceError = null;
      _nonDurableByAccount[acct]?.remove(ws);
      final removed = _backupPendingByAccount[acct]?.remove(ws) ?? false;
      if (removed) {
        await _persistBackupMarkers();
      }
    } catch (e) {
      _lastPersistenceError = e;
    }
    return true;
  }

  /// Final authorization check before exporting/sharing any statement.
  bool isWorkspaceExportAllowed({
    required String? accountId,
    required String? workspaceId,
  }) {
    if (workspaceId == null || workspaceId.trim().isEmpty) return true;
    return !isWorkspaceRestricted(workspaceId, accountId: accountId);
  }
}
