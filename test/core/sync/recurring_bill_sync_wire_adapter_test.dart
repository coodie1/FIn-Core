import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/sync/recurring_bill_sync_wire_adapter.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';
import 'package:uuid/uuid.dart';

void main() {
  const uuid = Uuid();

  group('Outbound: Local RecurringBill to Backend Wire Payload', () {
    test(
        'converts valid RecurringBill and members to snake_case wire format with integer paisa',
        () {
      final billId = uuid.v4();
      final wsId = uuid.v4();
      final person1 = uuid.v4();
      final person2 = uuid.v4();
      final due = DateTime.utc(2026, 12, 5);
      final created = DateTime.utc(2026, 11, 20, 9, 15, 0);
      final paidDate = DateTime.utc(2026, 11, 21, 14, 0, 0);

      final bill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'Apartment 402 Monthly Rent',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(4500033), // 45,000.33 PKR
        frequency: RecurringFrequency.monthly,
        dueDay: 5,
        nextDueDate: due,
        notes: 'Payable to landlord via Raast',
        createdAt: created,
        version: 3,
        members: [
          RecurringBillMember(
            personId: person1,
            shareAmount: Money.fromPaisa(2250017),
            isPaid: true,
            paidDate: paidDate,
            paymentMethod: PaymentMethod.bankTransfer,
            referenceNote: 'Raast #9921',
          ),
          RecurringBillMember(
            personId: person2,
            shareAmount: Money.fromPaisa(2250016),
            isPaid: false,
            referenceNote: 'Pending salary day',
          ),
        ],
      );

      final wire = RecurringBillSyncWireAdapter.localToWire(bill);

      expect(wire['id'], equals(billId));
      expect(wire['workspace_id'], equals(wsId));
      expect(wire['title'], equals('Apartment 402 Monthly Rent'));
      expect(wire['category'], equals('rent'));
      expect(wire['total_paisa'], equals(4500033));
      expect(wire['total_paisa'], isA<int>());
      expect(wire['currency_code'], equals('PKR'));
      expect(wire['frequency'], equals('monthly'));
      expect(wire['due_day'], equals(5));
      expect(wire['next_due_date'], equals('2026-12-05'));
      expect(wire['created_at'], equals('2026-11-20T09:15:00.000Z'));
      expect(wire['notes'], equals('Payable to landlord via Raast'));
      expect(wire['version'], equals(3));

      final members = wire['members'] as List<Map<String, dynamic>>;
      expect(members.length, equals(2));

      expect(members[0]['person_id'], equals(person1));
      expect(members[0]['share_paisa'], equals(2250017));
      expect(members[0]['share_paisa'], isA<int>());
      expect(members[0]['currency_code'], equals('PKR'));
      expect(members[0]['is_paid'], isTrue);
      expect(members[0]['paid_date'], equals('2026-11-21T14:00:00.000Z'));
      expect(members[0]['payment_method'], equals('bankTransfer'));
      expect(members[0]['reference_note'], equals('Raast #9921'));

      expect(members[1]['person_id'], equals(person2));
      expect(members[1]['share_paisa'], equals(2250016));
      expect(members[1]['is_paid'], isFalse);
      expect(members[1].containsKey('paid_date'), isFalse);
      expect(members[1].containsKey('payment_method'), isFalse);
      expect(members[1]['reference_note'], equals('Pending salary day'));
    });

    test('preserves max integer paisa bounds without floating-point loss', () {
      final bill = RecurringBill(
        id: uuid.v4(),
        workspaceId: uuid.v4(),
        title: 'Commercial Lease',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(RecurringBillSyncWireAdapter.maxAmountPaisa),
        dueDay: 1,
        members: [
          RecurringBillMember(
            personId: uuid.v4(),
            shareAmount:
                Money.fromPaisa(RecurringBillSyncWireAdapter.maxAmountPaisa),
          ),
        ],
      );

      final wire = RecurringBillSyncWireAdapter.localToWire(bill);
      expect(wire['total_paisa'], equals(99999999999));
      expect(wire['total_paisa'], isA<int>());
    });

    test('uses fallbackWorkspaceId when workspaceId is null, throws if absent',
        () {
      final bill = RecurringBill(
        id: uuid.v4(),
        workspaceId: null,
        title: 'Shared Water',
        category: RecurringCategory.water,
        totalAmount: Money.fromRupees(500),
        dueDay: 10,
        members: const [],
      );

      final fallbackWs = uuid.v4();
      final wire = RecurringBillSyncWireAdapter.localToWire(
        bill,
        fallbackWorkspaceId: fallbackWs,
      );
      expect(wire['workspace_id'], equals(fallbackWs));

      expect(
        () => RecurringBillSyncWireAdapter.localToWire(bill),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('Outbound: normalizeOutbound Idempotency & Legacy Snapshots', () {
    test('normalizes local Hive snapshot JSON to wire format idempotently', () {
      final billId = uuid.v4();
      final wsId = uuid.v4();
      final p1 = uuid.v4();

      final localSnapshot = {
        'schemaVersion': 1,
        'id': billId,
        'workspaceId': wsId,
        'title': 'StormFiber Internet',
        'category': 'internet',
        'totalAmount': {
          'amountInPaisa': 390050,
          'currencyCode': 'PKR',
          'schemaVersion': 1,
        },
        'frequency': 'biweekly',
        'dueDay': 15,
        'nextDueDate': '2026-12-15T00:00:00.000Z',
        'notes': 'Account #SF-994821',
        'createdAt': '2026-11-01T10:00:00.000Z',
        'version': 2,
        'members': [
          {
            'personId': p1,
            'shareAmount': {
              'amountInPaisa': 390050,
              'currencyCode': 'PKR',
              'schemaVersion': 1,
            },
            'isPaid': true,
            'paidDate': '2026-11-10T08:30:00.000Z',
            'paymentMethod': 'mobileWallet',
            'referenceNote': 'Easypaisa',
          },
        ],
      };

      final wire1 =
          RecurringBillSyncWireAdapter.normalizeOutbound(localSnapshot);
      final wire2 = RecurringBillSyncWireAdapter.normalizeOutbound(wire1);

      expect(wire1['id'], equals(billId));
      expect(wire1['workspace_id'], equals(wsId));
      expect(wire1['total_paisa'], equals(390050));
      expect(wire1['total_paisa'], isA<int>());
      expect(wire1['frequency'], equals('biweekly'));
      expect(wire1['due_day'], equals(15));
      expect(wire1['next_due_date'], equals('2026-12-15'));
      expect(wire1['created_at'], equals('2026-11-01T10:00:00.000Z'));
      expect(wire1['notes'], equals('Account #SF-994821'));
      expect(wire1['version'], equals(2));
      expect(wire1['members'].first['person_id'], equals(p1));
      expect(wire1['members'].first['share_paisa'], equals(390050));
      expect(wire1['members'].first['is_paid'], isTrue);
      expect(wire1['members'].first['payment_method'], equals('mobileWallet'));

      // Idempotent double normalization
      expect(wire2, equals(wire1));
    });

    test('preserves soft-delete tombstone payloads unchanged', () {
      final del = RecurringBillSyncWireAdapter.normalizeOutbound(
        {'id': 'bill-del', 'action': 'delete', 'is_deleted': true},
      );
      expect(del, equals({'id': 'bill-del', 'is_deleted': true}));
    });
  });

  group('Inbound: Server Wire & Legacy Normalization + Roundtrip', () {
    test('wireToLocal converts Postgres DATE & space timestamps accurately', () {
      final billId = uuid.v4();
      final wsId = uuid.v4();
      final p1 = uuid.v4();

      final wire = {
        'id': billId,
        'workspace_id': wsId,
        'title': 'K-Electric Utility',
        'category': 'electricity',
        'total_paisa': 1250075,
        'currency_code': 'PKR',
        'frequency': 'monthly',
        'due_day': 22,
        'next_due_date': '2026-12-22', // Bare SQL DATE format
        'notes': null,
        'created_at': '2026-11-05 11:20:30.000Z', // Postgres DateTime.toString()
        'version': 4,
        'server_version': 99,
        'members': [
          {
            'person_id': p1,
            'share_paisa': 1250075,
            'currency_code': 'PKR',
            'is_paid': true,
            'paid_date': '2026-11-18 16:45:00.000Z',
            'payment_method': 'cash',
            'reference_note': 'Cash in hand',
          },
        ],
      };

      final bill = RecurringBillSyncWireAdapter.wireToLocal(wire);

      expect(bill.id, equals(billId));
      expect(bill.workspaceId, equals(wsId));
      expect(bill.title, equals('K-Electric Utility'));
      expect(bill.category, equals(RecurringCategory.electricity));
      expect(bill.totalAmount.paisa, equals(1250075));
      expect(bill.frequency, equals(RecurringFrequency.monthly));
      expect(bill.dueDay, equals(22));
      // Calendar date 2026-12-22 must NOT shift backward in non-UTC timezones
      expect(bill.nextDueDate.isUtc, isTrue);
      expect(bill.nextDueDate.year, equals(2026));
      expect(bill.nextDueDate.month, equals(12));
      expect(bill.nextDueDate.day, equals(22));
      expect(bill.createdAt, equals(DateTime.utc(2026, 11, 5, 11, 20, 30)));
      expect(bill.version, equals(4));
      expect(bill.syncedVersion, equals(4));
      expect(bill.members.length, equals(1));
      expect(bill.members.first.personId, equals(p1));
      expect(bill.members.first.shareAmount.paisa, equals(1250075));
      expect(bill.members.first.isPaid, isTrue);
      expect(bill.members.first.paidDate,
          equals(DateTime.utc(2026, 11, 18, 16, 45, 0)));
      expect(bill.members.first.paymentMethod, equals(PaymentMethod.cash));
      expect(bill.members.first.referenceNote, equals('Cash in hand'));
    });

    test('full domain -> wire -> local -> wire roundtrip is lossless', () {
      final original = RecurringBill(
        id: uuid.v4(),
        workspaceId: uuid.v4(),
        title: 'Sui Gas Bill',
        category: RecurringCategory.gas,
        totalAmount: Money.fromPaisa(845099),
        frequency: RecurringFrequency.weekly,
        dueDay: 12,
        nextDueDate: DateTime.utc(2026, 12, 12),
        notes: 'Winter tariff',
        createdAt: DateTime.utc(2026, 11, 1, 6, 0, 0),
        version: 2,
        members: [
          RecurringBillMember(
            personId: uuid.v4(),
            shareAmount: Money.fromPaisa(422550),
            isPaid: true,
            paidDate: DateTime.utc(2026, 11, 2, 12, 30, 0),
            paymentMethod: PaymentMethod.card,
            referenceNote: 'Paid early',
          ),
          RecurringBillMember(
            personId: uuid.v4(),
            shareAmount: Money.fromPaisa(422549),
            isPaid: false,
          ),
        ],
      );

      final wire1 = RecurringBillSyncWireAdapter.localToWire(original);
      final restored = RecurringBillSyncWireAdapter.wireToLocal(wire1);
      final wire2 = RecurringBillSyncWireAdapter.localToWire(restored);

      expect(restored.id, equals(original.id));
      expect(restored.workspaceId, equals(original.workspaceId));
      expect(restored.title, equals(original.title));
      expect(restored.category, equals(original.category));
      expect(restored.totalAmount.paisa, equals(original.totalAmount.paisa));
      expect(restored.frequency, equals(original.frequency));
      expect(restored.dueDay, equals(original.dueDay));
      expect(restored.nextDueDate, equals(original.nextDueDate));
      expect(restored.createdAt, equals(original.createdAt));
      expect(restored.notes, equals(original.notes));
      expect(restored.version, equals(original.version));
      expect(restored.members.length, equals(2));
      expect(restored.members[0].shareAmount.paisa, equals(422550));
      expect(restored.members[1].shareAmount.paisa, equals(422549));
      expect(wire2, equals(wire1));
    });

    test('handles legacy local camelCase payload and canonical local payload cleanly',
        () {
      final legacyLocal = {
        // Missing schemaVersion, frequency, createdAt (pre-schema legacy format)
        'id': uuid.v4(),
        'workspaceId': uuid.v4(),
        'title': 'Legacy Cleaning Fee',
        'category': 'cleaning',
        'totalAmount': 250000, // legacy integer paisa
        'dueDay': 1,
        'nextDueDate': '2026-12-01T00:00:00.000Z',
        'members': [
          {
            'personId': uuid.v4(),
            'shareAmount': 250000,
            'isPaid': false,
          },
        ],
      };

      expect(RecurringBillSyncWireAdapter.isWirePayload(legacyLocal), isFalse);
      final upgraded = RecurringBillSyncWireAdapter.wireToLocal(legacyLocal);
      expect(upgraded.title, equals('Legacy Cleaning Fee'));
      expect(upgraded.frequency, equals(RecurringFrequency.monthly));
      expect(upgraded.totalAmount.paisa, equals(250000));
      expect(upgraded.members.single.shareAmount.paisa, equals(250000));

      // Canonical local JSON does not double-convert
      final canonical = upgraded.toJson();
      expect(RecurringBillSyncWireAdapter.isLocalPayload(canonical), isTrue);
      final roundtripJson =
          RecurringBillSyncWireAdapter.wireToLocalJson(canonical);
      expect(roundtripJson, equals(canonical));
    });

    test('rejects malformed wire payloads cleanly without throwing in try* API',
        () {
      final base = {
        'id': uuid.v4(),
        'workspace_id': uuid.v4(),
        'title': 'Valid Title',
        'category': 'rent',
        'total_paisa': 10000,
        'frequency': 'monthly',
        'due_day': 5,
        'next_due_date': '2026-12-05',
      };

      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal({...base, 'total_paisa': 0}),
        isNull,
      );
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal(
            {...base, 'total_paisa': 100.5}),
        isNull,
      );
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal({...base, 'due_day': 32}),
        isNull,
      );
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal(
            {...base, 'next_due_date': 'not-a-date'}),
        isNull,
      );
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal(
            {...base, 'category': 'crypto'}),
        isNull,
      );
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal(
            {...base, 'currency_code': 'USD'}),
        isNull,
      );
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal({
          ...base,
          'members': [
            {'person_id': uuid.v4(), 'share_paisa': -10},
          ],
        }),
        isNull,
      );
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal({
          ...base,
          'members': [
            {
              'person_id': uuid.v4(),
              'share_paisa': 5000,
              'payment_method': 'barter',
            },
          ],
        }),
        isNull,
      );
    });
  });

  group('HiveRecurringBillRepository Pull Normalization & Resilience', () {
    late Box<String> fakeBox;

    setUp(() {
      fakeBox = _FakeBox<String>();
    });

    test(
        'applyPulledEntities normalizes wire payloads, removes deletes, preserves workspace filtering, and reports corruption without crashing',
        () async {
      final billId1 = uuid.v4();
      final billId2 = uuid.v4();
      final corruptId = uuid.v4();
      final wsA = uuid.v4();
      final wsB = uuid.v4();
      final p1 = uuid.v4();

      // Pre-existing record that will be deleted by pull tombstone
      final existingBill = RecurringBill(
        id: billId2,
        workspaceId: wsB,
        title: 'Old Water Bill',
        category: RecurringCategory.water,
        totalAmount: Money.fromRupees(800),
        dueDay: 3,
        members: const [],
      );
      await fakeBox.put(billId2, jsonEncode(existingBill.toJson()));

      final reportedErrors = <String>[];
      await HiveRecurringBillRepository.applyPulledEntities(
        fakeBox,
        [
          {
            'id': billId1,
            'workspace_id': wsA,
            'title': 'Pulled Flat Rent',
            'category': 'rent',
            'total_paisa': 4500000,
            'currency_code': 'PKR',
            'frequency': 'monthly',
            'due_day': 5,
            'next_due_date': '2026-12-05',
            'version': 3,
            'server_version': 44,
            'members': [
              {
                'person_id': p1,
                'share_paisa': 4500000,
                'currency_code': 'PKR',
                'is_paid': true,
                'paid_date': '2026-12-01T10:00:00Z',
                'payment_method': 'bankTransfer',
              }
            ],
          },
          {
            'id': billId2,
            'is_deleted': true,
          },
          {
            'id': corruptId,
            'workspace_id': wsA,
            'title': '',
            'total_paisa': -50,
          },
        ],
        onCorruptRecord: (id, err, _) => reportedErrors.add('$id:$err'),
      );

      // Corrupt entry was reported and NOT written
      expect(reportedErrors.length, equals(1));
      expect(reportedErrors.first, contains(corruptId));
      expect(fakeBox.get(corruptId), isNull);

      // Tombstoned entry deleted
      expect(fakeBox.get(billId2), isNull);

      // Pulled bill normalized to canonical local schemaVersion:1 JSON
      final storedDecoded =
          jsonDecode(fakeBox.get(billId1)!) as Map<String, dynamic>;
      expect(storedDecoded['schemaVersion'], equals(1));
      expect(storedDecoded['version'], equals(3));
      expect(storedDecoded['syncedVersion'], equals(3));
      expect(
        (storedDecoded['totalAmount'] as Map)['amountInPaisa'],
        equals(4500000),
      );

      // Inject another corrupt raw entry directly into box and verify getAll/getById report it safely
      await fakeBox.put('manual-corrupt', '{"bad":"json"}');
      final readErrors = <String>[];
      final repo = HiveRecurringBillRepository(
        fakeBox,
        onCorruptRecord: (id, err, _) => readErrors.add('$id:$err'),
      );

      final wsABills = await repo.getAll(workspaceId: wsA);
      expect(wsABills.length, equals(1));
      expect(wsABills.single.id, equals(billId1));
      expect(wsABills.single.members.single.isPaid, isTrue);
      expect(readErrors.length, equals(1));
      expect(readErrors.first, contains('manual-corrupt'));

      final wsBBills = await repo.getAll(workspaceId: wsB);
      expect(wsBBills, isEmpty);

      final missingCorrupt = await repo.getById('manual-corrupt');
      expect(missingCorrupt, isNull);
    });

    test('applyAcceptedVersions updates stored version and syncedVersion',
        () async {
      final repo = HiveRecurringBillRepository(fakeBox);
      final bill = RecurringBill(
        id: uuid.v4(),
        workspaceId: uuid.v4(),
        title: 'Fiber Net',
        category: RecurringCategory.internet,
        totalAmount: Money.fromRupees(4000),
        dueDay: 15,
        members: [
          RecurringBillMember(
            personId: uuid.v4(),
            shareAmount: Money.fromRupees(4000),
          ),
        ],
      );
      await repo.save(bill);

      await HiveRecurringBillRepository.applyAcceptedVersions(
        fakeBox,
        [
          {
            'entity_id': bill.id,
            'entity_type': 'recurring_bill',
            'new_version': 4,
            'server_version': 18,
          },
        ],
      );

      final updated = await repo.getById(bill.id);
      expect(updated, isNotNull);
      expect(updated!.version, equals(4));
      expect(updated.syncedVersion, equals(4));
    });

    test(
        'FIN-04A #4: nextDueDate calendar date survives PKT (+05:00) local midnight, wire roundtrip, and legacy UTC-shifted values',
        () async {
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      // Create a bill with a non-UTC midnight DateTime(2026, 12, 5).
      final bill = RecurringBill(
        id: billId,
        workspaceId: wsId,
        title: 'PKT Internet Bill',
        category: RecurringCategory.internet,
        totalAmount: Money.fromPaisa(350000),
        dueDay: 5,
        nextDueDate: DateTime(2026, 12, 5),
        frequency: RecurringFrequency.monthly,
        createdAt: DateTime.utc(2026, 11, 20),
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(350000),
          ),
        ],
      );

      // Domain model normalizes calendar date to UTC midnight on Dec 5 (never Dec 4).
      expect(bill.nextDueDate, equals(DateTime.utc(2026, 12, 5)));

      // Outbound wire format emits unambiguous YYYY-MM-DD date string.
      final wire = RecurringBillSyncWireAdapter.localToWire(bill);
      expect(wire['next_due_date'], equals('2026-12-05'));

      final normalized =
          RecurringBillSyncWireAdapter.normalizeOutbound(bill.toJson());
      expect(normalized['next_due_date'], equals('2026-12-05'));

      // Inbound wireToLocal handles YYYY-MM-DD and explicit +05:00 offset timestamps
      // deterministically regardless of host timezone.
      final fromDateOnly = RecurringBillSyncWireAdapter.wireToLocal({
        ...wire,
        'next_due_date': '2026-12-05',
      });
      expect(
        fromDateOnly.nextDueDate,
        equals(DateTime.utc(2026, 12, 5)),
      );

      final fromPktIso = RecurringBillSyncWireAdapter.wireToLocal({
        ...wire,
        'next_due_date': '2026-12-05T00:00:00+05:00',
      });
      expect(
        fromPktIso.nextDueDate,
        equals(DateTime.utc(2026, 12, 5)),
      );

      final fromPktMillisIso = RecurringBillSyncWireAdapter.wireToLocal({
        ...wire,
        'next_due_date': '2026-12-05T00:00:00.000+05:00',
      });
      expect(
        fromPktMillisIso.nextDueDate,
        equals(DateTime.utc(2026, 12, 5)),
      );

      // Verify legacy UTC-shifted PKT local-midnight recovery deterministically under
      // explicit UTC+05:00 (TZ=PKT-5) and UTC (TZ=UTC), independent of runner timezone.
      final pktProbe = await _runTimezoneCalendarProbe(
        tz: 'PKT-5',
        wsId: wsId,
        billId: billId,
        personId: p1,
      );
      expect(pktProbe['offsetMinutes'], equals(300));
      expect(pktProbe['modelIso'], equals('2026-12-05T00:00:00.000Z'));
      expect(pktProbe['wireDate'], equals('2026-12-05'));
      expect(pktProbe['normalizedDate'], equals('2026-12-05'));
      expect(pktProbe['fromExplicitPktIso'], equals('2026-12-05T00:00:00.000Z'));
      expect(pktProbe['fromLegacyUtcShift'], equals('2026-12-05T00:00:00.000Z'));
      expect(
        pktProbe['fromLegacyUtcShiftLocalJson'],
        equals('2026-12-05T00:00:00.000Z'),
      );
      expect(
        pktProbe['fromEveningUtcNonMidnight'],
        equals('2026-12-04T00:00:00.000Z'),
      );

      final utcProbe = await _runTimezoneCalendarProbe(
        tz: 'UTC',
        wsId: wsId,
        billId: billId,
        personId: p1,
      );
      expect(utcProbe['offsetMinutes'], equals(0));
      expect(utcProbe['modelIso'], equals('2026-12-05T00:00:00.000Z'));
      expect(utcProbe['wireDate'], equals('2026-12-05'));
      expect(utcProbe['normalizedDate'], equals('2026-12-05'));
      expect(utcProbe['fromExplicitPktIso'], equals('2026-12-05T00:00:00.000Z'));
      expect(utcProbe['fromLegacyUtcShift'], equals('2026-12-04T00:00:00.000Z'));
      expect(
        utcProbe['fromEveningUtcNonMidnight'],
        equals('2026-12-04T00:00:00.000Z'),
      );

      // Negative offset midnight and UTC midnight preserve calendar day cleanly
      final fromNegativeOffset = RecurringBillSyncWireAdapter.wireToLocal({
        ...wire,
        'next_due_date': '2026-12-05T00:00:00-05:00',
      });
      expect(fromNegativeOffset.nextDueDate, equals(DateTime.utc(2026, 12, 5)));

      final fromUtcMidnight = RecurringBillSyncWireAdapter.wireToLocal({
        ...wire,
        'next_due_date': '2026-12-05T00:00:00.000Z',
      });
      expect(fromUtcMidnight.nextDueDate, equals(DateTime.utc(2026, 12, 5)));

      // Repeated serialization/deserialization keeps nextDueDate invariant
      final json1 = fromNegativeOffset.toJson();
      final decoded1 = RecurringBill.fromJson(json1);
      final json2 = decoded1.toJson();
      final decoded2 = RecurringBill.fromJson(json2);
      expect(decoded2.nextDueDate, equals(DateTime.utc(2026, 12, 5)));
    });

    test(
        'FIN-04A Finding 5: legacy local Hive schemaVersion:1 record recovers UTC-shifted local midnight without shifting normal timestamps',
        () async {
      final wsId = uuid.v4();
      final billId = uuid.v4();
      final p1 = uuid.v4();

      // Calculate exact pre-fix UTC representation of local midnight 2026-12-05 on this host,
      // plus explicit bare, positive/negative offsets, and non-midnight timestamps.
      final preFixLocalMidnightUtcIso = DateTime(2026, 12, 5).toUtc().toIso8601String();
      final legacyHiveJson = <String, dynamic>{
        'schemaVersion': 1,
        'id': billId,
        'workspaceId': wsId,
        'title': 'Legacy Hive Rent',
        'category': 'rent',
        'totalAmount': {
          'amountInPaisa': 3000000,
          'currencyCode': 'PKR',
          'schemaVersion': 1,
        },
        'frequency': 'monthly',
        'dueDay': 5,
        'nextDueDate': preFixLocalMidnightUtcIso,
        'notes': null,
        'members': [
          {
            'personId': p1,
            'shareAmount': {
              'amountInPaisa': 3000000,
              'currencyCode': 'PKR',
              'schemaVersion': 1,
            },
            'isPaid': false,
          },
        ],
        'createdAt': '2026-11-20T00:00:00.000Z',
        'isDemo': false,
        'version': 1,
      };

      // Local Hive read via repository and direct fromJson recover exact Dec 5
      await fakeBox.put(billId, jsonEncode(legacyHiveJson));
      final repo = HiveRecurringBillRepository(fakeBox);
      final readFromHive = await repo.getById(billId);
      expect(readFromHive, isNotNull);
      expect(readFromHive!.nextDueDate, equals(DateTime.utc(2026, 12, 5)));
      expect(
        RecurringBillSyncWireAdapter.wireToLocal(legacyHiveJson).nextDueDate,
        equals(DateTime.utc(2026, 12, 5)),
      );

      // Normal non-midnight UTC timestamps are NOT shifted blindly
      final normalTimestampLocal = RecurringBill.fromJson({
        ...legacyHiveJson,
        'nextDueDate': '2026-12-05T14:30:00.000Z',
      });
      expect(normalTimestampLocal.nextDueDate, equals(DateTime.utc(2026, 12, 5)));

      // Explicit offset midnight strings in local storage also preserve Dec 5
      for (final dateStr in const [
        '2026-12-05',
        '2026-12-05T00:00:00.000Z',
        '2026-12-05T00:00:00+05:00',
        '2026-12-05T00:00:00-05:00',
      ]) {
        final parsed = RecurringBill.fromJson({
          ...legacyHiveJson,
          'nextDueDate': dateStr,
        });
        expect(parsed.nextDueDate, equals(DateTime.utc(2026, 12, 5)), reason: dateStr);
      }
    });

    test(
        'FIN-04A Finding 4: cleared notes emit explicit null and duplicate person_id / invalid member currency are rejected',
        () {
      final wsId = uuid.v4();
      final p1 = uuid.v4();

      final clearedBill = RecurringBill(
        id: uuid.v4(),
        workspaceId: wsId,
        title: 'Cleared Notes Bill',
        category: RecurringCategory.internet,
        totalAmount: Money.fromPaisa(150000),
        dueDay: 10,
        nextDueDate: DateTime.utc(2026, 12, 10),
        notes: '   ',
        members: [
          RecurringBillMember(
            personId: p1,
            shareAmount: Money.fromPaisa(150000),
          ),
        ],
      );

      final wireCleared = RecurringBillSyncWireAdapter.localToWire(clearedBill);
      expect(wireCleared.containsKey('notes'), isTrue);
      expect(wireCleared['notes'], isNull);

      final normalizedOmitted = RecurringBillSyncWireAdapter.normalizeOutbound({
        'id': clearedBill.id,
        'workspaceId': wsId,
        'title': 'Cleared Notes Bill',
        'category': 'internet',
        'totalAmount': {'amountInPaisa': 150000, 'currencyCode': 'PKR', 'schemaVersion': 1},
        'dueDay': 10,
        'nextDueDate': '2026-12-10',
        'members': [],
      });
      expect(normalizedOmitted.containsKey('notes'), isTrue);
      expect(normalizedOmitted['notes'], isNull);

      // Duplicate person_id rejected by localToWire and wireToLocal
      final dupBill = RecurringBill(
        id: uuid.v4(),
        workspaceId: wsId,
        title: 'Duplicate Member Bill',
        category: RecurringCategory.rent,
        totalAmount: Money.fromPaisa(200000),
        dueDay: 5,
        members: [
          RecurringBillMember(personId: p1, shareAmount: Money.fromPaisa(100000)),
          RecurringBillMember(
            personId: p1.toUpperCase(),
            shareAmount: Money.fromPaisa(100000),
          ),
        ],
      );
      expect(
        () => RecurringBillSyncWireAdapter.localToWire(dupBill),
        throwsA(isA<FormatException>()),
      );
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal({
          'id': uuid.v4(),
          'workspace_id': wsId,
          'title': 'Wire Dup',
          'category': 'rent',
          'total_paisa': 200000,
          'currency_code': 'PKR',
          'frequency': 'monthly',
          'due_day': 5,
          'next_due_date': '2026-12-05',
          'members': [
            {'person_id': p1, 'share_paisa': 100000, 'currency_code': 'PKR'},
            {'person_id': p1, 'share_paisa': 100000, 'currency_code': 'PKR'},
          ],
        }),
        isNull,
      );

      // Non-string member currency_code rejected cleanly by wireToLocal
      expect(
        RecurringBillSyncWireAdapter.tryWireToLocal({
          'id': uuid.v4(),
          'workspace_id': wsId,
          'title': 'Bad Currency',
          'category': 'rent',
          'total_paisa': 100000,
          'currency_code': 'PKR',
          'frequency': 'monthly',
          'due_day': 5,
          'next_due_date': '2026-12-05',
          'members': [
            {'person_id': p1, 'share_paisa': 100000, 'currency_code': 999},
          ],
        }),
        isNull,
      );
    });
  });
}

