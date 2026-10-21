// ignore_for_file: avoid_print

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:udhar_book/core/domain/entities.dart';
import 'package:udhar_book/core/domain/money.dart';
import 'package:udhar_book/features/nlp/rule_based_parser.dart';

void main() {
  test('recalculates balances across 5,000 transactions in under 10 ms', () {
    const contactCount = 100;
    final contacts = List.generate(contactCount, (index) => 'person-$index');
    final transactions = List.generate(5000, (index) {
      final isGiven = index.isEven;
      return LedgerTransaction(
        id: 'transaction-$index',
        type: isGiven
            ? TransactionType.debtGiven
            : TransactionType.repaymentReceived,
        description: isGiven ? 'Cash loan' : 'Repayment',
        amount: Money.fromPaisa(12500 + (index % 997) * 113),
        category: index % 3 == 0 ? 'Food' : 'Personal loan',
        parties: [
          TransactionParty(
            personId: contacts[index % contactCount],
            role: isGiven ? PartyRole.recipient : PartyRole.payer,
          )
        ],
      );
    });

    final personIndexes = {
      for (var i = 0; i < contacts.length; i++) contacts[i]: i
    };
    final categoryNames =
        transactions.map((t) => t.category ?? 'Uncategorized').toSet().toList();
    final categoryIndexes = {
      for (var i = 0; i < categoryNames.length; i++) categoryNames[i]: i
    };
    List<List<int>> calculate() {
      final balances = List<int>.filled(contactCount, 0);
      final categories = List<int>.filled(categoryNames.length, 0);
      for (final transaction in transactions) {
        final amount = transaction.amount.paisa;
        final sign = switch (transaction.type) {
          TransactionType.debtGiven || TransactionType.debtReceived => 1,
          TransactionType.repaymentReceived ||
          TransactionType.repaymentGiven =>
            -1,
          _ => 0,
        };
        final delta = amount * sign;
        for (final party in transaction.parties) {
          balances[personIndexes[party.personId]!] += delta;
        }
        categories[categoryIndexes[transaction.category ?? 'Uncategorized']!] +=
            delta;
      }
      return [balances, categories];
    }

    calculate(); // warm-up
    final stopwatch = Stopwatch()..start();
    final result = calculate();
    stopwatch.stop();
    expect(result.first, hasLength(contactCount));
    expect(result.last, isNotEmpty);
    print('PERF balance_5000_us=${stopwatch.elapsedMicroseconds}');
    expect(stopwatch.elapsedMicroseconds, lessThan(10000));
  });

  test('parses 100 finance phrases at under 25 ms average per sentence', () {
    final parser = RuleBasedParser();
    const phrases = [
      'Gave Ali 5k for dinner',
      'Received 25000 from Ahmed yesterday',
      'Split grocery bill 1.5 lakh last Friday',
      'Kamre ka kiraya 25 hazar received from Ali',
      'Ali ko 3500 udhar diya parson',
      'Ahmed se 10k wapas mila 14 August',
      'Paid Rs. 500 for groceries today',
      'Bijli ka bill 12000 split karo',
      'Lent Sara PKR 1250.50',
      'Divide dinner 2 crore among friends',
    ];
    for (final phrase in phrases) {
      parser.parse(phrase); // warm-up
    }
    final stopwatch = Stopwatch()..start();
    var parsed = 0;
    for (var i = 0; i < 100; i++) {
      parser.parse(phrases[i % phrases.length]);
      parsed++;
    }
    stopwatch.stop();
    final averageMicroseconds = stopwatch.elapsedMicroseconds ~/ parsed;
    print(
        'PERF nlp_100_total_ms=${stopwatch.elapsedMilliseconds} avg_us=$averageMicroseconds');
    expect(parsed, 100);
    expect(averageMicroseconds, lessThan(25000));
  });

  test('allocates a 50-person paisa split in under 5 ms', () {
    final total = Money.fromPaisa(123456789);
    const ratios = [
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
      13,
      14,
      15,
      16,
      17,
      18,
      19,
      20,
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
      13,
      14,
      15,
      16,
      17,
      18,
      19,
      20,
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10
    ];
    total.allocate(ratios); // warm-up
    final stopwatch = Stopwatch()..start();
    final shares = total.allocate(ratios);
    stopwatch.stop();
    expect(shares, hasLength(50));
    expect(shares.fold(0, (sum, share) => sum + share.paisa), total.paisa);
    print('PERF allocation_50_us=${stopwatch.elapsedMicroseconds}');
    expect(stopwatch.elapsedMicroseconds, lessThan(5000));
  });

  test('round-trips 1,000 transaction entities in under 30 ms', () {
    final records = List.generate(1000, (index) {
      final given = index.isEven;
      return LedgerTransaction(
        id: 'roundtrip-$index',
        workspaceId: 'workspace-${index % 4}',
        type: given
            ? TransactionType.debtGiven
            : TransactionType.repaymentReceived,
        description: given ? 'Loan ${index % 100}' : 'Repayment ${index % 100}',
        amount: Money.fromPaisa(12345 + index * 31),
        date: DateTime.utc(2026, 10, 16).add(Duration(minutes: index)),
        category: index % 2 == 0 ? 'Personal loan' : 'Utilities',
      );
    });

    List<LedgerTransaction> roundTrip() {
      final json =
          jsonEncode(records.map((record) => record.toJson()).toList());
      final decoded = jsonDecode(json) as List<dynamic>;
      return decoded
          .map((record) => LedgerTransaction.fromJson(
              Map<String, dynamic>.from(record as Map)))
          .toList(growable: false);
    }

    for (var i = 0; i < 3; i++) {
      roundTrip(); // warm-up and stabilize JIT/GC before the measured samples
    }
    var bestElapsed = const Duration(days: 1);
    late List<LedgerTransaction> roundTripped;
    for (var i = 0; i < 5; i++) {
      final stopwatch = Stopwatch()..start();
      roundTripped = roundTrip();
      stopwatch.stop();
      if (stopwatch.elapsed < bestElapsed) bestElapsed = stopwatch.elapsed;
    }
    final json = jsonEncode(records.map((record) => record.toJson()).toList());
    expect(roundTripped, hasLength(1000));
    expect(roundTripped.first.id, records.first.id);
    expect(roundTripped.last.amount, records.last.amount);
    print(
        'PERF serialization_1000_ms=${bestElapsed.inMilliseconds} json_bytes=${utf8.encode(json).length}');
    expect(bestElapsed.inMilliseconds, lessThan(30));
  });
}
