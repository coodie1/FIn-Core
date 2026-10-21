import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

class DocsRoutes {
  final String? customSpecPath;

  DocsRoutes({this.customSpecPath});

  String _loadOpenApiSpec() {
    final candidatePaths = [
      ?customSpecPath,
      '../docs/openapi.yaml',
      'docs/openapi.yaml',
      '../../docs/openapi.yaml',
    ];

    for (final path in candidatePaths) {
      final file = File(path);
      if (file.existsSync()) {
        return file.readAsStringSync();
      }
    }

    return _fallbackOpenApiSpec;
  }

  Router get router {
    final router = Router();

    // Serve interactive Swagger UI HTML
    router.get('/docs', (Request request) {
      return Response.ok(
        _swaggerHtml,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    });

    router.get('/docs/', (Request request) {
      return Response.ok(
        _swaggerHtml,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    });

    // Serve raw OpenAPI 3.1 YAML document
    router.get('/docs/openapi.yaml', (Request request) {
      final spec = _loadOpenApiSpec();
      return Response.ok(
        spec,
        headers: {
          'content-type': 'text/yaml; charset=utf-8',
          'access-control-allow-origin': '*',
        },
      );
    });

    return router;
  }

  static const String _swaggerHtml = '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>UdharBook Cloud API — Interactive Documentation</title>
  <link rel="stylesheet" href="https://unpkg.com/swagger-ui-dist@5/swagger-ui.css" />
  <style>
    body {
      margin: 0;
      padding: 0;
      background: #0f172a;
      color: #f8fafc;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    }
    .topbar { display: none !important; }
    .swagger-ui .info .title { color: #0284c7 !important; }
  </style>
</head>
<body>
  <div id="swagger-ui"></div>
  <script src="https://unpkg.com/swagger-ui-dist@5/swagger-ui-bundle.js" crossorigin></script>
  <script src="https://unpkg.com/swagger-ui-dist@5/swagger-ui-standalone-preset.js" crossorigin></script>
  <script>
    window.onload = () => {
      window.ui = SwaggerUIBundle({
        url: '/docs/openapi.yaml',
        dom_id: '#swagger-ui',
        deepLinking: true,
        presets: [
          SwaggerUIBundle.presets.apis,
          SwaggerUIStandalonePreset
        ],
        layout: "StandaloneLayout"
      });
    };
  </script>
</body>
</html>''';

  static const String _fallbackOpenApiSpec = '''openapi: 3.1.0
info:
  title: UdharBook Cloud API
  version: 1.0.0
  description: High-performance, multi-user local-first ledger and synchronization backend
paths:
  /health:
    get:
      summary: Health check endpoint
      responses:
        '200':
          description: Service is healthy
''';
}
