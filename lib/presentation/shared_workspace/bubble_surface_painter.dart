import 'dart:math' as math;
import 'package:flutter/material.dart';

enum BubbleVisualTone { blue, coral, teal }

/// Interpolatable multi-layer glass palette for smooth continuous morphing
/// between Expenses (`blue`) and Roommates (`blue`, `coral`, `mint`/`teal`).
@immutable
class BubbleToneStyle {
  const BubbleToneStyle({
    required this.core,
    required this.mid,
    required this.edge,
    required this.rim,
    required this.border,
    required this.bounce,
  });

  final Color core;
  final Color mid;
  final Color edge;
  final Color rim;
  final Color border;
  final Color bounce;

  static const BubbleToneStyle blue = BubbleToneStyle(
    core: Color(0xFF0A1C30),
    mid: Color(0xFF123553),
    edge: Color(0xFF23567D),
    rim: Color(0xFF9ED5FF),
    border: Color(0xFF69AEF2),
    bounce: Color(0xFF2C6A99),
  );

  static const BubbleToneStyle coral = BubbleToneStyle(
    core: Color(0xFF301E26),
    mid: Color(0xFF512A32),
    edge: Color(0xFF753D43),
    rim: Color(0xFFFFB3A8),
    border: Color(0xFFE08B84),
    bounce: Color(0xFF8C4A50),
  );

  static const BubbleToneStyle teal = BubbleToneStyle(
    core: Color(0xFF0C282A),
    mid: Color(0xFF153D3B),
    edge: Color(0xFF20605B),
    rim: Color(0xFF8AE4D0),
    border: Color(0xFF69C5AA),
    bounce: Color(0xFF2E7E75),
  );

  static BubbleToneStyle forTone(BubbleVisualTone tone) => switch (tone) {
        BubbleVisualTone.blue => blue,
        BubbleVisualTone.coral => coral,
        BubbleVisualTone.teal => teal,
      };

  static BubbleToneStyle lerp(BubbleToneStyle a, BubbleToneStyle b, double t) {
    final ct = t.clamp(0.0, 1.0);
    if (ct == 0.0) return a;
    if (ct == 1.0) return b;
    return BubbleToneStyle(
      core: Color.lerp(a.core, b.core, ct)!,
      mid: Color.lerp(a.mid, b.mid, ct)!,
      edge: Color.lerp(a.edge, b.edge, ct)!,
      rim: Color.lerp(a.rim, b.rim, ct)!,
      border: Color.lerp(a.border, b.border, ct)!,
      bounce: Color.lerp(a.bounce, b.bounce, ct)!,
    );
  }
}

/// Efficient native Flutter [CustomPainter] rendering multi-layer midnight-blue
/// (or coral / mint) glass bubbles matching the Phase 8E.1 reference mockups:
///
/// 1. Restrained ambient drop shadow & subtle tonal separation halo.
/// 2. Deep translucent directional base radial gradient (darker core).
/// 3. Upper-left directional illumination + lower-right bounced color wash.
/// 4. Curved internal upper-edge specular reflection + soft bottom rim lift.
/// 5. Thin semi-transparent outer edge ring + secondary inner glass rim.
/// 6. Decorative upper-left rim highlight arc fading cleanly to transparent
///    with rounded endpoints (never resembling a progress indicator).
///
/// Zero heavy blurs, zero `saveLayer` allocations — designed for smooth 60 FPS.
class BubbleSurfacePainter extends CustomPainter {
  const BubbleSurfacePainter({
    this.tone,
    this.style,
    this.isPressed = false,
    this.rimIntensity = 1.0,
  }) : assert(tone != null || style != null);

  final BubbleVisualTone? tone;
  final BubbleToneStyle? style;
  final bool isPressed;
  final double rimIntensity;

  BubbleToneStyle get _resolved =>
      style ?? BubbleToneStyle.forTone(tone ?? BubbleVisualTone.blue);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    if (radius <= 1.5) return;

