import 'package:shelf/shelf.dart';
import 'package:shelf_cors_headers/shelf_cors_headers.dart';
import 'package:shelf_router/shelf_router.dart';

import 'auth/auth_middleware.dart';
import 'auth/firebase_verifier.dart';
import 'auth/google_key_store.dart';
import 'auth/jwt_service.dart';
import 'config/env_config.dart';
import 'db/db_service.dart';
import 'middleware/rate_limit_middleware.dart';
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

  ServerApp({
    required this.config,
    required this.dbService,
    required this.jwtService,
    required this.firebaseVerifier,
    required this.rbacGuard,
    required this.syncService,
    required this.webSocketHandler,
  });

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
    final wsHandler = SyncWebSocketHandler(
      sync,
      jwtService: jwt,
      rbacGuard: rbac,
    );

    return ServerApp(
      config: cfg,
      dbService: db,
      jwtService: jwt,
      firebaseVerifier: firebase,
      rbacGuard: rbac,
      syncService: sync,
      webSocketHandler: wsHandler,
    );
  }

  Handler get handler {
    final appRouter = Router();

    final healthRoutes = HealthRoutes(dbService);
    final authRoutes = AuthRoutes(
      firebaseVerifier: firebaseVerifier,
      jwtService: jwtService,
      dbService: dbService,
    );
    final workspaceRoutes = WorkspaceRoutes(
      dbService: dbService,
      rbacGuard: rbacGuard,
      syncService: syncService,
    );
    final entityRoutes = EntityRoutes(
      dbService: dbService,
      rbacGuard: rbacGuard,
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

    // Build pipeline
    final pipeline = Pipeline()
        .addMiddleware(
          corsHeaders(
            headers: {
              ACCESS_CONTROL_ALLOW_ORIGIN: '*',
              ACCESS_CONTROL_ALLOW_METHODS: 'GET, POST, PUT, DELETE, OPTIONS',
              ACCESS_CONTROL_ALLOW_HEADERS:
                  'Origin, Content-Type, Authorization, Accept',
            },
          ),
        )
        .addMiddleware(logRequests())
        .addMiddleware(rateLimitMiddleware(null, config.trustedProxies))
        .addMiddleware(
          authMiddleware(
            jwtService,
            publicPaths: {
              '/health',
              '/api/v1/auth/login',
              '/api/v1/auth/refresh',
              '/api/v1/version',
              '/api/v1/sync/ws',
              '/docs',
              '/docs/',
              '/docs/openapi.yaml',
            },
          ),
        )
        .addHandler(appRouter.call);

    return pipeline;
  }
}
