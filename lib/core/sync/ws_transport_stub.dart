import 'ws_transport_adapter.dart';

Future<WsSocket> connectPlatformWebSocket(
  Uri uri, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  throw UnsupportedError(
    'Native dart:io WebSocket is unavailable on this platform; REST sync fallback remains active.',
  );
}
