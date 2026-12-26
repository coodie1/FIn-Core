import 'package:shelf/shelf.dart';
import 'package:shelf_cors_headers/shelf_cors_headers.dart';
import 'package:shelf_router/shelf_router.dart';

import 'audit/audit_service.dart';
import 'auth/auth_middleware.dart';
import 'auth/firebase_verifier.dart';
import 'auth/google_key_store.dart';
import 'auth/jwt_service.dart';
import 'config/env_config.dart';
import 'db/db_service.dart';
import 'middleware/rate_limit_middleware.dart';
import 'models/api_error.dart';
import 'rbac/rbac_middleware.dart';
import 'routes/auth_routes.dart';
import 'routes/docs_routes.dart';
import 'routes/entity_routes.dart';
import 'routes/health_routes.dart';
import 'routes/sync_routes.dart';
import 'routes/workspace_routes.dart';
import 'sync/sync_service.dart';
import 'sync/sync_websocket_handler.dart';

class ServerApp {
  final EnvConfig config;
  final DbService dbService;
  final JwtService jwtService;
  final FirebaseVerifier firebaseVerifier;
  final RbacGuard rbacGuard;
  final SyncService syncService;
  final SyncWebSocketHandler webSocketHandler;
  final WorkspaceRoutes workspaceRoutes;
  final AuthRoutes authRoutes;
  final AuditService auditService;

  ServerApp({
    required this.config,
    required this.dbService,
    required this.jwtService,
    required this.firebaseVerifier,
    required this.rbacGuard,
    required this.syncService,
    required this.webSocketHandler,
    required this.workspaceRoutes,
    required this.authRoutes,
    AuditService? auditService,
  }) : auditService = auditService ??
            AuditService(dbService: dbService, syncService: syncService);

  factory ServerApp.create([
    EnvConfig? config,
    GoogleKeyStore? googleKeyStore,
  ]) {
    final cfg = config ?? EnvConfig.fromEnv();
    final db = DbService(cfg);
    final jwt = JwtService(cfg);
    final firebase = FirebaseVerifier(cfg, googleKeyStore);
    final rbac = RbacGuard(dbService: db);
    final sync = SyncService(
      db,
      isProduction: cfg.environment.toLowerCase() == 'production',
    );
    final audit = AuditService(
      dbService: db,
      syncService: sync,
      trustedProxies: cfg.trustedProxies,
    );
    final wsHandler = SyncWebSocketHandler(
      sync,
      jwtService: jwt,
      rbacGuard: rbac,
      config: cfg,
    );
    final wsRoutes = WorkspaceRoutes(
      dbService: db,
      rbacGuard: rbac,
      syncService: sync,
      auditService: audit,
    );
    final aRoutes = AuthRoutes(
      firebaseVerifier: firebase,
      jwtService: jwt,
      dbService: db,
      auditService: audit,
    );

    return ServerApp(
      config: cfg,
      dbService: db,
      jwtService: jwt,
      firebaseVerifier: firebase,
      rbacGuard: rbac,
      syncService: sync,
      webSocketHandler: wsHandler,
      workspaceRoutes: wsRoutes,
      authRoutes: aRoutes,
      auditService: audit,
    );
  }

  Handler get handler {
    final appRouter = Router();

    final healthRoutes = HealthRoutes(dbService);
    final entityRoutes = EntityRoutes(
      dbService: dbService,
      rbacGuard: rbacGuard,
      syncService: syncService,
      auditService: auditService,
    );
    final syncRoutes = SyncRoutes(
      syncService: syncService,
      rbacGuard: rbacGuard,
      webSocketHandler: webSocketHandler,
    );
    final docsRoutes = DocsRoutes();

    // Mount sub-routers
    appRouter.mount('/', healthRoutes.router.call);
    appRouter.mount('/', authRoutes.router.call);
    appRouter.mount('/', workspaceRoutes.router.call);
    appRouter.mount('/', entityRoutes.router.call);
    appRouter.mount('/', syncRoutes.router.call);
    appRouter.mount('/', docsRoutes.router.call);

    // Build pipeline with secure CORS middleware, JSON error boundary,
    // pre-auth IP rate limiting on public/auth paths, JWT auth verification,
    // and post-auth per-user rate limiting on authenticated routes.
    final publicRateLimiter = RateLimiter();
    final userRateLimiter = RateLimiter();
    final pipeline = Pipeline()
        .addMiddleware(secureCorsMiddleware(config))
        .addMiddleware(jsonErrorMiddleware(isProduction: config.isProduction))
        .addMiddleware(logRequests())
        .addMiddleware(
          publicIpRateLimitMiddleware(
            publicRateLimiter,
            config.trustedProxies,
          ),
        )
        .addMiddleware(
          authMiddleware(
            jwtService,
            userActiveChecker: dbService.checkUserActive,
            publicPaths: {
              '/health',
              '/api/v1/auth/login',
              '/api/v1/auth/refresh',
              '/api/v1/auth/logout',
              '/api/v1/version',
              '/api/v1/sync/ws',
              '/docs',
              '/docs/',
              '/docs/openapi.yaml',
            },
          ),
        )
        .addMiddleware(
          rateLimitMiddleware(
            userRateLimiter,
            config.trustedProxies,
            true,
          ),
        )
        .addHandler(appRouter.call);

    return pipeline;
  }

