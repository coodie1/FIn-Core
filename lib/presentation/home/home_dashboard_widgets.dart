import 'package:flutter/material.dart';
import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../core/sync/sync_engine.dart';
import '../../features/reminders/reminder_model.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import '../widgets/sync_status_indicator.dart';

/// Compact, refined Home header (roughly 70–96dp excluding status bar).
///
/// Displays:
/// - Time-aware greeting + real preferred display name (natural fallback when
///   signed out — never invents a user identity).
/// - Discreet inline workspace selector dropdown (`All workspaces ▾` or name).
/// - Discreet inline sync status dot + concise label (tappable for details).
/// - Clean circular profile avatar (40–42dp) opening account/profile/settings.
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
    final hour = (now ?? DateTime.now()).hour;
    final greeting = greetingForHour(hour);
    final cleanName = displayName?.trim() ?? '';
    final hasName = cleanName.isNotEmpty;
    final names = <String>['All workspaces', ...workspaces.map((w) => w.name)];
    final selectedWs =
        names.contains(activeWorkspaceName) ? activeWorkspaceName : 'All workspaces';
    final initial = hasName ? cleanName[0].toUpperCase() : 'U';

    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 12, horizontalPadding, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasName) ...[
                  Text(
                    '$greeting,',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                      color: t.textSecondary,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    cleanName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.5,
                      color: t.textPrimary,
                      height: 1.2,
                    ),
                  ),
                ] else
                  Text(
                    greeting,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.5,
                      color: t.textPrimary,
                      height: 1.2,
                    ),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _DiscreetWorkspaceSelector(
                      value: selectedWs,
                      options: names,
                      onChanged: onWorkspaceChanged,
                    ),
                    _DiscreetSyncStatus(
                      syncEngine: syncEngine,
                      isAuthenticated: isAuthenticated,
                      activeWorkspaceId: activeWorkspaceId,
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
                width: 42,
                height: 42,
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
                    fontSize: 15,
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

class _DiscreetWorkspaceSelector extends StatelessWidget {
  const _DiscreetWorkspaceSelector({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String value;
  final List<String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return PopupMenuButton<String>(
      tooltip: 'Switch workspace',
      initialValue: value,
      onSelected: onChanged,
      color: t.elevatedSurface,
      offset: const Offset(0, 26),
      itemBuilder: (ctx) => options.map((name) {
        final active = name == value;
        return PopupMenuItem<String>(
          value: name,
          child: Row(
            children: [
              Icon(
                active ? Icons.check_rounded : Icons.layers_outlined,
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
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active ? t.textPrimary : t.textSecondary,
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
                value,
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
    );
  }
}

class _DiscreetSyncStatus extends StatelessWidget {
  const _DiscreetSyncStatus({
    required this.syncEngine,
    required this.isAuthenticated,
    required this.activeWorkspaceId,
  });

  final SyncEngine syncEngine;
  final bool isAuthenticated;
  final String activeWorkspaceId;

  @override
  Widget build(BuildContext context) {
    return SyncStatusIndicator(
      syncEngine: syncEngine,
      isAuthenticated: isAuthenticated,
      activeWorkspaceId: activeWorkspaceId,
      compact: true,
    );
  }
}

/// Signature Midnight-Blue financial balance overview card.
///
/// Answers in under 3 seconds:
/// - What is my net balance? (receivables − payables, integer-paisa exact)
/// - How much should I receive?
/// - How much should I pay?
///
/// Contains zero watermarks, sparkles, marketing copy, or nested buttons.
class FinancialOverviewCard extends StatelessWidget {
  const FinancialOverviewCard({
    super.key,
    required this.receivablePaisa,
    required this.payablePaisa,
    required this.concealed,
    required this.onTogglePrivacy,
    this.onReceiveTap,
    this.onPayTap,
  });

  final int receivablePaisa;
  final int payablePaisa;
  final bool concealed;
  final VoidCallback onTogglePrivacy;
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
        final stackSecondary =
            constraints.maxWidth < 300 || textScale >= 1.3;

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
          decoration: BoxDecoration(
            gradient: t.heroGradient,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 0.9,
            ),
            boxShadow: [
              BoxShadow(
                color: AppTheme.midnightBottom.withValues(alpha: 0.18),
                blurRadius: 26,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Label + Balance privacy eye toggle
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'Net balance',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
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
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          concealed
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 18,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Primary authoritative net balance figure
              _SplitFormattedMoney(
                money: netMoney,
                concealed: concealed,
                baseFontSize: constraints.maxWidth < 340 ? 34 : 42,
              ),
              const SizedBox(height: 22),
              Container(
                height: 0.8,
                width: double.infinity,
                color: Colors.white.withValues(alpha: 0.14),
              ),
              const SizedBox(height: 16),
              // Receivable / Payable secondary row
              if (stackSecondary)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SecondaryBalanceItem(
                      label: "You'll receive",
                      money: receiveMoney,
                      icon: Icons.south_west_rounded,
                      accentColor: t.receivable,
                      concealed: concealed,
                      onTap: onReceiveTap,
                    ),
                    const SizedBox(height: 14),
                    _SecondaryBalanceItem(
                      label: "You'll pay",
                      money: payMoney,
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
                        icon: Icons.south_west_rounded,
                        accentColor: t.receivable,
                        concealed: concealed,
                        onTap: onReceiveTap,
                      ),
                    ),
                    Container(
                      width: 0.8,
                      height: 36,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                    Expanded(
                      child: _SecondaryBalanceItem(
                        label: "You'll pay",
                        money: payMoney,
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
        );
      },
    );
  }
}

/// Renders [Money] with visually subordinated `Rs` prefix and `.00` fractional
/// digits while preserving integer-paisa animation, tabular figures, privacy
/// masking, and authoritative Semantics.
class _SplitFormattedMoney extends StatelessWidget {
  const _SplitFormattedMoney({
    required this.money,
    required this.concealed,
    required this.baseFontSize,
  });

  final Money money;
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

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: AnimatedMoneyText(
        money: money,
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
          final isNeg = displayMoney.paisa < 0;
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
                      fontSize: baseFontSize * 0.50,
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
    this.onTap,
  });

  final String label;
  final Money money;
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
            Icon(icon, size: 14, color: accentColor),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: Colors.white.withValues(alpha: 0.78),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: AnimatedMoneyText(
            money: money,
            concealed: concealed,
            style: const TextStyle(
              fontSize: 18,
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
class HomeQuickActionsRow extends StatelessWidget {
  const HomeQuickActionsRow({
    super.key,
    required this.onGave,
    required this.onReceived,
    required this.onSplitBill,
    required this.onReminders,
    this.entranceController,
  });

  final VoidCallback onGave;
  final VoidCallback onReceived;
  final VoidCallback onSplitBill;
  final VoidCallback onReminders;
  final AnimationController? entranceController;

  @override
  Widget build(BuildContext context) {
    final actions = [
      (
        icon: Icons.north_east_rounded,
        label: 'Gave',
        onTap: onGave,
      ),
      (
        icon: Icons.south_west_rounded,
        label: 'Received',
        onTap: onReceived,
      ),
      (
        icon: Icons.call_split_rounded,
        label: 'Split bill',
        onTap: onSplitBill,
      ),
      (
        icon: Icons.notifications_none_rounded,
        label: 'Reminders',
        onTap: onReminders,
      ),
    ];

    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wrapToTwoByTwo =
            constraints.maxWidth < 300 || textScale >= 1.25;

        if (wrapToTwoByTwo) {
          final tileWidth = (constraints.maxWidth - 16) / 2;
          return Wrap(
            spacing: 16,
            runSpacing: 14,
            alignment: WrapAlignment.spaceEvenly,
            children: List.generate(actions.length, (i) {
              final a = actions[i];
              return SizedBox(
                width: tileWidth,
                child: _QuickActionCircle(
                  icon: a.icon,
                  label: a.label,
                  onTap: a.onTap,
                  staggerIndex: i,
                ),
              );
            }),
          );
        }

        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: List.generate(actions.length, (i) {
            final a = actions[i];
            return Expanded(
              child: _QuickActionCircle(
                icon: a.icon,
                label: a.label,
                onTap: a.onTap,
                staggerIndex: i,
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
    required this.onTap,
    required this.staggerIndex,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int staggerIndex;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return StaggeredEntrance(
      baseDelay: Duration(milliseconds: 200 + (staggerIndex * 35)),
      duration: const Duration(milliseconds: 300),
      slideOffset: const Offset(0, 10),
      child: PressableScale(
        onTap: onTap,
        pressedScale: 0.94,
        child: Semantics(
          button: true,
          label: label,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: t.elevatedSurface.withValues(alpha: 0.92),
                  border: Border.all(color: t.borderStandard, width: 0.9),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 22,
                  color: t.lightBlue,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: t.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cohesive Recent Activity list (up to 5 latest transactions, hairline
/// dividers, no individual bordered cards per row).
class RecentActivitySection extends StatelessWidget {
  const RecentActivitySection({
    super.key,
    required this.transactions,
    required this.people,
    required this.concealed,
    required this.onViewAll,
    required this.onTransactionTap,
    required this.onEmptyRecordTap,
  });

  final List<LedgerTransaction> transactions;
  final List<Person> people;
  final bool concealed;
  final VoidCallback onViewAll;
  final ValueChanged<LedgerTransaction> onTransactionTap;
  final VoidCallback onEmptyRecordTap;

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
                  fontSize: 18,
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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: const Text(
                'View all',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (latest.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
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
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: t.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: onEmptyRecordTap,
                  icon: Icon(Icons.add_rounded, size: 18, color: t.primaryBlue),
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
                return StaggeredEntrance(
                  baseDelay: Duration(milliseconds: 280 + (i * 40)),
                  duration: const Duration(milliseconds: 300),
                  slideOffset: const Offset(0, 10),
                  child: Column(
                    children: [
                      _ActivityRow(
                        transaction: tx,
                        people: people,
                        concealed: concealed,
                        onTap: () => onTransactionTap(tx),
                      ),
                      if (!isLast)
                        Divider(
                          height: 1,
                          indent: 66,
                          endIndent: 16,
                          color: t.borderSubtle,
                        ),
                    ],
                  ),
                );
              }),
            ),
          ),
      ],
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.transaction,
    required this.people,
    required this.concealed,
    required this.onTap,
  });

  final LedgerTransaction transaction;
  final List<Person> people;
  final bool concealed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final party = transaction.parties.isEmpty
        ? null
        : people
            .where((p) => p.id == transaction.parties.first.personId)
            .firstOrNull;
    final outgoing = [
      TransactionType.expense,
      TransactionType.debtGiven,
      TransactionType.repaymentGiven,
    ].contains(transaction.type);
    final amountColor = outgoing ? t.payable : t.receivable;
    final amountText = concealed
        ? '••••'
        : '${outgoing ? '−' : '+'}${transaction.amount.formatted}';
    final dateStr = _formatShortDate(transaction.date);
    final metaParts = <String>[
      if (party != null && party.name.trim().isNotEmpty)
        party.name
      else if (transaction.category != null &&
          transaction.category!.trim().isNotEmpty)
        transaction.category!
      else
        _friendlyType(transaction.type),
      dateStr,
    ];
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    final avatar = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: t.inputBackground,
      ),
      alignment: Alignment.center,
      child: party != null && party.name.trim().isNotEmpty
          ? Text(
              party.name.trim()[0].toUpperCase(),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: t.lightBlue,
              ),
            )
          : Icon(
              _iconForType(transaction.type),
              size: 19,
              color: t.textSecondary,
            ),
    );

    final amountWidget = Semantics(
      label: concealed
          ? 'Amount hidden'
          : '${outgoing ? 'Outgoing' : 'Incoming'} ${transaction.amount.formatted}',
      excludeSemantics: true,
      child: Text(
        amountText,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: concealed ? t.textSecondary : amountColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final stackAmount =
                constraints.maxWidth < 250 || textScale >= 1.3;
            if (stackAmount) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  avatar,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          transaction.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: t.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          metaParts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: t.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        amountWidget,
                      ],
                    ),
                  ),
                ],
              );
            }

            return Row(
              children: [
                avatar,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        transaction.description,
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
                        metaParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: t.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                amountWidget,
              ],
            );
          },
        ),
      ),
    );
  }

  static IconData _iconForType(TransactionType type) => switch (type) {
        TransactionType.debtGiven => Icons.north_east_rounded,
        TransactionType.debtReceived => Icons.south_west_rounded,
        TransactionType.repaymentReceived => Icons.south_west_rounded,
        TransactionType.repaymentGiven => Icons.north_east_rounded,
        TransactionType.sharedExpense => Icons.call_split_rounded,
        TransactionType.rentPayment => Icons.home_outlined,
        TransactionType.income => Icons.arrow_downward_rounded,
        _ => Icons.receipt_long_outlined,
      };

  static String _friendlyType(TransactionType type) => switch (type) {
        TransactionType.debtGiven => 'Gave',
        TransactionType.debtReceived => 'Borrowed',
        TransactionType.repaymentReceived => 'Received',
        TransactionType.repaymentGiven => 'Paid back',
        TransactionType.sharedExpense => 'Split bill',
        TransactionType.rentPayment => 'Rent',
        TransactionType.expense => 'Expense',
        TransactionType.income => 'Income',
        _ => 'Entry',
      };

  static String _formatShortDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final now = DateTime.now();
    final sameDay =
        d.year == now.year && d.month == now.month && d.day == now.day;
    if (sameDay) return 'Today';
    final yesterday = now.subtract(const Duration(days: 1));
    if (d.year == yesterday.year &&
        d.month == yesterday.month &&
        d.day == yesterday.day) {
      return 'Yesterday';
    }
    return '${months[d.month - 1]} ${d.day}';
  }
}

/// Conditional Upcoming Payments section (max 3 items, overdue first).
/// Hidden completely when no scheduled/due reminders exist.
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
                  fontSize: 18,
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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: const Text(
                'View all',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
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
                  InkWell(
                    onTap: () => onViewReminder(rem),
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: LayoutBuilder(
                        builder: (context, rowConstraints) {
                          final textScale =
                              MediaQuery.textScalerOf(context).scale(1.0);
                          final stackRight = rowConstraints.maxWidth < 260 ||
                              textScale >= 1.35;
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
                          final amountText = Text(
                            concealed ? '••••' : rem.amount.formatted,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: t.textPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          );
                          final actionText = Text(
                            'View reminder',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: t.primaryBlue,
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
                                      const SizedBox(height: 6),
                                      amountText,
                                      const SizedBox(height: 2),
                                      actionText,
                                    ],
                                  ),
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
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
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  amountText,
                                  const SizedBox(height: 2),
                                  actionText,
                                ],
                              ),
                            ],
                          );
                        },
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
