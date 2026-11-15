import 'dart:async';
import 'dart:io';
import 'package:hive/hive.dart';
import 'encryption_service.dart';
import '../sync/sync_engine.dart';
import '../sync/sync_queue.dart';
import '../../features/auth/auth_session_service.dart';

/// States of the user session security lifecycle.
enum SessionState {
  unauthenticated,
  authenticated,
  loggingOut,
  cleanupFailed,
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

  SessionState _state = SessionState.unauthenticated;
  bool _isLoggingOut = false;
  Future<void>? _activeLogoutFuture;
  final Set<dynamic> _realtimeConnections = {};

  SessionSecurityManager({
    required this.authService,
    required this.userBoxes,
    required this.syncQueue,
    this.syncEngine,
    ICleanupMarkerStore? markerStore,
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
  bool get isLoggingOut => _isLoggingOut;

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
    _state = SessionState.authenticated;
    syncEngine?.unblockSync();
  }

  /// Inspects persistent marker and storage isolation on application startup.
  /// If an interrupted logout or contaminated storage is detected, completes
  /// the full teardown sequence before permitting any authentication or UI.
  Future<void> performStartupRecovery() async {
    final isPending = await markerStore.isCleanupPending();
    if (!isPending) {
      // Marker is not pending.
      // But verify that if the session is unauthenticated, no residual user data is present.
      if (!authService.isAuthenticated) {
        bool hasResidual = false;
        for (final box in userBoxes) {
          if (box.isNotEmpty) {
            hasResidual = true;
            break;
          }
        }
        if (!hasResidual && (await syncQueue.count() > 0)) {
          hasResidual = true;
        }
        if (hasResidual) {
          await _executeCleanupSteps();
        }
      }
      return;
    }

    // Interrupted logout detected!
    _state = SessionState.loggingOut;
    try {
      await _executeCleanupSteps();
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

  /// Centralized secure logout sequence with concurrency locking and fail-closed semantics.
  Future<void> logout() {
    // Prevent overlapping concurrent logout executions: reuse in-flight future
    if (_isLoggingOut && _activeLogoutFuture != null) {
      return _activeLogoutFuture!;
    }

    _isLoggingOut = true;
    _activeLogoutFuture = _executeTeardown();
    return _activeLogoutFuture!;
  }

  Future<void> _executeCleanupSteps() async {
    // 1. Block new sync work immediately
    syncEngine?.blockSync();

    // 2. Cancel or invalidate in-flight sync requests
    syncEngine?.cancelInFlightSync();

    // 3. Close authenticated network connections (e.g. WebSockets)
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

    // 4. Invalidate authenticated in-memory state
    authService.clearSessionMemory();

    // 5. Clear all user-owned Hive repositories
    for (final box in userBoxes) {
      await box.clear();
      await box.flush();
    }

    // 6. Clear active sync queue
    await syncQueue.clear();

    // 7. Clear quarantine storage if supported
    if (syncQueue is HiveSyncQueue) {
      await (syncQueue as HiveSyncQueue).clearQuarantine();
    }

    // 8. Verify cleanup completion: confirm zero residual records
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
