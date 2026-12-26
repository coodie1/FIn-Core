import '../../core/domain/entities.dart';

/// Returns the [SharedExpense] entries that are NOT already represented by a
/// matching `sharedExpense` [LedgerTransaction] in [transactions].
///
/// Order-independent two-pass one-to-one matching:
/// 1. Resolve valid explicit `transactionId` links first and reserve each
///    matched transaction so fallback matching can never reuse it.
///    An expense whose explicit `transactionId` is missing, points to another
///    workspace, or points to a non-`sharedExpense` transaction is preserved
///    (and is NOT matched via legacy fallback).
/// 2. Apply legacy fallback matching (same workspace, `sharedExpense` type,
///    same calendar business date, exact integer paisa, normalized description)
///    strictly to genuinely unlinked expenses, consuming each transaction at
///    most once.
List<SharedExpense> selectStandaloneSharedExpenses({
  required List<SharedExpense> expenses,
  required List<LedgerTransaction> transactions,
}) {
  final txById = <String, LedgerTransaction>{
    for (final tx in transactions) tx.id: tx,
  };
  final consumedTxIds = <String>{};
  final matchedExpenseIndices = <int>{};

  // Pass 1: Resolve valid explicit links first (independent of iteration order).
  for (var i = 0; i < expenses.length; i++) {
    final e = expenses[i];
    final linkedId = e.transactionId?.trim();
    if (linkedId == null || linkedId.isEmpty) continue;

    final tx = txById[linkedId];
    if (tx == null) continue;
    if (tx.type != TransactionType.sharedExpense) continue;
    if (tx.workspaceId != e.workspaceId) continue;

    consumedTxIds.add(tx.id);
    matchedExpenseIndices.add(i);
  }

  // Pass 2: Legacy fallback only for genuinely unlinked expenses.
  final standalone = <SharedExpense>[];
  for (var i = 0; i < expenses.length; i++) {
    if (matchedExpenseIndices.contains(i)) continue;
    final e = expenses[i];
    final linkedId = e.transactionId?.trim();
    if (linkedId != null && linkedId.isNotEmpty) {
      // Explicit link did not resolve to a valid companion transaction in this
      // scope; preserve the expense rather than suppressing it.
      standalone.add(e);
      continue;
    }

    final descLower = e.description.trim().toLowerCase();
    LedgerTransaction? fallbackMatch;
    for (final tx in transactions) {
      if (consumedTxIds.contains(tx.id)) continue;
      if (tx.type != TransactionType.sharedExpense) continue;
      if (tx.workspaceId != e.workspaceId) continue;
      if (tx.date.year != e.date.year ||
          tx.date.month != e.date.month ||
          tx.date.day != e.date.day) {
        continue;
      }
      if (tx.amount.paisa != e.totalAmount.paisa) continue;
      if (tx.description.trim().toLowerCase() != descLower) continue;
      fallbackMatch = tx;
      break;
    }

    if (fallbackMatch != null) {
      consumedTxIds.add(fallbackMatch.id);
      continue;
    }
    standalone.add(e);
  }

  return standalone;
}

/// Resolution result for checking whether a [LedgerTransaction] is linked to
/// a [SharedExpense] in the same workspace.
enum LegacyExpenseLinkStatus {
  none,
  explicit,
  legacyUnique,
  ambiguous,
}

class SharedExpenseLinkResolution {
  const SharedExpenseLinkResolution({
    required this.status,
    this.expense,
  });

  final LegacyExpenseLinkStatus status;
  final SharedExpense? expense;
}

bool _matchesLegacyPair(LedgerTransaction tx, SharedExpense expense) {
  if (tx.type != TransactionType.sharedExpense) return false;
  if (tx.workspaceId != expense.workspaceId) return false;
  if (tx.date.year != expense.date.year ||
      tx.date.month != expense.date.month ||
      tx.date.day != expense.date.day) {
    return false;
  }
  if (tx.amount.paisa != expense.totalAmount.paisa) return false;
  return tx.description.trim().toLowerCase() ==
      expense.description.trim().toLowerCase();
}

/// Resolves whether [transaction] belongs to an explicit or unambiguous legacy
/// shared-expense pair inside its workspace without guessing ambiguous matches.
SharedExpenseLinkResolution resolveSharedExpenseLinkForTransaction({
  required LedgerTransaction transaction,
  required List<SharedExpense> workspaceExpenses,
  required List<LedgerTransaction> workspaceTransactions,
}) {
  final scopedExpenses = workspaceExpenses
      .where((e) => e.workspaceId == transaction.workspaceId)
      .toList();

  // 1. Explicit transactionId link takes precedence.
  final explicitMatches = scopedExpenses
      .where((e) => e.transactionId?.trim() == transaction.id)
      .toList();
  if (explicitMatches.length == 1) {
    return SharedExpenseLinkResolution(
      status: LegacyExpenseLinkStatus.explicit,
      expense: explicitMatches.single,
    );
  }
  if (explicitMatches.length > 1) {
    return const SharedExpenseLinkResolution(
      status: LegacyExpenseLinkStatus.ambiguous,
    );
  }

  // Only sharedExpense transactions can participate in legacy fallback pairing.
  if (transaction.type != TransactionType.sharedExpense) {
    return const SharedExpenseLinkResolution(
      status: LegacyExpenseLinkStatus.none,
    );
  }

  final claimedTxIds = <String>{
    for (final e in scopedExpenses)
      if (e.transactionId != null && e.transactionId!.trim().isNotEmpty)
        e.transactionId!.trim(),
  };

  final candidateExpenses = scopedExpenses
      .where(
        (e) =>
            (e.transactionId == null || e.transactionId!.trim().isEmpty) &&
            _matchesLegacyPair(transaction, e),
      )
      .toList();

  if (candidateExpenses.isEmpty) {
    return const SharedExpenseLinkResolution(
      status: LegacyExpenseLinkStatus.none,
    );
  }

  final candidateTransactions = workspaceTransactions
      .where(
        (tx) =>
            tx.workspaceId == transaction.workspaceId &&
            !claimedTxIds.contains(tx.id) &&
            _matchesLegacyPair(tx, candidateExpenses.first),
      )
      .toList();

  if (candidateExpenses.length == 1 &&
      candidateTransactions.length == 1 &&
      candidateTransactions.single.id == transaction.id) {
    return SharedExpenseLinkResolution(
      status: LegacyExpenseLinkStatus.legacyUnique,
      expense: candidateExpenses.single,
    );
  }

  return const SharedExpenseLinkResolution(
    status: LegacyExpenseLinkStatus.ambiguous,
  );
}
