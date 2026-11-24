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

  test('settles shared expense participant debt to exact zero without affecting other participants', () async {
    final tx = TxRepo();
    final settlements = SettlementRepo();
    final service =
        SettlementService(transactions: tx, settlements: settlements);
    const personA = 'person-a';
    const personB = 'person-b';

    // Shared expense of Rs 4000: A's share is Rs 1500, B's share is Rs 2500
    await tx.save(LedgerTransaction(
      type: TransactionType.sharedExpense,
      description: 'Groceries',
      amount: Money.fromRupees(4000),
      parties: [
        TransactionParty(personId: personA, role: PartyRole.participant, amount: Money.fromRupees(1500)),
        TransactionParty(personId: personB, role: PartyRole.participant, amount: Money.fromRupees(2500)),
      ],
    ));

    expect(await service.balanceFor(personA), Money.fromRupees(1500));
    expect(await service.balanceFor(personB), Money.fromRupees(2500));

    // Settle Person A's balance
    final balanceA = await service.balanceFor(personA);
    final settlementA = await service.settle(personA, balanceA);
    expect(settlementA.transaction.type, TransactionType.repaymentReceived);
    expect(settlementA.settlement.fromPersonId, personA);

    // Person A is now at exact zero; Person B remains at Rs 2500
    expect(await service.balanceFor(personA), Money.fromPaisa(0));
    expect(await service.balanceFor(personB), Money.fromRupees(2500));
  });

  test('2-party settlement between two contacts reconciles symmetrically', () async {
    final tx = TxRepo();
    final settlements = SettlementRepo();
    final service =
        SettlementService(transactions: tx, settlements: settlements);
    const debtor = 'debtor-1';
    const creditor = 'creditor-1';

    // Debtor owes Rs 1000 from a loan
    await tx.save(LedgerTransaction(
      type: TransactionType.debtGiven,
      description: 'Debt',
      amount: Money.fromRupees(1000),
      parties: const [TransactionParty(personId: debtor, role: PartyRole.recipient)],
    ));

    // Creditor is owed Rs 1000 from borrowed funds
    await tx.save(LedgerTransaction(
      type: TransactionType.debtReceived,
      description: 'Borrowed',
      amount: Money.fromRupees(1000),
      parties: const [TransactionParty(personId: creditor, role: PartyRole.payer)],
    ));

    expect(await service.balanceFor(debtor), Money.fromRupees(1000));
    expect(await service.balanceFor(creditor), Money.fromRupees(-1000));

    // Debtor pays Creditor Rs 1000 directly
    await tx.save(LedgerTransaction(
      type: TransactionType.repaymentReceived,
      description: 'Debtor paid Creditor directly',
      amount: Money.fromRupees(1000),
      parties: [
        TransactionParty(personId: debtor, role: PartyRole.payer, amount: Money.fromRupees(1000)),
        TransactionParty(personId: creditor, role: PartyRole.recipient, amount: Money.fromRupees(1000)),
      ],
    ));

    // Both contacts must be at exact zero
    expect(await service.balanceFor(debtor), Money.fromPaisa(0));
    expect(await service.balanceFor(creditor), Money.fromPaisa(0));
  });

  test('settling zero balance throws ArgumentError', () async {
    final tx = TxRepo();
    final settlements = SettlementRepo();
    final service =
        SettlementService(transactions: tx, settlements: settlements);
    expect(
      () => service.settle('person-x', Money.fromPaisa(0)),
      throwsArgumentError,
    );
  });
}
