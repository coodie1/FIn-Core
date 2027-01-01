import '../../../core/domain/entities.dart';
import '../../../core/domain/money.dart';
import '../shared_expense_calc_engine.dart';
import '../shared_expense_models.dart';

/// Pure-Dart immutable snapshot & draft calculation helper for Phase 8E.2
/// expense entry, Who Paid, and Split Expense flows.
///
/// Reuses [SharedExpenseCalcEngine] and integer-paisa [Money] exclusively —
/// never duplicates domain math or uses floating-point currency values.
class ExpenseDraftState {
  ExpenseDraftState({
    required this.amountPaisa,
    required this.description,
    required this.category,
    required this.date,
    required this.workspaceId,
    required this.isMultiplePayers,
    required this.singlePayerId,
    required Set<String> selectedPayerIds,
    required Map<String, int> payerAmountsPaisa,
    required this.splitType,
    required Set<String> includedPersonIds,
    required Map<String, int> unequalPaisa,
    required Map<String, int> percentBasisPoints,
    required Map<String, int> shares,
  })  : selectedPayerIds = Set<String>.from(selectedPayerIds),
        payerAmountsPaisa = Map<String, int>.from(payerAmountsPaisa),
        includedPersonIds = Set<String>.from(includedPersonIds),
        unequalPaisa = Map<String, int>.from(unequalPaisa),
        percentBasisPoints = Map<String, int>.from(percentBasisPoints),
        shares = Map<String, int>.from(shares);

  factory ExpenseDraftState.initial({
    required List<Person> people,
    required String workspaceId,
    required DateTime date,
    String? currentUserPersonId,
  }) {
    final defaultSelf = currentUserPersonId != null &&
            people.any((p) => p.id == currentUserPersonId)
        ? currentUserPersonId
        : people.first.id;

    final initialGroup = people.take(4).map((p) => p.id).toSet();
    final includedOrdered = initialGroup.toList();
    final equalBps = _allocateEqualBasisPoints(includedOrdered.length);

    final pctBps = <String, int>{};
    final sharesMap = <String, int>{};
    final unequalMap = <String, int>{};
    for (var i = 0; i < includedOrdered.length; i++) {
      final id = includedOrdered[i];
      pctBps[id] = equalBps[i];
      sharesMap[id] = 1;
      unequalMap[id] = 0;
    }

    return ExpenseDraftState(
      amountPaisa: 0,
      description: '',
      category: 'Food & Dining',
      date: date,
      workspaceId: workspaceId,
      isMultiplePayers: false,
      singlePayerId: defaultSelf,
      selectedPayerIds: {defaultSelf},
      payerAmountsPaisa: const {},
      splitType: AdvancedSplitType.equal,
      includedPersonIds: initialGroup,
      unequalPaisa: unequalMap,
      percentBasisPoints: pctBps,
      shares: sharesMap,
    );
  }

  /// Distributes `10000` basis points (100.00%) deterministically across [count]
  /// participants so percentages sum to exactly `100.00%`.
  static List<int> allocateEqualBasisPoints(int count) =>
      _allocateEqualBasisPoints(count);

  static List<int> _allocateEqualBasisPoints(int count) {
    if (count <= 0) return const [];
    final q = 10000 ~/ count;
    final rem = 10000 % count;
    return [for (var i = 0; i < count; i++) q + (i < rem ? 1 : 0)];
  }

  int amountPaisa;
  String description;
  String category;
  DateTime date;
  String workspaceId;

  bool isMultiplePayers;
  String singlePayerId;
  final Set<String> selectedPayerIds;
  final Map<String, int> payerAmountsPaisa;

  AdvancedSplitType splitType;
  final Set<String> includedPersonIds;
  final Map<String, int> unequalPaisa;
  final Map<String, int> percentBasisPoints; // 10000 == 100.00%
  final Map<String, int> shares; // integer >= 1

  ExpenseDraftState copy() => ExpenseDraftState(
        amountPaisa: amountPaisa,
        description: description,
        category: category,
        date: date,
        workspaceId: workspaceId,
        isMultiplePayers: isMultiplePayers,
        singlePayerId: singlePayerId,
        selectedPayerIds: selectedPayerIds,
        payerAmountsPaisa: payerAmountsPaisa,
        splitType: splitType,
        includedPersonIds: includedPersonIds,
        unequalPaisa: unequalPaisa,
        percentBasisPoints: percentBasisPoints,
        shares: shares,
      );

