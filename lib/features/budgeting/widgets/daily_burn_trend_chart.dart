import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../../core/domain/money.dart';
import '../../../theme/app_animations.dart';
import '../../../theme/app_theme.dart';
import '../budget_models.dart';

class DailyBurnTrendChart extends StatelessWidget {
  const DailyBurnTrendChart({
    super.key,
    required this.dailyTrends,
    required this.totalBudget,
    required this.month,
    required this.year,
  });

  final List<DailySpendPoint> dailyTrends;
  final Money totalBudget;
  final int month;
  final int year;

  @override
  Widget build(BuildContext context) {
    if (dailyTrends.isEmpty) {
      return const SizedBox.shrink();
    }

    final daysInMonth = dailyTrends.length;
    final now = DateTime.now();
    final isCurrentMonth = now.year == year && now.month == month;
    final currentDay = isCurrentMonth ? now.day.clamp(1, daysInMonth) : daysInMonth;

    final maxCumulativePaisa = math.max(
      totalBudget.paisa,
      dailyTrends.last.cumulativeAmount.paisa,
    );

    final currentSpendPaisa = dailyTrends[currentDay - 1].cumulativeAmount.paisa;
    final expectedPacePaisa = totalBudget.paisa > 0
        ? (totalBudget.paisa * (currentDay / daysInMonth)).round()
        : 0;

    final isOverPace = totalBudget.paisa > 0 && currentSpendPaisa > expectedPacePaisa;
    final isOverTotal = totalBudget.paisa > 0 && currentSpendPaisa > totalBudget.paisa;

    final paceColor = isOverTotal
        ? AppTheme.error
        : (isOverPace ? AppTheme.amber : AppTheme.brightEmerald);

    final paceLabel = isOverTotal
        ? 'Over Budget'
        : (isOverPace ? 'Pacing Ahead' : 'Pacing On Track');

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
                child: const Icon(Icons.trending_up_rounded,
                    color: AppTheme.brightEmerald, size: 17),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Monthly Burn Rate & Trajectory',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'Cumulative spend vs linear budget pace',
                      style: TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: paceColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: paceColor.withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isOverTotal
                          ? Icons.warning_rounded
                          : (isOverPace
                              ? Icons.speed_rounded
                              : Icons.check_circle_rounded),
                      size: 13,
                      color: paceColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      paceLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: paceColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          // Chart Canvas
          AnimatedChartReveal(
            replayKey: '$year-$month-$currentSpendPaisa-${totalBudget.paisa}',
            builder: (context, progress) => SizedBox(
              height: 180,
              width: double.infinity,
              child: CustomPaint(
                painter: _BurnChartPainter(
                  points: dailyTrends,
                  totalBudgetPaisa: totalBudget.paisa,
                  maxPaisa: maxCumulativePaisa > 0 ? maxCumulativePaisa : 1,
                  currentDay: currentDay,
                  paceColor: paceColor,
                  revealProgress: progress,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          // Legend Row
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Container(
                    width: 12,
                    height: 3,
                    decoration: BoxDecoration(
                      color: paceColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text('Actual Spend',
                      style: TextStyle(fontSize: 11, color: AppTheme.mutedLight)),
                ],
              ),
              if (totalBudget.paisa > 0) ...[
                const SizedBox(width: 20),
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 1.5,
                      color: Colors.white38,
                    ),
                    const SizedBox(width: 6),
                    Text('Linear Budget Target (${totalBudget.formatted})',
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.mutedLight)),
                  ],
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _BurnChartPainter extends CustomPainter {
  _BurnChartPainter({
    required this.points,
    required this.totalBudgetPaisa,
    required this.maxPaisa,
    required this.currentDay,
    required this.paceColor,
    this.revealProgress = 1.0,
  });

  final List<DailySpendPoint> points;
  final int totalBudgetPaisa;
  final int maxPaisa;
  final int currentDay;
  final Color paceColor;
  final double revealProgress;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;

    final double paddingLeft = 10;
    final double paddingRight = 10;
    final double paddingTop = 15;
    final double paddingBottom = 25;

    final chartWidth = size.width - paddingLeft - paddingRight;
    final chartHeight = size.height - paddingTop - paddingBottom;

    // Draw horizontal grid lines
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.07)
      ..strokeWidth = 1;

    for (int i = 0; i <= 3; i++) {
      final y = paddingTop + (chartHeight / 3) * i;
      canvas.drawLine(
        Offset(paddingLeft, y),
        Offset(size.width - paddingRight, y),
        gridPaint,
      );
    }

    // 1. Draw Target Budget Pace Line
    if (totalBudgetPaisa > 0) {
      final targetPaint = Paint()
        ..color = Colors.white38
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;

      final startY = paddingTop + chartHeight;
      final endY = paddingTop +
          chartHeight -
          (chartHeight * (totalBudgetPaisa / maxPaisa));

      canvas.drawLine(
        Offset(paddingLeft, startY),
        Offset(size.width - paddingRight, endY),
        targetPaint,
      );
    }

    // 2. Build Spend Curve Path
    final path = Path();
    final fillPath = Path();

    double getX(int day) {
      return paddingLeft + ((day - 1) / (points.length - 1)) * chartWidth;
    }

    double getY(int paisa) {
      final ratio = (paisa / maxPaisa).clamp(0.0, 1.0);
      return paddingTop + chartHeight - (ratio * chartHeight);
    }

    final activePoints = points.take(currentDay).toList();
    if (activePoints.isNotEmpty) {
      path.moveTo(getX(activePoints.first.day), getY(activePoints.first.cumulativeAmount.paisa));
      fillPath.moveTo(getX(activePoints.first.day), paddingTop + chartHeight);
      fillPath.lineTo(getX(activePoints.first.day), getY(activePoints.first.cumulativeAmount.paisa));

      for (int i = 1; i < activePoints.length; i++) {
        final prev = activePoints[i - 1];
        final curr = activePoints[i];

        final xPrev = getX(prev.day);
        final yPrev = getY(prev.cumulativeAmount.paisa);
        final xCurr = getX(curr.day);
        final yCurr = getY(curr.cumulativeAmount.paisa);

        final controlX1 = xPrev + (xCurr - xPrev) / 2;
        final controlX2 = xPrev + (xCurr - xPrev) / 2;

        path.cubicTo(controlX1, yPrev, controlX2, yCurr, xCurr, yCurr);
        fillPath.cubicTo(controlX1, yPrev, controlX2, yCurr, xCurr, yCurr);
      }

      fillPath.lineTo(getX(activePoints.last.day), paddingTop + chartHeight);
      fillPath.close();

      // Progressive left-to-right sweep reveal for fill & curve
      final clamped = revealProgress.clamp(0.0, 1.0);
      final revealRight = paddingLeft + (chartWidth * clamped);
      final fillAlpha = ((clamped - 0.15) / 0.85).clamp(0.0, 1.0);

      canvas.save();
      canvas.clipRect(Rect.fromLTRB(0, 0, revealRight + 12, size.height));

      if (fillAlpha > 0) {
        final fillPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              paceColor.withValues(alpha: 0.28 * fillAlpha),
              paceColor.withValues(alpha: 0.0),
            ],
          ).createShader(
            Rect.fromLTWH(paddingLeft, paddingTop, chartWidth, chartHeight),
          );
        canvas.drawPath(fillPath, fillPaint);
      }

      final strokePaint = Paint()
        ..color = paceColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(path, strokePaint);
      canvas.restore();

      // Current Day Pulse Point reveals smoothly as line arrives
      final lastPoint = activePoints.last;
      final curX = getX(lastPoint.day);
      final curY = getY(lastPoint.cumulativeAmount.paisa);
      final dotScale = ((clamped - 0.72) / 0.28).clamp(0.0, 1.0);
      if (dotScale > 0) {
        final haloPaint = Paint()
          ..color = paceColor.withValues(alpha: 0.3 * dotScale)
          ..style = PaintingStyle.fill;
        canvas.drawCircle(Offset(curX, curY), 7 * dotScale, haloPaint);

        final dotPaint = Paint()
          ..color = Colors.white.withValues(alpha: dotScale)
          ..style = PaintingStyle.fill;
        canvas.drawCircle(Offset(curX, curY), 3.5 * dotScale, dotPaint);
      }
    }

    // Draw Day X-Axis labels
    final textPainter = TextPainter(textDirection: TextDirection.ltr);
    final daysToLabel = [1, (points.length / 2).round(), points.length];
    for (final day in daysToLabel) {
      textPainter.text = TextSpan(
        text: 'Day $day',
        style: const TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontSize: 10,
          color: AppTheme.mutedLight,
        ),
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(getX(day) - (textPainter.width / 2), size.height - 18),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BurnChartPainter oldDelegate) {
    return oldDelegate.currentDay != currentDay ||
        oldDelegate.totalBudgetPaisa != totalBudgetPaisa ||
        oldDelegate.maxPaisa != maxPaisa ||
        oldDelegate.revealProgress != revealProgress;
  }
}
