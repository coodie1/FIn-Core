import 'package:flutter/material.dart';

import '../../../theme/app_animations.dart';
import '../../../theme/app_theme.dart';
import '../budget_models.dart';

class BudgetProgressCard extends StatelessWidget {
  const BudgetProgressCard({
    super.key,
    required this.utilization,
    required this.onEdit,
  });

  final BudgetUtilization utilization;
  final VoidCallback onEdit;

  IconData _getCategoryIcon(String category) {
    final lower = category.toLowerCase();
    if (lower.contains('utilit') || lower.contains('bijli') || lower.contains('gas')) {
      return Icons.bolt_rounded;
    }
    if (lower.contains('grocer') || lower.contains('ration') || lower.contains('food')) {
      return Icons.shopping_basket_rounded;
    }
    if (lower.contains('rent') || lower.contains('kiraya')) {
      return Icons.home_rounded;
    }
    if (lower.contains('internet') || lower.contains('wi-fi') || lower.contains('wifi')) {
      return Icons.wifi_rounded;
    }
    if (lower.contains('din') || lower.contains('restaurant') || lower.contains('chai')) {
      return Icons.restaurant_rounded;
    }
    if (lower.contains('fuel') || lower.contains('transport') || lower.contains('petrol')) {
      return Icons.local_gas_station_rounded;
    }
    if (lower.contains('maint') || lower.contains('clean') || lower.contains('maid')) {
      return Icons.handyman_rounded;
    }
    return Icons.category_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final budget = utilization.budget;
    final pct = utilization.percentage;
    final isOver = utilization.isOverBudget;
    final isNear = utilization.isNearLimit;

    final Color statusColor;
    final String statusLabel;

    if (isOver) {
      statusColor = AppTheme.error;
      statusLabel = 'OVER by ${utilization.overspentAmount.formatted}';
    } else if (isNear) {
      statusColor = AppTheme.amber;
      statusLabel = '${utilization.remainingAmount.formatted} remaining';
    } else {
      statusColor = AppTheme.brightEmerald;
      statusLabel = '${utilization.remainingAmount.formatted} remaining';
    }

    final barColor = isOver
        ? AppTheme.error
        : (isNear ? AppTheme.amber : AppTheme.brightEmerald);

    final clampedRatio = pct.clamp(0.0, 1.0);

    return AppScaleTap(
      onTap: onEdit,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isOver
                ? AppTheme.error.withValues(alpha: 0.4)
                : AppTheme.borderColor,
          ),
          boxShadow: [
            BoxShadow(
              color: isOver
                  ? AppTheme.error.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.15),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                  ),
                  child: Icon(
                    _getCategoryIcon(budget.category),
                    color: statusColor,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              budget.category,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isOver) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.error.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                    color: AppTheme.error.withValues(alpha: 0.5)),
                              ),
                              child: const Text(
                                'EXCEEDED',
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFFEF4444),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        statusLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      utilization.spentAmount.formatted,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'of ${budget.limitAmount.formatted}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.mutedLight,
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 6),
                const Icon(Icons.edit_outlined,
                    size: 14, color: AppTheme.mutedLight),
              ],
            ),
            const SizedBox(height: 12),
            // Progress Bar
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Stack(
                children: [
                  Container(
                    height: 8,
                    width: double.infinity,
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(
                      begin: 0.0,
                      end: clampedRatio,
                    ),
                    duration: AppMotion.isReducedMotion(context)
                        ? Duration.zero
                        : AppDurations.chart,
                    curve: AppCurves.decelerate,
                    builder: (context, animatedRatio, _) =>
                        FractionallySizedBox(
                      widthFactor: animatedRatio.clamp(0.0, 1.0),
                      child: Container(
                        height: 8,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          gradient: LinearGradient(
                            colors: [
                              barColor.withValues(alpha: 0.7),
                              barColor,
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: barColor.withValues(alpha: 0.35),
                              blurRadius: 4,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${(pct * 100).toStringAsFixed(0)}% utilized',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
                Text(
                  isOver ? 'Exceeded Budget' : 'Within Budget',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppTheme.mutedLight,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
