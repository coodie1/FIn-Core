import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/security/encryption_service.dart';
import 'package:udhar_book/core/security/session_security_manager.dart';
import 'package:udhar_book/core/sync/http_sync_transport.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/features/auth/firebase_auth_gateway.dart';
import 'package:udhar_book/features/auth/secure_session_store.dart';
import 'package:udhar_book/features/workspaces/audit_log_dialog.dart';
import 'package:udhar_book/features/workspaces/invitation_dialogs.dart';

class _FakeFirebaseGateway implements FirebaseAuthGateway {
  _FakeFirebaseGateway({this.currentUser});

  @override
  FirebaseIdentityUser? currentUser;

  @override
  bool get isInitialized => true;

  @override
  String? get initializationError => null;

  @override
  Future<void> initialize() async {}

  @override
  Future<FirebaseIdentityUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async =>
      throw UnimplementedError();

  @override
  Future<FirebaseIdentityUser> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> sendEmailVerification() async {}

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {}

  @override
  Future<FirebaseIdentityUser?> reloadCurrentUser() async => currentUser;

  @override
  Future<String> getIdToken({bool forceRefresh = false}) async => 'fb-tok';

  @override
  Future<void> signOut() async {
    currentUser = null;
  }
}

class _MutableKeyStore implements SecureKeyStore {
  final Map<String, String> _data = {};
  bool failWrites = false;

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) {
      throw const SecureStorageException('Simulated keystore write failure');
    }
    _data[key] = value;
  }

  Future<void> delete(String key) async {
    _data.remove(key);
  }
}

