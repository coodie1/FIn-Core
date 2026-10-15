import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/features/nlp/draft_transaction.dart';
import 'package:udhar_book/features/nlp/rule_based_parser.dart';

void main() {
  final parser = RuleBasedParser();

  test('benchmarks 50 Pakistani personal finance expressions', () {
    final cases = <(String, NlpIntent, int)>[
      ('Gave Ali 5k', NlpIntent.gaveMoney, 500000),
      ('Gave Ali 25000', NlpIntent.gaveMoney, 2500000),
      ('Gave Ali 1.5 lakh', NlpIntent.gaveMoney, 15000000),
      ('Gave Ali 2 crore', NlpIntent.gaveMoney, 2000000000),
      ('Gave Ali Rs. 500', NlpIntent.gaveMoney, 50000),
      ('Received PKR 1250.50 from Ahmed', NlpIntent.gotMoney, 125050),
      ('Lent Sara 10k', NlpIntent.gaveMoney, 1000000),
      ('Received from Bilal 750', NlpIntent.gotMoney, 75000),
      ('Paid 4.5k to Usman', NlpIntent.gaveMoney, 450000),
      ('Gave Hina 3 thousand', NlpIntent.gaveMoney, 300000),
      ('Gave Omar 8 hazar', NlpIntent.gaveMoney, 800000),
      ('Gave Noor 9 hazaar', NlpIntent.gaveMoney, 900000),
      ('Received 12k from Ahmed', NlpIntent.gotMoney, 1200000),
      ('Received Rs 2,500 from Sara', NlpIntent.gotMoney, 250000),
      ('Split dinner 5000', NlpIntent.sharedExpense, 500000),
      ('Gave Ali ko 3500 udhar diya', NlpIntent.gaveMoney, 350000),
      ('Ali ko 3500 udhar diya', NlpIntent.gaveMoney, 350000),
      ('Ahmed se 10k wapas mila', NlpIntent.gotMoney, 1000000),
      (
        'Kamre ka kiraya 25 hazar received from Ali',
        NlpIntent.gotMoney,
        2500000
      ),
      ('Dawat ka bill 12000 split karo', NlpIntent.sharedExpense, 1200000),
      ('Gave Ali 1k', NlpIntent.gaveMoney, 100000),
      ('Gave Ali 2k', NlpIntent.gaveMoney, 200000),
      ('Gave Ali 3k', NlpIntent.gaveMoney, 300000),
      ('Gave Ali 4k', NlpIntent.gaveMoney, 400000),
      ('Gave Ali 6k', NlpIntent.gaveMoney, 600000),
      ('Gave Ali 7k', NlpIntent.gaveMoney, 700000),
      ('Gave Ali 8k', NlpIntent.gaveMoney, 800000),
      ('Gave Ali 9k', NlpIntent.gaveMoney, 900000),
      ('Gave Ali 11k', NlpIntent.gaveMoney, 1100000),
      ('Gave Ali 15k', NlpIntent.gaveMoney, 1500000),
      ('Gave Ali 20k', NlpIntent.gaveMoney, 2000000),
      ('Gave Ali 25k', NlpIntent.gaveMoney, 2500000),
      ('Gave Ali 30k', NlpIntent.gaveMoney, 3000000),
      ('Gave Ali 40k', NlpIntent.gaveMoney, 4000000),
      ('Gave Ali 50k', NlpIntent.gaveMoney, 5000000),
      ('Gave Ali 60k', NlpIntent.gaveMoney, 6000000),
      ('Gave Ali 70k', NlpIntent.gaveMoney, 7000000),
      ('Gave Ali 80k', NlpIntent.gaveMoney, 8000000),
      ('Gave Ali 90k', NlpIntent.gaveMoney, 9000000),
      ('Gave Ali 100k', NlpIntent.gaveMoney, 10000000),
      ('Paid Rs. 125 to Ali', NlpIntent.gaveMoney, 12500),
      ('Received PKR 350.75 from Sara', NlpIntent.gotMoney, 35075),
      ('Received 500 from Ahmed', NlpIntent.gotMoney, 50000),
      ('Received 1 lakh from Bilal', NlpIntent.gotMoney, 10000000),
      ('Ali paid 20k rent', NlpIntent.rentCollection, 2000000),
      ('Rent Rs 3500 from Hina', NlpIntent.rentCollection, 350000),
      ('Split grocery bill 2200', NlpIntent.sharedExpense, 220000),
      ('Divide trip cost 8k', NlpIntent.sharedExpense, 800000),
      ('Spent 900 on transport', NlpIntent.expense, 90000),
      ('Paid 1200 for groceries', NlpIntent.expense, 120000),
      ('Ali owes me 5k', NlpIntent.debtOwed, 500000),
      ('Got back 2k from Sara', NlpIntent.gotMoney, 200000),
      ('Received rent 18k from Ahmed', NlpIntent.rentCollection, 1800000),
      ('Bijli bill 12000 split', NlpIntent.sharedExpense, 1200000),
      ('Gave Omar Rs 99.99', NlpIntent.gaveMoney, 9999),
    ];
    expect(cases.length, greaterThanOrEqualTo(50));
    for (final (phrase, intent, paisa) in cases) {
      final draft = parser.parse(phrase);
      expect(draft.intent, intent, reason: phrase);
      expect(draft.amount?.paisa, paisa, reason: phrase);
      if (!draft.isComplete) {
        // Keep field details in the failure reason for actionable corpus edits.
        fail(
            '$phrase incomplete: person=${draft.personName}, amount=${draft.amount}, missing=${draft.missingFields}');
      }
    }
  });

  test('extracts relative and explicit dates', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    expect(parser.parse('Gave Ali 500 today').date, today);
    expect(parser.parse('Gave Ali 500 yesterday').date,
        today.subtract(const Duration(days: 1)));
    expect(parser.parse('Gave Ali 500 parson').date,
        today.subtract(const Duration(days: 2)));
    expect(
        parser.parse('Gave Ali 500 last Friday').date,
        today.subtract(Duration(
            days: (today.weekday - DateTime.friday + 7) % 7 == 0
                ? 7
                : (today.weekday - DateTime.friday + 7) % 7)));
    expect(parser.parse('Gave Ali 500 3 days ago').date,
        today.subtract(const Duration(days: 3)));
    final explicit = parser.parse('Gave Ali 500 14 August').date!;
    expect(explicit.month, 8);
    expect(explicit.day, 14);
  });

  test('incomplete prompts request clarification and remain drafts', () {
    for (final prompt in ['Gave money', 'Paid 5000', 'Received rent']) {
      final draft = parser.parse(prompt);
      expect(draft.isComplete, isFalse, reason: prompt);
      expect(
          draft.amount,
          prompt == 'Gave money' || prompt == 'Received rent'
              ? isNull
              : isNotNull,
          reason: prompt);
      expect(draft.missingFields, isNotEmpty, reason: prompt);
    }
    expect(
        parser.parse('Paid 5000').missingFields, contains('Who did you pay?'));
  });
}
