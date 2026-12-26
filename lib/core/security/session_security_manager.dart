import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:hive/hive.dart';
import 'encryption_service.dart';
import '../sync/sync_engine.dart';
import '../sync/sync_queue.dart';
import '../../features/auth/auth_session_service.dart';
import '../../features/auth/secure_session_store.dart';

/// States of the user session security lifecycle.
enum SessionState {
  unauthenticated,
  authenticated,
  loggingOut,
  cleanupFailed,
  accountSwitchLocked,
}

/// Distinguishes ordinary sign-out (keeping encrypted local data locked for
/// that account) from deliberate device-data erasure.
enum LogoutMode {
  keepLocalData,
  clearLocalData,
}

/// Thrown when a secure session teardown, verification, or isolation check fails.
class SessionSecurityException implements Exception {
  final String message;
  final Object? cause;
  final StackTrace? stackTrace;

  const SessionSecurityException(this.message, {this.cause, this.stackTrace});

  @override
  String toString() => 'SessionSecurityException: $message';
}

/// Thrown when an account attempts to authenticate while local storage still
/// contains un-cleared financial records owned by a different account.
class AccountSwitchLockedException extends SessionSecurityException {
  final StorageOwnerRecord previousOwner;
  final String attemptedUserId;

  AccountSwitchLockedException({
    required this.previousOwner,
    required this.attemptedUserId,
  }) : super(
          'Local storage contains protected financial data for a previous account '
          '(${previousOwner.email?.isNotEmpty == true ? previousOwner.email : previousOwner.backendUserId}). '
          'Sign in to that account or deliberately erase device data before switching.',
        );
}

/// Interface for active realtime connections (such as WebSockets) that must be
/// terminated immediately on logout.
abstract class IRealtimeConnection {
  bool get isConnected;
  Future<void> close();
}

/// Abstract persistent store for the crash-safe logout cleanup marker.
abstract class ICleanupMarkerStore {
  Future<bool> isCleanupPending();
  Future<void> markCleanupPending();
  Future<void> clearCleanupPending();
}

/// Production implementation backed by [SecureKeyStore] (KeyStore on Android / Keychain on iOS).
class SecureKeyStoreCleanupMarkerStore implements ICleanupMarkerStore {
  static const String defaultMarkerKey = 'udharbook_logout_cleanup_pending_v1';
  final SecureKeyStore keyStore;
  final String markerKey;

  const SecureKeyStoreCleanupMarkerStore({
    required this.keyStore,
    this.markerKey = defaultMarkerKey,
  });

  @override
  Future<bool> isCleanupPending() async {
    final value = await keyStore.read(markerKey);
    return value == 'true';
  }

  @override
  Future<void> markCleanupPending() async {
    await keyStore.write(markerKey, 'true');
    final verified = await keyStore.read(markerKey);
    if (verified != 'true') {
      throw const SessionSecurityException(
        'Failed to verify persistence of logout cleanup marker.',
      );
    }
  }

  @override
  Future<void> clearCleanupPending() async {
    await keyStore.write(markerKey, 'false');
    final verified = await keyStore.read(markerKey);
    if (verified != 'false') {
      throw const SessionSecurityException(
        'Failed to verify removal of persistent logout cleanup marker.',
      );
    }
  }
}

/// In-memory implementation for test suites and simulated restart tests.
class InMemoryCleanupMarkerStore implements ICleanupMarkerStore {
  bool _pending;
  bool failMarkPending = false;
  bool failClearPending = false;

  InMemoryCleanupMarkerStore({bool initialPending = false})
      : _pending = initialPending;

  @override
  Future<bool> isCleanupPending() async => _pending;

  @override
  Future<void> markCleanupPending() async {
    if (failMarkPending) {
      throw const SessionSecurityException('Simulated marker write failure');
    }
    _pending = true;
  }

  @override
  Future<void> clearCleanupPending() async {
    if (failClearPending) {
      throw const SessionSecurityException('Simulated marker clear failure');
    }
    _pending = false;
  }
}