Future<AuthSessionService> _loggedInAuth({
  required String userId,
  required String firebaseUid,
  required String email,
  required String accessToken,
  required String refreshToken,
  SecureSessionStore? sessionStore,
  SessionSecurityManager? securityManager,
}) async {
  final auth = AuthSessionService(
    apiBaseUrl: 'https://api.example.test',
    firebaseGateway: _FakeFirebaseGateway(
      currentUser: FirebaseIdentityUser(
        uid: firebaseUid,
        email: email,
        emailVerified: true,
      ),
    ),
    sessionStore: sessionStore,
  );
  if (securityManager != null) {
    auth.attachSecurityManager(securityManager);
  }
  final ok = await auth.loginWithIdToken(
    'fb-tok',
    client: MockClient((_) async => http.Response(
          jsonEncode({
            'access_token': accessToken,
            'refresh_token': refreshToken,
            'user': {
              'id': userId,
              'auth_provider_id': firebaseUid,
              'email': email,
              'display_name': 'Test User',
              'workspaces': {'ws-1': 'owner'},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        )),
  );
  expect(ok, isTrue);
  return auth;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('udhar_auth03_');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('AUTH-03: Shared single-flight 401 refresh & retry safety', () {
    test('1, 2, 3, 4: Concurrent 401s share ONE refresh; late 401 reuses rotated token', () async {
      final keyStore = _MutableKeyStore();
      final store = SecureSessionStore(keyStore: keyStore);
      final auth = await _loggedInAuth(
        userId: 'user-a',
        firebaseUid: 'fb-a',
        email: 'a@example.test',
        accessToken: 'acc-0',
        refreshToken: 'ref-0',
        sessionStore: store,
      );

      final refreshGate = Completer<void>();
      var refreshCalls = 0;
      final seenTokens = <String>[];
      final refreshClient = MockClient((req) async {
        expect(req.url.path, '/api/v1/auth/refresh');
        refreshCalls++;
        await refreshGate.future;
        return http.Response(
          jsonEncode({'access_token': 'acc-1', 'refresh_token': 'ref-1'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final f1 = auth.sendAuthenticatedRequest(
        (tok) async {
          seenTokens.add('r1:$tok');
          return tok == 'acc-0'
              ? http.Response('{"error":"expired"}', 401)
              : http.Response('{"ok":1}', 200);
        },
        refreshClient: refreshClient,
      );
      final f2 = auth.sendAuthenticatedRequest(
        (tok) async {
          seenTokens.add('r2:$tok');
          return tok == 'acc-0'
              ? http.Response('{"error":"expired"}', 401)
              : http.Response('{"ok":2}', 200);
        },
        refreshClient: refreshClient,
      );

      await Future<void>.delayed(Duration.zero);
      expect(refreshCalls, 1);
      refreshGate.complete();

      final responses = await Future.wait([f1, f2]);
      expect(responses.map((r) => r.statusCode), [200, 200]);
      expect(refreshCalls, 1);
      expect(seenTokens, containsAll(['r1:acc-0', 'r2:acc-0', 'r1:acc-1', 'r2:acc-1']));

      // Late 401 arriving AFTER rotation completes must reuse acc-1 without a 2nd refresh!
      final lateGate = Completer<void>();
      final lateFuture = auth.sendAuthenticatedRequest(
        (tok) async {
          if (tok == 'acc-0') {
            await lateGate.future;
            return http.Response('{"error":"expired"}', 401);
          }
          return http.Response('{"ok":"late"}', 200);
        },
        refreshClient: refreshClient,
      );
      // Simulate rotation happening while late request was already in flight with acc-0.
      final refreshNow = await auth.refreshSession(
        client: MockClient((_) async => http.Response(
              jsonEncode({'access_token': 'acc-2', 'refresh_token': 'ref-2'}),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      expect(refreshNow, isTrue);
      lateGate.complete();

      final lateRes = await lateFuture;
      expect(lateRes.statusCode, 200);
      expect(refreshCalls, 1); // ZERO extra calls on refreshClient!
      expect(auth.accessToken, 'acc-2');
    });

    test('5, 6, 7: Second 401 stops without loop; 403 does not trigger refresh; allowRetry=false skips refresh', () async {
      final auth = await _loggedInAuth(
        userId: 'user-a',
        firebaseUid: 'fb-a',
        email: 'a@example.test',
        accessToken: 'acc-0',
        refreshToken: 'ref-0',
      );

      var refreshCalls = 0;
      var sendCalls = 0;
      final refreshClient = MockClient((_) async {
        refreshCalls++;
        return http.Response(
          jsonEncode({'access_token': 'acc-1', 'refresh_token': 'ref-1'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      // Second 401 terminates cleanly after exactly 1 retry.
      final r401 = await auth.sendAuthenticatedRequest(
        (tok) async {
          sendCalls++;
          return http.Response('{"error":"still_unauthorized"}', 401);
        },
        refreshClient: refreshClient,
      );
      expect(r401.statusCode, 401);
      expect(sendCalls, 2);
      expect(refreshCalls, 1);

      // Permission denied 403 NEVER triggers refresh.
      final r403 = await auth.sendAuthenticatedRequest(
        (_) async => http.Response('{"error":"forbidden"}', 403),
        refreshClient: refreshClient,
      );
      expect(r403.statusCode, 403);
      expect(refreshCalls, 1);

      // allowRetry=false NEVER triggers refresh (e.g. login/refresh/logout).
      final rNoRetry = await auth.sendAuthenticatedRequest(
        (_) async => http.Response('{"error":"unauth"}', 401),
        allowRetry: false,
        refreshClient: refreshClient,
      );
      expect(rNoRetry.statusCode, 401);
      expect(refreshCalls, 1);
    });

    test('8, 9, 12: Refresh network failure & storage write failure preserve Hive data and never replay consumed token', () async {
      final keyStore = _MutableKeyStore();
      final store = SecureSessionStore(keyStore: keyStore);
      final enc = HiveEncryptionService(keyStore: keyStore);
      final cipher = await enc.getCipher();
      final txBox = await Hive.openBox<String>('txs', encryptionCipher: cipher);
      final qBox = await Hive.openBox<String>('q', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>('quar', encryptionCipher: cipher);
      final queue = HiveSyncQueue(qBox, quarantineBox: quarantineBox);
      await txBox.put('tx-1', '{"id":"tx-1"}');
      await queue.enqueue(PendingSyncOperation(
        id: 'op-1',
        entityType: 'transaction',
        entityId: 'tx-1',
        action: 'upsert',
        workspaceId: 'ws-1',
        snapshot: {'id': 'tx-1', 'amount_paisa': 50000},
        clientVersion: 1,
        createdAt: DateTime.now().toUtc(),
      ));

      final auth = await _loggedInAuth(
        userId: 'user-a',
        firebaseUid: 'fb-a',
        email: 'a@example.test',
        accessToken: 'acc-0',
        refreshToken: 'ref-0',
        sessionStore: store,
      );
      final secMgr = SessionSecurityManager(
        authService: auth,
        userBoxes: [txBox],
        syncQueue: queue,
        markerStore: SecureKeyStoreCleanupMarkerStore(keyStore: keyStore),
        sessionStore: store,
      );
      auth.attachSecurityManager(secMgr);

      // Network failure preserves session & pending data.
      final netFail = await auth.refreshSession(
        client: MockClient((_) async => throw const SocketException('offline')),
      );
      expect(netFail, isFalse);
      expect(auth.isAuthenticated, isTrue);
      expect(txBox.containsKey('tx-1'), isTrue);
      expect(await queue.count(), 1);

      // Secure storage write failure AFTER server rotation clears consumed token
      // from memory so it can NEVER be replayed, while preserving all Hive data!
      keyStore.failWrites = true;
      var rotationAttempts = 0;
      final writeFail = await auth.refreshSession(
        client: MockClient((_) async {
          rotationAttempts++;
          return http.Response(
            jsonEncode({'access_token': 'acc-new', 'refresh_token': 'ref-new'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      keyStore.failWrites = false;

      expect(writeFail, isFalse);
      expect(rotationAttempts, 1);
      expect(auth.isAuthenticated, isFalse);
      expect(auth.refreshToken, isNull);
      expect(auth.lastRestoreResult?.status, SessionRestoreStatus.reauthRequired);
      expect(txBox.containsKey('tx-1'), isTrue);
      expect(await queue.count(), 1);

      // Subsequent refresh call does NOT replay any consumed credential.
      final replayAttempt = await auth.refreshSession(
        client: MockClient((_) async {
          rotationAttempts++;
          return http.Response('{}', 200);
        }),
      );
      expect(replayAttempt, isFalse);
      expect(rotationAttempts, 1);
    });

    test('10, 11: Logout or account switch during refresh rejects stale result and preserves new account', () async {
      final keyStore = _MutableKeyStore();
      final store = SecureSessionStore(keyStore: keyStore);
      final auth = await _loggedInAuth(
        userId: 'user-a',
        firebaseUid: 'fb-a',
        email: 'a@example.test',
        accessToken: 'acc-a0',
        refreshToken: 'ref-a0',
        sessionStore: store,
      );

      final gate = Completer<void>();
      final staleRefresh = auth.sendAuthenticatedRequest(
        (tok) async => http.Response('{"error":"expired"}', 401),
        refreshClient: MockClient((_) async {
          await gate.future;
          return http.Response(
            jsonEncode({'access_token': 'acc-a1', 'refresh_token': 'ref-a1'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      await Future<void>.delayed(Duration.zero);

      // Account switches to B before A's refresh returns.
      await auth.logout(mode: LogoutMode.keepLocalData);
      final switched = await auth.loginWithIdToken(
        'fb-b',
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'access_token': 'acc-b0',
                'refresh_token': 'ref-b0',
                'user': {
                  'id': 'user-b',
                  'auth_provider_id': 'fb-b',
                  'email': 'b@example.test',
                  'display_name': 'User B',
                  'workspaces': {'ws-2': 'owner'},
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            )),
      );
      expect(switched, isTrue);

      gate.complete();
      final res = await staleRefresh;
      expect(res.statusCode, 401);
      expect(auth.currentUser?.id, 'user-b');
      expect(auth.accessToken, 'acc-b0');
      expect(auth.refreshToken, 'ref-b0');
      expect((await store.readSession()).session?.backendUserId, 'user-b');
    });

    test('13, 14, 15: Sync pull/push recover on 401 preserving exact entity UUIDs; timeout/5xx never duplicated', () async {
      final auth = await _loggedInAuth(
        userId: 'user-a',
        firebaseUid: 'fb-a',
        email: 'a@example.test',
        accessToken: 'acc-0',
        refreshToken: 'ref-0',
      );

      final seenAuthHeaders = <String?>[];
      final seenPushBodies = <String>[];
      var refreshCount = 0;

      final apiClient = MockClient((req) async {
        if (req.url.path == '/api/v1/auth/refresh') {
          refreshCount++;
          return http.Response(
            jsonEncode({'access_token': 'acc-1', 'refresh_token': 'ref-1'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        seenAuthHeaders.add(req.headers['authorization']);
        if (req.url.path.endsWith('/sync/pull')) {
          if (req.headers['authorization'] == 'Bearer acc-0') {
            return http.Response('{"error":"expired"}', 401);
          }
          return http.Response(
            jsonEncode({'entities': <String, dynamic>{}, 'max_version': 5, 'has_more': false}),
            200,
          );
        }
        if (req.url.path.endsWith('/sync/push')) {
          seenPushBodies.add(req.body);
          if (req.headers['authorization'] == 'Bearer acc-1') {
            // Simulate 503 uncertain outcome — must NOT retry!
            return http.Response('{"error":"unavailable"}', 503);
          }
          return http.Response('{"error":"expired"}', 401);
        }
        return http.Response('{}', 404);
      });

      final transport = HttpSyncTransport(
        baseUrl: 'https://api.example.test',
        getAuthToken: () => auth.accessToken ?? '',
        authenticatedRequest: (send, {bool allowRetry = true}) =>
            auth.sendAuthenticatedRequest(
          send,
          allowRetry: allowRetry,
          refreshClient: apiClient,
        ),
        client: apiClient,
      );

      // Pull recovers cleanly via 401 refresh.
      final pullRes = await transport.pull(workspaceId: 'ws-1', sinceVersion: 0);
      expect(pullRes['max_version'], 5);
      expect(refreshCount, 1);

      // Force expired token to test push 401 -> refresh -> exact payload preserved, then 503 NOT retried.
      final auth2 = await _loggedInAuth(
        userId: 'user-a',
        firebaseUid: 'fb-a',
        email: 'a@example.test',
        accessToken: 'acc-0',
        refreshToken: 'ref-0',
      );
      final transport2 = HttpSyncTransport(
        baseUrl: 'https://api.example.test',
        getAuthToken: () => auth2.accessToken ?? '',
        authenticatedRequest: (send, {bool allowRetry = true}) =>
            auth2.sendAuthenticatedRequest(
          send,
          allowRetry: allowRetry,
          refreshClient: apiClient,
        ),
        client: apiClient,
      );
      await expectLater(
        transport2.push(
          workspaceId: 'ws-1',
          changes: [
            {
              'entity_type': 'transaction',
              'entity_id': 'tx-fixed-uuid',
              'action': 'upsert',
              'payload': {'id': 'tx-fixed-uuid', 'amount_paisa': 12345},
            },
          ],
        ),
        throwsA(isA<SyncHttpException>().having((e) => e.statusCode, 'statusCode', 503)),
      );
      expect(seenPushBodies, hasLength(2));
      expect(seenPushBodies[0], equals(seenPushBodies[1]));
      expect(seenPushBodies[0], contains('tx-fixed-uuid'));
      expect(seenAuthHeaders, contains('Bearer acc-0'));
      expect(seenAuthHeaders, contains('Bearer acc-1'));
    });

    testWidgets('16: AuditLogDialog and InvitationDialogs recover cleanly on 401 refresh', (tester) async {
      final auth = await _loggedInAuth(
        userId: 'user-a',
        firebaseUid: 'fb-a',
        email: 'a@example.test',
        accessToken: 'acc-0',
        refreshToken: 'ref-0',
      );
      var refreshCalls = 0;
      final client = MockClient((req) async {
        if (req.url.path == '/api/v1/auth/refresh') {
          refreshCalls++;
          return http.Response(
            jsonEncode({'access_token': 'acc-1', 'refresh_token': 'ref-1'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.headers['authorization'] == 'Bearer acc-0') {
          return http.Response('{"error":"expired"}', 401);
        }
        if (req.url.path.endsWith('/audit-log')) {
          return http.Response(
            jsonEncode({
              'entries': [
                {
                  'id': 'a1',
                  'action': 'CREATE',
                  'table_name': 'ledger_transactions',
                  'record_id': 'tx-12345678',
                  'changed_by': 'Owner',
                  'created_at': '2026-12-25T10:00:00Z',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/members')) {
          return http.Response(
            jsonEncode({
              'workspace_id': 'ws-1',
              'members': [
                {
                  'id': 'm1',
                  'display_name': 'Real Member',
                  'email': 'm@example.test',
                  'role': 'editor',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => AuditLogDialog.show(
                      ctx,
                      workspaceId: 'ws-1',
                      workspaceName: 'Flat',
                      authService: auth,
                      client: client,
                    ),
                    child: const Text('Audit'),
                  ),
                  ElevatedButton(
                    onPressed: () => InvitationDialogs.showManageMembersModal(
                      ctx,
                      workspaceId: 'ws-1',
                      workspaceName: 'Flat',
                      authService: auth,
                      client: client,
                    ),
                    child: const Text('Members'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Audit'));
      await tester.pumpAndSettle();
      expect(refreshCalls, 1);
      expect(find.textContaining('Owner'), findsOneWidget);
      Navigator.of(tester.element(find.textContaining('Owner'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Members'));
      await tester.pumpAndSettle();
      expect(refreshCalls, 1); // Already refreshed to acc-1!
      expect(find.text('Real Member'), findsOneWidget);
      expect(Money.fromPaisa(100).paisa, 100);
    });
  });
}
