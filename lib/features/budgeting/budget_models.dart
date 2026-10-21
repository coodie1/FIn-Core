import 'package:uuid/uuid.dart';

import '../../core/domain/money.dart';

class CategoryBudget {
  CategoryBudget({
    String? id,
    this.workspaceId,
    required this.category,
    required this.month,
    required this.year,
    required this.limitAmount,
    this.alertThreshold = 0.8,
    this.isDemo = false,
  }) : id = id ?? const Uuid().v4();

  final String id;
  final String? workspaceId;
  final String category;
  final int month; // 1 - 12
  final int year;
  final Money limitAmount;
  final double alertThreshold; // e.g. 0.8 for 80%
  final bool isDemo;

  Map<String, dynamic> toJson() => {
        'id': id,
        'workspaceId': workspaceId,
        'category': category,
        'month': month,
        'year': year,
        'limitPaisa': limitAmount.paisa,
        'alertThreshold': alertThreshold,
        'isDemo': isDemo,
      };

  factory CategoryBudget.fromJson(Map<String, dynamic> json) => CategoryBudget(
        id: json['id'] as String?,
        workspaceId: json['workspaceId'] as String?,
        category: json['category'] as String,
        month: json['month'] as int,
        year: json['year'] as int,
        limitAmount: Money.fromPaisa(json['limitPaisa'] as int),
        alertThreshold: (json['alertThreshold'] as num?)?.toDouble() ?? 0.8,
        isDemo: json['isDemo'] as bool? ?? false,
      );

  CategoryBudget copyWith({
    String? workspaceId,
    String? category,
    int? month,
    int? year,
    Money? limitAmount,
    double? alertThreshold,
    bool? isDemo,
  }) {
    return CategoryBudget(
      id: id,
      workspaceId: workspaceId ?? this.workspaceId,
      category: category ?? this.category,
      month: month ?? this.month,
      year: year ?? this.year,
      limitAmount: limitAmount ?? this.limitAmount,
      alertThreshold: alertThreshold ?? this.alertThreshold,
      isDemo: isDemo ?? this.isDemo,
    );
  }
}

class BudgetUtilization {
  const BudgetUtilization({
    required this.budget,
    required this.spentAmount,
  });

  final CategoryBudget budget;
  final Money spentAmount;

  Money get remainingAmount {
    final remPaisa = budget.limitAmount.paisa - spentAmount.paisa;
    return Money.fromPaisa(remPaisa.clamp(0, double.infinity).toInt());
  }

  Money get overspentAmount {
    final overPaisa = spentAmount.paisa - budget.limitAmount.paisa;
    return Money.fromPaisa(overPaisa.clamp(0, double.infinity).toInt());
  }

  double get percentage {
    if (budget.limitAmount.paisa <= 0) return 0.0;
    return spentAmount.paisa / budget.limitAmount.paisa;
  }

  bool get isOverBudget => spentAmount.paisa > budget.limitAmount.paisa;

  bool get isNearLimit =>
      !isOverBudget && percentage >= budget.alertThreshold;
}

class DailySpendPoint {
  const DailySpendPoint({
    required this.day,
    required this.amount,
    required this.cumulativeAmount,
  });

  final int day;
  final Money amount;
  final Money cumulativeAmount;
}

class SpendingAnalyticsData {
  const SpendingAnalyticsData({
    required this.month,
    required this.year,
    required this.totalSpent,
    required this.totalBudget,
    required this.categorySpending,
    required this.categoryShares,
    required this.utilizations,
    required this.dailyTrends,
    required this.projectedSpend,
    required this.upcomingBillsObligation,
    required this.memberContributions,
  });

  final int month;
  final int year;
  final Money totalSpent;
  final Money totalBudget;
  final Map<String, Money> categorySpending;
  final Map<String, double> categoryShares;
  final List<BudgetUtilization> utilizations;
  final List<DailySpendPoint> dailyTrends;
  final Money projectedSpend;
  final Money upcomingBillsObligation;
  final Map<String, Money> memberContributions;

  Money get remainingBudget {
    final rem = totalBudget.paisa - totalSpent.paisa;
    return Money.fromPaisa(rem.clamp(0, double.infinity).toInt());
  }

  Money get overspentTotal {
    final over = totalSpent.paisa - totalBudget.paisa;
    return Money.fromPaisa(over.clamp(0, double.infinity).toInt());
  }

  double get overallUtilization {
    if (totalBudget.paisa <= 0) return 0.0;
    return totalSpent.paisa / totalBudget.paisa;
  }

  bool get isOverBudget => totalSpent.paisa > totalBudget.paisa;
}
