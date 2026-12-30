import 'dart:convert';
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'core/config/api_config.dart';
import 'core/sync/entity_sync_wire_adapters.dart';
import 'core/sync/http_sync_transport.dart';
import 'core/sync/sync_engine.dart';
import 'core/sync/sync_queue.dart';
import 'core/sync/sync_websocket_client.dart';
import 'core/workspaces/active_workspace_controller.dart';
import 'core/workspaces/local_data_migration_service.dart';
import 'data/repositories/hive_repositories.dart';
import 'data/repositories/hybrid_repositories.dart';
import 'data/seed_data.dart';
import 'domain/repositories/repositories.dart';
import 'features/auth/auth_session_service.dart';
import 'features/auth/firebase_auth_gateway.dart';
import 'features/auth/secure_session_store.dart';
import 'features/nlp/llm_gateway.dart';
import 'presentation/udhar_app.dart';
import 'core/security/encryption_service.dart';
import 'core/security/session_security_manager.dart';
import 'core/security/workspace_access_controller.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Resolve and validate API_BASE_URL fail-closed before network or storage setup.
  final String apiBaseUrl;
  try {
    apiBaseUrl = ApiConfig.resolve();
  } catch (e) {
    runApp(AuthConfigErrorApp(
      title: 'API Configuration Invalid',
      errorMessage: e.toString(),
    ));
    return;
  }

  // Initialize Firebase Core + Auth before user authentication flows.
  // In production release builds, missing Firebase configuration fails closed.
  final firebaseGateway = LiveFirebaseAuthGateway();
  final firebaseReady = await initializeFirebaseForStartup(
    firebaseGateway,
    requireConfigured: kReleaseMode,
  );
  if (kReleaseMode && !firebaseReady) {
    runApp(AuthConfigErrorApp(
      errorMessage: firebaseGateway.initializationError ??
          'Firebase project configuration is missing for this release build.',
    ));
    return;
  }
  if (!firebaseReady && firebaseGateway.initializationError != null) {
    developer.log(
      'Firebase initialization skipped in non-release mode: ${firebaseGateway.initializationError}',
      name: 'UdharBook.Auth',
    );
  }

  await Hive.initFlutter();

  // Platform-backed AES-256 encryption for local Hive storage
  final encryptionService = HiveEncryptionService();
  final HiveAesCipher cipher;
  try {
    cipher = await encryptionService.getCipher();
  } on SecureStorageException catch (e) {
    runApp(StorageErrorApp(errorMessage: e.message));
    return;
  }

  final Box<String> peopleBox;
  final Box<String> transactionsBox;
  final Box<String> workspacesBox;
  final Box<String> expensesBox;
  final Box<String> settlementBox;
  final Box<String> remindersBox;
  final Box<String> recurringBillsBox;
  final Box<String> budgetsBox;
  final Box<String> syncQueueBox;
  final Box<String> syncQueueQuarantineBox;
  final Box<String> syncCursorsBox;
  final Box<String> workspaceAccessBox;

  try {
    peopleBox =
        await Hive.openBox<String>('people_v1', encryptionCipher: cipher);
    transactionsBox =
        await Hive.openBox<String>('transactions_v1', encryptionCipher: cipher);
    workspacesBox =
        await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher);
    expensesBox = await Hive.openBox<String>('shared_expenses_v1',
        encryptionCipher: cipher);
    settlementBox =
        await Hive.openBox<String>('settlements_v1', encryptionCipher: cipher);
    remindersBox =
        await Hive.openBox<String>('reminders_v1', encryptionCipher: cipher);
    recurringBillsBox = await Hive.openBox<String>('recurring_bills_v1',
        encryptionCipher: cipher);
    budgetsBox =
        await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher);
    syncQueueBox =
        await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
    syncQueueQuarantineBox = await Hive.openBox<String>(
        HiveSyncQueue.defaultQuarantineBoxName,
        encryptionCipher: cipher);
    syncCursorsBox = await Hive.openBox<String>(
        HiveSyncCursorStore.defaultBoxName,
        encryptionCipher: cipher);
    workspaceAccessBox = await Hive.openBox<String>(
        HiveWorkspaceAccessStore.defaultBoxName,
        encryptionCipher: cipher);
  } catch (e) {
    runApp(StorageErrorApp(
      errorMessage:
          'Encrypted storage could not be opened safely ($e). Halting startup to prevent data corruption.',
    ));
    return;
  }

  final hivePeople = HivePersonRepository(peopleBox);
  final hiveTransactions = HiveTransactionRepository(transactionsBox);
  final hiveWorkspaces = HiveWorkspaceRepository(workspacesBox);
  final hiveExpenses = HiveSharedExpenseRepository(expensesBox);
  final reminders = HiveReminderRepository(remindersBox);
  final recurringBills = HiveRecurringBillRepository(
    recurringBillsBox,
    onCorruptRecord: (id, error, stack) {
      developer.log(
        'Recurring bill storage read error for "$id": $error',
        name: 'UdharBook.Storage',
        error: error,
        stackTrace: stack,
      );
    },
  );
  final budgets = HiveBudgetRepository(budgetsBox);

  // Cloud Sync & Auth Infrastructure
  final syncQueue = HiveSyncQueue(
    syncQueueBox,
    quarantineBox: syncQueueQuarantineBox,
  );
  final syncCursorStore = HiveSyncCursorStore(syncCursorsBox);
  final workspaceAccessController = WorkspaceAccessController(
    store: HiveWorkspaceAccessStore(
      workspaceAccessBox,
      onCorruptRecord: (accountId, error) {
        developer.log(
          'Workspace access metadata corrupted for account "$accountId": $error',
          name: 'UdharBook.Security',
          error: error,
        );
      },
    ),
    backupMarkerStore: encryptionService.keyStore,
  );
  await workspaceAccessController.loadBackupMarkers();
  final sessionStore = SecureSessionStore(keyStore: encryptionService.keyStore);
  final authService = AuthSessionService(
    apiBaseUrl: apiBaseUrl,
    firebaseGateway: firebaseGateway,
    sessionStore: sessionStore,
  );
  final syncTransport = HttpSyncTransport(
    baseUrl: apiBaseUrl,
    getAuthToken: () => authService.accessToken ?? '',
    authenticatedRequest: authService.sendAuthenticatedRequest,
  );

  final pulledBoxesByType = <String, Box<String>>{
    'person': peopleBox,
    'transaction': transactionsBox,
    'shared_expense': expensesBox,
    'workspace': workspacesBox,
    'settlement': settlementBox,
    'reminder': remindersBox,
    'recurring_bill': recurringBillsBox,
    'category_budget': budgetsBox,
  };

  final syncEngine = SyncEngine(
    queue: syncQueue,
    cursorStore: syncCursorStore,
    transport: syncTransport,
    isAuthenticated: () => authService.isAuthenticated,
    getActiveUserId: () => authService.currentUser?.id,
    getActiveSessionId: () => authService.sessionId,
    workspaceAccess: workspaceAccessController,
    fetchAuthoritativeMemberships: () async {
      if (!authService.isAuthenticated) return null;
      final res = await authService.sendAuthenticatedRequest((token) {
        final headers = <String, String>{'content-type': 'application/json'};
        if (token != null && token.isNotEmpty) {
          headers['authorization'] = 'Bearer $token';
        }
        return http.get(
          Uri.parse('$apiBaseUrl/api/v1/workspaces'),
          headers: headers,
        );
      });
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      final List<dynamic> list;
      if (decoded is Map && decoded['workspaces'] is List) {
        list = decoded['workspaces'] as List<dynamic>;
      } else if (decoded is List) {
        list = decoded;
      } else {
        return null;
      }
      final result = <String, String>{};
      for (final item in list) {
        if (item is Map) {
          final id = item['id']?.toString().trim();
          final role = item['role']?.toString().trim();
          if (id != null && id.isNotEmpty && role != null && role.isNotEmpty) {
            result[id] = role;
          }
        }
      }
      return result;
    },
    onApplyPulledEntities: (entityType, entities) async {
      await EntitySyncWireDispatcher.applyPulledEntities(
        entityType: entityType,
        entities: entities,
        boxesByCanonicalType: pulledBoxesByType,
        onError: (id, error, stack) {
          developer.log(
            'Failed to apply pulled "$entityType" ($id): $error',
            name: 'UdharBook.Sync',
            error: error,
            stackTrace: stack,
          );
        },
      );
    },
    onEntitiesAccepted: (entityType, accepted) async {
      if (entityType == 'recurring_bill' || entityType == 'recurring_bills') {
        await HiveRecurringBillRepository.applyAcceptedVersions(
          recurringBillsBox,
          accepted,
        );
      }
    },
  );

  // Centralized Session Security Manager (SEC-05)
  final sessionSecurityManager = SessionSecurityManager(
    authService: authService,
    userBoxes: [
      peopleBox,
      transactionsBox,
      workspacesBox,
      expensesBox,
      settlementBox,
      remindersBox,
      recurringBillsBox,
      budgetsBox,
    ],
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    markerStore: SecureKeyStoreCleanupMarkerStore(
      keyStore: encryptionService.keyStore,
    ),
    sessionStore: sessionStore,
  );

  // Crash-safe Startup Recovery: Complete ONLY interrupted deliberate cleanup;
  // ordinary restarts preserve all encrypted Hive boxes and sync queues.
  try {
    await sessionSecurityManager.performStartupRecovery();
  } catch (e) {
    runApp(StorageErrorApp(
      errorMessage:
          'Storage security initialization failed: storage cannot be safely verified ($e)',
    ));
    return;
  }

  // Validate and restore any persisted UdharBook backend session bound to Firebase user.
  await authService.restoreSession();

  final activeWorkspaceController = ActiveWorkspaceController(
    authService: authService,
    store: SecureActiveWorkspaceStore(keyStore: encryptionService.keyStore),
    accessController: workspaceAccessController,
    localWorkspaceRepo: hiveWorkspaces,
  );

  String? activeCloudWorkspaceId() =>
      activeWorkspaceController.isReadyForCloudSync
          ? activeWorkspaceController.activeWorkspaceId
          : null;

  final wsClient = SyncWebSocketClient(
    authService: authService,
    workspaceController: activeWorkspaceController,
    syncEngine: syncEngine,
    onWorkspaceRevoked: (wsId) =>
        activeWorkspaceController.handleWorkspaceRevoked(wsId),
  );
  sessionSecurityManager.registerRealtimeConnection(wsClient);

  // Immediately initialize cloud workspaces + WebSocket on restored session.
  if (authService.isAuthenticated && !authService.isMockSession) {
    await activeWorkspaceController.initializeForCurrentSession();
    await wsClient.synchronizeConnectionState();
    final readyWs = activeCloudWorkspaceId();
    if (readyWs != null) {
      syncEngine
          .synchronize(readyWs)
          .catchError((_) => SyncResult(success: false));
    }
  }

  final people = HybridPersonRepository(
    localRepo: hivePeople,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    getUserId: () => authService.currentUser?.id,
    getActiveWorkspaceId: activeCloudWorkspaceId,
    requireCloudUuid: true,
  );
  final transactions = HybridTransactionRepository(
    localRepo: hiveTransactions,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    getUserId: () => authService.currentUser?.id,
    getActiveWorkspaceId: activeCloudWorkspaceId,
    requireCloudUuid: true,
  );
  final workspaces = HybridWorkspaceRepository(
    localRepo: hiveWorkspaces,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    getUserId: () => authService.currentUser?.id,
  );
  final expenses = HybridSharedExpenseRepository(
    localRepo: hiveExpenses,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    getUserId: () => authService.currentUser?.id,
    getActiveWorkspaceId: activeCloudWorkspaceId,
    requireCloudUuid: true,
  );
  final hiveSettlements = HiveSettlementRepository(settlementBox);
  final settlements = HybridSettlementRepository(
    localRepo: hiveSettlements,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    getUserId: () => authService.currentUser?.id,
    getActiveWorkspaceId: activeCloudWorkspaceId,
    requireCloudUuid: true,
  );
  final hybridReminders = HybridReminderRepository(
    localRepo: reminders,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    getUserId: () => authService.currentUser?.id,
    getActiveWorkspaceId: activeCloudWorkspaceId,
    requireCloudUuid: true,
  );
  final hybridBills = HybridRecurringBillRepository(
    localRepo: recurringBills,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    getUserId: () => authService.currentUser?.id,
    getActiveWorkspaceId: activeCloudWorkspaceId,
    requireCloudUuid: true,
  );
  final hybridBudgets = HybridBudgetRepository(
    localRepo: budgets,
    syncQueue: syncQueue,
    syncEngine: syncEngine,
    getUserId: () => authService.currentUser?.id,
    getActiveWorkspaceId: activeCloudWorkspaceId,
    requireCloudUuid: true,
  );

  final localDataMigrationService = LocalDataMigrationService(
    peopleRepo: hivePeople,
    transactionsRepo: hiveTransactions,
    expensesRepo: hiveExpenses,
    settlementsRepo: hiveSettlements,
    remindersRepo: reminders,
    recurringBillsRepo: recurringBills,
    budgetsRepo: budgets,
    syncQueue: syncQueue,
    decisionStore: SecureLocalImportDecisionStore(
      keyStore: encryptionService.keyStore,
    ),
  );

  // Load demo seed data ONLY in debug mode on a truly unowned fresh/wiped
  // install so release/profile builds start clean and never seed mock data.
  if (kDebugMode) {
    final hasPreservedData = await sessionSecurityManager.hasPreservedUserData();
    if (!authService.isAuthenticated && !hasPreservedData) {
      try {
        await SeedData.load(
          people: hivePeople,
          transactions: hiveTransactions,
          workspaces: hiveWorkspaces,
          expenses: hiveExpenses,
          reminders: reminders,
          recurringBills: recurringBills,
          budgets: budgets,
        );
      } catch (_) {
        // In non-fatal seed failure, allow app to proceed to UI
      }
    }
  }

  runApp(
    _AppLifecycleScope(
      authService: authService,
      workspaceController: activeWorkspaceController,
      wsClient: wsClient,
      syncEngine: syncEngine,
      syncTransport: syncTransport,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthSessionService>.value(value: authService),
          ChangeNotifierProvider<ActiveWorkspaceController>.value(
            value: activeWorkspaceController,
          ),
          ChangeNotifierProvider<SyncWebSocketClient>.value(value: wsClient),
          ChangeNotifierProvider<WorkspaceAccessController>.value(
            value: workspaceAccessController,
          ),
          Provider<LocalDataMigrationService>.value(
            value: localDataMigrationService,
          ),
          Provider<SessionSecurityManager>.value(value: sessionSecurityManager),
          Provider<SyncEngine>.value(value: syncEngine),
          Provider<ISyncQueue>.value(value: syncQueue),
          Provider<IPersonRepository>.value(value: people),
          Provider<ITransactionRepository>.value(value: transactions),
          Provider<IWorkspaceRepository>.value(value: workspaces),
          Provider<ISharedExpenseRepository>.value(value: expenses),
          Provider<ISettlementRepository>.value(value: settlements),
          Provider<IReminderRepository>.value(value: hybridReminders),
          Provider<IRecurringBillRepository>.value(value: hybridBills),
          Provider<IBudgetRepository>.value(value: hybridBudgets),
          Provider<ILlmGateway>.value(
            value: kDebugMode ? MockLlmGateway() : const DisabledLlmGateway(),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Udhar Book',
          theme: AppTheme.light,
          home: const UdharApp(),
        ),
      ),
    ),
  );
}

