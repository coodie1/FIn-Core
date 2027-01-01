import 'package:flutter/material.dart';

import 'expense_sheet_palette.dart';

/// One proportional slice inside [AnimatedContributionBar].
@immutable
class ContributionSegment {
  const ContributionSegment({
    required this.id,
    required this.label,
    required this.amountPaisa,
    required this.color,
    this.displayPct,
  });

  final String id;
  final String label;
  final int amountPaisa;
  final Color color;
  final String? displayPct;
}

/// Blue-only horizontal stacked proportional contribution bar matching
/// References A and B.
///
/// Guarantees:
/// - Smoothly interpolates segment proportions using a single finite
///   [AnimationController] (retargets cleanly from currently rendered widths).
/// - Uses integer-paisa totals; segment pixel widths sum cleanly to track width
///   with zero rounding gaps, zero overflow, and zero negative widths.
/// - Shows a muted unallocated remainder segment when under-allocated.
/// - Displays bounded error styling + accessible label when over-allocated.
/// - Never creates perpetual tickers or uses unrelated rainbow colors.
class AnimatedContributionBar extends StatefulWidget {
  const AnimatedContributionBar({
    super.key,
    required this.segments,
    required this.totalPaisa,
    this.height = 30,
    this.semanticSummary,
    this.duration = const Duration(milliseconds: 320),
  });

  final List<ContributionSegment> segments;
  final int totalPaisa;
  final double height;
  final String? semanticSummary;
  final Duration duration;

  @override
  State<AnimatedContributionBar> createState() =>
      _AnimatedContributionBarState();
}

