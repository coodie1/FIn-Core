import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:server/auth/jwt_service.dart';
import 'package:server/server_app.dart';
import 'package:server/validation/entity_validators.dart';

void main() {
  const uuid = Uuid();

  group('Transaction Sync Wire Schema Contract Verification', () {
    test('Old Flutter client serialization format is rejected by backend validator (Proves Bug)', () {
      final oldClientJson = {
        'schemaVersion': 1,
        'id': uuid.v4(),
        'workspaceId': uuid.v4(), // camelCase -> fails validation
        'type': 'expense',
        'description': 'Old client payment',
        'amount': { // Nested map -> fails validation
          'amountInPaisa': 50000,
          'currencyCode': 'PKR',
          'schemaVersion': 1,
        },
        'date': '2026-10-24T12:00:00.000Z',
        'status': 'confirmed',
        'paymentMethod': 'cash',
        'parties': [
          {
            'personId': uuid.v4(), // camelCase -> fails validation
            'role': 'payer',
            'amount': {'amountInPaisa': 50000},
          }
        ],
      };

      final validation = EntityValidators.validateTransaction(oldClientJson);
      expect(validation.isValid, isFalse);

      final errorFields = validation.errors.map((e) => e.field).toSet();
      expect(errorFields, contains('workspace_id'));
      expect(errorFields, contains('amount_paisa'));
    });

    test('TransactionSyncWireAdapter format strictly satisfies backend EntityValidators', () {
      final clientWirePayload = {
        'id': uuid.v4(),
        'workspace_id': uuid.v4(),
        'type': 'rentPayment',
        'description': 'Office rent payment for October',
        'amount_paisa': 4500000, // 45,000 PKR in integer paisa
        'currency_code': 'PKR',
        'date': '2026-10-24T10:00:00.000Z',
        'payment_method': 'bankTransfer',
        'status': 'settled',
        'category': 'Rent',
        'related_transaction_id': uuid.v4(),
        'notes': 'Paid via HBL Bank',
        'parties': [
          {
            'person_id': uuid.v4(),
            'role': 'payer',
            'amount_paisa': 4500000,
            'currency_code': 'PKR',
          },
          {
            'person_id': uuid.v4(),
            'role': 'recipient',
            'amount_paisa': 4500000,
            'currency_code': 'PKR',
          },
        ],
      };

      final validation = EntityValidators.validateTransaction(clientWirePayload);
      expect(validation.isValid, isTrue, reason: 'Validation errors: ${validation.errors.map((e) => "${e.field}: ${e.constraint}").join(", ")}');
    });

    test('SyncService push and pull roundtrip with TransactionSyncWireAdapter contract', () async {
      final app = ServerApp.create();
      final handler = app.handler;
      final workspaceId = uuid.v4();
      final txnId = uuid.v4();
      final personId = uuid.v4();

      final tokenPair = app.jwtService.generateTokenPair(
        JwtUserClaims(
          userId: 'adapter-tester-uuid',
          email: 'adapter@udharbook.app',
          workspaces: {workspaceId: 'owner'},
        ),
      );
      final accessToken = tokenPair.accessToken;

      // 1. Push transaction formatted by TransactionSyncWireAdapter
      final wirePayload = {
        'id': txnId,
        'workspace_id': workspaceId,
        'type': 'expense',
        'description': 'Production groceries',
        'amount_paisa': 125000,
        'currency_code': 'PKR',
        'date': '2026-10-24T15:30:00.000Z',
        'payment_method': 'card',
        'status': 'confirmed',
        'category': 'Groceries',
        'notes': 'Weekly supermarket run',
        'parties': [
          {
            'person_id': personId,
            'role': 'payer',
            'amount_paisa': 125000,
            'currency_code': 'PKR',
          }
        ],
      };

      final pushReq = Request(
        'POST',
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/push'),
        body: jsonEncode({
          'changes': [
            {
              'entity_type': 'transaction',
              'entity_id': txnId,
              'action': 'upsert',
              'client_version': 1,
              'data': wirePayload,
            }
          ],
        }),
        headers: {
          'Authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
      );

      final pushRes = await handler(pushReq);
      expect(pushRes.statusCode, equals(200));

      final pushData = jsonDecode(await pushRes.readAsString());
      expect(pushData['accepted'].length, equals(1));
      expect(pushData['conflicts'], isEmpty);

      // 2. Pull transactions and verify schema compatibility with TransactionSyncWireAdapter
      final pullReq = Request(
        'GET',
        Uri.parse('http://localhost/api/v1/workspaces/$workspaceId/sync/pull?since_version=0'),
        headers: {'Authorization': 'Bearer $accessToken'},
      );

      final pullRes = await handler(pullReq);
      expect(pullRes.statusCode, equals(200));

      final pullData = jsonDecode(await pullRes.readAsString());
      final transactions = pullData['entities']['transactions'] as List;
      expect(transactions.length, equals(1));

      final pulledTx = transactions.first as Map<String, dynamic>;
      expect(pulledTx['id'], equals(txnId));
      expect(pulledTx['workspace_id'], equals(workspaceId));
      expect(pulledTx['amount_paisa'], equals(125000));
      expect(pulledTx['amount_paisa'], isA<int>());
      expect(pulledTx['type'], equals('expense'));
      expect(pulledTx['description'], equals('Production groceries'));
    });
  });
}
