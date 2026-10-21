import 'dart:io';
import 'package:shelf/shelf_io.dart';
import 'package:server/config/env_config.dart';
import 'package:server/server_app.dart';

void main(List<String> args) async {
  final config = EnvConfig.fromEnv();
  final app = ServerApp.create(config);

  print('========================================================');
  print('UdharBook Backend Server — Phase 7A');
  print('Environment: ${config.environment}');
  print('Port: ${config.port}');
  print('Database: ${config.dbHost}:${config.dbPort}/${config.dbName}');
  print('Mock Auth: ${config.enableMockAuth ? "ENABLED (dev mode)" : "DISABLED"}');
  print('========================================================');

  // Attempt database connection
  final dbConnected = await app.dbService.initialize();
  if (dbConnected) {
    print('✓ Connected to PostgreSQL database.');
  } else {
    print('! PostgreSQL database not reachable; running in offline/in-memory fallback mode.');
  }

  // Start HTTP server
  final ip = InternetAddress.anyIPv4;
  final server = await serve(app.handler, ip, config.port);
  print('✓ Server listening on http://${server.address.host}:${server.port}');

  // Process termination signals
  ProcessSignal.sigint.watch().listen((signal) async {
    print('Shutting down UdharBook server...');
    await server.close();
    await app.dbService.close();
    exit(0);
  });
}
