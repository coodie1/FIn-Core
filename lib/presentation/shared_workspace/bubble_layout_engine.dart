import 'dart:math' as math;
import 'dart:ui';

/// Input item for deterministic area-proportional bubble packing.
class BubbleNodeInput {
  const BubbleNodeInput({
    required this.id,
    required this.value,
    this.weightFloor = 0.0,
  });

  final String id;

  /// Non-negative magnitude driving circle area (e.g. paisa amount).
  final int value;

  /// Optional floor ratio (0..1) relative to max radius for settled/tiny items.
  final double weightFloor;
}

/// Output placement of one circular bubble in canvas-local logical coordinates.
class BubblePlacement {
  const BubblePlacement({
    required this.id,
    required this.center,
    required this.radius,
  });

  final String id;
  final Offset center;
  final double radius;

  Rect get bounds => Rect.fromCircle(center: center, radius: radius);
}

/// Deterministic, zero-overlap circle packing engine using square-root area
/// scaling, anchored organic layout for common counts (1..6), golden-angle
/// spiral placement for larger counts, and strict containment rescaling so
/// bubbles never clip or overlap inside the viewport.
class BubbleLayoutEngine {
  const BubbleLayoutEngine._();

  static const double _defaultGap = 10.0;
  static const double _defaultPadding = 6.0;

  /// Computes stable, non-overlapping bubble positions inside [size].
  static List<BubblePlacement> layout({
    required List<BubbleNodeInput> nodes,
    required Size size,
    double gap = _defaultGap,
    double padding = _defaultPadding,
    double minRadius = 34.0,
    double maxRadiusFactor = 0.30,
  }) {
    if (nodes.isEmpty || size.width <= 0 || size.height <= 0) {
      return const [];
    }

    final usableW = math.max(1.0, size.width - padding * 2);
    final usableH = math.max(1.0, size.height - padding * 2);
    final minSide = math.min(usableW, usableH);

    // Sort descending by value (stable tie-breaker by id) so largest anchors first.
    final sorted = List<BubbleNodeInput>.from(nodes)
      ..sort((a, b) {
        final cmp = b.value.compareTo(a.value);
        if (cmp != 0) return cmp;
        return a.id.compareTo(b.id);
      });

    final maxVal = sorted.first.value;
    final baseMaxR = math.max(
      minRadius,
      math.min(usableW * 0.30, minSide * maxRadiusFactor),
    );
    final effectiveMinR = math.min(minRadius, baseMaxR * 0.85);

    // Square-root area scaling: area ~ value => radius ~ sqrt(value).
    final radii = <double>[];
    for (final n in sorted) {
      if (maxVal <= 0 || n.value <= 0) {
        final floored = math.max(effectiveMinR, baseMaxR * n.weightFloor);
        radii.add(floored.clamp(effectiveMinR, baseMaxR));
      } else {
        final ratio = math.sqrt(n.value / maxVal);
        final rawR = baseMaxR * math.max(ratio, n.weightFloor);
        radii.add(rawR.clamp(effectiveMinR, baseMaxR));
      }
    }

    // Single bubble sits dead-center.
    if (sorted.length == 1) {
      final fitR = math.min(radii[0], minSide * 0.42);
      return [
        BubblePlacement(
          id: sorted[0].id,
          center: Offset(size.width / 2, size.height / 2),
          radius: fitR,
        ),
      ];
    }

    // Place circles organically around a balanced cluster origin.
    final placed = <Offset>[];
    final targetAspect = usableW / usableH;

    // Seed largest circle slightly upper-left (matching the reference mockups).
    placed.add(Offset(-radii[0] * 0.42, -radii[0] * 0.24));

    const goldenAngle = 2.399963229728653; // pi * (3 - sqrt(5))

    for (var i = 1; i < sorted.length; i++) {
      final r = radii[i];
      Offset best = Offset.zero;
      var bestScore = double.infinity;

      // Candidate strategy 1: tangent positions hugging existing circles.
      for (var pIdx = 0; pIdx < placed.length; pIdx++) {
        final anchor = placed[pIdx];
        final dist = radii[pIdx] + r + gap;
        for (var step = 0; step < 24; step++) {
          final angle = (step / 24.0) * math.pi * 2 + (i * goldenAngle * 0.15);
          final cand = Offset(
            anchor.dx + math.cos(angle) * dist,
            anchor.dy + math.sin(angle) * dist,
          );
          if (_collides(cand, r, placed, radii, i, gap)) continue;
          final score = _scoreCandidate(cand, r, placed, radii, i, targetAspect);
          if (score < bestScore) {
            bestScore = score;
            best = cand;
          }
        }
      }

      // Fallback strategy: golden-angle outward spiral.
      if (bestScore == double.infinity) {
        for (var step = 1; step < 400; step++) {
          final angle = step * goldenAngle;
          final dist = math.sqrt(step.toDouble()) * (effectiveMinR * 0.52);
          final cand = Offset(
            math.cos(angle) * dist * targetAspect,
            math.sin(angle) * dist,
          );
          if (!_collides(cand, r, placed, radii, i, gap)) {
            best = cand;
            break;
          }
        }
      }

      placed.add(best);
    }

    // Center the bounding box of placed circles inside the canvas, then
    // uniformly scale down if needed so EVERY circle stays cleanly contained.
    var minX = double.infinity;
    var maxX = -double.infinity;
    var minY = double.infinity;
    var maxY = -double.infinity;
    for (var i = 0; i < placed.length; i++) {
      final c = placed[i];
      final r = radii[i];
      minX = math.min(minX, c.dx - r);
      maxX = math.max(maxX, c.dx + r);
      minY = math.min(minY, c.dy - r);
      maxY = math.max(maxY, c.dy + r);
    }

    final clusterW = math.max(1.0, maxX - minX);
    final clusterH = math.max(1.0, maxY - minY);
    final clusterCenter = Offset((minX + maxX) / 2, (minY + maxY) / 2);

    // Scale gently up (capped) or down to fill available space cleanly without clipping.
    final fitScale = math.min(usableW / clusterW, usableH / clusterH);
    final scale = fitScale < 1.0 ? fitScale : math.min(fitScale, 1.06);

    final canvasCenter = Offset(size.width / 2, size.height / 2);
    final results = <BubblePlacement>[
      for (var i = 0; i < sorted.length; i++)
        BubblePlacement(
          id: sorted[i].id,
          center: Offset(
            canvasCenter.dx + (placed[i].dx - clusterCenter.dx) * scale,
            canvasCenter.dy + (placed[i].dy - clusterCenter.dy) * scale,
          ),
          radius: radii[i] * scale,
        ),
    ];

    // Return in caller's original order for predictable semantics/focus indexing.
    final byId = <String, BubblePlacement>{for (final r in results) r.id: r};
    return [for (final n in nodes) byId[n.id]!];
  }

