import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';
import '../audit/audit_service.dart';
import '../auth/jwt_service.dart';
import '../db/db_service.dart';
import '../models/api_error.dart';
import '../rbac/rbac_middleware.dart';
import '../rbac/roles.dart';
import '../sync/sync_service.dart';
import '../validation/entity_validators.dart';

class EntityRoutes {
  final DbService dbService;
  final RbacGuard rbacGuard;
  final SyncService? syncService;
  final AuditService auditService;

  EntityRoutes({
    required this.dbService,
    required this.rbacGuard,
    this.syncService,
    AuditService? auditService,
  }) : auditService = auditService ??
            AuditService(dbService: dbService, syncService: syncService);

  bool get _isProdDbUnavailable => dbService.isProduction && !dbService.isReady;

  static Response _dbUnavailable() => ApiError.serviceUnavailable(
        'Database persistence is unavailable.',
      );

  Router get router {
    final router = Router();

    // -------------------------------------------------------------
    // PERSONS
    // -------------------------------------------------------------
    // POST /api/v1/workspaces/<id>/persons
    router.post('/api/v1/workspaces/<id>/persons', (Request request, String id) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');
      if (_isProdDbUnavailable) return _dbUnavailable();

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.managePersons)) {
        return ApiError.forbidden('Insufficient permissions to manage contacts.');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      body['workspace_id'] = id;
      body['id'] ??= const Uuid().v4();

      // Server-side validation
      final validation = EntityValidators.validatePerson(body);
      if (!validation.isValid) {
        return ApiError.validationError('Invalid person data', validation.errors);
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final result = await dbService.withUserContext(auth.userId, (session) async {
          final res = await session.execute(
            '''
            INSERT INTO persons (id, workspace_id, name, phone, email, notes, created_by)
            VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7)
            RETURNING id, name, version, server_version, created_at
            ''',
            parameters: [
              body['id'],
              id,
              body['name'],
              body['phone'],
              body['email'],
              body['notes'],
              auth.userId,
            ],
          );

          final row = res.first;
          final sv = row[3] as int? ?? 1;

          await auditService.record(
            session: session,
            entityType: 'person',
            entityId: body['id'].toString(),
            workspaceId: id,
            action: 'CREATE',
            actorId: auth.userId,
            actorIp: AuditService.extractClientIp(request),
            actorUserAgent: AuditService.extractUserAgent(request),
            snapshot: {
              'id': body['id'],
              'name': body['name'],
              'has_phone': body['phone'] != null && body['phone'].toString().isNotEmpty,
              'has_email': body['email'] != null && body['email'].toString().isNotEmpty,
            },
            serverVersion: sv,
          );

          return res;
        });

        final row = result.first;
        return Response.ok(
          jsonEncode({
            'status': 'created',
            'id': row[0].toString(),
            'name': row[1].toString(),
            'version': row[2],
            'server_version': row[3],
            'created_at': row[4]?.toString(),
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      await auditService.record(
        session: null,
        entityType: 'person',
        entityId: body['id'].toString(),
        workspaceId: id,
        action: 'CREATE',
        actorId: auth.userId,
        actorIp: AuditService.extractClientIp(request),
        actorUserAgent: AuditService.extractUserAgent(request),
        snapshot: {
          'id': body['id'],
          'name': body['name'],
          'has_phone': body['phone'] != null && body['phone'].toString().isNotEmpty,
          'has_email': body['email'] != null && body['email'].toString().isNotEmpty,
        },
      );

      return Response.ok(
        jsonEncode({'status': 'created', 'id': body['id'], 'data': body}),
        headers: {'content-type': 'application/json'},
      );
    });

    // -------------------------------------------------------------
    // TRANSACTIONS
    // -------------------------------------------------------------
    // POST /api/v1/workspaces/<id>/transactions
    router.post('/api/v1/workspaces/<id>/transactions', (Request request, String id) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');
      if (_isProdDbUnavailable) return _dbUnavailable();

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.manageTransactions)) {
        return ApiError.forbidden('Insufficient permissions to create transactions.');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      body['workspace_id'] = id;
      body['id'] ??= const Uuid().v4();
      body['date'] ??= DateTime.now().toIso8601String();

      // Server-side validation
      final validation = EntityValidators.validateTransaction(body);
      if (!validation.isValid) {
        return ApiError.validationError('Transaction validation failed', validation.errors);
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final result = await dbService.withUserContext(auth.userId, (session) async {
          final res = await session.execute(
            '''
            INSERT INTO ledger_transactions 
            (id, workspace_id, type, description, amount_paisa, currency_code, date, payment_method, status, category, notes, created_by)
            VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8, \$9, \$10, \$11, \$12)
            RETURNING id, description, amount_paisa, version, server_version, created_at
            ''',
            parameters: [
              body['id'],
              id,
              body['type'],
              body['description'],
              body['amount_paisa'],
              body['currency_code'] ?? 'PKR',
              DateTime.parse(body['date']),
              body['payment_method'],
              body['status'] ?? 'confirmed',
              body['category'],
              body['notes'],
              auth.userId,
            ],
          );

          final row = res.first;
          final sv = row[4] as int? ?? 1;

          await auditService.record(
            session: session,
            entityType: 'transaction',
            entityId: body['id'].toString(),
            workspaceId: id,
            action: 'CREATE',
            actorId: auth.userId,
            actorIp: AuditService.extractClientIp(request),
            actorUserAgent: AuditService.extractUserAgent(request),
            snapshot: {
              'id': body['id'],
              'type': body['type'],
              'amount_paisa': body['amount_paisa'],
              'currency_code': body['currency_code'] ?? 'PKR',
              'date': body['date'],
              'payment_method': body['payment_method'],
              'status': body['status'] ?? 'confirmed',
              'category': body['category'],
            },
            serverVersion: sv,
          );

          return res;
        });

        final row = result.first;
        return Response.ok(
          jsonEncode({
            'status': 'created',
            'id': row[0].toString(),
            'description': row[1].toString(),
            'amount_paisa': row[2],
            'version': row[3],
            'server_version': row[4],
            'created_at': row[5]?.toString(),
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      await auditService.record(
        session: null,
        entityType: 'transaction',
        entityId: body['id'].toString(),
        workspaceId: id,
        action: 'CREATE',
        actorId: auth.userId,
        actorIp: AuditService.extractClientIp(request),
        actorUserAgent: AuditService.extractUserAgent(request),
        snapshot: {
          'id': body['id'],
          'type': body['type'],
          'amount_paisa': body['amount_paisa'],
          'currency_code': body['currency_code'] ?? 'PKR',
          'date': body['date'],
          'payment_method': body['payment_method'],
          'status': body['status'] ?? 'confirmed',
          'category': body['category'],
        },
      );

      return Response.ok(
        jsonEncode({'status': 'created', 'id': body['id'], 'data': body}),
        headers: {'content-type': 'application/json'},
      );
    });

    // DELETE /api/v1/workspaces/<id>/transactions/<txId>
    router.delete('/api/v1/workspaces/<id>/transactions/<txId>', (
      Request request,
      String id,
      String txId,
    ) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');
      if (_isProdDbUnavailable) return _dbUnavailable();

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.manageTransactions)) {
        return ApiError.forbidden('Insufficient permissions to delete transactions.');
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final updateRes = await dbService.withUserContext(auth.userId, (session) async {
          final res = await session.execute(
            '''
            UPDATE ledger_transactions
            SET is_deleted = TRUE, updated_at = now()
            WHERE id = \$1 AND workspace_id = \$2 AND is_deleted = FALSE
            RETURNING id, server_version
            ''',
            parameters: [txId, id],
          );

          if (res.isEmpty) return null;

          final sv = res.first[1] as int? ?? 1;

          await auditService.record(
            session: session,
            entityType: 'transaction',
            entityId: txId,
            workspaceId: id,
            action: 'DELETE',
            actorId: auth.userId,
            actorIp: AuditService.extractClientIp(request),
            actorUserAgent: AuditService.extractUserAgent(request),
            snapshot: {'id': txId, 'is_deleted': true},
            serverVersion: sv,
          );

          return res;
        });

        if (updateRes == null) {
          return ApiError.notFound('Transaction not found or already deleted.');
        }

        return Response.ok(
          jsonEncode({'status': 'deleted', 'id': txId}),
          headers: {'content-type': 'application/json'},
        );
      }

      await auditService.record(
        session: null,
        entityType: 'transaction',
        entityId: txId,
        workspaceId: id,
        action: 'DELETE',
        actorId: auth.userId,
        actorIp: AuditService.extractClientIp(request),
        actorUserAgent: AuditService.extractUserAgent(request),
        snapshot: {'id': txId, 'is_deleted': true},
      );

      return Response.ok(
        jsonEncode({'status': 'deleted', 'id': txId}),
        headers: {'content-type': 'application/json'},
      );
    });

    // -------------------------------------------------------------
    // SHARED EXPENSES
    // -------------------------------------------------------------
    // POST /api/v1/workspaces/<id>/shared-expenses
    router.post('/api/v1/workspaces/<id>/shared-expenses', (Request request, String id) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');
      if (_isProdDbUnavailable) return _dbUnavailable();

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.manageSharedExpenses)) {
        return ApiError.forbidden('Insufficient permissions to manage shared expenses.');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      body['workspace_id'] = id;
      body['id'] ??= const Uuid().v4();
      body['date'] ??= DateTime.now().toIso8601String();

      // Server-side validation with exact Largest Remainder allocation check
      final validation = EntityValidators.validateSharedExpense(body);
      if (!validation.isValid) {
        return ApiError.validationError('Shared expense validation failed', validation.errors);
      }

      final participants = body['participants'] as List<dynamic>? ?? [];

      if (dbService.isAvailable && dbService.pool != null) {
        final result = await dbService.withUserContext(auth.userId, (session) async {
          // 1. Insert parent shared_expense
          final seResult = await session.execute(
            '''
            INSERT INTO shared_expenses
            (id, workspace_id, transaction_id, description, total_paisa, currency_code, split_method, date, created_by)
            VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8, \$9)
            RETURNING id, description, total_paisa, version, server_version, created_at
            ''',
            parameters: [
              body['id'],
              id,
              body['transaction_id'],
              body['description'],
              body['total_paisa'],
              body['currency_code'] ?? 'PKR',
              body['split_method'] ?? 'equal',
              DateTime.parse(body['date'] as String? ?? DateTime.now().toIso8601String()),
              auth.userId,
            ],
          );

          // 2. Insert all participants atomically in the same transaction
          for (final p in participants) {
            final pMap = p as Map<String, dynamic>;
            await session.execute(
              '''
              INSERT INTO expense_participants
              (shared_expense_id, person_id, assigned_share_paisa, actual_contribution_paisa, currency_code)
              VALUES (\$1, \$2, \$3, \$4, \$5)
              ''',
              parameters: [
                body['id'],
                pMap['person_id'],
                pMap['assigned_share_paisa'],
                pMap['actual_contribution_paisa'] ?? 0,
                pMap['currency_code'] ?? 'PKR',
              ],
            );
          }

          final sv = seResult.first[4] as int? ?? 1;

          // 3. Atomically record audit log
          await auditService.record(
            session: session,
            entityType: 'shared_expense',
            entityId: body['id'].toString(),
            workspaceId: id,
            action: 'CREATE',
            actorId: auth.userId,
            actorIp: AuditService.extractClientIp(request),
            actorUserAgent: AuditService.extractUserAgent(request),
            snapshot: {
              'id': body['id'],
              'total_paisa': body['total_paisa'],
              'currency_code': body['currency_code'] ?? 'PKR',
              'split_method': body['split_method'] ?? 'equal',
              'participant_count': participants.length,
            },
            serverVersion: sv,
          );

          return seResult;
        });

        final row = result.first;
        return Response.ok(
          jsonEncode({
            'status': 'created',
            'id': row[0].toString(),
            'data': {
              'id': row[0].toString(),
              'description': row[1].toString(),
              'total_paisa': row[2],
              'version': row[3],
              'created_at': row[5]?.toString(),
            }
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      await auditService.record(
        session: null,
        entityType: 'shared_expense',
        entityId: body['id'].toString(),
        workspaceId: id,
        action: 'CREATE',
        actorId: auth.userId,
        actorIp: AuditService.extractClientIp(request),
        actorUserAgent: AuditService.extractUserAgent(request),
        snapshot: {
          'id': body['id'],
          'total_paisa': body['total_paisa'],
          'currency_code': body['currency_code'] ?? 'PKR',
          'split_method': body['split_method'] ?? 'equal',
          'participant_count': participants.length,
        },
      );

      return Response.ok(
        jsonEncode({'status': 'created', 'id': body['id'], 'data': body}),
        headers: {'content-type': 'application/json'},
      );
    });

    // -------------------------------------------------------------
    // SETTLEMENTS
    // -------------------------------------------------------------
    // POST /api/v1/workspaces/<id>/settlements
    router.post('/api/v1/workspaces/<id>/settlements', (Request request, String id) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');
      if (_isProdDbUnavailable) return _dbUnavailable();

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.manageSettlements)) {
        return ApiError.forbidden('Insufficient permissions to record settlements.');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      body['workspace_id'] = id;
      body['id'] ??= const Uuid().v4();
      body['date'] ??= DateTime.now().toIso8601String();

      // Server-side validation
      final validation = EntityValidators.validateSettlement(body);
      if (!validation.isValid) {
        return ApiError.validationError('Settlement validation failed', validation.errors);
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final result = await dbService.withUserContext(auth.userId, (session) async {
          final res = await session.execute(
            '''
            INSERT INTO settlements
            (id, workspace_id, from_person_id, to_person_id, amount_paisa, currency_code, created_by)
            VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7)
            RETURNING id, from_person_id, to_person_id, amount_paisa, version, server_version, created_at
            ''',
            parameters: [
              body['id'],
              id,
              body['from_person_id'],
              body['to_person_id'],
              body['amount_paisa'],
              body['currency_code'] ?? 'PKR',
              auth.userId,
            ],
          );

          final row = res.first;
          final sv = row[5] as int? ?? 1;

          await auditService.record(
            session: session,
            entityType: 'settlement',
            entityId: body['id'].toString(),
            workspaceId: id,
            action: 'CREATE',
            actorId: auth.userId,
            actorIp: AuditService.extractClientIp(request),
            actorUserAgent: AuditService.extractUserAgent(request),
            snapshot: {
              'id': body['id'],
              'from_person_id': body['from_person_id'],
              'to_person_id': body['to_person_id'],
              'amount_paisa': body['amount_paisa'],
              'currency_code': body['currency_code'] ?? 'PKR',
            },
            serverVersion: sv,
          );

          return res;
        });

        final row = result.first;
        return Response.ok(
          jsonEncode({
            'status': 'created',
            'id': row[0].toString(),
            'data': {
              'id': row[0].toString(),
              'from_person_id': row[1].toString(),
              'to_person_id': row[2].toString(),
              'amount_paisa': row[3],
              'version': row[4],
              'created_at': row[6]?.toString(),
            }
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      await auditService.record(
        session: null,
        entityType: 'settlement',
        entityId: body['id'].toString(),
        workspaceId: id,
        action: 'CREATE',
        actorId: auth.userId,
        actorIp: AuditService.extractClientIp(request),
        actorUserAgent: AuditService.extractUserAgent(request),
        snapshot: {
          'id': body['id'],
          'from_person_id': body['from_person_id'],
          'to_person_id': body['to_person_id'],
          'amount_paisa': body['amount_paisa'],
          'currency_code': body['currency_code'] ?? 'PKR',
        },
      );

      return Response.ok(
        jsonEncode({'status': 'created', 'id': body['id'], 'data': body}),
        headers: {'content-type': 'application/json'},
      );
    });

    return router;
  }
}
