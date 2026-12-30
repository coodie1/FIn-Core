import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/encryption_service.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/security/workspace_access_controller.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/core/sync/sync_websocket_client.dart';
import 'package:udhar_book/core/workspaces/active_workspace_controller.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/presentation/home/home_dashboard_widgets.dart';
import 'package:udhar_book/presentation/udhar_app.dart';
import 'package:udhar_book/presentation/widgets/sync_status_indicator.dart';
import 'package:udhar_book/theme/app_theme.dart';

class _MemPerson implements IPersonRepository {
  _MemPerson(List<Person> seed) : items = List.of(seed);
  final List<Person> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((p) => p.id == id);
  @override
  Future<List<Person>> getAll() async => List.of(items);
  @override
  Future<Person?> getById(String id) async =>
      items.where((p) => p.id == id).firstOrNull;
  @override
  Future<void> save(Person person) async {
    items.removeWhere((p) => p.id == person.id);
    items.add(person);
  }
}

class _MemTx implements ITransactionRepository {
  _MemTx(List<LedgerTransaction> seed) : items = List.of(seed);
  final List<LedgerTransaction> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((t) => t.id == id);
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async =>
      workspaceId == null
          ? List.of(items)
          : items.where((t) => t.workspaceId == workspaceId).toList();
  @override
  Future<LedgerTransaction?> getById(String id) async =>
      items.where((t) => t.id == id).firstOrNull;
  @override
  Future<void> save(LedgerTransaction transaction) async {
    items.removeWhere((t) => t.id == transaction.id);
    items.add(transaction);
  }
}

class _MemWs implements IWorkspaceRepository {
  _MemWs(List<Workspace> seed) : items = List.of(seed);
  final List<Workspace> items;
  @override
  Future<void> delete(String id) async => items.removeWhere((w) => w.id == id);
  @override
  Future<List<Workspace>> getAll() async => List.of(items);
  @override
  Future<Workspace?> getById(String id) async =>
      items.where((w) => w.id == id).firstOrNull;
  @override
  Future<void> save(Workspace workspace) async {
    items.removeWhere((w) => w.id == workspace.id);
    items.add(workspace);
  }
}

class _MemExp implements ISharedExpenseRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<SharedExpense>> getAll({String? workspaceId}) async => [];
  @override
  Future<void> save(SharedExpense expense) async {}
}

class _MemSet implements ISettlementRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<Settlement>> getAll() async => [];
  @override
  Future<void> save(Settlement settlement) async {}
}

class _MemRem implements IReminderRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<ScheduledReminder>> getAll() async => [];
  @override
  Future<List<ScheduledReminder>> getPendingReminders() async => [];
  @override
  Future<void> save(ScheduledReminder reminder) async {}
}

class _MemBill implements IRecurringBillRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<RecurringBill>> getAll({String? workspaceId}) async => [];
  @override
  Future<RecurringBill?> getById(String id) async => null;
  @override
  Future<void> save(RecurringBill bill) async {}
}

class _MemBudget implements IBudgetRepository {
  @override
  Future<void> delete(String id) async {}
  @override
  Future<List<CategoryBudget>> getAll(
          {String? workspaceId, int? month, int? year}) async =>
      [];
  @override
  Future<CategoryBudget?> getById(String id) async => null;
  @override
  Future<void> save(CategoryBudget budget) async {}
}