/// Centralized manager for secure user session teardown and cross-user data isolation.
/// Enforces the crash-safe teardown sequence specified in SEC-05:
/// 1. Persist logout_cleanup_pending = true before modifying storage.
/// 2. Flush and verify the marker before starting cleanup.
/// 3. Keep the marker present throughout the entire teardown.
/// 4. Clear all eight financial Hive repositories.
/// 5. Clear the active sync queue.
/// 6. Clear the quarantine queue.
/// 7. Flush all affected boxes.
/// 8. Verify every user-owned box and queue is empty.
/// 9. Only then remove the marker and flush its removal.
/// 10. If any operation fails, retain the marker and remain in cleanup-failed lockdown.
class SessionSecurityManager {
  final AuthSessionService authService;
  final List<Box<String>> userBoxes;
  final ISyncQueue syncQueue;
  final SyncEngine? syncEngine;
  final ICleanupMarkerStore markerStore;
  final SecureSessionStore? sessionStore;

  SessionState _state = SessionState.unauthenticated;
  bool _isLoggingOut = false;
  Future<void>? _activeLogoutFuture;
  StorageOwnerRecord? _activeStorageOwner;
  bool _isOwnerMetadataCorrupted = false;
  final Set<dynamic> _realtimeConnections = {};

  SessionSecurityManager({
    required this.authService,
    required this.userBoxes,
    required this.syncQueue,
    this.syncEngine,
    ICleanupMarkerStore? markerStore,
    this.sessionStore,
  }) : markerStore = markerStore ??
            const SecureKeyStoreCleanupMarkerStore(
              keyStore: PlatformSecureKeyStore(),
            ) {
    authService.attachSecurityManager(this);
    if (authService.isAuthenticated) {
      _state = SessionState.authenticated;
    }
  }

  SessionState get state => _state;
  bool get isCleanupFailed => _state == SessionState.cleanupFailed;
  bool get isAccountSwitchLocked => _state == SessionState.accountSwitchLocked;
  bool get isLoggingOut => _isLoggingOut;
  StorageOwnerRecord? get activeStorageOwner => _activeStorageOwner;
  bool get isOwnerMetadataCorrupted => _isOwnerMetadataCorrupted;
  bool get hasLockedOwnerData =>
      (_activeStorageOwner != null || _isOwnerMetadataCorrupted) &&
      !authService.isAuthenticated;

  /// Registers an active realtime connection (e.g. WebSocket, IRealtimeConnection)
  /// so it can be terminated immediately upon logout.
  void registerRealtimeConnection(dynamic connection) {
    if (connection != null) {
      _realtimeConnections.add(connection);
    }
  }

  /// Unregisters a closed or disposed realtime connection.
  void unregisterRealtimeConnection(dynamic connection) {
    _realtimeConnections.remove(connection);
  }

  /// Marks the session as authenticated with the specified user profile.
  void notifyAuthenticated() {
    if (_state == SessionState.cleanupFailed) {
      throw const SessionSecurityException(
        'Cannot authenticate: previous session cleanup failed and local storage is contaminated.',
      );
    }
    if (_state == SessionState.accountSwitchLocked) {
      throw SessionSecurityException(
        'Cannot authenticate: local storage is locked to a different account (${_activeStorageOwner?.backendUserId}).',
      );
    }
    _state = SessionState.authenticated;
    syncEngine?.unblockSync();
  }

  /// Verifies storage ownership before writing credentials or marking a
  /// session authenticated. Throws [AccountSwitchLockedException] or
  /// [SessionSecurityException] on conflict or corrupted owner metadata.
  Future<StorageOwnerRecord?> verifyAccountSessionAccess({
    required String backendUserId,
    required String firebaseUid,
  }) async {
    if (_state == SessionState.cleanupFailed) {
      throw const SessionSecurityException(
        'Cannot authenticate: previous session cleanup failed and local storage is contaminated.',
      );
    }

    final hasNonDemoData = await hasNonDemoUserRecords();
    final ownerState = await sessionStore?.readStorageOwnerState();

    if (ownerState != null && ownerState.isCorrupted) {
      if (hasNonDemoData) {
        _isOwnerMetadataCorrupted = true;
        _state = SessionState.accountSwitchLocked;
        syncEngine?.blockSync();
        throw AccountSwitchLockedException(
          previousOwner: const StorageOwnerRecord(
            backendUserId: 'locked',
            firebaseUid: 'locked',
            displayName: 'Previous Account',
          ),
          attemptedUserId: backendUserId,
        );
      }
      if (ownerState.error != null) {
        throw SessionSecurityException(
          'Cannot verify device storage ownership due to secure storage error.',
          cause: ownerState.error,
        );
      }
    }

    final existingOwner = _activeStorageOwner ?? ownerState?.owner;

    if (existingOwner != null &&
        !existingOwner.matches(
          backendUserId: backendUserId,
          firebaseUid: firebaseUid,
        ) &&
        hasNonDemoData) {
      _activeStorageOwner = existingOwner;
      _state = SessionState.accountSwitchLocked;
      syncEngine?.blockSync();
      throw AccountSwitchLockedException(
        previousOwner: existingOwner,
        attemptedUserId: backendUserId,
      );
    }

    return existingOwner;
  }

