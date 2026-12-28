import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/data/services/contact_ledger_calculator.dart';
import 'package:udhar_book/features/statements/statement_builder_service.dart';
import 'package:udhar_book/features/statements/statement_models.dart';

void main() {
  group('StatementBuilderService - Financial Statement Reconciliation', () {
    final person = Person(id: 'contact-statement-1', name: 'Alice Smith');

    test('statement closing balance equals ContactLedgerCalculator balance exactly', () {
      final now = DateTime.now();
      final txs = [
        LedgerTransaction(
          type: TransactionType.debtGiven,
          description: 'Loan 1',
          amount: Money.fromRupees(5000),
          date: now.subtract(const Duration(days: 10)),
          parties: [TransactionParty(personId: person.id, role: PartyRole.recipient)],
        ),
        LedgerTransaction(
          type: TransactionType.repaymentReceived,
          description: 'Repayment 1',
          amount: Money.fromRupees(2000),
          date: now.subtract(const Duration(days: 5)),
          parties: [TransactionParty(personId: person.id, role: PartyRole.payer)],
        ),
        LedgerTransaction(
          type: TransactionType.sharedExpense,
          description: 'Team Lunch',
          amount: Money.fromRupees(3000),
          date: now.subtract(const Duration(days: 2)),
          parties: [
            TransactionParty(personId: person.id, role: PartyRole.participant, amount: Money.fromRupees(1000)),
          ],
        ),
      ];

      final statement = StatementBuilderService.buildPersonStatement(
        person: person,
        allTransactions: txs,
        period: StatementPeriod.allTime,
      );

      final canonicalNetPaisa = ContactLedgerCalculator.calculateNetPaisa(
        personId: person.id,
        transactions: txs,
      );

      // 5000 - 2000 + 1000 = 4000 rupees (400,000 paisa)
      expect(canonicalNetPaisa, equals(400000));
      expect(statement.closingBalance.paisa, equals(canonicalNetPaisa));
      expect(statement.closingBalance, equals(Money.fromRupees(4000)));

      // Line items count
      expect(statement.items.length, equals(3));
      expect(statement.items[0].isDebit, isTrue); // debtGiven
      expect(statement.items[0].runningBalance, equals(Money.fromRupees(5000)));

      expect(statement.items[1].isDebit, isFalse); // repaymentReceived
      expect(statement.items[1].runningBalance, equals(Money.fromRupees(3000)));

      expect(statement.items[2].isDebit, isTrue); // sharedExpense participant
      expect(statement.items[2].amount, equals(Money.fromRupees(1000))); // attributed share, NOT 3000
      expect(statement.items[2].runningBalance, equals(Money.fromRupees(4000)));
    });

    test('cancelled transactions do not affect running balance or statement totals', () {
      final now = DateTime.now();
      final txs = [
        LedgerTransaction(
          type: TransactionType.debtGiven,
          description: 'Confirmed loan',
          amount: Money.fromRupees(1000),
          date: now.subtract(const Duration(days: 3)),
          parties: [TransactionParty(personId: person.id, role: PartyRole.recipient)],
        ),
        LedgerTransaction(
          type: TransactionType.debtGiven,
          status: TransactionStatus.cancelled,
          description: 'Cancelled loan',
          amount: Money.fromRupees(99999),
          date: now.subtract(const Duration(days: 2)),
          parties: [TransactionParty(personId: person.id, role: PartyRole.recipient)],
        ),
      ];

      final statement = StatementBuilderService.buildPersonStatement(
        person: person,
        allTransactions: txs,
        period: StatementPeriod.allTime,
      );

      expect(statement.closingBalance, equals(Money.fromRupees(1000)));
      expect(
        ContactLedgerCalculator.calculateBalance(personId: person.id, transactions: txs),
        equals(Money.fromRupees(1000)),
      );
    });

    test('general ledger export includes all workspaces only when filterByWorkspace is false', () {
      final now = DateTime.now();
      final syntheticWs = Workspace(name: 'General Ledger', type: WorkspaceType.personal);
      final txs = [
        LedgerTransaction(
          workspaceId: 'ws-personal',
          type: TransactionType.debtGiven,
          description: 'Lent to friend',
          amount: Money.fromPaisa(500000),
          date: now.subtract(const Duration(days: 1)),
        ),
        LedgerTransaction(
          workspaceId: 'ws-rental',
          type: TransactionType.repaymentReceived,
          description: 'Partial repayment',
          amount: Money.fromPaisa(200000),
          date: now,
        ),
      ];

      final isolated = StatementBuilderService.buildWorkspaceStatement(
        workspace: syntheticWs,
        allTransactions: txs,
        sharedExpenses: const [],
        recurringBills: const [],
        period: StatementPeriod.allTime,
      );
      expect(isolated.items, isEmpty);
      expect(isolated.closingBalance, equals(Money.fromPaisa(0)));

      final combined = StatementBuilderService.buildWorkspaceStatement(
        workspace: syntheticWs,
        allTransactions: txs,
        sharedExpenses: const [],
        recurringBills: const [],
        period: StatementPeriod.allTime,
        filterByWorkspace: false,
      );
      expect(combined.items.length, equals(2));
      expect(combined.totalDebit, equals(Money.fromPaisa(500000)));
      expect(combined.totalCredit, equals(Money.fromPaisa(200000)));
      expect(combined.closingBalance, equals(Money.fromPaisa(300000)));
    });

    test('multiple workspaces with overlapping dates stay isolated when filterByWorkspace is true', () {
      final refDate = DateTime(2026, 12, 20, 12, 0);
      final wsA = Workspace(id: 'ws-a', name: 'Personal', type: WorkspaceType.personal);
      final wsB = Workspace(id: 'ws-b', name: 'Rental', type: WorkspaceType.rental);
      final txs = [
        LedgerTransaction(
          id: 'tx-a1',
          workspaceId: wsA.id,
          type: TransactionType.debtGiven,
          description: 'WS-A loan',
          amount: Money.fromPaisa(100050),
          date: DateTime(2026, 12, 10),
        ),
        LedgerTransaction(
          id: 'tx-b1',
          workspaceId: wsB.id,
          type: TransactionType.repaymentReceived,
          description: 'WS-B rent',
          amount: Money.fromPaisa(3500000),
          date: DateTime(2026, 12, 10),
        ),
      ];

      final reportA = StatementBuilderService.buildWorkspaceStatement(
        workspace: wsA,
        allTransactions: txs,
        sharedExpenses: const [],
        recurringBills: const [],
        period: StatementPeriod.thisMonth,
        referenceDate: refDate,
      );
      expect(reportA.items.map((i) => i.description).toList(), equals(['WS-A loan']));
      expect(reportA.totalDebit, equals(Money.fromPaisa(100050)));
      expect(reportA.totalCredit, equals(Money.fromPaisa(0)));
      expect(reportA.closingBalance, equals(Money.fromPaisa(100050)));

      final reportEmpty = StatementBuilderService.buildWorkspaceStatement(
        workspace: Workspace(id: 'ws-unknown', name: 'Empty', type: WorkspaceType.personal),
        allTransactions: txs,
        sharedExpenses: const [],
        recurringBills: const [],
        period: StatementPeriod.allTime,
        referenceDate: refDate,
      );
      expect(reportEmpty.items, isEmpty);
      expect(reportEmpty.totalDebit, equals(Money.fromPaisa(0)));
      expect(reportEmpty.totalCredit, equals(Money.fromPaisa(0)));
      expect(reportEmpty.closingBalance, equals(Money.fromPaisa(0)));
    });

    test('date-range filters (thisMonth, lastMonth, allTime) exclude out-of-range entries deterministically', () {
      final refDate = DateTime(2026, 12, 15, 12, 0);
      final ws = Workspace(id: 'ws-dates', name: 'Dates', type: WorkspaceType.personal);
      final txs = [
        LedgerTransaction(
          workspaceId: ws.id,
          type: TransactionType.debtGiven,
          description: 'October entry',
          amount: Money.fromPaisa(10000),
          date: DateTime(2026, 10, 15),
        ),
        LedgerTransaction(
          workspaceId: ws.id,
          type: TransactionType.debtGiven,
          description: 'November entry',
          amount: Money.fromPaisa(20000),
          date: DateTime(2026, 11, 20),
        ),
        LedgerTransaction(
          workspaceId: ws.id,
          type: TransactionType.repaymentReceived,
          description: 'December entry',
          amount: Money.fromPaisa(5000),
          date: DateTime(2026, 12, 5),
        ),
      ];

      final thisMonth = StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: txs,
        sharedExpenses: const [],
        recurringBills: const [],
        period: StatementPeriod.thisMonth,
        referenceDate: refDate,
      );
      expect(thisMonth.items.map((i) => i.description).toList(), equals(['December entry']));
      expect(thisMonth.totalCredit, equals(Money.fromPaisa(5000)));
      expect(thisMonth.totalDebit, equals(Money.fromPaisa(0)));

      final lastMonth = StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: txs,
        sharedExpenses: const [],
        recurringBills: const [],
        period: StatementPeriod.lastMonth,
        referenceDate: refDate,
      );
      expect(lastMonth.items.map((i) => i.description).toList(), equals(['November entry']));
      expect(lastMonth.totalDebit, equals(Money.fromPaisa(20000)));

      final allTime = StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: txs,
        sharedExpenses: const [],
        recurringBills: const [],
        period: StatementPeriod.allTime,
        referenceDate: refDate,
      );
      expect(allTime.items.length, equals(3));
      expect(allTime.totalDebit, equals(Money.fromPaisa(30000)));
      expect(allTime.totalCredit, equals(Money.fromPaisa(5000)));
      expect(allTime.closingBalance, equals(Money.fromPaisa(25000)));
    });

    test('deduplicates linked shared expenses while keeping standalone shared expenses in PDF source totals', () {
      final refDate = DateTime(2026, 12, 20, 12, 0);
      final ws = Workspace(id: 'ws-flat', name: 'Flatmates', type: WorkspaceType.household);
      final linkedTx = LedgerTransaction(
        id: 'tx-linked-1',
        workspaceId: ws.id,
        type: TransactionType.sharedExpense,
        description: 'Electricity bill',
        amount: Money.fromPaisa(1248000),
        date: DateTime(2026, 12, 10),
      );
      final linkedExpense = SharedExpense(
        id: 'exp-linked',
        workspaceId: ws.id,
        transactionId: linkedTx.id,
        description: 'Electricity bill',
        totalAmount: Money.fromPaisa(1248000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'p-ali',
            assignedShare: Money.fromPaisa(1248000),
            actualContribution: Money.fromPaisa(1248000),
          ),
        ],
        date: DateTime(2026, 12, 10),
      );
      final standaloneExpense = SharedExpense(
        id: 'exp-standalone',
        workspaceId: ws.id,
        description: 'Water tanker',
        totalAmount: Money.fromPaisa(250025),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'p-ali',
            assignedShare: Money.fromPaisa(250025),
            actualContribution: Money.fromPaisa(250025),
          ),
        ],
        date: DateTime(2026, 12, 12),
      );
      final otherWsExpense = SharedExpense(
        id: 'exp-other-ws',
        workspaceId: 'ws-other',
        description: 'Other workspace bill',
        totalAmount: Money.fromPaisa(999900),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: 'p-bob',
            assignedShare: Money.fromPaisa(999900),
            actualContribution: Money.fromPaisa(999900),
          ),
        ],
        date: DateTime(2026, 12, 12),
      );

      final report = StatementBuilderService.buildWorkspaceStatement(
        workspace: ws,
        allTransactions: [linkedTx],
        sharedExpenses: [linkedExpense, standaloneExpense, otherWsExpense],
        recurringBills: const [],
        period: StatementPeriod.thisMonth,
        referenceDate: refDate,
      );

      expect(report.items.length, equals(2));
      expect(report.totalDebit, equals(Money.fromPaisa(1248000 + 250025)));
      expect(report.totalCredit, equals(Money.fromPaisa(0)));
      expect(report.closingBalance, equals(Money.fromPaisa(1498025)));
    });

    test('customer-specific statement excludes transactions belonging to other contacts', () {
      final bob = Person(id: 'contact-bob', name: 'Bob');
      final now = DateTime.now();
      final txs = [
        LedgerTransaction(
          workspaceId: 'ws-1',
          type: TransactionType.debtGiven,
          description: 'Alice loan',
          amount: Money.fromPaisa(125075),
          date: now,
          parties: [TransactionParty(personId: person.id, role: PartyRole.recipient)],
        ),
        LedgerTransaction(
          workspaceId: 'ws-2',
          type: TransactionType.debtGiven,
          description: 'Bob loan',
          amount: Money.fromPaisa(900000),
          date: now,
          parties: [TransactionParty(personId: bob.id, role: PartyRole.recipient)],
        ),
      ];

      final aliceReport = StatementBuilderService.buildPersonStatement(
        person: person,
        allTransactions: txs,
        period: StatementPeriod.allTime,
      );
      expect(aliceReport.items.length, equals(1));
      expect(aliceReport.items.first.description, equals('Alice loan'));
      expect(aliceReport.closingBalance, equals(Money.fromPaisa(125075)));
    });
  });
}
