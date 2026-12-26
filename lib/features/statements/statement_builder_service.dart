import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../data/services/contact_ledger_calculator.dart';
import '../shared_expenses/shared_expense_dedup.dart';
import '../shared_expenses/shared_expense_models.dart';
import 'statement_models.dart';

class StatementBuilderService {
  /// Builds a statement for a single person / contact
  static StatementReportData buildPersonStatement({
    required Person person,
    required List<LedgerTransaction> allTransactions,
    StatementPeriod period = StatementPeriod.allTime,
    PaymentDetails? paymentDetails,
  }) {
    final now = DateTime.now();
    DateTime startDate;
    DateTime endDate = DateTime(now.year, now.month, now.day, 23, 59, 59);

    switch (period) {
      case StatementPeriod.thisMonth:
        startDate = DateTime(now.year, now.month, 1);
        break;
      case StatementPeriod.lastMonth:
        startDate = DateTime(now.year, now.month - 1, 1);
        endDate = DateTime(now.year, now.month, 0, 23, 59, 59);
        break;
      case StatementPeriod.allTime:
      case StatementPeriod.custom:
        startDate = DateTime(2020, 1, 1);
        break;
    }

    // Filter transactions involving this person
    final personTxs = allTransactions.where((t) {
      return t.parties.any((p) => p.personId == person.id);
    }).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    // Calculate opening balance before startDate
    int openingPaisa = 0;
    final priorTxs = personTxs.where((t) => t.date.isBefore(startDate));
    for (final t in priorTxs) {
      openingPaisa +=
          ContactLedgerCalculator.calculateDeltaForPerson(t, person.id);
    }

    // Build period line items
    final periodTxs = personTxs.where((t) {
      return !t.date.isBefore(startDate) && !t.date.isAfter(endDate);
    }).toList();

    int runningPaisa = openingPaisa;
    int totalDebitPaisa = 0;
    int totalCreditPaisa = 0;

    final lineItems = <StatementLineItem>[];

    for (final t in periodTxs) {
      final delta =
          ContactLedgerCalculator.calculateDeltaForPerson(t, person.id);
      final isDebit = delta > 0;
      final absPaisa = delta.abs();
      if (isDebit) {
        runningPaisa += absPaisa;
        totalDebitPaisa += absPaisa;
      } else {
        runningPaisa -= absPaisa;
        totalCreditPaisa += absPaisa;
      }

      final itemAmount =
          absPaisa > 0 ? Money.fromPaisa(absPaisa) : t.amount;

      lineItems.add(
        StatementLineItem(
          date: t.date,
          description: t.description,
          category: t.category,
          type: t.type,
          amount: itemAmount,
          isDebit: isDebit,
          runningBalance: Money.fromPaisa(runningPaisa),
          paymentMethod: t.paymentMethod,
          reference: t.relatedTransactionId,
        ),
      );
    }

    return StatementReportData(
      type: StatementType.personLedger,
      title: 'Ledger Statement for ${person.name}',
      subtitle: person.phone != null ? 'Phone: ${person.phone}' : 'Personal Ledger',
      startDate: startDate,
      endDate: endDate,
      targetPerson: person,
      openingBalance: Money.fromPaisa(openingPaisa),
      totalDebit: Money.fromPaisa(totalDebitPaisa),
      totalCredit: Money.fromPaisa(totalCreditPaisa),
      closingBalance: Money.fromPaisa(runningPaisa),
      items: lineItems,
      paymentDetails: paymentDetails,
    );
  }

