import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../../core/domain/money.dart';
import '../../../theme/app_animations.dart';
import '../../../theme/app_theme.dart';

class SpendingDonutChart extends StatefulWidget {
  const SpendingDonutChart({
    super.key,
    required this.categorySpending,
    required this.totalSpent,
  });

  final Map<String, Money> categorySpending;
  final Money totalSpent;

  static const List<Color> palette = [
    Color(0xFF409CFF), // Interactive blue
    Color(0xFF75B9FF), // Primary blue
    Color(0xFF285783), // Midnight lower mid
    Color(0xFFABD7FF), // Light icy blue
    Color(0xFF5D92CC), // Mid slate blue
    Color(0xFF78D5AE), // Muted success teal
    Color(0xFF83C6FF), // Receivable blue
    Color(0xFFC9E6FF), // Soft highlight blue
  ];

  @override
  State<SpendingDonutChart> createState() => _SpendingDonutChartState();
}

class _SpendingDonutChartState extends State<SpendingDonutChart> {
  int? _hoveredIndex;

  @override
  Widget build(BuildContext context) {
    if (widget.categorySpending.isEmpty || widget.totalSpent.paisa == 0) {
      return Container(
        height: 220,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.borderColor),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.pie_chart_outline_rounded,
                size: 36, color: AppTheme.mutedLight),
            SizedBox(height: 8),
            Text(
              'No expense data recorded for this month',
              style: TextStyle(color: AppTheme.mutedLight, fontSize: 13),
            ),
          ],
        ),
      );
    }

    final entries = widget.categorySpending.entries.toList()
      ..sort((a, b) => b.value.paisa.compareTo(a.value.paisa));

    final totalPaisa = widget.totalSpent.paisa;

    final selectedEntry = (_hoveredIndex != null && _hoveredIndex! < entries.length)
        ? entries[_hoveredIndex!]
        : null;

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
                child: const Icon(Icons.pie_chart_rounded,
                    color: AppTheme.brightEmerald, size: 17),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Category Breakdown',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'Proportional distribution of expenses',
                      style: TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                    ),
                  ],
                ),
              ),
              if (selectedEntry != null)
                TextButton(
                  onPressed: () => setState(() => _hoveredIndex = null),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: AppTheme.brightEmerald,
                  ),
                  child: const Text('Reset', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              // Donut Ring Canvas
              AnimatedChartReveal(
                replayKey: totalPaisa,
                builder: (context, progress) => SizedBox(
                  width: 170,
                  height: 170,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CustomPaint(
                        size: const Size(170, 170),
                        painter: _DonutChartPainter(
                          entries: entries,
                          totalPaisa: totalPaisa,
                          palette: SpendingDonutChart.palette,
                          selectedIndex: _hoveredIndex,
                          revealProgress: progress,
                        ),
                      ),
                      // Center Info
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            selectedEntry != null
                                ? selectedEntry.key
                                : 'Total Spent',
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: AppTheme.mutedLight,
                            ),
                          ),
                          const SizedBox(height: 2),
                          AnimatedMoneyText(
                            money: selectedEntry?.value ?? widget.totalSpent,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: selectedEntry != null
                                  ? SpendingDonutChart.palette[_hoveredIndex! %
                                      SpendingDonutChart.palette.length]
                                  : AppTheme.textPrimary,
                            ),
                          ),
                          if (selectedEntry != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              '${((selectedEntry.value.paisa / totalPaisa) * 100).toStringAsFixed(1)}%',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.brightEmerald,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 20),
              // Category Legend & percentages
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: List.generate(
                    entries.length.clamp(0, 6),
                    (i) {
                      final item = entries[i];
                      final color = SpendingDonutChart
                          .palette[i % SpendingDonutChart.palette.length];
                      final pct = (item.value.paisa / totalPaisa) * 100;
                      final isSelected = _hoveredIndex == i;

                      return AppScaleTap(
                        onTap: () {
                          setState(() {
                            _hoveredIndex = (_hoveredIndex == i) ? null : i;
                          });
                        },
                        child: AnimatedContainer(
                          duration: AppMotion.shortDuration,
                          curve: AppMotion.curveEnter,
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? color.withValues(alpha: 0.15)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(8),
                            border: isSelected
                                ? Border.all(
                                    color: color.withValues(alpha: 0.4),
                                    width: 1)
                                : null,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  item.key,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isSelected
                                        ? FontWeight.w800
                                        : FontWeight.w600,
                                    color: isSelected ? Colors.white : Colors.white70,
                                  ),
                                ),
                              ),
                              Text(
                                '${pct.toStringAsFixed(0)}%',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: color,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                item.value.formatted,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.mutedLight,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DonutChartPainter extends CustomPainter {
  _DonutChartPainter({
    required this.entries,
    required this.totalPaisa,
    required this.palette,
    this.selectedIndex,
    this.revealProgress = 1.0,
  });

  final List<MapEntry<String, Money>> entries;
  final int totalPaisa;
  final List<Color> palette;
  final int? selectedIndex;
  final double revealProgress;

  @override
  void paint(Canvas canvas, Size size) {
    if (totalPaisa <= 0 || entries.isEmpty || revealProgress <= 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    const strokeWidth = 18.0;
    final radius = (size.width - strokeWidth) / 2;

    double startAngle = -math.pi / 2;
    final maxTotalSweep = 2 * math.pi * revealProgress.clamp(0.0, 1.0);
    double sweptSoFar = 0;

    for (int i = 0; i < entries.length; i++) {
      final item = entries[i];
      final fullSweep = (item.value.paisa / totalPaisa) * 2 * math.pi;
      final remaining = maxTotalSweep - sweptSoFar;
      if (remaining <= 0) break;
      final sweepAngle = math.min(fullSweep, remaining);
      final isSelected = selectedIndex == i;
      final color = palette[i % palette.length];
      final drawSweep = sweepAngle - 0.04;
      if (drawSweep <= 0) {
        startAngle += fullSweep;
        sweptSoFar += sweepAngle;
        continue;
      }

      final paint = Paint()
        ..color = isSelected ? color : color.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSelected ? strokeWidth + 4 : strokeWidth
        ..strokeCap = StrokeCap.butt;

      if (isSelected) {
        final glowPaint = Paint()
          ..color = color.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth + 8
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          startAngle + 0.02,
          drawSweep,
          false,
          glowPaint,
        );
      }

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle + 0.02,
        drawSweep,
        false,
        paint,
      );

      startAngle += fullSweep;
      sweptSoFar += sweepAngle;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutChartPainter oldDelegate) {
    return oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.totalPaisa != totalPaisa ||
        oldDelegate.revealProgress != revealProgress;
  }
}
