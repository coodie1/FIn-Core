import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/encryption_service.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/data/seed_data.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';
import 'package:udhar_book/features/auth/auth_dialogs.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/auth/firebase_auth_gateway.dart';
import 'package:udhar_book/features/auth/secure_session_store.dart';
import 'package:udhar_book/features/budgeting/budget_models.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';
import 'package:udhar_book/features/reminders/reminder_model.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:udhar_book/presentation/udhar_app.dart';

class _TestFirebaseGateway implements FirebaseAuthGateway {
  bool _initialized;
  FirebaseIdentityUser? _user;
  int signOutCalls = 0;

  _TestFirebaseGateway({
    bool initialized = true,
    FirebaseIdentityUser? currentUser,
  })  : _initialized = initialized,
        _user = currentUser;

  @override
  bool get isInitialized => _initialized;

  @override
  String? get initializationError => null;

  @override
  FirebaseIdentityUser? get currentUser => _user;

  @override
  Future<void> initialize() async {
    _initialized = true;
  }

  @override
  Future<FirebaseIdentityUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    _user ??= FirebaseIdentityUser(
      uid: 'fb-${email.hashCode.abs()}',
      email: email,
      emailVerified: true,
      displayName: email.split('@').first,
    );
    return _user!;
  }

  @override
  Future<FirebaseIdentityUser> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    _user = FirebaseIdentityUser(
      uid: 'fb-${email.hashCode.abs()}',
      email: email,
      emailVerified: true,
      displayName: displayName,
    );
    return _user!;
  }

  @override
  Future<String> getIdToken({bool forceRefresh = false}) async {
    if (_user == null) {
      throw const FirebaseAuthGatewayException(
        code: 'no-current-user',
        reason: FirebaseAuthFailureReason.invalidCredentials,
        message: 'No user.',
      );
    }
    return 'fb-id-token-for-${_user!.uid}';
  }

  @override
  Future<void> sendEmailVerification() async {}

  @override
  Future<FirebaseIdentityUser?> reloadCurrentUser() async => _user;

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {}

  @override
  Future<void> signOut() async {
    signOutCalls++;
    _user = null;
  }
}

class _NoopSyncTransport implements ISyncTransport {
  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async =>
      {'entities': <String, dynamic>{}, 'max_version': sinceVersion, 'has_more': false};

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async =>
      {'accepted': const [], 'conflicts': const [], 'rolled_back': const []};
}

class OpenedBoxes {
  final Box<String> people;
  final Box<String> transactions;
  final Box<String> workspaces;
  final Box<String> expenses;
  final Box<String> settlements;
  final Box<String> reminders;
  final Box<String> recurringBills;
  final Box<String> budgets;
  final Box<String> syncQueueBox;
  final Box<String> quarantineBox;

  const OpenedBoxes({
    required this.people,
    required this.transactions,
    required this.workspaces,
    required this.expenses,
    required this.settlements,
    required this.reminders,
    required this.recurringBills,
    required this.budgets,
    required this.syncQueueBox,
    required this.quarantineBox,
  });

  List<Box<String>> get userBoxes => [
        people,
        transactions,
        workspaces,
        expenses,
        settlements,
        reminders,
        recurringBills,
        budgets,
      ];

  Future<void> closeAll() async {
    await Hive.close();
  }
}

Future<OpenedBoxes> openAllEncryptedBoxes(HiveAesCipher cipher) async {
  return OpenedBoxes(
    people: await Hive.openBox<String>('people_v1', encryptionCipher: cipher),
    transactions:
        await Hive.openBox<String>('transactions_v1', encryptionCipher: cipher),
    workspaces:
        await Hive.openBox<String>('workspaces_v1', encryptionCipher: cipher),
    expenses: await Hive.openBox<String>('shared_expenses_v1',
        encryptionCipher: cipher),
    settlements:
        await Hive.openBox<String>('settlements_v1', encryptionCipher: cipher),
    reminders:
        await Hive.openBox<String>('reminders_v1', encryptionCipher: cipher),
    recurringBills: await Hive.openBox<String>('recurring_bills_v1',
        encryptionCipher: cipher),
    budgets: await Hive.openBox<String>('budgets_v1', encryptionCipher: cipher),
    syncQueueBox:
        await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher),
    quarantineBox: await Hive.openBox<String>(
      HiveSyncQueue.defaultQuarantineBoxName,
      encryptionCipher: cipher,
    ),
  );
}

