import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:server/auth/jwt_service.dart';
import 'package:server/server_app.dart';
import 'package:server/sync/conflict_resolver.dart';
import 'package:server/sync/sync_models.dart';
import 'package:server/validation/entity_validators.dart';

void main() {
  const uuid = Uuid();

  group('RecurringBill Sync Wire Schema Contract Verification', () {
    test(
        'Old Flutter local JSON format is rejected by backend validator (proves pre-FIN-04A defect)',
        () {
      final oldClientJson = {
        'schemaVersion': 1,
        'id': uuid.v4(),
        'workspaceId': uuid.v4(),
        'title': 'Apartment Rent',
        'category': 'rent',
        'totalAmount': {
          'amountInPaisa': 4500000,
          'currencyCode': 'PKR',
          'schemaVersion': 1,
        },
        'dueDay': 5,
        'nextDueDate': '2026-12-05T00:00:00.000Z',
        'frequency': 'monthly',
      };

      final validation = EntityValidators.validateRecurringBill(oldClientJson);
      expect(validation.isValid, isFalse);

      final errorFields = validation.errors.map((e) => e.field).toSet();
      expect(errorFields, contains('total_paisa'));
      expect(errorFields, contains('due_day'));
    });

    test('Wire payload satisfies EntityValidators including member metadata',
        () {
      final wirePayload = {
        'id': uuid.v4(),
        'workspace_id': uuid.v4(),
        'title': 'StormFiber Internet',
        'category': 'internet',
        'total_paisa': 390050,
        'currency_code': 'PKR',
        'frequency': 'biweekly',
        'due_day': 15,
        'next_due_date': '2026-12-15T00:00:00.000Z',
        'created_at': '2026-11-20T10:00:00.000Z',
        'notes': 'Account #SF-994821',
        'members': [
          {
            'person_id': uuid.v4(),
            'share_paisa': 195025,
            'currency_code': 'PKR',
            'is_paid': true,
            'paid_date': '2026-11-21T09:00:00.000Z',
            'payment_method': 'mobileWallet',
            'reference_note': 'Easypaisa',
          },
          {
            'person_id': uuid.v4(),
            'share_paisa': 195025,
            'currency_code': 'PKR',
            'is_paid': false,
          },
        ],
      };

      final validation = EntityValidators.validateRecurringBill(wirePayload);
      expect(
        validation.isValid,
        isTrue,
        reason:
            'Validation errors: ${validation.errors.map((e) => "${e.field}: ${e.constraint}").join(", ")}',
      );
    });

    test(
        'Both recurring_bill and recurring_bills entity types enforce validation consistently on SyncService push',
        () async {
      final app = ServerApp.create();
      final handler = app.handler;
      final wsId = uuid.v4();
      final token = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'bill-sync-tester',
              email: 'bills@udharbook.app',
              workspaces: {wsId: 'owner'},
            ),
          )
          .accessToken;

      for (final entityType in ['recurring_bill', 'recurring_bills']) {
        final badBillId = uuid.v4();
        final res = await handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
            body: jsonEncode({
              'changes': [
                {
                  'entity_type': entityType,
                  'entity_id': badBillId,
                  'action': 'upsert',
                  'client_version': 1,
                  'data': {
                    'id': badBillId,
                    'workspace_id': wsId,
                    'title': 'Bad Due Day Bill',
                    'category': 'rent',
                    'total_paisa': 50000,
                    'due_day': 99, // Invalid -> must reject for BOTH forms!
                  },
                },
              ],
            }),
            headers: {
              'Authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
          ),
        );

        expect(res.statusCode, equals(200));
        final body = jsonDecode(await res.readAsString());
        expect(body['accepted'], isEmpty, reason: 'Type $entityType must reject');
        expect(body['conflicts'].length, equals(1));
        expect(body['conflicts'].first['resolution'], equals('rejected'));
      }
    });

    test(
        'Push, member update without changing total_paisa, idempotent retry, and pull roundtrip work end-to-end',
        () async {
      final app = ServerApp.create();
      final handler = app.handler;
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();
      final p2 = uuid.v4();

      final token = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'bill-roundtrip-tester',
              email: 'roundtrip@udharbook.app',
              workspaces: {wsId: 'owner'},
            ),
          )
          .accessToken;

      Future<Map<String, dynamic>> push(Map<String, dynamic> body) async {
        final res = await handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
            body: jsonEncode(body),
            headers: {
              'Authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
          ),
        );
        expect(res.statusCode, equals(200));
        return jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      }

      final initialData = {
        'id': billId,
        'workspace_id': wsId,
        'title': 'Flat 402 Rent',
        'category': 'rent',
        'total_paisa': 4500000,
        'currency_code': 'PKR',
        'frequency': 'monthly',
        'due_day': 5,
        'next_due_date': '2026-12-05T00:00:00.000Z',
        'created_at': '2026-11-20T08:00:00.000Z',
        'members': [
          {
            'person_id': p1,
            'share_paisa': 2250000,
            'currency_code': 'PKR',
            'is_paid': false,
          },
          {
            'person_id': p2,
            'share_paisa': 2250000,
            'currency_code': 'PKR',
            'is_paid': false,
          },
        ],
      };

      // 1. Initial push
      final push1 = await push({
        'changes': [
          {
            'entity_type': 'recurring_bill',
            'entity_id': billId,
            'action': 'upsert',
            'client_version': 1,
            'data': initialData,
          },
        ],
      });
      expect(push1['accepted'].length, equals(1));
      expect(push1['accepted'].first['new_version'], equals(1));

      // 2. Identical retry stays idempotent (version remains 1)
      final retry = await push({
        'changes': [
          {
            'entity_type': 'recurring_bill',
            'entity_id': billId,
            'action': 'upsert',
            'client_version': 1,
            'data': initialData,
          },
        ],
      });
      expect(retry['accepted'].first['new_version'], equals(1));

      // 3. Member payment update with unchanged total_paisa must NOT be dropped as idempotent retry
      final updatedData = Map<String, dynamic>.from(initialData)
        ..['members'] = [
          {
            'person_id': p1,
            'share_paisa': 2250000,
            'currency_code': 'PKR',
            'is_paid': true,
            'paid_date': '2026-12-02T14:30:00.000Z',
            'payment_method': 'bankTransfer',
            'reference_note': 'Raast #501',
          },
          {
            'person_id': p2,
            'share_paisa': 2250000,
            'currency_code': 'PKR',
            'is_paid': false,
          },
        ];

      final push2 = await push({
        'changes': [
          {
            'entity_type': 'recurring_bills', // Plural alias also updates cleanly
            'entity_id': billId,
            'action': 'upsert',
            'client_version': 1,
            'data': updatedData,
          },
        ],
      });
      expect(push2['conflicts'], isEmpty);
      expect(push2['accepted'].first['new_version'], equals(2));

      // 4. Pull and verify persisted member payment metadata & versions
      final pullRes = await handler(
        Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
          headers: {'Authorization': 'Bearer $token'},
        ),
      );
      expect(pullRes.statusCode, equals(200));
      final pullData = jsonDecode(await pullRes.readAsString());
      final bills = pullData['entities']['recurring_bills'] as List;
      expect(bills.length, equals(1));

      final pulledBill = bills.first as Map<String, dynamic>;
      expect(pulledBill['version'], equals(2));
      expect(pulledBill['total_paisa'], equals(4500000));
      final members = pulledBill['members'] as List;
      expect(members.length, equals(2));
      expect(members.first['is_paid'], isTrue);
      expect(members.first['payment_method'], equals('bankTransfer'));
      expect(members.first['reference_note'], equals('Raast #501'));
    });

    test(
        'ConflictResolver covers recurring-bill financial fields without false positives on identical lists/dates',
        () {
      final billId = uuid.v4();
      final p1 = uuid.v4();
      final serverState = {
        'id': billId,
        'version': 2,
        'is_deleted': false,
        'title': 'Old Rent Title',
        'category': 'rent',
        'total_paisa': 4500000,
        'currency_code': 'PKR',
        'frequency': 'monthly',
        'due_day': 5,
        'next_due_date': '2026-12-05',
        'members': [
          {
            'person_id': p1,
            'share_paisa': 4500000,
            'currency_code': 'PKR',
            'is_paid': true,
          },
        ],
      };

      // Stale client changing financial member state -> Server Wins
      final financialConflict = ConflictResolver.resolve(
        clientChange: SyncChange(
          entityType: 'recurring_bill',
          entityId: billId,
          action: 'upsert',
          clientVersion: 1,
          clientTimestamp: DateTime.now(),
          data: {
            'total_paisa': 4500000,
            'due_day': 10, // changed schedule
            'members': [
              {
                'person_id': p1,
                'share_paisa': 4500000,
                'is_paid': false, // changed payment status
              },
            ],
          },
        ),
        serverState: serverState,
        currentServerVersion: 10,
      );

      expect(financialConflict.type, equals(ResolutionType.serverWins));
      expect(financialConflict.conflictFields?['due_day'], isNotNull);
      expect(financialConflict.conflictFields?['members'], isNotNull);
      expect(
        financialConflict.conflictFields?['members']['rule'],
        equals('server_wins_financial'),
      );

      // Stale client updating only metadata (`title`/`notes`) with same semantic members & date -> Merged cleanly
      final metadataMerge = ConflictResolver.resolve(
        clientChange: SyncChange(
          entityType: 'recurring_bill',
          entityId: billId,
          action: 'upsert',
          clientVersion: 1,
          clientTimestamp: DateTime.now(),
          data: {
            'title': 'Updated Flat Rent Title',
            'notes': 'Pay by 5th',
            'total_paisa': 4500000,
            'currency_code': 'PKR',
            'frequency': 'monthly',
            'due_day': 5,
            'next_due_date': '2026-12-05T00:00:00.000Z',
            'members': [
              {
                'person_id': p1,
                'share_paisa': 4500000,
                'currency_code': 'PKR',
                'is_paid': true,
              },
            ],
          },
        ),
        serverState: serverState,
        currentServerVersion: 10,
      );

      expect(metadataMerge.type, equals(ResolutionType.merged));
      expect(metadataMerge.finalData['title'], equals('Updated Flat Rent Title'));
      expect(metadataMerge.finalData['notes'], equals('Pay by 5th'));
      expect(metadataMerge.finalData['due_day'], equals(5));
    });

    test(
        'FIN-04A #5: ConflictResolver and SyncService idempotent retry treat reordered members and blank/whitespace reference_note equivalently',
        () async {
      final billId = uuid.v4();
      final wsId = uuid.v4();
      final p1 = uuid.v4();
      final p2 = uuid.v4();

      // ConflictResolver: reversed members + null vs '   ' reference_note + padded text -> merged (not serverWins)
      final serverState = {
        'id': billId,
        'version': 2,
        'is_deleted': false,
        'title': 'Original Shared Flat Rent',
        'category': 'rent',
        'total_paisa': 4500000,
        'currency_code': 'PKR',
        'frequency': 'monthly',
        'due_day': 5,
        'next_due_date': '2026-12-05',
        'members': [
          {
            'person_id': p1,
            'share_paisa': 2250000,
            'currency_code': 'PKR',
            'is_paid': true,
            'payment_method': 'bankTransfer',
            'reference_note': 'Raast-99',
          },
          {
            'person_id': p2,
            'share_paisa': 2250000,
            'currency_code': 'PKR',
            'is_paid': false,
            'reference_note': null,
          },
        ],
      };

      final resolved = ConflictResolver.resolve(
        clientChange: SyncChange(
          entityType: 'recurring_bill',
          entityId: billId,
          action: 'upsert',
          clientVersion: 1,
          clientTimestamp: DateTime.now(),
          data: {
            'title': 'Edited Title Only',
            'total_paisa': 4500000,
            'currency_code': 'PKR',
            'frequency': 'monthly',
            'due_day': 5,
            'next_due_date': '2026-12-05T00:00:00+05:00',
            'members': [
              {
                'person_id': p2,
                'share_paisa': 2250000,
                'currency_code': 'PKR',
                'is_paid': false,
                'reference_note': '   ',
              },
              {
                'person_id': p1,
                'share_paisa': 2250000,
                'currency_code': 'PKR',
                'is_paid': true,
                'payment_method': ' bankTransfer ',
                'reference_note': ' Raast-99 ',
              },
            ],
          },
        ),
        serverState: serverState,
        currentServerVersion: 10,
      );

      expect(resolved.type, equals(ResolutionType.merged));
      expect(resolved.finalData['title'], equals('Edited Title Only'));

      // Server end-to-end /sync/push idempotent retry with reordered members,
      // blank reference_note, and PKT offset midnight next_due_date
      final app = ServerApp.create();
      final token = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'member-order-tester',
              email: 'order@udharbook.app',
              workspaces: {wsId: 'owner'},
            ),
          )
          .accessToken;

      Future<Map<String, dynamic>> push(Map<String, dynamic> body) async {
        final res = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
            body: jsonEncode(body),
            headers: {
              'Authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
          ),
        );
        expect(res.statusCode, equals(200));
        return jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      }

      final push1 = await push({
        'changes': [
          {
            'entity_type': 'recurring_bill',
            'entity_id': billId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': billId,
              'workspace_id': wsId,
              'title': 'Flat Rent',
              'category': 'rent',
              'total_paisa': 4500000,
              'currency_code': 'PKR',
              'frequency': 'monthly',
              'due_day': 5,
              'next_due_date': '2026-12-05',
              'notes': null,
              'members': [
                {
                  'person_id': p1,
                  'share_paisa': 2250000,
                  'currency_code': 'PKR',
                  'is_paid': true,
                  'payment_method': 'bankTransfer',
                  'reference_note': 'Raast-99',
                },
                {
                  'person_id': p2,
                  'share_paisa': 2250000,
                  'currency_code': 'PKR',
                  'is_paid': false,
                  'reference_note': null,
                },
              ],
            },
          },
        ],
      });
      expect(push1['accepted'].length, equals(1));

      final retryWithReordered = await push({
        'changes': [
          {
            'entity_type': 'recurring_bill',
            'entity_id': billId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              'id': billId,
              'workspace_id': wsId,
              'title': 'Flat Rent',
              'category': 'rent',
              'total_paisa': 4500000,
              'currency_code': 'PKR',
              'frequency': 'monthly',
              'due_day': 5,
              'next_due_date': '2026-12-05T00:00:00+05:00',
              'notes': '   ',
              'members': [
                {
                  'person_id': p2,
                  'share_paisa': 2250000,
                  'currency_code': 'PKR',
                  'is_paid': false,
                  'reference_note': '  ',
                },
                {
                  'person_id': p1,
                  'share_paisa': 2250000,
                  'currency_code': 'PKR',
                  'is_paid': true,
                  'payment_method': 'bankTransfer',
                  'reference_note': ' Raast-99 ',
                },
              ],
            },
          },
        ],
      });
      expect(retryWithReordered['accepted'].length, equals(1));
      expect(retryWithReordered['conflicts'], isEmpty);
      expect(retryWithReordered['accepted'].first['new_version'], equals(1));
    });

    test(
        'FIN-04A #6 & #4: validateRecurringBill rejects non-string fields structurally (no TypeError) and preserves YYYY-MM-DD / +05:00 calendar due date',
        () async {
      final wsId = uuid.v4();
      final p1 = uuid.v4();

      final baseValid = <String, dynamic>{
        'id': uuid.v4(),
        'workspace_id': wsId,
        'title': 'Electricity',
        'category': 'electricity',
        'total_paisa': 1500000,
        'currency_code': 'PKR',
        'frequency': 'monthly',
        'due_day': 5,
        'next_due_date': '2026-12-05',
        'notes': 'IESCO',
        'members': [
          {
            'person_id': p1,
            'share_paisa': 1500000,
            'currency_code': 'PKR',
            'is_paid': false,
            'payment_method': 'cash',
            'reference_note': 'slip-1',
          },
        ],
      };

      for (final field in ['id', 'workspace_id', 'title', 'category', 'frequency', 'notes']) {
        final bad = Map<String, dynamic>.from(baseValid);
        bad[field] = 12345;
        final res = EntityValidators.validateRecurringBill(bad);
        expect(res.isValid, isFalse, reason: '$field=int should fail cleanly');
        expect(res.errors, isNotEmpty);
      }

      for (final mField in ['person_id', 'payment_method', 'reference_note']) {
        final bad = Map<String, dynamic>.from(baseValid);
        bad['members'] = [
          {
            ...((baseValid['members'] as List).first as Map<String, dynamic>),
            mField: {'unexpected': true},
          },
        ];
        final res = EntityValidators.validateRecurringBill(bad);
        expect(res.isValid, isFalse, reason: 'members[0].$mField map should fail cleanly');
        expect(res.errors, isNotEmpty);
      }

      // End-to-end /sync/push rejects non-string title cleanly with 'rejected' conflict
      // and preserves PKT offset midnight Dec 5 without shifting to Dec 4.
      final app = ServerApp.create();
      final token = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'validator-tester',
              email: 'val@udharbook.app',
              workspaces: {wsId: 'owner'},
            ),
          )
          .accessToken;

      final malformedPushRes = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'recurring_bill',
                'entity_id': uuid.v4(),
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  ...baseValid,
                  'title': 999,
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );
      expect(malformedPushRes.statusCode, equals(200));
      final malformedBody =
          jsonDecode(await malformedPushRes.readAsString()) as Map<String, dynamic>;
      expect(malformedBody['accepted'], isEmpty);
      expect(malformedBody['conflicts'].length, equals(1));
      expect(malformedBody['conflicts'].first['resolution'], equals('rejected'));

      // Push with PKT +05:00 midnight next_due_date -> pull returns Dec 5 (never Dec 4)
      final pktBillId = uuid.v4();
      final pktPushRes = await app.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
          body: jsonEncode({
            'changes': [
              {
                'entity_type': 'recurring_bill',
                'entity_id': pktBillId,
                'action': 'upsert',
                'client_version': 1,
                'data': {
                  ...baseValid,
                  'id': pktBillId,
                  'next_due_date': '2026-12-05T00:00:00+05:00',
                },
              },
            ],
          }),
          headers: {
            'Authorization': 'Bearer $token',
            'content-type': 'application/json',
          },
        ),
      );
      expect(pktPushRes.statusCode, equals(200));
      final pktPushBody =
          jsonDecode(await pktPushRes.readAsString()) as Map<String, dynamic>;
      expect(pktPushBody['accepted'].length, equals(1));

      final pullRes = await app.handler(
        Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
          headers: {'Authorization': 'Bearer $token'},
        ),
      );
      expect(pullRes.statusCode, equals(200));
      final pullBody =
          jsonDecode(await pullRes.readAsString()) as Map<String, dynamic>;
      final pulled = (pullBody['entities']['recurring_bills'] as List).first
          as Map<String, dynamic>;
      expect(
        pulled['next_due_date'].toString().startsWith('2026-12-05'),
        isTrue,
        reason: 'Expected Dec 5 calendar date, got ${pulled['next_due_date']}',
      );
    });

    test(
        'FIN-04A Finding 4: notes clearing, member currency/is_deleted validation, and duplicate person_id rejection parity',
        () async {
      final wsId = uuid.v4();
      final p1 = uuid.v4();
      final p2 = uuid.v4();
      final billId = uuid.v4();

      // 1. Validator guards for member currency_code, missing currency default, is_deleted, duplicate person_id
      final validBase = <String, dynamic>{
        'id': billId,
        'workspace_id': wsId,
        'title': 'Validated Rent',
        'category': 'rent',
        'total_paisa': 200000,
        'frequency': 'monthly',
        'due_day': 5,
        'next_due_date': '2026-12-05',
        // Omit top-level & member currency_code -> valid default PKR
        'members': [
          {'person_id': p1, 'share_paisa': 100000, 'is_paid': false},
          {'person_id': p2, 'share_paisa': 100000, 'is_paid': true},
        ],
      };
      expect(EntityValidators.validateRecurringBill(validBase).isValid, isTrue);

      for (final badCurr in ['USD', '', '   ', 123, true]) {
        final bad = {
          ...validBase,
          'members': [
            {'person_id': p1, 'share_paisa': 200000, 'currency_code': badCurr},
          ],
        };
        final r = EntityValidators.validateRecurringBill(bad);
        expect(r.isValid, isFalse, reason: 'currency_code=$badCurr should reject');
        expect(r.errors.map((e) => e.field), contains('members[0].currency_code'));
      }

      for (final badDel in ['false', 'true', 1, 0, []]) {
        final r = EntityValidators.validateRecurringBill({
          ...validBase,
          'is_deleted': badDel,
        });
        expect(r.isValid, isFalse, reason: 'is_deleted=$badDel should reject');
        expect(r.errors.map((e) => e.field), contains('is_deleted'));
      }

      final dupRes = EntityValidators.validateRecurringBill({
        ...validBase,
        'members': [
          {'person_id': p1, 'share_paisa': 100000},
          {'person_id': p1.toUpperCase(), 'share_paisa': 100000},
        ],
      });
      expect(dupRes.isValid, isFalse);
      expect(dupRes.errors.map((e) => e.field), contains('members[1].person_id'));

      // 2. End-to-end /sync/push rejects duplicate person_id and bad is_deleted/currency without throwing
      final app = ServerApp.create();
      final token = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'finding4-tester',
              email: 'f4@udharbook.app',
              workspaces: {wsId: 'owner'},
            ),
          )
          .accessToken;

      Future<Map<String, dynamic>> push(Map<String, dynamic> body) async {
        final res = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
            body: jsonEncode(body),
            headers: {
              'Authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
          ),
        );
        expect(res.statusCode, equals(200));
        return jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      }

      final dupPush = await push({
        'changes': [
          {
            'entity_type': 'recurring_bill',
            'entity_id': billId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              ...validBase,
              'members': [
                {'person_id': p1, 'share_paisa': 100000},
                {'person_id': p1, 'share_paisa': 100000},
              ],
            },
          },
        ],
      });
      expect(dupPush['accepted'], isEmpty);
      expect(dupPush['conflicts'].first['resolution'], equals('rejected'));

      // 3. Notes clearing: non-empty notes -> null and -> empty whitespace on push/pull and ConflictResolver merge
      final pushInitial = await push({
        'changes': [
          {
            'entity_type': 'recurring_bill',
            'entity_id': billId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              ...validBase,
              'notes': 'Pay landlord on 5th',
            },
          },
        ],
      });
      expect(pushInitial['accepted'].length, equals(1));
      expect(pushInitial['accepted'].first['new_version'], equals(1));

      // Concurrent stale client clears notes (null vs server 'Pay landlord on 5th')
      final conflictCleared = ConflictResolver.resolve(
        clientChange: SyncChange(
          entityType: 'recurring_bill',
          entityId: billId,
          action: 'upsert',
          clientVersion: 1,
          clientTimestamp: DateTime.now(),
          data: {
            ...validBase,
            'notes': '   ',
          },
        ),
        serverState: {
          ...validBase,
          'version': 2,
          'is_deleted': false,
          'notes': 'Pay landlord on 5th',
        },
        currentServerVersion: 10,
      );
      expect(conflictCleared.type, equals(ResolutionType.merged));
      expect(conflictCleared.finalData.containsKey('notes'), isTrue);
      expect(conflictCleared.finalData['notes'], isNull);

      // Push explicit null notes (v1 -> v2) and verify pull returns notes == null
      final pushClear = await push({
        'changes': [
          {
            'entity_type': 'recurring_bill',
            'entity_id': billId,
            'action': 'upsert',
            'client_version': 1,
            'data': {
              ...validBase,
              'notes': null,
            },
          },
        ],
      });
      expect(pushClear['accepted'].length, equals(1));
      expect(pushClear['accepted'].first['new_version'], equals(2));

      final pullRes = await app.handler(
        Request(
          'GET',
          Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/pull?since_version=0'),
          headers: {'Authorization': 'Bearer $token'},
        ),
      );
      expect(pullRes.statusCode, equals(200));
      final pullBody =
          jsonDecode(await pullRes.readAsString()) as Map<String, dynamic>;
      final pulled = (pullBody['entities']['recurring_bills'] as List).first
          as Map<String, dynamic>;
      expect(pulled['notes'], isNull);
      expect(pulled['version'], equals(2));
    });

    test(
        'FIN-04A Finding 1 contract parity: SyncService batch rollback excludes conflicting entityId from rolled_back and sequential same-entity updates commit cleanly',
        () async {
      final wsId = uuid.v4();
      final p1 = uuid.v4();
      final billA = uuid.v4();
      final billB = uuid.v4();

      final app = ServerApp.create();
      final token = app.jwtService
          .generateTokenPair(
            JwtUserClaims(
              userId: 'contract-rollback-tester',
              email: 'rollback@udharbook.app',
              workspaces: {wsId: 'owner'},
            ),
          )
          .accessToken;

      Future<Map<String, dynamic>> push(List<Map<String, dynamic>> changes) async {
        final res = await app.handler(
          Request(
            'POST',
            Uri.parse('http://localhost/api/v1/workspaces/$wsId/sync/push'),
            body: jsonEncode({'changes': changes}),
            headers: {
              'Authorization': 'Bearer $token',
              'content-type': 'application/json',
            },
          ),
        );
        expect(res.statusCode, equals(200));
        return jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      }

      Map<String, dynamic> billPayload(String id, String title, int totalPaisa) => {
            'id': id,
            'workspace_id': wsId,
            'title': title,
            'category': 'rent',
            'total_paisa': totalPaisa,
            'currency_code': 'PKR',
            'frequency': 'monthly',
            'due_day': 5,
            'next_due_date': '2026-12-05',
            'members': [
              {'person_id': p1, 'share_paisa': totalPaisa, 'is_paid': false},
            ],
          };

      // Seed billA at v2 on server
      await push([
        {
          'entity_type': 'recurring_bill',
          'entity_id': billA,
          'action': 'upsert',
          'client_version': 1,
          'data': billPayload(billA, 'A v1', 100000),
        },
      ]);
      await push([
        {
          'entity_type': 'recurring_bill',
          'entity_id': billA,
          'action': 'upsert',
          'client_version': 1,
          'data': billPayload(billA, 'A v2', 200000),
        },
      ]);

      // Batch [billB (valid create), billA (stale financial server_wins)]
      final mixedConflict = await push([
        {
          'entity_type': 'recurring_bill',
          'entity_id': billB,
          'action': 'upsert',
          'client_version': 1,
          'data': billPayload(billB, 'B v1', 50000),
        },
        {
          'entity_type': 'recurring_bill',
          'entity_id': billA,
          'action': 'upsert',
          'client_version': 1,
          'data': billPayload(billA, 'A stale', 150000),
        },
      ]);
      expect(mixedConflict['accepted'], isEmpty);
      expect(mixedConflict['conflicts'].length, equals(1));
      expect(mixedConflict['conflicts'].first['entity_id'], equals(billA));
      expect(mixedConflict['conflicts'].first['resolution'], equals('server_wins'));
      // Real server puts billB in rolled_back and NEVER puts billA (conflicting entityId) in rolled_back
      expect(mixedConflict['rolled_back'], equals([billB]));

      // Single-item conflict batch returns empty rolled_back: []
      final singleConflict = await push([
        {
          'entity_type': 'recurring_bill',
          'entity_id': billA,
          'action': 'upsert',
          'client_version': 1,
          'data': billPayload(billA, 'A stale again', 150000),
        },
      ]);
      expect(singleConflict['conflicts'].length, equals(1));
      expect(singleConflict['rolled_back'], isEmpty);

      // Entity-serialized sequential pushes for billB (create -> update -> delete) succeed cleanly
      final r1 = await push([
        {
          'entity_type': 'recurring_bill',
          'entity_id': billB,
          'action': 'upsert',
          'client_version': 1,
          'data': billPayload(billB, 'B v1', 50000),
        },
      ]);
      expect(r1['accepted'].first['new_version'], equals(1));

      final r2 = await push([
        {
          'entity_type': 'recurring_bill',
          'entity_id': billB,
          'action': 'upsert',
          'client_version': 1,
          'data': billPayload(billB, 'B v2', 75000),
        },
      ]);
      expect(r2['accepted'].first['new_version'], equals(2));

      final r3 = await push([
        {
          'entity_type': 'recurring_bill',
          'entity_id': billB,
          'action': 'delete',
          'client_version': 2,
          'data': {'id': billB, 'is_deleted': true},
        },
      ]);
      expect(r3['accepted'].first['new_version'], equals(3));
    });
  });
}
