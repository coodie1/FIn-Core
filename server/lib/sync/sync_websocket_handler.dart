import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../auth/auth_middleware.dart';
import '../auth/jwt_service.dart';
import '../config/env_config.dart';
import '../rbac/rbac_middleware.dart';
import 'sync_service.dart';

/// Handles WebSocket connections for real-time synchronization events.
///
/// Implements continuous authorization enforcement (SEC-VULN-05):
/// - Re-validates workspace membership before delivering every change event.
/// - Immediately drops subscriptions and sends a FORBIDDEN error if access has
///   been revoked, preventing data leakage to former workspace members.
/// - Enforces workspace authorization on subscription and re-authentication.
class SyncWebSocketHandler {
  final SyncService syncService;
  final JwtService? jwtService;
  final RbacGuard? rbacGuard;
  final EnvConfig? config;
  final bool Function(String origin)? originChecker;
  final List<_ClientConnection> _clients = [];
  StreamSubscription? _changeSubscription;

  SyncWebSocketHandler(
    this.syncService, {
    this.jwtService,
    this.rbacGuard,
    this.config,
    this.originChecker,
  }) {
    _listenToSyncChanges();
  }

  void _listenToSyncChanges() {
    _changeSubscription = syncService.changeStream.listen(
      (event) async {
        try {
          final targetWorkspaceId = event['workspace_id'] as String?;
          if (targetWorkspaceId == null) return;

          final eventWithId = Map<String, dynamic>.from(event);
          eventWithId['event_id'] =
              '${event['entity_id']}_${event['server_version']}';
          final message = jsonEncode(eventWithId);

          // Snapshot candidate clients currently subscribed to targetWorkspaceId
          final candidateClients = List<_ClientConnection>.from(_clients)
              .where((c) => c.subscribedWorkspaces.contains(targetWorkspaceId))
              .toList();

          await Future.wait(
            candidateClients.map((client) async {
              try {
                // Re-verify client is still connected and subscribed
                if (!client.subscribedWorkspaces.contains(targetWorkspaceId)) {
                  return;
                }

                // Continuous authorization verification: verify that the subscriber is
                // still an active, authorized member of targetWorkspaceId
                if (jwtService != null) {
                  if (!client.isAuthenticated || client.claims == null) {
                    client.subscribedWorkspaces.remove(targetWorkspaceId);
                    _sendError(
                      client,
                      code: 'UNAUTHORIZED',
                      message:
                          'Authentication required for workspace $targetWorkspaceId',
                      workspaceId: targetWorkspaceId,
                    );
                    return;
                  }

                  if (rbacGuard != null) {
                    final role = await rbacGuard!.resolveRole(
                      client.claims!,
                      targetWorkspaceId,
                    );
                    if (role == null) {
                      // Membership was revoked: drop subscription and notify client
                      client.subscribedWorkspaces.remove(targetWorkspaceId);
                      _sendError(
                        client,
                        code: 'FORBIDDEN',
                        message:
                            'Subscription revoked: access denied to workspace $targetWorkspaceId',
                        workspaceId: targetWorkspaceId,
                      );
                      return;
                    }
                  }
                }

                client.channel.sink.add(message);
              } catch (_) {
                _cleanupAndCloseConnection(
                  client,
                  closeCode: 4011,
                  closeReason: 'Delivery failed',
                );
              }
            }),
          );
        } catch (_) {
          // Guard against broadcast/serialization errors crashing the server
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        // Absorb change-stream errors so they do not crash the process
      },
    );
  }

  void _cleanupAndCloseConnection(
    _ClientConnection client, {
    String? errorCode,
    String? errorMessage,
    int closeCode = 4001,
    String closeReason = 'Unauthorized',
  }) {
    client.subscribedWorkspaces.clear();
    _clients.remove(client);
    if (errorCode != null && errorMessage != null) {
      try {
        client.channel.sink.add(
          jsonEncode({
            'type': 'error',
            'code': errorCode,
            'message': errorMessage,
          }),
        );
      } catch (_) {}
    }
    try {
      final closeFuture = client.channel.sink.close(closeCode, closeReason);
      unawaited(closeFuture.catchError((_) {}));
    } catch (_) {}
  }

  void _sendError(
    _ClientConnection client, {
    required String code,
    required String message,
    String? workspaceId,
  }) {
    try {
      final payload = <String, dynamic>{
        'type': 'error',
        'code': code,
        'message': message,
      };
      if (workspaceId != null) {
        payload['workspace_id'] = workspaceId;
      }
      client.channel.sink.add(jsonEncode(payload));
    } catch (_) {
      _cleanupAndCloseConnection(
        client,
        closeCode: 4011,
        closeReason: 'Send failed',
      );
    }
  }

  /// Proactively evicts established subscriptions for a deactivated user.
  void revokeUserSubscriptions(String userId) {
    for (final client in List<_ClientConnection>.from(_clients)) {
      if (client.claims?.userId == userId) {
        _cleanupAndCloseConnection(
          client,
          errorCode: 'FORBIDDEN',
          errorMessage: 'Account has been deactivated.',
          closeCode: 4003,
          closeReason: 'Account deactivated',
        );
      }
    }
  }

  /// Proactively evicts established subscriptions for a revoked workspace and/or user.
  void revokeWorkspaceSubscriptions(String workspaceId, {String? userId}) {
    for (final client in List<_ClientConnection>.from(_clients)) {
      if (userId != null && client.claims?.userId != userId) {
        continue;
      }
      if (client.subscribedWorkspaces.remove(workspaceId)) {
        _sendError(
          client,
          code: 'FORBIDDEN',
          message:
              'Subscription revoked: access denied to workspace $workspaceId',
          workspaceId: workspaceId,
        );
      }
    }
  }

  /// Returns the number of active WebSocket client connections.
  int get activeClientsCount => _clients.length;

  /// Returns the number of clients currently subscribed to [workspaceId].
  int activeSubscribersFor(String workspaceId) {
    return _clients
        .where((c) => c.subscribedWorkspaces.contains(workspaceId))
        .length;
  }

  Handler get handler {
    return (Request request) {
      // 1. Enforce browser origin allowlist during WebSocket upgrade handshake
      final origin = request.headers['origin'] ?? request.headers['Origin'];
      if (origin != null) {
        final checker = originChecker ?? config?.isOriginAllowed;
        if (checker != null && !checker(origin)) {
          return Response.forbidden(
            'Origin "$origin" not allowed for WebSocket upgrade.',
          );
        }
      }

      final tokenQuery = request.url.queryParameters['token'];

      return webSocketHandler((WebSocketChannel channel, String? protocol) {
        final connection = _ClientConnection(channel);
        _clients.add(connection);

        // Pre-authenticate if token was provided in query string
        if (tokenQuery != null && jwtService != null) {
          try {
            final claims = jwtService!.verifyAccessToken(tokenQuery);
            if (rbacGuard?.isUserDeactivated(claims.userId) == true) {
              _cleanupAndCloseConnection(
                connection,
                errorCode: 'FORBIDDEN',
                errorMessage: 'Account has been deactivated.',
                closeCode: 4003,
                closeReason: 'Account deactivated',
              );
              return;
            }
            connection.isAuthenticated = true;
            connection.claims = claims;
            channel.sink.add(
              jsonEncode({'type': 'auth_success', 'user_id': claims.userId}),
            );
          } catch (_) {
            _cleanupAndCloseConnection(
              connection,
              errorCode: 'UNAUTHORIZED',
              errorMessage: 'Invalid query token',
            );
            return;
          }
        }

        channel.stream.listen(
          (dynamic message) async {
            try {
              final data = jsonDecode(message.toString());
              if (data is! Map<String, dynamic>) return;

              final type = data['type'] as String?;

              if (type == 'ping') {
                channel.sink.add(jsonEncode({'type': 'pong'}));
              } else if (type == 'auth') {
                final rawToken = data['token'];
                if (jwtService != null) {
                  if (rawToken is! String || rawToken.trim().isEmpty) {
                    _cleanupAndCloseConnection(
                      connection,
                      errorCode: 'UNAUTHORIZED',
                      errorMessage: rawToken == null ||
                              (rawToken is String && rawToken.trim().isEmpty)
                          ? 'Token missing'
                          : 'Token must be a non-empty string',
                    );
                    return;
                  }
                  final token = rawToken;
                  try {
                    final claims = jwtService!.verifyAccessToken(token);
                    if (rbacGuard?.isUserDeactivated(claims.userId) == true) {
                      _cleanupAndCloseConnection(
                        connection,
                        errorCode: 'FORBIDDEN',
                        errorMessage: 'Account has been deactivated.',
                        closeCode: 4003,
                        closeReason: 'Account deactivated',
                      );
                      return;
                    }
                    final db = rbacGuard?.dbService;
                    if (db != null && db.isAvailable && db.pool != null) {
                      final status = await db.checkUserActive(claims.userId);
                      if (status != UserActiveStatus.active) {
                        _cleanupAndCloseConnection(
                          connection,
                          errorCode: status == UserActiveStatus.inactive
                              ? 'FORBIDDEN'
                              : 'UNAVAILABLE',
                          errorMessage: status == UserActiveStatus.inactive
                              ? 'Account has been deactivated.'
                              : 'Authorization service is temporarily unavailable.',
                          closeCode: status == UserActiveStatus.inactive ? 4003 : 4013,
                          closeReason: status == UserActiveStatus.inactive
                              ? 'Account deactivated'
                              : 'Authorization unavailable',
                        );
                        return;
                      }
                    }
                    final oldUserId = connection.claims?.userId;
                    connection.isAuthenticated = true;
                    connection.claims = claims;

                    // Prevent cross-user subscription leakage if a connection re-authenticates
                    if (oldUserId != null && oldUserId != claims.userId) {
                      connection.subscribedWorkspaces.clear();
                    }

                    channel.sink.add(
                      jsonEncode({
                        'type': 'auth_success',
                        'user_id': claims.userId,
                      }),
                    );
                  } catch (_) {
                    _cleanupAndCloseConnection(
                      connection,
                      errorCode: 'UNAUTHORIZED',
                      errorMessage: 'Invalid or expired token',
                    );
                  }
                } else {
                  connection.isAuthenticated = true;
                  channel.sink.add(jsonEncode({'type': 'auth_success'}));
                }
              } else if (type == 'subscribe') {
                // If jwtService is configured, enforce authentication before subscription
                if (jwtService != null && !connection.isAuthenticated) {
                  channel.sink.add(
                    jsonEncode({
                      'type': 'error',
                      'code': 'UNAUTHORIZED',
                      'message': 'Authentication required before subscribing',
                    }),
                  );
                  return;
                }

                final wsIds =
                    (data['workspace_ids'] as List<dynamic>?)
                        ?.map((e) => e.toString())
                        .toSet() ??
                    {};

                final allowed = <String>[];
                final denied = <String>[];

                for (final wsId in wsIds) {
                  if (rbacGuard != null && connection.claims != null) {
                    final role = await rbacGuard!.resolveRole(
                      connection.claims!,
                      wsId,
                    );
                    if (role == null) {
                      denied.add(wsId);
                      continue;
                    }
                  }
                  allowed.add(wsId);
                }

                if (denied.isNotEmpty) {
                  channel.sink.add(
                    jsonEncode({
                      'type': 'error',
                      'code': 'FORBIDDEN',
                      'message':
                          'Access denied to workspace(s): ${denied.join(", ")}',
                      'denied_workspaces': denied,
                    }),
                  );
                }

                if (allowed.isNotEmpty) {
                  connection.subscribedWorkspaces.addAll(allowed);
                  channel.sink.add(
                    jsonEncode({
                      'type': 'subscribed',
                      'workspace_ids': connection.subscribedWorkspaces.toList(),
                    }),
                  );
                }
              } else if (type == 'unsubscribe') {
                final wsIds = (data['workspace_ids'] as List<dynamic>?)
                    ?.map((e) => e.toString())
                    .toSet();

                if (wsIds != null && wsIds.isNotEmpty) {
                  connection.subscribedWorkspaces.removeAll(wsIds);
                } else {
                  connection.subscribedWorkspaces.clear();
                }

                channel.sink.add(
                  jsonEncode({
                    'type': 'unsubscribed',
                    'workspace_ids': connection.subscribedWorkspaces.toList(),
                  }),
                );
              } else if (type == 'subscriptions') {
                channel.sink.add(
                  jsonEncode({
                    'type': 'subscriptions',
                    'workspace_ids': connection.subscribedWorkspaces.toList(),
                  }),
                );
              }
            } catch (_) {
              // Ignore malformed client frames
            }
          },
          onDone: () {
            connection.subscribedWorkspaces.clear();
            _clients.remove(connection);
          },
          onError: (_) {
            connection.subscribedWorkspaces.clear();
            _clients.remove(connection);
          },
        );
      })(request);
    };
  }

  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _changeSubscription?.cancel();
    _changeSubscription = null;
    for (final c in List<_ClientConnection>.from(_clients)) {
      c.subscribedWorkspaces.clear();
      try {
        c.channel.sink.close();
      } catch (_) {}
    }
    _clients.clear();
  }
}

class _ClientConnection {
  final WebSocketChannel channel;
  final Set<String> subscribedWorkspaces = {};
  bool isAuthenticated = false;
  JwtUserClaims? claims;

  _ClientConnection(this.channel);
}