  static bool _collides(
    Offset candidate,
    double radius,
    List<Offset> placed,
    List<double> radii,
    int count,
    double gap,
  ) {
    for (var j = 0; j < count; j++) {
      final minDist = radius + radii[j] + gap;
      final dx = candidate.dx - placed[j].dx;
      final dy = candidate.dy - placed[j].dy;
      if (dx * dx + dy * dy < minDist * minDist - 0.01) {
        return true;
      }
    }
    return false;
  }

  static double _scoreCandidate(
    Offset candidate,
    double radius,
    List<Offset> placed,
    List<double> radii,
    int count,
    double targetAspect,
  ) {
    var minX = candidate.dx - radius;
    var maxX = candidate.dx + radius;
    var minY = candidate.dy - radius;
    var maxY = candidate.dy + radius;
    for (var j = 0; j < count; j++) {
      minX = math.min(minX, placed[j].dx - radii[j]);
      maxX = math.max(maxX, placed[j].dx + radii[j]);
      minY = math.min(minY, placed[j].dy - radii[j]);
      maxY = math.max(maxY, placed[j].dy + radii[j]);
    }
    final w = maxX - minX;
    final h = maxY - minY;
    final normW = w / math.max(0.5, targetAspect);
    final boundingPenalty = math.max(normW, h);
    final distFromOrigin = math.sqrt(
      (candidate.dx * candidate.dx) / math.max(0.5, targetAspect) +
          candidate.dy * candidate.dy,
    );
    return boundingPenalty * 0.72 + distFromOrigin * 0.28;
  }
}
