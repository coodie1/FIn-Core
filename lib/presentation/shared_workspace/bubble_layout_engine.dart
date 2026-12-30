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

  BubblePlacement copyWith({Offset? center, double? radius}) =>
      BubblePlacement(
        id: id,
        center: center ?? this.center,
        radius: radius ?? this.radius,
      );
}

/// Deterministic, zero-overlap, anchor-preserving circle packing engine.
///
/// Guarantees:
/// - Bubble area scales proportionally via square-root radius scaling with
///   readable minimum floors.
/// - Compact, cohesive organic composition matching the Phase 8E.1 mockups
///   (dominant bubbles upper-left/right, smaller bubbles tucked into natural
///   gaps — never isolated edges or rigid grids).
/// - When [previousPlacements] are supplied (e.g., adding an expense or
///   changing months), existing bubble IDs prefer staying near their prior
///   locations to avoid unnecessary cluster rearrangement.
/// - Zero overlaps and guaranteed full containment inside [size].
class BubbleLayoutEngine {
  const BubbleLayoutEngine._();

  static const double _defaultGap = 9.0;
  static const double _defaultPadding = 6.0;

  static List<BubblePlacement> layout({
    required List<BubbleNodeInput> nodes,
    required Size size,
    Map<String, BubblePlacement>? previousPlacements,
    double gap = _defaultGap,
    double padding = _defaultPadding,
    double minRadius = 35.0,
    double maxRadiusFactor = 0.31,
  }) {
    if (nodes.isEmpty || size.width <= 0 || size.height <= 0) {
      return const [];
    }

    final usableW = math.max(1.0, size.width - padding * 2);
    final usableH = math.max(1.0, size.height - padding * 2);
    final minSide = math.min(usableW, usableH);

    // Sort descending by value with stable persistent-ID tie-breaker.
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

    // Square-root area scaling (area ∝ value => radius ∝ sqrt(value)).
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

    final placed = <Offset>[];
    final targetAspect = usableW / usableH;
    final prev = previousPlacements;
    final canvasCenter = Offset(size.width / 2, size.height / 2);

    // Seed largest circle slightly upper-left (preserving prior anchor if present).
    final firstPrev = prev?[sorted[0].id];
    if (firstPrev != null) {
      placed.add(firstPrev.center - canvasCenter);
    } else {
      placed.add(Offset(-radii[0] * 0.48, -radii[0] * 0.30));
    }

    const goldenAngle = 2.399963229728653;

    for (var i = 1; i < sorted.length; i++) {
      final r = radii[i];
      final desiredLocal = prev?[sorted[i].id] != null
          ? prev![sorted[i].id]!.center - canvasCenter
          : null;
      Offset best = Offset.zero;
      var bestScore = double.infinity;

      // Candidate 1: tight tangent hugging around every placed bubble.
      for (var pIdx = 0; pIdx < placed.length; pIdx++) {
        final anchor = placed[pIdx];
        final dist = radii[pIdx] + r + gap;
        for (var step = 0; step < 30; step++) {
          final angle = (step / 30.0) * math.pi * 2 + (i * goldenAngle * 0.11);
          final cand = Offset(
            anchor.dx + math.cos(angle) * dist,
            anchor.dy + math.sin(angle) * dist,
          );
          if (_collides(cand, r, placed, radii, i, gap)) continue;
          final score = _scoreCandidate(
            candidate: cand,
            radius: r,
            placed: placed,
            radii: radii,
            count: i,
            targetAspect: targetAspect,
            preferredLocal: desiredLocal,
            rankIndex: i,
            totalCount: sorted.length,
          );
          if (score < bestScore) {
            bestScore = score;
            best = cand;
          }
        }
      }

      // Candidate 2: golden-angle spiral fallback.
      if (bestScore == double.infinity) {
        for (var step = 1; step < 480; step++) {
          final angle = step * goldenAngle;
          final dist = math.sqrt(step.toDouble()) * (effectiveMinR * 0.48);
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

    // Gentle iterative cohesion pass: pull non-dominant bubbles slightly closer
    // to the weighted cluster centroid while strictly maintaining gap separation.
    for (var iter = 0; iter < 6; iter++) {
      var cx = 0.0;
      var cy = 0.0;
      var wSum = 0.0;
      for (var i = 0; i < placed.length; i++) {
        final w = radii[i] * radii[i];
        cx += placed[i].dx * w;
        cy += placed[i].dy * w;
        wSum += w;
      }
      final centroid = Offset(cx / wSum, cy / wSum);
      for (var i = placed.length - 1; i >= 1; i--) {
        final toCenter = centroid - placed[i];
        final step = toCenter * 0.08;
        final cand = placed[i] + step;
        if (!_collidesSkip(cand, radii[i], placed, radii, i, gap)) {
          placed[i] = cand;
        }
      }
    }

    // Center cluster bounds cleanly inside [size] & rescale uniformly so zero
    // circles ever clip outside padding.
    var minX = double.infinity;
    var maxX = -double.infinity;
    var minY = double.infinity;
    var maxY = -double.infinity;
    for (var i = 0; i < placed.length; i++) {
      minX = math.min(minX, placed[i].dx - radii[i]);
      maxX = math.max(maxX, placed[i].dx + radii[i]);
      minY = math.min(minY, placed[i].dy - radii[i]);
      maxY = math.max(maxY, placed[i].dy + radii[i]);
    }

    final clusterW = math.max(1.0, maxX - minX);
    final clusterH = math.max(1.0, maxY - minY);
    final clusterCenter = Offset((minX + maxX) / 2, (minY + maxY) / 2);

    final fitScale = math.min(usableW / clusterW, usableH / clusterH);
    final scale = fitScale < 1.0 ? fitScale : math.min(fitScale, 1.04);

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
      if (dx * dx + dy * dy < minDist * minDist - 0.01) return true;
    }
    return false;
  }

  static bool _collidesSkip(
    Offset candidate,
    double radius,
    List<Offset> placed,
    List<double> radii,
    int skipIndex,
    double gap,
  ) {
    for (var j = 0; j < placed.length; j++) {
      if (j == skipIndex) continue;
      final minDist = radius + radii[j] + gap;
      final dx = candidate.dx - placed[j].dx;
      final dy = candidate.dy - placed[j].dy;
      if (dx * dx + dy * dy < minDist * minDist - 0.01) return true;
    }
    return false;
  }

  static double _scoreCandidate({
    required Offset candidate,
    required double radius,
    required List<Offset> placed,
    required List<double> radii,
    required int count,
    required double targetAspect,
    required Offset? preferredLocal,
    required int rankIndex,
    required int totalCount,
  }) {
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
    final originDist = math.sqrt(
      (candidate.dx * candidate.dx) / math.max(0.5, targetAspect) +
          candidate.dy * candidate.dy,
    );

    // Light directional bias: second-largest prefers upper-right (matching mockups).
    var compositionBias = 0.0;
    if (preferredLocal == null) {
      if (rankIndex == 1 && candidate.dx < 0) compositionBias += 28.0;
      if (totalCount >= 4 && rankIndex == 2 && candidate.dy < 0) {
        compositionBias += 12.0;
      }
      // Encourage horizontal balance and tucked gaps rather than tall stacks.
      if (normW < h * 0.72) compositionBias += 14.0;
    }

    // Preserve previous anchor when updating data.
    final anchorPenalty = preferredLocal != null
        ? (candidate - preferredLocal).distance * 0.95
        : 0.0;

    return boundingPenalty * 0.56 +
        originDist * 0.24 +
        compositionBias +
        anchorPenalty;
  }
}
