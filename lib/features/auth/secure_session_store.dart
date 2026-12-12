import 'dart:convert';
import 'package:uuid/uuid.dart';
import '../../core/security/encryption_service.dart';

/// Authenticated backend session snapshot persisted in platform secure storage.
///
/// Only backend-issued session tokens and identity-binding metadata are stored
/// here—never user passwords or raw Firebase ID tokens.
class PersistedAuthSession {
  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final String accessToken;
  final String refreshToken;
  final String sessionId;
  final String deviceId;
  final String backendUserId;
  final String firebaseUid;
  final String displayName;
  final String email;
  final Map<String, String> workspaces;
  final DateTime savedAt;

  const PersistedAuthSession({
    this.schemaVersion = currentSchemaVersion,
    required this.accessToken,
    required this.refreshToken,
    required this.sessionId,
    required this.deviceId,
    required this.backendUserId,
    required this.firebaseUid,
    required this.displayName,
    required this.email,
    required this.workspaces,
    required this.savedAt,
  });

  PersistedAuthSession copyWith({
    String? accessToken,
    String? refreshToken,
    String? sessionId,
    String? deviceId,
    String? backendUserId,
    String? firebaseUid,
    String? displayName,
    String? email,
    Map<String, String>? workspaces,
    DateTime? savedAt,
  }) {
    return PersistedAuthSession(
      schemaVersion: schemaVersion,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      sessionId: sessionId ?? this.sessionId,
      deviceId: deviceId ?? this.deviceId,
      backendUserId: backendUserId ?? this.backendUserId,
      firebaseUid: firebaseUid ?? this.firebaseUid,
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      workspaces: workspaces ?? this.workspaces,
      savedAt: savedAt ?? this.savedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'schema_version': schemaVersion,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'session_id': sessionId,
        'device_id': deviceId,
        'backend_user_id': backendUserId,
        'firebase_uid': firebaseUid,
        'display_name': displayName,
        'email': email,
        'workspaces': workspaces,
        'saved_at': savedAt.toUtc().toIso8601String(),
      };

  static PersistedAuthSession? tryFromJsonString(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;

    final schemaVersion = decoded['schema_version'];
    if (schemaVersion != currentSchemaVersion) return null;

    String? nonEmptyString(String key) {
      final value = decoded[key];
      if (value is! String) return null;
      final s = value.trim();
      return s.isEmpty ? null : s;
    }

    final accessToken = nonEmptyString('access_token');
    final refreshToken = nonEmptyString('refresh_token');
    final sessionId = nonEmptyString('session_id');
    final deviceId = nonEmptyString('device_id');
    final backendUserId = nonEmptyString('backend_user_id');
    final firebaseUid = nonEmptyString('firebase_uid');
    if (accessToken == null ||
        refreshToken == null ||
        sessionId == null ||
        deviceId == null ||
        backendUserId == null ||
        firebaseUid == null) {
      return null;
    }

    final displayNameRaw = decoded['display_name'];
    final emailRaw = decoded['email'];
    if ((displayNameRaw != null && displayNameRaw is! String) ||
        (emailRaw != null && emailRaw is! String)) {
      return null;
    }

    final rawWorkspaces = decoded['workspaces'];
    final workspaces = <String, String>{};
    if (rawWorkspaces != null) {
      if (rawWorkspaces is! Map) return null;
      for (final entry in rawWorkspaces.entries) {
        final k = entry.key.toString().trim();
        final v = entry.value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) {
          workspaces[k] = v;
        }
      }
    }

    final savedAtRaw = decoded['saved_at'];
    final savedAt = savedAtRaw is String
        ? DateTime.tryParse(savedAtRaw)?.toUtc()
        : null;
    if (savedAt == null) return null;

    return PersistedAuthSession(
      schemaVersion: currentSchemaVersion,
      accessToken: accessToken,
      refreshToken: refreshToken,
      sessionId: sessionId,
      deviceId: deviceId,
      backendUserId: backendUserId,
      firebaseUid: firebaseUid,
      displayName: (displayNameRaw as String?)?.trim().isNotEmpty == true
          ? displayNameRaw!.trim()
          : 'User',
      email: (emailRaw as String?)?.trim() ?? '',
      workspaces: Map.unmodifiable(workspaces),
      savedAt: savedAt,
    );
  }
}

/// Identifies the account that currently owns the local encrypted Hive boxes
/// and pending sync queue on this device.
class StorageOwnerRecord {
  final String backendUserId;
  final String firebaseUid;
  final String? displayName;
  final String? email;

  const StorageOwnerRecord({
    required this.backendUserId,
    required this.firebaseUid,
    this.displayName,
    this.email,
  });

  bool matches({
    required String backendUserId,
    required String firebaseUid,
  }) {
    if (this.backendUserId.trim().isEmpty ||
        this.firebaseUid.trim().isEmpty ||
        backendUserId.trim().isEmpty ||
        firebaseUid.trim().isEmpty) {
      return false;
    }
    return this.backendUserId == backendUserId &&
        this.firebaseUid == firebaseUid;
  }

  Map<String, dynamic> toJson() => {
        'backend_user_id': backendUserId,
        'firebase_uid': firebaseUid,
        if (displayName != null) 'display_name': displayName,
        if (email != null) 'email': email,
      };

