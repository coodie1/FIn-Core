// ignore_for_file: curly_braces_in_flow_control_structures

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';

class SettlementService {
  SettlementService(
      {required this.transactions,
      required this.settlements,
      this.currentUserId = 'local-user'});
  final ITransactionRepository transactions;
  final ISettlementRepository settlements;
  final String currentUserId;

  Future<Money> balanceFor(String personId) async {
    var balance = 0;
    for (final transaction in await transactions.getAll()) {
      if (!transaction.parties.any((party) => party.personId == personId)) {
        continue;
      }
      switch (transaction.type) {
        case TransactionType.debtGiven:
          balance += transaction.amount.paisa;
          break;
        case TransactionType.repaymentReceived:
          balance -= transaction.amount.paisa;
          break;
        case TransactionType.debtReceived:
          balance -= transaction.amount.paisa;
          break;
        case TransactionType.repaymentGiven:
          balance += transaction.amount.paisa;
          break;
        default:
          break;
      }
    }
    return Money.fromPaisa(balance);
  }

  Future<({Settlement settlement, LedgerTransaction transaction})> settle(
      String personId, Money signedBalance,
      {String? workspaceId}) async {
    if (signedBalance.isZero) {
      throw ArgumentError('This contact has no outstanding balance.');
    }
    final amount = signedBalance.abs;
    final contactOwesUser = !signedBalance.isNegative;
    final settlement = Settlement(
      fromPersonId: contactOwesUser ? personId : currentUserId,
      toPersonId: contactOwesUser ? currentUserId : personId,
      amount: amount,
    );
    final transaction = LedgerTransaction(
      type: contactOwesUser
          ? TransactionType.repaymentReceived
          : TransactionType.repaymentGiven,
      description: 'Balance settled',
      amount: amount,
      workspaceId: workspaceId,
      parties: [
        TransactionParty(
            personId: personId,
            role: contactOwesUser ? PartyRole.payer : PartyRole.recipient)
      ],
      relatedTransactionId: settlement.id,
    );
    await settlements.save(settlement);
    try {
      await transactions.save(transaction);
    } catch (_) {
      await settlements.delete(settlement.id);
      rethrow;
    }
    return (settlement: settlement, transaction: transaction);
  }
}
