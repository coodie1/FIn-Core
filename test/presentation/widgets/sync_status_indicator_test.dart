import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/presentation/widgets/sync_status_indicator.dart';

class _NoOpSyncTransport implements ISyncTransport {
  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async =>
      {'entities': <String, dynamic>{}, 'server_version': sinceVersion, 'has_more': false};

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async =>
      {'accepted': <Map<String, dynamic>>[], 'conflicts': <Map<String, dynamic>>[], 'server_version': 0};
}

void main() {
  group('SyncStatusIndicator honest status mapping', () {
    test('signed-out mode always shows Local only, never Synced', () {
      final status = SyncStatus(
        state: SyncState.idle,
        pendingOperationsCount: 0,
        lastSyncTime: DateTime(2026, 12, 27, 10, 0),
        lastSyncedWorkspaceId: 'ws-1',
      );
      final display = SyncStatusIndicator.resolveDisplay(
        status,
        isAuthenticated: false,
        activeWorkspaceId: 'ws-1',
      );
      expect(display.label, equals('Local only'));
      expect(display.label, isNot(equals('Synced')));
    });

    test('signed-in idle with no completed sync shows Not synced', () {
      const status = SyncStatus(state: SyncState.idle, pendingOperationsCount: 0);
      final display = SyncStatusIndicator.resolveDisplay(
        status,
        isAuthenticated: true,
        activeWorkspaceId: 'ws-1',
      );
      expect(display.label, equals('Not synced'));
    });

    test('signed-in idle shows Synced only for the workspace that actually synced', () {
      final status = SyncStatus(
        state: SyncState.idle,
        pendingOperationsCount: 0,
        lastSyncTime: DateTime(2026, 12, 27, 10, 0),
        lastSyncedWorkspaceId: 'ws-a',
      );
      final syncedWs = SyncStatusIndicator.resolveDisplay(
        status,
        isAuthenticated: true,
        activeWorkspaceId: 'ws-a',
      );
      expect(syncedWs.label, equals('Synced'));

      final otherWs = SyncStatusIndicator.resolveDisplay(
        status,
        isAuthenticated: true,
        activeWorkspaceId: 'ws-b',
      );
      expect(otherWs.label, equals('Not synced'));
    });

    test('pending, pulling, pushing, offline, error, and conflict remain distinct', () {
      final now = DateTime(2026, 12, 27, 10, 0);
      expect(
        SyncStatusIndicator.resolveDisplay(
          SyncStatus(
            state: SyncState.idle,
            pendingOperationsCount: 3,
            lastSyncTime: now,
            lastSyncedWorkspaceId: 'ws-a',
          ),
          isAuthenticated: true,
          activeWorkspaceId: 'ws-a',
        ).label,
        equals('3 pending'),
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          const SyncStatus(state: SyncState.pulling),
          isAuthenticated: true,
          activeWorkspaceId: 'ws-a',
        ).label,
        equals('Syncing...'),
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          const SyncStatus(state: SyncState.offline),
          isAuthenticated: true,
          activeWorkspaceId: 'ws-a',
        ).label,
        equals('Offline'),
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          const SyncStatus(state: SyncState.offline, pendingOperationsCount: 2),
          isAuthenticated: true,
          activeWorkspaceId: 'ws-a',
        ).label,
        equals('2 queued'),
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          const SyncStatus(state: SyncState.error, lastError: 'HTTP 500'),
          isAuthenticated: true,
          activeWorkspaceId: 'ws-a',
        ).label,
        equals('Sync error'),
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          const SyncStatus(state: SyncState.resolvingConflicts),
          isAuthenticated: true,
          activeWorkspaceId: 'ws-a',
        ).label,
        equals('Conflict'),
      );
    });

    testWidgets('widget renders Local only when signed out and clears stale Synced on blockSync',
        (tester) async {
      final engine = SyncEngine(
        queue: InMemorySyncQueue(),
        transport: _NoOpSyncTransport(),
        onApplyPulledEntities: (_, __) async {},
        isAuthenticated: () => true,
        getActiveUserId: () => 'u-1',
      );
      addTearDown(engine.dispose);

      // Simulate a completed sync on ws-a
      final res = await engine.synchronize('ws-a');
      expect(res.success, isTrue, reason: res.error);
      expect(engine.status.lastSyncedWorkspaceId, equals('ws-a'));
      expect(engine.status.lastSyncTime, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SyncStatusIndicator(
              syncEngine: engine,
              activeWorkspaceId: 'ws-a',
              isAuthenticated: false,
            ),
          ),
        ),
      );
      expect(find.text('Local only'), findsOneWidget);
      expect(find.text('Synced'), findsNothing);

      // Now simulate signed-in view before logout
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SyncStatusIndicator(
              syncEngine: engine,
              activeWorkspaceId: 'ws-a',
              isAuthenticated: true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Synced'), findsOneWidget);

      // blockSync (called on logout/account switch) must clear stale Synced metadata
      engine.blockSync();
      await tester.pump();
      await tester.pump();
      expect(engine.status.lastSyncTime, isNull);
      expect(engine.status.lastSyncedWorkspaceId, isNull);
      expect(find.text('Not synced'), findsOneWidget);
      expect(find.text('Synced'), findsNothing);
    });
  });
}
