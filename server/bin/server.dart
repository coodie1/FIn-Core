import 'dart:async';
import 'dart:io';
import 'package:shelf/shelf_io.dart';
import 'package:server/config/env_config.dart';
import 'package:server/server_app.dart';

/// Orderly, idempotent server shutdown helper bounded by [closeTimeout] so open
/// WebSockets or keep-alive sockets cannot stall termination indefinitely.
Future<void> shutdownServerGracefully({
  required HttpServer server,
  required ServerApp app,
  Duration closeTimeout = const Duration(seconds: 5),
}) async {
  app.webSocketHandler.dispose();
  try {
    await server.close().timeout(closeTimeout);
  } catch (_) {
    await server.close(force: true);
  } finally {
    await app.dispose();
  }
}

void main(List<String> args) async {
  final config = EnvConfig.fromEnv();
  final app = ServerApp.create(config);

  print('========================================================');
  print('UdharBook Backend Server — Production');
  print('Environment: ${config.environment}');
  print('Host: ${config.host}');
  print('Port: ${config.port}');
  print('Database: ${config.dbHost}:${config.dbPort}/${config.dbName}');
  print('Mock Auth: ${config.enableMockAuth ? "ENABLED (dev mode)" : "DISABLED"}');
  print('========================================================');

  // Attempt database connection
  final dbConnected = await app.dbService.initialize();
  if (dbConnected) {
    print('Connected to PostgreSQL database.');
  } else if (config.isProduction) {
    stderr.writeln(
      'FATAL: PostgreSQL database is unreachable in production mode. '
      'Refusing to start in in-memory fallback mode.',
    );
    await app.dispose();
    exit(1);
  } else {
    print('PostgreSQL database not reachable; running in offline/in-memory fallback mode.');
  }

  // Bind configured host explicitly (no hardcoded InternetAddress.anyIPv4).
  final bindAddress = InternetAddress.tryParse(config.host) ?? config.host;
  final server = await serve(app.handler, bindAddress, config.port);
  print('Server listening on http://${server.address.host}:${server.port}');

  var isClosing = false;
  Future<void> handleSignal(ProcessSignal signal) async {
    if (isClosing) return;
    isClosing = true;
    print('Shutting down UdharBook server ($signal)...');
    await shutdownServerGracefully(server: server, app: app);
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(handleSignal);
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen(handleSignal);
  }
}
