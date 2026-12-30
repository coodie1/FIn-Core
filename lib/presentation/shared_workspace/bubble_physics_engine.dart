import 'dart:math' as math;
import 'dart:ui';

import 'bubble_layout_engine.dart';

/// Mutable physical body for one interactive bubble during drag/release/settle.
///
/// Strictly presentation-only: never stores or mutates financial data.
class BubblePhysicsBody {
  BubblePhysicsBody({
    required this.id,
    required this.position,
    required this.anchor,
    required this.radius,
    Offset? velocity,
  }) : velocity = velocity ?? Offset.zero;

  final String id;
  Offset position;
  Offset anchor;
  double radius;
  Offset velocity;
  bool isDragged = false;

  /// Heavier mass for larger circles so big bubbles feel steadier than small ones.
  double get mass => math.max(1.0, (radius * radius) / 2500.0);
}

/// Lightweight bounded spring-and-collision solver for tactile bubble physics.
///
/// Features:
/// - Spring forces pulling non-dragged bubbles toward deterministic resting anchors.
/// - Velocity damping for calm settling (minimal 2–4% overshoot).
/// - Inverse-mass pairwise circle collision resolution with configurable gap.
/// - Strict canvas boundary containment and capped velocity.
/// - Finite iteration limit and clean rest detection so the ticker stops at rest.
class BubblePhysicsEngine {
  BubblePhysicsEngine({
    this.gap = 8.0,
    this.padding = 4.0,
    this.springStiffness = 135.0,
    this.damping = 17.5,
    this.maxSpeed = 950.0,
    this.collisionIterations = 5,
  });

  final double gap;
  final double padding;
  final double springStiffness;
  final double damping;
  final double maxSpeed;
  final int collisionIterations;

  final List<BubblePhysicsBody> bodies = [];
  Size _bounds = Size.zero;
  String? _draggedId;

  Size get bounds => _bounds;
  String? get draggedId => _draggedId;
  bool get isDragging => _draggedId != null;

  /// Syncs physical bodies with a fresh deterministic target layout while
  /// preserving ongoing positions/velocities of surviving IDs.
  void syncLayout({
    required List<BubblePlacement> placements,
    required Size bounds,
    bool snapImmediately = false,
  }) {
    _bounds = bounds;
    final oldById = {for (final b in bodies) b.id: b};
    bodies
      ..clear()
      ..addAll(
        placements.map((p) {
          final existing = oldById[p.id];
          if (existing != null && !snapImmediately) {
            return existing
              ..anchor = p.center
              ..radius = p.radius;
          }
          return BubblePhysicsBody(
            id: p.id,
            position: p.center,
            anchor: p.center,
            radius: p.radius,
          );
        }),
      );
    if (_draggedId != null && !bodies.any((b) => b.id == _draggedId)) {
      _draggedId = null;
    }
  }

  /// Begins interactive drag for [id].
  void startDrag(String id) {
    _draggedId = id;
    for (final b in bodies) {
      b.isDragged = b.id == id;
      if (b.isDragged) b.velocity = Offset.zero;
    }
  }

  /// Moves dragged bubble to [targetCenter] clamped safely inside bounds,
  /// then immediately pushes neighboring circles out of collision.
  void updateDrag(String id, Offset targetCenter) {
    if (_draggedId != id) return;
    final body = bodies.where((b) => b.id == id).firstOrNull;
    if (body == null) return;
    final clamped = _clampToBounds(targetCenter, body.radius);
    body.position = clamped;
    body.velocity = Offset.zero;
    _resolveCollisionsAndBounds();
  }

  /// Releases dragged bubble with a small capped momentum response.
  void endDrag(String id, {Offset releaseVelocity = Offset.zero}) {
    final body = bodies.where((b) => b.id == id).firstOrNull;
    if (body != null) {
      body.isDragged = false;
      final capped = _capVector(releaseVelocity * 0.24, maxSpeed * 0.55);
      body.velocity = capped;
    }
    if (_draggedId == id) _draggedId = null;
  }

  /// Cancels drag and cleanly clears active drag state.
  void cancelDrag() {
    for (final b in bodies) {
      b.isDragged = false;
    }
    _draggedId = null;
  }