  static StorageOwnerRecord? tryFromJsonString(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) return null;
      final backendUserId = decoded['backend_user_id'];
      final firebaseUid = decoded['firebase_uid'];
      if (backendUserId is! String || backendUserId.trim().isEmpty) {
        return null;
      }
      if (firebaseUid is! String || firebaseUid.trim().isEmpty) {
        return null;
      }
      return StorageOwnerRecord(
        backendUserId: backendUserId.trim(),
        firebaseUid: firebaseUid.trim(),
        displayName: decoded['display_name']?.toString(),
        email: decoded['email']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Result of reading storage owner metadata from [SecureSessionStore].
class StorageOwnerReadResult {
  final StorageOwnerRecord? owner;
  final bool isCorrupted;
  final Object? error;

  const StorageOwnerReadResult({
    this.owner,
    this.isCorrupted = false,
    this.error,
  });
}

/// Result of reading persisted session data from [SecureSessionStore].
class SessionReadResult {
  final PersistedAuthSession? session;
  final bool isCorrupted;

  const SessionReadResult({
    this.session,
    this.isCorrupted = false,
  });
}

/// Production-grade credential and storage-ownership store backed by
/// [SecureKeyStore] (`FlutterSecureStorage` in production).
class SecureSessionStore {
  static const String sessionStorageKey = 'udharbook_auth_session_v1';
  static const String deviceIdStorageKey = 'udharbook_device_id_v1';
  static const String storageOwnerKey = 'udharbook_storage_owner_v1';

  final SecureKeyStore _keyStore;

  SecureSessionStore({SecureKeyStore? keyStore})
      : _keyStore = keyStore ?? const PlatformSecureKeyStore();

  Future<void> _writeVerified(String key, String value) async {
    await _keyStore.write(key, value);
    final verified = await _keyStore.read(key);
    if (verified != value) {
      throw SecureStorageException(
        'Read-back verification failed for secure storage key "$key".',
      );
    }
  }

  Future<void> _deleteVerified(String key) async {
    final keyStore = _keyStore;
    if (keyStore is DeletableSecureKeyStore) {
      await keyStore.delete(key);
      final remaining = await keyStore.read(key);
      if (remaining != null && remaining.isNotEmpty) {
        throw SecureStorageException(
          'Failed to verify deletion of secure storage key "$key".',
        );
      }
    } else {
      await _keyStore.write(key, '');
      final remaining = await _keyStore.read(key);
      if (remaining != null && remaining.isNotEmpty) {
        throw SecureStorageException(
          'Failed to verify clearing of secure storage key "$key".',
        );
      }
    }
  }

  /// Returns an existing persistent installation device identifier or creates
  /// and verifies a new UUID v4 identifier.
  Future<String> getOrCreateDeviceId() async {
    final existing = await readDeviceId();
    if (existing != null) return existing;

    final generated = const Uuid().v4();
    await _writeVerified(deviceIdStorageKey, generated);
    return generated;
  }

  /// Reads the persisted device identifier without creating one.
  Future<String?> readDeviceId() async {
    try {
      final raw = await _keyStore.read(deviceIdStorageKey);
      if (raw == null || raw.trim().isEmpty) return null;
      return raw.trim();
    } catch (_) {
      return null;
    }
  }

  /// Atomically persists the authenticated backend session snapshot as one
  /// versioned JSON entry with read-back verification.
  Future<void> writeSession(PersistedAuthSession session) async {
    final encoded = jsonEncode(session.toJson());
    await _writeVerified(sessionStorageKey, encoded);
  }

  /// Reads the persisted backend session snapshot.
  /// If stored bytes are corrupted or missing required binding fields, marks
  /// [SessionReadResult.isCorrupted] and deletes the unusable entry without
  /// touching local Hive financial data.
  Future<SessionReadResult> readSession() async {
    final String? raw;
    try {
      raw = await _keyStore.read(sessionStorageKey);
    } catch (_) {
      return const SessionReadResult(isCorrupted: true);
    }

    if (raw == null || raw.trim().isEmpty) {
      return const SessionReadResult();
    }

    final parsed = PersistedAuthSession.tryFromJsonString(raw);
    if (parsed == null) {
      try {
        await clearSession();
      } catch (_) {
        // Best-effort cleanup of corrupted entry.
      }
      return const SessionReadResult(isCorrupted: true);
    }

    return SessionReadResult(session: parsed);
  }

  /// Deletes the persisted backend session snapshot while preserving [deviceId]
  /// and [storageOwnerKey] unless deliberately cleared via [clearStorageOwner].
  Future<void> clearSession() => _deleteVerified(sessionStorageKey);

  /// Records the account identity that owns the local encrypted Hive boxes.
  Future<void> writeStorageOwner(StorageOwnerRecord owner) async {
    final encoded = jsonEncode(owner.toJson());
    await _writeVerified(storageOwnerKey, encoded);
  }

  /// Reads the local storage owner metadata while distinguishing an absent
  /// record from secure storage read errors or JSON corruption.
  Future<StorageOwnerReadResult> readStorageOwnerState() async {
    final String? raw;
    try {
      raw = await _keyStore.read(storageOwnerKey);
    } catch (e) {
      return StorageOwnerReadResult(isCorrupted: true, error: e);
    }
    if (raw == null || raw.trim().isEmpty) {
      return const StorageOwnerReadResult();
    }
    final parsed = StorageOwnerRecord.tryFromJsonString(raw);
    if (parsed == null) {
      return const StorageOwnerReadResult(isCorrupted: true);
    }
    return StorageOwnerReadResult(owner: parsed);
  }

  /// Reads the current local storage owner identity, or null if genuinely unset.
  /// Throws [SecureStorageException] if the stored entry is unreadable or corrupted.
  Future<StorageOwnerRecord?> readStorageOwner() async {
    final result = await readStorageOwnerState();
    if (result.isCorrupted) {
      throw SecureStorageException(
        'Storage owner metadata is unreadable or corrupted.',
        result.error,
      );
    }
    return result.owner;
  }

  /// Removes storage ownership metadata after deliberate local data wipe.
  Future<void> clearStorageOwner() => _deleteVerified(storageOwnerKey);
}

