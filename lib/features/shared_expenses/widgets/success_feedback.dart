import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/domain/money.dart';
import '../../../presentation/shared_workspace/animated_settlement_check.dart';
import 'expense_sheet_palette.dart';

/// Restrained finite settlement confirmation emblem matching Reference C:
/// self-drawing mint checkmark (`260ms`) + two subtle expanding mint rings
/// (`520ms`). Never loops and snaps directly under reduced motion.
class AnimatedSuccessRingCheck extends StatefulWidget {
  const AnimatedSuccessRingCheck({
    super.key,
    this.size = 76,
    this.color = ExpenseSheetPalette.mintSuccess,
  });

  final double size;
  final Color color;

  @override
  State<AnimatedSuccessRingCheck> createState() =>
      _AnimatedSuccessRingCheckState();
}

class _AnimatedSuccessRingCheckState extends State<AnimatedSuccessRingCheck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    if (reduce) {
      _ctrl.value = 1.0;
    } else {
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
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    return SizedBox(
      width: widget.size * 1.45,
      height: widget.size * 1.45,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          final t = _ctrl.value;
          final badgeScale = reduce
              ? 1.0
              : Curves.easeOutBack.transform((t / 0.55).clamp(0.0, 1.0));
          final ring1 = Curves.easeOutCubic.transform(t);
          final ring2 = Curves.easeOutCubic.transform(((t - 0.14) / 0.86).clamp(0.0, 1.0));

          return Stack(
            alignment: Alignment.center,
            children: [
              if (!reduce && t < 1.0) ...[
                _expandingRing(widget.size * (0.95 + ring1 * 0.45), (1.0 - ring1) * 0.36),
                if (t > 0.14)
                  _expandingRing(widget.size * (0.95 + ring2 * 0.28), (1.0 - ring2) * 0.22),
              ],
              Transform.scale(
                scale: badgeScale,
                child: Container(
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: 0.10),
                    border: Border.all(
                      color: widget.color,
                      width: 3.2,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: AnimatedSettlementCheck(
                    color: widget.color,
                    size: widget.size * 0.52,
                    animate: !reduce,
                    duration: const Duration(milliseconds: 260),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _expandingRing(double diameter, double alpha) => Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: widget.color.withValues(alpha: alpha.clamp(0.0, 1.0)),
            width: 2.0,
          ),
        ),
      );
}

OverlayEntry? _activeToastEntry;
Timer? _activeToastTimer;

/// Dismisses any visible expense confirmation toast safely.
void dismissExpenseRecordedToast() {
  _activeToastTimer?.cancel();
  _activeToastTimer = null;
  _activeToastEntry?.remove();
  _activeToastEntry = null;
}

/// Displays Reference C's compact floating confirmation toast strictly AFTER
/// authoritative local persistence succeeds, positioned safely above the
/// floating bottom navigation bar.
void showExpenseRecordedToast(
  BuildContext context, {
  required String description,
  required Money amount,
  Duration displayDuration = const Duration(seconds: 4),
}) {
  dismissExpenseRecordedToast();
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  final bottomClearance = MediaQuery.paddingOf(context).bottom + 102.0;

  final entry = OverlayEntry(
    builder: (ctx) => _ExpenseRecordedToastOverlay(
      description: description,
      amount: amount,
      bottomOffset: bottomClearance - 10,
      onDismiss: dismissExpenseRecordedToast,
    ),
  );

  _activeToastEntry = entry;
  overlay.insert(entry);
  _activeToastTimer = Timer(displayDuration, dismissExpenseRecordedToast);
}

class _ExpenseRecordedToastOverlay extends StatefulWidget {
  const _ExpenseRecordedToastOverlay({
    required this.description,
    required this.amount,
    required this.bottomOffset,
    required this.onDismiss,
  });

  final String description;
  final Money amount;
  final double bottomOffset;
  final VoidCallback onDismiss;

  @override
  State<_ExpenseRecordedToastOverlay> createState() =>
      _ExpenseRecordedToastOverlayState();
}

class _ExpenseRecordedToastOverlayState
    extends State<_ExpenseRecordedToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    if (reduce) {
      _ctrl.value = 1.0;
    } else {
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
    return Positioned(
      left: 18,
      right: 18,
      bottom: widget.bottomOffset,
      child: Material(
        color: Colors.transparent,
        child: FadeTransition(
          opacity: CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.25),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic)),
            child: Semantics(
              liveRegion: true,
              label:
                  'Expense recorded: ${widget.description}, ${widget.amount.formatted}',
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                decoration: BoxDecoration(
                  color: ExpenseSheetPalette.secondarySurface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: ExpenseSheetPalette.selectedBorder.withValues(alpha: 0.65),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ExpenseSheetPalette.mintSuccess.withValues(alpha: 0.12),
                        border: Border.all(
                          color: ExpenseSheetPalette.mintSuccess,
                          width: 1.6,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: const AnimatedSettlementCheck(
                        color: ExpenseSheetPalette.mintSuccess,
                        size: 16,
                        duration: Duration(milliseconds: 260),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Expense recorded',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: ExpenseSheetPalette.primaryText,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '${widget.description} · ${widget.amount.formatted}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: ExpenseSheetPalette.secondaryText,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Dismiss confirmation',
                      onPressed: widget.onDismiss,
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: ExpenseSheetPalette.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
