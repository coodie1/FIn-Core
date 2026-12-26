import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../shared_expenses/shared_expense_dedup.dart';
import '../shared_expenses/shared_expense_models.dart';
import 'budget_models.dart';

class BudgetAnalyticsEngine {
  static SpendingAnalyticsData computeAnalytics({
    required int month,
    required int year,
    String? workspaceId,
    required List<LedgerTransaction> transactions,
    required List<SharedExpense> sharedExpenses,
    required List<RecurringBill> recurringBills,
    required List<CategoryBudget> budgets,
    required List<Person> people,
  }) {
    final daysInMonth = DateTime(year, month + 1, 0).day;

    // Filter transactions for the requested month, year, and workspace
    final monthTransactions = transactions.where((t) {
      if (t.date.year != year || t.date.month != month) return false;
      if (workspaceId != null &&
          workspaceId != 'all' &&
          t.workspaceId != workspaceId) {
        return false;
      }
      // Spending is represented by expense, debtGiven, or sharedExpense transactions
      return [
        TransactionType.expense,
        TransactionType.sharedExpense,
        TransactionType.debtGiven,
      ].contains(t.type);
    }).toList();

    // Filter shared expenses by business date (not createdAt)
    final monthExpenses = sharedExpenses.where((e) {
      if (e.date.year != year || e.date.month != month) return false;
      if (workspaceId != null &&
          workspaceId != 'all' &&
          e.workspaceId != workspaceId) {
        return false;
      }
      return true;
    }).toList();

    // Deduplicate shared expenses via shared order-independent 1-to-1 matcher
    // (explicit transactionId links reserved before legacy fallback matching).
    final standaloneExpenses = selectStandaloneSharedExpenses(
      expenses: monthExpenses,
      transactions: monthTransactions,
    );

    // Filter recurring bills
    final monthBills = recurringBills.where((b) {
      if (workspaceId != null &&
          workspaceId != 'all' &&
          b.workspaceId != workspaceId) {
        return false;
      }
      return true;
    }).toList();

    // 1. Category Spending aggregation
    final Map<String, int> categoryPaisaMap = {};

    void addCategorySpend(String? rawCategory, int paisa) {
      final category = (rawCategory == null || rawCategory.trim().isEmpty)
          ? 'General'
          : rawCategory.trim();
      categoryPaisaMap[category] = (categoryPaisaMap[category] ?? 0) + paisa;
    }

    for (final t in monthTransactions) {
      addCategorySpend(t.category, t.amount.paisa);
    }

    // Include shared expenses that are not duplicate transactions
    for (final e in standaloneExpenses) {
      final descLower = e.description.toLowerCase();
      String cat = 'Flat Shared';
      if (descLower.contains('utilit') ||
          descLower.contains('bijli') ||
          descLower.contains('electric') ||
          descLower.contains('gas')) {
        cat = 'Utilities';
      } else if (descLower.contains('grocer') ||
          descLower.contains('ration') ||
          descLower.contains('food')) {
        cat = 'Groceries';
      } else if (descLower.contains('rent') || descLower.contains('kiraya')) {
        cat = 'Rent';
      } else if (descLower.contains('internet') ||
          descLower.contains('wifi') ||
          descLower.contains('wi-fi')) {
        cat = 'Internet & Wi-Fi';
      }
      addCategorySpend(cat, e.totalAmount.paisa);
    }

    final Map<String, Money> categorySpending = {};
    int totalSpentPaisa = 0;
    categoryPaisaMap.forEach((cat, p) {
      categorySpending[cat] = Money.fromPaisa(p);
      totalSpentPaisa += p;
    });

    final totalSpent = Money.fromPaisa(totalSpentPaisa);

    // 2. Category Shares
    final Map<String, double> categoryShares = {};
    if (totalSpentPaisa > 0) {
      categoryPaisaMap.forEach((cat, p) {
        categoryShares[cat] = p / totalSpentPaisa;
      });
    }

    // 3. Budgets & Utilizations
    final monthBudgets = budgets.where((b) {
      if (b.year != year || b.month != month) return false;
      if (workspaceId != null &&
          workspaceId != 'all' &&
          b.workspaceId != null &&
          b.workspaceId != workspaceId) {
        return false;
      }
      return true;
    }).toList();

    int totalBudgetPaisa = 0;
    final List<BudgetUtilization> utilizations = [];
    final Set<String> budgetedCategories = {};

    for (final b in monthBudgets) {
      budgetedCategories.add(b.category.toLowerCase());
      totalBudgetPaisa += b.limitAmount.paisa;
      final spentPaisa = categoryPaisaMap[b.category] ?? 0;
      utilizations.add(BudgetUtilization(
        budget: b,
        spentAmount: Money.fromPaisa(spentPaisa),
      ));
    }

    // Sort utilizations: highest utilization percentage first
    utilizations.sort((a, b) => b.percentage.compareTo(a.percentage));

    final totalBudget = Money.fromPaisa(totalBudgetPaisa);

    // 4. Daily Spend Progression (1..daysInMonth)
    final Map<int, int> dailyPaisaMap = {};
    for (int d = 1; d <= daysInMonth; d++) {
      dailyPaisaMap[d] = 0;
    }

    for (final t in monthTransactions) {
      final day = t.date.day;
      if (day >= 1 && day <= daysInMonth) {
        dailyPaisaMap[day] = (dailyPaisaMap[day] ?? 0) + t.amount.paisa;
      }
    }
    for (final e in standaloneExpenses) {
      final day = e.date.day;
      if (day >= 1 && day <= daysInMonth) {
        dailyPaisaMap[day] = (dailyPaisaMap[day] ?? 0) + e.totalAmount.paisa;
      }
    }

    int runningCumulativePaisa = 0;
    final List<DailySpendPoint> dailyTrends = [];
    for (int d = 1; d <= daysInMonth; d++) {
      final daySpend = dailyPaisaMap[d] ?? 0;
      runningCumulativePaisa += daySpend;
      dailyTrends.add(DailySpendPoint(
        day: d,
        amount: Money.fromPaisa(daySpend),
        cumulativeAmount: Money.fromPaisa(runningCumulativePaisa),
      ));
    }

    // 5. Projected Monthly Spend & Burn Rate
    final now = DateTime.now();
    final isCurrentMonth = now.year == year && now.month == month;
    final daysElapsed = isCurrentMonth ? now.day.clamp(1, daysInMonth) : daysInMonth;
    
    final int projectedPaisa;
    if (daysElapsed > 0) {
      final dailyAveragePaisa = totalSpentPaisa / daysElapsed;
      projectedPaisa = (dailyAveragePaisa * daysInMonth).round();
    } else {
      projectedPaisa = totalSpentPaisa;
    }
    final projectedSpend = Money.fromPaisa(projectedPaisa);

    // 6. Upcoming Unpaid Recurring Bills
    int upcomingObligationPaisa = 0;
    for (final b in monthBills) {
      for (final m in b.members) {
        if (!m.isPaid) {
          upcomingObligationPaisa += m.shareAmount.paisa;
        }
      }
    }
    final upcomingBillsObligation = Money.fromPaisa(upcomingObligationPaisa);

    // 7. Member Contribution Distribution
    final Map<String, int> memberPaisaMap = {};
    for (final e in monthExpenses) {
      for (final p in e.participants) {
        if (p.actualContribution.paisa > 0) {
          final person = people.where((x) => x.id == p.personId).firstOrNull;
          final name = person?.name ?? 'Roommate';
          memberPaisaMap[name] =
              (memberPaisaMap[name] ?? 0) + p.actualContribution.paisa;
        }
      }
    }

    final Map<String, Money> memberContributions = {};
    memberPaisaMap.forEach((name, p) {
      memberContributions[name] = Money.fromPaisa(p);
    });

    return SpendingAnalyticsData(
      month: month,
      year: year,
      totalSpent: totalSpent,
      totalBudget: totalBudget,
      categorySpending: categorySpending,
      categoryShares: categoryShares,
      utilizations: utilizations,
      dailyTrends: dailyTrends,
      projectedSpend: projectedSpend,
      upcomingBillsObligation: upcomingBillsObligation,
      memberContributions: memberContributions,
    );
  }
}
