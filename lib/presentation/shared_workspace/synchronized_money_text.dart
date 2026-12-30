import 'package:flutter/material.dart';

import '../../core/domain/money.dart';

/// Pure integer-paisa interpolation helper (zero floating-point currency math).
///
/// - When both endpoints are whole-rupee amounts (`% 100 == 0`), steps strictly
///   in whole rupees to eliminate artificial `.31` / `.60` decimal flickering.
/// - When either endpoint contains fractional paisa, interpolates at exact
///   integer-paisa resolution.
/// - Uses fixed-point progress (`0..100_000`) to keep arithmetic deterministic
///   and safe across native and JS integer widths.
int interpolateMoneyPaisa(int fromPaisa, int toPaisa, double progress) {
  if (progress <= 0.0) return fromPaisa;
  if (progress >= 1.0) return toPaisa;
  final delta = toPaisa - fromPaisa;
  if (delta == 0) return toPaisa;

  const int scale = 100000;
  const int half = 50000;
  final scaledProgress = (progress.clamp(0.0, 1.0) * scale).round();

  final bothWholeRupees = (fromPaisa % 100 == 0) && (toPaisa % 100 == 0);
  if (bothWholeRupees) {
    final fromRs = fromPaisa ~/ 100;
    final deltaRs = delta ~/ 100;
    final rounding = deltaRs >= 0 ? half : -half;
    final stepRs = ((deltaRs * scaledProgress) + rounding) ~/ scale;
    return (fromRs + stepRs) * 100;
  }

  final rounding = delta >= 0 ? half : -half;
  final stepPaisa = ((delta * scaledProgress) + rounding) ~/ scale;
  return fromPaisa + stepPaisa;
}

/// Coordinates a single shared animation timeline for every financial amount
/// rendered across bubbles and summary cards.
///
/// Guarantees:
/// - Identical logical balances (keyed by [balanceKey], e.g. `'balance:p-ali'`)
///   evaluate against the exact same [Animation] frame value and therefore
///   **always** display identical intermediate text across all widgets.
/// - Mid-flight updates snapshot every balance's currently displayed integer
///   paisa before transitioning to the new target (interruption-safe).
/// - Never persists intermediate amounts; strictly presentation-only.
class SharedFinancialTimeline {
  SharedFinancialTimeline({
    required TickerProvider vsync,
    this.duration = const Duration(milliseconds: 420),
    this.curve = Curves.easeOutCubic,
  }) : controller = AnimationController(vsync: vsync, duration: duration, value: 1.0) {
    animation = CurvedAnimation(parent: controller, curve: curve);
  }

  final Duration duration;
  final Curve curve;
  final AnimationController controller;
  late final Animation<double> animation;

  final Map<String, int> _startPaisa = {};
  final Map<String, int> _targetPaisa = {};
  bool _hasSeeded = false;
  bool _reduceMotion = false;

  bool get reduceMotion => _reduceMotion;
  double get currentProgress => _reduceMotion ? 1.0 : animation.value;
  bool get isAnimating => controller.isAnimating;

  /// Updates logical balance targets. When called mid-flight, snapshots each
  /// existing balance's exact displayed integer paisa as the new starting point.
  void updateTargets(
    Map<String, int> nextTargets, {
    required bool reduceMotion,
  }) {
    _reduceMotion = reduceMotion;

    if (!_hasSeeded) {
      _hasSeeded = true;
      _startPaisa
        ..clear()
        ..addAll(nextTargets);
      _targetPaisa
        ..clear()
        ..addAll(nextTargets);
      controller.value = 1.0;
      return;
    }

    if (reduceMotion) {
      _startPaisa
        ..clear()
        ..addAll(nextTargets);
      _targetPaisa
        ..clear()
        ..addAll(nextTargets);
      controller.value = 1.0;
      return;
    }

    final t = animation.value;
    var anyChanged = false;
    final nextStarts = <String, int>{};

    for (final entry in nextTargets.entries) {
      final key = entry.key;
      final nextTarget = entry.value;
      if (_targetPaisa.containsKey(key) && _startPaisa.containsKey(key)) {
        final displayed = interpolateMoneyPaisa(
          _startPaisa[key]!,
          _targetPaisa[key]!,
          t,
        );
        nextStarts[key] = displayed;
        if (displayed != nextTarget) anyChanged = true;
      } else {
        // Brand-new balance appears calmly at its exact authoritative value.
        nextStarts[key] = nextTarget;
      }
    }

    _startPaisa
      ..clear()
      ..addAll(nextStarts);
    _targetPaisa
      ..clear()
      ..addAll(nextTargets);

    if (anyChanged) {
      controller.forward(from: 0.0);
    } else if (controller.value < 1.0) {
      controller.value = 1.0;
    }
  }

  /// Evaluates the exact synchronized integer paisa for [key] on the current frame.
  Money moneyAtCurrentFrame(String key, Money fallbackTarget) {
    final target = _targetPaisa[key] ?? fallbackTarget.paisa;
    if (_reduceMotion) return Money.fromPaisa(target);
    final start = _startPaisa[key] ?? target;
    return Money.fromPaisa(
      interpolateMoneyPaisa(start, target, animation.value),
    );
  }

  void snapToTargets() {
    _startPaisa
      ..clear()
      ..addAll(_targetPaisa);
    controller.value = 1.0;
  }

  void dispose() {
    controller.dispose();
  }
}

/// Leaf widget bound to a [SharedFinancialTimeline].
///
/// Rebuilds only itself on animation ticks (zero parent dashboard rebuilds)
/// while exposing the exact authoritative [target] value to accessibility tools.
class SynchronizedMoneyText extends StatelessWidget {
  const SynchronizedMoneyText({
    super.key,
    required this.timeline,
    required this.balanceKey,
    required this.target,
    this.style,
    this.maxLines = 1,
    this.textAlign,
  });

  final SharedFinancialTimeline? timeline;
  final String balanceKey;
  final Money target;
  final TextStyle? style;
  final int maxLines;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final resolvedStyle = (style ?? const TextStyle()).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final tl = timeline;
    if (tl == null) {
      return Semantics(
        label: target.formatted,
        excludeSemantics: true,
        child: Text(
          target.formatted,
          maxLines: maxLines,
          textAlign: textAlign,
          style: resolvedStyle,
        ),
      );
    }

    return AnimatedBuilder(
      animation: tl.animation,
      builder: (_, __) {
        final displayed = tl.moneyAtCurrentFrame(balanceKey, target);
        return Semantics(
          label: target.formatted,
          excludeSemantics: true,
          child: Text(
            displayed.formatted,
            maxLines: maxLines,
            textAlign: textAlign,
            style: resolvedStyle,
          ),
        );
      },
    );
  }
}
