import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/encryption_service.dart';
import 'package:udhar_book/core/security/workspace_access_controller.dart';
import 'package:udhar_book/core/sync/entity_sync_wire_adapters.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/statements/statement_builder_service.dart';
import 'package:udhar_book/features/statements/statement_export_dialog.dart';
import 'package:udhar_book/features/statements/statement_models.dart';

class _FakeSecureKeyStore implements DeletableSecureKeyStore {
  final Map<String, String> _data = {};
  bool failWrites = false;

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('Simulated secure storage failure.');
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (failWrites) throw StateError('Simulated secure storage delete failure.');
    _data.remove(key);
  }
}

class _ScriptedSyncTransport implements ISyncTransport {
  final Future<Map<String, dynamic>> Function(String wsId) onPull;
  final List<String> pulledWorkspaces = [];
  final List<String> pushedWorkspaces = [];

  _ScriptedSyncTransport({required this.onPull});

  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) {
    pulledWorkspaces.add(workspaceId);
    return onPull(workspaceId);
  }

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async {
    pushedWorkspaces.add(workspaceId);
    return {
      'accepted': <Map<String, dynamic>>[],
      'conflicts': <Map<String, dynamic>>[],
      'server_version': 1,
    };
  }
}

PendingSyncOperation _makeOp({
  required String id,
  required String wsId,
  required String userId,
}) {
  return PendingSyncOperation(
    id: id,
    entityType: 'transaction',
    entityId: 'tx-$id',
    action: 'upsert',
    snapshot: {'description': 'Entry $id', 'amount_paisa': 10000},
    clientVersion: 1,
    createdAt: DateTime.utc(2026, 12, 28),
    workspaceId: wsId,
    userId: userId,
  );
}

