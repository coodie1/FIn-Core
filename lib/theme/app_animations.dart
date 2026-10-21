import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/domain/money.dart';

/// Centralized animation design system inspired by Apple iOS motion principles.
/// Fluid, natural, subtle, and restrained.
class AppMotion {
  // ─── Standard Durations ──────────────────────────────────────────
  /// Fast feedback: button presses, toggle flips, chip selection.
  static const Duration micro = Duration(milliseconds: 140);

  /// Component animations: card expansion, indicator movement, dialog scale.
  static const Duration shortDuration = Duration(milliseconds: 220);

  /// Medium transitions: tab content crossfade, sheet slides.
  static const Duration medium = Duration(milliseconds: 320);

  /// Screen / page level transitions.
  static const Duration page = Duration(milliseconds: 380);

  /// Data animations: numeric roll counters, progress updates.
  static const Duration data = Duration(milliseconds: 550);

  // ─── Standard Curves ─────────────────────────────────────────────
  /// iOS-style smooth entry curve.
  static const Curve curveEnter = Curves.easeOutCubic;

  /// iOS-style exit curve.
  static const Curve curveExit = Curves.easeInCubic;

  /// Coordinated smooth movement curve.
  static const Curve curveStandard = Curves.easeInOutCubic;

  /// Subtle elastic return for tactile micro-interactions.
  static const Curve curveSpring = Curves.easeOutBack;
}

/// Tactile pressable widget that scales down slightly on press and springs back on release.
class AppScaleTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final Duration duration;
  final Curve curve;
  final HitTestBehavior behavior;
  final bool enableHaptics;

  const AppScaleTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.965,
    this.duration = AppMotion.micro,
    this.curve = AppMotion.curveEnter,
    this.behavior = HitTestBehavior.opaque,
    this.enableHaptics = true,
  });

  @override
  State<AppScaleTap> createState() => _AppScaleTapState();
}

class _AppScaleTapState extends State<AppScaleTap> {
  bool _isPressed = false;

  void _handleTapDown(TapDownDetails details) {
    if (widget.onTap == null && widget.onLongPress == null) return;
    if (widget.enableHaptics) {
      HapticFeedback.lightImpact();
    }
    setState(() => _isPressed = true);
  }

  void _handleTapUp(TapUpDetails details) {
    if (_isPressed) setState(() => _isPressed = false);
  }

  void _handleTapCancel() {
    if (_isPressed) setState(() => _isPressed = false);
  }

  void _handleLongPress() {
    if (widget.onLongPress == null) return;
    if (widget.enableHaptics) {
      HapticFeedback.mediumImpact();
    }
    widget.onLongPress!();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: enabled ? _handleTapDown : null,
      onTapUp: enabled ? _handleTapUp : null,
      onTapCancel: enabled ? _handleTapCancel : null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress != null ? _handleLongPress : null,
      child: AnimatedScale(
        scale: _isPressed ? widget.pressedScale : 1.0,
        duration: widget.duration,
        curve: widget.curve,
        child: widget.child,
      ),
    );
  }
}

/// Smooth staggered entrance animation that runs once when the widget mounts.
class AppStaggeredEntrance extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration baseDelay;
  final Duration stepDelay;
  final Duration duration;
  final Offset slideOffset;

  const AppStaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.baseDelay = Duration.zero,
    this.stepDelay = const Duration(milliseconds: 50),
    this.duration = const Duration(milliseconds: 320),
    this.slideOffset = const Offset(0, 16),
  });

  @override
  State<AppStaggeredEntrance> createState() => _AppStaggeredEntranceState();
}

class _AppStaggeredEntranceState extends State<AppStaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);

    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: AppMotion.curveEnter,
    );

    _slideAnimation = Tween<Offset>(
      begin: widget.slideOffset,
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: AppMotion.curveEnter,
    ));

    final totalDelay = widget.baseDelay + (widget.stepDelay * widget.index);
    if (totalDelay == Duration.zero) {
      _controller.forward();
    } else {
      Future.delayed(totalDelay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.of(context).disableAnimations) {
      return widget.child;
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Opacity(
          opacity: _fadeAnimation.value,
          child: Transform.translate(
            offset: _slideAnimation.value,
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Smooth animated numerical balance that counts up/down naturally when the value changes.
class AnimatedMoneyText extends StatefulWidget {
  final Money money;
  final TextStyle? style;
  final String? prefix;
  final Duration duration;

  const AnimatedMoneyText({
    super.key,
    required this.money,
    this.style,
    this.prefix,
    this.duration = AppMotion.data,
  });

  @override
  State<AnimatedMoneyText> createState() => _AnimatedMoneyTextState();
}

class _AnimatedMoneyTextState extends State<AnimatedMoneyText> {
  double _prevPaisa = 0;

  @override
  void initState() {
    super.initState();
    _prevPaisa = widget.money.paisa.toDouble();
  }

  @override
  void didUpdateWidget(AnimatedMoneyText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.money.paisa != widget.money.paisa) {
      _prevPaisa = oldWidget.money.paisa.toDouble();
    }
  }

  @override
  Widget build(BuildContext context) {
    final targetPaisa = widget.money.paisa.toDouble();

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: _prevPaisa, end: targetPaisa),
      duration: widget.duration,
      curve: AppMotion.curveStandard,
      builder: (context, currentPaisa, child) {
        final currentMoney = Money.fromPaisa(currentPaisa.round());
        final text = widget.prefix != null
            ? '${widget.prefix}${currentMoney.formatted}'
            : currentMoney.formatted;
        return Text(text, style: widget.style);
      },
    );
  }
}

/// Coordinated tab switcher with smooth fade and subtle horizontal slide.
class AppTabContentSwitcher extends StatelessWidget {
  final int selectedIndex;
  final Widget child;

  const AppTabContentSwitcher({
    super.key,
    required this.selectedIndex,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.medium,
      reverseDuration: const Duration(milliseconds: 180),
      switchInCurve: AppMotion.curveEnter,
      switchOutCurve: AppMotion.curveExit,
      transitionBuilder: (Widget child, Animation<double> animation) {
        final fade = CurvedAnimation(
          parent: animation,
          curve: AppMotion.curveEnter,
        );

        final slide = Tween<Offset>(
          begin: const Offset(0, 0.03),
          end: Offset.zero,
        ).animate(CurvedAnimation(
          parent: animation,
          curve: AppMotion.curveEnter,
        ));

        return FadeTransition(
          opacity: fade,
          child: SlideTransition(
            position: slide,
            child: child,
          ),
        );
      },
      child: KeyedSubtree(
        key: ValueKey<int>(selectedIndex),
        child: child,
      ),
    );
  }
}

/// Shows an iOS-style popup dialog with smooth scale and fade transition.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.black.withValues(alpha: 0.65),
    transitionDuration: AppMotion.shortDuration,
    pageBuilder: (context, anim1, anim2) => builder(context),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: AppMotion.curveEnter,
        reverseCurve: AppMotion.curveExit,
      );

      final scale = Tween<double>(begin: 0.92, end: 1.0).animate(curved);
      final fade = Tween<double>(begin: 0.0, end: 1.0).animate(curved);

      return ScaleTransition(
        scale: scale,
        child: FadeTransition(
          opacity: fade,
          child: child,
        ),
      );
    },
  );
}
