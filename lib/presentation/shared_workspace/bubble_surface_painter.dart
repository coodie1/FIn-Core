import 'dart:math' as math;
import 'package:flutter/material.dart';

enum BubbleVisualTone { blue, coral, teal }

/// Native Flutter [CustomPainter] rendering one glass midnight-blue (or coral /
/// teal) financial bubble matching the Phase 8E reference mockups:
/// - Deep directional radial gradient fill.
/// - Subtle outer translucent ring border.
/// - Crisp upper-left directional rim highlight arc fading cleanly to transparent.
/// - Zero heavy blur layers for smooth 60 FPS rendering.
class BubbleSurfacePainter extends CustomPainter {
  const BubbleSurfacePainter({
    required this.tone,
    this.isPressed = false,
  });

  final BubbleVisualTone tone;
  final bool isPressed;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    if (radius <= 1) return;

    final palette = switch (tone) {
      BubbleVisualTone.blue => const _BubblePalette(
          core: Color(0xFF0A1420),
          mid: Color(0xFF132D49),
          edge: Color(0xFF28557F),
          rim: Color(0xFF9CD3FF),
          border: Color(0xFF69AEF2),
        ),
      BubbleVisualTone.coral => const _BubblePalette(
          core: Color(0xFF1C0F12),
          mid: Color(0xFF391E21),
          edge: Color(0xFF5D3136),
          rim: Color(0xFFFFC1BA),
          border: Color(0xFFE08B84),
        ),
      BubbleVisualTone.teal => const _BubblePalette(
          core: Color(0xFF0B1A19),
          mid: Color(0xFF13302D),
          edge: Color(0xFF23524C),
          rim: Color(0xFF97E8D0),
          border: Color(0xFF69C5AA),
        ),
    };

    final rect = Rect.fromCircle(center: center, radius: radius);

    // 1. Directional deep radial fill (soft glow anchored near bottom-right rim
    //    with darker interior core, matching the reference glass spheres).
    final fillPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.28, -0.30),
        radius: 1.05,
        colors: [
          palette.edge.withValues(alpha: isPressed ? 0.56 : 0.44),
          palette.mid.withValues(alpha: isPressed ? 0.88 : 0.80),
          palette.core.withValues(alpha: 0.94),
        ],
        stops: const [0.0, 0.58, 1.0],
      ).createShader(rect);
    canvas.drawCircle(center, radius - 0.8, fillPaint);

    // 2. Subtle bottom-right inner specular bounce for spherical depth.
    final bouncePaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.45, 0.58),
        radius: 0.72,
        colors: [
          palette.edge.withValues(alpha: 0.42),
          palette.edge.withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawCircle(center, radius - 1.2, bouncePaint);

    // 3. Thin full circular edge stroke.
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.05
      ..color = palette.border.withValues(alpha: isPressed ? 0.58 : 0.36);
    canvas.drawCircle(center, radius - 0.8, borderPaint);

    // 4. Crisp upper-left rim highlight arc (signature look from both mockups).
    final arcRect = Rect.fromCircle(center: center, radius: radius - 1.4);
    final rimShader = SweepGradient(
      center: Alignment.center,
      startAngle: 0,
      endAngle: math.pi * 2,
      transform: const GradientRotation(math.pi * 0.92),
      colors: [
        palette.rim.withValues(alpha: 0.0),
        palette.rim.withValues(alpha: isPressed ? 0.95 : 0.85),
        palette.rim.withValues(alpha: isPressed ? 0.82 : 0.70),
        palette.rim.withValues(alpha: 0.0),
        palette.rim.withValues(alpha: 0.0),
      ],
      stops: const [0.0, 0.10, 0.24, 0.36, 1.0],
    ).createShader(arcRect);

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..shader = rimShader;
    canvas.drawArc(
      arcRect,
      math.pi * 0.86,
      math.pi * 0.78,
      false,
      rimPaint,
    );
  }

  @override
  bool shouldRepaint(covariant BubbleSurfacePainter oldDelegate) =>
      oldDelegate.tone != tone || oldDelegate.isPressed != isPressed;
}

class _BubblePalette {
  const _BubblePalette({
    required this.core,
    required this.mid,
    required this.edge,
    required this.rim,
    required this.border,
  });

  final Color core;
  final Color mid;
  final Color edge;
  final Color rim;
  final Color border;
}
