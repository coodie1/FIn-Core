import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import 'shared_expense_models.dart';

class SharedExpenseCalcEngine {
  /// Equal Split using Largest Remainder Method (Hare-Niemeyer).
  /// Odd paisa distributed deterministically with zero loss.
  static Map<String, Money> calculateEqualSplit({
    required Money total,
    required List<String> personIds,
  }) {
    if (personIds.isEmpty || total.isZero) return {};
    final shares = total.allocate(List.filled(personIds.length, 1));
    final result = <String, Money>{};
    for (int i = 0; i < personIds.length; i++) {
      result[personIds[i]] = shares[i];
    }
    return result;
  }

  /// Percentage Split using exact integer weights.
  /// Converts percentages to integer basis points and allocates with zero loss.
  static Map<String, Money> calculatePercentageSplit({
    required Money total,
    required Map<String, double> percentages,
  }) {
    if (percentages.isEmpty || total.isZero) return {};
    final keys = percentages.keys.toList();
    final weights = keys.map((k) {
      final val = percentages[k] ?? 0.0;
      return (val * 100).round().clamp(0, 100000);
    }).toList();

    final allZero = weights.every((w) => w == 0);
    if (allZero) return calculateEqualSplit(total: total, personIds: keys);

    final allocated = total.allocate(weights);
    final result = <String, Money>{};
    for (int i = 0; i < keys.length; i++) {
      result[keys[i]] = allocated[i];
    }
    return result;
  }

  /// Shares / Ratios Split (e.g. 1 share, 2 shares for couples).
  static Map<String, Money> calculateSharesSplit({
    required Money total,
    required Map<String, int> shares,
  }) {
    if (shares.isEmpty || total.isZero) return {};
    final keys = shares.keys.toList();
    final weights = keys.map((k) => (shares[k] ?? 1).clamp(1, 1000)).toList();
    final allocated = total.allocate(weights);

    final result = <String, Money>{};
    for (int i = 0; i < keys.length; i++) {
      result[keys[i]] = allocated[i];
    }
    return result;
  }

  /// Computes each group member's overall standing:
  /// - expense paid (actual upfront money put into group expenses)
  /// - expense consumed (assigned share of bills)
  /// - settlements paid / received (debt repayment tracking)
  /// - net balance (positive = owed money, negative = owes money)
  static List<GroupMemberBalance> computeGroupMemberBalances({
    required List<Person> people,
    required List<SharedExpense> sharedExpenses,
    required List<Settlement> settlements,
  }) {
    final Map<String, int> expensePaidMap = {};
    final Map<String, int> expenseConsumedMap = {};
    final Map<String, int> settlementsPaidMap = {};
    final Map<String, int> settlementsReceivedMap = {};

    for (final p in people) {
      expensePaidMap[p.id] = 0;
      expenseConsumedMap[p.id] = 0;
      settlementsPaidMap[p.id] = 0;
      settlementsReceivedMap[p.id] = 0;
    }

    // 1. Process shared expenses
    for (final exp in sharedExpenses) {
      for (final part in exp.participants) {
        expensePaidMap[part.personId] =
            (expensePaidMap[part.personId] ?? 0) + part.actualContribution.paisa;
        expenseConsumedMap[part.personId] =
            (expenseConsumedMap[part.personId] ?? 0) + part.assignedShare.paisa;
      }
    }

    // 2. Process settlements (repayments)
    for (final s in settlements) {
      // fromPersonId paid to toPersonId
      settlementsPaidMap[s.fromPersonId] =
          (settlementsPaidMap[s.fromPersonId] ?? 0) + s.amount.paisa;
      settlementsReceivedMap[s.toPersonId] =
          (settlementsReceivedMap[s.toPersonId] ?? 0) + s.amount.paisa;
    }

    final personMap = {for (var p in people) p.id: p.name};

    // Include all known people plus any participant IDs found in expenses or settlements
    final orderedPersonIds = <String>[];
    final seenIds = <String>{};

    for (final p in people) {
      if (seenIds.add(p.id)) {
        orderedPersonIds.add(p.id);
      }
    }

    final extraIds = <String>{
      ...expensePaidMap.keys,
      ...expenseConsumedMap.keys,
      ...settlementsPaidMap.keys,
      ...settlementsReceivedMap.keys,
    }..removeAll(seenIds);

    final sortedExtraIds = extraIds.toList()..sort();
    orderedPersonIds.addAll(sortedExtraIds);

    return orderedPersonIds.map((id) {
      final name = personMap[id] ??
          'Unknown Participant (${id.length > 8 ? id.substring(0, 8) : id})';
      final expPaid = expensePaidMap[id] ?? 0;
      final expConsumed = expenseConsumedMap[id] ?? 0;
      final setPaid = settlementsPaidMap[id] ?? 0;
      final setReceived = settlementsReceivedMap[id] ?? 0;

      return GroupMemberBalance(
        personId: id,
        personName: name,
        expensePaid: Money.fromPaisa(expPaid),
        expenseConsumed: Money.fromPaisa(expConsumed),
        settlementsPaid: Money.fromPaisa(setPaid),
        settlementsReceived: Money.fromPaisa(setReceived),
      );
    }).toList();
  }

  /// Reduces cash transfers needed to settle all debts using greedy bipartite
  /// matching. Guarantees at most N - 1 transfers without altering any member's
  /// net financial balance.
  static List<SimplifiedDebtTransfer> calculateSimplifiedDebts({
    required List<GroupMemberBalance> memberBalances,
  }) {
    final List<MapEntry<String, int>> debtors = [];
    final List<MapEntry<String, int>> creditors = [];

    for (final m in memberBalances) {
      final bal = m.netBalance.paisa;
      if (bal < 0) {
        debtors.add(MapEntry(m.personId, -bal));
      } else if (bal > 0) {
        creditors.add(MapEntry(m.personId, bal));
      }
    }

    debtors.sort((a, b) => b.value.compareTo(a.value));
    creditors.sort((a, b) => b.value.compareTo(a.value));

    final Map<String, String> nameMap = {
      for (var m in memberBalances) m.personId: m.personName
    };

    final List<SimplifiedDebtTransfer> transfers = [];
    int dIdx = 0;
    int cIdx = 0;

    while (dIdx < debtors.length && cIdx < creditors.length) {
      final d = debtors[dIdx];
      final c = creditors[cIdx];

      final settleAmount = d.value < c.value ? d.value : c.value;
      if (settleAmount > 0) {
        transfers.add(
          SimplifiedDebtTransfer(
            fromPersonId: d.key,
            fromPersonName: nameMap[d.key] ?? 'Unknown',
            toPersonId: c.key,
            toPersonName: nameMap[c.key] ?? 'Unknown',
            amount: Money.fromPaisa(settleAmount),
          ),
        );
      }

      final remainingD = d.value - settleAmount;
      final remainingC = c.value - settleAmount;

      if (remainingD == 0) {
        dIdx++;
      } else {
        debtors[dIdx] = MapEntry(d.key, remainingD);
      }

      if (remainingC == 0) {
        cIdx++;
      } else {
        creditors[cIdx] = MapEntry(c.key, remainingC);
      }
    }

    return transfers;
  }
}

class SimplifiedDebtTransfer {
  const SimplifiedDebtTransfer({
    required this.fromPersonId,
    required this.fromPersonName,
    required this.toPersonId,
    required this.toPersonName,
    required this.amount,
  });

  final String fromPersonId;
  final String fromPersonName;
  final String toPersonId;
  final String toPersonName;
  final Money amount;
}
