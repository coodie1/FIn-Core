import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import 'shared_expense_calc_engine.dart';
import 'shared_expense_models.dart';

/// Pure-Dart aggregation engine for the interactive Shared Workspace Dashboard.
///
/// Guarantees:
/// - All financial arithmetic uses integer paisa ([Money]) — zero floating-point
///   currency math anywhere.
/// - Strictly scoped to [workspace.id]: personal records and other workspaces
///   never leak in.
/// - Settlements are never counted as new spending.
/// - Category percentages use Largest Remainder (Hare-Niemeyer) so displayed
///   whole percentages reconcile to 100% whenever expenses exist.
/// - Excess categories (> [maxVisibleCategories]) fold into an interactive
///   `Others` bucket without losing a single paisa or sub-category record.
/// - `"Owes you"` / `"You owe"` labels are emitted ONLY when an actual
///   [SimplifiedDebtTransfer] edge connects that participant to the current user.
class SharedWorkspaceDashboardCalculator {
  const SharedWorkspaceDashboardCalculator._();

  static const int defaultMaxVisibleCategories = 7;

  /// Resolves a normalized category label for a [SharedExpense].
  /// Prefers the linked [LedgerTransaction.category] when present; otherwise
  /// falls back to deterministic keyword matching on [expense.description].
  static String resolveCategory({
    required SharedExpense expense,
    required Map<String, LedgerTransaction> txById,
  }) {
    final linkedId = expense.transactionId?.trim();
    if (linkedId != null && linkedId.isNotEmpty) {
      final rawCat = txById[linkedId]?.category?.trim();
      if (rawCat != null && rawCat.isNotEmpty) {
        return _normalizeCategoryName(rawCat);
      }
    }
    return _inferCategoryFromDescription(expense.description);
  }

