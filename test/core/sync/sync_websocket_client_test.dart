import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:udhar_book/core/sync/sync_engine.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_websocket_client.dart';
import 'package:udhar_book/core/sync/ws_transport_adapter.dart';
import 'package:udhar_book/core/workspaces/active_workspace_controller.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';
import 'package:udhar_book/features/auth/auth_session_service.dart';
import 'package:udhar_book/presentation/widgets/sync_status_indicator.dart';

class _FakeWsSocket implements WsSocket {
  final StreamController<dynamic> controller = StreamController<dynamic>.broadcast();
  final List<String> sent = [];
  int? _closeCode;
  String? _closeReason;
  bool closed = false;

  @override
  Stream<dynamic> get stream => controller.stream;

  @override
  int? get closeCode => _closeCode;

  @override
  String? get closeReason => _closeReason;

  @override
  void add(String message) {
    sent.add(message);
  }

  void simulateServerMessage(Map<String, dynamic> payload) {
    controller.add(jsonEncode(payload));
  }

  void simulateServerClose(int code, [String reason = '']) {
    _closeCode = code;
    _closeReason = reason;
    controller.close();
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    if (closed) return;
    closed = true;
    _closeCode = code;
    _closeReason = reason;
    await controller.close();
  }
}

class _NoopSyncTransport implements ISyncTransport {
  int pullCalls = 0;

  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async {
    pullCalls++;
    return {'entities': {}, 'max_version': sinceVersion, 'has_more': false};
  }

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async {
    return {'accepted': [], 'conflicts': []};
  }
}

