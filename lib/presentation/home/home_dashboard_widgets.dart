import 'package:flutter/material.dart';
import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/sync_websocket_client.dart';
import '../../core/workspaces/active_workspace_controller.dart';
import '../../features/reminders/reminder_model.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import '../widgets/sync_status_indicator.dart';
import 'shared_ui.dart';

/// Compact, refined Home header.
///
/// Displays:
/// - Single-line time-aware greeting + preferred display name when available
///   (e.g. `Good evening, Umair`), with natural fallback when signed out.
/// - Discreet inline workspace selector + discreet inline sync status.
/// - Clean circular profile avatar (42dp) opening profile/account/settings.
class HomeHeader extends StatelessWidget {
  const HomeHeader({
    super.key,
    required this.displayName,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.onWorkspaceChanged,
    required this.syncEngine,
    required this.isAuthenticated,
    required this.activeWorkspaceId,
    required this.onAvatarTap,
    this.isSigningIn = false,
    this.workspaceController,
    this.wsClient,
    this.now,
    this.horizontalPadding = 20,
  });

  final String? displayName;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final ValueChanged<String> onWorkspaceChanged;
  final SyncEngine syncEngine;
  final bool isAuthenticated;
  final String activeWorkspaceId;
  final VoidCallback onAvatarTap;
  final bool isSigningIn;
  final ActiveWorkspaceController? workspaceController;
  final SyncWebSocketClient? wsClient;
  final DateTime? now;
  final double horizontalPadding;

