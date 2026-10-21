import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';

enum StatementType {
  personLedger,
  workspaceSummary,
}

enum StatementPeriod {
  allTime,
  thisMonth,
  lastMonth,
  custom,
}

class StatementLineItem {
  const StatementLineItem({
    required this.date,
    required this.description,
    this.category,
    this.type,
    required this.amount,
    required this.isDebit, // true if user gave money / contact owes; false if received / repaid
    required this.runningBalance,
    this.paymentMethod,
    this.reference,
  });

  final DateTime date;
  final String description;
  final String? category;
  final TransactionType? type;
  final Money amount;
  final bool isDebit;
  final Money runningBalance;
  final PaymentMethod? paymentMethod;
  final String? reference;
}

class PaymentDetails {
  const PaymentDetails({
    this.raastId,
    this.bankName,
    this.accountNumber,
    this.accountTitle,
    this.jazzCashNumber,
    this.easyPaisaNumber,
    this.note,
  });

  final String? raastId;
  final String? bankName;
  final String? accountNumber;
  final String? accountTitle;
  final String? jazzCashNumber;
  final String? easyPaisaNumber;
  final String? note;

  bool get hasDetails =>
      (raastId != null && raastId!.trim().isNotEmpty) ||
      (bankName != null && bankName!.trim().isNotEmpty) ||
      (accountNumber != null && accountNumber!.trim().isNotEmpty) ||
      (jazzCashNumber != null && jazzCashNumber!.trim().isNotEmpty) ||
      (easyPaisaNumber != null && easyPaisaNumber!.trim().isNotEmpty);
}

class StatementReportData {
  StatementReportData({
    required this.type,
    required this.title,
    required this.subtitle,
    required this.startDate,
    required this.endDate,
    this.targetPerson,
    this.targetWorkspace,
    required this.openingBalance,
    required this.totalDebit,
    required this.totalCredit,
    required this.closingBalance,
    required this.items,
    this.paymentDetails,
    DateTime? generatedAt,
  }) : generatedAt = generatedAt ?? DateTime.now();

  final StatementType type;
  final String title;
  final String subtitle;
  final DateTime startDate;
  final DateTime endDate;
  final Person? targetPerson;
  final Workspace? targetWorkspace;
  final Money openingBalance;
  final Money totalDebit; // Money given out / expenses
  final Money totalCredit; // Money received / repayments
  final Money closingBalance;
  final List<StatementLineItem> items;
  final PaymentDetails? paymentDetails;
  final DateTime generatedAt;

  bool get isReceivable => closingBalance.paisa > 0;
  bool get isPayable => closingBalance.paisa < 0;
  bool get isSettled => closingBalance.isZero;
}
