import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/shared_expenses/shared_expense_calc_engine.dart';
import 'package:udhar_book/features/shared_expenses/shared_finance_dashboard_view.dart';

void main() {
  group('Workspace Settlement Scoping and Isolation', () {
    final personA = Person(id: 'person-a', name: 'Alice');
    final personB = Person(id: 'person-b', name: 'Bob');
    final people = [personA, personB];

    const wsAId = 'workspace-a';
    const wsBId = 'workspace-b';

    test('1. Settlement in Workspace A does NOT leak into Workspace B', () {
      // Shared expense in Workspace A: Alice paid 2000, Bob owes 1000
      final expenseA = SharedExpense(
        workspaceId: wsAId,
        description: 'Dinner Workspace A',
        totalAmount: Money.fromRupees(2000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: personA.id,
            assignedShare: Money.fromRupees(1000),
            actualContribution: Money.fromRupees(2000),
          ),
          ExpenseParticipant(
            personId: personB.id,
            assignedShare: Money.fromRupees(1000),
            actualContribution: Money.fromRupees(0),
          ),
        ],
      );

      // Shared expense in Workspace B: Alice paid 4000, Bob owes 2000
      final expenseB = SharedExpense(
        workspaceId: wsBId,
        description: 'Rent Workspace B',
        totalAmount: Money.fromRupees(4000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: personA.id,
            assignedShare: Money.fromRupees(2000),
            actualContribution: Money.fromRupees(4000),
          ),
          ExpenseParticipant(
            personId: personB.id,
            assignedShare: Money.fromRupees(2000),
            actualContribution: Money.fromRupees(0),
          ),
        ],
      );

      // Settlement recorded in Workspace A: Bob pays Alice 1000
      final settlementA = Settlement(
        fromPersonId: personB.id,
        toPersonId: personA.id,
        amount: Money.fromRupees(1000),
      );

      final txSettlementA = LedgerTransaction(
        workspaceId: wsAId,
        type: TransactionType.repaymentReceived,
        description: 'Settlement in Workspace A',
        amount: Money.fromRupees(1000),
        relatedTransactionId: settlementA.id,
        parties: [
          TransactionParty(
              personId: personB.id,
              role: PartyRole.payer,
              amount: Money.fromRupees(1000)),
          TransactionParty(
              personId: personA.id,
              role: PartyRole.recipient,
              amount: Money.fromRupees(1000)),
        ],
      );

      final allTransactions = [txSettlementA];
      final allSettlements = [settlementA];

      // Scope settlements for Workspace B
      final scopedForWsB =
          SharedFinanceDashboardView.scopeSettlementsToWorkspace(
        activeWorkspaceName: 'Workspace B',
        activeWorkspaceId: wsBId,
        transactions: allTransactions,
        settlements: allSettlements,
      );

      // Settlement from Workspace A must NOT appear in Workspace B
      expect(scopedForWsB, isEmpty);

      // Compute member balances for Workspace B
      final balancesWsB = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: people,
        sharedExpenses: [expenseB],
        settlements: scopedForWsB,
      );

      final bobBalanceB =
          balancesWsB.firstWhere((m) => m.personId == personB.id);
      final aliceBalanceB =
          balancesWsB.firstWhere((m) => m.personId == personA.id);

      // In Workspace B, Bob still owes 2000, Alice is owed 2000 (not affected by settlement in A!)
      expect(bobBalanceB.netBalance, equals(Money.fromRupees(-2000)));
      expect(aliceBalanceB.netBalance, equals(Money.fromRupees(2000)));

      // In Workspace A, the settlement DOES apply and Bob is settled
      final scopedForWsA =
          SharedFinanceDashboardView.scopeSettlementsToWorkspace(
        activeWorkspaceName: 'Workspace A',
        activeWorkspaceId: wsAId,
        transactions: allTransactions,
        settlements: allSettlements,
      );
      expect(scopedForWsA.length, equals(1));
      final balancesWsA = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: people,
        sharedExpenses: [expenseA],
        settlements: scopedForWsA,
      );
      final bobBalanceA =
          balancesWsA.firstWhere((m) => m.personId == personB.id);
      expect(bobBalanceA.netBalance.paisa, equals(0));
    });

    test('2. Settlement in Workspace B correctly applies to Workspace B', () {
      final expenseB = SharedExpense(
        workspaceId: wsBId,
        description: 'Rent Workspace B',
        totalAmount: Money.fromRupees(4000),
        splitMethod: SplitMethod.equal,
        participants: [
          ExpenseParticipant(
            personId: personA.id,
            assignedShare: Money.fromRupees(2000),
            actualContribution: Money.fromRupees(4000),
          ),
          ExpenseParticipant(
            personId: personB.id,
            assignedShare: Money.fromRupees(2000),
            actualContribution: Money.fromRupees(0),
          ),
        ],
      );

      final settlementB = Settlement(
        fromPersonId: personB.id,
        toPersonId: personA.id,
        amount: Money.fromRupees(2000),
      );

      final txSettlementB = LedgerTransaction(
        workspaceId: wsBId,
        type: TransactionType.repaymentReceived,
        description: 'Settlement in Workspace B',
        amount: Money.fromRupees(2000),
        relatedTransactionId: settlementB.id,
        parties: [
          TransactionParty(
              personId: personB.id,
              role: PartyRole.payer,
              amount: Money.fromRupees(2000)),
          TransactionParty(
              personId: personA.id,
              role: PartyRole.recipient,
              amount: Money.fromRupees(2000)),
        ],
      );

      final scopedForWsB =
          SharedFinanceDashboardView.scopeSettlementsToWorkspace(
        activeWorkspaceName: 'Workspace B',
        activeWorkspaceId: wsBId,
        transactions: [txSettlementB],
        settlements: [settlementB],
      );

      expect(scopedForWsB.length, equals(1));
      expect(scopedForWsB.first.id, equals(settlementB.id));

      final balancesWsB = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: people,
        sharedExpenses: [expenseB],
        settlements: scopedForWsB,
      );

      final bobBalanceB =
          balancesWsB.firstWhere((m) => m.personId == personB.id);
      final aliceBalanceB =
          balancesWsB.firstWhere((m) => m.personId == personA.id);

      // Both members are fully settled (exact zero)
      expect(bobBalanceB.netBalance.paisa, equals(0));
      expect(aliceBalanceB.netBalance.paisa, equals(0));
    });

    test(
        '3. Orphaned settlement with no transaction is excluded from specific workspace but allowed in All workspaces',
        () {
      final orphanSettlement = Settlement(
        fromPersonId: personB.id,
        toPersonId: personA.id,
        amount: Money.fromRupees(500),
      );

      // When viewing a specific workspace (e.g. Workspace A), orphan is rejected
      final scopedForWsA =
          SharedFinanceDashboardView.scopeSettlementsToWorkspace(
        activeWorkspaceName: 'Workspace A',
        activeWorkspaceId: wsAId,
        transactions: [],
        settlements: [orphanSettlement],
      );
      expect(scopedForWsA, isEmpty);

      // When viewing 'All workspaces', orphan is included
      final scopedForAll =
          SharedFinanceDashboardView.scopeSettlementsToWorkspace(
        activeWorkspaceName: 'All workspaces',
        activeWorkspaceId: null,
        transactions: [],
        settlements: [orphanSettlement],
      );
      expect(scopedForAll.length, equals(1));
      expect(scopedForAll.first.id, equals(orphanSettlement.id));
    });

    test(
        '4. Legacy unlinked settlement transaction is correctly matched and not duplicated',
        () {
      final settlement = Settlement(
        fromPersonId: personB.id,
        toPersonId: personA.id,
        amount: Money.fromRupees(800),
      );

      // Legacy transaction without relatedTransactionId
      final legacyTx = LedgerTransaction(
        workspaceId: wsAId,
        type: TransactionType.repaymentReceived,
        description: 'Legacy settlement without relatedTransactionId',
        amount: Money.fromRupees(800),
        relatedTransactionId: null,
        parties: [
          TransactionParty(
              personId: personB.id,
              role: PartyRole.payer,
              amount: Money.fromRupees(800)),
          TransactionParty(
              personId: personA.id,
              role: PartyRole.recipient,
              amount: Money.fromRupees(800)),
        ],
      );

      final scoped = SharedFinanceDashboardView.scopeSettlementsToWorkspace(
        activeWorkspaceName: 'Workspace A',
        activeWorkspaceId: wsAId,
        transactions: [legacyTx],
        settlements: [settlement],
      );

      // Matched via counterparty & amount fallback, counted exactly once
      expect(scoped.length, equals(1));
      expect(scoped.first.amount, equals(Money.fromRupees(800)));
    });

    test('5. Fallback derivation works when settlements list is empty', () {
      final tx = LedgerTransaction(
        workspaceId: wsBId,
        type: TransactionType.repaymentReceived,
        description: 'Direct transaction settlement',
        amount: Money.fromRupees(1500),
        parties: [
          TransactionParty(
              personId: personB.id,
              role: PartyRole.payer,
              amount: Money.fromRupees(1500)),
          TransactionParty(
              personId: personA.id,
              role: PartyRole.recipient,
              amount: Money.fromRupees(1500)),
        ],
      );

      final scoped = SharedFinanceDashboardView.scopeSettlementsToWorkspace(
        activeWorkspaceName: 'Workspace B',
        activeWorkspaceId: wsBId,
        transactions: [tx],
        settlements: [],
      );

      expect(scoped.length, equals(1));
      expect(scoped.first.fromPersonId, equals(personB.id));
      expect(scoped.first.toPersonId, equals(personA.id));
      expect(scoped.first.amount, equals(Money.fromRupees(1500)));
    });
  });
}
