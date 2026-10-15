import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';

void main() {
  test('person and transaction JSON round-trip with schema', () {
    final person = Person(name: 'Ali Khan', phone: '+92 300 1111111');
    expect(Person.fromJson(person.toJson()).id, person.id);
    final tx = LedgerTransaction(type: TransactionType.debtGiven, description: 'Lunch', amount: Money.fromRupees(500), parties: [TransactionParty(personId: person.id, role: PartyRole.recipient)]);
    expect(LedgerTransaction.fromJson(tx.toJson()).parties.single.personId, person.id);
    expect(() => Person.fromJson({...person.toJson(), 'schemaVersion': 4}), throwsFormatException);
  });
}
