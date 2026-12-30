import 'package:flutter/material.dart';
import '../../core/domain/entities.dart';
import '../../features/reminders/reminder_model.dart';
import '../../theme/app_theme.dart';
import 'floating_nav_bar.dart';
import 'home_dashboard_widgets.dart';

/// Dedicated Reminders destination replacing promotional Home bot banners.
///
/// Never dispatches any reminder automatically on open; all sending remains
/// explicitly user-initiated via [onSendReminder] or [onDispatchReminder].
class RemindersScreen extends StatelessWidget {
  const RemindersScreen({
    super.key,
    required this.reminders,
    required this.people,
    required this.wide,
    required this.onScheduleNew,
    required this.onSendReminder,
    required this.onDispatchReminder,
    this.onBack,
    this.now,
  });

  final List<ScheduledReminder> reminders;
  final List<Person> people;
  final bool wide;
  final VoidCallback onScheduleNew;
  final ValueChanged<ScheduledReminder> onSendReminder;
  final ValueChanged<ScheduledReminder> onDispatchReminder;
  final VoidCallback? onBack;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final hPad = wide ? 28.0 : 20.0;
    final bottomPad = wide ? 28.0 : FloatingNavigationBar.bottomClearance(context);

    final overdue = <ScheduledReminder>[];
    final upcoming = <ScheduledReminder>[];
    final completed = <ScheduledReminder>[];

    for (final rem in reminders) {
      if (rem.status == ReminderStatus.dispatched ||
          rem.status == ReminderStatus.cancelled) {
        completed.add(rem);
        continue;
      }
      final dueDay = DateTime(
        rem.scheduledDate.year,
        rem.scheduledDate.month,
        rem.scheduledDate.day,
      );
      if (dueDay.isBefore(today) || dueDay.isAtSameMomentAs(today)) {
        overdue.add(rem);
      } else {
        upcoming.add(rem);
      }
    }

    overdue.sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));
    upcoming.sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));
    completed.sort((a, b) => b.scheduledDate.compareTo(a.scheduledDate));

    return ListView(
      padding: EdgeInsets.fromLTRB(hPad, 12, hPad, bottomPad),
      children: [
        Row(
          children: [
            if (onBack != null) ...[
              IconButton(
                onPressed: onBack,
                tooltip: 'Back',
                icon: Icon(Icons.arrow_back_rounded, color: t.textPrimary),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                'Reminders',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.5,
                  color: t.textPrimary,
                ),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: onScheduleNew,
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('Schedule', style: TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                backgroundColor: t.interactiveBlue.withValues(alpha: 0.16),
                foregroundColor: t.lightBlue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Review due balances and send reminders manually when ready.',
          style: TextStyle(fontSize: 13, color: t.textMuted),
        ),
        const SizedBox(height: 20),
        if (reminders.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 36),
            decoration: BoxDecoration(
              color: t.cardBackground,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: t.borderSubtle, width: 0.8),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.notifications_none_rounded,
                  size: 32,
                  color: t.textMuted,
                ),
                const SizedBox(height: 12),
                Text(
                  'No reminders scheduled',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: t.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: onScheduleNew,
                  child: Text(
                    'Schedule a reminder',
                    style: TextStyle(color: t.primaryBlue),
                  ),
                ),
              ],
            ),
          )
        else ...[
          if (overdue.isNotEmpty) ...[
            _sectionLabel('DUE & OVERDUE', t.payable),
            const SizedBox(height: 8),
            _ReminderListCard(
              items: overdue,
              reference: ref,
              showDispatchAction: true,
              onSendReminder: onSendReminder,
              onDispatchReminder: onDispatchReminder,
            ),
            const SizedBox(height: 20),
          ],
          if (upcoming.isNotEmpty) ...[
            _sectionLabel('UPCOMING', t.textMuted),
            const SizedBox(height: 8),
            _ReminderListCard(
              items: upcoming,
              reference: ref,
              showDispatchAction: false,
              onSendReminder: onSendReminder,
              onDispatchReminder: onDispatchReminder,
            ),
            const SizedBox(height: 20),
          ],
          if (completed.isNotEmpty) ...[
            _sectionLabel('HISTORY', t.textMuted),
            const SizedBox(height: 8),
            _ReminderListCard(
              items: completed,
              reference: ref,
              showDispatchAction: false,
              isHistory: true,
              onSendReminder: onSendReminder,
              onDispatchReminder: onDispatchReminder,
            ),
          ],
        ],
      ],
    );
  }

  Widget _sectionLabel(String label, Color color) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.9,
          color: color,
        ),
      ),
    );
  }
}

class _ReminderListCard extends StatelessWidget {
  const _ReminderListCard({
    required this.items,
    required this.reference,
    required this.showDispatchAction,
    required this.onSendReminder,
    required this.onDispatchReminder,
    this.isHistory = false,
  });

  final List<ScheduledReminder> items;
  final DateTime reference;
  final bool showDispatchAction;
  final bool isHistory;
  final ValueChanged<ScheduledReminder> onSendReminder;
  final ValueChanged<ScheduledReminder> onDispatchReminder;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return Container(
      decoration: BoxDecoration(
        color: t.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: t.borderSubtle, width: 0.8),
      ),
      child: Column(
        children: List.generate(items.length, (i) {
          final rem = items[i];
          final isLast = i == items.length - 1;
          final statusText = isHistory
              ? (rem.status == ReminderStatus.dispatched ? 'Sent' : 'Cancelled')
              : UpcomingPaymentsSection.relativeDueLabel(
                  rem.scheduledDate,
                  reference,
                );
          final overdue = !isHistory && statusText.contains('overdue');

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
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
                                '${rem.reason} · $statusText',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: overdue ? t.payable : t.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          rem.amount.formatted,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: t.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    if (!isHistory) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => onSendReminder(rem),
                            icon: const Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 14,
                            ),
                            label: const Text(
                              'Draft message',
                              style: TextStyle(fontSize: 12),
                            ),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (showDispatchAction)
                            PopupMenuButton<String>(
                              tooltip: 'More reminder actions',
                              color: t.elevatedSurface,
                              icon: Icon(
                                Icons.more_horiz_rounded,
                                size: 20,
                                color: t.textSecondary,
                              ),
                              onSelected: (action) {
                                if (action == 'dispatch') {
                                  onDispatchReminder(rem);
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'dispatch',
                                  child: Row(
                                    children: [
                                      Icon(Icons.check_circle_outline, size: 17),
                                      SizedBox(width: 10),
                                      Flexible(
                                        child: Text(
                                          'Copy notice & mark sent',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (!isLast)
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: t.borderSubtle,
                ),
            ],
          );
        }),
      ),
    );
  }
}