  /// Restores payer settings from a snapshot without clobbering other fields.
  void restorePayersFrom(ExpenseDraftState snapshot) {
    isMultiplePayers = snapshot.isMultiplePayers;
    singlePayerId = snapshot.singlePayerId;
    selectedPayerIds
      ..clear()
      ..addAll(snapshot.selectedPayerIds);
    payerAmountsPaisa
      ..clear()
      ..addAll(snapshot.payerAmountsPaisa);
  }

  /// Restores split settings from a snapshot without clobbering other fields.
  void restoreSplitFrom(ExpenseDraftState snapshot) {
    splitType = snapshot.splitType;
    includedPersonIds
      ..clear()
      ..addAll(snapshot.includedPersonIds);
    unequalPaisa
      ..clear()
      ..addAll(snapshot.unequalPaisa);
    percentBasisPoints
      ..clear()
      ..addAll(snapshot.percentBasisPoints);
    shares
      ..clear()
      ..addAll(snapshot.shares);
  }

  Money get totalMoney => Money.fromPaisa(amountPaisa);

  bool get isDirty =>
      amountPaisa > 0 || description.trim().isNotEmpty;

  /// Computes exact payer contributions keyed by participant ID.
  Map<String, Money> computePayerContributions(List<Person> people) {
    final result = <String, Money>{};
    if (!isMultiplePayers) {
      for (final p in people) {
        result[p.id] = p.id == singlePayerId ? totalMoney : Money.fromPaisa(0);
      }
      return result;
    }
    for (final p in people) {
      if (selectedPayerIds.contains(p.id)) {
        final v = payerAmountsPaisa[p.id] ?? 0;
        result[p.id] = Money.fromPaisa(v < 0 ? 0 : v);
      } else {
        result[p.id] = Money.fromPaisa(0);
      }
    }
    return result;
  }

  int get multiplePayerSumPaisa => selectedPayerIds.fold<int>(
        0,
        (s, id) => s + ((payerAmountsPaisa[id] ?? 0) > 0 ? (payerAmountsPaisa[id] ?? 0) : 0),
      );

  /// Returns selected payer IDs that still have a missing or zero contribution.
  List<String> missingPayerIds(List<Person> people) => [
        for (final p in people)
          if (selectedPayerIds.contains(p.id) &&
              (payerAmountsPaisa[p.id] ?? 0) <= 0)
            p.id,
      ];

  /// Validates payer state for Multiple Payers mode.
  ///
  /// The UdharBook domain permits one or more positive contributors as long as
  /// every selected payer contributes a positive amount and total contributions
  /// reconcile exactly to [amountPaisa].
  String? validatePayers() {
    if (!isMultiplePayers) return null;
    if (amountPaisa <= 0) {
      return 'Enter a positive expense amount first.';
    }
    if (selectedPayerIds.isEmpty) {
      return 'Select at least one payer.';
    }
    for (final id in selectedPayerIds) {
      final v = payerAmountsPaisa[id] ?? 0;
      if (v <= 0) {
        return 'Enter an amount for each selected payer.';
      }
    }
    final sum = multiplePayerSumPaisa;
    if (sum != amountPaisa) {
      final diff = amountPaisa - sum;
      if (diff > 0) {
        return 'Remaining ${Money.fromPaisa(diff).formatted} to allocate.';
      }
      return 'Overpaid by ${Money.fromPaisa(-diff).formatted}.';
    }
    return null;
  }

  /// Computes exact integer-paisa allocations for included participants.
  Map<String, Money> computeAllocations(List<Person> people) {
    final included = [
      for (final p in people)
        if (includedPersonIds.contains(p.id)) p.id,
    ];
    if (included.isEmpty || amountPaisa <= 0) return const {};

    switch (splitType) {
      case AdvancedSplitType.equal:
        return SharedExpenseCalcEngine.calculateEqualSplit(
          total: totalMoney,
          personIds: included,
        );
      case AdvancedSplitType.unequal:
        return {
          for (final id in included)
            id: Money.fromPaisa((unequalPaisa[id] ?? 0) < 0 ? 0 : (unequalPaisa[id] ?? 0)),
        };
      case AdvancedSplitType.percentage:
        final pctMap = <String, double>{
          for (final id in included) id: (percentBasisPoints[id] ?? 0) / 100.0,
        };
        final bpsSum = included.fold<int>(0, (s, id) => s + (percentBasisPoints[id] ?? 0));
        if (bpsSum <= 0) return {for (final id in included) id: Money.fromPaisa(0)};
        return SharedExpenseCalcEngine.calculatePercentageSplit(
          total: totalMoney,
          percentages: pctMap,
        );
      case AdvancedSplitType.shares:
        final sMap = <String, int>{
          for (final id in included) id: (shares[id] ?? 1).clamp(1, 1000),
        };
        return SharedExpenseCalcEngine.calculateSharesSplit(
          total: totalMoney,
          shares: sMap,
        );
    }
  }

