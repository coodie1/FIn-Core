import 'package:http/http.dart' as http;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:server/config/env_config.dart';
import 'package:server/server_app.dart';

void main() {
  group('OpenAPI 3.1 & Interactive Swagger UI Endpoints (/docs)', () {
    late ServerApp app;
    late http.Client client;
    late String serverUrl;
    dynamic serverInstance;

    setUpAll(() async {
      final config = EnvConfig(
        host: 'localhost',
        port: 0,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_test',
        dbUser: 'postgres',
        dbPassword: '',
        dbSsl: false,
        jwtSecret: 'test-secret-key-32-chars-long-docs-test',
        refreshSecret: 'test-refresh-secret-32-chars-long-docs',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
        trustedProxies: ['127.0.0.1', '::1'],
      );

      app = ServerApp.create(config);
      serverInstance = await shelf_io.serve(app.handler, 'localhost', 0);
      serverUrl = 'http://localhost:${serverInstance.port}';
      client = http.Client();
    });

    tearDownAll(() async {
      client.close();
      await serverInstance.close(force: true);
    });

    test('GET /docs returns 200 with Swagger UI HTML without authentication', () async {
      final res = await client.get(Uri.parse('$serverUrl/docs'));
      expect(res.statusCode, equals(200));
      expect(res.headers['content-type'], contains('text/html'));
      expect(res.body, contains('SwaggerUIBundle'));
      expect(res.body, contains('/docs/openapi.yaml'));
      expect(res.body, contains('UdharBook Cloud API'));
    });

    test('GET /docs/ returns 200 with trailing slash support', () async {
      final res = await client.get(Uri.parse('$serverUrl/docs/'));
      expect(res.statusCode, equals(200));
      expect(res.headers['content-type'], contains('text/html'));
    });

    test('GET /docs/openapi.yaml returns valid OpenAPI 3.1 YAML document', () async {
      final res = await client.get(Uri.parse('$serverUrl/docs/openapi.yaml'));
      expect(res.statusCode, equals(200));
      expect(res.headers['content-type'], contains('yaml'));
      expect(res.body, startsWith('openapi: 3.1.0'));
      expect(res.body, contains('UdharBook Cloud API'));
      expect(res.body, contains('/api/v1/workspaces'));
      expect(res.body, contains('/api/v1/workspaces/{workspace_id}/sync/push'));
      expect(res.body, contains('/api/v1/workspaces/{workspace_id}/sync/pull'));
    });

    test('Documentation does not expose secrets, credentials, or internal connection strings', () async {
      final res = await client.get(Uri.parse('$serverUrl/docs/openapi.yaml'));
      final body = res.body;

      // Ensure no environment secrets are leaked
      expect(body, isNot(contains('test-secret-key')));
      expect(body, isNot(contains('test-refresh-secret')));
      expect(body, isNot(contains('udharbook_super_secret')));
      expect(body, isNot(contains('postgres:postgres')));
    });
  });
}
