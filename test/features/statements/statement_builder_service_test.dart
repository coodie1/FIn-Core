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
  });
}
