import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../core/domain/money.dart';
import '../../features/shared_expenses/shared_workspace_dashboard_calculator.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import '../home/shared_ui.dart';
import 'animated_settlement_check.dart';
import 'bubble_layout_engine.dart';
import 'bubble_physics_engine.dart';
import 'bubble_surface_painter.dart';
import 'bubble_widgets.dart';
import 'shared_workspace_keys.dart';

/// Unified domain-neutral display descriptor for one bubble in the morphing
/// canvas. Domain identities remain strictly isolated by [id] (e.g. `cat:rent`
/// vs `p-ali`).
@immutable
class MorphBubbleItem {
  const MorphBubbleItem({
    required this.id,
    required this.value,
    required this.weightFloor,
    required this.style,
    required this.semanticLabel,
    required this.key,
    required this.isCategory,
    this.category,
    this.participant,
    this.justSettled = false,
  });

  final String id;
  final int value;
  final double weightFloor;
  final BubbleToneStyle style;
  final String semanticLabel;
  final Key key;
  final bool isCategory;
  final ExpenseCategoryBucket? category;
  final WorkspaceParticipantSummary? participant;
  final bool justSettled;
}

class _MorphSlot {
  _MorphSlot({
    required this.id,
    required this.startCenter,
    required this.startRadius,
    required this.startStyle,
    required this.startOpacity,
    required this.targetCenter,
    required this.targetRadius,
    required this.targetStyle,
    required this.targetOpacity,
    required this.delayFrac,
    required this.isSurplus,
    this.targetItem,
  });

  final String id;
  final Offset startCenter;
  final double startRadius;
  final BubbleToneStyle startStyle;
  final double startOpacity;
  final Offset targetCenter;
  final double targetRadius;
  final BubbleToneStyle targetStyle;
  final double targetOpacity;
  final double delayFrac;
  final bool isSurplus;
  final MorphBubbleItem? targetItem;

  Offset centerAt(double t, bool isEntrance) {
    final ct = _slotCurve(t, isEntrance);
    return Offset.lerp(startCenter, targetCenter, ct)!;
  }

  double radiusAt(double t, bool isEntrance) {
    final ct = _slotCurve(t, isEntrance);
    return uiLerpDouble(startRadius, targetRadius, ct);
  }

  BubbleToneStyle styleAt(double t) =>
      BubbleToneStyle.lerp(startStyle, targetStyle, Curves.easeInOutCubic.transform(t));

  double opacityAt(double t) {
    if (isSurplus) {
      return (1.0 - Curves.easeInCubic.transform(t)).clamp(0.0, 1.0);
    }
    return uiLerpDouble(startOpacity, targetOpacity, Curves.easeOutCubic.transform(t))
        .clamp(0.0, 1.0);
  }

  double _slotCurve(double t, bool isEntrance) {
    final local = ((t - delayFrac) / math.max(0.01, 1.0 - delayFrac))
        .clamp(0.0, 1.0);
    if (isEntrance) {
      // Gentle damped settle with restrained ~2.5% overshoot.
      return const _GentleOvershootCurve(0.65).transform(local);
    }
    return Curves.easeInOutCubicEmphasized.transform(local);
  }
}

double uiLerpDouble(double a, double b, double t) => a + (b - a) * t;

class _GentleOvershootCurve extends Curve {
  const _GentleOvershootCurve(this.strength);
  final double strength;

  @override
  double transformInternal(double t) {
    final inv = t - 1.0;
    return 1.0 + inv * inv * ((strength + 1.0) * inv + strength);
  }
}

/// Interactive single-canvas bubble renderer supporting:
/// - Restrained staggered glass entrance physics (`0.78 → 1.0`, gentle settle).
/// - Continuous `Expenses ↔ Roommates` geometry & color morphing with
///   non-overlapping label choreography and mid-flight interruption safety.
/// - Dynamic anchor-preserving expense redistribution & month transitions.
/// - Bounded spring-and-collision long-press dragging with momentum spring-back
///   that stops its ticker automatically upon reaching rest.
/// - Full reduced-motion & accessible-navigation compliance.
///
/// Strictly presentation-only: dragging or animating never mutates financial
/// records, repositories, or balances.
class MorphingBubbleCanvas extends StatefulWidget {
  const MorphingBubbleCanvas({
    super.key,
    required this.items,
    required this.viewTag,
    required this.height,
    required this.onItemTap,
    this.morphDuration = const Duration(milliseconds: 460),
    this.entranceDuration = const Duration(milliseconds: 680),
  });

