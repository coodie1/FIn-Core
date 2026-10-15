import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/data/repositories/hive_repositories.dart';

void main() {
  late Directory tempDir;
  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('udharbook-hive-test-');
    Hive.init(tempDir.path);
  });
  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });
  test('person and transaction repositories support create, read, list and delete', () async {
    final pb = await Hive.openBox<String>('people');
    final tb = await Hive.openBox<String>('transactions');
    final people = HivePersonRepository(pb);
    final txs = HiveTransactionRepository(tb);
    final person = Person(name: 'Ahmed');
    await people.save(person);
    expect((await people.getById(person.id))?.name, 'Ahmed');
    expect((await people.getAll()).length, 1);
    await people.delete(person.id);
    expect(await people.getById(person.id), isNull);
    final tx = LedgerTransaction(type: TransactionType.debtGiven, description: 'Loan', amount: Money.fromRupees(100), parties: [TransactionParty(personId: person.id, role: PartyRole.recipient)]);
    await txs.save(tx);
    expect((await txs.getAll()).single.amount, Money.fromRupees(100));
    expect((await txs.getById(tx.id))?.id, tx.id);
    await txs.delete(tx.id);
    expect(await txs.getById(tx.id), isNull);
  });
}
