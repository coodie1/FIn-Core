import 'package:flutter/material.dart';

import '../../../core/domain/money.dart';
import '../../../theme/app_theme.dart';
import '../budget_models.dart';

class CashFlowForecastCard extends StatelessWidget {
  const CashFlowForecastCard({
    super.key,
    required this.data,
  });

  final SpendingAnalyticsData data;

  @override
  Widget build(BuildContext context) {
    final committedPaisa =
        data.totalSpent.paisa + data.upcomingBillsObligation.paisa;
    final committed = Money.fromPaisa(committedPaisa);

    final netBufferPaisa = data.totalBudget.paisa - committedPaisa;
    final hasSurplus = netBufferPaisa >= 0;
    final bufferMoney = Money.fromPaisa(netBufferPaisa.abs());

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppTheme.borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppTheme.glassEmerald,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppTheme.brightEmerald.withValues(alpha: 0.3)),
                ),
                child: const Icon(Icons.account_balance_rounded,
                    color: AppTheme.brightEmerald, size: 17),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cash Flow & Obligations Forecast',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'Actual spend + upcoming recurring rent & bills',
                      style: TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: (hasSurplus ? AppTheme.brightEmerald : AppTheme.amber)
                      .withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (hasSurplus ? AppTheme.brightEmerald : AppTheme.amber)
                        .withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  hasSurplus
                      ? 'SURPLUS: ${bufferMoney.formatted}'
                      : 'DEFICIT: -${bufferMoney.formatted}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: hasSurplus ? AppTheme.brightEmerald : AppTheme.amber,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          // 4 Metric Columns
          LayoutBuilder(builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 420;
            return GridView.count(
              crossAxisCount: isNarrow ? 2 : 4,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: isNarrow ? 1.9 : 1.7,
              children: [
                _buildMetricCell(
                  label: 'MTD Actual Spend',
                  value: data.totalSpent.formatted,
                  icon: Icons.receipt_long_rounded,
                  iconColor: AppTheme.brightEmerald,
                ),
                _buildMetricCell(
                  label: 'Projected End Month',
                  value: data.projectedSpend.formatted,
                  icon: Icons.trending_up_rounded,
                  iconColor: Colors.blueAccent,
                ),
                _buildMetricCell(
                  label: 'Pending Rent & Bills',
                  value: data.upcomingBillsObligation.formatted,
                  icon: Icons.pending_actions_rounded,
                  iconColor: AppTheme.amber,
                ),
                _buildMetricCell(
                  label: 'Total Committed',
                  value: committed.formatted,
                  icon: Icons.savings_outlined,
                  iconColor: hasSurplus ? AppTheme.brightEmerald : const Color(0xFFEF4444),
                ),
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _buildMetricCell({
    required String label,
    required String value,
    required IconData icon,
    required Color iconColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.deepTeal.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, size: 13, color: iconColor),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppTheme.mutedLight,
                    fontWeight: FontWeight.w600,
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
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
