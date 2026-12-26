import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:server/audit/audit_service.dart';
import 'package:server/auth/auth_middleware.dart';
import 'package:server/auth/firebase_verifier.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/rbac/rbac_middleware.dart';
import 'package:server/routes/auth_routes.dart';
import 'package:server/routes/workspace_routes.dart';

class _RecordingSession implements TxSession {
  final Future<Result> Function(Object query, List<Object?>? parameters)
      onExecute;

  _RecordingSession(this.onExecute);

  @override
  Future<Result> execute(
    Object query, {
    Object? parameters,
    bool ignoreRows = false,
    QueryMode? queryMode,
    Duration? timeout,
  }) {
    final params = parameters is List ? List<Object?>.from(parameters) : null;
    return onExecute(query, params);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubPool implements Pool<void> {
  final Future<Result> Function(Object query, List<Object?>? parameters)
      onExecute;

  _StubPool(this.onExecute);

  @override
  Future<Result> execute(
    Object query, {
    Object? parameters,
    bool ignoreRows = false,
    QueryMode? queryMode,
    Duration? timeout,
  }) {
    final params = parameters is List ? List<Object?>.from(parameters) : null;
    return onExecute(query, params);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpyDbService extends DbService {
  final List<String> withUserContextUserIds = [];
  final List<String> directPoolQueries = [];
  final List<String> userContextQueries = [];
  late final Pool<void> _stubPool;
  final Future<Result> Function(
    String userId,
    Object query,
    List<Object?>? parameters,
  ) onUserContextExecute;
  final Future<Result> Function(Object query, List<Object?>? parameters)?
      onPoolExecute;

  _SpyDbService(
    super.config, {
    required this.onUserContextExecute,
    this.onPoolExecute,
  }) {
    _stubPool = _StubPool((query, params) {
      directPoolQueries.add(query.toString());
      if (onPoolExecute != null) {
        return onPoolExecute!(query, params);
      }
      return Future.value(_fakeResult(const []));
    });
  }

  @override
  bool get isAvailable => true;

  @override
  Pool? get pool => _stubPool;

  @override
  Future<R> withUserContext<R>(
    String userId,
    Future<R> Function(Session session) operation, {
    bool enforceAppRole = true,
  }) async {
    withUserContextUserIds.add(userId);
    final session = _RecordingSession((query, params) {
      userContextQueries.add(query.toString());
      return onUserContextExecute(userId, query, params);
    });
    return await operation(session);
  }
}

class _FakeServerException implements ServerException {
  @override
  final String code;
  @override
  final String message;

  _FakeServerException(this.code, this.message);

  @override
  Severity get severity => Severity.error;

  @override
  bool get willAbortConnection => false;

  @override
  String? get trace => null;

  @override
  String? get detail => null;

  @override
  String? get hint => null;

  @override
  String? get schemaName => null;

  @override
  String? get tableName => null;

  @override
  String? get columnName => null;

  @override
  String? get constraintName => null;

  @override
  String? get dataTypeName => null;

  @override
  int? get position => null;

  @override
  int? get internalPosition => null;

  @override
  String? get internalQuery => null;

  @override
  String? get fileName => null;

  @override
  int? get lineNumber => null;

  @override
  String? get routineName => null;
}

Result _fakeResult(List<List<Object?>> rows) {
  final schema = ResultSchema(const []);
  return Result(
    rows: rows
        .map((r) => ResultRow(values: r, schema: schema))
        .toList(),
    affectedRows: rows.length,
    schema: schema,
  );
}

void main() {
  const uuid = Uuid();
  late EnvConfig testConfig;
  late JwtService jwtService;

  setUp(() {
    testConfig = EnvConfig(
      host: 'localhost',
      port: 0,
      dbHost: 'localhost',
      dbPort: 5432,
      dbName: 'udharbook_unit',
      dbUser: 'postgres',
      dbPassword: '',
      dbSsl: false,
      jwtSecret: 'test-jwt-secret-min-32-chars-for-unit-suite',
      refreshSecret: 'test-refresh-secret-min-32-chars-for-unit-suite',
      firebaseProjectId: 'udharbook-test',
      enableMockAuth: true,
      environment: 'test',
    );
    jwtService = JwtService(testConfig);
  });

  group('P0-4 DB User Context Enforcement Unit Tests', () {
    test('POST /api/v1/workspaces executes inserts inside withUserContext(auth.userId)', () async {
      final userId = uuid.v4();
      final spyDb = _SpyDbService(
        testConfig,
        onUserContextExecute: (uid, query, params) async {
          return _fakeResult(const []);
        },
      );
      final rbac = RbacGuard(dbService: spyDb);
      final routes = WorkspaceRoutes(
        dbService: spyDb,
        rbacGuard: rbac,
        auditService: AuditService(dbService: spyDb),
      );
      final handler = const Pipeline()
          .addMiddleware(authMiddleware(jwtService))
          .addHandler(routes.router.call);

      final token = jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: userId,
              email: 'owner@udharbook.app',
              workspaces: const {},
            ),
          )
          .accessToken;

      final res = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces'),
          body: jsonEncode({'name': 'Context Test WS', 'type': 'household'}),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );

      expect(res.statusCode, equals(200));
      expect(spyDb.withUserContextUserIds, equals([userId]));
      expect(spyDb.directPoolQueries, isEmpty);
      expect(
        spyDb.userContextQueries.any((q) => q.contains('INSERT INTO workspaces')),
        isTrue,
      );
      expect(
        spyDb.userContextQueries
            .any((q) => q.contains('INSERT INTO workspace_memberships')),
        isTrue,
      );
      expect(
        spyDb.userContextQueries.any((q) => q.contains('INSERT INTO audit_log')),
        isTrue,
      );
    });

    test('POST /api/v1/workspaces maps DB RLS 42501 to 403 and invalid JSON to 400', () async {
      final userId = uuid.v4();
      final spyDb = _SpyDbService(
        testConfig,
        onUserContextExecute: (uid, query, params) async {
          throw _FakeServerException(
            '42501',
            'new row violates row-level security policy',
          );
        },
      );
      final routes = WorkspaceRoutes(
        dbService: spyDb,
        rbacGuard: RbacGuard(dbService: spyDb),
        auditService: AuditService(dbService: spyDb),
      );
      final handler = const Pipeline()
          .addMiddleware(authMiddleware(jwtService))
          .addHandler(routes.router.call);

      final token = jwtService
          .generateTokenPair(JwtUserClaims(userId: userId, workspaces: const {}))
          .accessToken;

      final badJsonRes = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces'),
          body: '{invalid-json',
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );
      expect(badJsonRes.statusCode, equals(400));

      final rlsRes = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces'),
          body: jsonEncode({'name': 'Blocked WS'}),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );
      expect(rlsRes.statusCode, equals(403));
    });

    test('POST /api/v1/invitations/accept invokes accept_workspace_invitation inside withUserContext and maps errors', () async {
      final userId = uuid.v4();
      final invId = uuid.v4();
      final wsId = uuid.v4();
      String? errorMode;

      final spyDb = _SpyDbService(
        testConfig,
        onUserContextExecute: (uid, query, params) async {
          final q = query.toString();
          if (q.contains('accept_workspace_invitation')) {
            if (errorMode == 'not_found') {
              throw _FakeServerException(
                'P0002',
                'INV_NOT_FOUND: Invalid invitation code.',
              );
            }
            if (errorMode == 'forbidden') {
              throw _FakeServerException(
                '42501',
                'INV_FORBIDDEN: Invitation recipient mismatch: authenticated user does not match the invited recipient.',
              );
            }
            if (errorMode == 'conflict') {
              throw _FakeServerException(
                '23505',
                'INV_CONFLICT: Invitation has already been accepted.',
              );
            }
            return _fakeResult([
              [invId, wsId, 'editor'],
            ]);
          }
          return _fakeResult(const []);
        },
      );

      final routes = WorkspaceRoutes(
        dbService: spyDb,
        rbacGuard: RbacGuard(dbService: spyDb),
        auditService: AuditService(dbService: spyDb),
      );
      final handler = const Pipeline()
          .addMiddleware(authMiddleware(jwtService))
          .addHandler(routes.router.call);

      final token = jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: userId,
              email: 'invitee@udharbook.app',
              workspaces: const {},
            ),
          )
          .accessToken;

      final okRes = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/invitations/accept'),
          body: jsonEncode({'invite_code': 'validcode123'}),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );
      expect(okRes.statusCode, equals(200));
      final okData = jsonDecode(await okRes.readAsString()) as Map<String, dynamic>;
      expect(okData['workspace_id'], equals(wsId));
      expect(okData['role'], equals('editor'));
      expect(spyDb.withUserContextUserIds, equals([userId]));
      expect(
        spyDb.userContextQueries
            .any((q) => q.contains('public.accept_workspace_invitation')),
        isTrue,
      );
      expect(
        spyDb.userContextQueries
            .any((q) => q.contains('public.record_invitation_acceptance_audit')),
        isTrue,
      );

