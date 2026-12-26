import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:server/auth/jwt_service.dart';
import 'package:server/server_app.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

void main() {
  const uuid = Uuid();

  group('GAP-11: SyncService entity_type normalization and validation alignment', () {
    late ServerApp app;
    late Handler handler;
    late String accessToken;
    late String workspaceId;

    setUp(() {
      app = ServerApp.create();
      handler = app.handler;
      workspaceId = uuid.v4();
      accessToken = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'gap11-tester-uuid',
              email: 'gap11@udharbook.app',
              workspaces: {workspaceId: 'owner'},
            ),
          )
          .accessToken;
    });

    Future<Map<String, dynamic>> pushChange(Map<String, dynamic> change) async {
      final req = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/push'),
        body: jsonEncode({'changes': [change]}),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );
      final res = await handler(req);
      expect(res.statusCode, equals(200));
      return jsonDecode(await res.readAsString()) as Map<String, dynamic>;
    }

    test('plural and table-name entity_type aliases cannot bypass EntityValidators', () async {
      // 1. 'transactions' & 'ledger_transactions' reject out-of-bounds / zero amount_paisa
      for (final alias in ['transactions', 'ledger_transactions']) {
        final txId = uuid.v4();
        final resp = await pushChange({
          'entity_type': alias,
          'entity_id': txId,
          'action': 'upsert',
          'client_version': 1,
          'data': {
            'id': txId,
            'workspace_id': workspaceId,
            'type': 'expense',
            'description': 'Out of bounds test',
            'amount_paisa': 99999999999999,
            'date': '2026-10-19T10:00:00Z',
          },
        });
        expect(resp['accepted'], isEmpty, reason: 'alias=$alias should fail');
        expect((resp['conflicts'] as List).length, equals(1));
        expect(resp['conflicts'][0]['resolution'], equals('rejected'));
      }

      // 2. 'shared_expenses' rejects mismatched participant split-sum parity
      final expId = uuid.v4();
      final p1 = uuid.v4();
      final p2 = uuid.v4();
      final expResp = await pushChange({
        'entity_type': 'shared_expenses',
        'entity_id': expId,
        'action': 'upsert',
        'client_version': 1,
        'data': {
          'id': expId,
          'workspace_id': workspaceId,
          'description': 'Bad Split Parity',
          'total_paisa': 10000,
          'split_method': 'unequal',
          'date': '2026-10-19T10:00:00Z',
          'participants': [
            {'person_id': p1, 'assigned_share_paisa': 4000},
            {'person_id': p2, 'assigned_share_paisa': 5000}, // sum = 9000 != 10000
          ],
        },
      });
      expect(expResp['accepted'], isEmpty);
      expect(expResp['conflicts'][0]['resolution'], equals('rejected'));
      expect(
        expResp['conflicts'][0]['server_state']['validation_errors'].toString(),
        contains('participants'),
      );

      // 3. 'persons', 'settlements', 'reminders', 'category_budgets' reject invalid payloads
      final personResp = await pushChange({
        'entity_type': 'persons',
        'entity_id': uuid.v4(),
        'action': 'upsert',
        'client_version': 1,
        'data': {'name': ''},
      });
      expect(personResp['accepted'], isEmpty);

      final samePersonId = uuid.v4();
      final settleResp = await pushChange({
        'entity_type': 'settlements',
        'entity_id': uuid.v4(),
        'action': 'upsert',
        'client_version': 1,
        'data': {
          'from_person_id': samePersonId,
          'to_person_id': samePersonId,
          'amount_paisa': 5000,
        },
      });
      expect(settleResp['accepted'], isEmpty);

      final remResp = await pushChange({
        'entity_type': 'reminders',
        'entity_id': uuid.v4(),
        'action': 'upsert',
        'client_version': 1,
        'data': {
          'recipient_name': 'Bilal',
          'amount_paisa': -50,
          'scheduled_date': '2026-10-19T10:00:00Z',
        },
      });
      expect(remResp['accepted'], isEmpty);

      for (final bAlias in ['category_budget', 'category_budgets']) {
        final budResp = await pushChange({
          'entity_type': bAlias,
          'entity_id': uuid.v4(),
          'action': 'upsert',
          'client_version': 1,
          'data': {
            'category': 'Food',
            'month': 13,
            'year': 2026,
            'limit_paisa': 0,
          },
        });
        expect(budResp['accepted'], isEmpty, reason: 'alias=$bAlias should fail');
      }
    });

    test('unknown or unsupported entity_type is explicitly rejected instead of routed to ledger_transactions', () async {
      for (final badType in ['evil_unknown_type', 'audit_log', 'workspace', '']) {
        final entityId = uuid.v4();
        final resp = await pushChange({
          'entity_type': badType,
          'entity_id': entityId,
          'action': 'upsert',
          'client_version': 1,
          'data': {
            'id': entityId,
            'workspace_id': workspaceId,
            'type': 'expense',
            'description': 'Attempted table fallback injection',
            'amount_paisa': 1000,
            'date': '2026-10-19T10:00:00Z',
          },
        });
        expect(resp['accepted'], isEmpty, reason: 'type="$badType" must fail');
        expect((resp['conflicts'] as List).length, equals(1));
        expect(resp['conflicts'][0]['resolution'], equals('rejected'));
        expect(
          resp['conflicts'][0]['server_state']['validation_errors'].toString(),
          contains('entity_type'),
        );
      }
    });
  });
}
