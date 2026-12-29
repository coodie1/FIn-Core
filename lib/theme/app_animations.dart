import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/domain/money.dart';

/// Centralized duration tokens for UdharBook's motion language.
abstract final class AppDurations {
  static const Duration instant = Duration(milliseconds: 100);
  static const Duration press = Duration(milliseconds: 100);
  static const Duration release = Duration(milliseconds: 160);
  static const Duration micro = Duration(milliseconds: 140);
  static const Duration small = Duration(milliseconds: 220);
  static const Duration navigation = Duration(milliseconds: 300);
  static const Duration navigationOut = Duration(milliseconds: 190);
  static const Duration entrance = Duration(milliseconds: 420);
  static const Duration section = Duration(milliseconds: 460);
  static const Duration counter = Duration(milliseconds: 750);
  static const Duration chart = Duration(milliseconds: 850);
  static const Duration stagger = Duration(milliseconds: 50);
  static const Duration listStagger = Duration(milliseconds: 40);
  static const Duration pillLead = Duration(milliseconds: 240);
  static const Duration pillTrail = Duration(milliseconds: 360);
}

/// Centralized easing curve tokens (calm, decelerating, zero excessive bounce).
abstract final class AppCurves {
  static const Curve enter = Curves.easeOutCubic;
  static const Curve decelerate = Curves.easeOutQuart;
  static const Curve standard = Curves.easeInOutCubic;
  static const Curve exit = Curves.easeInCubic;
  static const Curve spring = Curves.easeOutBack;
  static const Curve liquid = Cubic(0.22, 1.0, 0.36, 1.0);
}

/// Centralized movement and scale distance tokens.
abstract final class AppDistances {
  static const double headerSlide = 10.0;
  static const double cardSlide = 14.0;
  static const double navSlide = 16.0;
  static const double entryScale = 0.98;
  static const double navScale = 0.985;
  static const double dialogScale = 0.97;
  static const double pressedScale = 0.97;
}

/// Backward-compatible centralized motion namespace referencing [AppDurations]
/// and [AppCurves].
class AppMotion {
  static const Duration micro = AppDurations.micro;
  static const Duration shortDuration = AppDurations.small;
  static const Duration medium = AppDurations.navigation;
  static const Duration page = AppDurations.entrance;
  static const Duration data = AppDurations.counter;

  static const Curve curveEnter = AppCurves.enter;
  static const Curve curveExit = AppCurves.exit;
  static const Curve curveStandard = AppCurves.standard;
  static const Curve curveSpring = AppCurves.spring;

  /// Returns true when the platform or accessibility settings request reduced
  /// motion so animated widgets settle directly on their final state.
  static bool isReducedMotion(BuildContext context) {
    final mq = MediaQuery.maybeOf(context);
    return mq?.disableAnimations ?? false;
  }
}

/// Tactile pressable feedback (`1.0 -> 0.97` in ~100ms, release ~160ms) with
/// optional subtle brightness shift and gesture-cancellation safety.
class PressableScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final Duration duration;
  final Duration releaseDuration;
  final Curve curve;
  final HitTestBehavior behavior;
  final bool enableHaptics;
  final bool enableBrightnessShift;

  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = AppDistances.pressedScale,
    this.duration = AppDurations.press,
    this.releaseDuration = AppDurations.release,
    this.curve = AppCurves.enter,
    this.behavior = HitTestBehavior.opaque,
    this.enableHaptics = true,
    this.enableBrightnessShift = false,
  });

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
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
    if (AppMotion.isReducedMotion(context)) {
      return GestureDetector(
        behavior: widget.behavior,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: widget.child,
      );
    }
    final inner = widget.enableBrightnessShift
        ? AnimatedOpacity(
            opacity: _isPressed ? 0.88 : 1.0,
            duration: _isPressed ? widget.duration : widget.releaseDuration,
            child: widget.child,
          )
        : widget.child;

    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: enabled ? _handleTapDown : null,
      onTapUp: enabled ? _handleTapUp : null,
      onTapCancel: enabled ? _handleTapCancel : null,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress != null ? _handleLongPress : null,
      child: AnimatedScale(
        scale: _isPressed ? widget.pressedScale : 1.0,
        duration: _isPressed ? widget.duration : widget.releaseDuration,
        curve: widget.curve,
        child: inner,
      ),
    );
  }
}