  bool _shuttingDown = false;

  /// Releases WebSocket, sync stream, and database resources idempotently.
  Future<void> dispose() async {
    if (_shuttingDown) return;
    _shuttingDown = true;
    webSocketHandler.dispose();
    syncService.dispose();
    await dbService.close();
  }

  /// Catches unhandled route/middleware exceptions and returns a structured JSON
  /// 500 error envelope without leaking stack traces in production.
  ///
  /// Rethrows [HijackException] so WebSocket upgrade handshakes succeed.
  static Middleware jsonErrorMiddleware({bool isProduction = false}) {
    return (Handler innerHandler) {
      return (Request request) async {
        try {
          return await innerHandler(request);
        } on HijackException {
          rethrow;
        } catch (e, st) {
          if (!isProduction) {
            // Avoid leaking internals in production responses
            // ignore: avoid_print
            print('[ERROR] Unhandled exception on ${request.method} ${request.requestedUri.path}: $e\n$st');
          } else {
            // ignore: avoid_print
            print('[ERROR] Unhandled exception on ${request.method} ${request.requestedUri.path}: ${e.runtimeType}');
          }
          return ApiError.internal(
            isProduction
                ? 'An unexpected internal error occurred.'
                : 'Internal server error: $e',
          );
        }
      };
    };
  }

  /// Configures strict, non-wildcard CORS middleware backed by [EnvConfig].
  ///
  /// Invariants:
  /// - Reflects the exact requesting origin only when allowlisted.
  /// - Attaches `Vary: Origin` to ensure cache safety.
  /// - Strictly omits `Access-Control-Allow-Credentials` so credentialed CORS is never enabled.
  /// - Restricts allowed methods and headers to only those required by UdharBook.
  /// - Explicitly returns 403 Forbidden for disallowed OPTIONS preflight requests.
  /// - Normal requests without an Origin header (mobile apps, server-to-server) pass through untouched.
  /// - Error responses (401, 403, 500) for allowed origins receive appropriate CORS headers.
  static Middleware secureCorsMiddleware(EnvConfig config) {
    final baseCors = corsHeaders(
      headers: {
        ACCESS_CONTROL_ALLOW_METHODS: 'GET, POST, PUT, DELETE, OPTIONS',
        ACCESS_CONTROL_ALLOW_HEADERS:
            'Origin, Content-Type, Authorization, Accept',
        ACCESS_CONTROL_MAX_AGE: '86400',
        VARY: 'Origin',
      },
      originChecker: config.isOriginAllowed,
    );

    return (Handler innerHandler) {
      final corsHandler = baseCors(innerHandler);
      return (Request request) async {
        final origin = request.headers['origin'] ?? request.headers['Origin'];

        // Disallowed preflight handling: explicitly reject unallowed browser preflights with 403 Forbidden
        if (request.method == 'OPTIONS' &&
            origin != null &&
            !config.isOriginAllowed(origin)) {
          return Response.forbidden('Origin not allowed by CORS policy.');
        }

        final response = await corsHandler(request);

        // Explicitly omit Access-Control-Allow-Credentials so credentialed CORS is never enabled
        final credKey = response.headers.keys.firstWhere(
          (k) => k.toLowerCase() == 'access-control-allow-credentials',
          orElse: () => '',
        );
        if (credKey.isNotEmpty) {
          return response.change(
            headers: {credKey: null, ACCESS_CONTROL_ALLOW_CREDENTIALS: null},
          );
        }

        return response;
      };
    };
  }
}
