import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/shared_expenses/settle_debt_dialog.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_models.dart';

void main() {
  group('FIN-03-01 / MED-01: SettleDebtDialogHelper - Decimal Rupee Parsing & Formatting', () {
    test('parses all supported positive decimal and integer formats into exact paisa', () {
      expect(SettleDebtDialogHelper.parseRupeeInput('33.33')?.paisa, equals(3333));
      expect(SettleDebtDialogHelper.parseRupeeInput('0.33')?.paisa, equals(33));
      expect(SettleDebtDialogHelper.parseRupeeInput('100.5')?.paisa, equals(10050));
      expect(SettleDebtDialogHelper.parseRupeeInput('100.50')?.paisa, equals(10050));
      expect(SettleDebtDialogHelper.parseRupeeInput('.50')?.paisa, equals(50));
      expect(SettleDebtDialogHelper.parseRupeeInput('1.')?.paisa, equals(100));
      expect(SettleDebtDialogHelper.parseRupeeInput('01.50')?.paisa, equals(150));
      expect(SettleDebtDialogHelper.parseRupeeInput('100')?.paisa, equals(10000));
      expect(SettleDebtDialogHelper.parseRupeeInput('100.00')?.paisa, equals(10000));
      expect(SettleDebtDialogHelper.parseRupeeInput('  33.33  ')?.paisa, equals(3333));
      expect(SettleDebtDialogHelper.parseRupeeInput(' .50 ')?.paisa, equals(50));
      expect(
        SettleDebtDialogHelper.parseRupeeInput('999999999.99')?.paisa,
        equals(Money.maxPaisa),
      );
    });

    test('rejects lone dot, hex, malformed decimals, signs, non-ASCII, and overflow inputs', () {
      expect(SettleDebtDialogHelper.parseRupeeInput('.'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('0x10'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('0XFF'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('0xA.50'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('10. 5'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('10.+5'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('10.-5'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('1 0.50'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('33.333'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('-33.33'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('+33.33'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('abc'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('33.a'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('33.3.3'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('٣٣.٣٣'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput(''), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('   '), isNull);
      // Overflow & exceeding Money.maxPaisa checks (including 64-bit wrap-around candidate)
      expect(SettleDebtDialogHelper.parseRupeeInput('1000000000'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('1000000000.00'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('184467440737095517'), isNull);
      expect(SettleDebtDialogHelper.parseRupeeInput('99999999999999999999999'), isNull);
    });

    test('parses valid zero representations cleanly', () {
      for (final raw in ['0', '0.0', '0.00', '.00', '0.']) {
        final parsed = SettleDebtDialogHelper.parseRupeeInput(raw);
        expect(parsed, isNotNull, reason: 'Failed for $raw');
        expect(parsed!.isZero, isTrue, reason: 'Expected zero for $raw');
      }
    });

    test('formats integer paisa to string correctly', () {
      expect(SettleDebtDialogHelper.formatPaisaForInput(3333), equals('33.33'));
      expect(SettleDebtDialogHelper.formatPaisaForInput(33), equals('0.33'));
      expect(SettleDebtDialogHelper.formatPaisaForInput(5), equals('0.05'));
      expect(SettleDebtDialogHelper.formatPaisaForInput(3300), equals('33'));
      expect(SettleDebtDialogHelper.formatPaisaForInput(0), equals('0'));
    });
  });

  group('FIN-03-03: computeGroupMemberBalances - Missing & Unregistered Participants', () {
    final alice = Person(id: 'alice', name: 'Alice');
    final bob = Person(id: 'bob', name: 'Bob');

    test('retains participant missing from people roster and preserves zero-sum invariant', () {
      // Alice paid Rs 300 (30000 paisa) for an expense split between Alice, Bob, and guest-1 (deleted/unregistered)
      final expense = SharedExpense(
        description: 'Dinner with guest',
        totalAmount: Money.fromRupees(300),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'alice',
            assignedShare: Money.fromRupees(100),
            actualContribution: Money.fromRupees(300),
          ),
          ExpenseParticipant(
            personId: 'bob',
            assignedShare: Money.fromRupees(100),
            actualContribution: Money.fromRupees(0),
          ),
          ExpenseParticipant(
            personId: 'guest-1', // NOT in people roster!
            assignedShare: Money.fromRupees(100),
            actualContribution: Money.fromRupees(0),
          ),
        ],
      );

      final balances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: [alice, bob], // guest-1 is absent here
        sharedExpenses: [expense],
        settlements: [],
      );

      // Must have 3 members, NOT 2!
      expect(balances.length, equals(3));

      final guestBalance = balances.firstWhere((m) => m.personId == 'guest-1');
      expect(guestBalance.personName, contains('guest-1'));
      expect(guestBalance.netBalance.paisa, equals(-10000)); // owes Rs 100

      // Zero-sum invariant check
      final netSum = balances.fold<int>(0, (sum, m) => sum + m.netBalance.paisa);
      expect(netSum, equals(0), reason: 'Sum of all net balances must be exactly 0 paisa');

      // Verify that simplified debt algorithm includes guest-1 and does not crash or truncate
      final transfers = SharedExpenseCalcEngine.calculateSimplifiedDebts(memberBalances: balances);
      expect(transfers.length, equals(2));
      expect(transfers.any((t) => t.fromPersonId == 'guest-1' && t.toPersonId == 'alice' && t.amount.paisa == 10000), isTrue);
      expect(transfers.any((t) => t.fromPersonId == 'bob' && t.toPersonId == 'alice' && t.amount.paisa == 10000), isTrue);
    });

    test('retains settlement participant missing from people roster', () {
      final settlement = Settlement(
        fromPersonId: 'ghost-debtor',
        toPersonId: 'alice',
        amount: Money.fromRupees(50),
      );

      final balances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: [alice],
        sharedExpenses: [],
        settlements: [settlement],
      );

      expect(balances.length, equals(2));
      expect(balances.any((m) => m.personId == 'ghost-debtor'), isTrue);
      final netSum = balances.fold<int>(0, (sum, m) => sum + m.netBalance.paisa);
      expect(netSum, equals(0));
    });
  });

  group('FIN-03-04: Contributor Metrics Separation', () {
    final alice = Person(id: 'alice', name: 'Alice');
    final bob = Person(id: 'bob', name: 'Bob');

    test('settlement payment does not inflate expensePaid or corrupt primary contributor', () {
      // Alice paid full Rs 1000 for groceries; Bob owes Rs 500
      final expense = SharedExpense(
        description: 'Groceries',
        totalAmount: Money.fromRupees(1000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'alice',
            assignedShare: Money.fromRupees(500),
            actualContribution: Money.fromRupees(1000),
          ),
          ExpenseParticipant(
            personId: 'bob',
            assignedShare: Money.fromRupees(500),
            actualContribution: Money.fromRupees(0),
          ),
        ],
      );

      // Now Bob settles his Rs 500 debt by paying Alice
      final settlement = Settlement(
        fromPersonId: 'bob',
        toPersonId: 'alice',
        amount: Money.fromRupees(500),
      );

      final balances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: [alice, bob],
        sharedExpenses: [expense],
        settlements: [settlement],
      );

      final aliceBal = balances.firstWhere((m) => m.personId == 'alice');
      final bobBal = balances.firstWhere((m) => m.personId == 'bob');

      // Both are settled (exact 0 net balance)
      expect(aliceBal.netBalance.paisa, equals(0));
      expect(bobBal.netBalance.paisa, equals(0));
      expect(aliceBal.isSettled, isTrue);
      expect(bobBal.isSettled, isTrue);

      // Metric Separation: Alice remains the only one who paid upfront!
      expect(aliceBal.expensePaid, equals(Money.fromRupees(1000)));
      expect(bobBal.expensePaid, equals(Money.fromRupees(0)));

      // Alice's consumption share remains Rs 500 (NOT inflated to Rs 1000 by receiving settlement!)
      expect(aliceBal.expenseConsumed, equals(Money.fromRupees(500)));
      expect(bobBal.expenseConsumed, equals(Money.fromRupees(500)));

      // Settlement tracking
      expect(bobBal.settlementsPaid, equals(Money.fromRupees(500)));
      expect(aliceBal.settlementsReceived, equals(Money.fromRupees(500)));
    });
  });

  group('SharedExpenseCalcEngine: Debt Simplification Core Invariants', () {
    test('simplifies odd-paisa balances with zero loss', () {
      // 3 members: Alice +66.66 (owed), Bob -33.33 (owes), Charlie -33.33 (owes)
      final balances = [
        GroupMemberBalance(
          personId: 'alice',
          personName: 'Alice',
          expensePaid: Money.fromPaisa(10000),
          expenseConsumed: Money.fromPaisa(3334),
        ), // net: +6666
        GroupMemberBalance(
          personId: 'bob',
          personName: 'Bob',
          expensePaid: Money.fromPaisa(0),
          expenseConsumed: Money.fromPaisa(3333),
        ), // net: -3333
        GroupMemberBalance(
          personId: 'charlie',
          personName: 'Charlie',
          expensePaid: Money.fromPaisa(0),
          expenseConsumed: Money.fromPaisa(3333),
        ), // net: -3333
      ];

      final transfers = SharedExpenseCalcEngine.calculateSimplifiedDebts(memberBalances: balances);
      expect(transfers.length, equals(2));

      int totalTransferred = 0;
      for (final t in transfers) {
        expect(t.toPersonId, equals('alice'));
        expect(t.amount.paisa, equals(3333));
        totalTransferred += t.amount.paisa;
      }

      // 3333 + 3333 = 6666 paisa transferred to Alice
      expect(totalTransferred, equals(6666));
    });

    test('circular debt network is completely eliminated to zero transfers', () {
      // A owes B 100, B owes C 100, C owes A 100
      final balances = [
        GroupMemberBalance(
          personId: 'a',
          personName: 'A',
          expensePaid: Money.fromRupees(100),
          expenseConsumed: Money.fromRupees(100),
        ), // net = 0
        GroupMemberBalance(
          personId: 'b',
          personName: 'B',
          expensePaid: Money.fromRupees(100),
          expenseConsumed: Money.fromRupees(100),
        ), // net = 0
        GroupMemberBalance(
          personId: 'c',
          personName: 'C',
          expensePaid: Money.fromRupees(100),
          expenseConsumed: Money.fromRupees(100),
        ), // net = 0
      ];

      final transfers = SharedExpenseCalcEngine.calculateSimplifiedDebts(memberBalances: balances);
      expect(transfers, isEmpty, reason: 'Pure circular debt must resolve to 0 transfers');
    });

    test('handles boundary cases: empty, 1 participant, all zero', () {
      expect(SharedExpenseCalcEngine.calculateSimplifiedDebts(memberBalances: []), isEmpty);

      final singleZero = [
        GroupMemberBalance(
          personId: 'a',
          personName: 'A',
          expensePaid: Money.fromRupees(0),
          expenseConsumed: Money.fromRupees(0),
        )
      ];
      expect(SharedExpenseCalcEngine.calculateSimplifiedDebts(memberBalances: singleZero), isEmpty);

      final singleNonZero = [
        GroupMemberBalance(
          personId: 'a',
          personName: 'A',
          expensePaid: Money.fromRupees(100),
          expenseConsumed: Money.fromRupees(0),
        )
      ];
      expect(SharedExpenseCalcEngine.calculateSimplifiedDebts(memberBalances: singleNonZero), isEmpty);
    });

    test('preserves direction: debtors strictly pay, creditors strictly receive', () {
      final balances = [
        GroupMemberBalance(
          personId: 'd1',
          personName: 'D1',
          expensePaid: Money.fromPaisa(0),
          expenseConsumed: Money.fromPaisa(5000),
        ),
        GroupMemberBalance(
          personId: 'd2',
          personName: 'D2',
          expensePaid: Money.fromPaisa(0),
          expenseConsumed: Money.fromPaisa(3000),
        ),
        GroupMemberBalance(
          personId: 'c1',
          personName: 'C1',
          expensePaid: Money.fromPaisa(8000),
          expenseConsumed: Money.fromPaisa(0),
        ),
      ];

      final transfers = SharedExpenseCalcEngine.calculateSimplifiedDebts(memberBalances: balances);
      for (final t in transfers) {
        expect(['d1', 'd2'].contains(t.fromPersonId), isTrue);
        expect(t.toPersonId, equals('c1'));
        expect(t.amount.paisa, greaterThan(0));
      }
    });
  });
}