class _FakeBox<T> implements Box<T> {
  final Map<dynamic, T> _storage = {};

  @override
  Iterable<dynamic> get keys => _storage.keys;

  @override
  Iterable<T> get values => _storage.values;

  @override
  T? get(dynamic key, {T? defaultValue}) => _storage[key] ?? defaultValue;

  @override
  Future<void> put(dynamic key, T value) async {
    _storage[key] = value;
  }

  @override
  Future<void> delete(dynamic key) async {
    _storage.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<Map<String, dynamic>> _runTimezoneCalendarProbe({
  required String tz,
  required String wsId,
  required String billId,
  required String personId,
}) async {
  final tempDir = Directory.systemTemp.createTempSync('udharbook_tz_probe_');
  try {
    final scriptFile = File('${tempDir.path}/probe.dart');
    scriptFile.writeAsStringSync(r'''
import 'dart:convert';
import 'dart:io';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/sync/recurring_bill_sync_wire_adapter.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';

void main(List<String> args) {
  final wsId = args[0];
  final billId = args[1];
  final personId = args[2];
  final localMidnight = DateTime(2026, 12, 5);
  final bill = RecurringBill(
    id: billId,
    workspaceId: wsId,
    title: 'PKT Internet Bill',
    category: RecurringCategory.internet,
    totalAmount: Money.fromPaisa(350000),
    dueDay: 5,
    nextDueDate: localMidnight,
    frequency: RecurringFrequency.monthly,
    createdAt: DateTime.utc(2026, 11, 20),
    members: [
      RecurringBillMember(
        personId: personId,
        shareAmount: Money.fromPaisa(350000),
      ),
    ],
  );
  final wire = RecurringBillSyncWireAdapter.localToWire(bill);
  final normalized = RecurringBillSyncWireAdapter.normalizeOutbound(bill.toJson());
  final fromExplicitPktIso = RecurringBillSyncWireAdapter.wireToLocal({
    ...wire,
    'next_due_date': '2026-12-05T00:00:00+05:00',
  });
  final fromLegacyUtcShift = RecurringBillSyncWireAdapter.wireToLocal({
    ...wire,
    'next_due_date': '2026-12-04T19:00:00.000Z',
  });
  final fromLegacyUtcShiftLocalJson = RecurringBill.fromJson({
    ...bill.toJson(),
    'nextDueDate': '2026-12-04T19:00:00.000Z',
  });
  final fromEveningUtcNonMidnight = RecurringBillSyncWireAdapter.wireToLocal({
    ...wire,
    'next_due_date': '2026-12-04T19:30:00.000Z',
  });

  stdout.writeln(jsonEncode({
    'offsetMinutes': localMidnight.timeZoneOffset.inMinutes,
    'modelIso': bill.nextDueDate.toIso8601String(),
    'wireDate': wire['next_due_date'],
    'normalizedDate': normalized['next_due_date'],
    'fromExplicitPktIso': fromExplicitPktIso.nextDueDate.toIso8601String(),
    'fromLegacyUtcShift': fromLegacyUtcShift.nextDueDate.toIso8601String(),
    'fromLegacyUtcShiftLocalJson':
        fromLegacyUtcShiftLocalJson.nextDueDate.toIso8601String(),
    'fromEveningUtcNonMidnight':
        fromEveningUtcNonMidnight.nextDueDate.toIso8601String(),
  }));
}
''');
    final packageConfigPath =
        File('${Directory.current.path}/.dart_tool/package_config.json')
            .absolute
            .path;
    final result = await Process.run(
      'dart',
      ['--packages=$packageConfigPath', scriptFile.path, wsId, billId, personId],
      environment: {'TZ': tz},
      runInShell: Platform.isWindows,
    );
    if (result.exitCode != 0) {
      throw StateError(
        'TZ=$tz calendar probe failed (exit ${result.exitCode}): '
        '${result.stderr}\n${result.stdout}',
      );
    }
    final output = (result.stdout as String).trim();
    return Map<String, dynamic>.from(jsonDecode(output) as Map);
  } finally {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}
