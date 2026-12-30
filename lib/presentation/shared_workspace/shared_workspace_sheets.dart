import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../features/shared_expenses/shared_expense_calc_engine.dart';
import '../../features/shared_expenses/shared_workspace_dashboard_calculator.dart';
import '../../theme/app_theme.dart';
import '../home/shared_ui.dart';
import 'bubble_widgets.dart';

/// Category detail bottom sheet opened when tapping any Expense bubble.
Future<void> showCategoryExpenseSheet(
  BuildContext context, {
  required ExpenseCategoryBucket category,
  required SharedWorkspaceDashboardData data,
  required ValueChanged<SharedExpense> onExpenseTap,
}) async {
  final t = AppTheme.tokensOf(context);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: t.elevatedSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.62,
        minChildSize: 0.38,
        maxChildSize: 0.90,
        builder: (ctx, scrollCtrl) {
          return ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: t.borderHighlighted,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: t.interactiveBlue.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: t.primaryBlue.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Icon(
                      iconForSharedCategory(category.name),
                      color: t.lightBlue,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          category.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary,
                          ),
                        ),
                        Text(
                          '${category.percentageLabel} of ${DateFormat('MMMM').format(data.selectedMonth)} expenses',
                          style: TextStyle(fontSize: 12.5, color: t.textMuted),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    category.totalAmount.formatted,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      color: t.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              if (category.isGroupedOthers &&
                  category.subCategories.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  'INCLUDED CATEGORIES',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                    color: t.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: category.subCategories
                      .map(
                        (sub) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: t.inputBackground,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: t.borderSubtle),
                          ),
                          child: Text(
                            '${sub.name} · ${sub.totalAmount.formatted} (${sub.percentageLabel})',
                            style: TextStyle(
                              fontSize: 12,
                              color: t.textSecondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
              const SizedBox(height: 20),
              Text(
                'EXPENSES (${category.expenses.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                  color: t.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              ...category.expenses.map((exp) {
                final payers = exp.participants
                    .where((p) => p.actualContribution.paisa > 0)
                    .map((p) {
                  final name = p.personId == data.currentUserPersonId
                      ? 'You'
                      : (data.peopleById[p.personId]?.name ?? 'Participant');
                  return '$name ${p.actualContribution.formatted}';
                }).join(', ');
                final dateStr =
                    DateFormat('MMM d, yyyy').format(exp.date.toLocal());
                final splitCount = exp.participants.length;

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: t.cardBackground,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: t.borderSubtle),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      Navigator.pop(ctx);
                      onExpenseTap(exp);
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  exp.description,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: t.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                exp.totalAmount.formatted,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: t.receivable,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '$dateStr · $splitCount ${splitCount == 1 ? 'person' : 'people'} · ${exp.splitMethod.name}',
                            style: TextStyle(fontSize: 12, color: t.textMuted),
                          ),
                          if (payers.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Paid by $payers',
                              style: TextStyle(
                                fontSize: 12,
                                color: t.textSecondary,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: exp.participants.map((part) {
                              final name =
                                  part.personId == data.currentUserPersonId
                                      ? 'You'
                                      : (data.peopleById[part.personId]?.name ??
                                          'Participant');
                              return Text(
                                '$name: ${part.assignedShare.formatted}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: t.textMuted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          );
        },
      );
    },
  );
}

/// Participant detail bottom sheet opened when tapping any Roommate bubble.
Future<void> showParticipantBalanceSheet(
  BuildContext context, {
  required WorkspaceParticipantSummary participant,
  required SharedWorkspaceDashboardData data,
  required ValueChanged<SimplifiedDebtTransfer> onSettleTransfer,
}) async {
  final t = AppTheme.tokensOf(context);
  final accent = switch (participant.standing) {
    ParticipantStandingKind.positive => t.receivable,
    ParticipantStandingKind.negative => t.payable,
    ParticipantStandingKind.settled => t.success,
  };
  final relevantTransfers = data.simplifiedTransfers
      .where(
        (tr) =>
            tr.fromPersonId == participant.personId ||
            tr.toPersonId == participant.personId,
      )
      .toList();

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: t.elevatedSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.66,
        minChildSize: 0.40,
        maxChildSize: 0.90,
        builder: (ctx, scrollCtrl) {
          return ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: t.borderHighlighted,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  CircleAvatar(
                    radius: 23,
                    backgroundColor: accent.withValues(alpha: 0.18),
                    child: Text(
                      participant.isSelf
                          ? 'Y'
                          : avatarInitials(participant.displayName),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          participant.isUnnamedPlaceholder
                              ? '${participant.displayName} (unnamed)'
                              : participant.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            color: participant.isUnnamedPlaceholder
                                ? t.warning
                                : t.textPrimary,
                          ),
                        ),
                        Text(
                          participant.statusLabel,
                          style: TextStyle(fontSize: 12.5, color: accent),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    participant.standing == ParticipantStandingKind.settled
                        ? Money.fromPaisa(0).formatted
                        : participant.displayAmount.formatted,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      color: accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              if (participant.isUnnamedPlaceholder &&
                  participant.helperNote != null &&
                  participant.helperNote!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: t.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: t.warning.withValues(alpha: 0.35)),
                  ),
                  child: Text(
                    participant.helperNote!,
                    style: TextStyle(fontSize: 12, color: t.warning),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: t.cardBackground,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: t.borderSubtle),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _MiniStat(
                        label: 'Total paid',
                        value: participant.totalPaid.formatted,
                        color: t.receivable,
                      ),
                    ),
                    Expanded(
                      child: _MiniStat(
                        label: 'Total share',
                        value: participant.totalShare.formatted,
                        color: t.textPrimary,
                      ),
                    ),
                    Expanded(
                      child: _MiniStat(
                        label: 'Prior carry',
                        value: participant.carriedOverBalance.formatted,
                        color: participant.carriedOverBalance.isNegative
                            ? t.payable
                            : t.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (relevantTransfers.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'SETTLEMENT ACTIONS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                    color: t.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                ...relevantTransfers.map(
                  (tr) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: t.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: t.borderStandard),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${tr.fromPersonId == data.currentUserPersonId ? 'You' : tr.fromPersonName} → ${tr.toPersonId == data.currentUserPersonId ? 'You' : tr.toPersonName}',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: t.textPrimary,
                                ),
                              ),
                              Text(
                                tr.amount.formatted,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: t.receivable,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton(
                          onPressed: () {
                            Navigator.pop(ctx);
                            onSettleTransfer(tr);
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: t.interactiveBlue,
                            foregroundColor: const Color(0xFF071321),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),
                          child: const Text('Settle'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text(
                'SHARED EXPENSES (${participant.expenses.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                  color: t.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              if (participant.expenses.isEmpty)
                Text(
                  'No shared expenses recorded.',
                  style: TextStyle(fontSize: 13, color: t.textMuted),
                )
              else
                ...participant.expenses.map((exp) {
                  final entry = exp.participants
                      .where((p) => p.personId == participant.personId)
                      .firstOrNull;
                  final paid = entry?.actualContribution ?? Money.fromPaisa(0);
                  final share = entry?.assignedShare ?? Money.fromPaisa(0);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: t.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: t.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                exp.description,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: t.textPrimary,
                                ),
                              ),
                              Text(
                                '${DateFormat('MMM d, yyyy').format(exp.date.toLocal())} · Paid ${paid.formatted} · Share ${share.formatted}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: t.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          exp.totalAmount.formatted,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: t.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              const SizedBox(height: 16),
              Text(
                'SETTLEMENT HISTORY (${participant.settlements.length})',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8,
                  color: t.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              if (participant.settlements.isEmpty)
                Text(
                  'No settlements recorded yet.',
                  style: TextStyle(fontSize: 13, color: t.textMuted),
                )
              else
                ...participant.settlements.map((s) {
                  final fromName = s.fromPersonId == data.currentUserPersonId
                      ? 'You'
                      : (data.peopleById[s.fromPersonId]?.name ?? 'Participant');
                  final toName = s.toPersonId == data.currentUserPersonId
                      ? 'You'
                      : (data.peopleById[s.toPersonId]?.name ?? 'Participant');
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: t.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: t.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 18,
                          color: t.success,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$fromName paid $toName',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: t.textPrimary,
                                ),
                              ),
                              Text(
                                DateFormat('MMM d, yyyy')
                                    .format(s.createdAt.toLocal()),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: t.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          s.amount.formatted,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: t.success,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          );
        },
      );
    },
  );
}

/// Picker sheet for choosing which simplified transfer to settle inside the
/// current shared workspace.
Future<void> showSettleUpPickerSheet(
  BuildContext context, {
  required SharedWorkspaceDashboardData data,
  required ValueChanged<SimplifiedDebtTransfer> onSelectTransfer,
}) async {
  final t = AppTheme.tokensOf(context);
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: t.elevatedSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: t.borderHighlighted,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Settle up',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: t.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              data.workspace.name,
              style: TextStyle(fontSize: 12.5, color: t.textMuted),
            ),
            const SizedBox(height: 14),
            if (data.simplifiedTransfers.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: Text(
                    'All balances are settled.',
                    style: TextStyle(fontSize: 14, color: t.success),
                  ),
                ),
              )
            else
              ...data.simplifiedTransfers.map((tr) {
                final fromName = tr.fromPersonId == data.currentUserPersonId
                    ? 'You'
                    : tr.fromPersonName;
                final toName = tr.toPersonId == data.currentUserPersonId
                    ? 'You'
                    : tr.toPersonName;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: t.cardBackground,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: t.borderSubtle),
                    ),
                    child: ListTile(
                      leading: CircleAvatar(
                        radius: 18,
                        backgroundColor:
                            t.interactiveBlue.withValues(alpha: 0.16),
                        child: Icon(
                          Icons.swap_horiz_rounded,
                          size: 18,
                          color: t.lightBlue,
                        ),
                      ),
                      title: Text(
                        '$fromName → $toName',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: t.textPrimary,
                        ),
                      ),
                      trailing: Text(
                        tr.amount.formatted,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: t.receivable,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        onSelectTransfer(tr);
                      },
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    ),
  );
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: t.textMuted),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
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
