import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';

/// Pure domain calculation service for contact ledger balances,
/// transaction deltas, and settlement reconciliation.
///
/// Balance Convention:
/// - Positive (> 0): Contact owes money to user / workspace (Receivable).
/// - Negative (< 0): User / workspace owes money to contact (Payable).
/// - Zero (== 0): Fully settled / even.
class ContactLedgerCalculator {
  const ContactLedgerCalculator._();

  /// Calculates the signed paisa delta contributed by [transaction]
  /// to the ledger balance of [personId].
  ///
  /// Draft and cancelled transactions contribute 0.
  /// Transactions not involving [personId] contribute 0.
  /// Multi-party transactions attribute each party's specific amount.
  static int calculateDeltaForPerson(
      LedgerTransaction transaction, String personId) {
    if (transaction.status == TransactionStatus.cancelled ||
        transaction.status == TransactionStatus.draft) {
      return 0;
    }

    final personParties =
        transaction.parties.where((p) => p.personId == personId).toList();
    if (personParties.isEmpty) {
      return 0;
    }

    int totalDeltaPaisa = 0;
    for (final party in personParties) {
      final amountPaisa = party.amount?.paisa ?? transaction.amount.paisa;
      totalDeltaPaisa += _calculatePartyDelta(
        type: transaction.type,
        role: party.role,
        amountPaisa: amountPaisa,
      );
    }

    return totalDeltaPaisa;
  }

  static int _calculatePartyDelta({
    required TransactionType type,
    required PartyRole role,
    required int amountPaisa,
  }) {
    switch (type) {
      case TransactionType.debtGiven:
        // Loan given out: recipient owes money (+), payer lent money (-)
        return role == PartyRole.payer ? -amountPaisa : amountPaisa;

      case TransactionType.repaymentReceived:
        // Repayment received: payer paid money down (-), recipient received repayment (+)
        return role == PartyRole.recipient ? amountPaisa : -amountPaisa;

      case TransactionType.debtReceived:
        // Debt received/borrowed: creditor (payer/participant) lent money (-), recipient received loan (+)
        return role == PartyRole.recipient ? amountPaisa : -amountPaisa;

      case TransactionType.repaymentGiven:
        // Repayment given/paid back: recipient got money (+), payer paid money (-)
        return role == PartyRole.payer ? -amountPaisa : amountPaisa;

      case TransactionType.sharedExpense:
        // Shared bill: participant consumed their share (+), payer paid upfront (-)
        if (role == PartyRole.payer) return -amountPaisa;
        if (role == PartyRole.participant || role == PartyRole.recipient) {
          return amountPaisa;
        }
        return amountPaisa;

      case TransactionType.rentPayment:
      case TransactionType.invoicePayment:
        // Rent/invoice: payer paid down liability (-), recipient received (+)
        return role == PartyRole.recipient ? amountPaisa : -amountPaisa;

      case TransactionType.deposit:
        // Security deposit: payer provided deposit (-), recipient returned/received (+)
        return role == PartyRole.recipient ? amountPaisa : -amountPaisa;

      case TransactionType.refund:
        // Refund: recipient received refund (+), payer refunded (-)
        return role == PartyRole.recipient ? amountPaisa : -amountPaisa;

      case TransactionType.adjustment:
        return role == PartyRole.payer ? -amountPaisa : amountPaisa;

      case TransactionType.income:
        return role == PartyRole.recipient ? amountPaisa : -amountPaisa;

      case TransactionType.expense:
        return role == PartyRole.recipient ? amountPaisa : -amountPaisa;

      case TransactionType.transfer:
        return role == PartyRole.payer ? -amountPaisa : amountPaisa;
    }
  }

  /// Calculates the cumulative net balance in paisa for [personId] across [transactions].
  static int calculateNetPaisa({
    required String personId,
    required Iterable<LedgerTransaction> transactions,
  }) {
    int balance = 0;
    for (final tx in transactions) {
      balance += calculateDeltaForPerson(tx, personId);
    }
    return balance;
  }

  /// Calculates the cumulative net balance as [Money] for [personId].
  static Money calculateBalance({
    required String personId,
    required Iterable<LedgerTransaction> transactions,
  }) {
    return Money.fromPaisa(calculateNetPaisa(
      personId: personId,
      transactions: transactions,
    ));
  }

  /// Returns whether this transaction represents a debit (+) for [personId].
  static bool isDebitForPerson({
    required LedgerTransaction transaction,
    required String personId,
  }) {
    return calculateDeltaForPerson(transaction, personId) > 0;
  }

  /// Returns the absolute attributable amount for [personId] from [transaction].
  static Money attributableAmount({
    required LedgerTransaction transaction,
    required String personId,
  }) {
    final delta = calculateDeltaForPerson(transaction, personId);
    if (delta != 0) {
      return Money.fromPaisa(delta.abs());
    }
    final party =
        transaction.parties.where((p) => p.personId == personId).firstOrNull;
    if (party?.amount != null) {
      return party!.amount!;
    }
    return transaction.amount;
  }

  /// Calculates aggregate receivable and payable for a set of [personIds].
  ///
  /// Any positive contact balance is a receivable ("You will get").
  /// Any negative contact balance is a payable ("You will give").
  static ({int receivablePaisa, int payablePaisa})
      calculateReceivableAndPayable({
    required Iterable<String> personIds,
    required Iterable<LedgerTransaction> transactions,
  }) {
    int totalReceivable = 0;
    int totalPayable = 0;

    for (final personId in personIds) {
      final net =
          calculateNetPaisa(personId: personId, transactions: transactions);
      if (net > 0) {
        totalReceivable += net;
      } else if (net < 0) {
        totalPayable += -net;
      }
    }

    return (receivablePaisa: totalReceivable, payablePaisa: totalPayable);
  }
}