/// Backward-compatible alias for [PressableScale].
typedef AppScaleTap = PressableScale;

/// Coordinated entrance animation driven by an [AnimationController] and
/// [Interval] (zero `Future.delayed` chains) that runs once per mount and never
/// replays on unrelated rebuilds.
class StaggeredEntrance extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration baseDelay;
  final Duration stepDelay;
  final Duration duration;
  final Offset slideOffset;
  final double initialScale;
  final Animation<double>? parentAnimation;

  const StaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.baseDelay = Duration.zero,
    this.stepDelay = AppDurations.stagger,
    this.duration = AppDurations.entrance,
    this.slideOffset = const Offset(0, AppDistances.headerSlide),
    this.initialScale = 1.0,
    this.parentAnimation,
  });

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  late Animation<double> _progress;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    final delay = widget.baseDelay + (widget.stepDelay * widget.index);
    final total = delay + widget.duration;
    final begin =
        total.inMicroseconds == 0 ? 0.0 : delay.inMicroseconds / total.inMicroseconds;

    if (widget.parentAnimation != null) {
      _progress = CurvedAnimation(
        parent: widget.parentAnimation!,
        curve: Interval(begin.clamp(0.0, 0.92), 1.0, curve: AppCurves.liquid),
      );
      _started = true;
    } else {
      final ctrl = AnimationController(
        vsync: this,
        duration: total == Duration.zero ? const Duration(milliseconds: 1) : total,
      );
      _controller = ctrl;
      _progress = CurvedAnimation(
        parent: ctrl,
        curve: Interval(begin.clamp(0.0, 0.92), 1.0, curve: AppCurves.liquid),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started && _controller != null) {
      _started = true;
      if (AppMotion.isReducedMotion(context)) {
        _controller!.value = 1.0;
      } else {
        _controller!.forward();
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppMotion.isReducedMotion(context)) {
      return widget.child;
    }

    return AnimatedBuilder(
      animation: _progress,
      builder: (context, child) {
        final t = _progress.value;
        final offset = Offset(
          widget.slideOffset.dx * (1.0 - t),
          widget.slideOffset.dy * (1.0 - t),
        );
        final scale = widget.initialScale + (1.0 - widget.initialScale) * t;
        Widget current = Transform.translate(offset: offset, child: child);
        if (widget.initialScale != 1.0) {
          current = Transform.scale(scale: scale, child: current);
        }
        return Opacity(opacity: t.clamp(0.0, 1.0), child: current);
      },
      child: widget.child,
    );
  }
}

/// Backward-compatible alias for [StaggeredEntrance].
typedef AppStaggeredEntrance = StaggeredEntrance;

/// Subtle reveal wrapper for major dashboard and analytics sections.
class AnimatedSection extends StatelessWidget {
  final Widget child;
  final int index;
  final Duration baseDelay;
  final Animation<double>? parentAnimation;

  const AnimatedSection({
    super.key,
    required this.child,
    this.index = 0,
    this.baseDelay = const Duration(milliseconds: 120),
    this.parentAnimation,
  });

  @override
  Widget build(BuildContext context) {
    return StaggeredEntrance(
      index: index,
      baseDelay: baseDelay,
      stepDelay: const Duration(milliseconds: 55),
      duration: AppDurations.section,
      slideOffset: const Offset(0, AppDistances.cardSlide),
      initialScale: AppDistances.entryScale,
      parentAnimation: parentAnimation,
      child: child,
    );
  }
}

