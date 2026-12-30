import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../features/shared_expenses/shared_workspace_dashboard_calculator.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import '../home/shared_ui.dart';
import 'bubble_layout_engine.dart';
import 'bubble_surface_painter.dart';
import 'shared_workspace_keys.dart';

/// Maps normalized category names to clean Material outlined icons matching
/// the Phase 8E reference mockups.
IconData iconForSharedCategory(String name) {
  final lower = name.trim().toLowerCase();
  if (lower.contains('rent') || lower.contains('housing')) {
    return Icons.home_outlined;
  }
  if (lower.contains('grocer')) return Icons.shopping_cart_outlined;
  if (lower.contains('electric') || lower.contains('power')) {
    return Icons.bolt_rounded;
  }
  if (lower.contains('food') || lower.contains('dining')) {
    return Icons.ramen_dining_outlined;
  }
  if (lower.contains('internet') || lower.contains('wifi')) {
    return Icons.wifi_rounded;
  }
  if (lower.contains('water')) return Icons.water_drop_outlined;
  if (lower.contains('gas')) return Icons.local_fire_department_outlined;
  if (lower.contains('clean')) return Icons.cleaning_services_outlined;
  if (lower.contains('transport') || lower.contains('fuel')) {
    return Icons.directions_car_outlined;
  }
  if (lower.contains('maintenance') || lower.contains('repair')) {
    return Icons.build_outlined;
  }
  if (lower.contains('others')) return Icons.apps_rounded;
  return Icons.receipt_long_outlined;
}

/// Interactive pressable circular glass bubble with subtle scale feedback
/// and optional light haptic feedback.
class _GlassBubble extends StatefulWidget {
  const _GlassBubble({
    super.key,
    required this.tone,
    required this.semanticLabel,
    required this.onTap,
    required this.diameter,
    required this.child,
  });

  final BubbleVisualTone tone;
  final String semanticLabel;
  final VoidCallback onTap;
  final double diameter;
  final Widget child;

  @override
  State<_GlassBubble> createState() => _GlassBubbleState();
}

class _GlassBubbleState extends State<_GlassBubble> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) {
          setState(() => _pressed = false);
          HapticFeedback.lightImpact();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _pressed ? 0.94 : 1.0,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 130),
          curve: Curves.easeOutCubic,
          child: SizedBox(
            width: widget.diameter,
            height: widget.diameter,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: BubbleSurfacePainter(
                  tone: widget.tone,
                  isPressed: _pressed,
                ),
                child: Padding(
                  padding: EdgeInsets.all(math.max(6.0, widget.diameter * 0.11)),
                  child: Center(child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Animated, deterministic category bubble visualization for the Expenses tab.
class ExpenseBubbleChart extends StatelessWidget {
  const ExpenseBubbleChart({
    super.key,
    required this.categories,
    required this.onCategoryTap,
    this.height = 350,
    this.animateEntrance = true,
  });

  final List<ExpenseCategoryBucket> categories;
  final ValueChanged<ExpenseCategoryBucket> onCategoryTap;
  final double height;
  final bool animateEntrance;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, height);
        final nodes = categories
            .map(
              (c) => BubbleNodeInput(
                id: c.id,
                value: c.totalAmount.paisa,
                weightFloor: 0.34,
              ),
            )
            .toList();
        final placements = BubbleLayoutEngine.layout(
          nodes: nodes,
          size: size,
          gap: 12,
          padding: 4,
          minRadius: math.max(36, 36 * math.min(1.15, textScale)),
          maxRadiusFactor: 0.31,
        );
        final byId = {for (final p in placements) p.id: p};

        return SizedBox(
          width: size.width,
          height: size.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Subtle ambient midnight-blue glow behind the cluster (no box).
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0.0, 0.05),
                        radius: 0.65,
                        colors: [
                          const Color(0xFF1A436B).withValues(alpha: 0.24),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              for (var i = 0; i < categories.length; i++)
                Builder(builder: (context) {
                  final cat = categories[i];
                  final pl = byId[cat.id]!;
                  final d = pl.radius * 2;
                  final iconSize = (d * 0.24).clamp(16.0, 34.0);
                  final pctSize = (d * 0.175).clamp(12.0, 25.0);
                  final labelSize = (d * 0.115).clamp(10.0, 16.0);

                  final bubble = _GlassBubble(
                    key: SharedWorkspaceKeys.expenseBubble(cat.id),
                    tone: BubbleVisualTone.blue,
                    diameter: d,
                    semanticLabel:
                        '${cat.name}, ${cat.percentageLabel} of monthly expenses, ${cat.totalAmount.formatted}',
                    onTap: () => onCategoryTap(cat),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            iconForSharedCategory(cat.name),
                            size: iconSize,
                            color: t.lightBlue,
                          ),
                          SizedBox(height: d < 92 ? 2 : 5),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: d * 0.80),
                            child: Text(
                              cat.name,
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
                          Text(
                            cat.percentageLabel,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: pctSize,
                              fontWeight: FontWeight.w600,
                              color: t.textPrimary,
                              letterSpacing: -0.4,
                              height: 1.1,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );

                  return AnimatedPositioned(
                    key: ValueKey('pos_${cat.id}'),
                    duration:
                        reduceMotion ? Duration.zero : AppDurations.section,
                    curve: AppCurves.enter,
                    left: pl.center.dx - pl.radius,
                    top: pl.center.dy - pl.radius,
                    width: d,
                    height: d,
                    child: (animateEntrance && !reduceMotion)
                        ? StaggeredEntrance(
                            baseDelay: Duration(milliseconds: 35 * i),
                            duration: const Duration(milliseconds: 380),
                            slideOffset: const Offset(0, 10),
                            child: bubble,
                          )
                        : bubble,
                  );
                }),
            ],
          ),
        );
      },
    );
  }
}

