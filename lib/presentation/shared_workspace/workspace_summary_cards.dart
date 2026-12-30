import 'package:flutter/material.dart';
import '../../core/domain/money.dart';
import '../../features/shared_expenses/shared_workspace_dashboard_calculator.dart';
import '../../theme/app_theme.dart';
import 'shared_workspace_keys.dart';
import 'synchronized_money_text.dart';

import 'package:intl/intl.dart';

/// Shared midnight-blue gradient summary container matching both Phase 8E mockups.
class _SummaryCardShell extends StatelessWidget {
  const _SummaryCardShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFF0E2339),
            Color(0xFF13304C),
            Color(0xFF1A4269),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: t.primaryBlue.withValues(alpha: 0.24),
          width: 0.9,
        ),
      ),
      child: child,
    );
  }
}

/// Expenses summary card matching Reference Mockup 1:
/// `December expenses` / `Rs 120,000` / `Your share | You paid | You'll receive`.
class WorkspaceExpenseSummary extends StatelessWidget {
  const WorkspaceExpenseSummary({
    super.key,
    required this.data,
    this.moneyTimeline,
  });

  final SharedWorkspaceDashboardData data;
  final SharedFinancialTimeline? moneyTimeline;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final monthName = DateFormat('MMMM').format(data.selectedMonth);
    final net = data.userMonthNet;
    final thirdLabel = net.isNegative
        ? "You'll pay"
        : net.isZero
            ? 'Settled'
            : "You'll receive";
    final thirdValue = net.isZero ? Money.fromPaisa(0) : net.abs;
    final thirdColor = net.isNegative
        ? t.payable
        : net.isZero
            ? t.success
            : t.receivable;

