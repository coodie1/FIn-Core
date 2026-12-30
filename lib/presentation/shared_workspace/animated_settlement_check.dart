import 'package:flutter/material.dart';

/// Restrained self-drawing checkmark animation used when a participant's
/// balance reaches Settled after verified persistence.
class AnimatedSettlementCheck extends StatefulWidget {
  const AnimatedSettlementCheck({
    super.key,
    required this.color,
    this.size = 13,
    this.animate = true,
    this.duration = const Duration(milliseconds: 260),
  });

  final Color color;
  final double size;
  final bool animate;
  final Duration duration;

  @override
  State<AnimatedSettlementCheck> createState() =>
      _AnimatedSettlementCheckState();
}

class _AnimatedSettlementCheckState extends State<AnimatedSettlementCheck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.animate ? 0.0 : 1.0,
    );
    if (widget.animate) {
      _controller.forward();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if ((MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        (MediaQuery.maybeAccessibleNavigationOf(context) ?? false)) {
      _controller.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedSettlementCheck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !oldWidget.animate) {
      final reduce = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
          (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
      if (reduce) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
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
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, __) => CustomPaint(
          painter: _CheckPainter(
            progress: Curves.easeOutCubic.transform(_controller.value),
            color: widget.color,
          ),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.0) return;
    final path = Path()
      ..moveTo(size.width * 0.16, size.height * 0.54)
      ..lineTo(size.width * 0.41, size.height * 0.78)
      ..lineTo(size.width * 0.85, size.height * 0.24);

    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final extract = metrics.first.extractPath(
      0,
      metrics.first.length * progress.clamp(0.0, 1.0),
    );

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.width * 0.15).clamp(1.6, 2.6)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(extract, paint);
  }

  @override
  bool shouldRepaint(covariant _CheckPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