void main() {
  const wsA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const wsB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

  Future<(AuthSessionService, ActiveWorkspaceController, SyncEngine, _NoopSyncTransport)>
      buildHarness({List<String>? wsIds}) async {
    final ids = wsIds ?? [wsA];
    final auth = AuthSessionService(
      apiBaseUrl: 'https://fin-core-api.onrender.com',
    );
    await auth.loginWithIdToken(
      'fb-tok',
      client: MockClient((req) async {
        return http.Response(
          jsonEncode({
            'access_token': 'jwt-access-1',
            'refresh_token': 'jwt-refresh-1',
            'user': {
              'id': '11111111-1111-4111-8111-111111111111',
              'auth_provider_id': 'fb-1',
              'email': 'u@udharbook.app',
              'display_name': 'U',
              'workspaces': {},
            },
          }),
          200,
        );
      }),
    );

    final wsCtrl = ActiveWorkspaceController(
      authService: auth,
      client: MockClient((req) async {
        return http.Response(
          jsonEncode({
            'workspaces': [
              for (final id in ids) {'id': id, 'name': 'WS-$id', 'role': 'owner'},
            ],
          }),
          200,
        );
      }),
    );
    await wsCtrl.initializeForCurrentSession();
    if (ids.length > 1) {
      await wsCtrl.selectWorkspace(ids.first);
    }

    final transport = _NoopSyncTransport();
    final engine = SyncEngine(
      queue: InMemorySyncQueue(),
      transport: transport,
      onApplyPulledEntities: (_, __) async {},
      isAuthenticated: () => auth.isAuthenticated,
      getActiveUserId: () => auth.currentUser?.id,
    );
    return (auth, wsCtrl, engine, transport);
  }

  test('authenticates in-band without token in URI, subscribes, deduplicates events, and switches workspaces', () async {
    final (auth, wsCtrl, engine, transport) = await buildHarness(wsIds: [wsA, wsB]);
    final sockets = <_FakeWsSocket>[];
    final uris = <Uri>[];

    final wsClient = SyncWebSocketClient(
      authService: auth,
      workspaceController: wsCtrl,
      syncEngine: engine,
      eventDebounce: const Duration(milliseconds: 20),
      connector: (uri, {timeout = const Duration(seconds: 30)}) async {
        uris.add(uri);
        final sock = _FakeWsSocket();
        sockets.add(sock);
        return sock;
      },
    );

    await wsClient.synchronizeConnectionState();
    expect(uris.single.toString(), 'wss://fin-core-api.onrender.com/api/v1/sync/ws');
    expect(uris.single.hasQuery, isFalse);

    final sock = sockets.single;
    expect(jsonDecode(sock.sent.first), {'type': 'auth', 'token': 'jwt-access-1'});

    sock.simulateServerMessage({'type': 'auth_success', 'user_id': auth.currentUser!.id});
    await Future<void>.delayed(Duration.zero);
    expect(wsClient.isConnected, isTrue);
    expect(jsonDecode(sock.sent[1]), {
      'type': 'subscribe',
      'workspace_ids': [wsA],
    });
    // Zero artificial keep-alive ping frames!
    expect(sock.sent.any((m) => m.contains('"ping"')), isFalse);

    // Duplicate event_id triggers only one incremental pull.
    sock.simulateServerMessage({
      'workspace_id': wsA,
      'event_id': 'tx1_2',
      'entity_type': 'transaction',
    });
    sock.simulateServerMessage({
      'workspace_id': wsA,
      'event_id': 'tx1_2',
      'entity_type': 'transaction',
    });
    // Event for other workspace is ignored.
    sock.simulateServerMessage({
      'workspace_id': wsB,
      'event_id': 'tx2_1',
      'entity_type': 'transaction',
    });
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(transport.pullCalls, 1);

    // Switching workspace unsubscribes wsA and subscribes wsB.
    await wsCtrl.selectWorkspace(wsB);
    await wsClient.synchronizeConnectionState();
    expect(wsClient.subscribedWorkspaceId, wsB);
    expect(sock.sent.any((m) => m.contains('"unsubscribe"') && m.contains(wsA)), isTrue);
    expect(sock.sent.any((m) => m.contains('"subscribe"') && m.contains(wsB)), isTrue);

    wsClient.dispose();
  });

  test('closes cleanly on pause, reconnects on resume, and handles FORBIDDEN revocation', () async {
    final (auth, wsCtrl, engine, transport) = await buildHarness();
    final sockets = <_FakeWsSocket>[];
    String? revokedWs;

    final wsClient = SyncWebSocketClient(
      authService: auth,
      workspaceController: wsCtrl,
      syncEngine: engine,
      onWorkspaceRevoked: (id) async => revokedWs = id,
      connector: (uri, {timeout = const Duration(seconds: 30)}) async {
        final s = _FakeWsSocket();
        sockets.add(s);
        return s;
      },
    );

    await wsClient.synchronizeConnectionState();
    sockets.last.simulateServerMessage({'type': 'auth_success'});
    await Future<void>.delayed(Duration.zero);
    expect(wsClient.isConnected, isTrue);

    await wsClient.handleAppPaused();
    expect(wsClient.isConnected, isFalse);
    expect(sockets.first.closed, isTrue);

    await wsClient.handleAppResumed();
    sockets.last.simulateServerMessage({'type': 'auth_success'});
    await Future<void>.delayed(Duration.zero);
    expect(wsClient.isConnected, isTrue);
    expect(transport.pullCalls, greaterThanOrEqualTo(1));

    sockets.last.simulateServerMessage({
      'type': 'error',
      'code': 'FORBIDDEN',
      'workspace_id': wsA,
    });
    await Future<void>.delayed(Duration.zero);
    expect(revokedWs, wsA);

    wsClient.dispose();
  });

  test('handles close code 4001 by stopping with sessionExpired when refresh fails', () async {
    final (auth, wsCtrl, engine, _) = await buildHarness();
    final sockets = <_FakeWsSocket>[];

    final wsClient = SyncWebSocketClient(
      authService: auth,
      workspaceController: wsCtrl,
      syncEngine: engine,
      refreshAuth: () async => false,
      connector: (uri, {timeout = const Duration(seconds: 30)}) async {
        final s = _FakeWsSocket();
        sockets.add(s);
        return s;
      },
    );

    await wsClient.synchronizeConnectionState();
    sockets.single.simulateServerClose(4001, 'Unauthorized');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(wsClient.state, RealtimeConnectionState.sessionExpired);
    wsClient.dispose();
  });

  test('SyncStatusIndicator reports honest states and never shows Synced with pending ops', () {
    expect(
      SyncStatusIndicator.resolveDisplay(
        const SyncStatus(),
        isAuthenticated: false,
        activeWorkspaceId: '',
      ).label,
      'Local only',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        const SyncStatus(),
        isAuthenticated: false,
        isSigningIn: true,
        activeWorkspaceId: '',
      ).label,
      'Signing in',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        const SyncStatus(),
        isAuthenticated: true,
        workspaceStatus: WorkspaceInitStatus.loading,
        activeWorkspaceId: '',
      ).label,
      'Loading workspaces',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        const SyncStatus(),
        isAuthenticated: true,
        workspaceStatus: WorkspaceInitStatus.creating,
        activeWorkspaceId: '',
      ).label,
      'Creating workspace',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        const SyncStatus(),
        isAuthenticated: true,
        workspaceStatus: WorkspaceInitStatus.ready,
        realtimeState: RealtimeConnectionState.connecting,
        activeWorkspaceId: wsA,
      ).label,
      'Connecting',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        SyncStatus(
          pendingOperationsCount: 3,
          lastSyncTime: DateTime.now(),
          lastSyncedWorkspaceId: wsA,
        ),
        isAuthenticated: true,
        workspaceStatus: WorkspaceInitStatus.ready,
        activeWorkspaceId: wsA,
      ).label,
      '3 pending',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        SyncStatus(
          lastSyncTime: DateTime.now(),
          lastSyncedWorkspaceId: wsA,
        ),
        isAuthenticated: true,
        workspaceStatus: WorkspaceInitStatus.ready,
        activeWorkspaceId: wsA,
      ).label,
      'Synced',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        SyncStatus(
          lastSyncTime: DateTime.now(),
          lastSyncedWorkspaceId: 'default-workspace',
        ),
        isAuthenticated: true,
        workspaceStatus: WorkspaceInitStatus.ready,
        activeWorkspaceId: 'default-workspace',
      ).label,
      'Not synced',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        const SyncStatus(),
        isAuthenticated: true,
        workspaceStatus: WorkspaceInitStatus.accessRevoked,
        activeWorkspaceId: wsA,
      ).label,
      'Access revoked',
    );
    expect(
      SyncStatusIndicator.resolveDisplay(
        const SyncStatus(),
        isAuthenticated: true,
        workspaceStatus: WorkspaceInitStatus.sessionExpired,
        activeWorkspaceId: wsA,
      ).label,
      'Session expired',
    );
  });
}
