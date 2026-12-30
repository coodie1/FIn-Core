import 'package:flutter/material.dart';

import '../../core/domain/entities.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import '../shared_expenses/shared_expense_models.dart';
import 'budget_analytics_engine.dart';
import 'budget_models.dart';
import 'set_budget_dialog.dart';
import 'widgets/budget_progress_card.dart';
import 'widgets/cash_flow_forecast_card.dart';
import 'widgets/daily_burn_trend_chart.dart';
import 'widgets/spending_donut_chart.dart';

class BudgetAnalyticsView extends StatefulWidget {
  const BudgetAnalyticsView({
    super.key,
    required this.transactions,
    required this.sharedExpenses,
    required this.recurringBills,
    required this.budgets,
    required this.people,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.wide,
    required this.onDataChanged,
  });

  final List<LedgerTransaction> transactions;
  final List<SharedExpense> sharedExpenses;
  final List<RecurringBill> recurringBills;
  final List<CategoryBudget> budgets;
  final List<Person> people;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final bool wide;
  final VoidCallback onDataChanged;

  @override
  State<BudgetAnalyticsView> createState() => _BudgetAnalyticsViewState();
}

class _BudgetAnalyticsViewState extends State<BudgetAnalyticsView> {
  late int _selectedMonth;
  late int _selectedYear;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = now.month;
    _selectedYear = now.year;
  }

  void _prevMonth() {
    setState(() {
      if (_selectedMonth == 1) {
        _selectedMonth = 12;
        _selectedYear -= 1;
      } else {
        _selectedMonth -= 1;
      }
    });
  }

  void _nextMonth() {
    setState(() {
      if (_selectedMonth == 12) {
        _selectedMonth = 1;
        _selectedYear += 1;
      } else {
        _selectedMonth += 1;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final activeWs = widget.workspaces
        .where((w) => w.name == widget.activeWorkspaceName)
        .firstOrNull;
    final activeWsId = activeWs?.id;

    final analytics = BudgetAnalyticsEngine.computeAnalytics(
      month: _selectedMonth,
      year: _selectedYear,
      workspaceId: activeWsId,
      transactions: widget.transactions,
      sharedExpenses: widget.sharedExpenses,
      recurringBills: widget.recurringBills,
      budgets: widget.budgets,
      people: widget.people,
    );

    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    final monthLabel = '${months[_selectedMonth - 1]} $_selectedYear';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Month Selector & Header Banner
        _buildMonthSelectorHeader(monthLabel, activeWsId),
        const SizedBox(height: 18),

        // 4 KPI Stat Cards
        _buildSummaryCards(analytics),
        const SizedBox(height: 18),

        // Donut Chart & Daily Burn Chart
        if (widget.wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: SpendingDonutChart(
                  categorySpending: analytics.categorySpending,
                  totalSpent: analytics.totalSpent,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 6,
                child: DailyBurnTrendChart(
                  dailyTrends: analytics.dailyTrends,
                  totalBudget: analytics.totalBudget,
                  month: _selectedMonth,
                  year: _selectedYear,
                ),
              ),
            ],
          )
        else ...[
          SpendingDonutChart(
            categorySpending: analytics.categorySpending,
            totalSpent: analytics.totalSpent,
          ),
          const SizedBox(height: 16),
          DailyBurnTrendChart(
            dailyTrends: analytics.dailyTrends,
            totalBudget: analytics.totalBudget,
            month: _selectedMonth,
            year: _selectedYear,
          ),
        ],

        const SizedBox(height: 20),

        // Cash Flow & Recurring Obligations Forecast
        CashFlowForecastCard(data: analytics),
        const SizedBox(height: 24),

        // Category Budgets Header & Progress List
        _buildCategoryBudgetsSection(analytics, activeWsId),
        const SizedBox(height: 24),

        // Member Spending Contribution Breakdown (if shared flat)
        if (analytics.memberContributions.isNotEmpty) ...[
          _buildMemberContributionsSection(analytics),
          const SizedBox(height: 24),
        ],
      ],
    );
  }

  Widget _buildMonthSelectorHeader(String monthLabel, String? activeWsId) {
    return Row(
      children: [
        // Prev button
        IconButton(
          icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
          onPressed: _prevMonth,
          tooltip: 'Previous Month',
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: AppTheme.surfaceCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.calendar_month_rounded,
                  size: 15, color: AppTheme.brightEmerald),
              const SizedBox(width: 8),
              Text(
                monthLabel,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        // Next button
        IconButton(
          icon: const Icon(Icons.chevron_right_rounded, color: Colors.white),
          onPressed: _nextMonth,
          tooltip: 'Next Month',
        ),
        const Spacer(),
        // Set Budget Button
        AppScaleTap(
          onTap: () => showSetBudgetDialog(
            context,
            workspaceId: activeWsId,
            month: _selectedMonth,
            year: _selectedYear,
            onBudgetSaved: widget.onDataChanged,
          ),
          child: FilledButton.icon(
            onPressed: () => showSetBudgetDialog(
              context,
              workspaceId: activeWsId,
              month: _selectedMonth,
              year: _selectedYear,
              onBudgetSaved: widget.onDataChanged,
            ),
            icon: const Icon(Icons.add_rounded, size: 15),
            label: const Text('Set Category Budget',
                style: TextStyle(fontSize: 12)),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.emerald,
              foregroundColor: const Color(0xFF06101B),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCards(SpendingAnalyticsData data) {
    final isOver = data.isOverBudget;
    final totalBudget = data.totalBudget;
    final totalSpent = data.totalSpent;
    final utilizationPct = (data.overallUtilization * 100).toStringAsFixed(0);

    return LayoutBuilder(builder: (context, constraints) {
      final isNarrow = constraints.maxWidth < 600;
      return GridView.count(
        crossAxisCount: isNarrow ? 2 : 4,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: isNarrow ? 1.6 : 1.7,
        children: [
          _buildKpiCard(
            title: 'TOTAL BUDGET',
            value: totalBudget.paisa > 0 ? totalBudget.formatted : 'No Target',
            subtitle: '${data.utilizations.length} active categories',
            icon: Icons.savings_outlined,
            accentColor: AppTheme.brightEmerald,
          ),
          _buildKpiCard(
            title: 'MONTH-TO-DATE SPEND',
            value: totalSpent.formatted,
            subtitle: totalBudget.paisa > 0
                ? '$utilizationPct% of total budget'
                : 'Across all entries',
            icon: Icons.receipt_long_rounded,
            accentColor: isOver ? AppTheme.error : Colors.white,
          ),
          _buildKpiCard(
            title: isOver ? 'OVER BUDGET' : 'REMAINING BUFFER',
            value: isOver
                ? data.overspentTotal.formatted
                : (totalBudget.paisa > 0
                    ? data.remainingBudget.formatted
                    : 'Rs 0'),
            subtitle: isOver ? 'Exceeds budget target' : 'Safe to spend',
            icon: isOver
                ? Icons.warning_amber_rounded
                : Icons.check_circle_outline,
            accentColor: isOver ? AppTheme.error : AppTheme.brightEmerald,
          ),
          _buildKpiCard(
            title: 'PROJECTED SPEND',
            value: data.projectedSpend.formatted,
            subtitle: 'Based on current burn rate',
            icon: Icons.speed_rounded,
            accentColor: AppTheme.amber,
          ),
        ],
      );
    });
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color accentColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: accentColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: accentColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 10, color: AppTheme.mutedLight),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryBudgetsSection(
    SpendingAnalyticsData data,
    String? activeWsId,
  ) {
    if (data.utilizations.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(24),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.borderColor),
        ),
        child: Column(
          children: [
            const Icon(Icons.savings_outlined,
                size: 36, color: AppTheme.mutedLight),
            const SizedBox(height: 10),
            const Text(
              'No category budgets set for this month',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white),
            ),
            const SizedBox(height: 4),
            const Text(
              'Set target limits on Utilities, Groceries, Rent, and Dining to track burn rate.',
              style: TextStyle(fontSize: 12, color: AppTheme.mutedLight),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: () => showSetBudgetDialog(
                context,
                workspaceId: activeWsId,
                month: _selectedMonth,
                year: _selectedYear,
                onBudgetSaved: widget.onDataChanged,
              ),
              icon: const Icon(Icons.add, size: 15),
              label: const Text('Add First Budget'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.emerald,
                foregroundColor: const Color(0xFF06101B),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Category Budget Progress',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            Text(
              '${data.utilizations.length} categories tracked',
              style: const TextStyle(fontSize: 12, color: AppTheme.mutedLight),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ...data.utilizations.map((u) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: BudgetProgressCard(
              utilization: u,
              onEdit: () => showSetBudgetDialog(
                context,
                existingBudget: u.budget,
                workspaceId: activeWsId,
                month: _selectedMonth,
                year: _selectedYear,
                onBudgetSaved: widget.onDataChanged,
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildMemberContributionsSection(SpendingAnalyticsData data) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.group_rounded,
                  size: 16, color: AppTheme.brightEmerald),
              SizedBox(width: 8),
              Text(
                'Member Spend Contributions',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: data.memberContributions.entries.map((e) {
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.deepTeal.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 12,
                      backgroundColor: AppTheme.surfaceCardLight,
                      child: Text(
                        e.key[0].toUpperCase(),
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.brightEmerald),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.key,
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.white),
                        ),
                        Text(
                          e.value.formatted,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.brightEmerald,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
