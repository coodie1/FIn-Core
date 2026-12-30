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
VoidCallback? _activeToastExit;

/// Dismisses any visible expense confirmation toast safely.
///
/// When [immediate] is `true`, removes the overlay immediately without an exit
/// transition (used for replacement and widget-test teardown).
void dismissExpenseRecordedToast({bool immediate = true}) {
  _activeToastTimer?.cancel();
  _activeToastTimer = null;
  if (!immediate && _activeToastExit != null) {
    final exit = _activeToastExit!;
    _activeToastExit = null;
    exit();
    return;
  }
  _activeToastExit = null;
  final entry = _activeToastEntry;
  _activeToastEntry = null;
  if (entry != null && entry.mounted) {
    entry.remove();
  }
}

void _removeEntryIfCurrent(OverlayEntry entry) {
  if (identical(_activeToastEntry, entry)) {
    _activeToastTimer?.cancel();
    _activeToastTimer = null;
    _activeToastExit = null;
    _activeToastEntry = null;
  }
  if (entry.mounted) {
    entry.remove();
  }
}

/// Displays a compact floating confirmation toast strictly AFTER authoritative
/// local persistence succeeds, positioned near the top inside [SafeArea] so it
/// never obstructs dashboard summary metrics, primary buttons, or bottom nav.
void showExpenseRecordedToast(
  BuildContext context, {
  required String description,
  required Money amount,
  Duration displayDuration = const Duration(seconds: 4),
}) {
  dismissExpenseRecordedToast(immediate: true);
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  final topClearance = MediaQuery.paddingOf(context).top + 8.0;

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _ExpenseRecordedToastOverlay(
      description: description,
      amount: amount,
      topOffset: topClearance,
      onRegisterExit: (exitFn) {
        if (identical(_activeToastEntry, entry)) {
          _activeToastExit = exitFn;
        }
      },
      onDismissImmediate: () => _removeEntryIfCurrent(entry),
      onRequestDismiss: () {
        if (identical(_activeToastEntry, entry)) {
          dismissExpenseRecordedToast(immediate: false);
        } else {
          _removeEntryIfCurrent(entry);
        }
      },
    ),
  );

  _activeToastEntry = entry;
  overlay.insert(entry);
  _activeToastTimer = Timer(displayDuration, () {
    if (identical(_activeToastEntry, entry)) {
      dismissExpenseRecordedToast(immediate: false);
    }
  });
}

class _ExpenseRecordedToastOverlay extends StatefulWidget {
  const _ExpenseRecordedToastOverlay({
    required this.description,
    required this.amount,
    required this.topOffset,
    required this.onRegisterExit,
    required this.onDismissImmediate,
    required this.onRequestDismiss,
  });

  final String description;
  final Money amount;
  final double topOffset;
  final ValueChanged<VoidCallback> onRegisterExit;
  final VoidCallback onDismissImmediate;
  final VoidCallback onRequestDismiss;

  @override
  State<_ExpenseRecordedToastOverlay> createState() =>
      _ExpenseRecordedToastOverlayState();
}

class _ExpenseRecordedToastOverlayState
    extends State<_ExpenseRecordedToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  bool _started = false;
  bool _exiting = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 200),
    );
    widget.onRegisterExit(_animateExit);
  }

  void _animateExit() {
    if (!mounted || _exiting) {
      widget.onDismissImmediate();
      return;
    }
    _exiting = true;
    if (_reduceMotion) {
      widget.onDismissImmediate();
      return;
    }
    _ctrl.reverse().whenComplete(() {
      widget.onDismissImmediate();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    if (_started) return;
    _started = true;
    if (_reduceMotion) {
      _ctrl.value = 1.0;
    } else {
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _activeToastTimer?.cancel();
    _activeToastTimer = null;
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(
      parent: _ctrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return Positioned(
      left: 16,
      right: 16,
      top: widget.topOffset,
      child: Material(
        color: Colors.transparent,
        child: FadeTransition(
          opacity: curve,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, -0.35),
              end: Offset.zero,
            ).animate(curve),
            child: Semantics(
              liveRegion: true,
              label:
                  'Expense recorded: ${widget.description}, ${widget.amount.formatted}',
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                decoration: BoxDecoration(
                  color: ExpenseSheetPalette.secondarySurface
                      .withValues(alpha: 0.97),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: ExpenseSheetPalette.mintSuccess
                        .withValues(alpha: 0.35),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.50),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ExpenseSheetPalette.mintSuccess
                            .withValues(alpha: 0.14),
                        border: Border.all(
                          color: ExpenseSheetPalette.mintSuccess,
                          width: 1.6,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: AnimatedSettlementCheck(
                        color: ExpenseSheetPalette.mintSuccess,
                        size: 14,
                        animate: !_reduceMotion,
                        duration: const Duration(milliseconds: 260),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Expense recorded',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: ExpenseSheetPalette.primaryText,
                            ),
                          ),
                          Text(
                            '${widget.description} · ${widget.amount.formatted}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: ExpenseSheetPalette.secondaryText,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Dismiss confirmation',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: widget.onRequestDismiss,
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