  final List<MorphBubbleItem> items;

  /// Distinguishes major view modes (e.g. `expenses` vs `roommates` vs
  /// `month:2026-12`) so the canvas choreographs cross-mode morphing vs
  /// same-mode anchor-preserving redistribution.
  final String viewTag;

  final double height;
  final ValueChanged<MorphBubbleItem> onItemTap;
  final Duration morphDuration;
  final Duration entranceDuration;

  @override
  State<MorphingBubbleCanvas> createState() => _MorphingBubbleCanvasState();
}

class _MorphingBubbleCanvasState extends State<MorphingBubbleCanvas>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _morphCtrl;
  late final Ticker _physicsTicker;
  final BubblePhysicsEngine _physics = BubblePhysicsEngine();
  final GlobalKey _canvasKey = GlobalKey();

  List<_MorphSlot> _slots = const [];
  List<BubblePlacement> _targetPlacements = const [];
  Map<String, BubblePlacement> _lastPlacementsById = {};
  Map<String, int> _prevPctById = {};
  final Map<String, int> _lastPctById = {};
  String? _lastViewTag;
  Size _lastSize = Size.zero;
  bool _isEntrance = true;
  bool _isMorphingCrossMode = false;
  bool _physicsActive = false;
  bool _inBuild = false;
  Duration? _lastTick;
  String? _pressedId;
  String? _draggedId;
  Offset? _dragGrabOffset;
  Offset _lastDragVelocity = Offset.zero;
  Offset? _lastDragPos;
  DateTime? _lastDragTime;
  bool _didConfigureInitial = false;

  bool get _reduceMotion =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
      (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _morphCtrl = AnimationController(
      vsync: this,
      duration: widget.entranceDuration,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted && !_inBuild) {
          _syncPhysicsToTargets(snap: true);
          setState(() {
            _isEntrance = false;
            _isMorphingCrossMode = false;
            _slots = _slots
                .where((s) => !s.isSurplus)
                .map(
                  (s) => _MorphSlot(
                    id: s.id,
                    startCenter: s.targetCenter,
                    startRadius: s.targetRadius,
                    startStyle: s.targetStyle,
                    startOpacity: 1.0,
                    targetCenter: s.targetCenter,
                    targetRadius: s.targetRadius,
                    targetStyle: s.targetStyle,
                    targetOpacity: 1.0,
                    delayFrac: 0.0,
                    isSurplus: false,
                    targetItem: s.targetItem,
                  ),
                )
                .toList();
          });
        }
      });
    _physicsTicker = createTicker(_onPhysicsTick);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _stopPhysicsAndSnap();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _physicsTicker.dispose();
    _morphCtrl.dispose();
    super.dispose();
  }

  void _stopPhysicsAndSnap() {
    if (_physicsTicker.isActive) _physicsTicker.stop();
    _physicsActive = false;
    _lastTick = null;
    _draggedId = null;
    _pressedId = null;
    _physics.snapToRest();
  }

  void _startPhysicsTicker() {
    if (_reduceMotion) {
      _physics.snapToRest();
      return;
    }
    if (!_physicsTicker.isActive) {
      _lastTick = null;
      _physicsActive = true;
      _physicsTicker.start();
    }
  }

  void _onPhysicsTick(Duration elapsed) {
    if (!mounted) return;
    final prev = _lastTick;
    _lastTick = elapsed;
    if (prev == null) return;
    final dt = (elapsed - prev).inMicroseconds / 1e6;
    final atRest = _physics.step(dt);
    if (atRest) {
      _physicsTicker.stop();
      _physicsActive = false;
      _lastTick = null;
    }
    // Repaint only the bubble layer via ValueNotifier/setState inside RepaintBoundary.
    setState(() {});
  }

  void _syncPhysicsToTargets({bool snap = false}) {
    _physics.syncLayout(
      placements: _targetPlacements,
      bounds: _lastSize,
      snapImmediately: snap,
    );
  }

  /// Captures the exact currently displayed geometry (even mid-flight!) so
  /// rapid repeated tab switches never snap back to the original origin.
  List<_RenderedSnapshot> _snapshotCurrent() {
    final t = _morphCtrl.value;
    final out = <_RenderedSnapshot>[];
    final bodyById = {for (final b in _physics.bodies) b.id: b};
    for (final s in _slots) {
      if (s.isSurplus && t >= 0.99) continue;
      final physicsBody =
          (_physicsActive || _draggedId != null) ? bodyById[s.id] : null;
      out.add(
        _RenderedSnapshot(
          id: s.id,
          center: physicsBody?.position ?? s.centerAt(t, _isEntrance),
          radius: s.radiusAt(t, _isEntrance),
          style: s.styleAt(t),
          opacity: s.opacityAt(t),
        ),
      );
    }
    return out;
  }

  void _recomputeTransition(Size size, {required bool isFirstLayout}) {
    final sameSize = (_lastSize.width - size.width).abs() < 0.5 &&
        (_lastSize.height - size.height).abs() < 0.5;
    final nodes = widget.items
        .map(
          (item) => BubbleNodeInput(
            id: item.id,
            value: item.value,
            weightFloor: item.weightFloor,
          ),
        )
        .toList();

    final isCrossMode =
        _lastViewTag != null && _lastViewTag != widget.viewTag;
    final newPlacements = BubbleLayoutEngine.layout(
      nodes: nodes,
      size: size,
      previousPlacements: isCrossMode ? null : _lastPlacementsById,
      gap: 9,
      padding: 5,
      minRadius: widget.items.any((e) => !e.isCategory) ? 48 : 35,
      maxRadiusFactor: 0.31,
    );

    final reduce = _reduceMotion;
    final canvasCenter = Offset(size.width / 2, size.height / 2);

    if (isFirstLayout && !_didConfigureInitial) {
      _didConfigureInitial = true;
      _isEntrance = !reduce;
      _isMorphingCrossMode = false;
      _targetPlacements = newPlacements;
      _lastSize = size;
      _lastViewTag = widget.viewTag;
      _lastPlacementsById = {for (final p in newPlacements) p.id: p};
      _slots = [
        for (var i = 0; i < widget.items.length; i++)
          _MorphSlot(
            id: widget.items[i].id,
            startCenter: reduce
                ? newPlacements[i].center
                : newPlacements[i].center + const Offset(0, 24),
            startRadius: reduce
                ? newPlacements[i].radius
                : newPlacements[i].radius * 0.78,
            startStyle: widget.items[i].style,
            startOpacity: reduce ? 1.0 : 0.0,
            targetCenter: newPlacements[i].center,
            targetRadius: newPlacements[i].radius,
            targetStyle: widget.items[i].style,
            targetOpacity: 1.0,
            delayFrac: reduce
                ? 0.0
                : (i * 0.065).clamp(0.0, 0.28),
            isSurplus: false,
            targetItem: widget.items[i],
          ),
      ];
      _syncPhysicsToTargets(snap: true);
      if (reduce) {
        _morphCtrl.value = 1.0;
      } else {
        _morphCtrl.duration = widget.entranceDuration;
        _morphCtrl.forward(from: 0.0);
      }
      _rememberDisplayedNumbers();
      return;
    }

    // Snapshot currently rendered geometry before replacing targets.
    final prevSnaps = _snapshotCurrent();
    if (_physicsTicker.isActive) {
      _physicsTicker.stop();
      _physicsActive = false;
      _lastTick = null;
    }
    _draggedId = null;
    _pressedId = null;

    final prevById = {for (final s in prevSnaps) s.id: s};
    final newSlots = <_MorphSlot>[];
    final usedPrevIds = <String>{};

    // Pass 1: exact persistent-ID match (keeps category/participant identity stable!).
    final unmatchedNewIndices = <int>[];
    for (var i = 0; i < widget.items.length; i++) {
      final item = widget.items[i];
      final target = newPlacements[i];
      final match = prevById[item.id];
      if (match != null && !usedPrevIds.contains(match.id)) {
        usedPrevIds.add(match.id);
        newSlots.add(
          _MorphSlot(
            id: item.id,
            startCenter: match.center,
            startRadius: match.radius,
            startStyle: match.style,
            startOpacity: match.opacity,
            targetCenter: target.center,
            targetRadius: target.radius,
            targetStyle: item.style,
            targetOpacity: 1.0,
            delayFrac: 0.0,
            isSurplus: false,
            targetItem: item,
          ),
        );
      } else {
        unmatchedNewIndices.add(i);
      }
    }

    // Pass 2: cross-mode nearest-neighbor + radius-similarity slot pairing
    // so Expenses circles morph continuously into Roommates circles (purely
    // visual pairing — never implies a financial relationship!).
    final availablePrev =
        prevSnaps.where((s) => !usedPrevIds.contains(s.id)).toList();

    for (final idx in unmatchedNewIndices) {
      final item = widget.items[idx];
      final target = newPlacements[idx];
      _RenderedSnapshot? best;
      var bestCost = double.infinity;

      if (isCrossMode && availablePrev.isNotEmpty) {
        for (final cand in availablePrev) {
          final dist = (cand.center - target.center).distance;
          final rDiff = (cand.radius - target.radius).abs() * 1.4;
          final cost = dist + rDiff;
          if (cost < bestCost) {
            bestCost = cost;
            best = cand;
          }
        }
      }

      if (best != null) {
        availablePrev.remove(best);
        usedPrevIds.add(best.id);
        newSlots.add(
          _MorphSlot(
            id: item.id,
            startCenter: best.center,
            startRadius: best.radius,
            startStyle: best.style,
            startOpacity: best.opacity,
            targetCenter: target.center,
            targetRadius: target.radius,
            targetStyle: item.style,
            targetOpacity: 1.0,
            delayFrac: 0.0,
            isSurplus: false,
            targetItem: item,
          ),
        );
      } else {
        // Brand-new bubble emerges cleanly near its target anchor.
        newSlots.add(
          _MorphSlot(
            id: item.id,
            startCenter: reduce ? target.center : target.center,
            startRadius: reduce ? target.radius : target.radius * 0.25,
            startStyle: item.style,
            startOpacity: reduce ? 1.0 : 0.0,
            targetCenter: target.center,
            targetRadius: target.radius,
            targetStyle: item.style,
            targetOpacity: 1.0,
            delayFrac: reduce ? 0.0 : 0.08,
            isSurplus: false,
            targetItem: item,
          ),
        );
      }
    }

    // Pass 3: surplus outgoing circles shrink cleanly into cluster center.
    if (!reduce) {
      for (final leftover in availablePrev) {
        final shrinkTarget = Offset.lerp(leftover.center, canvasCenter, 0.35)!;
        newSlots.add(
          _MorphSlot(
            id: 'surplus_${leftover.id}',
            startCenter: leftover.center,
            startRadius: leftover.radius,
            startStyle: leftover.style,
            startOpacity: leftover.opacity,
            targetCenter: shrinkTarget,
            targetRadius: 2.0,
            targetStyle: leftover.style,
            targetOpacity: 0.0,
            delayFrac: 0.0,
            isSurplus: true,
          ),
        );
      }
    }

    _slots = newSlots;
    _targetPlacements = newPlacements;
    _lastSize = size;
    _lastViewTag = widget.viewTag;
    _lastPlacementsById = {for (final p in newPlacements) p.id: p};
    _isEntrance = false;
    _isMorphingCrossMode = isCrossMode && !reduce;
    _syncPhysicsToTargets(snap: true);

    if (reduce || (sameSize && _slotsMatchTarget())) {
      _morphCtrl.value = 1.0;
    } else {
      _morphCtrl.duration = widget.morphDuration;
      _morphCtrl.forward(from: 0.0);
    }
    _rememberDisplayedNumbers();
  }

  bool _slotsMatchTarget() {
    for (final s in _slots) {
      if (s.isSurplus) return false;
      if ((s.startCenter - s.targetCenter).distance > 0.5) return false;
      if ((s.startRadius - s.targetRadius).abs() > 0.5) return false;
      if (s.startStyle.core != s.targetStyle.core) return false;
    }
    return true;
  }

  void _rememberDisplayedNumbers() {
    _prevPctById = Map<String, int>.from(_lastPctById);
    for (final item in widget.items) {
      if (item.category != null) {
        _lastPctById[item.id] = item.category!.percentage;
        _prevPctById.putIfAbsent(item.id, () => item.category!.percentage);
      }
    }
  }

  String _dataSignature(List<MorphBubbleItem> items) => items
      .map((i) =>
          '${i.id}:${i.value}:${i.style.core.toARGB32()}:${i.justSettled}:${i.semanticLabel}')
      .join('|');

  String _lastDataSig = '';

  Offset? _canvasLocalFromGlobal(Offset global) {
    final box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(global);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, widget.height);
        final sig = _dataSignature(widget.items);
        final needsRecompute = !_didConfigureInitial ||
            sig != _lastDataSig ||
            _lastViewTag != widget.viewTag ||
            (_lastSize.width - size.width).abs() > 0.5 ||
            (_lastSize.height - size.height).abs() > 0.5;

        if (needsRecompute) {
          final first = !_didConfigureInitial;
          _lastDataSig = sig;
          _inBuild = true;
          try {
            _recomputeTransition(size, isFirstLayout: first);
          } finally {
            _inBuild = false;
          }
        }

        return SizedBox(
          key: _canvasKey,
          width: size.width,
          height: size.height,
          child: AnimatedBuilder(
            animation: _morphCtrl,
            builder: (context, _) {
              final mt = _morphCtrl.value;
              final bodyById = {for (final b in _physics.bodies) b.id: b};

              // Outgoing cross-mode labels already faded out during morph;
              // incoming labels emerge cleanly once mt >= 0.46 (zero ghosting!).
              final incomingLabelAlpha = _reduceMotion
                  ? 1.0
                  : _isEntrance
                      ? Curves.easeOutCubic
                          .transform(((mt - 0.14) / 0.55).clamp(0.0, 1.0))
                      : _isMorphingCrossMode
                          ? Curves.easeOutCubic
                              .transform(((mt - 0.46) / 0.48).clamp(0.0, 1.0))
                          : 1.0;

              final renderables = <_SurfaceDrawItem>[];
              for (final s in _slots) {
                final body =
                    (_physicsActive || _draggedId != null) ? bodyById[s.id] : null;
                final center = body?.position ?? s.centerAt(mt, _isEntrance);
                final baseR = s.radiusAt(mt, _isEntrance);
                final pressed = _pressedId == s.id || _draggedId == s.id;
                final scale = pressed && !_reduceMotion ? 0.96 : 1.0;
                renderables.add(
                  _SurfaceDrawItem(
                    center: center,
                    radius: baseR * scale,
                    palette: s.styleAt(mt),
                    opacity: s.opacityAt(mt),
                    isPressed: pressed,
                    rimIntensity: pressed ? 1.28 : 1.0,
                  ),
                );
              }

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // Subtle ambient midnight-blue glow behind the cluster.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0.0, 0.04),
                            radius: 0.66,
                            colors: [
                              const Color(0xFF1A436B).withValues(alpha: 0.24),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Single-pass RepaintBoundary painting ALL glass bubble surfaces.
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _MorphSurfaceLayerPainter(items: renderables),
                      ),
                    ),
                  ),

                  // Upright labels, hit targets, drag physics & single Semantics per final target.
                  for (final s in _slots)
                    if (!s.isSurplus && s.targetItem != null)
                      _buildInteractiveLabelSlot(
                        t: t,
                        slot: s,
                        mt: mt,
                        body: (_physicsActive || _draggedId != null)
                            ? bodyById[s.id]
                            : null,
                        labelAlpha: incomingLabelAlpha,
                      ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildInteractiveLabelSlot({
    required UdharThemeTokens t,
    required _MorphSlot slot,
    required double mt,
    required BubblePhysicsBody? body,
    required double labelAlpha,
  }) {
    final item = slot.targetItem!;
    final center = body?.position ?? slot.centerAt(mt, _isEntrance);
    final baseR = slot.radiusAt(mt, _isEntrance);
    final pressed = _pressedId == slot.id || _draggedId == slot.id;
    final d = baseR * 2 * (pressed && !_reduceMotion ? 0.96 : 1.0);
    if (d <= 8) return const SizedBox.shrink();

    final content = item.isCategory
        ? _CategoryLabelContent(
            category: item.category!,
            diameter: d,
            previousPct: _prevPctById[item.id] ?? item.category!.percentage,
            t: t,
          )
        : _ParticipantLabelContent(
            participant: item.participant!,
            diameter: d,
            justSettled: item.justSettled,
            t: t,
          );

    return Positioned(
      key: ValueKey('lbl_${item.id}'),
      left: center.dx - d / 2,
      top: center.dy - d / 2,
      width: d,
      height: d,
      child: Semantics(
        button: true,
        label: item.semanticLabel,
        child: GestureDetector(
          key: item.key,
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressedId = item.id),
          onTapCancel: () => setState(() => _pressedId = null),
          onTapUp: (_) {
            setState(() => _pressedId = null);
            HapticFeedback.lightImpact();
            widget.onItemTap(item);
          },
          onLongPressStart: _reduceMotion
              ? null
              : (details) {
                  _morphCtrl.stop();
                  _morphCtrl.value = 1.0;
                  _syncPhysicsToTargets(snap: false);
                  final pointerInCanvas =
                      _canvasLocalFromGlobal(details.globalPosition) ?? center;
                  _dragGrabOffset = center - pointerInCanvas;
                  _lastDragPos = center;
                  _lastDragTime = DateTime.now();
                  _lastDragVelocity = Offset.zero;
                  setState(() {
                    _draggedId = item.id;
                    _pressedId = item.id;
                  });
                  _physics.startDrag(item.id);
                  HapticFeedback.selectionClick();
                  _startPhysicsTicker();
                },
          onLongPressMoveUpdate: _reduceMotion
              ? null
              : (details) {
                  if (_draggedId != item.id) return;
                  final pointerInCanvas =
                      _canvasLocalFromGlobal(details.globalPosition);
                  if (pointerInCanvas == null) return;
                  final now = DateTime.now();
                  final rawPos =
                      pointerInCanvas + (_dragGrabOffset ?? Offset.zero);
                  if (_lastDragPos != null && _lastDragTime != null) {
                    final dtMs = now.difference(_lastDragTime!).inMilliseconds;
                    if (dtMs > 0) {
                      _lastDragVelocity =
                          (rawPos - _lastDragPos!) * (1000.0 / dtMs);
                    }
                  }
                  _lastDragPos = rawPos;
                  _lastDragTime = now;
                  _physics.updateDrag(item.id, rawPos);
                  setState(() {});
                },
          onLongPressEnd: _reduceMotion
              ? null
              : (_) {
                  if (_draggedId == item.id) {
                    _physics.endDrag(
                      item.id,
                      releaseVelocity: _lastDragVelocity,
                    );
                    setState(() {
                      _draggedId = null;
                      _pressedId = null;
                    });
                    _startPhysicsTicker();
                  }
                },
          onLongPressCancel: _reduceMotion
              ? null
              : () {
                  _physics.cancelDrag();
                  setState(() {
                    _draggedId = null;
                    _pressedId = null;
                  });
                  _startPhysicsTicker();
                },
          child: Opacity(
            opacity: labelAlpha.clamp(0.0, 1.0),
            child: Padding(
              padding: EdgeInsets.all(math.max(5.0, d * 0.11)),
              child: Center(child: content),
            ),
          ),
        ),
      ),
    );
  }
}

