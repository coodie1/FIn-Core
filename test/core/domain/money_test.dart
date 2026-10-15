import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/money.dart';

void main() {
  group('Money', () {
    test('adds, subtracts and formats exact paisa', () {
      expect((Money.fromRupees(25000) + Money.fromPaisa(50)).formatted, 'Rs 25,000.50');
      expect((Money.fromRupees(2) - Money.fromRupees(5)).paisa, -300);
    });
    test('checks value and operation bounds', () {
      expect(() => Money.fromPaisa(Money.maxPaisa + 1), throwsRangeError);
      expect(() => Money.fromPaisa(Money.maxPaisa) + Money.fromPaisa(1), throwsRangeError);
    });
    test('allocates remainder by largest remainder, preserving total', () {
      final result = Money.fromRupees(100).allocate([1, 1, 1]);
      expect(result.map((m) => m.paisa), [3334, 3333, 3333]);
      expect(result.fold(0, (s, m) => s + m.paisa), 10000);
    });
    test('supports zero weights, negative totals and deterministic ties', () {
      expect(Money.fromPaisa(2).allocate([0, 1, 1]).map((m) => m.paisa), [0, 1, 1]);
      expect(Money.fromPaisa(-2).allocate([1, 1]).map((m) => m.paisa), [-1, -1]);
      expect(Money.fromPaisa(1).allocate([1, 1, 1]).map((m) => m.paisa), [1, 0, 0]);
      expect(() => Money.fromPaisa(1).allocate([0, 0]), throwsArgumentError);
    });
    test('round trips versioned json', () => expect(Money.fromJson(Money.fromRupees(80).toJson()), Money.fromRupees(80)));
  });
}