  /// Resets all bubbles instantaneously to their resting anchors.
  void snapToRest() {
    cancelDrag();
    for (final b in bodies) {
      b.position = b.anchor;
      b.velocity = Offset.zero;
    }
  }

  /// Advances physics by bounded timestep [dtSeconds].
  /// Returns `true` when ALL non-dragged bubbles have settled at rest.
  bool step(double dtSeconds) {
    if (bodies.isEmpty) return true;
    final dt = dtSeconds.clamp(0.001, 0.032);

    // 1. Spring & damping integration on non-dragged bodies.
    for (final b in bodies) {
      if (b.isDragged) continue;
      final disp = b.anchor - b.position;
      final accel = (disp * springStiffness - b.velocity * damping) /
          math.pow(b.mass, 0.35).toDouble();
      b.velocity = _capVector(b.velocity + accel * dt, maxSpeed);
      b.position = b.position + b.velocity * dt;
    }

    // 2. Bounded pairwise collision resolution & viewport clamping.
    _resolveCollisionsAndBounds();

    // 3. Check rest state (stop ticker cleanly when settled).
    if (_draggedId != null) return false;
    var atRest = true;
    for (final b in bodies) {
      final speed = b.velocity.distance;
      final disp = (b.anchor - b.position).distance;
      if (speed > 1.2 || disp > 0.35) {
        atRest = false;
        break;
      }
    }
    if (atRest) {
      snapToRest();
    }
    return atRest;
  }

  void _resolveCollisionsAndBounds() {
    for (var iter = 0; iter < collisionIterations; iter++) {
      for (var i = 0; i < bodies.length; i++) {
        for (var j = i + 1; j < bodies.length; j++) {
          final a = bodies[i];
          final b = bodies[j];
          final delta = b.position - a.position;
          final dist = delta.distance;
          final minDist = a.radius + b.radius + gap;
          if (dist < minDist) {
            final normal = dist > 0.0001
                ? delta / dist
                : Offset(math.cos(i + j * 1.3), math.sin(i + j * 1.3));
            final overlap = minDist - dist;

            final invA = a.isDragged ? 0.0 : 1.0 / a.mass;
            final invB = b.isDragged ? 0.0 : 1.0 / b.mass;
            final invSum = invA + invB;
            if (invSum <= 0.0) continue;

            final pushA = overlap * (invA / invSum);
            final pushB = overlap * (invB / invSum);
            a.position = a.position - normal * pushA;
            b.position = b.position + normal * pushB;

            // Gentle velocity impulse along separation normal.
            if (!a.isDragged && !b.isDragged) {
              final relVel = b.velocity - a.velocity;
              final velAlongNormal =
                  relVel.dx * normal.dx + relVel.dy * normal.dy;
              if (velAlongNormal < 0) {
                const restitution = 0.14;
                final impulse = -(1 + restitution) * velAlongNormal / invSum;
                a.velocity = _capVector(
                  a.velocity - normal * (impulse * invA),
                  maxSpeed,
                );
                b.velocity = _capVector(
                  b.velocity + normal * (impulse * invB),
                  maxSpeed,
                );
              }
            }
          }
        }
      }

      // Enforce viewport containment every iteration.
      for (final b in bodies) {
        final clamped = _clampToBounds(b.position, b.radius);
        if (clamped.dx != b.position.dx) {
          b.velocity = Offset(b.velocity.dx * -0.15, b.velocity.dy);
        }
        if (clamped.dy != b.position.dy) {
          b.velocity = Offset(b.velocity.dx, b.velocity.dy * -0.15);
        }
        b.position = clamped;
      }
    }
  }

  Offset _clampToBounds(Offset center, double radius) {
    if (_bounds.width <= 0 || _bounds.height <= 0) return center;
    final minX = math.min(_bounds.width / 2, radius + padding);
    final maxX = math.max(_bounds.width / 2, _bounds.width - radius - padding);
    final minY = math.min(_bounds.height / 2, radius + padding);
    final maxY = math.max(_bounds.height / 2, _bounds.height - radius - padding);
    return Offset(
      center.dx.clamp(minX, maxX),
      center.dy.clamp(minY, maxY),
    );
  }

  static Offset _capVector(Offset v, double maxLen) {
    final len = v.distance;
    if (len <= maxLen || len == 0) return v;
    return v * (maxLen / len);
  }
}
