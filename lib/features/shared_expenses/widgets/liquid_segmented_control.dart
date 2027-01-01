import 'package:flutter/material.dart';

import '../../../theme/app_animations.dart';
import 'expense_sheet_palette.dart';

/// Descriptor for one option inside [LiquidSegmentedControl].
@immutable
class LiquidSegment<T> {
  const LiquidSegment({
    required this.value,
    required this.label,
    this.key,
  });

  final T value;
  final String label;
  final Key? key;
}

/// Reusable 2–4 option liquid segmented control matching References A, B, and C.
///
/// Uses a single continuous sliding pill (`300ms`, `AppCurves.liquid`) with
/// zero layout jumps, `48dp` minimum touch targets, semantic selection state,
/// and instant snapping under reduced motion / `accessibleNavigation`.
class LiquidSegmentedControl<T> extends StatelessWidget {
  const LiquidSegmentedControl({
    super.key,
    required this.segments,
    required this.selectedValue,
    required this.onChanged,
    this.height = 46,
    this.activeFill = ExpenseSheetPalette.selectedPill,
    this.activeBorder = ExpenseSheetPalette.selectedBorder,
    this.activeTextColor = ExpenseSheetPalette.primaryText,
    this.inactiveTextColor = ExpenseSheetPalette.secondaryText,
    this.trackFill = ExpenseSheetPalette.secondarySurface,
  });

  final List<LiquidSegment<T>> segments;
  final T selectedValue;
  final ValueChanged<T> onChanged;
  final double height;
  final Color activeFill;
  final Color activeBorder;
  final Color activeTextColor;
  final Color inactiveTextColor;
  final Color trackFill;

  @override
  Widget build(BuildContext context) {
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    final count = segments.length;
    final idx = segments.indexWhere((s) => s.value == selectedValue).clamp(0, count - 1);
    final alignX = count <= 1 ? 0.0 : -1.0 + (2.0 * idx / (count - 1));

    return Container(
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: trackFill,
        borderRadius: BorderRadius.circular(height / 2),
        border: Border.all(color: ExpenseSheetPalette.standardBorder, width: 0.9),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final pillW = count > 0 ? constraints.maxWidth / count : constraints.maxWidth;
          return Stack(
            children: [
              AnimatedAlign(
                duration: reduce ? Duration.zero : const Duration(milliseconds: 300),
                curve: AppCurves.liquid,
                alignment: Alignment(alignX, 0),
                child: Container(
                  width: pillW,
                  height: double.infinity,
                  decoration: BoxDecoration(
                    color: activeFill,
                    borderRadius: BorderRadius.circular((height - 6) / 2),
                    border: Border.all(color: activeBorder, width: 0.9),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final seg in segments)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: seg.value == selectedValue,
                        label: seg.label,
                        child: InkWell(
                          key: seg.key,
                          borderRadius: BorderRadius.circular((height - 6) / 2),
                          onTap: () {
                            if (seg.value != selectedValue) {
                              onChanged(seg.value);
                            }
                          },
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  seg.label,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: seg.value == selectedValue
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: seg.value == selectedValue
                                        ? activeTextColor
                                        : inactiveTextColor,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
