import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/data/services/contact_ledger_calculator.dart';

void main() {
  group('ContactLedgerCalculator - Core Financial Balance Invariants', () {
    const contactA = 'person-a';
    const contactB = 'person-b';
    const contactC = 'person-c';

    test('1. Debt given followed by partial repayment', () {
      final txs = [
        LedgerTransaction(
          type: TransactionType.debtGiven,
          description: 'Loan to A',
          amount: Money.fromRupees(5000),
          parties: const [
            TransactionParty(personId: contactA, role: PartyRole.recipient),
          ],
        ),
        LedgerTransaction(
          type: TransactionType.repaymentReceived,
          description: 'Partial repayment from A',
          amount: Money.fromRupees(2000),
          parties: const [
            TransactionParty(personId: contactA, role: PartyRole.payer),
          ],
        ),
      ];

      final net = ContactLedgerCalculator.calculateNetPaisa(
        personId: contactA,
        transactions: txs,
      );
      // 5000 - 2000 = 3000 rupees (300,000 paisa)
      expect(net, equals(300000));
      final balance = ContactLedgerCalculator.calculateBalance(
        personId: contactA,
        transactions: txs,
      );
      expect(balance, equals(Money.fromRupees(3000)));
    });

    test('2. Full repayment settles balance to exact zero paisa', () {
      final txs = [
        LedgerTransaction(
          type: TransactionType.debtGiven,
          description: 'Loan to A',
          amount: Money.fromRupees(1500),
          parties: const [
            TransactionParty(personId: contactA, role: PartyRole.recipient),
          ],
        ),
        LedgerTransaction(
          type: TransactionType.repaymentReceived,
          description: 'Full repayment from A',
          amount: Money.fromRupees(1500),
          parties: const [
            TransactionParty(personId: contactA, role: PartyRole.payer),
          ],
        ),
      ];

      final net = ContactLedgerCalculator.calculateNetPaisa(
        personId: contactA,
        transactions: txs,
      );
      expect(net, equals(0));
      expect(ContactLedgerCalculator.calculateBalance(personId: contactA, transactions: txs).isZero, isTrue);
    });

    test('3. Borrowed money (debtReceived) results in negative balance across payer and participant roles', () {
      // Role: payer
      final txPayer = LedgerTransaction(
        type: TransactionType.debtReceived,
        description: 'Borrowed from B (role: payer)',
        amount: Money.fromRupees(2500),
        parties: const [
          TransactionParty(personId: contactB, role: PartyRole.payer),
        ],
      );

      final deltaPayer =
          ContactLedgerCalculator.calculateDeltaForPerson(txPayer, contactB);
      // User owes B: -250,000 paisa
      expect(deltaPayer, equals(-250000));
      expect(
        ContactLedgerCalculator.calculateBalance(
          personId: contactB,
          transactions: [txPayer],
        ),
        equals(Money.fromRupees(-2500)),
      );

      // Role: participant (e.g. from manual transaction edit/entry where role defaults to participant)
      final txParticipant = LedgerTransaction(
        type: TransactionType.debtReceived,
        description: 'Borrowed from B (role: participant)',
        amount: Money.fromRupees(2500),
        parties: const [
          TransactionParty(personId: contactB, role: PartyRole.participant),
        ],
      );

      final deltaParticipant =
          ContactLedgerCalculator.calculateDeltaForPerson(txParticipant, contactB);
      // Contact B is creditor, user owes B: must be identical negative balance
      expect(deltaParticipant, equals(-250000));
      expect(
        ContactLedgerCalculator.calculateBalance(
          personId: contactB,
          transactions: [txParticipant],
        ),
        equals(Money.fromRupees(-2500)),
      );

      // Role: recipient (disbursed loan funds received by recipient)
      final txRecipient = LedgerTransaction(
        type: TransactionType.debtReceived,
        description: 'Borrowed funds allocated to C',
        amount: Money.fromRupees(2500),
        parties: const [
          TransactionParty(personId: contactC, role: PartyRole.recipient),
        ],
      );

      final deltaRecipient =
          ContactLedgerCalculator.calculateDeltaForPerson(txRecipient, contactC);
      // Recipient received loan: +250,000 paisa
      expect(deltaRecipient, equals(250000));

      // Repaying B brings balance to zero
      final txsWithRepay = [
        txPayer,
        LedgerTransaction(
          type: TransactionType.repaymentGiven,
          description: 'Repaid B',
          amount: Money.fromRupees(2500),
          parties: const [
            TransactionParty(personId: contactB, role: PartyRole.recipient),
          ],
        ),
      ];

      expect(
        ContactLedgerCalculator.calculateNetPaisa(
          personId: contactB,
          transactions: txsWithRepay,
        ),
        equals(0),
      );
    });

    test('4. Multi-party transaction: each contact only attributed their specific share', () {
      // Bill of 9,000 paisa split between contactA (3,000 paisa) and contactB (6,000 paisa)
      final tx = LedgerTransaction(
        type: TransactionType.debtGiven,
        description: 'Multi-party split loan',
        amount: Money.fromPaisa(9000),
        parties: [
          TransactionParty(personId: contactA, role: PartyRole.recipient, amount: Money.fromPaisa(3000)),
          TransactionParty(personId: contactB, role: PartyRole.recipient, amount: Money.fromPaisa(6000)),
        ],
      );

      final deltaA = ContactLedgerCalculator.calculateDeltaForPerson(tx, contactA);
      final deltaB = ContactLedgerCalculator.calculateDeltaForPerson(tx, contactB);
      final deltaC = ContactLedgerCalculator.calculateDeltaForPerson(tx, contactC);

      expect(deltaA, equals(3000));
      expect(deltaB, equals(6000));
      expect(deltaC, equals(0));
      // Total attributed must exactly equal transaction amount
      expect(deltaA + deltaB, equals(tx.amount.paisa));
    });

    test('5. 2-party group settlement: payer debited, recipient credited, zero double-deduction', () {
      // In a flat-share, Contact A pays Contact B Rs 1,000 directly
      final settlementTx = LedgerTransaction(
        type: TransactionType.repaymentReceived,
        description: 'Group settlement: A paid B',
        amount: Money.fromRupees(1000),
        parties: [
          TransactionParty(personId: contactA, role: PartyRole.payer, amount: Money.fromRupees(1000)),
          TransactionParty(personId: contactB, role: PartyRole.recipient, amount: Money.fromRupees(1000)),
        ],
      );

      final deltaA = ContactLedgerCalculator.calculateDeltaForPerson(settlementTx, contactA);
      final deltaB = ContactLedgerCalculator.calculateDeltaForPerson(settlementTx, contactB);

      // Payer A paid down debt: -100,000 paisa
      expect(deltaA, equals(-100000));
      // Recipient B received repayment: +100,000 paisa
      expect(deltaB, equals(100000));
      // Conservation of money: deltaA + deltaB == 0
      expect(deltaA + deltaB, equals(0));
    });

    test('6. Shared expense attribution: participants receive share, payers receive contribution', () {
      // Total dinner Rs 3,000. Contact A paid full Rs 3,000 upfront. Split equal (Rs 1,000 each) for A, B, C.
      final sharedExpenseTx = LedgerTransaction(
        type: TransactionType.sharedExpense,
        description: 'Dinner at Bistro',
        amount: Money.fromRupees(3000),
        parties: [
          // A paid 3000, consumed 1000
          TransactionParty(personId: contactA, role: PartyRole.payer, amount: Money.fromRupees(3000)),
          TransactionParty(personId: contactA, role: PartyRole.participant, amount: Money.fromRupees(1000)),
          // B consumed 1000
          TransactionParty(personId: contactB, role: PartyRole.participant, amount: Money.fromRupees(1000)),
          // C consumed 1000
          TransactionParty(personId: contactC, role: PartyRole.participant, amount: Money.fromRupees(1000)),
        ],
      );

      final deltaA = ContactLedgerCalculator.calculateDeltaForPerson(sharedExpenseTx, contactA);
      final deltaB = ContactLedgerCalculator.calculateDeltaForPerson(sharedExpenseTx, contactB);
      final deltaC = ContactLedgerCalculator.calculateDeltaForPerson(sharedExpenseTx, contactC);

      // A: -3000 (paid) + 1000 (share) = -2000 (owed 2,000 / credit)
      expect(deltaA, equals(-200000));
      // B: +1000 (owes 1,000)
      expect(deltaB, equals(100000));
      // C: +1000 (owes 1,000)
      expect(deltaC, equals(100000));

      // Sum of all deltas is strictly 0 (conservation)
      expect(deltaA + deltaB + deltaC, equals(0));
    });

    test('7. Cancelled and draft transactions contribute 0 paisa', () {
      final cancelledTx = LedgerTransaction(
        type: TransactionType.debtGiven,
        status: TransactionStatus.cancelled,
        description: 'Cancelled loan',
        amount: Money.fromRupees(10000),
        parties: const [
          TransactionParty(personId: contactA, role: PartyRole.recipient),
        ],
      );

      final draftTx = LedgerTransaction(
        type: TransactionType.debtGiven,
        status: TransactionStatus.draft,
        description: 'Draft loan',
        amount: Money.fromRupees(5000),
        parties: const [
          TransactionParty(personId: contactA, role: PartyRole.recipient),
        ],
      );

      expect(ContactLedgerCalculator.calculateDeltaForPerson(cancelledTx, contactA), equals(0));
      expect(ContactLedgerCalculator.calculateDeltaForPerson(draftTx, contactA), equals(0));
      expect(ContactLedgerCalculator.calculateNetPaisa(personId: contactA, transactions: [cancelledTx, draftTx]), equals(0));
    });

    test('8. calculateReceivableAndPayable aggregates across contacts correctly', () {
      final txs = [
        // A owes 3000
        LedgerTransaction(
          type: TransactionType.debtGiven,
          description: 'Loan to A',
          amount: Money.fromRupees(3000),
          parties: const [TransactionParty(personId: contactA, role: PartyRole.recipient)],
        ),
        // User owes B 1200
        LedgerTransaction(
          type: TransactionType.debtReceived,
          description: 'Borrowed from B',
          amount: Money.fromRupees(1200),
          parties: const [TransactionParty(personId: contactB, role: PartyRole.payer)],
        ),
      ];

      final metrics = ContactLedgerCalculator.calculateReceivableAndPayable(
        personIds: [contactA, contactB, contactC],
        transactions: txs,
      );

      // Receivable: A owes 300,000 paisa
      expect(metrics.receivablePaisa, equals(300000));
      // Payable: User owes B 120,000 paisa
      expect(metrics.payablePaisa, equals(120000));
    });

    test('9. Debit/Credit classification and attributable amount', () {
      final debtTx = LedgerTransaction(
        type: TransactionType.debtGiven,
        description: 'Loan',
        amount: Money.fromRupees(1000),
        parties: const [TransactionParty(personId: contactA, role: PartyRole.recipient)],
      );
      final repayTx = LedgerTransaction(
        type: TransactionType.repaymentReceived,
        description: 'Repay',
        amount: Money.fromRupees(500),
        parties: const [TransactionParty(personId: contactA, role: PartyRole.payer)],
      );

      expect(ContactLedgerCalculator.isDebitForPerson(transaction: debtTx, personId: contactA), isTrue);
      expect(ContactLedgerCalculator.isDebitForPerson(transaction: repayTx, personId: contactA), isFalse);

      expect(ContactLedgerCalculator.attributableAmount(transaction: debtTx, personId: contactA), equals(Money.fromRupees(1000)));
      expect(ContactLedgerCalculator.attributableAmount(transaction: repayTx, personId: contactA), equals(Money.fromRupees(500)));
    });
  });
}