    paintBubble(
      canvas: canvas,
      center: center,
      radius: radius,
      palette: _resolved,
      isPressed: isPressed,
      rimIntensity: rimIntensity,
    );
  }

  /// Shared static painting routine usable by both standalone bubbles and
  /// single-canvas morphing bubble renderers.
  static void paintBubble({
    required Canvas canvas,
    required Offset center,
    required double radius,
    required BubbleToneStyle palette,
    bool isPressed = false,
    double rimIntensity = 1.0,
    double opacity = 1.0,
  }) {
    if (radius <= 1.5 || opacity <= 0.005) return;
    final op = opacity.clamp(0.0, 1.0);
    final rimBoost = (isPressed ? 1.24 : 1.0) * rimIntensity.clamp(0.0, 1.5);
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Layer 1: Whisper-soft ambient glow (no hard ring around outer border).
    final haloPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.0, 0.02),
        radius: 1.0,
        colors: [
          palette.edge.withValues(alpha: 0.16 * op),
          Colors.transparent,
        ],
        stops: const [0.82, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius * 1.08));
    canvas.drawCircle(center, radius * 1.08, haloPaint);

    // Layer 2: Base translucent glass fill (darker center, controlled tone).
    final basePaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.22, -0.26),
        radius: 1.12,
        colors: [
          palette.mid.withValues(alpha: (isPressed ? 0.90 : 0.84) * op),
          palette.core.withValues(alpha: (isPressed ? 0.95 : 0.92) * op),
          palette.mid.withValues(alpha: (isPressed ? 0.94 : 0.90) * op),
        ],
        stops: const [0.0, 0.56, 1.0],
      ).createShader(rect);
    canvas.drawCircle(center, radius - 0.7, basePaint);

    // Layer 3: Upper-left directional illumination + lower-right bounced light.
    final upperLightPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.56, -0.58),
        radius: 0.88,
        colors: [
          palette.edge.withValues(alpha: (isPressed ? 0.62 : 0.50) * op),
          palette.edge.withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawCircle(center, radius - 0.9, upperLightPaint);

    final bouncePaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.46, 0.60),
        radius: 0.78,
        colors: [
          palette.bounce.withValues(alpha: (isPressed ? 0.52 : 0.42) * op),
          palette.bounce.withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawCircle(center, radius - 1.0, bouncePaint);

    // Layer 4: Subtle internal upper curved reflection & lower ambient edge.
    final innerGlassRect =
        Rect.fromCircle(center: center, radius: math.max(1.0, radius - 3.6));
    final innerSheenPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (radius * 0.055).clamp(1.2, 4.2)
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        center: Alignment.center,
        transform: const GradientRotation(math.pi * 0.86),
        colors: [
          Colors.transparent,
          palette.rim.withValues(alpha: 0.14 * op),
          palette.rim.withValues(alpha: 0.05 * op),
          Colors.transparent,
          Colors.transparent,
        ],
        stops: const [0.0, 0.14, 0.28, 0.42, 1.0],
      ).createShader(innerGlassRect);
    canvas.drawArc(
      innerGlassRect,
      math.pi * 0.90,
      math.pi * 0.62,
      false,
      innerSheenPaint,
    );

    // Soft bottom ambient rim lift for spherical curvature.
    final lowerLiftPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        center: Alignment.center,
        transform: const GradientRotation(math.pi * 0.05),
        colors: [
          Colors.transparent,
          palette.rim.withValues(alpha: 0.18 * op),
          Colors.transparent,
        ],
        stops: const [0.0, 0.20, 0.42],
      ).createShader(Rect.fromCircle(center: center, radius: radius - 1.8));
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - 1.8),
      math.pi * 0.12,
      math.pi * 0.56,
      false,
      lowerLiftPaint,
    );

    // Layer 5: Thin full outer glass edge + faint secondary inner edge.
    final outerBorder = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = palette.border
          .withValues(alpha: ((isPressed ? 0.54 : 0.34) * op).clamp(0.0, 1.0));
    canvas.drawCircle(center, radius - 0.7, outerBorder);

    final innerBorder = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.65
      ..color = palette.rim.withValues(alpha: 0.09 * op);
    canvas.drawCircle(center, math.max(1.0, radius - 2.2), innerBorder);

    // Layer 6: Decorative crisp upper-left rim highlight arc (rounded caps,
    // gradual fade along circumference — consistent top-left light source).
    final arcRect = Rect.fromCircle(center: center, radius: radius - 1.25);
    final rimAlpha = (0.86 * rimBoost * op).clamp(0.0, 1.0);
    final rimShader = SweepGradient(
      center: Alignment.center,
      startAngle: 0,
      endAngle: math.pi * 2,
      transform: const GradientRotation(math.pi * 0.88),
      colors: [
        Colors.transparent,
        palette.rim.withValues(alpha: rimAlpha * 0.92),
        palette.rim.withValues(alpha: rimAlpha),
        palette.rim.withValues(alpha: rimAlpha * 0.42),
        Colors.transparent,
        Colors.transparent,
      ],
      stops: const [0.0, 0.09, 0.20, 0.31, 0.40, 1.0],
    ).createShader(arcRect);

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (isPressed ? 2.4 : 2.05)
      ..strokeCap = StrokeCap.round
      ..shader = rimShader;
    canvas.drawArc(
      arcRect,
      math.pi * 0.88,
      math.pi * 0.72,
      false,
      rimPaint,
    );
  }

  @override
  bool shouldRepaint(covariant BubbleSurfacePainter oldDelegate) =>
      oldDelegate.tone != tone ||
      oldDelegate.style != style ||
      oldDelegate.isPressed != isPressed ||
      oldDelegate.rimIntensity != rimIntensity;
}
