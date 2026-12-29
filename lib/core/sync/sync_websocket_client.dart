import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';
import 'package:flutter/foundation.dart';
import '../../features/auth/auth_session_service.dart';
import '../config/api_config.dart';
import '../security/session_security_manager.dart';
import '../workspaces/active_workspace_controller.dart';
import 'sync_engine.dart';
import 'ws_transport_adapter.dart';

enum RealtimeConnectionState {
  disconnected,
  connecting,
  authenticating,
  connected,
  reconnecting,
  sessionExpired,
  accessRevoked,
}

/// Authenticated, workspace-scoped WebSocket client matching
/// `server/lib/sync/sync_websocket_handler.dart`.
///
/// Protocol & security invariants:
/// - Derives `wss://` / `ws://` URI strictly from `ApiConfig.webSocketUri`.
/// - Never puts JWTs in URL query strings; authenticates in-band via
///   `{"type":"auth","token":"..."}` after TLS upgrade.
/// - Never logs JWTs, auth frames, emails, or raw private payloads.
/// - Subscribes exclusively to the active validated cloud workspace UUID.
/// - Handles server close code `4001` (unauthorized) with at most one
///   single-flight `authService.refreshSession()` attempt; stops on failure.
/// - Handles `4003` (account deactivated) and `FORBIDDEN` workspace errors
///   immediately without retry loops.
/// - Never sends artificial keep-alive pings (respects Render Free sleep).
/// - Uses bounded exponential backoff with jitter; REST sync fallback stays
///   fully operational whenever disconnected.
/// - Implements [IRealtimeConnection] so logout/account switch terminates the
///   socket immediately.
class SyncWebSocketClient extends ChangeNotifier
    implements IRealtimeConnection {
  static const int maxReconnectAttempts = 8;
  static const int maxSeenEventIds = 256;

  final AuthSessionService authService;
  final ActiveWorkspaceController workspaceController;
  final SyncEngine syncEngine;
  final WsConnector _connector;
  final Random _random;
  final Duration connectTimeout;
  final Duration eventDebounce;
  final Duration baseBackoff;
  final Duration maxBackoff;
  final Future<void> Function(String workspaceId)? onWorkspaceRevoked;
  final Future<bool> Function()? refreshAuth;

  RealtimeConnectionState _state = RealtimeConnectionState.disconnected;
  WsSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _syncDebounceTimer;
  String? _subscribedWorkspaceId;
  int _reconnectAttempts = 0;
  bool _authRefreshAttemptedForClose = false;
  bool _suspended = false;
  bool _disposed = false;
  int _connectionGeneration = 0;
  final List<String> _recentEventIds = [];
  final Set<String> _recentEventIdSet = {};

  SyncWebSocketClient({
    required this.authService,
    required this.workspaceController,
    required this.syncEngine,
    WsConnector? connector,
    Random? random,
    this.connectTimeout = const Duration(seconds: 30),
    this.eventDebounce = const Duration(milliseconds: 200),
    this.baseBackoff = const Duration(seconds: 1),
    this.maxBackoff = const Duration(seconds: 30),
    this.onWorkspaceRevoked,
    this.refreshAuth,
  })  : _connector = connector ?? defaultWsConnector,
        _random = random ?? Random();

  RealtimeConnectionState get state => _state;
  String? get subscribedWorkspaceId => _subscribedWorkspaceId;
  int get reconnectAttempts => _reconnectAttempts;
  bool get isSuspended => _suspended;

  @override
  bool get isConnected => _state == RealtimeConnectionState.connected;

  Uri get endpointUri => ApiConfig.webSocketUri(
        authService.apiBaseUrl,
        path: '/api/v1/sync/ws',
      );

  /// Updates connection/subscription state to match current auth + workspace.
  Future<void> synchronizeConnectionState() async {
    if (_disposed || _suspended) return;

    if (!authService.isAuthenticated ||
        authService.isMockSession ||
        !workspaceController.isReadyForCloudSync) {
      await close();
      return;
    }

    final targetWsId = workspaceController.activeWorkspaceId!;
    if (!WorkspaceIdValidator.isValidUuid(targetWsId)) {
      await close();
      return;
    }

    if (_state == RealtimeConnectionState.connected && _socket != null) {
      if (_subscribedWorkspaceId != targetWsId) {
        _switchSubscription(targetWsId);
      }
      return;
    }

    if (_state == RealtimeConnectionState.connecting ||
        _state == RealtimeConnectionState.authenticating) {
      return;
    }

    await _connect(targetWsId);
  }

  /// Suspends the socket when app moves to background (avoids wasted battery
  /// and keeps Render Free sleep-friendly).
  Future<void> handleAppPaused() async {
    _suspended = true;
    _cancelTimers();
    await _teardownSocket();
    if (_state != RealtimeConnectionState.disconnected) {
      _setState(RealtimeConnectionState.disconnected);
    }
  }

  /// Resumes the socket when app returns to foreground and triggers one
  /// incremental REST pull to catch up on missed updates.
  Future<void> handleAppResumed() async {
    if (_disposed) return;
    _suspended = false;
    _reconnectAttempts = 0;
    _authRefreshAttemptedForClose = false;
    if (authService.isAuthenticated &&
        !authService.isMockSession &&
        workspaceController.isReadyForCloudSync) {
      final wsId = workspaceController.activeWorkspaceId!;
      unawaited(
        syncEngine.synchronize(wsId).catchError((_) => SyncResult(success: false)),
      );
      await synchronizeConnectionState();
    }
  }

  Future<void> _connect(String targetWorkspaceId) async {
    if (_disposed || _suspended) return;
    final token = authService.accessToken;
    if (token == null || token.isEmpty) {
      await close();
      return;
    }

    _cancelReconnectTimer();
    final gen = ++_connectionGeneration;
    await _teardownSocket(bumpGeneration: false);
    _setState(
      _reconnectAttempts > 0
          ? RealtimeConnectionState.reconnecting
          : RealtimeConnectionState.connecting,
    );

    final WsSocket socket;
    try {
      socket = await _connector(endpointUri, timeout: connectTimeout);
    } catch (e) {
      if (_connectionGeneration != gen || _disposed || _suspended) return;
      developer.log(
        'WS connect failed: type=${e.runtimeType} attempt=$_reconnectAttempts',
        name: 'UdharBook.SyncWS',
      );
      _scheduleReconnect();
      return;
    }

    if (_connectionGeneration != gen || _disposed || _suspended) {
      unawaited(socket.close().catchError((_) {}));
      return;
    }

    _socket = socket;
    _setState(RealtimeConnectionState.authenticating);

    _subscription = socket.stream.listen(
      (dynamic raw) => _handleIncomingFrame(raw, gen),
      onError: (Object error) {
        if (_connectionGeneration != gen || _disposed || _suspended) return;
        developer.log(
          'WS stream error: type=${error.runtimeType}',
          name: 'UdharBook.SyncWS',
        );
        _handleDisconnect(closeCode: socket.closeCode, expectedGen: gen);
      },
      onDone: () {
        if (_connectionGeneration != gen || _disposed || _suspended) return;
        _handleDisconnect(closeCode: socket.closeCode, expectedGen: gen);
      },
      cancelOnError: false,
    );

    // Send JWT strictly inside encrypted WS frame (never URL query param).
    try {
      final latestToken = authService.accessToken;
      if (latestToken == null || latestToken.isEmpty) {
        await close();
        return;
      }
      socket.add(jsonEncode({'type': 'auth', 'token': latestToken}));
    } catch (_) {
      _handleDisconnect(closeCode: null, expectedGen: gen);
    }
  }

  void _handleIncomingFrame(dynamic raw, int expectedGen) {
    if (_connectionGeneration != expectedGen || _disposed) return;

    final Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(raw.toString());
      if (decoded is! Map) return;
      data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }

    final type = data['type']?.toString();
    if (type == 'auth_success') {
      _reconnectAttempts = 0;
      _authRefreshAttemptedForClose = false;
      _setState(RealtimeConnectionState.connected);
      final targetWsId = workspaceController.activeWorkspaceId;
      if (targetWsId != null && WorkspaceIdValidator.isValidUuid(targetWsId)) {
        _sendSubscribe(targetWsId);
      }
      return;
    }

    if (type == 'subscribed') {
      return;
    }

    if (type == 'error') {
      final code = data['code']?.toString().toUpperCase();
      final wsId = data['workspace_id']?.toString().trim();
      if (code == 'UNAUTHORIZED') {
        unawaited(_handleUnauthorizedClose(expectedGen));
        return;
      }
      if (code == 'FORBIDDEN') {
        if (wsId != null && wsId.isNotEmpty) {
          if (_subscribedWorkspaceId == wsId) {
            _subscribedWorkspaceId = null;
          }
          final cb = onWorkspaceRevoked;
          if (cb != null) {
            unawaited(cb(wsId));
          } else {
            unawaited(workspaceController.handleWorkspaceRevoked(wsId));
          }
        } else {
          _cancelTimers();
          unawaited(_teardownSocket());
          _setState(RealtimeConnectionState.accessRevoked);
        }
        return;
      }
      return;
    }

    // Real-time workspace change notification: trigger incremental REST pull.
    final eventWsId = data['workspace_id']?.toString().trim();
    if (eventWsId == null || eventWsId.isEmpty) return;
    if (eventWsId != workspaceController.activeWorkspaceId) return;

    final eventId = data['event_id']?.toString().trim();
    if (eventId != null && eventId.isNotEmpty) {
      if (_recentEventIdSet.contains(eventId)) {
        return;
      }
      _rememberEventId(eventId);
    }

    _scheduleIncrementalSync(eventWsId);
  }

  void _rememberEventId(String id) {
    _recentEventIds.add(id);
    _recentEventIdSet.add(id);
    if (_recentEventIds.length > maxSeenEventIds) {
      final oldest = _recentEventIds.removeAt(0);
      _recentEventIdSet.remove(oldest);
    }
  }

  void _scheduleIncrementalSync(String workspaceId) {
    _syncDebounceTimer?.cancel();
    _syncDebounceTimer = Timer(eventDebounce, () {
      if (_disposed ||
          !authService.isAuthenticated ||
          workspaceController.activeWorkspaceId != workspaceId) {
        return;
      }
      unawaited(
        syncEngine
            .synchronize(workspaceId)
            .catchError((_) => SyncResult(success: false)),
      );
    });
  }

  void _sendSubscribe(String workspaceId) {
    final socket = _socket;
    if (socket == null || !WorkspaceIdValidator.isValidUuid(workspaceId)) {
      return;
    }
    try {
      socket.add(
        jsonEncode({
          'type': 'subscribe',
          'workspace_ids': [workspaceId],
        }),
      );
      _subscribedWorkspaceId = workspaceId;
    } catch (_) {
      _handleDisconnect(closeCode: null, expectedGen: _connectionGeneration);
    }
  }

  void _switchSubscription(String newWorkspaceId) {
    final socket = _socket;
    if (socket == null) return;
    final previous = _subscribedWorkspaceId;
    try {
      if (previous != null && previous != newWorkspaceId) {
        socket.add(
          jsonEncode({
            'type': 'unsubscribe',
            'workspace_ids': [previous],
          }),
        );
      }
      _sendSubscribe(newWorkspaceId);
    } catch (_) {
      _handleDisconnect(closeCode: null, expectedGen: _connectionGeneration);
    }
  }

  void _handleDisconnect({required int? closeCode, required int expectedGen}) {
    if (_connectionGeneration != expectedGen || _disposed || _suspended) return;
    unawaited(_teardownSocket());

    if (closeCode == 4003) {
      _setState(RealtimeConnectionState.accessRevoked);
      return;
    }

    if (closeCode == 4001) {
      unawaited(_handleUnauthorizedClose(expectedGen));
      return;
    }

    if (!authService.isAuthenticated || !workspaceController.isReadyForCloudSync) {
      _setState(RealtimeConnectionState.disconnected);
      return;
    }

    _scheduleReconnect();
  }

  Future<void> _handleUnauthorizedClose(int expectedGen) async {
    _cancelReconnectTimer();
    await _teardownSocket();
    if (_disposed || _suspended || !authService.isAuthenticated) {
      _setState(RealtimeConnectionState.disconnected);
      return;
    }

    if (_authRefreshAttemptedForClose) {
      _setState(RealtimeConnectionState.sessionExpired);
      return;
    }
    _authRefreshAttemptedForClose = true;

    final refreshed = await (refreshAuth != null
        ? refreshAuth!()
        : authService.refreshSession());
    if (_disposed || _suspended) return;
    if (!refreshed || !authService.isAuthenticated) {
      _setState(RealtimeConnectionState.sessionExpired);
      return;
    }

    final wsId = workspaceController.activeWorkspaceId;
    if (wsId != null && WorkspaceIdValidator.isValidUuid(wsId)) {
      await _connect(wsId);
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _suspended) return;
    if (_reconnectAttempts >= maxReconnectAttempts) {
      _setState(RealtimeConnectionState.disconnected);
      return;
    }

    final exp = min(_reconnectAttempts, 5);
    final rawMs = baseBackoff.inMilliseconds * (1 << exp);
    final cappedMs = min(rawMs, maxBackoff.inMilliseconds);
    final jitterMs = _random.nextInt(max(1, cappedMs ~/ 3));
    final delay = Duration(milliseconds: cappedMs + jitterMs);
    _reconnectAttempts++;
    _setState(RealtimeConnectionState.reconnecting);

    _cancelReconnectTimer();
    _reconnectTimer = Timer(delay, () {
      if (_disposed || _suspended) return;
      unawaited(synchronizeConnectionState());
    });
  }

  Future<void> _teardownSocket({bool bumpGeneration = true}) async {
    if (bumpGeneration) {
      _connectionGeneration++;
    }
    _subscribedWorkspaceId = null;
    final sub = _subscription;
    _subscription = null;
    final sock = _socket;
    _socket = null;
    if (sub != null) {
      await sub.cancel().catchError((_) {});
    }
    if (sock != null) {
      await sock.close().catchError((_) {});
    }
  }

  void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  void _cancelTimers() {
    _cancelReconnectTimer();
    _syncDebounceTimer?.cancel();
    _syncDebounceTimer = null;
  }

  void _setState(RealtimeConnectionState next) {
    if (_state == next || _disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  Future<void> close() async {
    _cancelTimers();
    _reconnectAttempts = 0;
    _authRefreshAttemptedForClose = false;
    await _teardownSocket();
    _setState(RealtimeConnectionState.disconnected);
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    unawaited(_teardownSocket());
    super.dispose();
  }
}
