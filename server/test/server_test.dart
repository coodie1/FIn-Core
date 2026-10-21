import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:server/server_app.dart';
import 'package:test/test.dart';

void main() {
  group('Server App Endpoints', () {
    late Handler handler;

    setUp(() {
      final app = ServerApp.create();
      handler = app.handler;
    });

    test('GET /health returns healthy status', () async {
      final req = Request('GET', Uri.parse('http://localhost/health'));
      final res = await handler(req);
      expect(res.statusCode, equals(200));

      final data = jsonDecode(await res.readAsString());
      expect(data['status'], equals('healthy'));
    });

    test('GET /api/v1/version returns Phase 7A version info', () async {
      final req = Request('GET', Uri.parse('http://localhost/api/v1/version'));
      final res = await handler(req);
      expect(res.statusCode, equals(200));

      final data = jsonDecode(await res.readAsString());
      expect(data['api_version'], equals('1.0.0'));
      expect(data['phase'], contains('Phase 7A'));
    });
  });
}