  int unequalSumPaisa(List<Person> people) => people
      .where((p) => includedPersonIds.contains(p.id))
      .fold<int>(0, (s, p) => s + ((unequalPaisa[p.id] ?? 0) > 0 ? (unequalPaisa[p.id] ?? 0) : 0));

  int percentSumBasisPoints(List<Person> people) => people
      .where((p) => includedPersonIds.contains(p.id))
      .fold<int>(0, (s, p) => s + (percentBasisPoints[p.id] ?? 0));

  int totalShares(List<Person> people) => people
      .where((p) => includedPersonIds.contains(p.id))
      .fold<int>(0, (s, p) => s + (shares[p.id] ?? 1).clamp(1, 1000));

  /// Validates the active split configuration without mutating data.
  String? validateSplit(List<Person> people) {
    if (includedPersonIds.isEmpty) {
      return 'Select at least one participant.';
    }
    if (amountPaisa <= 0) {
      return 'Enter a positive expense amount.';
    }
    switch (splitType) {
      case AdvancedSplitType.equal:
        return null;
      case AdvancedSplitType.unequal:
        final sum = unequalSumPaisa(people);
        if (sum != amountPaisa) {
          final diff = amountPaisa - sum;
          return diff > 0
              ? 'Remaining ${Money.fromPaisa(diff).formatted} to allocate.'
              : 'Over-allocated by ${Money.fromPaisa(-diff).formatted}.';
        }
        return null;
      case AdvancedSplitType.percentage:
        final bps = percentSumBasisPoints(people);
        if (bps != 10000) {
          final diff = 10000 - bps;
          return diff > 0
              ? 'Remaining ${formatBasisPoints(diff)} to allocate.'
              : 'Over-allocated by ${formatBasisPoints(-diff)}.';
        }
        return null;
      case AdvancedSplitType.shares:
        for (final p in people) {
          if (includedPersonIds.contains(p.id) && (shares[p.id] ?? 0) < 1) {
            return 'Every included participant needs at least 1 share.';
          }
        }
        return null;
    }
  }

  /// Validates the entire draft prior to persistence.
  String? validateAll(List<Person> people) {
    if (description.trim().isEmpty) {
      return 'Please enter an expense description.';
    }
    if (amountPaisa <= 0) {
      return 'Please enter a positive amount.';
    }
    final payerErr = validatePayers();
    if (payerErr != null) return payerErr;
    return validateSplit(people);
  }

  /// Formats integer basis points (`4000` -> `'40%'`, `3333` -> `'33.33%'`).
  static String formatBasisPoints(int bps) {
    final abs = bps.abs();
    final sign = bps < 0 ? '-' : '';
    final whole = abs ~/ 100;
    final rem = abs % 100;
    if (rem == 0) return '$sign$whole%';
    final frac = rem % 10 == 0
        ? (rem ~/ 10).toString()
        : rem.toString().padLeft(2, '0');
    return '$sign$whole.$frac%';
  }

  /// Parses an editable percentage string (`'40'`, `'33.33'`, `'12.5'`) into
  /// exact integer basis points (`0..100000`).
  static int? parsePercentToBasisPoints(String raw) {
    final clean = raw.trim().replaceAll('%', '');
    if (clean.isEmpty) return 0;
    final m = RegExp(r'^([0-9]+)(?:\.([0-9]{0,2}))?$').firstMatch(clean);
    if (m == null) return null;
    final whole = int.tryParse(m.group(1)!);
    if (whole == null || whole < 0 || whole > 1000) return null;
    final decStr = m.group(2) ?? '';
    final dec = decStr.isEmpty
        ? 0
        : (decStr.length == 1
            ? (int.tryParse(decStr) ?? 0) * 10
            : (int.tryParse(decStr) ?? 0));
    return whole * 100 + dec;
  }

  SplitMethod get domainSplitMethod => switch (splitType) {
        AdvancedSplitType.equal => SplitMethod.equal,
        AdvancedSplitType.unequal => SplitMethod.unequal,
        AdvancedSplitType.percentage => SplitMethod.percentage,
        AdvancedSplitType.shares => SplitMethod.custom,
      };
}
