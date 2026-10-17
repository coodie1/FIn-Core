import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/nlp/rule_based_parser.dart';

void main() {
  final parser = RuleBasedParser();

  test('parses multi-payer dinner split with user and Ahmed contributions', () {
    const input =
        'we had dinner for rs3000 i gave 2500. ahmed gave 100rs. how much everyone needs to return to me and what amount i need to pay';
    final draft = parser.parse(input);

    expect(draft.multiPayerSplit, isNotNull);
    final split = draft.multiPayerSplit!;
    expect(split.totalAmount, Money.fromRupees(3000));
    expect(split.contributions['You'], Money.fromRupees(2500));
    expect(split.contributions['Ahmed'], Money.fromRupees(100));
    expect(split.participantCount, isNull);
    expect(split.remainingUnaccounted, Money.fromRupees(400));
    expect(draft.isComplete, isFalse);
    expect(
        draft.missingFields
            .any((f) => f.contains('How many people shared the dinner?')),
        isTrue);
    expect(
        draft.missingFields
            .any((f) => f.contains('400') && f.contains('Who covered it?')),
        isTrue);
  });

  test('calculates settlement correctly when participant count is 3', () {
    const input =
        'we had dinner for rs3000 i gave 2500. ahmed gave 100rs. how much everyone needs to return to me and what amount i need to pay';
    final draft = parser.parse(input);
    final split = draft.multiPayerSplit!;

    final splitWith3 = split.copyWith(participantCount: 3);
    final result = splitWith3.calculateSettlement();

    expect(result, isNotNull);
    expect(result!.userIsOwed, isTrue);
    expect(result.userNeedsToPay, isFalse);
    expect(result.userNetBalance, Money.fromRupees(1500));

    final ahmed = result.participants.firstWhere((p) => p.name == 'Ahmed');
    expect(ahmed.netBalance, Money.fromRupees(-900));
    expect(ahmed.owes, isTrue);
    expect(ahmed.absoluteDifference, Money.fromRupees(900));

    expect(result.transferInstructions,
        contains('Ahmed needs to return Rs 900 to You'));
  });

  test(
      'calculates settlement when remaining Rs 400 is assigned to 3rd person',
      () {
    const input =
        'we had dinner for rs3000 i gave 2500. ahmed gave 100rs. how much everyone needs to return to me and what amount i need to pay';
    final draft = parser.parse(input);
    final split = draft.multiPayerSplit!;

    final fullSplit = split.copyWith(
      participantCount: 3,
      contributions: {
        'You': Money.fromRupees(2500),
        'Ahmed': Money.fromRupees(100),
        'Person 3': Money.fromRupees(400),
      },
    );

    final result = fullSplit.calculateSettlement();
    expect(result, isNotNull);
    expect(result!.remainingUnaccounted, Money.fromPaisa(0));
    expect(result.userNetBalance, Money.fromRupees(1500));

    final ahmed = result.participants.firstWhere((p) => p.name == 'Ahmed');
    final p3 = result.participants.firstWhere((p) => p.name == 'Person 3');

    expect(ahmed.netBalance, Money.fromRupees(-900));
    expect(p3.netBalance, Money.fromRupees(-600));

    // What debtors owe must exactly equal what You get back!
    expect(ahmed.absoluteDifference + p3.absoluteDifference,
        Money.fromRupees(1500));
  });
}