/// Sequentially reveals the first [maxStaggered] rows of a ledger/contact list.
/// Rows beyond [maxStaggered] render immediately to preserve smooth scrolling.
class AnimatedListEntry extends StatelessWidget {
  final Widget child;
  final int index;
  final int maxStaggered;
  final Duration baseDelay;

  const AnimatedListEntry({
    super.key,
    required this.child,
    required this.index,
    this.maxStaggered = 8,
    this.baseDelay = Duration.zero,
  });

  @override
  Widget build(BuildContext context) {
    if (index >= maxStaggered || AppMotion.isReducedMotion(context)) {
      return child;
    }
    return StaggeredEntrance(
      index: index,
      baseDelay: baseDelay,
      stepDelay: AppDurations.listStagger,
      duration: AppDurations.entrance,
      slideOffset: const Offset(0, 10),
      child: child,
    );
  }
}

/// Smoothly expands/collapses visibility with fade and vertical size transition.
class AnimatedVisibility extends StatelessWidget {
  final bool visible;
  final Widget child;
  final Duration duration;

  const AnimatedVisibility({
    super.key,
    required this.visible,
    required this.child,
    this.duration = AppDurations.small,
  });

  @override
  Widget build(BuildContext context) {
    if (AppMotion.isReducedMotion(context)) {
      return visible ? child : const SizedBox.shrink();
    }
    return AnimatedSize(
      duration: duration,
      curve: AppCurves.enter,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppCurves.enter,
        switchOutCurve: AppCurves.exit,
        child: visible ? child : const SizedBox.shrink(),
      ),
    );
  }
}

/// Smoothly crossfades/scales between status badges, loading indicators, or
/// validation states.
class AnimatedStateSwitcher extends StatelessWidget {
  final Widget child;
  final Duration duration;

  const AnimatedStateSwitcher({
    super.key,
    required this.child,
    this.duration = AppDurations.small,
  });

  @override
  Widget build(BuildContext context) {
    if (AppMotion.isReducedMotion(context)) {
      return child;
    }
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: AppCurves.enter,
      switchOutCurve: AppCurves.exit,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// Presentation-only animated financial counter operating strictly on integer
/// paisa [Money] values.
///
/// Guarantees:
/// - Smooth count-up on initial appearance and smooth transition from the
///   *currently displayed* value when interrupted by a newer balance update.
/// - Tabular figures (`FontFeature.tabularFigures()`) prevent horizontal jitter.
/// - Handles negative, zero, and large PKR amounts accurately.
/// - When [concealed] is true, immediately hides the value with zero
///   intermediate frames leaked.
/// - Exposes the final authoritative value to screen readers via [Semantics]
///   rather than announcing every animation frame.
/// - Immediately shows the exact final value when reduced motion is enabled.
class AnimatedMoneyText extends StatefulWidget {
  final Money money;
  final TextStyle? style;
  final String? prefix;
  final Duration duration;
  final bool animateFromZeroOnMount;
  final int? initialPaisa;
  final bool concealed;
  final String concealedText;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final Widget Function(BuildContext context, Money displayMoney, TextStyle style)?
      builder;

  const AnimatedMoneyText({
    super.key,
    required this.money,
    this.style,
    this.prefix,
    this.duration = AppDurations.counter,
    this.animateFromZeroOnMount = true,
    this.initialPaisa,
    this.concealed = false,
    this.concealedText = '••••',
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.builder,
  });

  @override
  State<AnimatedMoneyText> createState() => _AnimatedMoneyTextState();
}

class _AnimatedMoneyTextState extends State<AnimatedMoneyText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Animation<double> _animation;
  double _displayedPaisa = 0;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _displayedPaisa = widget.initialPaisa?.toDouble() ??
        (widget.animateFromZeroOnMount ? 0 : widget.money.paisa.toDouble());
    _animation = AlwaysStoppedAnimation<double>(_displayedPaisa);
    _controller.addListener(() {
      _displayedPaisa = _animation.value;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _animateTo(widget.money.paisa.toDouble(), isInitial: true);
    }
  }

  @override
  void didUpdateWidget(AnimatedMoneyText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _controller.duration = widget.duration;
    }
    if (widget.concealed) {
      _controller.stop();
      _displayedPaisa = widget.money.paisa.toDouble();
      _animation = AlwaysStoppedAnimation<double>(_displayedPaisa);
      return;
    }
    if (oldWidget.money.paisa != widget.money.paisa ||
        (oldWidget.concealed && !widget.concealed)) {
      _animateTo(
        widget.money.paisa.toDouble(),
        isInitial: oldWidget.concealed && !widget.concealed,
      );
    }
  }