  static String greetingForHour(int hour) {
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final greeting = greetingForHour((now ?? DateTime.now()).hour);
    final cleanName = displayName?.trim() ?? '';
    final hasName = cleanName.isNotEmpty;
    final firstName = hasName ? cleanName.split(RegExp(r'\s+')).first : '';
    final headline = hasName ? '$greeting, $firstName' : greeting;
    final names = <String>['All workspaces', ...workspaces.map((w) => w.name)];
    final selectedWs = names.contains(activeWorkspaceName)
        ? activeWorkspaceName
        : 'All workspaces';
    final initial = hasName ? avatarInitials(cleanName) : 'U';

    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 10, horizontalPadding, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                    color: t.textPrimary,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PopupMenuButton<String>(
                      tooltip: 'Switch workspace',
                      initialValue: selectedWs,
                      onSelected: onWorkspaceChanged,
                      color: t.elevatedSurface,
                      offset: const Offset(0, 26),
                      itemBuilder: (ctx) => names.map((name) {
                        final active = name == selectedWs;
                        return PopupMenuItem<String>(
                          value: name,
                          child: Row(
                            children: [
                              Icon(
                                active
                                    ? Icons.check_rounded
                                    : Icons.layers_outlined,
                                size: 16,
                                color: active ? t.primaryBlue : t.textMuted,
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  name,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: active
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: active
                                        ? t.textPrimary
                                        : t.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 140),
                              child: Text(
                                selectedWs,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: t.textSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: t.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                    SyncStatusIndicator(
                      syncEngine: syncEngine,
                      isAuthenticated: isAuthenticated,
                      isSigningIn: isSigningIn,
                      workspaceController: workspaceController,
                      wsClient: wsClient,
                      activeWorkspaceId: activeWorkspaceId,
                      compact: true,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            button: true,
            label: isAuthenticated
                ? 'Open profile and account settings'
                : 'Sign in or open account settings',
            child: PressableScale(
              onTap: onAvatarTap,
              pressedScale: 0.94,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isAuthenticated
                      ? t.interactiveBlue.withValues(alpha: 0.18)
                      : t.elevatedSurface,
                  border: Border.all(
                    color: isAuthenticated
                        ? t.primaryBlue.withValues(alpha: 0.40)
                        : t.borderStandard,
                    width: 1,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  initial,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isAuthenticated ? t.lightBlue : t.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Signature Midnight-Blue financial balance overview card with layered
/// atmospheric depth (`LinearGradient` + subtle `RadialGradient` light bloom)
/// and restrained edge lighting — zero solid offset drop shadow.
class FinancialOverviewCard extends StatelessWidget {
  const FinancialOverviewCard({
    super.key,
    required this.receivablePaisa,
    required this.payablePaisa,
    required this.concealed,
    required this.onTogglePrivacy,
    this.initialNetPaisa,
    this.initialReceivePaisa,
    this.initialPayPaisa,
    this.onReceiveTap,
    this.onPayTap,
  });

  final int receivablePaisa;
  final int payablePaisa;
  final bool concealed;
  final VoidCallback onTogglePrivacy;
  final int? initialNetPaisa;
  final int? initialReceivePaisa;
  final int? initialPayPaisa;
  final VoidCallback? onReceiveTap;
  final VoidCallback? onPayTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final netPaisa = receivablePaisa - payablePaisa;
    final netMoney = Money.fromPaisa(netPaisa);
    final receiveMoney = Money.fromPaisa(receivablePaisa);
    final payMoney = Money.fromPaisa(payablePaisa);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 310;
        final stackSecondary =
            constraints.maxWidth < 270 || textScale >= 1.35;

        return ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF0A1420),
                  Color(0xFF102438),
                  Color(0xFF183854),
                  Color(0xFF285680),
                ],
                stops: [0.0, 0.35, 0.70, 1.0],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.14),
                width: 0.85,
              ),
            ),
            child: Stack(
              children: [
                // Subtle atmospheric lower-center icy-blue radial bloom.
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0.15, 1.15),
                        radius: 1.05,
                        colors: [
                          const Color(0xFF5FA8F0).withValues(alpha: 0.42),
                          const Color(0xFF2E6DA8).withValues(alpha: 0.14),
                          Colors.transparent,
                        ],
                        stops: const [0.0, 0.48, 1.0],
                      ),
                    ),
                  ),
                ),
                // Delicate top edge ambient highlight.
                Positioned(
                  left: 24,
                  right: 24,
                  top: 0,
                  child: Container(
                    height: 0.9,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.transparent,
                          Colors.white.withValues(alpha: 0.28),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 18 : 22,
                    vertical: compact ? 18 : 22,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Label + privacy eye toggle
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              'Net balance',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withValues(alpha: 0.78),
                                letterSpacing: 0.1,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Semantics(
                            button: true,
                            label: concealed ? 'Show balances' : 'Hide balances',
                            child: InkWell(
                              onTap: onTogglePrivacy,
                              borderRadius: BorderRadius.circular(18),
                              child: Padding(
                                padding: const EdgeInsets.all(5),
                                child: Icon(
                                  concealed
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 17,
                                  color: Colors.white.withValues(alpha: 0.72),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      // Primary authoritative net balance figure
                      _SplitFormattedMoney(
                        money: netMoney,
                        initialPaisa: initialNetPaisa,
                        concealed: concealed,
                        baseFontSize: compact ? 34 : 42,
                      ),
                      SizedBox(height: compact ? 16 : 20),
                      Container(
                        height: 0.8,
                        width: double.infinity,
                        color: Colors.white.withValues(alpha: 0.13),
                      ),
                      SizedBox(height: compact ? 12 : 14),
                      if (stackSecondary)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _SecondaryBalanceItem(
                              label: "You'll receive",
                              money: receiveMoney,
                              initialPaisa: initialReceivePaisa,
                              icon: Icons.south_west_rounded,
                              accentColor: t.receivable,
                              concealed: concealed,
                              onTap: onReceiveTap,
                            ),
                            const SizedBox(height: 10),
                            _SecondaryBalanceItem(
                              label: "You'll pay",
                              money: payMoney,
                              initialPaisa: initialPayPaisa,
                              icon: Icons.north_east_rounded,
                              accentColor: t.payable,
                              concealed: concealed,
                              onTap: onPayTap,
                            ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: _SecondaryBalanceItem(
                                label: "You'll receive",
                                money: receiveMoney,
                                initialPaisa: initialReceivePaisa,
                                icon: Icons.south_west_rounded,
                                accentColor: t.receivable,
                                concealed: concealed,
                                onTap: onReceiveTap,
                              ),
                            ),
                            Container(
                              width: 0.8,
                              height: 34,
                              margin: const EdgeInsets.symmetric(horizontal: 14),
                              color: Colors.white.withValues(alpha: 0.13),
                            ),
                            Expanded(
                              child: _SecondaryBalanceItem(
                                label: "You'll pay",
                                money: payMoney,
                                initialPaisa: initialPayPaisa,
                                icon: Icons.north_east_rounded,
                                accentColor: t.payable,
                                concealed: concealed,
                                onTap: onPayTap,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SplitFormattedMoney extends StatelessWidget {
  const _SplitFormattedMoney({
    required this.money,
    required this.concealed,
    required this.baseFontSize,
    this.initialPaisa,
  });

  final Money money;
  final int? initialPaisa;
  final bool concealed;
  final double baseFontSize;

  @override
  Widget build(BuildContext context) {
    if (concealed) {
      return Semantics(
        label: 'Amount hidden',
        excludeSemantics: true,
        child: Text(
          'Rs ••••••',
          style: TextStyle(
            fontSize: baseFontSize,
            fontWeight: FontWeight.w300,
            letterSpacing: 1.5,
            color: Colors.white,
            fontFeatures: const [FontFeature.tabularFigures()],
            height: 1.08,
          ),
        ),
      );
    }

    // Keep negative sign locked to the authoritative sign if animating from 0
    // so a negative balance never briefly flashes as positive.
    final authoritativeNegative = money.paisa < 0;

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: AnimatedMoneyText(
        money: money,
        initialPaisa: initialPaisa,
        animateFromZeroOnMount: initialPaisa == null,
        concealed: false,
        style: TextStyle(
          fontSize: baseFontSize,
          fontWeight: FontWeight.w300,
          letterSpacing: -1.4,
          color: Colors.white,
          fontFeatures: const [FontFeature.tabularFigures()],
          height: 1.08,
        ),
        builder: (context, displayMoney, style) {
          final isNeg = displayMoney.paisa < 0 ||
              (displayMoney.paisa == 0 && authoritativeNegative);
          final absStr = Money.fromPaisa(displayMoney.paisa.abs()).formatted;
          final numStr =
              absStr.startsWith('Rs ') ? absStr.substring(3) : absStr;
          final dIdx = numStr.lastIndexOf('.');
          final w = dIdx >= 0 ? numStr.substring(0, dIdx) : numStr;
          final f = dIdx >= 0 ? numStr.substring(dIdx) : '';

          return Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: isNeg ? '−Rs ' : 'Rs ',
                  style: style.copyWith(
                    fontSize: baseFontSize * 0.44,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.0,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
                TextSpan(text: w, style: style),
                if (f.isNotEmpty)
                  TextSpan(
                    text: f,
                    style: style.copyWith(
                      fontSize: baseFontSize * 0.48,
                      fontWeight: FontWeight.w300,
                      letterSpacing: -0.3,
                      color: Colors.white.withValues(alpha: 0.62),
                    ),
                  ),
              ],
            ),
            maxLines: 1,
            softWrap: false,
          );
        },
      ),
    );
  }
}

class _SecondaryBalanceItem extends StatelessWidget {
  const _SecondaryBalanceItem({
    required this.label,
    required this.money,
    required this.icon,
    required this.accentColor,
    required this.concealed,
    this.initialPaisa,
    this.onTap,
  });

  final String label;
  final Money money;
  final int? initialPaisa;
  final IconData icon;
  final Color accentColor;
  final bool concealed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13.5, color: accentColor),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  color: Colors.white.withValues(alpha: 0.78),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: AnimatedMoneyText(
            money: money,
            initialPaisa: initialPaisa,
            animateFromZeroOnMount: initialPaisa == null,
            concealed: concealed,
            style: const TextStyle(
              fontSize: 17.5,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.3,
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );

    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: content,
      ),
    );
  }
}

/// Exactly four primary circular quick actions: Gave, Received, Split bill, Reminders.
/// Keeps all four in a single row even at `320dp` width at default text scale.
class HomeQuickActionsRow extends StatelessWidget {
  const HomeQuickActionsRow({
    super.key,
    required this.onGave,
    required this.onReceived,
    required this.onSplitBill,
    required this.onReminders,
    this.skipEntranceAnimation = false,
  });

  final VoidCallback onGave;
  final VoidCallback onReceived;
  final VoidCallback onSplitBill;
  final VoidCallback onReminders;
  final bool skipEntranceAnimation;

  @override
  Widget build(BuildContext context) {
    final actions = [
      (icon: Icons.north_east_rounded, label: 'Gave', onTap: onGave),
      (icon: Icons.south_west_rounded, label: 'Received', onTap: onReceived),
      (icon: Icons.call_split_rounded, label: 'Split bill', onTap: onSplitBill),
      (
        icon: Icons.notifications_none_rounded,
        label: 'Reminders',
        onTap: onReminders,
      ),
    ];

    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wrapToTwoByTwo = textScale >= 1.35 || constraints.maxWidth < 250;
        final circleSize = constraints.maxWidth < 310 ? 48.0 : 52.0;

        if (wrapToTwoByTwo) {
          final tileWidth = (constraints.maxWidth - 12) / 2;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceEvenly,
            children: List.generate(actions.length, (i) {
              final a = actions[i];
              return SizedBox(
                width: tileWidth,
                child: _QuickActionCircle(
                  icon: a.icon,
                  label: a.label,
                  circleSize: circleSize,
                  onTap: a.onTap,
                  staggerIndex: i,
                  skipEntrance: skipEntranceAnimation,
                ),
              );
            }),
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: List.generate(actions.length, (i) {
            final a = actions[i];
            return Expanded(
              child: _QuickActionCircle(
                icon: a.icon,
                label: a.label,
                circleSize: circleSize,
                onTap: a.onTap,
                staggerIndex: i,
                skipEntrance: skipEntranceAnimation,
              ),
            );
          }),
        );
      },
    );
  }
}

class _QuickActionCircle extends StatelessWidget {
  const _QuickActionCircle({
    required this.icon,
    required this.label,
    required this.circleSize,
    required this.onTap,
    required this.staggerIndex,
    required this.skipEntrance,
  });

  final IconData icon;
  final String label;
  final double circleSize;
  final VoidCallback onTap;
  final int staggerIndex;
  final bool skipEntrance;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final inner = PressableScale(
      onTap: onTap,
      pressedScale: 0.94,
      child: Semantics(
        button: true,
        label: label,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: circleSize,
              height: circleSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: t.elevatedSurface.withValues(alpha: 0.92),
                border: Border.all(color: t.borderStandard, width: 0.9),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 21, color: t.lightBlue),
            ),
            const SizedBox(height: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: t.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
    if (skipEntrance) return inner;
    return StaggeredEntrance(
      baseDelay: Duration(milliseconds: 160 + (staggerIndex * 35)),
      duration: const Duration(milliseconds: 280),
      slideOffset: const Offset(0, 8),
      child: inner,
    );
  }
}

/// Cohesive Recent Activity list (up to 5 latest transactions, hairline
/// dividers, 2-letter initials via shared [TransactionActivityRow]).
class RecentActivitySection extends StatelessWidget {
  const RecentActivitySection({
    super.key,
    required this.transactions,
    required this.people,
    required this.concealed,
    required this.onViewAll,
    required this.onTransactionTap,
    required this.onEmptyRecordTap,
    this.skipEntranceAnimation = false,
  });

  final List<LedgerTransaction> transactions;
  final List<Person> people;
  final bool concealed;
  final VoidCallback onViewAll;
  final ValueChanged<LedgerTransaction> onTransactionTap;
  final VoidCallback onEmptyRecordTap;
  final bool skipEntranceAnimation;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final sorted = List<LedgerTransaction>.from(transactions)
      ..sort((a, b) => b.date.compareTo(a.date));
    final latest = sorted.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Recent activity',
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                  color: t.textPrimary,
                ),
              ),
            ),
            TextButton(
              onPressed: onViewAll,
              style: TextButton.styleFrom(
                foregroundColor: t.primaryBlue,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              ),
              child: const Text(
                'View all',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (latest.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            decoration: BoxDecoration(
              color: t.cardBackground,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: t.borderSubtle, width: 0.8),
            ),
            child: Column(
              children: [
                Text(
                  'No transactions yet',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: t.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: onEmptyRecordTap,
                  icon: Icon(Icons.add_rounded, size: 17, color: t.primaryBlue),
                  label: Text(
                    'Record money',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: t.primaryBlue,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: t.cardBackground,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: t.borderSubtle, width: 0.8),
            ),
            child: Column(
              children: List.generate(latest.length, (i) {
                final tx = latest[i];
                final isLast = i == latest.length - 1;
                final row = Column(
                  children: [
                    TransactionActivityRow(
                      transaction: tx,
                      people: people,
                      concealed: concealed,
                      onTap: () => onTransactionTap(tx),
                    ),
                    if (!isLast)
                      Divider(
                        height: 1,
                        indent: 68,
                        endIndent: 16,
                        color: t.borderSubtle,
                      ),
                  ],
                );
                if (skipEntranceAnimation) return row;
                return StaggeredEntrance(
                  baseDelay: Duration(milliseconds: 220 + (i * 35)),
                  duration: const Duration(milliseconds: 280),
                  slideOffset: const Offset(0, 8),
                  child: row,
                );
              }),
            ),
          ),
      ],
    );
  }
}

/// Conditional Upcoming Payments section (max 3 items, overdue first).
/// Uses a clean navigation chevron instead of repetitive `"View reminder"` text.
class UpcomingPaymentsSection extends StatelessWidget {
  const UpcomingPaymentsSection({
    super.key,
    required this.reminders,
    required this.concealed,
    required this.onViewAll,
    required this.onViewReminder,
    this.now,
  });

  final List<ScheduledReminder> reminders;
  final bool concealed;
  final VoidCallback onViewAll;
  final ValueChanged<ScheduledReminder> onViewReminder;
  final DateTime? now;

  static String relativeDueLabel(DateTime scheduledDate, DateTime reference) {
    final today = DateTime(reference.year, reference.month, reference.day);
    final dueDay = DateTime(
      scheduledDate.year,
      scheduledDate.month,
      scheduledDate.day,
    );
    final diffDays = dueDay.difference(today).inDays;
    if (diffDays < 0) {
      final overdue = -diffDays;
      return overdue == 1 ? '1 day overdue' : '$overdue days overdue';
    }
    if (diffDays == 0) return 'Due today';
    if (diffDays == 1) return 'Due tomorrow';
    return 'Due in $diffDays days';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final ref = now ?? DateTime.now();
    final active = reminders
        .where((r) => r.status == ReminderStatus.scheduled)
        .toList()
      ..sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));
    if (active.isEmpty) return const SizedBox.shrink();

    final visible = active.take(3).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Upcoming payments',
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                  color: t.textPrimary,
                ),
              ),
            ),
            TextButton(
              onPressed: onViewAll,
              style: TextButton.styleFrom(
                foregroundColor: t.primaryBlue,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              ),
              child: const Text(
                'View all',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: t.cardBackground,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: t.borderSubtle, width: 0.8),
          ),
          child: Column(
            children: List.generate(visible.length, (i) {
              final rem = visible[i];
              final isLast = i == visible.length - 1;
              final dueText = relativeDueLabel(rem.scheduledDate, ref);
              final isOverdue =
                  DateTime(rem.scheduledDate.year, rem.scheduledDate.month,
                          rem.scheduledDate.day)
                      .isBefore(DateTime(ref.year, ref.month, ref.day));
              final isDueToday = dueText == 'Due today';

              return Column(
                children: [
                  Semantics(
                    button: true,
                    label:
                        '${rem.recipientName}, ${concealed ? 'amount hidden' : rem.amount.formatted}, $dueText. View reminder.',
                    child: InkWell(
                      onTap: () => onViewReminder(rem),
                      borderRadius: BorderRadius.circular(18),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 13,
                        ),
                        child: LayoutBuilder(
                          builder: (context, rowConstraints) {
                            final textScale =
                                MediaQuery.textScalerOf(context).scale(1.0);
                            final stackRight = rowConstraints.maxWidth < 250 ||
                                textScale >= 1.4;
                            final dot = Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isOverdue
                                    ? t.payable
                                    : isDueToday
                                        ? t.warning
                                        : t.primaryBlue,
                              ),
                            );
                            final amountWidget = Text(
                              concealed ? '••••' : rem.amount.formatted,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: t.textPrimary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            );
                            if (stackRight) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: dot,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          rem.recipientName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w500,
                                            color: t.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          dueText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: isOverdue || isDueToday
                                                ? FontWeight.w500
                                                : FontWeight.w400,
                                            color: isOverdue
                                                ? t.payable
                                                : isDueToday
                                                    ? t.warning
                                                    : t.textMuted,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        amountWidget,
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18,
                                    color: t.textDisabled,
                                  ),
                                ],
                              );
                            }

                            return Row(
                              children: [
                                dot,
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        rem.recipientName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w500,
                                          color: t.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        dueText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: isOverdue || isDueToday
                                              ? FontWeight.w500
                                              : FontWeight.w400,
                                          color: isOverdue
                                              ? t.payable
                                              : isDueToday
                                                  ? t.warning
                                                  : t.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                amountWidget,
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: t.textDisabled,
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  if (!isLast)
                    Divider(
                      height: 1,
                      indent: 36,
                      endIndent: 16,
                      color: t.borderSubtle,
                    ),
                ],
              );
            }),
          ),
        ),
      ],
    );
  }
}