void main() {
  group('Workspace membership revocation protection (Tasks 1–4)', () {
    test('parseErrorCode distinguishes WORKSPACE_MEMBERSHIP_REVOKED from ordinary 403/401/5xx', () {
      final revoked = SyncHttpException(
        statusCode: 403,
        errorCode: SyncHttpException.parseErrorCode(
          jsonEncode({'error': {'code': 'WORKSPACE_MEMBERSHIP_REVOKED'}}),
        ),
        message: 'Not a workspace member.',
      );
      expect(revoked.isWorkspaceMembershipRevoked, isTrue);

      final actionDenied = SyncHttpException(
        statusCode: 403,
        errorCode: SyncHttpException.parseErrorCode(
          jsonEncode({'error': {'code': 'FORBIDDEN'}}),
        ),
        message: 'Insufficient permissions.',
      );
      expect(actionDenied.isWorkspaceMembershipRevoked, isFalse);

      final authFail = SyncHttpException(
        statusCode: 401,
        errorCode: SyncHttpException.parseErrorCode(
          jsonEncode({'error': {'code': 'UNAUTHORIZED'}}),
        ),
        message: 'Expired token.',
      );
      expect(authFail.isWorkspaceMembershipRevoked, isFalse);

      final malformed = SyncHttpException(
        statusCode: 403,
        errorCode: SyncHttpException.parseErrorCode('not-json'),
        message: 'Gateway error.',
      );
      expect(malformed.isWorkspaceMembershipRevoked, isFalse);

      final serverErr = SyncHttpException(
        statusCode: 503,
        errorCode: SyncHttpException.parseErrorCode(
          jsonEncode({'error': {'code': 'SERVICE_UNAVAILABLE'}}),
        ),
        message: 'DB outage.',
      );
      expect(serverErr.isWorkspaceMembershipRevoked, isFalse);
    });

    test('C, I, J, K, L, M, O, P, Q: revocation restricts W, preserves queue, isolates X, ignores transient/action errors, persists across restart, guards stale gens, and restores safely', () async {
      final tempDir = await Directory.systemTemp.createTemp('ub_ws_access_');
      addTearDown(() async {
        await Hive.close();
        if (tempDir.existsSync()) await tempDir.delete(recursive: true);
      });
      Hive.init(tempDir.path);
      final box = await Hive.openBox<String>(HiveWorkspaceAccessStore.defaultBoxName);
      final controller = WorkspaceAccessController(store: HiveWorkspaceAccessStore(box));

      final queue = InMemorySyncQueue();
      await queue.enqueue(_makeOp(id: 'op-w1', wsId: 'ws-w', userId: 'acct-a'));
      await queue.enqueue(_makeOp(id: 'op-x1', wsId: 'ws-x', userId: 'acct-a'));

      // A & B: Initially authorized (offline/unknown revocation preserves access)
      expect(controller.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isFalse);
      expect(controller.isWorkspaceRestricted('ws-x', accountId: 'acct-a'), isFalse);
      // Signed-out local-only mode is never restricted
      expect(controller.isWorkspaceRestricted('ws-w', accountId: null), isFalse);

      // L & M: Ordinary 403, 401, timeout/offline, and 5xx must NOT revoke W
      Object nextError = const SyncHttpException(
        statusCode: 403,
        errorCode: 'FORBIDDEN',
        message: 'Insufficient permissions to push mutations.',
      );
      final transport = _ScriptedSyncTransport(
        onPull: (wsId) async {
          if (wsId == 'ws-w') throw nextError;
          return {'entities': <String, dynamic>{}, 'server_version': 5, 'has_more': false};
        },
      );
      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'acct-a',
        workspaceAccess: controller,
        onApplyPulledEntities: (_, __) async {},
      );
      addTearDown(engine.dispose);

      for (final nonRevokingError in <Object>[
        const SyncHttpException(statusCode: 403, errorCode: 'FORBIDDEN', message: 'Action denied'),
        const SyncHttpException(statusCode: 401, errorCode: 'UNAUTHORIZED', message: 'Expired'),
        const SyncHttpException(statusCode: 503, errorCode: 'SERVICE_UNAVAILABLE', message: 'Unavailable'),
        SyncNetworkException(message: 'Offline', cause: http.ClientException('offline')),
      ]) {
        nextError = nonRevokingError;
        final res = await engine.synchronize('ws-w');
        expect(res.success, isFalse);
        expect(controller.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isFalse);
      }

      // C: Confirmed WORKSPACE_MEMBERSHIP_REVOKED restricts W
      nextError = const SyncHttpException(
        statusCode: 403,
        errorCode: kWorkspaceMembershipRevokedCode,
        message: 'Not a workspace member.',
      );
      final revokedRes = await engine.synchronize('ws-w');
      expect(revokedRes.success, isFalse);
      expect(controller.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isTrue);
      expect(engine.status.state, equals(SyncState.error));

      // J & Q: Pending op for W is preserved and NOT dispatched on subsequent sync
      transport.pulledWorkspaces.clear();
      transport.pushedWorkspaces.clear();
      final blockedRes = await engine.synchronize('ws-w');
      expect(blockedRes.success, isFalse);
      expect(transport.pulledWorkspaces, isEmpty);
      expect(transport.pushedWorkspaces, isEmpty);
      final remainingW = await queue.peekBatch(limit: 10, workspaceId: 'ws-w');
      expect(remainingW.map((o) => o.id), equals(['op-w1']));

      // K: Authorized workspace X continues synchronizing normally
      final xRes = await engine.synchronize('ws-x');
      expect(xRes.success, isTrue);
      expect(transport.pulledWorkspaces, equals(['ws-x']));

      // N: Account B does not inherit Account A's restrictions
      expect(controller.isWorkspaceRestricted('ws-w', accountId: 'acct-b'), isFalse);

      // P: Stale async response (observedGeneration < currentGeneration) is ignored
      final staleRestored = await controller.restoreAccess(
        accountId: 'acct-a',
        workspaceId: 'ws-w',
        observedGeneration: 0, // stale!
        verifiedRole: 'editor',
      );
      expect(staleRestored, isFalse);
      expect(controller.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isTrue);

      // I: Restart preserves restriction from encrypted Hive storage
      final reloadedController = WorkspaceAccessController(
        store: HiveWorkspaceAccessStore(box),
      );
      expect(reloadedController.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isTrue);
      expect(reloadedController.isWorkspaceRestricted('ws-x', accountId: 'acct-a'), isFalse);

      // O: Authoritative readmission as viewer restores read access,
      // but blocks blind replay of queued write mutation op-w1!
      final currentGen = controller.generationFor('acct-a', 'ws-w');
      final readmitted = await engine.restoreWorkspaceAccessAfterVerification(
        workspaceId: 'ws-w',
        verifiedRole: 'viewer',
        observedGeneration: currentGen,
      );
      expect(readmitted, isTrue);
      expect(controller.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isFalse);
      expect(controller.canPushToWorkspace('ws-w', accountId: 'acct-a'), isFalse);

      // Pull succeeds on readmitted viewer workspace, push is skipped, op-w1 preserved!
      final viewerTransport = _ScriptedSyncTransport(
        onPull: (_) async => {'entities': <String, dynamic>{}, 'server_version': 9, 'has_more': false},
      );
      final viewerEngine = SyncEngine(
        queue: queue,
        transport: viewerTransport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'acct-a',
        workspaceAccess: controller,
        onApplyPulledEntities: (_, __) async {},
      );
      addTearDown(viewerEngine.dispose);
      final afterReadmit = await viewerEngine.synchronize('ws-w');
      expect(afterReadmit.success, isTrue);
      expect(viewerTransport.pushedWorkspaces, isEmpty);
      expect((await queue.peekBatch(limit: 10, workspaceId: 'ws-w')).length, equals(1));
    });

    test('Persistence failure keeps restriction active in memory without deleting data', () async {
      final failingStore = InMemoryWorkspaceAccessStore()..failWrites = true;
      final controller = WorkspaceAccessController(store: failingStore);

      final applied = await controller.markRevoked(
        accountId: 'acct-a',
        workspaceId: 'ws-w',
        observedGeneration: 0,
      );
      expect(applied, isTrue);
      expect(controller.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isTrue);
      expect(controller.lastPersistenceError, isNotNull);
    });

    testWidgets('D, E, F, G, H: already-open StatementExportDialog blocks revoked workspace export and filters W from General Ledger & customer statements', (tester) async {
      final access = WorkspaceAccessController();
      final wsW = Workspace(id: 'ws-w', name: 'Secret Workspace');
      final alice = Person(id: 'alice-1', name: 'Alice');
      final txs = [
        LedgerTransaction(
          id: 'tx-w',
          workspaceId: 'ws-w',
          type: TransactionType.debtGiven,
          description: 'Restricted W entry',
          amount: Money.fromPaisa(900000),
          parties: [TransactionParty(personId: alice.id, role: PartyRole.recipient)],
        ),
        LedgerTransaction(
          id: 'tx-x',
          workspaceId: 'ws-x',
          type: TransactionType.debtGiven,
          description: 'Allowed X entry',
          amount: Money.fromPaisa(150000),
          parties: [TransactionParty(personId: alice.id, role: PartyRole.recipient)],
        ),
      ];

      // Open explicit workspace statement dialog while W is authorized
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showStatementExportDialog(
                  context,
                  workspace: wsW,
                  transactions: txs,
                  accessController: access,
                  accountId: 'acct-a',
                ),
                child: const Text('Open W'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open W'));
      await tester.pumpAndSettle();
      expect(find.text('Preview / Download PDF'), findsOneWidget);

      // Revoke W while dialog is STILL OPEN -> immediately blocks export!
      await access.markRevoked(
        accountId: 'acct-a',
        workspaceId: 'ws-w',
        observedGeneration: 0,
      );
      await tester.pumpAndSettle();
      expect(find.text('Workspace Access Revoked'), findsOneWidget);
      expect(find.text('Preview / Download PDF'), findsNothing);

      // D, F, G: General Ledger & customer statements exclude W totals
      final allowedOnly = txs
          .where((t) => !access.isWorkspaceRestricted(t.workspaceId!, accountId: 'acct-a'))
          .toList();
      final gl = StatementBuilderService.buildWorkspaceStatement(
        workspace: Workspace(name: 'General Ledger'),
        allTransactions: allowedOnly,
        sharedExpenses: const [],
        recurringBills: const [],
        period: StatementPeriod.allTime,
        filterByWorkspace: false,
      );
      expect(gl.items.length, equals(1));
      expect(gl.totalDebit, equals(Money.fromPaisa(150000)));

      final customerReport = StatementBuilderService.buildPersonStatement(
        person: alice,
        allTransactions: allowedOnly,
        period: StatementPeriod.allTime,
      );
      expect(customerReport.items.length, equals(1));
      expect(customerReport.closingBalance, equals(Money.fromPaisa(150000)));
      // Underlying source list still intact (no destructive deletion)
      expect(txs.length, equals(2));
    });

    test('Task 2: Hive write failure persists durable backup marker across restart; dual failure reports non-durable; corrupt metadata fails closed', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ub_ws_backup_');
      try {
        Hive.init(tmpDir.path);
        final box = await Hive.openBox<String>('ws_access_task2_box');
        final backupStore = _FakeSecureKeyStore();
        final hiveStore = HiveWorkspaceAccessStore(box)..failWrites = true;

        final c1 = WorkspaceAccessController(
          store: hiveStore,
          backupMarkerStore: backupStore,
        );
        await c1.markRevoked(
          accountId: 'acct-a',
          workspaceId: 'ws-revoked',
          observedGeneration: 0,
        );
        expect(c1.isWorkspaceRestricted('ws-revoked', accountId: 'acct-a'), isTrue);
        expect(c1.isRestrictionDurable('ws-revoked', accountId: 'acct-a'), isTrue);
        expect(c1.hasNonDurableRestriction, isFalse);

        // Recreate controller (simulates full app restart while Hive lacked the write).
        final c2 = WorkspaceAccessController(
          store: HiveWorkspaceAccessStore(box),
          backupMarkerStore: backupStore,
        );
        await c2.loadBackupMarkers();
        expect(c2.isWorkspaceRestricted('ws-revoked', accountId: 'acct-a'), isTrue);
        // Other workspaces and Account B remain unrestricted.
        expect(c2.isWorkspaceRestricted('ws-ok', accountId: 'acct-a'), isFalse);
        expect(c2.isWorkspaceRestricted('ws-revoked', accountId: 'acct-b'), isFalse);

        // Dual failure (Hive + backup marker both fail) honestly reports non-durable.
        final failingBackup = _FakeSecureKeyStore()..failWrites = true;
        final cDual = WorkspaceAccessController(
          store: HiveWorkspaceAccessStore(box)..failWrites = true,
          backupMarkerStore: failingBackup,
        );
        await cDual.markRevoked(
          accountId: 'acct-a',
          workspaceId: 'ws-nondurable',
          observedGeneration: 0,
        );
        expect(cDual.isWorkspaceRestricted('ws-nondurable', accountId: 'acct-a'), isTrue);
        expect(cDual.isRestrictionDurable('ws-nondurable', accountId: 'acct-a'), isFalse);
        expect(cDual.hasNonDurableRestriction, isTrue);

        // Corrupted Hive metadata fails closed for authenticated account only.
        await box.put('acct-corrupt', '{not valid json');
        final cCorrupt = WorkspaceAccessController(
          store: HiveWorkspaceAccessStore(box),
        );
        expect(cCorrupt.isAccountMetadataCorrupted('acct-corrupt'), isTrue);
        expect(cCorrupt.isWorkspaceRestricted('ws-any', accountId: 'acct-corrupt'), isTrue);
        expect(cCorrupt.canPushToWorkspace('ws-any', accountId: 'acct-corrupt'), isFalse);
        expect(cCorrupt.isWorkspaceRestricted('ws-any', accountId: null), isFalse);
        expect(cCorrupt.isAccountMetadataCorrupted('acct-clean'), isFalse);
        await box.close();
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    test('Task 3: Settlement & ScheduledReminder preserve workspaceId across wire/JSON while remaining legacy-compatible', () {
      const wsId = '11111111-1111-4111-8111-111111111111';
      final sLocal = SettlementSyncWireAdapter.wireToLocal({
        'id': 'set-1',
        'workspace_id': wsId,
        'from_person_id': 'p1',
        'to_person_id': 'p2',
        'amount_paisa': 50000,
        'created_at': '2026-12-28T00:00:00Z',
      });
      expect(sLocal.workspaceId, equals(wsId));
      final sRoundTrip = Settlement.fromJson(sLocal.toJson());
      expect(sRoundTrip.workspaceId, equals(wsId));
      // Legacy Settlement without workspaceId remains valid and null.
      final sLegacy = Settlement.fromJson({
        'schemaVersion': 1,
        'id': 'set-legacy',
        'fromPersonId': 'p1',
        'toPersonId': 'p2',
        'amount': Money.fromPaisa(10000).toJson(),
        'createdAt': '2026-12-20T00:00:00Z',
        'isDemo': false,
      });
      expect(sLegacy.workspaceId, isNull);

      final rLocal = ReminderSyncWireAdapter.wireToLocal({
        'id': 'rem-1',
        'workspace_id': wsId,
        'recipient_name': 'Ali',
        'amount_paisa': 250000,
        'reason': 'Dinner',
        'scheduled_date': '2026-12-30T00:00:00Z',
        'interval_label': '3 Days',
        'reference_id': 'UB-1234',
        'status': 'scheduled',
        'created_at': '2026-12-28T00:00:00Z',
      });
      expect(rLocal.workspaceId, equals(wsId));
      final rRoundTrip = ScheduledReminder.fromJson(rLocal.toJson());
      expect(rRoundTrip.workspaceId, equals(wsId));
      // Legacy ScheduledReminder without workspaceId remains valid and null.
      final rLegacy = ScheduledReminder.fromJson({
        'id': 'rem-legacy',
        'recipientName': 'Sara',
        'amountPaisa': 50000,
        'reason': 'Tea',
        'scheduledDate': '2026-12-30T00:00:00Z',
        'intervalLabel': '3 Days',
        'referenceId': 'UB-9999',
        'status': 'scheduled',
        'createdAt': '2026-12-20T00:00:00Z',
      });
      expect(rLegacy.workspaceId, isNull);
    });

    test('Task 4: syncWorkspace discovers readmission via fetchAuthoritativeMemberships, keeps viewer write-blocked, re-reads generation, and blocks stale responses', () async {
      final queue = InMemorySyncQueue();
      final access = WorkspaceAccessController();
      await queue.enqueue(_makeOp(id: 'op-1', wsId: 'ws-w', userId: 'acct-a'));

      var shouldRevoke = true;
      Map<String, String>? serverMemberships;
      Completer<Map<String, String>?>? delayedFetch;

      final transport = _ScriptedSyncTransport(
        onPull: (wsId) async {
          if (shouldRevoke) {
            throw const SyncHttpException(
              statusCode: 403,
              errorCode: 'WORKSPACE_MEMBERSHIP_REVOKED',
              message: 'Revoked',
            );
          }
          return {'entities': <String, dynamic>{}, 'server_version': 5};
        },
      );

      final engine = SyncEngine(
        queue: queue,
        transport: transport,
        isAuthenticated: () => true,
        getActiveUserId: () => 'acct-a',
        getActiveSessionId: () => 'sess-1',
        workspaceAccess: access,
        fetchAuthoritativeMemberships: () async {
          if (delayedFetch != null) return delayedFetch.future;
          return serverMemberships;
        },
        onApplyPulledEntities: (_, __) async {},
      );

      // 1. Confirmed revocation restricts workspace and preserves queued op.
      final res1 = await engine.synchronize('ws-w');
      expect(res1.success, isFalse);
      expect(access.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isTrue);
      expect((await queue.peekBatch(workspaceId: 'ws-w')).length, equals(1));

      // 2. Readmitted as viewer -> synchronize discovers readmission automatically,
      // restores read access, and DOES NOT dispatch queued mutation.
      shouldRevoke = false;
      serverMemberships = {'ws-w': 'viewer'};
      final res2 = await engine.synchronize('ws-w');
      expect(res2.success, isTrue);
      expect(access.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isFalse);
      expect(access.canPushToWorkspace('ws-w', accountId: 'acct-a'), isFalse);
      expect(transport.pushedWorkspaces, isEmpty);
      expect((await queue.peekBatch(workspaceId: 'ws-w')).length, equals(1));

      // 3. Revoked again, then test that a subsequent revocation inside the SAME
      // sync cycle after readmission is NOT discarded as stale (generation refreshed).
      await access.markRevoked(
        accountId: 'acct-a',
        workspaceId: 'ws-w',
        observedGeneration: access.generationFor('acct-a', 'ws-w'),
      );
      shouldRevoke = true; // pull throws WORKSPACE_MEMBERSHIP_REVOKED again
      serverMemberships = {'ws-w': 'editor'};
      final res3 = await engine.synchronize('ws-w');
      expect(res3.success, isFalse);
      expect(access.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isTrue);

      // 4. Stale membership response racing behind newer revocation cannot unlock it.
      delayedFetch = Completer<Map<String, String>?>();
      final reconcileFuture = engine.reconcileRestrictedWorkspaces();
      final genDuringFetch = access.generationFor('acct-a', 'ws-w');
      await access.markRevoked(
        accountId: 'acct-a',
        workspaceId: 'ws-w',
        observedGeneration: genDuringFetch,
      );
      delayedFetch.complete({'ws-w': 'editor'});
      final restoredCount = await reconcileFuture;
      expect(restoredCount, equals(0));
      expect(access.isWorkspaceRestricted('ws-w', accountId: 'acct-a'), isTrue);
    });
  });
}
