import 'package:flutter/material.dart';

/// Shared midnight-blue design tokens for Phase 8E.2 expense entry,
/// payer selection, advanced split, and settlement sheets.
abstract final class ExpenseSheetPalette {
  static const Color sheetBackground = Color(0xFF16171A);
  static const Color secondarySurface = Color(0xFF1A1D22);
  static const Color trackBackground = Color(0xFF0F1216);
  static const Color selectedPill = Color(0xFF193956);
  static const Color selectedBorder = Color(0xFF315574);
  static const Color primaryAction = Color(0xFF79B9FA);
  static const Color primaryActionInk = Color(0xFF06101B);
  static const Color disabledActionFill = Color(0xFF232830);
  static const Color disabledActionBorder = Color(0x1FFFFFFF);
  static const Color disabledActionText = Color(0xFF7D8999);
  static const Color primaryText = Color(0xFFF4F7FB);
  static const Color secondaryText = Color(0xFF9AA6B5);
  static const Color mutedText = Color(0xFF6F7B8A);
  static const Color mintSuccess = Color(0xFF75D7B3);
  static const Color coralDebt = Color(0xFFFFA59B);
  static const Color errorRed = Color(0xFFFF8585);
  static const Color subtleBorder = Color(0x1AFFFFFF); // 10% white
  static const Color standardBorder = Color(0x24FFFFFF); // 14% white
  static const Color avatarFill = Color(0xFF1D3550);
  static const Color avatarBorder = Color(0xFF345B80);
  static const Color amountGradientStart = Color(0xFF10253B);
  static const Color amountGradientEnd = Color(0xFF1B3E60);

  static const LinearGradient amountPanelGradient = LinearGradient(
    colors: [amountGradientStart, amountGradientEnd],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Graduated blue-only shades for the proportional contribution bar.
  static const List<Color> contributionBlues = [
    Color(0xFF79B9FA),
    Color(0xFF4F93D6),
    Color(0xFF316BA6),
    Color(0xFF214A75),
    Color(0xFF9ACEFF),
    Color(0xFF3E7CB8),
    Color(0xFF295A8C),
    Color(0xFF5FA5E8),
  ];

  static Color barColorForIndex(int index) =>
      contributionBlues[index % contributionBlues.length];
}

/// Returns crisp 1-2 character avatar initials for a participant name.
String expenseInitials(String name) {
  final cleaned = name.trim();
  if (cleaned.isEmpty) return '?';
  if (cleaned.toLowerCase() == 'you') return 'U';
  final parts = cleaned.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (parts.length == 1) {
    final s = parts.first;
    return s.length >= 2 ? s.substring(0, 2).toUpperCase() : s.toUpperCase();
  }
  return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
}

/// Returns a clean Material icon matching a shared-expense category.
IconData expenseCategoryIcon(String category) {
  final lower = category.trim().toLowerCase();
  if (lower.contains('food') || lower.contains('dining')) {
    return Icons.restaurant_rounded;
  }
  if (lower.contains('rent') || lower.contains('housing')) {
    return Icons.home_outlined;
  }
  if (lower.contains('grocer')) return Icons.shopping_cart_outlined;
  if (lower.contains('electric') || lower.contains('power')) {
    return Icons.bolt_rounded;
  }
  if (lower.contains('utilit')) return Icons.water_drop_outlined;
  if (lower.contains('internet') || lower.contains('wifi')) {
    return Icons.wifi_rounded;
  }
  if (lower.contains('travel') || lower.contains('fuel') || lower.contains('transport')) {
    return Icons.directions_car_outlined;
  }
  if (lower.contains('entertain')) return Icons.movie_outlined;
  return Icons.receipt_long_outlined;
}

/// Subtle finite horizontal shake wrapper triggered strictly after an explicit
/// invalid submission attempt (never while typing; bypassed under reduced motion).
class ValidationShake extends StatefulWidget {
  const ValidationShake({
    super.key,
    required this.triggerCount,
    required this.child,
  });

  final int triggerCount;
  final Widget child;

  @override
  State<ValidationShake> createState() => _ValidationShakeState();
}

class _ValidationShakeState extends State<ValidationShake>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
  }

  @override
  void didUpdateWidget(covariant ValidationShake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.triggerCount != oldWidget.triggerCount &&
        widget.triggerCount > 0) {
      final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
          (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
      if (!reduce) {
        _ctrl.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) {
        final t = _ctrl.value;
        // Restrained damped 3.5dp horizontal oscillation.
        final dx = t == 0.0 || t == 1.0
            ? 0.0
            : (1.0 - t) * 3.5 * _sinApprox(t * 6.283185 * 2.5);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }

  static double _sinApprox(double radians) {
    // Normalize to [-pi, pi] then Bhaskara/cubic Taylor for tiny dependency-free shake.
    const twoPi = 6.283185307179586;
    const pi = 3.141592653589793;
    var x = radians % twoPi;
    if (x > pi) x -= twoPi;
    if (x < -pi) x += twoPi;
    final y = 4 * x / pi * (1 - x.abs() / pi);
    return 0.225 * (y * y.abs() - y) + y;
  }
}
