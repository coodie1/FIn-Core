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

  test('parses Roman Urdu intents and people', () {
    final gave = parser.parse('Ali ko 5000 udhar diya');
    expect(gave.intent, NlpIntent.gaveMoney);
    expect(gave.amount?.paisa, 500000);
    expect(gave.personName, 'Ali');
    final received = parser.parse('Ahmed se 8000 wapas mila');
    expect(received.intent, NlpIntent.gotMoney);
    expect(received.amount?.paisa, 800000);
    expect(received.personName, 'Ahmed');
    expect(
        parser.parse('Kamre ka kiraya 30k').intent, NlpIntent.rentCollection);
    expect(parser.parse('Bijli ka bill 12000 split').intent,
        NlpIntent.sharedExpense);
  });

  test('extracts relative and explicit dates', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    expect(parser.parse('Gave Ali 500 yesterday').date,
        today.subtract(const Duration(days: 1)));
    expect(parser.parse('Received 500 parson').date,
        today.subtract(const Duration(days: 2)));
    expect(parser.parse('Spent 500 last week').date,
        today.subtract(const Duration(days: 7)));
    expect(parser.parse('Gave Ali 500 today').date, today);
    final explicit = parser.parse('Gave Ali 500 on 15 Oct').date!;
    expect(explicit.month, 10);
    expect(explicit.day, 15);
    expect(explicit.isAfter(today), isFalse);
  });
}
