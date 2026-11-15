import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../auth/jwt_service.dart';
import '../config/env_config.dart';
import '../rbac/rbac_middleware.dart';
import 'sync_service.dart';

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
    _changeSubscription = syncService.changeStream.listen((event) {
      final targetWorkspaceId = event['workspace_id'] as String?;
      if (targetWorkspaceId == null) return;

      final eventWithId = Map<String, dynamic>.from(event);
      eventWithId['event_id'] =
          '${event['entity_id']}_${event['server_version']}';
      final message = jsonEncode(eventWithId);

      for (final client in List<_ClientConnection>.from(_clients)) {
        if (client.subscribedWorkspaces.contains(targetWorkspaceId)) {
          try {
            client.channel.sink.add(message);
          } catch (_) {
            _clients.remove(client);
          }
        }
      }
    });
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
            connection.isAuthenticated = true;
            connection.claims = claims;
            channel.sink.add(
              jsonEncode({'type': 'auth_success', 'user_id': claims.userId}),
            );
          } catch (_) {
            channel.sink.add(
              jsonEncode({
                'type': 'error',
                'code': 'UNAUTHORIZED',
                'message': 'Invalid query token',
              }),
            );
            channel.sink.close(4001, 'Unauthorized');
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
                final token = data['token'] as String?;
                if (jwtService != null) {
                  if (token == null) {
                    channel.sink.add(
                      jsonEncode({
                        'type': 'error',
                        'code': 'UNAUTHORIZED',
                        'message': 'Token missing',
                      }),
                    );
                    return;
                  }
                  try {
                    final claims = jwtService!.verifyAccessToken(token);
                    connection.isAuthenticated = true;
                    connection.claims = claims;
                    channel.sink.add(
                      jsonEncode({
                        'type': 'auth_success',
                        'user_id': claims.userId,
                      }),
                    );
                  } catch (_) {
                    channel.sink.add(
                      jsonEncode({
                        'type': 'error',
                        'code': 'UNAUTHORIZED',
                        'message': 'Invalid or expired token',
                      }),
                    );
                    channel.sink.close(4001, 'Unauthorized');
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
              }
            } catch (_) {
              // Ignore malformed client frames
            }
          },
          onDone: () => _clients.remove(connection),
          onError: (_) => _clients.remove(connection),
        );
      })(request);
    };
  }

  void dispose() {
    _changeSubscription?.cancel();
    for (final c in _clients) {
      c.channel.sink.close();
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