/// Animated, deterministic participant balance bubble visualization for the
/// Roommates tab.
class ParticipantBubbleChart extends StatelessWidget {
  const ParticipantBubbleChart({
    super.key,
    required this.participants,
    required this.onParticipantTap,
    this.height = 350,
    this.animateEntrance = true,
  });

  final List<WorkspaceParticipantSummary> participants;
  final ValueChanged<WorkspaceParticipantSummary> onParticipantTap;
  final double height;
  final bool animateEntrance;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, height);
        final nodes = participants
            .map(
              (p) => BubbleNodeInput(
                id: p.personId,
                value: p.netBalance.paisa.abs(),
                weightFloor: p.standing == ParticipantStandingKind.settled
                    ? 0.56
                    : 0.62,
              ),
            )
            .toList();
        final placements = BubbleLayoutEngine.layout(
          nodes: nodes,
          size: size,
          gap: 12,
          padding: 4,
          minRadius: 48,
          maxRadiusFactor: 0.30,
        );
        final byId = {for (final p in placements) p.id: p};

        return SizedBox(
          width: size.width,
          height: size.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0.0, 0.02),
                        radius: 0.66,
                        colors: [
                          const Color(0xFF1A436B).withValues(alpha: 0.22),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              for (var i = 0; i < participants.length; i++)
                Builder(builder: (context) {
                  final p = participants[i];
                  final pl = byId[p.personId]!;
                  final d = pl.radius * 2;
                  final tone = switch (p.standing) {
                    ParticipantStandingKind.positive => BubbleVisualTone.blue,
                    ParticipantStandingKind.negative => BubbleVisualTone.coral,
                    ParticipantStandingKind.settled => BubbleVisualTone.teal,
                  };
                  final accent = switch (p.standing) {
                    ParticipantStandingKind.positive => t.receivable,
                    ParticipantStandingKind.negative => t.payable,
                    ParticipantStandingKind.settled => t.success,
                  };
                  final badgeBg = switch (p.standing) {
                    ParticipantStandingKind.positive =>
                      const Color(0xFF28557E).withValues(alpha: 0.72),
                    ParticipantStandingKind.negative =>
                      const Color(0xFF5D3338).withValues(alpha: 0.75),
                    ParticipantStandingKind.settled =>
                      const Color(0xFF2B514B).withValues(alpha: 0.72),
                  };

                  final avatarSize = (d * 0.25).clamp(24.0, 44.0);
                  final nameSize = (d * 0.115).clamp(11.0, 16.0);
                  final statusSize = (d * 0.088).clamp(9.5, 12.5);
                  final amountSize = (d * 0.128).clamp(11.5, 18.0);
                  final sem = p.standing == ParticipantStandingKind.settled
                      ? '${p.displayName}, Settled'
                      : '${p.displayName}, ${p.statusLabel} ${p.displayAmount.formatted}';

                  final bubble = _GlassBubble(
                    key: SharedWorkspaceKeys.roommateBubble(p.personId),
                    tone: tone,
                    diameter: d,
                    semanticLabel: sem,
                    onTap: () => onParticipantTap(p),
                    child: FittedBox(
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
                              avatarInitials(p.avatarSourceName),
                              style: TextStyle(
                                fontSize: avatarSize * 0.42,
                                fontWeight: FontWeight.w600,
                                color: t.textPrimary,
                              ),
                            ),
                          ),
                          SizedBox(height: d < 110 ? 3 : 6),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: d * 0.80),
                            child: Text(
                              p.isUnnamedPlaceholder
                                  ? '${p.displayName}*'
                                  : p.displayName,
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
                          if (p.standing == ParticipantStandingKind.settled)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.check_rounded,
                                  size: statusSize + 2,
                                  color: accent,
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
                              p.statusLabel,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: statusSize,
                                color: t.textSecondary,
                                height: 1.1,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              p.displayAmount.formatted,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: amountSize,
                                fontWeight: FontWeight.w600,
                                color: accent,
                                height: 1.12,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );

                  return AnimatedPositioned(
                    key: ValueKey('rpos_${p.personId}'),
                    duration:
                        reduceMotion ? Duration.zero : AppDurations.section,
                    curve: AppCurves.enter,
                    left: pl.center.dx - pl.radius,
                    top: pl.center.dy - pl.radius,
                    width: d,
                    height: d,
                    child: (animateEntrance && !reduceMotion)
                        ? StaggeredEntrance(
                            baseDelay: Duration(milliseconds: 45 * i),
                            duration: const Duration(milliseconds: 400),
                            slideOffset: const Offset(0, 10),
                            child: bubble,
                          )
                        : bubble,
                  );
                }),
            ],
          ),
        );
      },
    );
  }
}