/// Coordinates cloud workspace initialization, WebSocket lifecycle, Android
/// foreground/background transitions, and clean disposal.
class _AppLifecycleScope extends StatefulWidget {
  final AuthSessionService authService;
  final ActiveWorkspaceController workspaceController;
  final SyncWebSocketClient wsClient;
  final SyncEngine syncEngine;
  final HttpSyncTransport syncTransport;
  final Widget child;

  const _AppLifecycleScope({
    required this.authService,
    required this.workspaceController,
    required this.wsClient,
    required this.syncEngine,
    required this.syncTransport,
    required this.child,
  });

  @override
  State<_AppLifecycleScope> createState() => _AppLifecycleScopeState();
}

class _AppLifecycleScopeState extends State<_AppLifecycleScope>
    with WidgetsBindingObserver {
  String? _lastObservedUserId;
  String? _lastSyncedWsId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastObservedUserId = widget.authService.currentUser?.id;
    _lastSyncedWsId = widget.workspaceController.activeWorkspaceId;
    widget.authService.addListener(_onAuthChanged);
    widget.workspaceController.addListener(_onWorkspaceChanged);
  }

  void _onAuthChanged() {
    final userId = widget.authService.isAuthenticated
        ? widget.authService.currentUser?.id
        : null;
    if (userId == _lastObservedUserId) return;
    _lastObservedUserId = userId;
    _lastSyncedWsId = null;

    if (userId == null) {
      widget.wsClient.close();
      widget.workspaceController.resetForLogout();
      return;
    }

    if (!widget.authService.isMockSession) {
      widget.workspaceController.initializeForCurrentSession();
    }
  }

  void _onWorkspaceChanged() {
    widget.wsClient.synchronizeConnectionState();
    final readyWs = widget.workspaceController.isReadyForCloudSync
        ? widget.workspaceController.activeWorkspaceId
        : null;
    if (readyWs != null && readyWs != _lastSyncedWsId) {
      _lastSyncedWsId = readyWs;
      widget.syncEngine
          .synchronize(readyWs)
          .catchError((_) => SyncResult(success: false));
    } else if (readyWs == null) {
      _lastSyncedWsId = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      widget.wsClient.handleAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      widget.wsClient.handleAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.authService.removeListener(_onAuthChanged);
    widget.workspaceController.removeListener(_onWorkspaceChanged);
    widget.wsClient.dispose();
    widget.workspaceController.dispose();
    widget.syncEngine.dispose();
    widget.syncTransport.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Controlled startup fallback screen when secure storage or encryption initialization fails.
class StorageErrorApp extends StatelessWidget {
  final String errorMessage;

  const StorageErrorApp({super.key, required this.errorMessage});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Udhar Book - Storage Error',
      theme: AppTheme.light,
      home: Scaffold(
        backgroundColor: AppTheme.backgroundPrimary,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: Colors.redAccent.withValues(alpha: 0.3)),
                    ),
                    child: const Icon(
                      Icons.shield_outlined,
                      color: Colors.redAccent,
                      size: 38,
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Secure Storage Unavailable',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'UdharBook cannot securely access the device Keystore to decrypt your financial records. To protect your data against corruption or loss, startup has been safely halted.\n\nPlease verify that your device lock screen / KeyStore is unlocked and restart the application.',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.5,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fail-closed startup screen rendered in release builds when Firebase project
/// configuration (`google-services.json` / `GoogleService-Info.plist` or
/// `--dart-define=FIREBASE_*`) is missing or invalid.
class AuthConfigErrorApp extends StatelessWidget {
  final String title;
  final String errorMessage;

  const AuthConfigErrorApp({
    super.key,
    this.title = 'Authentication Configuration Missing',
    required this.errorMessage,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Udhar Book - Configuration Error',
      theme: AppTheme.light,
      home: Scaffold(
        backgroundColor: AppTheme.backgroundPrimary,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: Colors.redAccent.withValues(alpha: 0.3)),
                    ),
                    child: const Icon(
                      Icons.cloud_off_rounded,
                      color: Colors.redAccent,
                      size: 38,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    errorMessage,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.5,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