  /// Builds a workspace or flatmates summary statement.
  ///
  /// Scheduled recurring bills falling inside the period are exposed
  /// separately via [StatementReportData.scheduledObligations] and never
  /// inflate recorded debit totals, repayment totals, or closing balances.
  static StatementReportData buildWorkspaceStatement({
    required Workspace workspace,
    required List<LedgerTransaction> allTransactions,
    required List<SharedExpense> sharedExpenses,
    required List<RecurringBill> recurringBills,
    StatementPeriod period = StatementPeriod.thisMonth,
    PaymentDetails? paymentDetails,
    DateTime? referenceDate,
    bool filterByWorkspace = true,
  }) {
    final now = referenceDate ?? DateTime.now();
    DateTime startDate;
    DateTime endDate = DateTime(now.year, now.month, now.day, 23, 59, 59);

    switch (period) {
      case StatementPeriod.thisMonth:
        startDate = DateTime(now.year, now.month, 1);
        break;
      case StatementPeriod.lastMonth:
        startDate = DateTime(now.year, now.month - 1, 1);
        endDate = DateTime(now.year, now.month, 0, 23, 59, 59);
        break;
      case StatementPeriod.allTime:
      case StatementPeriod.custom:
        startDate = DateTime(2020, 1, 1);
        break;
    }

    final wsTxs = allTransactions.where((t) {
      return (!filterByWorkspace || t.workspaceId == workspace.id) &&
          !t.date.isBefore(startDate) &&
          !t.date.isAfter(endDate);
    }).toList();

    final wsPeriodExpenses = sharedExpenses.where((e) {
      return (!filterByWorkspace || e.workspaceId == workspace.id) &&
          !e.date.isBefore(startDate) &&
          !e.date.isAfter(endDate);
    }).toList();

    final standaloneExpenses = selectStandaloneSharedExpenses(
      expenses: wsPeriodExpenses,
      transactions: wsTxs,
    );

    // Collect recorded entries (transactions + non-duplicate shared expenses)
    final rawEntries = <({
      DateTime date,
      String description,
      String? category,
      TransactionType type,
      Money amount,
      bool isDebit,
      PaymentMethod? paymentMethod,
      String? reference,
    })>[];

    for (final t in wsTxs) {
      final isExpenseOrDebt = t.type == TransactionType.expense ||
          t.type == TransactionType.sharedExpense ||
          t.type == TransactionType.debtGiven ||
          t.type == TransactionType.rentPayment;
      rawEntries.add((
        date: t.date,
        description: t.description,
        category: t.category,
        type: t.type,
        amount: t.amount,
        isDebit: isExpenseOrDebt,
        paymentMethod: t.paymentMethod,
        reference: t.relatedTransactionId,
      ));
    }

    for (final e in standaloneExpenses) {
      rawEntries.add((
        date: e.date,
        description: e.description,
        category: 'Shared Expense',
        type: TransactionType.sharedExpense,
        amount: e.totalAmount,
        isDebit: true,
        paymentMethod: null,
        reference: e.transactionId,
      ));
    }

    // Track recurring bills strictly as informational scheduled obligations.
    // Never fabricate cash payments or debit entries from unpaid due dates or
    // member isPaid flags.
    final scheduledObligations = <ScheduledBillObligation>[];
    for (final b in recurringBills) {
      if (filterByWorkspace && b.workspaceId != workspace.id) continue;
      if (b.nextDueDate.isBefore(startDate) || b.nextDueDate.isAfter(endDate)) {
        continue;
      }
      int unpaidPaisa = 0;
      int paidCount = 0;
      if (b.members.isEmpty) {
        unpaidPaisa = b.totalAmount.paisa;
      } else {
        for (final m in b.members) {
          if (m.isPaid) {
            paidCount++;
          } else {
            unpaidPaisa += m.shareAmount.paisa;
          }
        }
      }
      scheduledObligations.add(
        ScheduledBillObligation(
          title: b.title,
          category: b.category.name,
          dueDate: b.nextDueDate,
          totalAmount: b.totalAmount,
          unpaidAmount: Money.fromPaisa(unpaidPaisa),
          paidMembersCount: paidCount,
          totalMembersCount: b.members.length,
        ),
      );
    }
    scheduledObligations.sort((a, b) => a.dueDate.compareTo(b.dueDate));

    rawEntries.sort((a, b) => a.date.compareTo(b.date));

    int totalSpendPaisa = 0;
    int totalRepaidPaisa = 0;
    int runningPaisa = 0;

    final lineItems = <StatementLineItem>[];

    for (final entry in rawEntries) {
      if (entry.isDebit) {
        runningPaisa += entry.amount.paisa;
        totalSpendPaisa += entry.amount.paisa;
      } else {
        runningPaisa -= entry.amount.paisa;
        totalRepaidPaisa += entry.amount.paisa;
      }

      lineItems.add(
        StatementLineItem(
          date: entry.date,
          description: entry.description,
          category: entry.category,
          type: entry.type,
          amount: entry.amount,
          isDebit: entry.isDebit,
          runningBalance: Money.fromPaisa(runningPaisa),
          paymentMethod: entry.paymentMethod,
          reference: entry.reference,
        ),
      );
    }

    return StatementReportData(
      type: StatementType.workspaceSummary,
      title: '${workspace.name} Financial Summary',
      subtitle: '${workspace.type.name.toUpperCase()} Workspace',
      startDate: startDate,
      endDate: endDate,
      targetWorkspace: workspace,
      openingBalance: Money.fromPaisa(0),
      totalDebit: Money.fromPaisa(totalSpendPaisa),
      totalCredit: Money.fromPaisa(totalRepaidPaisa),
      closingBalance: Money.fromPaisa(runningPaisa),
      items: lineItems,
      scheduledObligations: scheduledObligations,
      paymentDetails: paymentDetails,
    );
  }
}
