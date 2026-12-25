import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/core/sync/transaction_sync_wire_adapter.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';
import 'package:uuid/uuid.dart';

void main() {
  const uuid = Uuid();

  group('Outbound: Local LedgerTransaction to Backend Wire Payload', () {
    test('converts valid transaction to backend wire format with integer paisa and snake_case', () {
      final txnId = uuid.v4();
      final wsId = uuid.v4();
      final person1 = uuid.v4();
      final person2 = uuid.v4();
      final relatedId = uuid.v4();
      final now = DateTime.utc(2026, 10, 24, 14, 30, 0);

      final txn = LedgerTransaction(
        id: txnId,
        workspaceId: wsId,
        type: TransactionType.expense,
        description: 'Office stationery and printer ink',
        amount: Money.fromRupees(1500), // 150,000 paisa
        date: now,
        paymentMethod: PaymentMethod.bankTransfer,
        status: TransactionStatus.confirmed,
        category: 'Office',
        createdBy: 'user-alpha',
        relatedTransactionId: relatedId,
        notes: 'Invoice #4401',
        parties: [
          TransactionParty(
            personId: person1,
            role: PartyRole.payer,
            amount: Money.fromRupees(1500),
          ),
          TransactionParty(
            personId: person2,
            role: PartyRole.recipient,
            amount: Money.fromRupees(1500),
          ),
        ],
      );

      final wire = TransactionSyncWireAdapter.localToWire(txn);

      // Verify wire schema conformance
      expect(wire['id'], equals(txnId));
      expect(wire['workspace_id'], equals(wsId));
      expect(wire['type'], equals('expense'));
      expect(wire['description'], equals('Office stationery and printer ink'));
      expect(wire['amount_paisa'], equals(150000));
      expect(wire['amount_paisa'], isA<int>());
      expect(wire['currency_code'], equals('PKR'));
      expect(wire['date'], equals('2026-10-24T14:30:00.000Z'));
      expect(wire['status'], equals('confirmed'));
      expect(wire['payment_method'], equals('bankTransfer'));
      expect(wire['category'], equals('Office'));
      expect(wire['related_transaction_id'], equals(relatedId));
      expect(wire['notes'], equals('Invoice #4401'));

      // Verify parties wire schema
      final parties = wire['parties'] as List;
      expect(parties.length, equals(2));
      expect(parties[0]['person_id'], equals(person1));
      expect(parties[0]['role'], equals('payer'));
      expect(parties[0]['amount_paisa'], equals(150000));
      expect(parties[0]['amount_paisa'], isA<int>());
      expect(parties[0]['currency_code'], equals('PKR'));

      expect(parties[1]['person_id'], equals(person2));
      expect(parties[1]['role'], equals('recipient'));
      expect(parties[1]['amount_paisa'], equals(150000));
    });

    test('preserves integer paisa without floating point representation', () {
      final txn = LedgerTransaction(
        id: uuid.v4(),
        workspaceId: uuid.v4(),
        type: TransactionType.income,
        description: 'Payment',
        amount: Money.fromPaisa(123456789),
        date: DateTime.utc(2026, 10, 24),
      );

      final wire = TransactionSyncWireAdapter.localToWire(txn);
      expect(wire['amount_paisa'], equals(123456789));
      expect(wire['amount_paisa'], isNot(isA<double>()));
      expect(wire['amount_paisa'], isA<int>());
    });

    test('uses fallback workspace_id when transaction.workspaceId is null', () {
      final fallbackWs = uuid.v4();
      final txn = LedgerTransaction(
        id: uuid.v4(),
        workspaceId: null,
        type: TransactionType.debtGiven,
        description: 'Loan',
        amount: Money.fromRupees(500),
      );

      final wire = TransactionSyncWireAdapter.localToWire(
        txn,
        fallbackWorkspaceId: fallbackWs,
      );
      expect(wire['workspace_id'], equals(fallbackWs));
    });

    test('throws FormatException when workspace_id is absent', () {
      final txn = LedgerTransaction(
        id: uuid.v4(),
        workspaceId: null,
        type: TransactionType.debtGiven,
        description: 'Loan',
        amount: Money.fromRupees(500),
      );

      expect(
        () => TransactionSyncWireAdapter.localToWire(txn),
        throwsA(isA<FormatException>()),
      );
    });

    test('normalizes empty relatedTransactionId to null', () {
      final txn = LedgerTransaction(
        id: uuid.v4(),
        workspaceId: uuid.v4(),
        type: TransactionType.income,
        description: 'Income',
        amount: Money.fromRupees(100),
        relatedTransactionId: '   ',
      );

      final wire = TransactionSyncWireAdapter.localToWire(txn);
      expect(wire.containsKey('related_transaction_id'), isFalse);
    });

    test('handles boundary amounts: maxAmountPaisa and minAmountPaisa', () {
      final wsId = uuid.v4();
      final maxTxn = LedgerTransaction(
        id: uuid.v4(),
        workspaceId: wsId,
        type: TransactionType.income,
        description: 'Max bound',
        amount: Money.fromPaisa(TransactionSyncWireAdapter.maxAmountPaisa),
      );
      final maxWire = TransactionSyncWireAdapter.localToWire(maxTxn);
      expect(maxWire['amount_paisa'], equals(99999999999));

      final minTxn = LedgerTransaction(
        id: uuid.v4(),
        workspaceId: wsId,
        type: TransactionType.adjustment,
        description: 'Min bound',
        amount: Money.fromPaisa(TransactionSyncWireAdapter.minAmountPaisa),
      );
      final minWire = TransactionSyncWireAdapter.localToWire(minTxn);
      expect(minWire['amount_paisa'], equals(-99999999999));
    });
  });

  group('Outbound: Normalization from Local Map and Queue Snapshots', () {
    test('normalizes local Hive snapshot with nested amount map to wire format', () {
      final txnId = uuid.v4();
      final wsId = uuid.v4();
      final personId = uuid.v4();

      final localSnapshot = {
        'schemaVersion': 1,
        'id': txnId,
        'workspaceId': wsId,
        'type': 'expense',
        'description': 'From local queue snapshot',
        'amount': {
          'amountInPaisa': 75000,
          'currencyCode': 'PKR',
          'schemaVersion': 1,
        },
        'date': '2026-10-24T12:00:00.000Z',
        'paymentMethod': 'cash',
        'status': 'confirmed',
        'category': 'Groceries',
        'parties': [
          {
            'personId': personId,
            'role': 'payer',
            'amount': {
              'amountInPaisa': 75000,
              'currencyCode': 'PKR',
              'schemaVersion': 1,
            },
          }
        ],
      };

      final normalized = TransactionSyncWireAdapter.normalizeOutbound(localSnapshot);

      expect(normalized['id'], equals(txnId));
      expect(normalized['workspace_id'], equals(wsId));
      expect(normalized['type'], equals('expense'));
      expect(normalized['description'], equals('From local queue snapshot'));
      expect(normalized['amount_paisa'], equals(75000));
      expect(normalized['amount_paisa'], isA<int>());
      expect(normalized['payment_method'], equals('cash'));
      expect(normalized['category'], equals('Groceries'));
      expect((normalized['parties'] as List).first['person_id'], equals(personId));
      expect((normalized['parties'] as List).first['role'], equals('payer'));
      expect((normalized['parties'] as List).first['amount_paisa'], equals(75000));
    });

    test('preserves soft-delete mutation snapshots', () {
      final deleteOp = {
        'id': 'del-123',
        'action': 'delete',
        'is_deleted': true,
      };

      final normalized = TransactionSyncWireAdapter.normalizeOutbound(deleteOp);
      expect(normalized['id'], equals('del-123'));
      expect(normalized['is_deleted'], isTrue);
    });

    test('passes through and sanitizes already-wire payloads', () {
      final wsId = uuid.v4();
      final wirePayload = {
        'id': uuid.v4(),
        'workspace_id': wsId,
        'type': 'income',
        'description': 'Direct wire format',
        'amount_paisa': 50000,
        'currency_code': 'PKR',
        'date': '2026-10-24T10:00:00.000Z',
        'status': 'confirmed',
      };

      final normalized = TransactionSyncWireAdapter.normalizeOutbound(wirePayload);
      expect(normalized['amount_paisa'], equals(50000));
      expect(normalized['workspace_id'], equals(wsId));
    });
  });

  group('Inbound: Server Wire Payload to Local Domain Entity', () {
    test('converts valid server wire payload to LedgerTransaction', () {
      final txnId = uuid.v4();
      final wsId = uuid.v4();
      final person1 = uuid.v4();
      final dateStr = '2026-10-24T08:15:00.000Z';

      final wire = {
        'id': txnId,
        'workspace_id': wsId,
        'type': 'repaymentReceived',
        'description': 'Loan repayment from Ali',
        'amount_paisa': 35000,
        'currency_code': 'PKR',
        'date': dateStr,
        'payment_method': 'mobileWallet',
        'status': 'confirmed',
        'category': 'Debts',
        'created_by': 'user-beta',
        'created_at': dateStr,
        'updated_at': dateStr,
        'parties': [
          {
            'person_id': person1,
            'role': 'payer',
            'amount_paisa': 35000,
            'currency_code': 'PKR',
          }
        ],
      };

      final txn = TransactionSyncWireAdapter.wireToLocal(wire);

      expect(txn.id, equals(txnId));
      expect(txn.workspaceId, equals(wsId));
      expect(txn.type, equals(TransactionType.repaymentReceived));
      expect(txn.description, equals('Loan repayment from Ali'));
      expect(txn.amount.paisa, equals(35000));
      expect(txn.amount.rupees, equals(350));
      expect(txn.date.toIso8601String(), equals(dateStr));
      expect(txn.paymentMethod, equals(PaymentMethod.mobileWallet));
      expect(txn.status, equals(TransactionStatus.confirmed));
      expect(txn.category, equals('Debts'));
      expect(txn.createdBy, equals('user-beta'));
      expect(txn.parties.length, equals(1));
      expect(txn.parties.first.personId, equals(person1));
      expect(txn.parties.first.role, equals(PartyRole.payer));
      expect(txn.parties.first.amount?.paisa, equals(35000));
    });

    test('wireToLocalJson creates exact local Hive format with schemaVersion 1', () {
      final txnId = uuid.v4();
      final wsId = uuid.v4();

      final wire = {
        'id': txnId,
        'workspace_id': wsId,
        'type': 'expense',
        'description': 'Lunch',
        'amount_paisa': 80000,
        'date': '2026-10-24T13:00:00.000Z',
        'status': 'confirmed',
      };

      final localJson = TransactionSyncWireAdapter.wireToLocalJson(wire);

      // Verify Hive schema compatibility
      expect(localJson['schemaVersion'], equals(1));
      expect(localJson['id'], equals(txnId));
      expect(localJson['workspaceId'], equals(wsId));
      expect(localJson['type'], equals('expense'));
      expect(localJson['description'], equals('Lunch'));

      final amountMap = localJson['amount'] as Map<String, dynamic>;
      expect(amountMap['schemaVersion'], equals(1));
      expect(amountMap['amountInPaisa'], equals(80000));
      expect(amountMap['currencyCode'], equals('PKR'));

      // Verify domain entity can be restored directly from localJson
      final restored = LedgerTransaction.fromJson(localJson);
      expect(restored.id, equals(txnId));
      expect(restored.amount.paisa, equals(80000));
    });

    test('tryWireToLocal safely returns null on malformed payloads without throwing', () {
      // 1. Missing description
      expect(
        TransactionSyncWireAdapter.tryWireToLocal({
          'id': uuid.v4(),
          'workspace_id': uuid.v4(),
          'type': 'income',
          'amount_paisa': 5000,
          'date': '2026-10-24T10:00:00Z',
        }),
        isNull,
      );

      // 2. Missing amount_paisa
      expect(
        TransactionSyncWireAdapter.tryWireToLocal({
          'id': uuid.v4(),
          'workspace_id': uuid.v4(),
          'type': 'income',
          'description': 'Missing amount',
          'date': '2026-10-24T10:00:00Z',
        }),
        isNull,
      );

      // 3. Zero amount_paisa
      expect(
        TransactionSyncWireAdapter.tryWireToLocal({
          'id': uuid.v4(),
          'workspace_id': uuid.v4(),
          'type': 'income',
          'description': 'Zero amount',
          'amount_paisa': 0,
          'date': '2026-10-24T10:00:00Z',
        }),
        isNull,
      );

      // 4. Invalid transaction type
      expect(
        TransactionSyncWireAdapter.tryWireToLocal({
          'id': uuid.v4(),
          'workspace_id': uuid.v4(),
          'type': 'unsupportedType',
          'description': 'Bad type',
          'amount_paisa': 5000,
          'date': '2026-10-24T10:00:00Z',
        }),
        isNull,
      );

      // 5. Invalid date
      expect(
        TransactionSyncWireAdapter.tryWireToLocal({
          'id': uuid.v4(),
          'workspace_id': uuid.v4(),
          'type': 'income',
          'description': 'Bad date',
          'amount_paisa': 5000,
          'date': 'not-a-date',
        }),
        isNull,
      );
    });
  });

  group('Roundtrip Preservation & Symmetry', () {
    test('local LedgerTransaction -> wire payload -> local LedgerTransaction roundtrip', () {
      final original = LedgerTransaction(
        id: uuid.v4(),
        workspaceId: uuid.v4(),
        type: TransactionType.rentPayment,
        description: 'Monthly office rent',
        amount: Money.fromRupees(45000), // 4,500,000 paisa
        date: DateTime.utc(2026, 10, 1, 9, 0, 0),
        paymentMethod: PaymentMethod.cheque,
        status: TransactionStatus.settled,
        category: 'Rent',
        createdBy: 'finance-lead',
        relatedTransactionId: uuid.v4(),
        notes: 'Cheque #881923 Cleared',
        parties: [
          TransactionParty(
            personId: uuid.v4(),
            role: PartyRole.payer,
            amount: Money.fromRupees(45000),
          ),
          TransactionParty(
            personId: uuid.v4(),
            role: PartyRole.recipient,
            amount: Money.fromRupees(45000),
          ),
        ],
      );

      final wire = TransactionSyncWireAdapter.localToWire(original);
      final restored = TransactionSyncWireAdapter.wireToLocal(wire);

      expect(restored.id, equals(original.id));
      expect(restored.workspaceId, equals(original.workspaceId));
      expect(restored.type, equals(original.type));
      expect(restored.description, equals(original.description));
      expect(restored.amount.paisa, equals(original.amount.paisa));
      expect(restored.date, equals(original.date));
      expect(restored.paymentMethod, equals(original.paymentMethod));
      expect(restored.status, equals(original.status));
      expect(restored.category, equals(original.category));
      expect(restored.relatedTransactionId, equals(original.relatedTransactionId));
      expect(restored.notes, equals(original.notes));
      expect(restored.parties.length, equals(2));
      expect(restored.parties[0].personId, equals(original.parties[0].personId));
      expect(restored.parties[0].role, equals(original.parties[0].role));
      expect(restored.parties[0].amount?.paisa, equals(original.parties[0].amount?.paisa));
      expect(restored.parties[1].personId, equals(original.parties[1].personId));
    });

    test('isWirePayload accurately distinguishes wire format from local Hive format', () {
      final wireMap = {
        'id': uuid.v4(),
        'workspace_id': uuid.v4(),
        'amount_paisa': 50000,
        'description': 'Wire format',
      };
      expect(TransactionSyncWireAdapter.isWirePayload(wireMap), isTrue);

      final localMap = {
        'schemaVersion': 1,
        'id': uuid.v4(),
        'workspaceId': uuid.v4(),
        'amount': {'amountInPaisa': 50000, 'currencyCode': 'PKR', 'schemaVersion': 1},
        'description': 'Local format',
      };
      expect(TransactionSyncWireAdapter.isWirePayload(localMap), isFalse);
    });
  });

  group('Hive Repository Resilience with Wire Adapter', () {
    late Box<String> mockBox;

    setUp(() {
      mockBox = _FakeBox<String>();
    });

    test('HiveTransactionRepository safely reads both local JSON and wire JSON', () async {
      final repo = HiveTransactionRepository(mockBox);

      final localTx = LedgerTransaction(
        id: uuid.v4(),
        workspaceId: 'ws-1',
        type: TransactionType.expense,
        description: 'Local standard format',
        amount: Money.fromRupees(200),
      );
      await repo.save(localTx);

      // Simulate a raw wire payload stored by an older buggy pull
      final rawWireTx = {
        'id': uuid.v4(),
        'workspace_id': 'ws-1',
        'type': 'income',
        'description': 'Raw wire format from server',
        'amount_paisa': 30000,
        'currency_code': 'PKR',
        'date': '2026-10-24T12:00:00Z',
        'status': 'confirmed',
      };
      await mockBox.put(rawWireTx['id'] as String, jsonEncode(rawWireTx));

      // Inject a malformed entry
      await mockBox.put('corrupt-id', '{"invalid": true}');

      final all = await repo.getAll();

      // Successfully recovers valid local and wire entries; gracefully skips corrupted entry
      expect(all.length, equals(2));
      expect(all.any((t) => t.description == 'Local standard format'), isTrue);
      expect(all.any((t) => t.description == 'Raw wire format from server'), isTrue);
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