void main() {
  const realWsUuid = '11111111-1111-4111-8111-111111111111';

  group('Phase 8D.6 Cloud Sync Status Integration', () {
    test('resolveDisplay preserves all 11 PR #37 states and rejects placeholder Synced', () {
      const idle = SyncStatus(state: SyncState.idle);

      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: false,
          activeWorkspaceId: '',
        ).label,
        'Local only',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: false,
          activeWorkspaceId: '',
          isSigningIn: true,
        ).label,
        'Signing in',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: true,
          activeWorkspaceId: realWsUuid,
          workspaceStatus: WorkspaceInitStatus.loading,
        ).label,
        'Loading workspaces',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: true,
          activeWorkspaceId: realWsUuid,
          workspaceStatus: WorkspaceInitStatus.creating,
        ).label,
        'Creating workspace',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: true,
          activeWorkspaceId: '',
          workspaceStatus: WorkspaceInitStatus.needsSelection,
        ).label,
        'Select workspace',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: true,
          activeWorkspaceId: realWsUuid,
          realtimeState: RealtimeConnectionState.connecting,
        ).label,
        'Connecting',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: true,
          activeWorkspaceId: realWsUuid,
          workspaceStatus: WorkspaceInitStatus.sessionExpired,
        ).label,
        'Session expired',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: true,
          activeWorkspaceId: realWsUuid,
          workspaceStatus: WorkspaceInitStatus.accessRevoked,
        ).label,
        'Access revoked',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: true,
          activeWorkspaceId: realWsUuid,
          workspaceStatus: WorkspaceInitStatus.failed,
        ).label,
        'Sync failed',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          idle,
          isAuthenticated: true,
          activeWorkspaceId: realWsUuid,
        ).label,
        'Not synced',
      );

      // Must NEVER claim Synced for placeholder 'default-workspace' even with lastSyncTime.
      final syncedPlaceholder = SyncStatus(
        state: SyncState.idle,
        lastSyncTime: DateTime.now(),
        lastSyncedWorkspaceId: 'default-workspace',
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          syncedPlaceholder,
          isAuthenticated: true,
          activeWorkspaceId: 'default-workspace',
        ).label,
        'Not synced',
      );

      // Valid UUID + matching lastSyncedWorkspaceId + idle + empty queue => Synced.
      final syncedReal = SyncStatus(
        state: SyncState.idle,
        lastSyncTime: DateTime.now(),
        lastSyncedWorkspaceId: realWsUuid,
      );
      expect(
        SyncStatusIndicator.resolveDisplay(
          syncedReal,
          isAuthenticated: true,
          activeWorkspaceId: realWsUuid,
        ).label,
        'Synced',
      );
    });

    testWidgets('HomeHeader renders compact cloud state and excludes deprecated marketing copy', (tester) async {
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('udhar_8d6_hdr_'),
      );
      await tester.runAsync(() async {
        Hive.init(dir!.path);
      });
      final cipher = await tester.runAsync(
        () => HiveEncryptionService(keyStore: InMemorySecureKeyStore()).getCipher(),
      );
      final qBox = await tester.runAsync(
        () => Hive.openBox<String>('q_8d6', encryptionCipher: cipher),
      );
      final qrBox = await tester.runAsync(
        () => Hive.openBox<String>('qr_8d6', encryptionCipher: cipher),
      );
      final accBox = await tester.runAsync(
        () => Hive.openBox<String>('acc_8d6', encryptionCipher: cipher),
      );

      final syncQueue = HiveSyncQueue(qBox!, quarantineBox: qrBox!);
      final auth = AuthSessionService(apiBaseUrl: 'http://localhost:8080');
      final engine = SyncEngine(
        queue: syncQueue,
        transport: HttpSyncTransport(baseUrl: 'http://localhost:8080'),
        isAuthenticated: () => auth.isAuthenticated,
        getActiveUserId: () => auth.currentUser?.id,
        onApplyPulledEntities: (_, __) async {},
      );
      final access = WorkspaceAccessController(
        store: HiveWorkspaceAccessStore(accBox!),
      );
      final sec = SessionSecurityManager(
        authService: auth,
        userBoxes: [qBox],
        syncQueue: syncQueue,
        syncEngine: engine,
        markerStore: InMemoryCleanupMarkerStore(),
      );

      addTearDown(() async {
        await Hive.close();
        if (dir!.existsSync()) await dir.delete(recursive: true);
      });

      final ws = Workspace(id: realWsUuid, name: 'Personal');
      final ali = Person(id: 'p-ali', name: 'Ali Raza');
      final tx = LedgerTransaction(
        id: 't-1',
        workspaceId: ws.id,
        type: TransactionType.debtGiven,
        description: 'Dinner at Kolachi',
        amount: Money.fromRupees(4500),
        parties: [
          TransactionParty(
            personId: ali.id,
            role: PartyRole.recipient,
            amount: Money.fromRupees(4500),
          ),
        ],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthSessionService>.value(value: auth),
            ChangeNotifierProvider<WorkspaceAccessController>.value(value: access),
            Provider<SessionSecurityManager>.value(value: sec),
            Provider<SyncEngine>.value(value: engine),
            Provider<ISyncQueue>.value(value: syncQueue),
            Provider<IPersonRepository>.value(value: _MemPerson([ali])),
            Provider<ITransactionRepository>.value(value: _MemTx([tx])),
            Provider<IWorkspaceRepository>.value(value: _MemWs([ws])),
            Provider<ISharedExpenseRepository>.value(value: _MemExp()),
            Provider<ISettlementRepository>.value(value: _MemSet()),
            Provider<IReminderRepository>.value(value: _MemRem()),
            Provider<IRecurringBillRepository>.value(value: _MemBill()),
            Provider<IBudgetRepository>.value(value: _MemBudget()),
            Provider<ILlmGateway>.value(value: MockLlmGateway()),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const UdharApp(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Local-only startup shows honest status and excludes deprecated marketing copy.
      expect(find.text('Local only'), findsOneWidget);
      expect(find.textContaining('Automated Bot Reminders'), findsNothing);
      expect(find.textContaining('ZERO AWKWARDNESS'), findsNothing);
      expect(find.textContaining('FINANCIAL CLARITY'), findsNothing);
      expect(find.textContaining('Every rupee accounted for'), findsNothing);

      // HomeHeader renders signing-in state cleanly without hardcoding Local only.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: HomeHeader(
              displayName: 'Umair',
              workspaces: [ws],
              activeWorkspaceName: ws.name,
              onWorkspaceChanged: (_) {},
              syncEngine: engine,
              isAuthenticated: false,
              isSigningIn: true,
              activeWorkspaceId: realWsUuid,
              onAvatarTap: () {},
              now: DateTime(2026, 12, 30, 10, 0),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Signing in'), findsOneWidget);
      expect(find.text('Local only'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('AppTheme snackBarTheme preserves Manrope fontFamily', () {
      expect(
        AppTheme.darkTheme.snackBarTheme.contentTextStyle?.fontFamily,
        AppTheme.fontFamily,
      );
    });
  });
}
