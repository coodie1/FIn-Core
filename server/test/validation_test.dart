import 'package:server/validation/entity_validators.dart';
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

void main() {
  const uuid = Uuid();

  group('Server-Side Entity Validation', () {
    test(
      'Person validation enforces UUID, non-empty name and RFC email/phone',
      () {
        final valid = {
          'id': uuid.v4(),
          'workspace_id': uuid.v4(),
          'name': 'Hamza Tariq',
          'phone': '+923001234567',
          'email': 'hamza@example.com',
        };
        expect(EntityValidators.validatePerson(valid).isValid, isTrue);

        // Invalid: missing/bad UUID, empty name, invalid email
        final invalid = {
          'id': 'not-a-uuid',
          'workspace_id': 'bad-id',
          'name': '   ',
          'email': 'not-an-email',
        };
        final res = EntityValidators.validatePerson(invalid);
        expect(res.isValid, isFalse);
        expect(res.errors.any((e) => e.field == 'id'), isTrue);
        expect(res.errors.any((e) => e.field == 'name'), isTrue);
        expect(res.errors.any((e) => e.field == 'email'), isTrue);
      },
    );

    test(
      'Transaction validation enforces non-zero integer paisa and bounds',
      () {
        final valid = {
          'id': uuid.v4(),
          'workspace_id': uuid.v4(),
          'description': 'Office supplies purchase',
          'amount_paisa': 150000, // Rs 1500.00
          'type': 'expense',
          'date': '2026-10-19T14:30:00Z',
          'status': 'confirmed',
          'payment_method': 'cash',
        };
        expect(EntityValidators.validateTransaction(valid).isValid, isTrue);

        // Rejects zero amount
        final zeroTxn = Map<String, dynamic>.from(valid)..['amount_paisa'] = 0;
        final resZero = EntityValidators.validateTransaction(zeroTxn);
        expect(resZero.isValid, isFalse);
        expect(resZero.errors.first.field, equals('amount_paisa'));
        expect(resZero.errors.first.constraint, contains('zero'));

        // Rejects invalid type
        final invalidType = Map<String, dynamic>.from(valid)
          ..['type'] = 'magicMoney';
        final resType = EntityValidators.validateTransaction(invalidType);
        expect(resType.isValid, isFalse);
        expect(resType.errors.first.field, equals('type'));

        // Accepts valid parties
        final person1 = uuid.v4();
        final person2 = uuid.v4();
        final validWithParties = Map<String, dynamic>.from(valid)
          ..['parties'] = [
            {'person_id': person1, 'role': 'payer', 'amount_paisa': 150000},
            {'person_id': person2, 'role': 'recipient', 'amount_paisa': 150000},
          ];
        expect(
          EntityValidators.validateTransaction(validWithParties).isValid,
          isTrue,
        );

        // Rejects invalid party role (e.g., payee instead of recipient)
        final invalidPartyRole = Map<String, dynamic>.from(valid)
          ..['parties'] = [
            {'person_id': person1, 'role': 'payer', 'amount_paisa': 150000},
            {'person_id': person2, 'role': 'payee', 'amount_paisa': 150000},
          ];
        final resParty = EntityValidators.validateTransaction(invalidPartyRole);
        expect(resParty.isValid, isFalse);
        expect(resParty.errors.first.field, equals('parties[1].role'));
      },
    );

    test('SharedExpense enforces exact Largest Remainder allocation sum', () {
      final p1 = uuid.v4();
      final p2 = uuid.v4();
      final p3 = uuid.v4();

      // Total 1000.00 Rs = 100000 paisa, split 33334 + 33333 + 33333 = 100000
      final validSplit = {
        'id': uuid.v4(),
        'description': 'Flat dinner',
        'total_paisa': 100000,
        'split_method': 'equal',
        'date': '2026-10-19T20:00:00Z',
        'participants': [
          {'person_id': p1, 'assigned_share_paisa': 33334},
          {'person_id': p2, 'assigned_share_paisa': 33333},
          {'person_id': p3, 'assigned_share_paisa': 33333},
        ],
      };
      expect(
        EntityValidators.validateSharedExpense(validSplit).isValid,
        isTrue,
      );

      // Broken split: sum is 99999 (1 paisa lost)
      final brokenSplit = Map<String, dynamic>.from(validSplit)
        ..['participants'] = [
          {'person_id': p1, 'assigned_share_paisa': 33333},
          {'person_id': p2, 'assigned_share_paisa': 33333},
          {'person_id': p3, 'assigned_share_paisa': 33333},
        ];
      final resBroken = EntityValidators.validateSharedExpense(brokenSplit);
      expect(resBroken.isValid, isFalse);
      expect(resBroken.errors.any((e) => e.field == 'participants'), isTrue);
      expect(
        resBroken.errors.first.constraint,
        contains('sum of assigned shares'),
      );
    });

    test('Settlement validation enforces from != to and positive amount', () {
      final personA = uuid.v4();
      final personB = uuid.v4();

      final valid = {
        'id': uuid.v4(),
        'from_person_id': personA,
        'to_person_id': personB,
        'amount_paisa': 50000,
      };
      expect(EntityValidators.validateSettlement(valid).isValid, isTrue);

      // Rejects paying oneself
      final selfPay = Map<String, dynamic>.from(valid)
        ..['to_person_id'] = personA;
      final resSelf = EntityValidators.validateSettlement(selfPay);
      expect(resSelf.isValid, isFalse);
      expect(resSelf.errors.any((e) => e.field == 'to_person_id'), isTrue);

      // Rejects negative/zero amount
      final negAmount = Map<String, dynamic>.from(valid)
        ..['amount_paisa'] = -500;
      final resNeg = EntityValidators.validateSettlement(negAmount);
      expect(resNeg.isValid, isFalse);
      expect(resNeg.errors.any((e) => e.field == 'amount_paisa'), isTrue);
    });

    test('RecurringBill and CategoryBudget validation enforces ranges', () {
      // Bill
      final validBill = {
        'id': uuid.v4(),
        'title': 'Office Internet',
        'category': 'internet',
        'total_paisa': 350000,
        'due_day': 15,
        'frequency': 'monthly',
      };
      expect(EntityValidators.validateRecurringBill(validBill).isValid, isTrue);

      final invalidDay = Map<String, dynamic>.from(validBill)..['due_day'] = 32;
      expect(
        EntityValidators.validateRecurringBill(invalidDay).isValid,
        isFalse,
      );

      // Budget
      final validBudget = {
        'id': uuid.v4(),
        'category': 'groceries',
        'month': 10,
        'year': 2026,
        'limit_paisa': 5000000,
        'alert_threshold': 0.85,
      };
      expect(
        EntityValidators.validateCategoryBudget(validBudget).isValid,
        isTrue,
      );

      final invalidMonth = Map<String, dynamic>.from(validBudget)
        ..['month'] = 13;
      expect(
        EntityValidators.validateCategoryBudget(invalidMonth).isValid,
        isFalse,
      );
    });
  });
}