Future<void> populateAllEightBoxesPlusQueues(
  OpenedBoxes boxes,
  HiveSyncQueue queue, {
  required String ownerUserId,
}) async {
  await HivePersonRepository(boxes.people).save(
    Person(id: 'person-1', name: 'Bilal Tariq', phone: '+923001112233'),
  );
  await HiveTransactionRepository(boxes.transactions).save(
    LedgerTransaction(
      id: 'txn-1',
      workspaceId: 'ws-a',
      type: TransactionType.debtGiven,
      description: 'Shop Supplies Advance',
      amount: Money.fromRupees(4200),
      date: DateTime.utc(2026, 6, 1),
    ),
  );
  await HiveWorkspaceRepository(boxes.workspaces).save(
    Workspace(id: 'ws-a', name: 'Main Business', type: WorkspaceType.business),
  );
  await HiveSharedExpenseRepository(boxes.expenses).save(
    SharedExpense(
      id: 'exp-1',
      workspaceId: 'ws-a',
      description: 'Electricity Split',
      totalAmount: Money.fromRupees(3000),
      splitMethod: SplitMethod.equal,
      participants: [
        ExpenseParticipant(
          personId: 'person-1',
          assignedShare: Money.fromRupees(1500),
          actualContribution: Money.fromRupees(3000),
        ),
      ],
    ),
  );
  await HiveSettlementRepository(boxes.settlements).save(
    Settlement(
      id: 'set-1',
      fromPersonId: 'person-1',
      toPersonId: 'person-2',
      amount: Money.fromRupees(900),
    ),
  );
  await HiveReminderRepository(boxes.reminders).save(
    ScheduledReminder(
      id: 'rem-1',
      recipientName: 'Bilal Tariq',
      amount: Money.fromRupees(900),
      reason: 'Monthly Rent',
      scheduledDate: DateTime.utc(2026, 6, 15),
      intervalLabel: '3d',
      referenceId: 'ref-1',
    ),
  );
  await HiveRecurringBillRepository(boxes.recurringBills).save(
    RecurringBill(
      id: 'bill-1',
      workspaceId: 'ws-a',
      title: 'Fiber Internet',
      category: RecurringCategory.internet,
      totalAmount: Money.fromRupees(5500),
      dueDay: 10,
      nextDueDate: DateTime.utc(2026, 7, 10),
      members: [
        RecurringBillMember(
          personId: 'person-1',
          shareAmount: Money.fromRupees(2750),
        ),
      ],
    ),
  );
  await HiveBudgetRepository(boxes.budgets).save(
    CategoryBudget(
      id: 'bud-1',
      workspaceId: 'ws-a',
      category: 'Utilities',
      month: 6,
      year: 2026,
      limitAmount: Money.fromRupees(20000),
    ),
  );

  await queue.enqueue(
    PendingSyncOperation(
      id: 'op-pending-1',
      entityType: 'transaction',
      entityId: 'txn-1',
      action: 'upsert',
      snapshot: {'id': 'txn-1', 'amount_paisa': 420000},
      clientVersion: 1,
      createdAt: DateTime.utc(2026, 6, 1),
      workspaceId: 'ws-a',
      userId: ownerUserId,
    ),
  );

  await queue.quarantineRecord(
    'q-key-1',
    '{"id":"op-q-1","entity_type":"person","entity_id":"p-q","action":"upsert","snapshot":{},"client_version":1,"created_at":"2026-06-01T00:00:00Z","workspace_id":"ws-a"}',
    errorCategory: QuarantineErrorCategory.invalidSchema,
    errorMessage: 'Corrupt prior payload',
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('auth02_cold_start_');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('AUTH-02: Secure Session Persistence & Non-Destructive Cold Start (Unit/Simulated Process)', () {
    test(
        '1 & 2 & 13: Authenticated cold start after full process termination restores session and preserves all 8 Hive boxes, pending queue, and quarantine',
        () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();

      // --- PROCESS 1: User A authenticates and writes data across all 8 boxes + queues ---
      final boxes1 = await openAllEncryptedBoxes(cipher);
      final queue1 =
          HiveSyncQueue(boxes1.syncQueueBox, quarantineBox: boxes1.quarantineBox);
      final sessionStore1 = SecureSessionStore(keyStore: secureStoreBacking);
      final fb1 = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-uid-alice',
          email: 'alice@udharbook.app',
          emailVerified: true,
          displayName: 'Alice',
        ),
      );
      final auth1 = AuthSessionService(
        firebaseGateway: fb1,
        sessionStore: sessionStore1,
      );
      final sync1 = SyncEngine(
        queue: queue1,
        transport: _NoopSyncTransport(),
        isAuthenticated: () => auth1.isAuthenticated,
        getActiveUserId: () => auth1.currentUser?.id,
        getActiveSessionId: () => auth1.sessionId,
        onApplyPulledEntities: (_, __) async {},
      );
      final secMgr1 = SessionSecurityManager(
        authService: auth1,
        userBoxes: boxes1.userBoxes,
        syncQueue: queue1,
        syncEngine: sync1,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore1,
      );
      await secMgr1.performStartupRecovery();

      final loginClient = MockClient((req) async {
        expect(req.url.path, equals('/api/v1/auth/login'));
        return http.Response(
          jsonEncode({
            'access_token': 'acc-alice-1',
            'refresh_token': 'ref-alice-1',
            'user': {
              'id': 'backend-alice-uuid',
              'auth_provider_id': 'fb-uid-alice',
              'display_name': 'Alice',
              'email': 'alice@udharbook.app',
              'workspaces': {'ws-a': 'owner'},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      expect(await auth1.loginWithIdToken('fb-token-alice', client: loginClient), isTrue);
      expect(auth1.deviceId, isNotNull);
      await populateAllEightBoxesPlusQueues(boxes1, queue1, ownerUserId: 'backend-alice-uuid');

      // Simulate hard process termination (no logout) by closing Hive and dropping Dart objects.
      await boxes1.closeAll();

      // --- PROCESS 2: Cold start with zero in-memory Dart state ---
      final cipher2 =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes2 = await openAllEncryptedBoxes(cipher2);
      final queue2 =
          HiveSyncQueue(boxes2.syncQueueBox, quarantineBox: boxes2.quarantineBox);
      final sessionStore2 = SecureSessionStore(keyStore: secureStoreBacking);
      final fb2 = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-uid-alice',
          email: 'alice@udharbook.app',
          emailVerified: true,
          displayName: 'Alice',
        ),
      );
      final auth2 = AuthSessionService(
        firebaseGateway: fb2,
        sessionStore: sessionStore2,
      );
      final sync2 = SyncEngine(
        queue: queue2,
        transport: _NoopSyncTransport(),
        isAuthenticated: () => auth2.isAuthenticated,
        getActiveUserId: () => auth2.currentUser?.id,
        getActiveSessionId: () => auth2.sessionId,
        onApplyPulledEntities: (_, __) async {},
      );
      final secMgr2 = SessionSecurityManager(
        authService: auth2,
        userBoxes: boxes2.userBoxes,
        syncQueue: queue2,
        syncEngine: sync2,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore2,
      );

      // Step 1: Non-destructive startup recovery MUST preserve everything
      await secMgr2.performStartupRecovery();
      for (final b in boxes2.userBoxes) {
        expect(b.isNotEmpty, isTrue, reason: 'Box ${b.name} must survive cold start');
      }
      expect(await queue2.count(), equals(1));
      expect(await queue2.quarantinedCount(), equals(1));

      // Step 2: Validate & restore persisted session against /auth/me
      final meClient = MockClient((req) async {
        expect(req.url.path, equals('/api/v1/auth/me'));
        expect(req.headers['authorization'], equals('Bearer acc-alice-1'));
        return http.Response(
          jsonEncode({
            'id': 'backend-alice-uuid',
            'email': 'alice@udharbook.app',
            'workspaces': {'ws-a': 'owner', 'ws-shared': 'editor'},
            'device_id': auth1.deviceId,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final restoreRes = await auth2.restoreSession(client: meClient);
      expect(restoreRes.isRestored, isTrue);
      expect(auth2.isAuthenticated, isTrue);
      expect(auth2.currentUser?.id, equals('backend-alice-uuid'));
      expect(auth2.currentUser?.workspaces['ws-shared'], equals('editor'));
      expect(auth2.accessToken, equals('acc-alice-1'));
      expect(auth2.refreshToken, equals('ref-alice-1'));
      expect(auth2.deviceId, equals(auth1.deviceId));
      expect(secMgr2.state, equals(SessionState.authenticated));
      expect(sync2.isBlocked, isFalse);

      // All 8 Hive boxes + queues remain intact after restoration
      for (final b in boxes2.userBoxes) {
        expect(b.length, equals(1), reason: 'Box ${b.name} record preserved');
      }
      expect(await queue2.count(), equals(1));
      expect(await queue2.quarantinedCount(), equals(1));
    });

    test('3. Expired access token with valid refresh token rotates credentials and restores session', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

      await sessionStore.writeSession(
        PersistedAuthSession(
          accessToken: 'expired-acc',
          refreshToken: 'valid-ref-1',
          sessionId: 'sess-1',
          deviceId: 'dev-fixed-1',
          backendUserId: 'user-1',
          firebaseUid: 'fb-1',
          displayName: 'User One',
          email: 'u1@udharbook.app',
          workspaces: const {'ws-1': 'owner'},
          savedAt: DateTime.utc(2026, 6, 1),
        ),
      );
      await sessionStore.writeStorageOwner(
        const StorageOwnerRecord(
          backendUserId: 'user-1',
          firebaseUid: 'fb-1',
          email: 'u1@udharbook.app',
        ),
      );
      await boxes.transactions.put('tx-keep', '{"id":"tx-keep"}');

      final fb = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-1',
          email: 'u1@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(firebaseGateway: fb, sessionStore: sessionStore);
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      final client = MockClient((req) async {
        if (req.url.path == '/api/v1/auth/me') {
          if (req.headers['authorization'] == 'Bearer expired-acc') {
            return http.Response('{"error":{"message":"Expired"}}', 401);
          }
          if (req.headers['authorization'] == 'Bearer rotated-acc-2') {
            return http.Response(
              jsonEncode({
                'id': 'user-1',
                'email': 'u1@udharbook.app',
                'workspaces': {'ws-1': 'owner'},
                'device_id': 'dev-fixed-1',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
        }
        if (req.url.path == '/api/v1/auth/refresh') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['refreshToken'], equals('valid-ref-1'));
          expect(body['deviceId'], equals('dev-fixed-1'));
          return http.Response(
            jsonEncode({
              'access_token': 'rotated-acc-2',
              'refresh_token': 'rotated-ref-2',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Unexpected', 500);
      });

      await secMgr.performStartupRecovery();
      final res = await auth.restoreSession(client: client);

      expect(res.status, equals(SessionRestoreStatus.restored));
      expect(auth.isAuthenticated, isTrue);
      expect(auth.accessToken, equals('rotated-acc-2'));
      expect(auth.refreshToken, equals('rotated-ref-2'));
      expect(boxes.transactions.containsKey('tx-keep'), isTrue);

      // Verify rotated credentials were persisted to secure storage
      final stored = await sessionStore.readSession();
      expect(stored.session?.accessToken, equals('rotated-acc-2'));
      expect(stored.session?.refreshToken, equals('rotated-ref-2'));
    });

    test('4. Expired/revoked refresh token clears session credentials, fails closed, and preserves local Hive data', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

      await sessionStore.writeSession(
        PersistedAuthSession(
          accessToken: 'expired-acc',
          refreshToken: 'revoked-ref',
          sessionId: 'sess-1',
          deviceId: 'dev-1',
          backendUserId: 'user-1',
          firebaseUid: 'fb-1',
          displayName: 'User One',
          email: 'u1@udharbook.app',
          workspaces: const {'ws-a': 'owner'},
          savedAt: DateTime.utc(2026, 6, 1),
        ),
      );
      await sessionStore.writeStorageOwner(
        const StorageOwnerRecord(backendUserId: 'user-1', firebaseUid: 'fb-1'),
      );
      await populateAllEightBoxesPlusQueues(boxes, queue, ownerUserId: 'user-1');

      final fb = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-1',
          email: 'u1@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(firebaseGateway: fb, sessionStore: sessionStore);
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      final client = MockClient((req) async => http.Response('{"error":"revoked"}', 401));
      await secMgr.performStartupRecovery();
      final res = await auth.restoreSession(client: client);

      expect(res.status, equals(SessionRestoreStatus.reauthRequired));
      expect(auth.isAuthenticated, isFalse);
      expect((await sessionStore.readSession()).session, isNull);
      expect(await sessionStore.readStorageOwner(), isNotNull);
      for (final b in boxes.userBoxes) {
        expect(b.isNotEmpty, isTrue, reason: 'Box ${b.name} must not be deleted');
      }
      expect(await queue.count(), equals(1));
      expect(await queue.quarantinedCount(), equals(1));
    });

    test('5 & 6. Missing backend session (with Firebase user) or missing Firebase user (with backend session) fails closed without wiping data', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

      await boxes.transactions.put('tx-offline', '{"amount_paisa":5000}');
      await sessionStore.writeStorageOwner(
        const StorageOwnerRecord(backendUserId: 'user-a', firebaseUid: 'fb-a'),
      );

      // Case 5: Firebase user cached, backend session missing
      final authMissingBackend = AuthSessionService(
        firebaseGateway: _TestFirebaseGateway(
          currentUser: const FirebaseIdentityUser(
            uid: 'fb-a',
            email: 'a@udharbook.app',
            emailVerified: true,
          ),
        ),
        sessionStore: sessionStore,
      );
      final secMgr = SessionSecurityManager(
        authService: authMissingBackend,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );
      await secMgr.performStartupRecovery();
      final res5 = await authMissingBackend.restoreSession();
      expect(res5.status, equals(SessionRestoreStatus.reauthRequired));
      expect(authMissingBackend.isAuthenticated, isFalse);
      expect(boxes.transactions.containsKey('tx-offline'), isTrue);

      // Case 6: Backend session present, Firebase user missing
      await sessionStore.writeSession(
        PersistedAuthSession(
          accessToken: 'acc-a',
          refreshToken: 'ref-a',
          sessionId: 'sess-a',
          deviceId: 'dev-a',
          backendUserId: 'user-a',
          firebaseUid: 'fb-a',
          displayName: 'User A',
          email: 'a@udharbook.app',
          workspaces: const {},
          savedAt: DateTime.utc(2026, 6, 1),
        ),
      );
      final authMissingFb = AuthSessionService(
        firebaseGateway: _TestFirebaseGateway(currentUser: null),
        sessionStore: sessionStore,
      );
      final res6 = await authMissingFb.restoreSession();
      expect(res6.status, equals(SessionRestoreStatus.reauthRequired));
      expect(authMissingFb.isAuthenticated, isFalse);
      expect((await sessionStore.readSession()).session, isNull);
      expect(boxes.transactions.containsKey('tx-offline'), isTrue);
    });

    test('7. Firebase UID or backend user ID mismatch fails closed and preserves local data', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      await boxes.people.put('p-keep', '{"name":"Kept"}');

      final sessionSnapshot = PersistedAuthSession(
        accessToken: 'acc-a',
        refreshToken: 'ref-a',
        sessionId: 'sess-a',
        deviceId: 'dev-a',
        backendUserId: 'backend-alice',
        firebaseUid: 'fb-alice',
        displayName: 'Alice',
        email: 'alice@udharbook.app',
        workspaces: const {},
        savedAt: DateTime.utc(2026, 6, 1),
      );

      // 7a: Firebase UID mismatch
      await sessionStore.writeSession(sessionSnapshot);
      final authFbMismatch = AuthSessionService(
        firebaseGateway: _TestFirebaseGateway(
          currentUser: const FirebaseIdentityUser(
            uid: 'fb-impostor',
            email: 'alice@udharbook.app',
            emailVerified: true,
          ),
        ),
        sessionStore: sessionStore,
      );
      final res7a = await authFbMismatch.restoreSession();
      expect(res7a.status, equals(SessionRestoreStatus.identityMismatch));
      expect(authFbMismatch.isAuthenticated, isFalse);
      expect((await sessionStore.readSession()).session, isNull);
      expect(boxes.people.containsKey('p-keep'), isTrue);

      // 7b: Backend user ID mismatch on /auth/me
      await sessionStore.writeSession(sessionSnapshot);
      final authBackendMismatch = AuthSessionService(
        firebaseGateway: _TestFirebaseGateway(
          currentUser: const FirebaseIdentityUser(
            uid: 'fb-alice',
            email: 'alice@udharbook.app',
            emailVerified: true,
          ),
        ),
        sessionStore: sessionStore,
      );
      final res7b = await authBackendMismatch.restoreSession(
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'id': 'backend-bob-mismatch',
                'email': 'bob@udharbook.app',
                'workspaces': {},
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      expect(res7b.status, equals(SessionRestoreStatus.identityMismatch));
      expect(authBackendMismatch.isAuthenticated, isFalse);
      expect(boxes.people.containsKey('p-keep'), isTrue);
    });

    test('8. Temporary network failure during restoration preserves credentials and all local data, recovers once online, and never loads SeedData over user records', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

      await sessionStore.writeSession(
        PersistedAuthSession(
          accessToken: 'acc-1',
          refreshToken: 'ref-1',
          sessionId: 'sess-1',
          deviceId: 'dev-1',
          backendUserId: 'user-a',
          firebaseUid: 'fb-a',
          displayName: 'User A',
          email: 'usera@udharbook.app',
          workspaces: const {'ws-a': 'owner'},
          savedAt: DateTime.utc(2026, 6, 1),
        ),
      );
      await sessionStore.writeStorageOwner(
        const StorageOwnerRecord(backendUserId: 'user-a', firebaseUid: 'fb-a'),
      );
      await populateAllEightBoxesPlusQueues(boxes, queue, ownerUserId: 'user-a');

      final fb = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-a',
          email: 'usera@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(firebaseGateway: fb, sessionStore: sessionStore);
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      await secMgr.performStartupRecovery();
      final offlineRes = await auth.restoreSession(
        client: MockClient((_) async => throw const SocketException('Offline')),
      );

      expect(offlineRes.status, equals(SessionRestoreStatus.offlineRecoverable));
      expect(offlineRes.canRetry, isTrue);
      expect(auth.isAuthenticated, isFalse);
      // Session snapshot MUST remain intact for retry when connectivity resumes!
      expect((await sessionStore.readSession()).session?.refreshToken, equals('ref-1'));
      expect(await secMgr.hasPreservedUserData(), isTrue);

      // Guarding SeedData with !hasPreservedUserData prevents demo overwrite on offline cold start
      if (!auth.isAuthenticated && !(await secMgr.hasPreservedUserData())) {
        await SeedData.load(
          people: HivePersonRepository(boxes.people),
          transactions: HiveTransactionRepository(boxes.transactions),
          workspaces: HiveWorkspaceRepository(boxes.workspaces),
          expenses: HiveSharedExpenseRepository(boxes.expenses),
        );
      }
      expect(boxes.workspaces.length, equals(1)); // No demo workspaces added!

      // Retry restoration once network returns -> succeeds seamlessly
      final onlineRes = await auth.restoreSession(
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'id': 'user-a',
                'email': 'usera@udharbook.app',
                'workspaces': {'ws-a': 'owner'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      expect(onlineRes.isRestored, isTrue);
      expect(auth.isAuthenticated, isTrue);
    });

    test('9. Corrupted secure-storage session payload is handled safely without touching Hive financial data', () async {
      final secureStoreBacking = InMemorySecureKeyStore({
        SecureSessionStore.sessionStorageKey: '{not-valid-json',
        SecureSessionStore.storageOwnerKey:
            jsonEncode({'backend_user_id': 'user-a', 'firebase_uid': 'fb-a'}),
      });
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      await boxes.transactions.put('tx-safe', '{"amount_paisa":1200}');

      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      final auth = AuthSessionService(
        firebaseGateway: _TestFirebaseGateway(currentUser: null),
        sessionStore: sessionStore,
      );
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      await secMgr.performStartupRecovery();
      final res = await auth.restoreSession();

      expect(res.status, equals(SessionRestoreStatus.corruptedSession));
      expect(auth.isAuthenticated, isFalse);
      expect(
        secureStoreBacking.containsKey(SecureSessionStore.sessionStorageKey),
        isFalse,
      );
      expect(boxes.transactions.containsKey('tx-safe'), isTrue);
    });

    test('10 & 11. Ordinary logout keeps locked encrypted data across restart, blocks Account B until deliberate erase, and allows Account A re-unlock', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

      final fbA = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-alice',
          email: 'alice@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(firebaseGateway: fbA, sessionStore: sessionStore);
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      MockClient loginMockFor(String uid, String backendId, String email) =>
          MockClient((req) async {
            if (req.url.path == '/api/v1/auth/logout') {
              return http.Response('{"status":"logged_out"}', 200);
            }
            return http.Response(
              jsonEncode({
                'access_token': 'acc-$backendId',
                'refresh_token': 'ref-$backendId',
                'user': {
                  'id': backendId,
                  'auth_provider_id': uid,
                  'display_name': email,
                  'email': email,
                  'workspaces': {'ws-$backendId': 'owner'},
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          });

      expect(
        await auth.loginWithIdToken(
          'fb-tok-a',
          client: loginMockFor('fb-alice', 'user-alice', 'alice@udharbook.app'),
        ),
        isTrue,
      );
      await populateAllEightBoxesPlusQueues(boxes, queue, ownerUserId: 'user-alice');

      // Ordinary logout (keepLocalData)
      await auth.logout(
        mode: LogoutMode.keepLocalData,
        client: loginMockFor('fb-alice', 'user-alice', 'alice@udharbook.app'),
      );
      expect(auth.isAuthenticated, isFalse);
      expect((await sessionStore.readSession()).session, isNull);
      expect(secMgr.hasLockedOwnerData, isTrue);

      await boxes.closeAll();

      // Restart after ordinary logout -> stays signed out, ALL 8 boxes & queues preserved
      final boxes2 = await openAllEncryptedBoxes(cipher);
      final queue2 =
          HiveSyncQueue(boxes2.syncQueueBox, quarantineBox: boxes2.quarantineBox);
      final sessionStore2 = SecureSessionStore(keyStore: secureStoreBacking);
      final fbNoUser = _TestFirebaseGateway(currentUser: null);
      final authNoFb = AuthSessionService(
        firebaseGateway: fbNoUser,
        sessionStore: sessionStore2,
      );
      final secMgrNoFb = SessionSecurityManager(
        authService: authNoFb,
        userBoxes: boxes2.userBoxes,
        syncQueue: queue2,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore2,
      );
      await secMgrNoFb.performStartupRecovery();
      final restoreNoFb = await authNoFb.restoreSession();
      expect(restoreNoFb.status, equals(SessionRestoreStatus.noSession));
      expect(secMgrNoFb.hasLockedOwnerData, isTrue);

      final fbB = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-bob',
          email: 'bob@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth2 = AuthSessionService(firebaseGateway: fbB, sessionStore: sessionStore2);
      final secMgr2 = SessionSecurityManager(
        authService: auth2,
        userBoxes: boxes2.userBoxes,
        syncQueue: queue2,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore2,
      );

      await secMgr2.performStartupRecovery();
      final restoreAfterOrdinaryLogout = await auth2.restoreSession();
      expect(
        restoreAfterOrdinaryLogout.status,
        equals(SessionRestoreStatus.reauthRequired),
      );
      expect(secMgr2.hasLockedOwnerData, isTrue);
      for (final b in boxes2.userBoxes) {
        expect(b.isNotEmpty, isTrue);
      }

      // Account B tries to log in -> MUST BE BLOCKED without inheriting or erasing Alice's data!
      final bobLoginOk = await auth2.loginWithIdToken(
        'fb-tok-b',
        client: loginMockFor('fb-bob', 'user-bob', 'bob@udharbook.app'),
      );
      expect(bobLoginOk, isFalse);
      expect(auth2.isAuthenticated, isFalse);
      expect(
        auth2.lastAuthResult?.failureReason,
        equals(AuthFailureReason.accountConflictLocked),
      );
      expect(secMgr2.isAccountSwitchLocked, isTrue);
      // Alice's data is STILL intact!
      expect(boxes2.transactions.containsKey('txn-1'), isTrue);
      expect(await queue2.count(), equals(1));
      expect((await sessionStore2.readSession()).session, isNull);

      // Account A signs back in -> unlocks Alice's preserved records!
      secMgr2.dismissAccountSwitchLock();
      final fbAliceBack = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-alice',
          email: 'alice@udharbook.app',
          emailVerified: true,
        ),
      );
      final authAliceBack = AuthSessionService(
        firebaseGateway: fbAliceBack,
        sessionStore: sessionStore2,
      );
      final secMgrAliceBack = SessionSecurityManager(
        authService: authAliceBack,
        userBoxes: boxes2.userBoxes,
        syncQueue: queue2,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore2,
      );
      await secMgrAliceBack.performStartupRecovery();
      expect(
        await authAliceBack.loginWithIdToken(
          'fb-tok-a',
          client: loginMockFor('fb-alice', 'user-alice', 'alice@udharbook.app'),
        ),
        isTrue,
      );
      expect(boxes2.transactions.containsKey('txn-1'), isTrue);
      expect(await queue2.count(), equals(1));

      // Now Alice performs ordinary logout again, then deliberate device erase allows Bob cleanly:
      await authAliceBack.logout(mode: LogoutMode.keepLocalData);
      await secMgrAliceBack.eraseLockedPreviousAccountData();
      for (final b in boxes2.userBoxes) {
        expect(b.isEmpty, isTrue);
      }
      expect(await queue2.count(), equals(0));
      expect(await sessionStore2.readStorageOwner(), isNull);

      final bobLoginAfterErase = await auth2.loginWithIdToken(
        'fb-tok-b',
        client: loginMockFor('fb-bob', 'user-bob', 'bob@udharbook.app'),
      );
      expect(bobLoginAfterErase, isTrue);
      expect(auth2.currentUser?.id, equals('user-bob'));
    });

    test('12 & 14. Interrupted cleanup/account-switch finishes on next startup ONLY when cleanup marker is set, and interrupted ordinary signout fails closed if credential clear fails', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      final markerStore =
          SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking);

      await boxes.transactions.put('tx-res', '{"amount":10}');
      await queue.enqueue(
        PendingSyncOperation(
          id: 'op-1',
          entityType: 'transaction',
          entityId: 'tx-res',
          action: 'upsert',
          snapshot: {'id': 'tx-res'},
          clientVersion: 1,
          createdAt: DateTime.utc(2026, 6, 1),
          workspaceId: 'ws-a',
          userId: 'user-a',
        ),
      );
      await sessionStore.writeStorageOwner(
        const StorageOwnerRecord(backendUserId: 'user-a', firebaseUid: 'fb-a'),
      );
      await sessionStore.writeSession(
        PersistedAuthSession(
          accessToken: 'acc-a',
          refreshToken: 'ref-a',
          sessionId: 'sess-a',
          deviceId: 'dev-a',
          backendUserId: 'user-a',
          firebaseUid: 'fb-a',
          displayName: 'User A',
          email: 'a@udharbook.app',
          workspaces: const {},
          savedAt: DateTime.utc(2026, 6, 1),
        ),
      );

      final auth = AuthSessionService(
        firebaseGateway: _TestFirebaseGateway(),
        sessionStore: sessionStore,
      );
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: markerStore,
        sessionStore: sessionStore,
      );

      // With NO marker set, performStartupRecovery() NEVER deletes boxes/queues
      await secMgr.performStartupRecovery();
      expect(boxes.transactions.isNotEmpty, isTrue);
      expect(await queue.count(), equals(1));

      // Failing delete during ordinary logout enters cleanupFailed and blocks re-auth
      secureStoreBacking.failDeletes = true;
      await expectLater(
        secMgr.logout(mode: LogoutMode.keepLocalData),
        throwsA(isA<SessionSecurityException>()),
      );
      expect(secMgr.isCleanupFailed, isTrue);
      expect(() => auth.loginMock(), throwsA(isA<SessionSecurityException>()));
      secureStoreBacking.failDeletes = false;

      // Interrupted deliberate wipe / switch with marker pending MUST clean boxes AND credentials on next startup
      await markerStore.markCleanupPending();
      final secMgrReboot = SessionSecurityManager(
        authService: AuthSessionService(sessionStore: sessionStore),
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: markerStore,
        sessionStore: sessionStore,
      );
      await secMgrReboot.performStartupRecovery();
      expect(boxes.transactions.isEmpty, isTrue);
      expect(await queue.count(), equals(0));
      expect((await sessionStore.readSession()).session, isNull);
      expect(await sessionStore.readStorageOwner(), isNull);
      expect(await markerStore.isCleanupPending(), isFalse);
    });
  });

  group('AUTH-02 Locked Account UI Protection (Widget Test)', () {
    testWidgets('UdharApp hides preserved local records behind locked gate when signed out with owner data', (tester) async {
      final secureStoreBacking = InMemorySecureKeyStore();
      late OpenedBoxes boxes;
      late HiveSyncQueue queue;
      late SecureSessionStore sessionStore;
      late AuthSessionService auth;
      late SyncEngine syncEngine;
      late SessionSecurityManager secMgr;

      await tester.runAsync(() async {
        final cipher =
            await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
        boxes = await openAllEncryptedBoxes(cipher);
        queue =
            HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
        sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

        await sessionStore.writeStorageOwner(
          const StorageOwnerRecord(
            backendUserId: 'user-a',
            firebaseUid: 'fb-a',
            email: 'alice@udharbook.app',
          ),
        );
        await boxes.transactions.put(
          'secret-tx',
          '{"id":"secret-tx","description":"Private Payroll"}',
        );

        auth = AuthSessionService(
          firebaseGateway: _TestFirebaseGateway(currentUser: null),
          sessionStore: sessionStore,
        );
        syncEngine = SyncEngine(
          queue: queue,
          transport: _NoopSyncTransport(),
          isAuthenticated: () => auth.isAuthenticated,
          getActiveUserId: () => auth.currentUser?.id,
          getActiveSessionId: () => auth.sessionId,
          onApplyPulledEntities: (_, __) async {},
        );
        secMgr = SessionSecurityManager(
          authService: auth,
          userBoxes: boxes.userBoxes,
          syncQueue: queue,
          syncEngine: syncEngine,
          markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
          sessionStore: sessionStore,
        );
        await secMgr.performStartupRecovery();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthSessionService>.value(value: auth),
            Provider<SessionSecurityManager>.value(value: secMgr),
            Provider<SyncEngine>.value(value: syncEngine),
            Provider<ISyncQueue>.value(value: queue),
            Provider<IPersonRepository>.value(value: HivePersonRepository(boxes.people)),
            Provider<ITransactionRepository>.value(
                value: HiveTransactionRepository(boxes.transactions)),
            Provider<IWorkspaceRepository>.value(
                value: HiveWorkspaceRepository(boxes.workspaces)),
            Provider<ISharedExpenseRepository>.value(
                value: HiveSharedExpenseRepository(boxes.expenses)),
            Provider<ISettlementRepository>.value(
                value: HiveSettlementRepository(boxes.settlements)),
            Provider<IReminderRepository>.value(
                value: HiveReminderRepository(boxes.reminders)),
            Provider<IRecurringBillRepository>.value(
                value: HiveRecurringBillRepository(boxes.recurringBills)),
            Provider<IBudgetRepository>.value(
                value: HiveBudgetRepository(boxes.budgets)),
            Provider<ILlmGateway>.value(value: MockLlmGateway()),
          ],
          child: const MaterialApp(home: UdharApp()),
        ),
      );
      await tester.pump();

      // Locked gate is rendered and Private Payroll is NOT leaked
      expect(find.text('Sign In Required'), findsOneWidget);
      expect(find.text('Sign In as alice@udharbook.app'), findsOneWidget);
      expect(find.text('Erase Local Device Data'), findsOneWidget);
      expect(find.textContaining('Private Payroll'), findsNothing);

      await tester.runAsync(() => boxes.closeAll());
    });

    testWidgets('GAP-10: Locked-gate Erase Local Device Data requires explicit confirmation before wiping', (tester) async {
      final secureStoreBacking = InMemorySecureKeyStore();
      late OpenedBoxes boxes;
      late HiveSyncQueue queue;
      late SecureSessionStore sessionStore;
      late AuthSessionService auth;
      late SyncEngine syncEngine;
      late SessionSecurityManager secMgr;

      await tester.runAsync(() async {
        final cipher =
            await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
        boxes = await openAllEncryptedBoxes(cipher);
        queue =
            HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
        sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

        await sessionStore.writeStorageOwner(
          const StorageOwnerRecord(
            backendUserId: 'user-a',
            firebaseUid: 'fb-a',
            email: 'alice@udharbook.app',
          ),
        );
        await boxes.transactions.put(
          'tx-keep-offline',
          '{"id":"tx-keep-offline","description":"Keep Me"}',
        );

        auth = AuthSessionService(
          firebaseGateway: _TestFirebaseGateway(currentUser: null),
          sessionStore: sessionStore,
        );
        syncEngine = SyncEngine(
          queue: queue,
          transport: _NoopSyncTransport(),
          isAuthenticated: () => auth.isAuthenticated,
          getActiveUserId: () => auth.currentUser?.id,
          getActiveSessionId: () => auth.sessionId,
          onApplyPulledEntities: (_, __) async {},
        );
        secMgr = SessionSecurityManager(
          authService: auth,
          userBoxes: boxes.userBoxes,
          syncQueue: queue,
          syncEngine: syncEngine,
          markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
          sessionStore: sessionStore,
        );
        await secMgr.performStartupRecovery();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthSessionService>.value(value: auth),
            Provider<SessionSecurityManager>.value(value: secMgr),
            Provider<SyncEngine>.value(value: syncEngine),
            Provider<ISyncQueue>.value(value: queue),
            Provider<IPersonRepository>.value(value: HivePersonRepository(boxes.people)),
            Provider<ITransactionRepository>.value(
                value: HiveTransactionRepository(boxes.transactions)),
            Provider<IWorkspaceRepository>.value(
                value: HiveWorkspaceRepository(boxes.workspaces)),
            Provider<ISharedExpenseRepository>.value(
                value: HiveSharedExpenseRepository(boxes.expenses)),
            Provider<ISettlementRepository>.value(
                value: HiveSettlementRepository(boxes.settlements)),
            Provider<IReminderRepository>.value(
                value: HiveReminderRepository(boxes.reminders)),
            Provider<IRecurringBillRepository>.value(
                value: HiveRecurringBillRepository(boxes.recurringBills)),
            Provider<IBudgetRepository>.value(
                value: HiveBudgetRepository(boxes.budgets)),
            Provider<ILlmGateway>.value(value: MockLlmGateway()),
          ],
          child: const MaterialApp(home: UdharApp()),
        ),
      );
      await tester.pump();

      // Tap Erase Local Device Data -> confirmation dialog appears; data is NOT erased yet
      await tester.tap(find.text('Erase Local Device Data'));
      await tester.pumpAndSettle();
      expect(find.text('Erase Local Device Data?'), findsOneWidget);
      expect(boxes.transactions.containsKey('tx-keep-offline'), isTrue);

      // Cancel preserves everything
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Erase Local Device Data?'), findsNothing);
      expect(boxes.transactions.containsKey('tx-keep-offline'), isTrue);
      expect(secMgr.hasLockedOwnerData, isTrue);

      // Re-tap and confirm 'Erase Data' -> alternate pump() (FakeAsync microtasks)
      // and runAsync() (real Hive disk I/O) until teardown completes.
      await tester.tap(find.text('Erase Local Device Data'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Erase Data'));
      for (var i = 0; i < 60; i++) {
        await tester.pump();
        if (secMgr.state != SessionState.loggingOut &&
            !secMgr.hasLockedOwnerData &&
            boxes.transactions.isEmpty) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pump();

      expect(secMgr.state, SessionState.unauthenticated,
          reason: 'Unexpected security state: ${secMgr.state}');
      expect(boxes.transactions.isEmpty, isTrue);
      expect(secMgr.hasLockedOwnerData, isFalse);

      // Unmount dashboard and drain any staggered entrance timers before closing Hive.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));

      for (final b in [
        ...boxes.userBoxes,
        boxes.syncQueueBox,
        boxes.quarantineBox,
      ]) {
        var closed = false;
        b.close().then((_) => closed = true);
        for (var j = 0; j < 50 && !closed; j++) {
          await tester.pump();
          if (closed) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
      }
    });

    testWidgets('GAP-10: Dismissing AuthDialogs sheet on unresolved account conflict cleans up Firebase and conflict lock', (tester) async {
      final secureStoreBacking = InMemorySecureKeyStore();
      late OpenedBoxes boxes;
      late HiveSyncQueue queue;
      late SecureSessionStore sessionStore;
      late _TestFirebaseGateway fbGateway;
      late AuthSessionService auth;
      late SessionSecurityManager secMgr;

      await tester.runAsync(() async {
        final cipher =
            await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
        boxes = await openAllEncryptedBoxes(cipher);
        queue =
            HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
        sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

        await sessionStore.writeStorageOwner(
          const StorageOwnerRecord(
            backendUserId: 'user-alice',
            firebaseUid: 'fb-alice',
            email: 'alice@udharbook.app',
          ),
        );
        await boxes.transactions.put('tx-alice', '{"id":"tx-alice"}');

        fbGateway = _TestFirebaseGateway(currentUser: null);
        auth = AuthSessionService(
          firebaseGateway: fbGateway,
          sessionStore: sessionStore,
        );
        secMgr = SessionSecurityManager(
          authService: auth,
          userBoxes: boxes.userBoxes,
          syncQueue: queue,
          markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
          sessionStore: sessionStore,
        );
        await secMgr.performStartupRecovery();
      });

      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () => AuthDialogs.showLoginModal(ctx, auth),
                    child: const Text('Open Auth Sheet'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Open Auth Sheet'));
          await tester.pumpAndSettle();

          // Enter Bob's credentials while local device belongs to Alice
          await tester.enterText(
              find.byType(TextField).at(0), 'bob@udharbook.app');
          await tester.enterText(find.byType(TextField).at(1), 'secret123');

          await tester.tap(find.text('Sign In & Connect'));
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (!secMgr.isAccountSwitchLocked &&
                DateTime.now().isBefore(deadline)) {
              await Future<void>.delayed(const Duration(milliseconds: 25));
            }
          });
          await tester.pump();
          await tester.pumpAndSettle();
        },
        () => MockClient((req) async {
          return http.Response(
            jsonEncode({
              'access_token': 'acc-bob',
              'refresh_token': 'ref-bob',
              'user': {
                'id': 'user-bob',
                'auth_provider_id': 'fb-${'bob@udharbook.app'.hashCode.abs()}',
                'email': 'bob@udharbook.app',
                'display_name': 'Bob',
                'workspaces': {'ws-b': 'owner'},
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      expect(find.text('Account Data Protected'), findsOneWidget);
      expect(secMgr.isAccountSwitchLocked, isTrue);
      expect(fbGateway.currentUser, isNotNull);

      // Dismiss bottom sheet by tapping barrier instead of clicking conflict buttons
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.pump();

      expect(secMgr.isAccountSwitchLocked, isFalse);
      expect(fbGateway.currentUser, isNull);
      expect(boxes.transactions.containsKey('tx-alice'), isTrue);

      await tester.runAsync(() => boxes.closeAll());
    });
  });

  group('Phase 2 Regression Tests (GAP-06 & GAP-09)', () {
    test('GAP-06: logout() with omitted mode defaults to keepLocalData, while LogoutMode.clearLocalData wipes all data', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      final auth = AuthSessionService(
        firebaseGateway: _TestFirebaseGateway(
          currentUser: const FirebaseIdentityUser(
            uid: 'fb-u1',
            email: 'u1@udharbook.app',
            emailVerified: true,
          ),
        ),
        sessionStore: sessionStore,
      );
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      await auth.loginWithIdToken(
        'fb-tok',
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'access_token': 'acc-1',
                'refresh_token': 'ref-1',
                'user': {
                  'id': 'user-1',
                  'auth_provider_id': 'fb-u1',
                  'email': 'u1@udharbook.app',
                  'display_name': 'User 1',
                  'workspaces': {'ws-a': 'owner'},
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      await populateAllEightBoxesPlusQueues(boxes, queue, ownerUserId: 'user-1');

      // Omitting mode MUST preserve all 8 boxes, queue, quarantine, and owner!
      await auth.logout();
      expect(auth.isAuthenticated, isFalse);
      expect((await sessionStore.readSession()).session, isNull);
      expect(await sessionStore.readStorageOwner(), isNotNull);
      for (final b in boxes.userBoxes) {
        expect(b.isNotEmpty, isTrue, reason: '${b.name} preserved by default logout()');
      }
      expect(await queue.count(), equals(1));
      expect(await queue.quarantinedCount(), equals(1));

      // Calling secMgr.logout() directly with omitted mode MUST also preserve data
      await secMgr.logout();
      for (final b in boxes.userBoxes) {
        expect(b.isNotEmpty, isTrue);
      }

      // Explicit clearLocalData wipes everything
      await auth.logout(mode: LogoutMode.clearLocalData);
      for (final b in boxes.userBoxes) {
        expect(b.isEmpty, isTrue);
      }
      expect(await queue.count(), equals(0));
      expect(await queue.quarantinedCount(), equals(0));
      expect(await sessionStore.readStorageOwner(), isNull);
    });

    test('GAP-09: writeSession() failure during loginWithIdToken and restoreSession never persists owner or locks fresh install', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      await sessionStore.getOrCreateDeviceId();

      final fb = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-fresh',
          email: 'fresh@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(firebaseGateway: fb, sessionStore: sessionStore);
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      // Case 1: writeSession fails during fresh login
      secureStoreBacking.failWrites = true;
      final loginOk = await auth.loginWithIdToken(
        'fb-tok',
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'access_token': 'acc-fresh',
                'refresh_token': 'ref-fresh',
                'user': {
                  'id': 'user-fresh',
                  'auth_provider_id': 'fb-fresh',
                  'email': 'fresh@udharbook.app',
                  'display_name': 'Fresh User',
                  'workspaces': {'ws-f': 'owner'},
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      secureStoreBacking.failWrites = false;

      expect(loginOk, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(secMgr.state, equals(SessionState.unauthenticated));
      expect(secMgr.hasLockedOwnerData, isFalse);
      expect(await sessionStore.readStorageOwner(), isNull);
      expect((await sessionStore.readSession()).session, isNull);

      // Case 2: writeSession fails during restoreSession
      await sessionStore.writeSession(
        PersistedAuthSession(
          accessToken: 'acc-rest',
          refreshToken: 'ref-rest',
          sessionId: 'sess-rest',
          deviceId: 'dev-rest',
          backendUserId: 'user-fresh',
          firebaseUid: 'fb-fresh',
          displayName: 'Fresh User',
          email: 'fresh@udharbook.app',
          workspaces: const {'ws-f': 'owner'},
          savedAt: DateTime.utc(2026, 6, 1),
        ),
      );
      secureStoreBacking.failWrites = true;
      final restoreRes = await auth.restoreSession(
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'id': 'user-fresh',
                'email': 'fresh@udharbook.app',
                'workspaces': {'ws-f': 'owner'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      secureStoreBacking.failWrites = false;

      expect(restoreRes.status, equals(SessionRestoreStatus.corruptedSession));
      expect(auth.isAuthenticated, isFalse);
      expect(secMgr.state, equals(SessionState.unauthenticated));
      expect(secMgr.hasLockedOwnerData, isFalse);
      expect(await sessionStore.readStorageOwner(), isNull);
    });

    test('GAP-09: Corrupted or unreadable StorageOwnerRecord fails closed when non-demo Hive data exists and StorageOwnerRecord.matches rejects empty firebaseUid', () async {
      expect(
        const StorageOwnerRecord(
          backendUserId: 'user-a',
          firebaseUid: '',
        ).matches(backendUserId: 'user-a', firebaseUid: 'fb-a'),
        isFalse,
      );
      expect(
        const StorageOwnerRecord(
          backendUserId: 'user-a',
          firebaseUid: 'fb-a',
        ).matches(backendUserId: 'user-a', firebaseUid: ''),
        isFalse,
      );

      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);

      // Store corrupted owner JSON alongside real user Hive data
      await secureStoreBacking.write(
        SecureSessionStore.storageOwnerKey,
        '{corrupted-owner-json',
      );
      await boxes.transactions.put('tx-secret', '{"amount_paisa":9900}');

      // Direct readStorageOwner() must throw instead of silently returning null
      await expectLater(
        sessionStore.readStorageOwner(),
        throwsA(isA<SecureStorageException>()),
      );

      final fbB = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-bob',
          email: 'bob@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(firebaseGateway: fbB, sessionStore: sessionStore);
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      await secMgr.performStartupRecovery();
      expect(secMgr.isOwnerMetadataCorrupted, isTrue);
      expect(secMgr.hasLockedOwnerData, isTrue);
      expect(secMgr.isAccountSwitchLocked, isTrue);
      expect(await secMgr.hasPreservedUserData(), isTrue);

      // Account B cannot bind to orphaned non-demo Hive boxes!
      final bobOk = await auth.loginWithIdToken(
        'fb-bob-tok',
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'access_token': 'acc-bob',
                'refresh_token': 'ref-bob',
                'user': {
                  'id': 'user-bob',
                  'auth_provider_id': 'fb-bob',
                  'email': 'bob@udharbook.app',
                  'display_name': 'Bob',
                  'workspaces': {'ws-b': 'owner'},
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      expect(bobOk, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(
        auth.lastAuthResult?.failureReason,
        equals(AuthFailureReason.accountConflictLocked),
      );
      expect(boxes.transactions.containsKey('tx-secret'), isTrue);
    });

    test('GAP-09: refreshSession() persists before mutating memory and clears authenticated state on 401/403 rejection', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      await boxes.transactions.put('tx-keep', '{"amount":100}');

      final fb = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-1',
          email: 'u1@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(firebaseGateway: fb, sessionStore: sessionStore);
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: boxes.userBoxes,
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: secureStoreBacking),
        sessionStore: sessionStore,
      );

      await auth.loginWithIdToken(
        'fb-tok',
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'access_token': 'acc-1',
                'refresh_token': 'ref-1',
                'user': {
                  'id': 'user-1',
                  'auth_provider_id': 'fb-1',
                  'email': 'u1@udharbook.app',
                  'display_name': 'U1',
                  'workspaces': {'ws-1': 'owner'},
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );

      // 1. Storage write failure AFTER server rotation MUST NOT publish rotated
      // tokens and MUST clear the consumed refresh credential (entering
      // reauthRequired so it is never replayed) while preserving Hive data.
      secureStoreBacking.failWrites = true;
      final refreshWriteFailed = await auth.refreshSession(
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'access_token': 'acc-rotated-should-not-stick',
                'refresh_token': 'ref-rotated-should-not-stick',
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      secureStoreBacking.failWrites = false;

      expect(refreshWriteFailed, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.accessToken, isNull);
      expect(auth.refreshToken, isNull);
      expect(auth.lastRestoreResult?.status, equals(SessionRestoreStatus.reauthRequired));
      expect(secMgr.state, equals(SessionState.unauthenticated));
      expect(secMgr.hasLockedOwnerData, isTrue);
      expect((await sessionStore.readSession()).session, isNull);
      expect(boxes.transactions.containsKey('tx-keep'), isTrue);

      // Re-authenticate before testing backend 401/403 rejection.
      final reloginOk = await auth.loginWithIdToken(
        'fb-tok-2',
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'access_token': 'acc-2',
                'refresh_token': 'ref-2',
                'user': {
                  'id': 'user-1',
                  'auth_provider_id': 'fb-1',
                  'email': 'u1@udharbook.app',
                  'display_name': 'U1',
                  'workspaces': {'ws-1': 'owner'},
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      expect(reloginOk, isTrue);

      // 2. Backend 401/403 rejection MUST transition out of isAuthenticated while preserving local Hive data
      final refreshRejected = await auth.refreshSession(
        client: MockClient((_) async => http.Response('{"error":"revoked"}', 401)),
      );
      expect(refreshRejected, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.accessToken, isNull);
      expect(auth.refreshToken, isNull);
      expect(secMgr.state, equals(SessionState.unauthenticated));
      expect(secMgr.hasLockedOwnerData, isTrue);
      expect((await sessionStore.readSession()).session, isNull);
      expect(boxes.transactions.containsKey('tx-keep'), isTrue);
    });

    test('Task 4: refreshSession() coalesces concurrent calls and discards stale responses after logout', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      final fb = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-sf',
          email: 'sf@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(
        firebaseGateway: fb,
        sessionStore: sessionStore,
      );

      await auth.loginWithIdToken(
        'fb-tok',
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'access_token': 'acc-0',
                'refresh_token': 'ref-0',
                'user': {
                  'id': 'user-sf',
                  'auth_provider_id': 'fb-sf',
                  'email': 'sf@udharbook.app',
                  'display_name': 'SF User',
                  'workspaces': {'ws-1': 'owner'},
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );

      // 1. Concurrent refresh calls MUST share a single HTTP POST
      final gate1 = Completer<void>();
      var postCount = 0;
      final singleFlightClient = MockClient((_) async {
        postCount++;
        await gate1.future;
        return http.Response(
          jsonEncode({'access_token': 'acc-1', 'refresh_token': 'ref-1'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final f1 = auth.refreshSession(client: singleFlightClient);
      final f2 = auth.refreshSession(client: singleFlightClient);
      await Future<void>.delayed(Duration.zero);
      expect(postCount, equals(1));
      gate1.complete();
      final results = await Future.wait([f1, f2]);
      expect(results, equals([true, true]));
      expect(auth.accessToken, equals('acc-1'));
      expect(auth.refreshToken, equals('ref-1'));

      // 2. Stale refresh response completing after logout MUST NOT restore tokens
      final gate2 = Completer<void>();
      final staleClient = MockClient((_) async {
        await gate2.future;
        return http.Response(
          jsonEncode({'access_token': 'acc-stale', 'refresh_token': 'ref-stale'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final staleFuture = auth.refreshSession(client: staleClient);
      await Future<void>.delayed(Duration.zero);
      await auth.logout(mode: LogoutMode.keepLocalData);
      gate2.complete();
      expect(await staleFuture, isFalse);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.accessToken, isNull);
      expect(auth.refreshToken, isNull);
      expect((await sessionStore.readSession()).session, isNull);
    });

    test('Task 5A: writeSession failure during restoreSession clears old consumed credential so restart cannot replay it', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      await sessionStore.writeSession(
        PersistedAuthSession(
          accessToken: 'acc-expired',
          refreshToken: 'ref-consumed',
          sessionId: 'sess-5a',
          deviceId: 'dev-5a',
          backendUserId: 'user-5a',
          firebaseUid: 'fb-5a',
          displayName: 'User 5A',
          email: 'u5a@udharbook.app',
          workspaces: const {'ws-1': 'owner'},
          savedAt: DateTime.now().toUtc(),
        ),
      );
      await sessionStore.writeStorageOwner(
        const StorageOwnerRecord(
          backendUserId: 'user-5a',
          firebaseUid: 'fb-5a',
          displayName: 'User 5A',
          email: 'u5a@udharbook.app',
        ),
      );

      final fb = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-5a',
          email: 'u5a@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(
        firebaseGateway: fb,
        sessionStore: sessionStore,
      );

      var refreshCalls = 0;
      secureStoreBacking.failWrites = true;
      final res1 = await auth.restoreSession(
        client: MockClient((req) async {
          if (req.url.path == '/api/v1/auth/me') {
            return http.Response('{"error":"expired"}', 401);
          }
          if (req.url.path == '/api/v1/auth/refresh') {
            refreshCalls++;
            return http.Response(
              jsonEncode({'access_token': 'acc-new', 'refresh_token': 'ref-new'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 404);
        }),
      );
      secureStoreBacking.failWrites = false;

      expect(refreshCalls, 1);
      expect(res1.status, SessionRestoreStatus.reauthRequired);
      expect((await sessionStore.readSession()).session, isNull);
      expect((await sessionStore.readStorageOwner())?.backendUserId, 'user-5a');

      // Simulated cold restart must NOT replay ref-consumed.
      final auth2 = AuthSessionService(
        firebaseGateway: fb,
        sessionStore: sessionStore,
      );
      final res2 = await auth2.restoreSession(
        client: MockClient((_) async {
          refreshCalls++;
          return http.Response('{}', 200);
        }),
      );
      expect(res2.status, SessionRestoreStatus.reauthRequired);
      expect(refreshCalls, 1);
    });

    test('Post-merge Task 5: lost refresh response after server rotation preserves encrypted data and terminates safely on replay rejection', () async {
      final secureStoreBacking = InMemorySecureKeyStore();
      final cipher =
          await HiveEncryptionService(keyStore: secureStoreBacking).getCipher();
      final boxes = await openAllEncryptedBoxes(cipher);
      final queue =
          HiveSyncQueue(boxes.syncQueueBox, quarantineBox: boxes.quarantineBox);
      await boxes.transactions.put('tx-lost', '{"id":"tx-lost"}');
      await boxes.quarantineBox.put('q-lost', '{"bad":"entry"}');
      await queue.enqueue(
        PendingSyncOperation(
          id: 'op-lost',
          entityType: 'transaction',
          entityId: 'tx-lost',
          action: 'upsert',
          snapshot: {'id': 'tx-lost', 'amount_paisa': 25000},
          clientVersion: 1,
          createdAt: DateTime.now().toUtc(),
          workspaceId: 'ws-lost',
        ),
      );

      final sessionStore = SecureSessionStore(keyStore: secureStoreBacking);
      await sessionStore.writeSession(
        PersistedAuthSession(
          accessToken: 'acc-expired',
          refreshToken: 'ref-spent-lost',
          sessionId: 'sess-lost',
          deviceId: 'dev-lost',
          backendUserId: 'user-lost',
          firebaseUid: 'fb-lost',
          displayName: 'Lost Resp User',
          email: 'lost@udharbook.app',
          workspaces: const {'ws-lost': 'owner'},
          savedAt: DateTime.now().toUtc(),
        ),
      );
      await sessionStore.writeStorageOwner(
        const StorageOwnerRecord(
          backendUserId: 'user-lost',
          firebaseUid: 'fb-lost',
          displayName: 'Lost Resp User',
          email: 'lost@udharbook.app',
        ),
      );

      // Simulate server state: ref-spent-lost gets consumed on attempt 1, response lost.
      var tokenConsumedOnServer = false;
      var familyRevokedOnServer = false;
      var refreshCalls = 0;
      final serverClient = MockClient((req) async {
        if (req.url.path == '/api/v1/auth/me') {
          return http.Response('{"error":"expired"}', 401);
        }
        if (req.url.path == '/api/v1/auth/refresh') {
          refreshCalls++;
          if (!tokenConsumedOnServer) {
            tokenConsumedOnServer = true;
            // Server committed rotation but response dropped in transit.
            throw const SocketException('Connection reset before response');
          }
          // Second attempt replays spent token -> server revokes family & returns 401.
          familyRevokedOnServer = true;
          return http.Response('{"error":"Invalid or expired refresh token."}', 401);
        }
        return http.Response('{}', 404);
      });

      final fb = _TestFirebaseGateway(
        currentUser: const FirebaseIdentityUser(
          uid: 'fb-lost',
          email: 'lost@udharbook.app',
          emailVerified: true,
        ),
      );
      final auth = AuthSessionService(
        firebaseGateway: fb,
        sessionStore: sessionStore,
      );

      // Attempt 1: lost response -> offlineRecoverable, all encrypted data preserved.
      final res1 = await auth.restoreSession(client: serverClient);
      expect(res1.status, SessionRestoreStatus.offlineRecoverable);
      expect(tokenConsumedOnServer, isTrue);
      expect(refreshCalls, 1);
      expect(boxes.transactions.containsKey('tx-lost'), isTrue);
      expect(boxes.quarantineBox.containsKey('q-lost'), isTrue);
      expect(await queue.count(), 1);
      expect((await sessionStore.readStorageOwner())?.backendUserId, 'user-lost');

      // Attempt 2: replay triggers server family revocation -> reauthRequired & cleared.
      final res2 = await auth.restoreSession(client: serverClient);
      expect(res2.status, SessionRestoreStatus.reauthRequired);
      expect(familyRevokedOnServer, isTrue);
      expect(refreshCalls, 2);
      expect((await sessionStore.readSession()).session, isNull);
      expect(boxes.transactions.containsKey('tx-lost'), isTrue);
      expect(boxes.quarantineBox.containsKey('q-lost'), isTrue);
      expect(await queue.count(), 1);
      expect((await sessionStore.readStorageOwner())?.backendUserId, 'user-lost');

      // Attempt 3: restart never replays again.
      final res3 = await AuthSessionService(
        firebaseGateway: fb,
        sessionStore: sessionStore,
      ).restoreSession(client: serverClient);
      expect(res3.status, SessionRestoreStatus.reauthRequired);
      expect(refreshCalls, 2);
    });
  });
}
