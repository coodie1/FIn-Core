import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';

enum ImportedItemDirection {
  gave, // User gave money -> Contact owes user (TransactionType.debtGiven)
  received, // User received money -> Repayment (TransactionType.repaymentReceived)
  expense, // General expense (TransactionType.expense)
  ambiguous, // Direction is unknown, needs user choice
}

enum AmbiguityType {
  none,
  directionAmbiguous,
  amountTypo,
  amountUncertain,
  missingPerson,
}

class ImportedNoteItem {
  ImportedNoteItem({
    required this.id,
    required this.rawLine,
    this.personName,
    this.matchedPersonId,
    this.amount,
    this.alternativeAmounts = const [],
    this.direction = ImportedItemDirection.ambiguous,
    this.description = '',
    this.category,
    this.date,
    this.confidence = 0.5,
    this.ambiguityType = AmbiguityType.none,
    this.ambiguityQuestion,
    this.isSelected = true,
  });

  final String id;
  final String rawLine;
  String? personName;
  String? matchedPersonId;
  Money? amount;
  List<Money> alternativeAmounts;
  ImportedItemDirection direction;
  String description;
  String? category;
  DateTime? date;
  double confidence;
  AmbiguityType ambiguityType;
  String? ambiguityQuestion;
  bool isSelected;

  bool get isResolved =>
      amount != null &&
      !amount!.isZero &&
      direction != ImportedItemDirection.ambiguous &&
      (direction == ImportedItemDirection.expense ||
          (personName != null && personName!.trim().isNotEmpty));

  TransactionType toTransactionType() {
    switch (direction) {
      case ImportedItemDirection.gave:
        return TransactionType.debtGiven;
      case ImportedItemDirection.received:
        return TransactionType.repaymentReceived;
      case ImportedItemDirection.expense:
        return TransactionType.expense;
      case ImportedItemDirection.ambiguous:
        return TransactionType.debtGiven; // fallback
    }
  }

  ImportedNoteItem copyWith({
    String? personName,
    String? matchedPersonId,
    Money? amount,
    List<Money>? alternativeAmounts,
    ImportedItemDirection? direction,
    String? description,
    String? category,
    DateTime? date,
    double? confidence,
    AmbiguityType? ambiguityType,
    String? ambiguityQuestion,
    bool? isSelected,
  }) {
    return ImportedNoteItem(
      id: id,
      rawLine: rawLine,
      personName: personName ?? this.personName,
      matchedPersonId: matchedPersonId ?? this.matchedPersonId,
      amount: amount ?? this.amount,
      alternativeAmounts: alternativeAmounts ?? this.alternativeAmounts,
      direction: direction ?? this.direction,
      description: description ?? this.description,
      category: category ?? this.category,
      date: date ?? this.date,
      confidence: confidence ?? this.confidence,
      ambiguityType: ambiguityType ?? this.ambiguityType,
      ambiguityQuestion: ambiguityQuestion ?? this.ambiguityQuestion,
      isSelected: isSelected ?? this.isSelected,
    );
  }
}
