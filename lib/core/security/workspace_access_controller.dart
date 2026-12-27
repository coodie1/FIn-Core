import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

/// Machine-readable server error code emitted strictly on confirmed
/// removed/inactive workspace membership (never on outages or action denials).
const String kWorkspaceMembershipRevokedCode = 'WORKSPACE_MEMBERSHIP_REVOKED';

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
class HiveWorkspaceAccessStore implements IWorkspaceAccessStore {
  static const String defaultBoxName = 'workspace_access_v1';
  final Box<String> box;
  final void Function(String accountId, Object error)? onCorruptRecord;

  HiveWorkspaceAccessStore(this.box, {this.onCorruptRecord});

  @override
  Map<String, Map<String, WorkspaceAccessRecord>> readAll() {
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
          wsMap[entry.key.toString()] = WorkspaceAccessRecord.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
        }
        result[accountId] = wsMap;
      } catch (e) {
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
/// - Restrictions persist across app restarts in encrypted storage.
/// - Never deletes underlying financial records or queued operations.
/// - Stale async updates with `observedGeneration < currentGeneration` are ignored.
/// - On write failure, the restriction stays active in memory (fail-closed).
/// - Signed-out (`accountId == null`) local-only records are never restricted.
class WorkspaceAccessController extends ChangeNotifier {
  final IWorkspaceAccessStore store;
  final Map<String, Map<String, WorkspaceAccessRecord>> _byAccount;
  final Set<String> _corruptedAccounts = {};
  Object? _lastPersistenceError;

  WorkspaceAccessController({
    IWorkspaceAccessStore? store,
  })  : store = store ?? InMemoryWorkspaceAccessStore(),
        _byAccount = {} {
    if (store is HiveWorkspaceAccessStore) {
      final loaded = <String, Map<String, WorkspaceAccessRecord>>{};
      for (final rawKey in store.box.keys) {
        final accountId = rawKey.toString();
        final raw = store.box.get(rawKey);
        if (raw == null || raw.isEmpty) continue;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is! Map) {
            throw const FormatException('Expected account access map.');
          }
          final wsMap = <String, WorkspaceAccessRecord>{};
          for (final entry in decoded.entries) {
            wsMap[entry.key.toString()] = WorkspaceAccessRecord.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            );
          }
          loaded[accountId] = wsMap;
        } catch (e) {
          _corruptedAccounts.add(accountId);
          _lastPersistenceError = e;
        }
      }
      _byAccount.addAll(loaded);
    } else {
      _byAccount.addAll(this.store.readAll());
    }
  }

  Object? get lastPersistenceError => _lastPersistenceError;

  bool isAccountMetadataCorrupted(String? accountId) {
    if (accountId == null || accountId.trim().isEmpty) return false;
    return _corruptedAccounts.contains(accountId.trim());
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

  bool isWorkspaceRestricted(String workspaceId, {required String? accountId}) {
    final trimmedAccount = accountId?.trim();
    final trimmedWs = workspaceId.trim();
    if (trimmedAccount == null || trimmedAccount.isEmpty || trimmedWs.isEmpty) {
      return false;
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

  /// Returns false if a previously readmitted workspace has a read-only role
  /// (`viewer`) that must not blindly replay pending queued mutations.
  bool canPushToWorkspace(String workspaceId, {required String? accountId}) {
    final trimmedAccount = accountId?.trim();
    if (trimmedAccount == null || trimmedAccount.isEmpty) return false;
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
    } catch (e) {
      // Fail closed: keep in-memory restriction active without deleting data.
      _lastPersistenceError = e;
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