  static String _normalizeCategoryName(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower == 'rent' || lower == 'housing') return 'Rent';
    if (lower == 'groceries' || lower == 'grocery') return 'Groceries';
    if (lower == 'electricity' || lower == 'electric' || lower == 'power') {
      return 'Electricity';
    }
    if (lower == 'food' || lower == 'dining' || lower == 'food & dining') {
      return 'Food';
    }
    if (lower == 'internet' || lower == 'wifi' || lower == 'broadband') {
      return 'Internet';
    }
    if (lower == 'water') return 'Water';
    if (lower == 'gas') return 'Gas';
    if (lower == 'cleaning' || lower == 'housekeeping') return 'Cleaning';
    if (lower == 'utilities') return 'Utilities';
    if (lower == 'transport' || lower == 'fuel' || lower == 'commute') {
      return 'Transport';
    }
    if (lower == 'maintenance' || lower == 'repair' || lower == 'repairs') {
      return 'Maintenance';
    }
    return raw.trim();
  }

  static String _inferCategoryFromDescription(String description) {
    final lower = description.toLowerCase();
    if (lower.contains('rent')) return 'Rent';
    if (lower.contains('grocer') || lower.contains('mart') || lower.contains('milk')) {
      return 'Groceries';
    }
    if (lower.contains('electric') || lower.contains('wapda') || lower.contains('k-electric')) {
      return 'Electricity';
    }
    if (lower.contains('internet') || lower.contains('wifi') || lower.contains('fiber') || lower.contains('ptcl')) {
      return 'Internet';
    }
    if (lower.contains('water') || lower.contains('tanker')) return 'Water';
    if (lower.contains('gas') || lower.contains('ssgc') || lower.contains('sngpl')) {
      return 'Gas';
    }
    if (lower.contains('clean') || lower.contains('maid')) return 'Cleaning';
    if (lower.contains('food') ||
        lower.contains('dinner') ||
        lower.contains('lunch') ||
        lower.contains('breakfast') ||
        lower.contains('meal') ||
        lower.contains('pizza') ||
        lower.contains('coffee')) {
      return 'Food';
    }
    if (lower.contains('uber') ||
        lower.contains('fuel') ||
        lower.contains('petrol') ||
        lower.contains('transport')) {
      return 'Transport';
    }
    if (lower.contains('repair') || lower.contains('plumb') || lower.contains('maintenance')) {
      return 'Maintenance';
    }
    if (lower.contains('utilit')) return 'Utilities';
    return 'Other';
  }

  /// Largest Remainder (Hare-Niemeyer) integer percentage allocation so
  /// displayed percentages across categories sum to exactly 100% when total > 0.
  static List<int> allocateWholePercentages(List<int> amountsPaisa) {
    if (amountsPaisa.isEmpty) return const [];
    final total = amountsPaisa.fold<int>(0, (sum, v) => sum + v);
    if (total <= 0) return List<int>.filled(amountsPaisa.length, 0);

    final floors = List<int>.filled(amountsPaisa.length, 0);
    final remainders = <({int index, int rem})>[];
    var sumFloors = 0;

    for (var i = 0; i < amountsPaisa.length; i++) {
      final num = amountsPaisa[i] * 100;
      final q = num ~/ total;
      final r = num % total;
      floors[i] = q;
      sumFloors += q;
      remainders.add((index: i, rem: r));
    }

    final leftover = 100 - sumFloors;
    remainders.sort((a, b) {
      final cmp = b.rem.compareTo(a.rem);
      if (cmp != 0) return cmp;
      return a.index.compareTo(b.index);
    });

    for (var i = 0; i < leftover && i < remainders.length; i++) {
      floors[remainders[i].index] += 1;
    }
    return floors;
  }

  static bool _isSameLocalMonth(DateTime d, DateTime month) {
    final local = d.toLocal();
    return local.year == month.year && local.month == month.month;
  }

  static bool _isStrictlyBeforeLocalMonth(DateTime d, DateTime month) {
    final local = d.toLocal();
    return local.year < month.year ||
        (local.year == month.year && local.month < month.month);
  }

  static SharedWorkspaceDashboardData compute({
    required Workspace workspace,
    required DateTime selectedMonth,
    required List<Person> people,
    required List<SharedExpense> sharedExpenses,
    required List<LedgerTransaction> transactions,
    required List<Settlement> settlements,
    String? currentUserPersonId,
    int maxVisibleCategories = defaultMaxVisibleCategories,
  }) {
    final wsId = workspace.id;
    final normalizedMonth = DateTime(selectedMonth.year, selectedMonth.month);

    // 1. Strict workspace isolation (excluding cancelled transactions).
    final wsTransactions = transactions
        .where(
          (t) => t.workspaceId == wsId && t.status != TransactionStatus.cancelled,
        )
        .toList();
    final txById = <String, LedgerTransaction>{
      for (final t in wsTransactions) t.id: t,
    };

    // Map legacy settlements (workspaceId == null) ONLY when explicitly linked
    // by a companion LedgerTransaction in this exact workspace.
    final linkedSettlementIdsInWs = <String>{
      for (final t in wsTransactions)
        if (t.relatedTransactionId != null &&
            (t.type == TransactionType.repaymentReceived ||
                t.type == TransactionType.repaymentGiven))
          t.relatedTransactionId!,
    };

    final wsExpenses = sharedExpenses
        .where((e) => e.workspaceId == wsId)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    final wsSettlements = settlements
        .where(
          (s) =>
              s.workspaceId == wsId ||
              (s.workspaceId == null && linkedSettlementIdsInWs.contains(s.id)),
        )
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    // 2. Filter month-scoped expenses & settlements using local calendar dates.
    final monthExpenses = wsExpenses
        .where((e) => _isSameLocalMonth(e.date, normalizedMonth))
        .toList();
    final monthSettlements = wsSettlements
        .where((s) => _isSameLocalMonth(s.createdAt, normalizedMonth))
        .toList();

    // 3. Determine active participant IDs strictly from workspace records
    //    (plus explicit currentUserPersonId if supplied).
    final participantIds = <String>{};
    for (final e in wsExpenses) {
      for (final p in e.participants) {
        participantIds.add(p.personId);
      }
    }
    for (final s in wsSettlements) {
      participantIds.add(s.fromPersonId);
      participantIds.add(s.toPersonId);
    }

    String? resolvedSelfId = currentUserPersonId;
    if (resolvedSelfId == null || resolvedSelfId.isEmpty) {
      if (participantIds.contains('self-user')) {
        resolvedSelfId = 'self-user';
      } else if (participantIds.contains('local-user')) {
        resolvedSelfId = 'local-user';
      }
    }
    if (resolvedSelfId != null &&
        resolvedSelfId.isNotEmpty &&
        participantIds.contains(resolvedSelfId)) {
      participantIds.add(resolvedSelfId);
    }

    // Build workspace-scoped Person list keeping persistent IDs untouched.
    final peopleById = <String, Person>{for (final p in people) p.id: p};
    final wsPeople = <Person>[];
    final orderedIds = <String>[];
    if (resolvedSelfId != null && participantIds.contains(resolvedSelfId)) {
      orderedIds.add(resolvedSelfId);
    }
    for (final p in people) {
      if (participantIds.contains(p.id) && p.id != resolvedSelfId) {
        orderedIds.add(p.id);
      }
    }
    for (final id in participantIds) {
      if (!orderedIds.contains(id)) orderedIds.add(id);
    }
    for (final id in orderedIds) {
      final p = peopleById[id];
      if (p != null) {
        wsPeople.add(p);
      } else if (id == resolvedSelfId || id == 'self-user' || id == 'local-user') {
        wsPeople.add(Person(id: id, name: 'You'));
      } else {
        wsPeople.add(
          Person(
            id: id,
            name: 'Participant (${id.length > 6 ? id.substring(0, 6) : id})',
          ),
        );
      }
    }

    // 4. Category aggregation for the selected month (exact integer paisa).
    final catMap = <String, List<SharedExpense>>{};
    var monthTotalPaisa = 0;
    for (final e in monthExpenses) {
      final cat = resolveCategory(expense: e, txById: txById);
      catMap.putIfAbsent(cat, () => []).add(e);
      monthTotalPaisa += e.totalAmount.paisa;
    }

    final rawCategories = catMap.entries.map((entry) {
      final sum = entry.value.fold<int>(0, (s, e) => s + e.totalAmount.paisa);
      final sorted = List<SharedExpense>.from(entry.value)
        ..sort((a, b) => b.date.compareTo(a.date));
      return _RawCategory(
        name: entry.key,
        amountPaisa: sum,
        expenses: sorted,
      );
    }).toList()
      ..sort((a, b) {
        final cmp = b.amountPaisa.compareTo(a.amountPaisa);
        if (cmp != 0) return cmp;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    final categoryPcts = allocateWholePercentages(
      rawCategories.map((c) => c.amountPaisa).toList(),
    );

    final allCategoryItems = <ExpenseCategoryBucket>[
      for (var i = 0; i < rawCategories.length; i++)
        ExpenseCategoryBucket(
          id: 'cat:${rawCategories[i].name.toLowerCase()}',
          name: rawCategories[i].name,
          totalAmount: Money.fromPaisa(rawCategories[i].amountPaisa),
          percentage: categoryPcts[i],
          isLessThanOnePercent:
              rawCategories[i].amountPaisa > 0 && categoryPcts[i] == 0,
          expenses: rawCategories[i].expenses,
        ),
    ];

    final visibleCategories = <ExpenseCategoryBucket>[];
    if (allCategoryItems.length > maxVisibleCategories &&
        maxVisibleCategories >= 2) {
      final keepCount = maxVisibleCategories - 1;
      visibleCategories.addAll(allCategoryItems.take(keepCount));
      final folded = allCategoryItems.skip(keepCount).toList();
      final foldedPaisa =
          folded.fold<int>(0, (s, c) => s + c.totalAmount.paisa);
      final foldedExpenses = folded.expand((c) => c.expenses).toList()
        ..sort((a, b) => b.date.compareTo(a.date));
      final foldedPct = folded.fold<int>(0, (s, c) => s + c.percentage);
      visibleCategories.add(
        ExpenseCategoryBucket(
          id: 'cat:others-group',
          name: 'Others',
          totalAmount: Money.fromPaisa(foldedPaisa),
          percentage: foldedPct,
          isLessThanOnePercent: foldedPaisa > 0 && foldedPct == 0,
          expenses: foldedExpenses,
          subCategories: folded,
          isGroupedOthers: true,
        ),
      );
    } else {
      visibleCategories.addAll(allCategoryItems);
    }

    // 5. Cumulative & monthly participant balances (reusing SharedExpenseCalcEngine).
    final cumulativeBalances = wsPeople.isEmpty
        ? const <GroupMemberBalance>[]
        : SharedExpenseCalcEngine.computeGroupMemberBalances(
            people: wsPeople,
            sharedExpenses: wsExpenses,
            settlements: wsSettlements,
          );
    final monthBalances = wsPeople.isEmpty
        ? const <GroupMemberBalance>[]
        : SharedExpenseCalcEngine.computeGroupMemberBalances(
            people: wsPeople,
            sharedExpenses: monthExpenses,
            settlements: monthSettlements,
          );
    final monthBalanceById = <String, GroupMemberBalance>{
      for (final b in monthBalances) b.personId: b,
    };

    final transfers = SharedExpenseCalcEngine.calculateSimplifiedDebts(
      memberBalances: cumulativeBalances,
    );

    // Direct edges involving the current user (strictly derived from transfers).
    final owesUserById = <String, int>{};
    final userOwesById = <String, int>{};
    if (resolvedSelfId != null) {
      for (final tr in transfers) {
        if (tr.toPersonId == resolvedSelfId) {
          owesUserById[tr.fromPersonId] =
              (owesUserById[tr.fromPersonId] ?? 0) + tr.amount.paisa;
        } else if (tr.fromPersonId == resolvedSelfId) {
          userOwesById[tr.toPersonId] =
              (userOwesById[tr.toPersonId] ?? 0) + tr.amount.paisa;
        }
      }
    }

    final participantItems = cumulativeBalances.map((cum) {
      final isSelf = resolvedSelfId != null && cum.personId == resolvedSelfId;
      final monthBal = monthBalanceById[cum.personId];
      final personExpenses = wsExpenses
          .where((e) => e.participants.any((p) => p.personId == cum.personId))
          .toList();
      final personSettlements = wsSettlements
          .where(
            (s) =>
                s.fromPersonId == cum.personId || s.toPersonId == cum.personId,
          )
          .toList();

      final owesUserPaisa = owesUserById[cum.personId] ?? 0;
      final userOwesPaisa = userOwesById[cum.personId] ?? 0;
      final netPaisa = cum.netBalance.paisa;

      final ParticipantStandingKind standing;
      final String statusLabel;
      final Money displayAmount;

      if (netPaisa == 0) {
        standing = ParticipantStandingKind.settled;
        statusLabel = 'Settled';
        displayAmount = Money.fromPaisa(0);
      } else if (isSelf) {
        if (netPaisa > 0) {
          standing = ParticipantStandingKind.positive;
          statusLabel = "You'll receive";
          displayAmount = Money.fromPaisa(netPaisa);
        } else {
          standing = ParticipantStandingKind.negative;
          statusLabel = "You'll pay";
          displayAmount = Money.fromPaisa(-netPaisa);
        }
      } else if (owesUserPaisa > 0 && userOwesPaisa == 0 && owesUserPaisa == -netPaisa) {
        standing = ParticipantStandingKind.negative;
        statusLabel = 'Owes you';
        displayAmount = Money.fromPaisa(owesUserPaisa);
      } else if (userOwesPaisa > 0 && owesUserPaisa == 0 && userOwesPaisa == netPaisa) {
        standing = ParticipantStandingKind.positive;
        statusLabel = 'You owe';
        displayAmount = Money.fromPaisa(userOwesPaisa);
      } else if (netPaisa > 0) {
        standing = ParticipantStandingKind.positive;
        statusLabel = 'To receive';
        displayAmount = Money.fromPaisa(netPaisa);
      } else {
        standing = ParticipantStandingKind.negative;
        statusLabel = 'To pay';
        displayAmount = Money.fromPaisa(-netPaisa);
      }

      final displayName = isSelf ? 'You' : cum.personName;
      final monthNetPaisa = monthBal?.netBalance.paisa ?? 0;
      final carriedOverPaisa = netPaisa - monthNetPaisa;
      final notes = peopleById[cum.personId]?.notes;
      final isUnnamedPlaceholder =
          RegExp(r'^Person \d+$').hasMatch(cum.personName.trim());

      return WorkspaceParticipantSummary(
        personId: cum.personId,
        displayName: displayName,
        avatarSourceName: cum.personName.trim().isNotEmpty
            ? cum.personName.trim()
            : displayName,
        isSelf: isSelf,
        isUnnamedPlaceholder: isUnnamedPlaceholder,
        helperNote: notes,
        standing: standing,
        statusLabel: statusLabel,
        displayAmount: displayAmount,
        netBalance: cum.netBalance,
        totalPaid: cum.expensePaid,
        totalShare: cum.expenseConsumed,
        settlementsPaid: cum.settlementsPaid,
        settlementsReceived: cum.settlementsReceived,
        monthPaid: monthBal?.expensePaid ?? Money.fromPaisa(0),
        monthShare: monthBal?.expenseConsumed ?? Money.fromPaisa(0),
        carriedOverBalance: Money.fromPaisa(carriedOverPaisa),
        expenses: personExpenses,
        settlements: personSettlements,
        directOwesUser: Money.fromPaisa(owesUserPaisa),
        directUserOwes: Money.fromPaisa(userOwesPaisa),
      );
    }).toList();

    // Sort: current user first, then largest absolute balance, then settled.
    participantItems.sort((a, b) {
      if (a.isSelf != b.isSelf) return a.isSelf ? -1 : 1;
      final absCmp = b.netBalance.paisa.abs().compareTo(a.netBalance.paisa.abs());
      if (absCmp != 0) return absCmp;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });

    final selfMonthBal =
        resolvedSelfId != null ? monthBalanceById[resolvedSelfId] : null;
    final selfCumBal = resolvedSelfId != null
        ? cumulativeBalances
            .where((b) => b.personId == resolvedSelfId)
            .firstOrNull
        : null;

    final userMonthShare = selfMonthBal?.expenseConsumed ?? Money.fromPaisa(0);
    final userMonthPaid = selfMonthBal?.expensePaid ?? Money.fromPaisa(0);
    final userMonthNet = userMonthPaid - userMonthShare;

    final carriedOverTotalPaisa = wsExpenses
        .where((e) => !_isSameLocalMonth(e.date, normalizedMonth))
        .length;

    // Prior-month carry-forward check: strictly expenses & settlements BEFORE
    // selectedMonth (never future months, never current-month repayments!).
    final priorExpenses = wsExpenses
        .where((e) => _isStrictlyBeforeLocalMonth(e.date, normalizedMonth))
        .toList();
    final priorSettlements = wsSettlements
        .where((s) => _isStrictlyBeforeLocalMonth(s.createdAt, normalizedMonth))
        .toList();
    final priorBalances = (wsPeople.isEmpty ||
            (priorExpenses.isEmpty && priorSettlements.isEmpty))
        ? const <GroupMemberBalance>[]
        : SharedExpenseCalcEngine.computeGroupMemberBalances(
            people: wsPeople,
            sharedExpenses: priorExpenses,
            settlements: priorSettlements,
          );
    final selfPriorBal = resolvedSelfId != null
        ? priorBalances.where((b) => b.personId == resolvedSelfId).firstOrNull
        : null;
    final userPriorCarryForward = selfPriorBal?.netBalance ?? Money.fromPaisa(0);
    final hasPriorCarryForward = resolvedSelfId != null
        ? !userPriorCarryForward.isZero ||
            priorBalances.any((b) => !b.netBalance.isZero)
        : priorBalances.any((b) => !b.netBalance.isZero);

    return SharedWorkspaceDashboardData(
      workspace: workspace,
      selectedMonth: normalizedMonth,
      currentUserPersonId: resolvedSelfId,
      participantCount: wsPeople.length,
      monthTotalExpenses: Money.fromPaisa(monthTotalPaisa),
      userMonthShare: userMonthShare,
      userMonthPaid: userMonthPaid,
      userMonthNet: userMonthNet,
      userCumulativeNet: selfCumBal?.netBalance ?? Money.fromPaisa(0),
      userPriorCarryForward: userPriorCarryForward,
      hasPriorCarryForward: hasPriorCarryForward,
      hasEarlierActivity: carriedOverTotalPaisa > 0,
      allCategories: allCategoryItems,
      visibleCategories: visibleCategories,
      monthExpenses: monthExpenses,
      allWorkspaceExpenses: wsExpenses,
      allWorkspaceSettlements: wsSettlements,
      participants: participantItems,
      simplifiedTransfers: transfers,
      peopleById: {for (final p in wsPeople) p.id: p},
      txById: txById,
    );
  }
}

class _RawCategory {
  _RawCategory({
    required this.name,
    required this.amountPaisa,
    required this.expenses,
  });

  final String name;
  final int amountPaisa;
  final List<SharedExpense> expenses;
}

class ExpenseCategoryBucket {
  const ExpenseCategoryBucket({
    required this.id,
    required this.name,
    required this.totalAmount,
    required this.percentage,
    required this.isLessThanOnePercent,
    required this.expenses,
    this.subCategories = const [],
    this.isGroupedOthers = false,
  });

  final String id;
  final String name;
  final Money totalAmount;
  final int percentage;
  final bool isLessThanOnePercent;
  final List<SharedExpense> expenses;
  final List<ExpenseCategoryBucket> subCategories;
  final bool isGroupedOthers;

  String get percentageLabel =>
      isLessThanOnePercent ? '<1%' : '$percentage%';
}

enum ParticipantStandingKind { positive, negative, settled }

class WorkspaceParticipantSummary {
  const WorkspaceParticipantSummary({
    required this.personId,
    required this.displayName,
    required this.avatarSourceName,
    required this.isSelf,
    required this.isUnnamedPlaceholder,
    required this.helperNote,
    required this.standing,
    required this.statusLabel,
    required this.displayAmount,
    required this.netBalance,
    required this.totalPaid,
    required this.totalShare,
    required this.settlementsPaid,
    required this.settlementsReceived,
    required this.monthPaid,
    required this.monthShare,
    required this.carriedOverBalance,
    required this.expenses,
    required this.settlements,
    required this.directOwesUser,
    required this.directUserOwes,
  });

  final String personId;
  final String displayName;
  final String avatarSourceName;
  final bool isSelf;
  final bool isUnnamedPlaceholder;
  final String? helperNote;
  final ParticipantStandingKind standing;
  final String statusLabel;
  final Money displayAmount;
  final Money netBalance;
  final Money totalPaid;
  final Money totalShare;
  final Money settlementsPaid;
  final Money settlementsReceived;
  final Money monthPaid;
  final Money monthShare;
  final Money carriedOverBalance;
  final List<SharedExpense> expenses;
  final List<Settlement> settlements;
  final Money directOwesUser;
  final Money directUserOwes;
}

class SharedWorkspaceDashboardData {
  const SharedWorkspaceDashboardData({
    required this.workspace,
    required this.selectedMonth,
    required this.currentUserPersonId,
    required this.participantCount,
    required this.monthTotalExpenses,
    required this.userMonthShare,
    required this.userMonthPaid,
    required this.userMonthNet,
    required this.userCumulativeNet,
    required this.userPriorCarryForward,
    required this.hasPriorCarryForward,
    required this.hasEarlierActivity,
    required this.allCategories,
    required this.visibleCategories,
    required this.monthExpenses,
    required this.allWorkspaceExpenses,
    required this.allWorkspaceSettlements,
    required this.participants,
    required this.simplifiedTransfers,
    required this.peopleById,
    required this.txById,
  });

  final Workspace workspace;
  final DateTime selectedMonth;
  final String? currentUserPersonId;
  final int participantCount;
  final Money monthTotalExpenses;
  final Money userMonthShare;
  final Money userMonthPaid;
  final Money userMonthNet;
  final Money userCumulativeNet;
  /// Net balance carried strictly from months prior to [selectedMonth].
  /// Zero when prior months are completely settled (even if current month has
  /// repayments or future months have expenses).
  final Money userPriorCarryForward;
  /// True ONLY when at least one participant still carries a non-zero balance
  /// from expenses/settlements dated strictly before [selectedMonth].
  final bool hasPriorCarryForward;
  final bool hasEarlierActivity;
  final List<ExpenseCategoryBucket> allCategories;
  final List<ExpenseCategoryBucket> visibleCategories;
  final List<SharedExpense> monthExpenses;
  final List<SharedExpense> allWorkspaceExpenses;
  final List<Settlement> allWorkspaceSettlements;
  final List<WorkspaceParticipantSummary> participants;
  final List<SimplifiedDebtTransfer> simplifiedTransfers;
  final Map<String, Person> peopleById;
  final Map<String, LedgerTransaction> txById;

  bool get isFullySettled => simplifiedTransfers.isEmpty;
  bool get hasMonthExpenses => monthExpenses.isNotEmpty;

  String get participantSubtitle => participantCount == 1
      ? '1 roommate'
      : '$participantCount roommates';

  String get personDisplayNamePrefix {
    final p = currentUserPersonId != null ? peopleById[currentUserPersonId] : null;
    return p?.name ?? 'You';
  }
}