  void _animateTo(double targetPaisa, {bool isInitial = false}) {
    if (widget.concealed || AppMotion.isReducedMotion(context)) {
      _controller.stop();
      _displayedPaisa = targetPaisa;
      _animation = AlwaysStoppedAnimation<double>(targetPaisa);
      _controller.value = 1.0;
      return;
    }

    final start = widget.initialPaisa != null && isInitial
        ? widget.initialPaisa!.toDouble()
        : (isInitial && widget.animateFromZeroOnMount)
            ? 0.0
            : _displayedPaisa;
    if (start == targetPaisa) {
      _displayedPaisa = targetPaisa;
      _animation = AlwaysStoppedAnimation<double>(targetPaisa);
      _controller.value = 1.0;
      return;
    }

    final curved = CurvedAnimation(
      parent: _controller,
      curve: AppCurves.decelerate,
    );
    _animation = Tween<double>(begin: start, end: targetPaisa).animate(curved);
    _controller
      ..reset()
      ..forward();
  }

  String _format(int paisa) {
    final currentMoney = Money.fromPaisa(paisa);
    return widget.prefix != null
        ? '${widget.prefix}${currentMoney.formatted}'
        : currentMoney.formatted;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final baseStyle = (widget.style ?? const TextStyle()).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    if (widget.concealed) {
      return Semantics(
        label: 'Amount hidden',
        excludeSemantics: true,
        child: Text(
          widget.concealedText,
          style: baseStyle,
          textAlign: widget.textAlign,
          maxLines: widget.maxLines,
          overflow: widget.overflow,
        ),
      );
    }

    final finalLabel = _format(widget.money.paisa);

    if (AppMotion.isReducedMotion(context)) {
      final child = widget.builder != null
          ? widget.builder!(context, widget.money, baseStyle)
          : Text(
              finalLabel,
              style: baseStyle,
              textAlign: widget.textAlign,
              maxLines: widget.maxLines,
              overflow: widget.overflow,
            );
      return Semantics(
        label: finalLabel,
        excludeSemantics: true,
        child: child,
      );
    }

    return Semantics(
      label: finalLabel,
      excludeSemantics: true,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final currentPaisa = _controller.isCompleted
              ? widget.money.paisa
              : _animation.value.round();
          if (widget.builder != null) {
            return widget.builder!(
              context,
              Money.fromPaisa(currentPaisa),
              baseStyle,
            );
          }
          final currentText =
              _controller.isCompleted ? finalLabel : _format(currentPaisa);
          return Text(
            currentText,
            style: baseStyle,
            textAlign: widget.textAlign,
            maxLines: widget.maxLines,
            overflow: widget.overflow,
          );
        },
      ),
    );
  }
}

/// Shared reveal controller wrapper for charts, donuts, line sweeps, and
/// progress bars (progress `0.0 -> 1.0`, instant `1.0` when reduced motion is
/// active). Replays cleanly when [replayKey] changes.
class AnimatedChartReveal extends StatefulWidget {
  final Widget Function(BuildContext context, double progress) builder;
  final Duration duration;
  final Curve curve;
  final Object? replayKey;