    return _SummaryCardShell(
      key: SharedWorkspaceKeys.expenseSummaryCard,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$monthName expenses',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w400,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: SynchronizedMoneyText(
              timeline: moneyTimeline,
              balanceKey: 'summary:monthTotal',
              target: data.monthTotalExpenses,
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.8,
                color: t.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.14)),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);
              final stackMetrics =
                  textScale >= 1.4 || constraints.maxWidth < 290;
              if (stackMetrics) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _StackedMetricRow(
                      label: 'Your share',
                      balanceKey: 'summary:userMonthShare',
                      money: data.userMonthShare,
                      timeline: moneyTimeline,
                      valueColor: t.receivable,
                    ),
                    const SizedBox(height: 8),
                    _StackedMetricRow(
                      label: 'You paid',
                      balanceKey: 'summary:userMonthPaid',
                      money: data.userMonthPaid,
                      timeline: moneyTimeline,
                      valueColor: t.receivable,
                    ),
                    const SizedBox(height: 8),
                    _StackedMetricRow(
                      label: thirdLabel,
                      balanceKey: 'summary:userMonthNet',
                      money: thirdValue,
                      timeline: moneyTimeline,
                      valueColor: thirdColor,
                    ),
                  ],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  children: [
                    Expanded(
                      child: _SummaryMetric(
                        label: 'Your share',
                        balanceKey: 'summary:userMonthShare',
                        money: data.userMonthShare,
                        timeline: moneyTimeline,
                        valueColor: t.receivable,
                      ),
                    ),
                    _VerticalDivider(),
                    Expanded(
                      child: _SummaryMetric(
                        label: 'You paid',
                        balanceKey: 'summary:userMonthPaid',
                        money: data.userMonthPaid,
                        timeline: moneyTimeline,
                        valueColor: t.receivable,
                      ),
                    ),
                    _VerticalDivider(),
                    Expanded(
                      child: _SummaryMetric(
                        label: thirdLabel,
                        balanceKey: 'summary:userMonthNet',
                        money: thirdValue,
                        timeline: moneyTimeline,
                        valueColor: thirdColor,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Roommates settlement summary card matching Reference Mockup 2:
/// `You'll receive` / `Rs 15,000` / `Ali Raza | Sara Khan` (or `View all`).
class WorkspaceSettlementSummary extends StatefulWidget {
  const WorkspaceSettlementSummary({
    super.key,
    required this.data,
    required this.onParticipantTap,
    this.moneyTimeline,
  });

  final SharedWorkspaceDashboardData data;
  final ValueChanged<WorkspaceParticipantSummary> onParticipantTap;
  final SharedFinancialTimeline? moneyTimeline;

  @override
  State<WorkspaceSettlementSummary> createState() =>
      _WorkspaceSettlementSummaryState();
}

class _WorkspaceSettlementSummaryState
    extends State<WorkspaceSettlementSummary> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final data = widget.data;
    final cumNet = data.userCumulativeNet;
    final hasTransfers = data.simplifiedTransfers.isNotEmpty;

    final String headlineLabel;
    final Money headlineAmount;
    final Color headlineColor;

    if (!hasTransfers) {
      headlineLabel = 'All settled';
      headlineAmount = Money.fromPaisa(0);
      headlineColor = t.success;
    } else if (data.currentUserPersonId != null && !cumNet.isZero) {
      headlineLabel = cumNet.paisa > 0 ? "You'll receive" : "You'll pay";
      headlineAmount = cumNet.abs;
      headlineColor = cumNet.paisa > 0 ? t.textPrimary : t.payable;
    } else if (data.currentUserPersonId != null && cumNet.isZero) {
      headlineLabel = 'Your balance';
      headlineAmount = Money.fromPaisa(0);
      headlineColor = t.success;
    } else {
      final totalOutstanding = data.simplifiedTransfers
          .fold<int>(0, (s, tr) => s + tr.amount.paisa);
      headlineLabel = 'Open balances';
      headlineAmount = Money.fromPaisa(totalOutstanding);
      headlineColor = t.textPrimary;
    }

    // Items shown below divider: direct counterparties to You first; else
    // participants with non-zero balances.
    final relevant = data.participants.where((p) {
      if (p.isSelf) return false;
      return !p.netBalance.isZero;
    }).toList();

    final showViewAll = relevant.length > 2;
    final visible = _expanded ? relevant : relevant.take(2).toList();
    // Show ONLY when a genuine unpaid balance carries forward from months
    // strictly before selectedMonth (never from settled history or current-month repayments!).
    final showPriorMonthIndicator = data.hasPriorCarryForward;
    final headlineKey = data.currentUserPersonId != null
        ? 'balance:${data.currentUserPersonId}'
        : 'summary:openBalances';

    return _SummaryCardShell(
      key: SharedWorkspaceKeys.roommatesSummaryCard,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  headlineLabel,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w400,
                    color: t.textSecondary,
                  ),
                ),
              ),
              if (showPriorMonthIndicator)
                Text(
                  'Includes prior months',
                  style: TextStyle(
                    fontSize: 11,
                    color: t.lightBlue.withValues(alpha: 0.8),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: SynchronizedMoneyText(
              timeline: widget.moneyTimeline,
              balanceKey: headlineKey,
              target: headlineAmount,
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.8,
                color: headlineColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (relevant.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.14)),
            const SizedBox(height: 12),
            if (visible.length == 2 && !_expanded)
              IntrinsicHeight(
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => widget.onParticipantTap(visible[0]),
                        borderRadius: BorderRadius.circular(8),
                        child: _CounterpartyTile(
                          participant: visible[0],
                          moneyTimeline: widget.moneyTimeline,
                        ),
                      ),
                    ),
                    _VerticalDivider(),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 14),
                        child: InkWell(
                          onTap: () => widget.onParticipantTap(visible[1]),
                          borderRadius: BorderRadius.circular(8),
                          child: _CounterpartyTile(
                            participant: visible[1],
                            moneyTimeline: widget.moneyTimeline,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Column(
                children: [
                  for (final p in visible)
                    InkWell(
                      onTap: () => widget.onParticipantTap(p),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                p.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: t.textSecondary,
                                ),
                              ),
                            ),
                            SynchronizedMoneyText(
                              timeline: widget.moneyTimeline,
                              balanceKey: 'balance:${p.personId}',
                              target: p.displayAmount,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: p.standing ==
                                        ParticipantStandingKind.negative
                                    ? t.payable
                                    : t.receivable,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            if (showViewAll) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: t.lightBlue,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: Text(_expanded ? 'Show less' : 'View all (${relevant.length})'),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _CounterpartyTile extends StatelessWidget {
  const _CounterpartyTile({
    required this.participant,
    this.moneyTimeline,
  });

  final WorkspaceParticipantSummary participant;
  final SharedFinancialTimeline? moneyTimeline;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final color = participant.standing == ParticipantStandingKind.negative
        ? t.receivable
        : t.lightBlue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          participant.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            color: t.textSecondary,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SynchronizedMoneyText(
            timeline: moneyTimeline,
            balanceKey: 'balance:${participant.personId}',
            target: participant.displayAmount,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.balanceKey,
    required this.money,
    required this.valueColor,
    this.timeline,
  });

  final String label;
  final String balanceKey;
  final Money money;
  final Color valueColor;
  final SharedFinancialTimeline? timeline;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(fontSize: 11.5, color: t.textSecondary),
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: SynchronizedMoneyText(
              timeline: timeline,
              balanceKey: balanceKey,
              target: money,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                color: valueColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StackedMetricRow extends StatelessWidget {
  const _StackedMetricRow({
    required this.label,
    required this.balanceKey,
    required this.money,
    required this.valueColor,
    this.timeline,
  });

  final String label;
  final String balanceKey;
  final Money money;
  final Color valueColor;
  final SharedFinancialTimeline? timeline;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 13, color: t.textSecondary),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: SynchronizedMoneyText(
              timeline: timeline,
              balanceKey: balanceKey,
              target: money,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                color: valueColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _VerticalDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      color: Colors.white.withValues(alpha: 0.14),
    );
  }
}
