import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import 'contact_ledger_calculator.dart';

class SettlementService {
  SettlementService(
      {required this.transactions,
      required this.settlements,
      this.currentUserId = 'local-user'});
  final ITransactionRepository transactions;
  final ISettlementRepository settlements;
  final String currentUserId;

  Future<Money> balanceFor(String personId) async {
    final all = await transactions.getAll();
    return ContactLedgerCalculator.calculateBalance(
      personId: personId,
      transactions: all,
    );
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
            role: contactOwesUser ? PartyRole.payer : PartyRole.recipient,
            amount: amount)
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