  const AnimatedChartReveal({
    super.key,
    required this.builder,
    this.duration = AppDurations.chart,
    this.curve = AppCurves.decelerate,
    this.replayKey,
  });

  @override
  State<AnimatedChartReveal> createState() => _AnimatedChartRevealState();
}

class _AnimatedChartRevealState extends State<AnimatedChartReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Animation<double> _curved;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _curved = CurvedAnimation(parent: _controller, curve: widget.curve);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      if (AppMotion.isReducedMotion(context)) {
        _controller.value = 1.0;
      } else {
        _controller.forward();
      }
    }
  }

  @override
  void didUpdateWidget(AnimatedChartReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.replayKey != widget.replayKey) {
      if (AppMotion.isReducedMotion(context)) {
        _controller.value = 1.0;
      } else {
        _controller
          ..reset()
          ..forward();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppMotion.isReducedMotion(context)) {
      return widget.builder(context, 1.0);
    }
    return AnimatedBuilder(
      animation: _curved,
      builder: (context, _) => widget.builder(context, _curved.value),
    );
  }
}

/// Liquid leading-edge / trailing-edge sliding selection indicator inspired by
/// the reference video's `slidePill` mechanic: the leading edge accelerates
/// ahead (`240ms easeOutCubic`) while the trailing edge catches up
/// (`360ms easeOutQuart`). Handles rapid reversals and interruptions seamlessly.
class AnimatedSelectionIndicator extends StatefulWidget {
  final int selectedIndex;
  final int itemCount;
  final Color pillColor;
  final Color? borderColor;
  final double borderRadius;
  final EdgeInsets padding;
  final List<Widget> children;

  const AnimatedSelectionIndicator({
    super.key,
    required this.selectedIndex,
    required this.itemCount,
    required this.pillColor,
    this.borderColor,
    this.borderRadius = 20,
    this.padding = const EdgeInsets.all(4),
    required this.children,
  });

  @override
  State<AnimatedSelectionIndicator> createState() =>
      _AnimatedSelectionIndicatorState();
}