  /// Persists the verified [StorageOwnerRecord] and unlocks sync only after
  /// session credentials have already been safely persisted.
  Future<void> commitAccountSession({
    required String backendUserId,
    required String firebaseUid,
    String? displayName,
    String? email,
  }) async {
    final existingOwner = await verifyAccountSessionAccess(
      backendUserId: backendUserId,
      firebaseUid: firebaseUid,
    );

    if (existingOwner == null) {
      await _clearDemoRecordsIfPresent();
    }

    final newOwner = StorageOwnerRecord(
      backendUserId: backendUserId,
      firebaseUid: firebaseUid,
      displayName: displayName,
      email: email,
    );
    await sessionStore?.writeStorageOwner(newOwner);
    _activeStorageOwner = newOwner;
    _isOwnerMetadataCorrupted = false;
    _state = SessionState.authenticated;
    syncEngine?.unblockSync();
  }

  /// Verifies storage ownership and commits the authenticated owner record.
  Future<void> prepareAccountSession({
    required String backendUserId,
    required String firebaseUid,
    String? displayName,
    String? email,
  }) async {
    await commitAccountSession(
      backendUserId: backendUserId,
      firebaseUid: firebaseUid,
      displayName: displayName,
      email: email,
    );
  }

  /// Returns true if any monitored Hive box or queue contains non-demo records.
  Future<bool> hasNonDemoUserRecords() async {
    for (final box in userBoxes) {
      if (!box.isOpen) continue;
      for (final raw in box.values) {
        if (!_isDemoJson(raw)) return true;
      }
    }
    if (await syncQueue.count() > 0) return true;
    if (syncQueue is HiveSyncQueue &&
        await (syncQueue as HiveSyncQueue).quarantinedCount() > 0) {
      return true;
    }
    return false;
  }

  /// Returns true if local storage already contains preserved user data or
  /// account ownership metadata (so demo seed data must not overwrite it).
  Future<bool> hasPreservedUserData() async {
    if (_activeStorageOwner != null || _isOwnerMetadataCorrupted) return true;
    try {
      final ownerState = await sessionStore?.readStorageOwnerState();
      if (ownerState != null &&
          (ownerState.owner != null || ownerState.isCorrupted)) {
        return true;
      }
    } catch (_) {
      return true;
    }
    for (final box in userBoxes) {
      if (box.isOpen && box.isNotEmpty) return true;
    }
    if (await syncQueue.count() > 0) return true;
    if (syncQueue is HiveSyncQueue &&
        await (syncQueue as HiveSyncQueue).quarantinedCount() > 0) {
      return true;
    }
    return false;
  }

