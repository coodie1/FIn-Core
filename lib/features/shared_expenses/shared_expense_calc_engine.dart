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
  /// - total paid (actual upfront money put into group expenses)
  /// - total consumed (assigned share of bills)
  /// - net balance (positive = owed money, negative = owes money)
  static List<GroupMemberBalance> computeGroupMemberBalances({
    required List<Person> people,
    required List<SharedExpense> sharedExpenses,
    required List<Settlement> settlements,
  }) {
    final Map<String, int> paidMap = {for (var p in people) p.id: 0};
    final Map<String, int> consumedMap = {for (var p in people) p.id: 0};

    // 1. Process shared expenses
    for (final exp in sharedExpenses) {
      for (final part in exp.participants) {
        paidMap[part.personId] =
            (paidMap[part.personId] ?? 0) + part.actualContribution.paisa;
        consumedMap[part.personId] =
            (consumedMap[part.personId] ?? 0) + part.assignedShare.paisa;
      }
    }

    // 2. Process settlements (repayments)
    for (final s in settlements) {
      // fromPersonId paid to toPersonId
      // fromPersonId has paid down debt (+ paid)
      paidMap[s.fromPersonId] = (paidMap[s.fromPersonId] ?? 0) + s.amount.paisa;
      // toPersonId received payment (+ consumed / recovered)
      consumedMap[s.toPersonId] =
          (consumedMap[s.toPersonId] ?? 0) + s.amount.paisa;
    }

    final personMap = {for (var p in people) p.id: p.name};

    return people.map((p) {
      return GroupMemberBalance(
        personId: p.id,
        personName: personMap[p.id] ?? p.name,
        totalPaid: Money.fromPaisa(paidMap[p.id] ?? 0),
        totalConsumed: Money.fromPaisa(consumedMap[p.id] ?? 0),
      );
    }).toList();
  }

  /// Calculates the minimal cash transfers needed to settle all debts
  /// using greedy bipartite matching.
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