class _AnimatedSelectionIndicatorState extends State<AnimatedSelectionIndicator>
    with TickerProviderStateMixin {
  late final AnimationController _leadCtrl;
  late final AnimationController _trailCtrl;
  double _startEdge = 0;
  double _endEdge = 1;
  double _leadFrom = 0;
  double _leadTo = 0;
  double _trailFrom = 1;
  double _trailTo = 1;
  bool _movingForward = true;

  @override
  void initState() {
    super.initState();
    _leadCtrl = AnimationController(vsync: this, duration: AppDurations.pillLead);
    _trailCtrl =
        AnimationController(vsync: this, duration: AppDurations.pillTrail);
    _startEdge = widget.selectedIndex.toDouble();
    _endEdge = widget.selectedIndex + 1.0;
    _leadCtrl.addListener(_syncEdges);
    _trailCtrl.addListener(_syncEdges);
  }

  void _syncEdges() {
    final leadT = AppCurves.enter.transform(_leadCtrl.value);
    final trailT = AppCurves.decelerate.transform(_trailCtrl.value);
    setState(() {
      if (_movingForward) {
        _endEdge = _leadFrom + (_leadTo - _leadFrom) * leadT;
        _startEdge = _trailFrom + (_trailTo - _trailFrom) * trailT;
      } else {
        _startEdge = _leadFrom + (_leadTo - _leadFrom) * leadT;
        _endEdge = _trailFrom + (_trailTo - _trailFrom) * trailT;
      }
    });
  }

  @override
  void didUpdateWidget(AnimatedSelectionIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex == widget.selectedIndex) return;
    final targetStart = widget.selectedIndex.toDouble();
    final targetEnd = targetStart + 1.0;

    if (AppMotion.isReducedMotion(context)) {
      _leadCtrl.stop();
      _trailCtrl.stop();
      setState(() {
        _startEdge = targetStart;
        _endEdge = targetEnd;
      });
      return;
    }

    _movingForward = targetStart >= _startEdge;
    if (_movingForward) {
      _leadFrom = _endEdge;
      _leadTo = targetEnd;
      _trailFrom = _startEdge;
      _trailTo = targetStart;
    } else {
      _leadFrom = _startEdge;
      _leadTo = targetStart;
      _trailFrom = _endEdge;
      _trailTo = targetEnd;
    }
    _leadCtrl
      ..reset()
      ..forward();
    _trailCtrl
      ..reset()
      ..forward();
  }

  @override
  void dispose() {
    _leadCtrl.dispose();
    _trailCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: widget.padding,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slotWidth = widget.itemCount <= 0
              ? constraints.maxWidth
              : constraints.maxWidth / widget.itemCount;
          final left = (_startEdge * slotWidth).clamp(0.0, constraints.maxWidth);
          final right = (_endEdge * slotWidth).clamp(left, constraints.maxWidth);
          final pillWidth = (right - left).clamp(0.0, constraints.maxWidth);

          return Stack(
            children: [
              Positioned(
                left: left,
                top: 0,
                bottom: 0,
                width: pillWidth,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: widget.pillColor,
                      borderRadius: BorderRadius.circular(widget.borderRadius),
                      border: widget.borderColor != null
                          ? Border.all(color: widget.borderColor!, width: 1)
                          : null,
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final child in widget.children) Expanded(child: child),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Coordinated destination transition with fade, subtle directional slide
/// (`16dp`), and scale (`0.985 -> 1.0`). Zero blank frame between tabs.
class PremiumPageTransition extends StatelessWidget {
  final int selectedIndex;
  final Widget child;
  final Duration duration;

  const PremiumPageTransition({
    super.key,
    required this.selectedIndex,
    required this.child,
    this.duration = AppDurations.navigation,
  });

  @override
  Widget build(BuildContext context) {
    if (AppMotion.isReducedMotion(context)) {
      return KeyedSubtree(
        key: ValueKey<int>(selectedIndex),
        child: child,
      );
    }

    return AnimatedSwitcher(
      duration: duration,
      reverseDuration: AppDurations.navigationOut,
      switchInCurve: AppCurves.enter,
      switchOutCurve: AppCurves.exit,
      transitionBuilder: (Widget child, Animation<double> animation) {
        final fade = CurvedAnimation(
          parent: animation,
          curve: AppCurves.enter,
        );
        final slide = Tween<Offset>(
          begin: const Offset(0, 0.025),
          end: Offset.zero,
        ).animate(CurvedAnimation(
          parent: animation,
          curve: AppCurves.decelerate,
        ));
        final scale = Tween<double>(
          begin: AppDistances.navScale,
          end: 1.0,
        ).animate(CurvedAnimation(
          parent: animation,
          curve: AppCurves.decelerate,
        ));

        return FadeTransition(
          opacity: fade,
          child: SlideTransition(
            position: slide,
            child: ScaleTransition(
              scale: scale,
              child: child,
            ),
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

/// Backward-compatible alias for [PremiumPageTransition].
typedef AppTabContentSwitcher = PremiumPageTransition;

/// Shows a smooth scale (`0.97 -> 1.0`) + fade dialog with crisp reverse
/// dismissal and reduced-motion support.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final reduced = AppMotion.isReducedMotion(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.black.withValues(alpha: 0.65),
    transitionDuration: reduced ? Duration.zero : AppDurations.small,
    pageBuilder: (context, anim1, anim2) => builder(context),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      if (reduced) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: AppCurves.enter,
        reverseCurve: AppCurves.exit,
      );
      final scale = Tween<double>(
        begin: AppDistances.dialogScale,
        end: 1.0,
      ).animate(curved);

      return ScaleTransition(
        scale: scale,
        child: FadeTransition(
          opacity: curved,
          child: child,
        ),
      );
    },
  );
}
