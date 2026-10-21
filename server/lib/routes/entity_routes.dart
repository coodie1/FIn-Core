import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import '../auth/jwt_service.dart';
import '../db/db_service.dart';
import '../models/api_error.dart';
import '../rbac/rbac_middleware.dart';
import '../rbac/roles.dart';
import '../validation/entity_validators.dart';

class EntityRoutes {
  final DbService dbService;
  final RbacGuard rbacGuard;

  EntityRoutes({
    required this.dbService,
    required this.rbacGuard,
  });

  Router get router {
    final router = Router();

    // -------------------------------------------------------------
    // PERSONS
    // -------------------------------------------------------------
    // POST /api/v1/workspaces/<id>/persons
    router.post('/api/v1/workspaces/<id>/persons', (Request request, String id) async {
      final auth = request.context['auth'] as JwtUserClaims?;
      if (auth == null) return ApiError.unauthorized('Authentication required.');

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.managePersons)) {
        return ApiError.forbidden('Insufficient permissions to manage contacts.');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      body['workspace_id'] = id;

      // Server-side validation
      final validation = EntityValidators.validatePerson(body);
      if (!validation.isValid) {
        return ApiError.validationError('Invalid person data', validation.errors);
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final result = await dbService.withUserContext(auth.userId, (session) async {
          return await session.execute(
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
        });

        final row = result.first;
        return Response.ok(
          jsonEncode({
            'id': row[0].toString(),
            'name': row[1].toString(),
            'version': row[2],
            'server_version': row[3],
            'created_at': row[4]?.toString(),
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      return Response.ok(
        jsonEncode({'status': 'created', 'data': body}),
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

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.manageTransactions)) {
        return ApiError.forbidden('Insufficient permissions to create transactions.');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      body['workspace_id'] = id;

      // Server-side validation
      final validation = EntityValidators.validateTransaction(body);
      if (!validation.isValid) {
        return ApiError.validationError('Transaction validation failed', validation.errors);
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final result = await dbService.withUserContext(auth.userId, (session) async {
          return await session.execute(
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
        });

        final row = result.first;
        return Response.ok(
          jsonEncode({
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

      return Response.ok(
        jsonEncode({'status': 'created', 'data': body}),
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

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.manageSharedExpenses)) {
        return ApiError.forbidden('Insufficient permissions to manage shared expenses.');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      body['workspace_id'] = id;

      // Server-side validation with exact Largest Remainder allocation check
      final validation = EntityValidators.validateSharedExpense(body);
      if (!validation.isValid) {
        return ApiError.validationError('Shared expense validation failed', validation.errors);
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final result = await dbService.withUserContext(auth.userId, (session) async {
          // 1. Insert parent shared_expense
          final seResult = await session.execute(
            '''
            INSERT INTO shared_expenses
            (id, workspace_id, transaction_id, description, total_paisa, currency_code, split_method, date, created_by)
            VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7, \$8, \$9)
            RETURNING id, description, total_paisa, version, created_at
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
          final participants = body['participants'] as List<dynamic>? ?? [];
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

          return seResult;
        });

        final row = result.first;
        return Response.ok(
          jsonEncode({
            'status': 'created',
            'data': {
              'id': row[0].toString(),
              'description': row[1].toString(),
              'total_paisa': row[2],
              'version': row[3],
              'created_at': row[4]?.toString(),
            }
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      return Response.ok(
        jsonEncode({'status': 'created', 'data': body}),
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

      final role = await rbacGuard.resolveRole(auth, id);
      if (role == null) return ApiError.forbidden('Not a workspace member.');
      if (!role.canPerform(Permission.manageSettlements)) {
        return ApiError.forbidden('Insufficient permissions to record settlements.');
      }

      final bodyStr = await request.readAsString();
      final body = jsonDecode(bodyStr) as Map<String, dynamic>;
      body['workspace_id'] = id;

      // Server-side validation
      final validation = EntityValidators.validateSettlement(body);
      if (!validation.isValid) {
        return ApiError.validationError('Settlement validation failed', validation.errors);
      }

      if (dbService.isAvailable && dbService.pool != null) {
        final result = await dbService.withUserContext(auth.userId, (session) async {
          return await session.execute(
            '''
            INSERT INTO settlements
            (id, workspace_id, from_person_id, to_person_id, amount_paisa, currency_code, created_by)
            VALUES (\$1, \$2, \$3, \$4, \$5, \$6, \$7)
            RETURNING id, from_person_id, to_person_id, amount_paisa, version, created_at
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
        });

        final row = result.first;
        return Response.ok(
          jsonEncode({
            'status': 'created',
            'data': {
              'id': row[0].toString(),
              'from_person_id': row[1].toString(),
              'to_person_id': row[2].toString(),
              'amount_paisa': row[3],
              'version': row[4],
              'created_at': row[5]?.toString(),
            }
          }),
          headers: {'content-type': 'application/json'},
        );
      }

      return Response.ok(
        jsonEncode({'status': 'created', 'data': body}),
        headers: {'content-type': 'application/json'},
      );
    });

    return router;
  }
}