class _RenderedSnapshot {
  const _RenderedSnapshot({
    required this.id,
    required this.center,
    required this.radius,
    required this.style,
    required this.opacity,
  });

  final String id;
  final Offset center;
  final double radius;
  final BubbleToneStyle style;
  final double opacity;
}

class _SurfaceDrawItem {
  const _SurfaceDrawItem({
    required this.center,
    required this.radius,
    required this.palette,
    required this.opacity,
    required this.isPressed,
    required this.rimIntensity,
  });

  final Offset center;
  final double radius;
  final BubbleToneStyle palette;
  final double opacity;
  final bool isPressed;
  final double rimIntensity;
}

class _MorphSurfaceLayerPainter extends CustomPainter {
  const _MorphSurfaceLayerPainter({required this.items});

  final List<_SurfaceDrawItem> items;

  @override
  void paint(Canvas canvas, Size size) {
    for (final item in items) {
      BubbleSurfacePainter.paintBubble(
        canvas: canvas,
        center: item.center,
        radius: item.radius,
        palette: item.palette,
        isPressed: item.isPressed,
        rimIntensity: item.rimIntensity,
        opacity: item.opacity,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MorphSurfaceLayerPainter oldDelegate) => true;
}

class _CategoryLabelContent extends StatelessWidget {
  const _CategoryLabelContent({
    required this.category,
    required this.diameter,
    required this.previousPct,
    required this.t,
  });

  final ExpenseCategoryBucket category;
  final double diameter;
  final int previousPct;
  final UdharThemeTokens t;

  @override
  Widget build(BuildContext context) {
    final iconSize = (diameter * 0.24).clamp(16.0, 34.0);
    final pctSize = (diameter * 0.175).clamp(12.0, 25.0);
    final labelSize = (diameter * 0.115).clamp(10.0, 16.0);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            iconForSharedCategory(category.name),
            size: iconSize,
            color: t.lightBlue,
          ),
          SizedBox(height: diameter < 92 ? 2 : 5),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: diameter * 0.80),
            child: Text(
              category.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: labelSize,
                fontWeight: FontWeight.w500,
                color: t.textPrimary,
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(height: 1),
          category.isLessThanOnePercent || reduce
              ? Text(
                  category.percentageLabel,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: pctSize,
                    fontWeight: FontWeight.w600,
                    color: t.textPrimary,
                    letterSpacing: -0.4,
                    height: 1.1,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                )
              : TweenAnimationBuilder<double>(
                  tween: Tween<double>(
                    begin: previousPct.toDouble(),
                    end: category.percentage.toDouble(),
                  ),
                  duration: const Duration(milliseconds: 380),
                  curve: Curves.easeOutCubic,
                  builder: (_, val, __) => Text(
                    '${val.round()}%',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: pctSize,
                      fontWeight: FontWeight.w600,
                      color: t.textPrimary,
                      letterSpacing: -0.4,
                      height: 1.1,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
        ],
      ),
    );
  }
}

