import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/features/nlp/draft_transaction.dart';
import 'package:udhar_book/features/nlp/llm_gateway.dart';

Map<String, Object?> response({
  Object? amount = 500000,
  Object? intent = 'gaveMoney',
  Object? person = 'Ali',
  Object? confidence = 0.92,
}) =>
    {
      'schemaVersion': 1,
      'intent': intent,
      'amountInPaisa': amount,
      'personName': person,
      'description': 'Loan',
      'workspaceHint': null,
      'date': null,
      'missingFields': <String>[],
      'confidence': confidence,
    };

void main() {
  test('mock gateway produces an uncommitted validated draft', () async {
    final gateway = MockLlmGateway(response: response());
    final draft = await gateway.parseComplexPrompt('unclear phrase');
    expect(draft?.intent, NlpIntent.gaveMoney);
    expect(draft?.amount?.paisa, 500000);
    expect(draft?.rawText, 'unclear phrase');
    expect(draft?.isComplete, isTrue);
  });

  test('mock gateway defaults to no suggestion', () async {
    expect(await MockLlmGateway().parseComplexPrompt('unclear'), isNull);
  });

  test('rejects invalid schema, enum, amount range, and confidence', () async {
    for (final invalid in [
      {...response(), 'unexpected': true},
      response(intent: 'madeUp'),
      response(amount: 100000000000),
      response(confidence: 1.1),
      response(amount: 0),
    ]) {
      try {
        await MockLlmGateway(response: invalid).parseComplexPrompt('prompt');
        fail('Invalid draft response should be rejected.');
      } on FormatException {
        // Expected schema rejection.
      } on RangeError {
        // Expected Money bound rejection.
      }
    }
  });

  test('adds required clarifications when model omits contact or amount',
      () async {
    final noContact =
        await MockLlmGateway(response: response(person: null, amount: null))
            .parseComplexPrompt('gave money');
    expect(noContact?.missingFields, contains('What was the amount?'));
    expect(noContact?.missingFields, contains('Who did you pay?'));
    expect(noContact?.isComplete, isFalse);
  });
}
