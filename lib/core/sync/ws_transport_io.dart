import 'dart:async';
import 'dart:io';
import 'ws_transport_adapter.dart';

class _IoWsSocket implements WsSocket {
  final WebSocket _socket;

  _IoWsSocket(this._socket);

  @override
  Stream<dynamic> get stream => _socket;

  @override
  int? get closeCode => _socket.closeCode;

  @override
  String? get closeReason => _socket.closeReason;

  @override
  void add(String message) {
    _socket.add(message);
  }

  @override
  Future<void> close([int? code, String? reason]) {
    return _socket.close(code, reason);
  }
}

/// Connects using `dart:io` [WebSocket.connect] with full platform TLS
/// verification (never disables or overrides certificate validation).
Future<WsSocket> connectPlatformWebSocket(
  Uri uri, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final socket = await WebSocket.connect(uri.toString()).timeout(timeout);
  return _IoWsSocket(socket);
}