class _ParticipantLabelContent extends StatelessWidget {
  const _ParticipantLabelContent({
    required this.participant,
    required this.diameter,
    required this.justSettled,
    required this.t,
  });

  final WorkspaceParticipantSummary participant;
  final double diameter;
  final bool justSettled;
  final UdharThemeTokens t;

  @override
  Widget build(BuildContext context) {
    final accent = switch (participant.standing) {
      ParticipantStandingKind.positive => t.receivable,
      ParticipantStandingKind.negative => t.payable,
      ParticipantStandingKind.settled => t.success,
    };
    final badgeBg = switch (participant.standing) {
      ParticipantStandingKind.positive =>
        const Color(0xFF28557E).withValues(alpha: 0.78),
      ParticipantStandingKind.negative =>
        const Color(0xFF5D3338).withValues(alpha: 0.80),
      ParticipantStandingKind.settled =>
        const Color(0xFF2B514B).withValues(alpha: 0.78),
    };
    final avatarSize = (diameter * 0.25).clamp(24.0, 44.0);
    final nameSize = (diameter * 0.115).clamp(11.0, 16.0);
    final statusSize = (diameter * 0.088).clamp(9.5, 12.5);
    final amountSize = (diameter * 0.128).clamp(11.5, 18.0);

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: avatarSize,
            height: avatarSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: badgeBg,
              shape: BoxShape.circle,
            ),
            child: Text(
              avatarInitials(participant.avatarSourceName),
              style: TextStyle(
                fontSize: avatarSize * 0.42,
                fontWeight: FontWeight.w600,
                color: t.textPrimary,
              ),
            ),
          ),
          SizedBox(height: diameter < 110 ? 3 : 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: diameter * 0.80),
            child: Text(
              participant.isUnnamedPlaceholder
                  ? '${participant.displayName}*'
                  : participant.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: nameSize,
                fontWeight: FontWeight.w500,
                color: t.textPrimary,
                height: 1.12,
              ),
            ),
          ),
          const SizedBox(height: 2),
          if (participant.standing == ParticipantStandingKind.settled)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedSettlementCheck(
                  color: accent,
                  size: statusSize + 3,
                  animate: justSettled,
                ),
                const SizedBox(width: 3),
                Text(
                  'Settled',
                  style: TextStyle(
                    fontSize: statusSize + 0.5,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              ],
            )
          else ...[
            Text(
              participant.statusLabel,
              maxLines: 1,
              style: TextStyle(
                fontSize: statusSize,
                color: t.textSecondary,
                height: 1.1,
              ),
            ),
            const SizedBox(height: 1),
            AnimatedMoneyText(
              money: participant.displayAmount,
              animateFromZeroOnMount: false,
              duration: const Duration(milliseconds: 400),
              style: TextStyle(
                fontSize: amountSize,
                fontWeight: FontWeight.w600,
                color: accent,
                height: 1.12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Helper mapping [ExpenseCategoryBucket] & [WorkspaceParticipantSummary] to
/// [MorphBubbleItem] lists for [MorphingBubbleCanvas].
List<MorphBubbleItem> buildExpenseMorphItems(
  List<ExpenseCategoryBucket> categories,
) =>
    categories
        .map(
          (c) => MorphBubbleItem(
            id: c.id,
            value: c.totalAmount.paisa,
            weightFloor: 0.35,
            style: BubbleToneStyle.blue,
            semanticLabel:
                '${c.name}, ${c.percentageLabel} of monthly expenses, ${c.totalAmount.formatted}',
            key: SharedWorkspaceKeys.expenseBubble(c.id),
            isCategory: true,
            category: c,
          ),
        )
        .toList();

List<MorphBubbleItem> buildParticipantMorphItems(
  List<WorkspaceParticipantSummary> participants, {
  Set<String> newlySettledIds = const {},
}) =>
    participants
        .map(
          (p) => MorphBubbleItem(
            id: p.personId,
            value: p.netBalance.paisa.abs(),
            weightFloor: p.standing == ParticipantStandingKind.settled
                ? 0.56
                : 0.64,
            style: switch (p.standing) {
              ParticipantStandingKind.positive => BubbleToneStyle.blue,
              ParticipantStandingKind.negative => BubbleToneStyle.coral,
              ParticipantStandingKind.settled => BubbleToneStyle.teal,
            },
            semanticLabel: p.standing == ParticipantStandingKind.settled
                ? '${p.displayName}, Settled'
                : '${p.displayName}, ${p.statusLabel} ${p.displayAmount.formatted}',
            key: SharedWorkspaceKeys.roommateBubble(p.personId),
            isCategory: false,
            participant: p,
            justSettled: newlySettledIds.contains(p.personId),
          ),
        )
        .toList();

/// Kept for convenience & backwards compatibility where callers import `Money`.
String formatAnimatedMoney(Money m) => m.formatted;
