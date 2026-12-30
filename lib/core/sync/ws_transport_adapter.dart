import 'ws_transport_stub.dart'
    if (dart.library.io) 'ws_transport_io.dart' as platform;

/// Minimal platform-independent WebSocket socket abstraction so the sync
/// client uses `dart:io` on Android/iOS/desktop without adding third-party
/// dependencies or mutating `pubspec.lock`.
abstract class WsSocket {
  Stream<dynamic> get stream;
  int? get closeCode;
  String? get closeReason;
  void add(String message);
  Future<void> close([int? code, String? reason]);
}

typedef WsConnector = Future<WsSocket> Function(
  Uri uri, {
  Duration timeout,
});

WsConnector get defaultWsConnector => platform.connectPlatformWebSocket;