/// Accessible list-view alternative for dense participant groups (> 8) or
/// users who prefer linear reading / enlarged text scale.
class ParticipantBalanceListView extends StatelessWidget {
  const ParticipantBalanceListView({
    super.key,
    required this.participants,
    required this.onParticipantTap,
  });

  final List<WorkspaceParticipantSummary> participants;
  final ValueChanged<WorkspaceParticipantSummary> onParticipantTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final stackAmount =
        MediaQuery.textScalerOf(context).scale(1.0) >= 1.5 ||
            MediaQuery.sizeOf(context).width < 340;
    return Material(
      color: t.cardBackground,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: t.borderSubtle),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: participants.length,
        separatorBuilder: (_, __) => Divider(height: 1, color: t.borderSubtle),
        itemBuilder: (_, idx) {
          final p = participants[idx];
          final accent = switch (p.standing) {
            ParticipantStandingKind.positive => t.receivable,
            ParticipantStandingKind.negative => t.payable,
            ParticipantStandingKind.settled => t.success,
          };
          final trailing = p.standing == ParticipantStandingKind.settled
              ? Icon(
                  Icons.check_circle_outline_rounded,
                  size: 18,
                  color: accent,
                )
              : Text(
                  p.displayAmount.formatted,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: accent,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                );
          return InkWell(
            key: SharedWorkspaceKeys.roommateBubble(p.personId),
            onTap: () => onParticipantTap(p),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                crossAxisAlignment: stackAmount
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: accent.withValues(alpha: 0.16),
                    child: Text(
                      avatarInitials(p.avatarSourceName),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          p.isUnnamedPlaceholder
                              ? '${p.displayName} (unnamed)'
                              : p.displayName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: p.isUnnamedPlaceholder
                                ? t.warning
                                : t.textPrimary,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          p.statusLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: t.textMuted),
                        ),
                        if (stackAmount) ...[
                          const SizedBox(height: 4),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: trailing,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!stackAmount) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      flex: 0,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: trailing,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Accessible list-view alternative for dense expense categories.
class ExpenseCategoryListView extends StatelessWidget {
  const ExpenseCategoryListView({
    super.key,
    required this.categories,
    required this.onCategoryTap,
  });

  final List<ExpenseCategoryBucket> categories;
  final ValueChanged<ExpenseCategoryBucket> onCategoryTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final stackAmount =
        MediaQuery.textScalerOf(context).scale(1.0) >= 1.5 ||
            MediaQuery.sizeOf(context).width < 340;
    return Material(
      color: t.cardBackground,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: t.borderSubtle),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: categories.length,
        separatorBuilder: (_, __) => Divider(height: 1, color: t.borderSubtle),
        itemBuilder: (_, idx) {
          final c = categories[idx];
          final amount = Text(
            c.totalAmount.formatted,
            maxLines: 1,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: t.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );
          return InkWell(
            key: SharedWorkspaceKeys.expenseBubble(c.id),
            onTap: () => onCategoryTap(c),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                crossAxisAlignment: stackAmount
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: t.interactiveBlue.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      iconForSharedCategory(c.name),
                      size: 18,
                      color: t.lightBlue,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          c.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: t.textPrimary,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${c.percentageLabel} · ${c.expenses.length} ${c.expenses.length == 1 ? 'expense' : 'expenses'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: t.textMuted),
                        ),
                        if (stackAmount) ...[
                          const SizedBox(height: 4),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: amount,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!stackAmount) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      flex: 0,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: amount,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
