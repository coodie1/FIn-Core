// ignore_for_file: annotate_overrides

import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/data/services/settlement_service.dart';
import 'package:udhar_book/domain/repositories/repositories.dart';

class TxRepo implements ITransactionRepository {
  final List<LedgerTransaction> rows = [];
  @override
  Future<List<LedgerTransaction>> getAll({String? workspaceId}) async => rows
      .where((t) => workspaceId == null || t.workspaceId == workspaceId)
      .toList();
  @override
  Future<LedgerTransaction?> getById(String id) async =>
      rows.where((t) => t.id == id).firstOrNull;
  @override
  Future<void> save(LedgerTransaction value) async => rows.add(value);
  @override
  Future<void> delete(String id) async => rows.removeWhere((t) => t.id == id);
}

class SettlementRepo implements ISettlementRepository {
  final List<Settlement> rows = [];
  @override
  Future<List<Settlement>> getAll() async => rows;
  @override
  Future<void> save(Settlement value) async => rows.add(value);
  @override
  Future<void> delete(String id) async => rows.removeWhere((s) => s.id == id);
}

void main() {
  test('settles receivable and payable balances to exact zero', () async {
    final tx = TxRepo();
    final settlements = SettlementRepo();
    final service =
        SettlementService(transactions: tx, settlements: settlements);
    const contactId = 'person-1';
    await tx.save(LedgerTransaction(
        type: TransactionType.debtGiven,
        description: 'Loan',
        amount: Money.fromRupees(3000),
        parties: const [
          TransactionParty(personId: contactId, role: PartyRole.recipient)
        ]));
    await tx.save(LedgerTransaction(
        type: TransactionType.repaymentReceived,
        description: 'Partial repayment',
        amount: Money.fromRupees(500),
        parties: const [
          TransactionParty(personId: contactId, role: PartyRole.payer)
        ]));
    final receivable = await service.balanceFor(contactId);
    expect(receivable, Money.fromRupees(2500));
    final received =
        await service.settle(contactId, receivable, workspaceId: 'workspace-1');
    expect(received.transaction.type, TransactionType.repaymentReceived);
    expect(received.transaction.workspaceId, 'workspace-1');
    expect(received.settlement.fromPersonId, contactId);
    expect(await service.balanceFor(contactId), Money.fromPaisa(0));

    await tx.save(LedgerTransaction(
        type: TransactionType.debtReceived,
        description: 'Borrowed',
        amount: Money.fromRupees(1200),
        parties: const [
          TransactionParty(personId: contactId, role: PartyRole.payer)
        ]));
    final payable = await service.balanceFor(contactId);
    expect(payable, Money.fromRupees(-1200));
    final paid = await service.settle(contactId, payable);
    expect(paid.transaction.type, TransactionType.repaymentGiven);
    expect(paid.settlement.toPersonId, contactId);
    expect(await service.balanceFor(contactId), Money.fromPaisa(0));
    expect(settlements.rows.length, 2);
  });
}
