import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/features/nlp/rule_based_parser.dart';
import 'package:udhar_book/features/nlp/draft_transaction.dart';

void main() {
  final parser = RuleBasedParser();
  test('parses common amounts and intents', () {
    final cases = <(String, NlpIntent, int)>[
      ('Gave Ali 5000 for dinner', NlpIntent.gaveMoney, 500000),
      ('I gave 5k to Ali', NlpIntent.gaveMoney, 500000),
      ('Lent Ahmed Rs 2,500', NlpIntent.gaveMoney, 250000),
      ('Received 25000 from Ahmed', NlpIntent.gotMoney, 2500000),
      ('Ahmed paid 20k rent', NlpIntent.rentCollection, 2000000),
      ('Rent Rs. 35,000 from Sara', NlpIntent.rentCollection, 3500000),
      ('Split 12000 dinner with Ali', NlpIntent.sharedExpense, 1200000),
      ('Dinner split 1.5 lakh', NlpIntent.sharedExpense, 15000000),
      ('Paid Rs 500 for groceries', NlpIntent.expense, 50000),
      ('Ali owes me 7k', NlpIntent.debtOwed, 700000),
      ('Received PKR 5,000.50 from Ahmed', NlpIntent.gotMoney, 500050),
    ];
    for (final (text, intent, paisa) in cases) {
      final draft = parser.parse(text);
      expect(draft.intent, intent, reason: text);
      expect(draft.amount?.paisa, paisa, reason: text);
    }
  });
  test('asks for missing amount and person and leaves draft uncommitted', () {
    final draft = parser.parse('I gave money');
    expect(draft.amount, isNull);
    expect(draft.missingFields, contains('What was the amount?'));
    expect(draft.isComplete, isFalse);
  });
}