class _AnimatedContributionBarState extends State<AnimatedContributionBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  Map<String, double> _startFractions = {};
  Map<String, double> _targetFractions = {};
  bool _seeded = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration, value: 1.0);
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_seeded) {
      _seeded = true;
      _applyTargets(animate: false);
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedContributionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    _applyTargets(animate: !reduce);
  }

  Map<String, double> _computeTargetFractions() {
    final activeSum =
        widget.segments.fold<int>(0, (s, seg) => s + (seg.amountPaisa > 0 ? seg.amountPaisa : 0));
    final denom = widget.totalPaisa > 0
        ? (activeSum > widget.totalPaisa ? activeSum : widget.totalPaisa)
        : (activeSum > 0 ? activeSum : 1);

    final out = <String, double>{};
    for (final seg in widget.segments) {
      out[seg.id] = seg.amountPaisa <= 0 ? 0.0 : (seg.amountPaisa / denom).clamp(0.0, 1.0);
    }
    return out;
  }

  void _applyTargets({required bool animate}) {
    final nextTargets = _computeTargetFractions();
    final t = _anim.value;
    final nextStarts = <String, double>{};
    final allKeys = {..._targetFractions.keys, ...nextTargets.keys};

    var changed = false;
    for (final k in allKeys) {
      final prevStart = _startFractions[k] ?? 0.0;
      final prevTarget = _targetFractions[k] ?? 0.0;
      final current = prevStart + (prevTarget - prevStart) * t;
      final target = nextTargets[k] ?? 0.0;
      nextStarts[k] = animate ? current : target;
      if ((current - target).abs() > 0.001) changed = true;
    }

    _startFractions = nextStarts;
    _targetFractions = nextTargets;

    if (!animate) {
      _ctrl.value = 1.0;
    } else if (changed) {
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeSum = widget.segments
        .fold<int>(0, (s, seg) => s + (seg.amountPaisa > 0 ? seg.amountPaisa : 0));
    final isOverAllocated = widget.totalPaisa > 0 && activeSum > widget.totalPaisa;
    final label = widget.semanticSummary ??
        (isOverAllocated
            ? 'Over-allocated contribution bar'
            : 'Contribution breakdown bar');

    return Semantics(
      label: label,
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          final t = _anim.value;
          final items = widget.segments.where((s) => s.amountPaisa > 0 || (_startFractions[s.id] ?? 0) > 0.001).toList();

          return Container(
            height: widget.height,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: ExpenseSheetPalette.trackBackground,
              borderRadius: BorderRadius.circular(widget.height / 2),
              border: Border.all(
                color: isOverAllocated
                    ? ExpenseSheetPalette.coralDebt.withValues(alpha: 0.85)
                    : ExpenseSheetPalette.standardBorder,
                width: isOverAllocated ? 1.3 : 0.8,
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final trackW = constraints.maxWidth;
                if (trackW <= 0 || items.isEmpty) {
                  return const SizedBox.expand();
                }

                // Reserve a crisp 4px coral excess marker cap on the right edge
                // when over-allocated — preserving pure graduated blue segments.
                const excessMarkerW = 4.0;
                final usableW = isOverAllocated
                    ? (trackW - excessMarkerW).clamp(0.0, trackW)
                    : trackW;

                final rawFracs = items.map((seg) {
                  final a = _startFractions[seg.id] ?? 0.0;
                  final b = _targetFractions[seg.id] ?? 0.0;
                  return (a + (b - a) * t).clamp(0.0, 1.0);
                }).toList();

                final sumFrac = rawFracs.fold<double>(0.0, (s, f) => s + f);
                final scale = sumFrac > 1.0 ? 1.0 / sumFrac : 1.0;

                // Convert fractions to exact pixel widths avoiding gaps/overflow.
                final widths = <double>[];
                var used = 0.0;
                for (var i = 0; i < rawFracs.length; i++) {
                  final w = (rawFracs[i] * scale * usableW)
                      .clamp(0.0, usableW - used);
                  widths.add(w);
                  used += w;
                }
                final remainderW = (usableW - used).clamp(0.0, usableW);
                final denom = widget.totalPaisa > 0
                    ? widget.totalPaisa
                    : (activeSum > 0 ? activeSum : 1);

                return Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      if (widths[i] > 0.5)
                        Container(
                          width: widths[i],
                          height: double.infinity,
                          decoration: BoxDecoration(
                            color: items[i].color,
                            border: i < items.length - 1 ||
                                    remainderW > 0.5 ||
                                    isOverAllocated
                                ? const Border(
                                    right: BorderSide(
                                      color: ExpenseSheetPalette.trackBackground,
                                      width: 1.5,
                                    ),
                                  )
                                : null,
                          ),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: widths[i] >= 28 && widget.height >= 24
                              ? FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    _resolveSegmentLabel(
                                      items[i],
                                      denom,
                                      widths[i],
                                    ),
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: widths[i] >= 52
                                          ? 12
                                          : widths[i] >= 36
                                              ? 10.5
                                              : 9.5,
                                      fontWeight: FontWeight.w600,
                                      color: _contrastInkFor(items[i].color),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                )
                              : null,
                        ),
                    if (remainderW > 0.5)
                      Container(
                        width: remainderW,
                        height: double.infinity,
                        color: const Color(0xFF1A222C),
                      ),
                    if (isOverAllocated)
                      Container(
                        width: excessMarkerW,
                        height: double.infinity,
                        color: ExpenseSheetPalette.coralDebt,
                      ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  /// Formats percentage labels accurately without mutating underlying allocations:
  /// e.g. equal thirds display `33.3%` where width permits instead of `33%`.
  static String _resolveSegmentLabel(
    ContributionSegment seg,
    int denomPaisa,
    double segmentWidth,
  ) {
    if (seg.displayPct != null) return seg.displayPct!;
    if (denomPaisa <= 0 || seg.amountPaisa <= 0) return '0%';
    final pct = (seg.amountPaisa / denomPaisa) * 100.0;
    final nearestInt = pct.round();
    final fracError = (pct - nearestInt).abs();
    if (fracError >= 0.05 && segmentWidth >= 42) {
      final oneDec = pct.toStringAsFixed(1);
      return oneDec.endsWith('.0') ? '$nearestInt%' : '$oneDec%';
    }
    return '$nearestInt%';
  }

  static Color _contrastInkFor(Color fill) =>
      fill.computeLuminance() > 0.36
          ? ExpenseSheetPalette.primaryActionInk
          : ExpenseSheetPalette.primaryText;
}
