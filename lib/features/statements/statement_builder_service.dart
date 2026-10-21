import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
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
      final isDebit = _isDebitForPerson(t, person.id);
      if (isDebit) {
        openingPaisa += t.amount.paisa;
      } else {
        openingPaisa -= t.amount.paisa;
      }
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
      final isDebit = _isDebitForPerson(t, person.id);
      if (isDebit) {
        runningPaisa += t.amount.paisa;
        totalDebitPaisa += t.amount.paisa;
      } else {
        runningPaisa -= t.amount.paisa;
        totalCreditPaisa += t.amount.paisa;
      }

      lineItems.add(
        StatementLineItem(
          date: t.date,
          description: t.description,
          category: t.category,
          type: t.type,
          amount: t.amount,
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

  /// Builds a workspace or flatmates summary statement
  static StatementReportData buildWorkspaceStatement({
    required Workspace workspace,
    required List<LedgerTransaction> allTransactions,
    required List<SharedExpense> sharedExpenses,
    required List<RecurringBill> recurringBills,
    StatementPeriod period = StatementPeriod.thisMonth,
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

    final wsTxs = allTransactions.where((t) {
      return t.workspaceId == workspace.id &&
          !t.date.isBefore(startDate) &&
          !t.date.isAfter(endDate);
    }).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    int totalSpendPaisa = 0;
    int totalRepaidPaisa = 0;
    int runningPaisa = 0;

    final lineItems = <StatementLineItem>[];

    for (final t in wsTxs) {
      final isExpenseOrDebt = t.type == TransactionType.expense ||
          t.type == TransactionType.sharedExpense ||
          t.type == TransactionType.debtGiven ||
          t.type == TransactionType.rentPayment;

      if (isExpenseOrDebt) {
        runningPaisa += t.amount.paisa;
        totalSpendPaisa += t.amount.paisa;
      } else {
        runningPaisa -= t.amount.paisa;
        totalRepaidPaisa += t.amount.paisa;
      }

      lineItems.add(
        StatementLineItem(
          date: t.date,
          description: t.description,
          category: t.category,
          type: t.type,
          amount: t.amount,
          isDebit: isExpenseOrDebt,
          runningBalance: Money.fromPaisa(runningPaisa),
          paymentMethod: t.paymentMethod,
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
      paymentDetails: paymentDetails,
    );
  }

  static bool _isDebitForPerson(LedgerTransaction t, String personId) {
    if (t.type == TransactionType.debtGiven) return true;
    if (t.type == TransactionType.repaymentReceived) return false;
    if (t.type == TransactionType.debtReceived) return false;
    if (t.type == TransactionType.repaymentGiven) return true;

    // By party role
    final party = t.parties.where((p) => p.personId == personId).firstOrNull;
    if (party != null) {
      if (party.role == PartyRole.recipient) return true;
      if (party.role == PartyRole.payer) return false;
    }

    return true;
  }
}
