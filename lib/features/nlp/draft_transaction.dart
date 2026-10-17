import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import 'multi_payer_split.dart';

enum NlpIntent {
  gaveMoney,
  gotMoney,
  sharedExpense,
  rentCollection,
  debtOwed,
  expense,
  ambiguous
}

class DraftTransaction {
  DraftTransaction(
      {required this.rawText,
      required this.intent,
      this.amount,
      this.personName,
      this.description,
      this.workspaceHint,
      this.date,
      this.missingFields = const [],
      this.confidence = 0.5,
      this.multiPayerSplit});
  final String rawText;
  final NlpIntent intent;
  final Money? amount;
  final String? personName, description, workspaceHint;
  final DateTime? date;
  final List<String> missingFields;
  final double confidence;
  final MultiPayerSplit? multiPayerSplit;

  bool get isComplete {
    if (multiPayerSplit != null) {
      return multiPayerSplit!.participantCount != null &&
          missingFields.isEmpty;
    }
    return missingFields.isEmpty &&
        amount != null &&
        (intent == NlpIntent.sharedExpense ||
            personName != null ||
            intent == NlpIntent.expense);
  }

  TransactionType get transactionType => switch (intent) {
        NlpIntent.gaveMoney || NlpIntent.debtOwed => TransactionType.debtGiven,
        NlpIntent.gotMoney => TransactionType.repaymentReceived,
        NlpIntent.sharedExpense => TransactionType.sharedExpense,
        NlpIntent.rentCollection => TransactionType.rentPayment,
        NlpIntent.expense => TransactionType.expense,
        NlpIntent.ambiguous => TransactionType.adjustment
      };
}