      errorMode = 'not_found';
      final nfRes = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/invitations/accept'),
          body: jsonEncode({'invite_code': 'missing'}),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );
      expect(nfRes.statusCode, equals(404));

      errorMode = 'forbidden';
      final fRes = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/invitations/accept'),
          body: jsonEncode({'invite_code': 'otheruser'}),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );
      expect(fRes.statusCode, equals(403));

      errorMode = 'conflict';
      final cRes = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/invitations/accept'),
          body: jsonEncode({'invite_code': 'used'}),
          headers: {
            'authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );
      expect(cRes.statusCode, equals(409));
    });

    test('POST /api/v1/auth/login fetches workspace_memberships inside withUserContext(userId)', () async {
      final userId = uuid.v4();
      final ws1 = uuid.v4();
      final ws2 = uuid.v4();

      final spyDb = _SpyDbService(
        testConfig,
        onPoolExecute: (query, params) async {
          final q = query.toString();
          if (q.contains('upsert_authenticated_user')) {
            return _fakeResult([
              [userId],
            ]);
          }
          if (q.contains('FROM workspace_memberships')) {
            fail('Login MUST NOT query workspace_memberships outside withUserContext');
          }
          return _fakeResult(const []);
        },
        onUserContextExecute: (uid, query, params) async {
          final q = query.toString();
          if (q.contains('FROM workspace_memberships')) {
            expect(q, contains('role::text'));
            return _fakeResult([
              [ws1, 'owner'],
              [ws2, 'editor'],
            ]);
          }
          return _fakeResult(const []);
        },
      );

      final authRoutes = AuthRoutes(
        firebaseVerifier: FirebaseVerifier(testConfig),
        jwtService: jwtService,
        dbService: spyDb,
        auditService: AuditService(dbService: spyDb),
      );

      final res = await authRoutes.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode({
            'idToken': 'mock-uid-p04:user@udharbook.app:Test User',
          }),
          headers: {'content-type': 'application/json'},
        ),
      );

      expect(res.statusCode, equals(200));
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(body['user']['id'], equals(userId));
      expect(body['user']['workspaces'], equals({ws1: 'owner', ws2: 'editor'}));

      final accessClaims = jwtService.verifyAccessToken(
        body['access_token'] as String,
      );
      expect(accessClaims.workspaces, equals({ws1: 'owner', ws2: 'editor'}));
      expect(spyDb.withUserContextUserIds, contains(userId));
      expect(
        spyDb.directPoolQueries.any((q) => q.contains('upsert_authenticated_user')),
        isTrue,
      );
      expect(
        spyDb.directPoolQueries.any((q) => q.contains('workspace_memberships')),
        isFalse,
      );
    });

    test('POST /api/v1/auth/login passes verified=false and null email to upsert_authenticated_user on unverified Firebase email', () async {
      final userId = uuid.v4();
      List<Object?>? upsertParams;

      final spyDb = _SpyDbService(
        testConfig,
        onPoolExecute: (query, params) async {
          final q = query.toString();
          if (q.contains('upsert_authenticated_user')) {
            upsertParams = params;
            return _fakeResult([
              [userId],
            ]);
          }
          return _fakeResult(const []);
        },
        onUserContextExecute: (uid, query, params) async {
          return _fakeResult(const []);
        },
      );

      final authRoutes = AuthRoutes(
        firebaseVerifier: FirebaseVerifier(testConfig),
        jwtService: jwtService,
        dbService: spyDb,
        auditService: AuditService(dbService: spyDb),
      );

      final res = await authRoutes.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode({
            'idToken': 'mock-unverified:victim@udharbook.app:Attacker',
          }),
          headers: {'content-type': 'application/json'},
        ),
      );

      expect(res.statusCode, equals(200));
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(body['user']['id'], equals(userId));
      expect(body['user']['email'], isNull);
      expect(upsertParams, isNotNull);
      expect(upsertParams![2], isNull);
      expect(upsertParams![3], isFalse);

      final accessClaims = jwtService.verifyAccessToken(
        body['access_token'] as String,
      );
      expect(accessClaims.email, isNull);
    });

    test('POST /api/v1/auth/login accepts phone-only user with null email and verified=false', () async {
      final userId = uuid.v4();
      List<Object?>? upsertParams;

      final spyDb = _SpyDbService(
        testConfig,
        onPoolExecute: (query, params) async {
          final q = query.toString();
          if (q.contains('upsert_authenticated_user')) {
            upsertParams = params;
            return _fakeResult([
              [userId],
            ]);
          }
          return _fakeResult(const []);
        },
        onUserContextExecute: (uid, query, params) async {
          return _fakeResult(const []);
        },
      );

      final authRoutes = AuthRoutes(
        firebaseVerifier: FirebaseVerifier(testConfig),
        jwtService: jwtService,
        dbService: spyDb,
        auditService: AuditService(dbService: spyDb),
      );

      final res = await authRoutes.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode({
            'idToken': 'mock-phone-uid::Phone Only:+923001234567',
          }),
          headers: {'content-type': 'application/json'},
        ),
      );

      expect(res.statusCode, equals(200));
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      expect(body['user']['id'], equals(userId));
      expect(body['user']['email'], isNull);
      expect(upsertParams, isNotNull);
      expect(upsertParams![2], isNull);
      expect(upsertParams![3], isFalse);
      expect(upsertParams![4], equals('+923001234567'));
    });

    test('POST /api/v1/auth/login rejects deactivated user (is_active = false) with 403 and issues no tokens', () async {
      final userId = uuid.v4();
      final spyDb = _SpyDbService(
        testConfig,
        onPoolExecute: (query, params) async {
          if (query.toString().contains('upsert_authenticated_user')) {
            return _fakeResult([
              [userId],
            ]);
          }
          return _fakeResult(const []);
        },
        onUserContextExecute: (uid, query, params) async {
          if (query.toString().contains('SELECT is_active FROM users')) {
            return _fakeResult([
              [false],
            ]);
          }
          return _fakeResult(const []);
        },
      );

      final authRoutes = AuthRoutes(
        firebaseVerifier: FirebaseVerifier(testConfig),
        jwtService: jwtService,
        dbService: spyDb,
        auditService: AuditService(dbService: spyDb),
      );

      final res = await authRoutes.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode({
            'idToken': 'mock-deact-uid:deact@udharbook.app:Deactivated User',
          }),
          headers: {'content-type': 'application/json'},
        ),
      );

      expect(res.statusCode, equals(403));
      expect(authRoutes.inMemoryRefreshTokens, isEmpty);
      expect(
        spyDb.userContextQueries.any((q) => q.contains('INSERT INTO refresh_tokens')),
        isFalse,
      );
    });

    test('POST /api/v1/auth/refresh rejects deactivated user (is_active = false) with 403 and revokes token family', () async {
      final userId = uuid.v4();
      final tokenId = uuid.v4();
      final familyId = uuid.v4();
      final pair = jwtService.generateTokenPair(
        JwtUserClaims(
          userId: userId,
          email: 'deact@udharbook.app',
          workspaces: const {},
          deviceId: 'dev-1',
        ),
        jti: tokenId,
        familyId: familyId,
      );
      var familyRevoked = false;

      final spyDb = _SpyDbService(
        testConfig,
        onUserContextExecute: (uid, query, params) async {
          final q = query.toString();
          if (q.contains('SELECT id, user_id, family_id')) {
            return _fakeResult([
              [
                tokenId,
                userId,
                familyId,
                'dev-1',
                false,
                false,
                DateTime.now().add(const Duration(days: 7)),
              ],
            ]);
          }
          if (q.contains('SELECT email, is_active FROM users')) {
            return _fakeResult([
              ['deact@udharbook.app', false],
            ]);
          }
          if (q.contains('SET is_revoked = TRUE')) {
            familyRevoked = true;
            return _fakeResult(const []);
          }
          return _fakeResult(const []);
        },
      );

      final authRoutes = AuthRoutes(
        firebaseVerifier: FirebaseVerifier(testConfig),
        jwtService: jwtService,
        dbService: spyDb,
        auditService: AuditService(dbService: spyDb),
      );

      final res = await authRoutes.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({
            'refreshToken': pair.refreshToken,
            'deviceId': 'dev-1',
          }),
          headers: {'content-type': 'application/json'},
        ),
      );

      expect(res.statusCode, equals(403));
      expect(familyRevoked, isTrue);
    });

    test('POST /api/v1/auth/login and /refresh fail closed (403) when users.is_active IS NULL', () async {
      final userId = uuid.v4();
      final tokenId = uuid.v4();
      final familyId = uuid.v4();
      final pair = jwtService.generateTokenPair(
        JwtUserClaims(
          userId: userId,
          email: 'nullactive@udharbook.app',
          workspaces: const {},
          deviceId: 'dev-null',
        ),
        jti: tokenId,
        familyId: familyId,
      );
      var familyRevoked = false;

      final spyDb = _SpyDbService(
        testConfig,
        onPoolExecute: (query, params) async {
          if (query.toString().contains('upsert_authenticated_user')) {
            return _fakeResult([
              [userId],
            ]);
          }
          return _fakeResult(const []);
        },
        onUserContextExecute: (uid, query, params) async {
          final q = query.toString();
          if (q.contains('SELECT is_active FROM users')) {
            return _fakeResult([
              [null],
            ]);
          }
          if (q.contains('SELECT id, user_id, family_id')) {
            return _fakeResult([
              [
                tokenId,
                userId,
                familyId,
                'dev-null',
                false,
                false,
                DateTime.now().add(const Duration(days: 7)),
              ],
            ]);
          }
          if (q.contains('SELECT email, is_active FROM users')) {
            return _fakeResult([
              ['nullactive@udharbook.app', null],
            ]);
          }
          if (q.contains('SET is_revoked = TRUE')) {
            familyRevoked = true;
            return _fakeResult(const []);
          }
          return _fakeResult(const []);
        },
      );

      final authRoutes = AuthRoutes(
        firebaseVerifier: FirebaseVerifier(testConfig),
        jwtService: jwtService,
        dbService: spyDb,
        auditService: AuditService(dbService: spyDb),
      );

      final loginRes = await authRoutes.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/login'),
          body: jsonEncode({
            'idToken': 'mock-null-uid:nullactive@udharbook.app:Null Active',
          }),
          headers: {'content-type': 'application/json'},
        ),
      );
      expect(loginRes.statusCode, equals(403));

      final refreshRes = await authRoutes.router.call(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/auth/refresh'),
          body: jsonEncode({
            'refreshToken': pair.refreshToken,
            'deviceId': 'dev-null',
          }),
          headers: {'content-type': 'application/json'},
        ),
      );
      expect(refreshRes.statusCode, equals(403));
      expect(familyRevoked, isTrue);
    });
  });
}