  static bool _isDemoJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map && decoded['isDemo'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _clearDemoRecordsIfPresent() async {
    for (final box in userBoxes) {
      if (!box.isOpen || box.isEmpty) continue;
      final demoKeys = <dynamic>[];
      for (final key in box.keys) {
        final raw = box.get(key);
        if (raw != null && _isDemoJson(raw)) {
          demoKeys.add(key);
        }
      }
      if (demoKeys.isNotEmpty) {
        await box.deleteAll(demoKeys);
        await box.flush();
      }
    }
  }

  /// Inspects the persistent deliberate-cleanup marker on application startup.
  ///
  /// Only executes destructive cleanup when a deliberate teardown or erase
  /// operation was interrupted ([ICleanupMarkerStore.isCleanupPending] == true).
  /// An ordinary cold start without an in-memory access token NEVER wipes user
  /// Hive boxes, pending sync operations, or quarantine records.
  Future<void> performStartupRecovery() async {
    final isPending = await markerStore.isCleanupPending();
    if (!isPending) {
      try {
        final ownerState = await sessionStore?.readStorageOwnerState();
        if (ownerState != null && ownerState.isCorrupted) {
          final hasUserData = await hasNonDemoUserRecords();
          if (hasUserData || ownerState.error != null) {
            _activeStorageOwner = null;
            _isOwnerMetadataCorrupted = true;
            _state = SessionState.accountSwitchLocked;
            syncEngine?.blockSync();
            return;
          }
        }
        _isOwnerMetadataCorrupted = false;
        _activeStorageOwner = ownerState?.owner;
      } catch (_) {
        final hasUserData = await hasNonDemoUserRecords();
        _isOwnerMetadataCorrupted = hasUserData;
        if (hasUserData) {
          _activeStorageOwner = null;
          _state = SessionState.accountSwitchLocked;
          syncEngine?.blockSync();
          return;
        }
      }
      _state = authService.isAuthenticated
          ? SessionState.authenticated
          : SessionState.unauthenticated;
      return;
    }

    // Interrupted deliberate logout or deliberate account-switch wipe detected!
    _state = SessionState.loggingOut;
    try {
      await _executeCleanupSteps();
      await sessionStore?.clearSession();
      await sessionStore?.clearStorageOwner();
      _activeStorageOwner = null;
      _isOwnerMetadataCorrupted = false;

      // Remove marker only after successful verification
      await markerStore.clearCleanupPending();
      final verifiedCleared = !(await markerStore.isCleanupPending());
      if (!verifiedCleared) {
        throw const SessionSecurityException(
          'Failed to verify removal of persistent cleanup marker during startup recovery.',
        );
      }
      _state = SessionState.unauthenticated;
    } catch (e, st) {
      _state = SessionState.cleanupFailed;
      throw SessionSecurityException(
        'Startup recovery failed to clear residual storage: $e',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Centralized logout sequence with concurrency locking and explicit [mode].
  ///
  /// - [LogoutMode.keepLocalData] (default) performs ordinary sign-out: clears
  ///   active credentials and blocks sync while preserving local encrypted data
  ///   and queues locked to the account owner.
  /// - [LogoutMode.clearLocalData] performs crash-safe verified removal of all
  ///   local financial boxes, sync queues, and persisted credentials.
  Future<void> logout({LogoutMode mode = LogoutMode.keepLocalData}) {
    if (_isLoggingOut && _activeLogoutFuture != null) {
      return _activeLogoutFuture!;
    }

    _isLoggingOut = true;
    _activeLogoutFuture = mode == LogoutMode.keepLocalData
        ? _executeOrdinarySignOut()
        : _executeTeardown();
    return _activeLogoutFuture!;
  }

  /// Transitions security state out of authenticated when a background token
  /// refresh is rejected by the backend, without deleting local encrypted data.
  void markSessionRevoked() {
    syncEngine?.blockSync();
    if (_state == SessionState.authenticated) {
      _state = SessionState.unauthenticated;
    }
  }

  /// Deliberately erases previous-account local financial data and queues after
  /// explicit user confirmation, using the crash-safe cleanup marker protocol.
  Future<void> eraseLockedPreviousAccountData() {
    return logout(mode: LogoutMode.clearLocalData);
  }

  /// Clears a transient account-switch lock banner without touching the
  /// preserved previous account's data so that account can sign back in.
  void dismissAccountSwitchLock() {
    if (_state == SessionState.accountSwitchLocked) {
      _state = SessionState.unauthenticated;
    }
  }

  Future<void> _closeConnectionsAndBlockSync() async {
    syncEngine?.blockSync();
    syncEngine?.cancelInFlightSync();

    for (final conn in List.from(_realtimeConnections)) {
      try {
        if (conn is WebSocket) {
          await conn.close();
        } else if (conn is IRealtimeConnection) {
          await conn.close();
        } else if (conn.close is Function) {
          final res = conn.close();
          if (res is Future) await res;
        }
      } catch (_) {
        // Swallow individual socket close exceptions during bulk teardown
      }
    }
    _realtimeConnections.clear();
  }

  Future<void> _executeOrdinarySignOut() async {
    try {
      _state = SessionState.loggingOut;
      await _closeConnectionsAndBlockSync();
      await sessionStore?.clearSession();
      authService.clearSessionMemory();
      _state = SessionState.unauthenticated;
    } catch (e, st) {
      _state = SessionState.cleanupFailed;
      throw SessionSecurityException(
        'Failed to clear persisted credentials during ordinary sign-out: $e',
        cause: e,
        stackTrace: st,
      );
    } finally {
      _isLoggingOut = false;
      _activeLogoutFuture = null;
    }
  }

  Future<void> _executeCleanupSteps() async {
    await _closeConnectionsAndBlockSync();

    // Clear persisted backend session credentials before/alongside box wipes.
    await sessionStore?.clearSession();
    await sessionStore?.clearStorageOwner();
    _activeStorageOwner = null;
    _isOwnerMetadataCorrupted = false;

    // Invalidate authenticated in-memory state
    authService.clearSessionMemory();

    // Clear all user-owned Hive repositories
    for (final box in userBoxes) {
      await box.clear();
      await box.flush();
    }

    // Clear active sync queue
    await syncQueue.clear();

    // Clear quarantine storage if supported
    if (syncQueue is HiveSyncQueue) {
      await (syncQueue as HiveSyncQueue).clearQuarantine();
    }

    // Clear persisted per-workspace sync cursors alongside queued ops
    await syncEngine?.clearCursors();

    // Verify cleanup completion: confirm zero residual records
    await verifyStorageIsolated();
  }

  Future<void> _executeTeardown() async {
    try {
      // 1. Persist logout_cleanup_pending = true BEFORE modifying storage
      await markerStore.markCleanupPending();
      final isVerifiedPending = await markerStore.isCleanupPending();
      if (!isVerifiedPending) {
        throw const SessionSecurityException(
          'Failed to verify persistent cleanup marker before storage deletion.',
        );
      }

      // 2. Enter logout/transition state
      _state = SessionState.loggingOut;

      // 3. Execute all cleanup steps and verify storage isolation
      await _executeCleanupSteps();

      // 4. Only after successful verification, remove marker and verify its removal
      await markerStore.clearCleanupPending();
      final isVerifiedCleared = !(await markerStore.isCleanupPending());
      if (!isVerifiedCleared) {
        throw const SessionSecurityException(
          'Failed to verify removal of persistent cleanup marker.',
        );
      }

      // 5. Mark session fully unauthenticated and permit another login
      _state = SessionState.unauthenticated;
      syncEngine?.unblockSync();
    } catch (e, st) {
      // Step 10: If any operation fails, retain the marker and remain in cleanup-failed lockdown
      _state = SessionState.cleanupFailed;
      throw SessionSecurityException(
        'Secure session teardown failed: $e',
        cause: e,
        stackTrace: st,
      );
    } finally {
      _isLoggingOut = false;
      _activeLogoutFuture = null;
    }
  }

  /// Verifies that all user-owned Hive boxes and sync queues are completely empty.
  /// Throws [SessionSecurityException] if any residual data remains.
  Future<void> verifyStorageIsolated() async {
    for (final box in userBoxes) {
      if (box.isNotEmpty) {
        throw SessionSecurityException(
          'Storage isolation verification failed: box "${box.name}" still contains ${box.length} records.',
        );
      }
    }

    final activeOps = await syncQueue.count();
    if (activeOps > 0) {
      throw SessionSecurityException(
        'Storage isolation verification failed: sync queue still contains $activeOps pending operations.',
      );
    }

    if (syncQueue is HiveSyncQueue) {
      final quarOps = await (syncQueue as HiveSyncQueue).quarantinedCount();
      if (quarOps > 0) {
        throw SessionSecurityException(
          'Storage isolation verification failed: quarantine still contains $quarOps records.',
        );
      }
    }
  }

  /// For testing purposes: allows resetting the failed state after verifying fail-closed locks.
  void resetCleanupFailureForTesting() {
    _state = SessionState.unauthenticated;
  }
}
