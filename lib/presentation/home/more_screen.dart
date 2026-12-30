import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import 'floating_nav_bar.dart';

/// Clean grouped destination list for secondary UdharBook tools & settings.
///
/// Only exposes functionality that actually exists in the application.
/// No placeholder screens, no fake insights, no colorful feature card grid.
class MoreScreen extends StatelessWidget {
  const MoreScreen({
    super.key,
    required this.wide,
    required this.activeWorkspaceName,
    required this.isAuthenticated,
    required this.backupSupported,
    required this.hasSelectedWorkspace,
    required this.dueRemindersCount,
    required this.onOpenSharedExpenses,
    required this.onOpenRecurringBills,
    required this.onOpenBudgets,
    required this.onOpenReminders,
    required this.onOpenSettlements,
    required this.onOpenAnalytics,
    required this.onOpenStatements,
    required this.onOpenImportNotes,
    required this.onOpenRentalReceipt,
    required this.onManageWorkspaces,
    required this.onInviteMember,
    required this.onManageMembers,
    required this.onJoinWorkspace,
    required this.onOpenProfile,
    required this.onOpenAuditTrail,
    required this.onOpenSyncStatus,
    this.onExportBackup,
    this.onImportBackup,
    this.onResetSampleData,
  });

  final bool wide;
  final String activeWorkspaceName;
  final bool isAuthenticated;
  final bool backupSupported;
  final bool hasSelectedWorkspace;
  final int dueRemindersCount;

  final VoidCallback onOpenSharedExpenses;
  final VoidCallback onOpenRecurringBills;
  final VoidCallback onOpenBudgets;
  final VoidCallback onOpenReminders;
  final VoidCallback onOpenSettlements;
  final VoidCallback onOpenAnalytics;
  final VoidCallback onOpenStatements;
  final VoidCallback onOpenImportNotes;
  final VoidCallback onOpenRentalReceipt;
  final VoidCallback onManageWorkspaces;
  final VoidCallback onInviteMember;
  final VoidCallback onManageMembers;
  final VoidCallback onJoinWorkspace;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenAuditTrail;
  final VoidCallback onOpenSyncStatus;
  final VoidCallback? onExportBackup;
  final VoidCallback? onImportBackup;
  final VoidCallback? onResetSampleData;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final bottomPad = wide ? 28.0 : FloatingNavigationBar.bottomClearance(context);
    final hPad = wide ? 28.0 : 20.0;

    return ListView(
      padding: EdgeInsets.fromLTRB(hPad, 12, hPad, bottomPad),
      children: [
        Text(
          'More',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.5,
            color: t.textPrimary,
          ),
        ),
        const SizedBox(height: 20),

        _GroupSection(
          title: 'MONEY MANAGEMENT',
          items: [
            _MoreRow(
              icon: Icons.call_split_rounded,
              title: 'Shared expenses',
              subtitle: 'Split bills and group balances',
              onTap: onOpenSharedExpenses,
            ),
            _MoreRow(
              icon: Icons.event_repeat_rounded,
              title: 'Recurring bills',
              subtitle: 'Rent, utilities, and monthly bills',
              onTap: onOpenRecurringBills,
            ),
            _MoreRow(
              icon: Icons.pie_chart_outline_rounded,
              title: 'Budgets',
              subtitle: 'Category limits and pacing',
              onTap: onOpenBudgets,
            ),
            _MoreRow(
              icon: Icons.notifications_none_rounded,
              title: 'Reminders',
              subtitle: dueRemindersCount > 0
                  ? '$dueRemindersCount upcoming or due'
                  : 'Scheduled payment reminders',
              onTap: onOpenReminders,
            ),
            _MoreRow(
              icon: Icons.handshake_outlined,
              title: 'Settlements',
              subtitle: 'Reconcile and settle open balances',
              onTap: onOpenSettlements,
            ),
          ],
        ),
        const SizedBox(height: 22),

        _GroupSection(
          title: 'REPORTS',
          items: [
            _MoreRow(
              icon: Icons.insights_rounded,
              title: 'Analytics',
              subtitle: 'Spending trends and category breakdown',
              onTap: onOpenAnalytics,
            ),
            _MoreRow(
              icon: Icons.description_outlined,
              title: 'Statements & exports',
              subtitle: 'General ledger PDF and CSV exports',
              onTap: onOpenStatements,
            ),
          ],
        ),
        const SizedBox(height: 22),

        _GroupSection(
          title: 'TOOLS',
          items: [
            _MoreRow(
              icon: Icons.document_scanner_outlined,
              title: 'Import notes',
              subtitle: 'Parse entries from Keep or Apple Notes',
              onTap: onOpenImportNotes,
            ),
            _MoreRow(
              icon: Icons.home_outlined,
              title: 'Rental receipts',
              subtitle: 'Record rent payments and receipts',
              onTap: onOpenRentalReceipt,
            ),
          ],
        ),
        const SizedBox(height: 22),

        _GroupSection(
          title: 'WORKSPACE',
          items: [
            _MoreRow(
              icon: Icons.layers_outlined,
              title: 'Manage workspaces',
              subtitle: activeWorkspaceName,
              onTap: onManageWorkspaces,
            ),
            if (hasSelectedWorkspace) ...[
              _MoreRow(
                icon: Icons.group_add_outlined,
                title: 'Invite member',
                subtitle: 'Share access to $activeWorkspaceName',
                onTap: onInviteMember,
              ),
              _MoreRow(
                icon: Icons.manage_accounts_outlined,
                title: 'Members & invitations',
                subtitle: 'Manage roles in $activeWorkspaceName',
                onTap: onManageMembers,
              ),
            ],
            _MoreRow(
              icon: Icons.vpn_key_outlined,
              title: 'Join with code',
              subtitle: 'Accept a workspace invitation',
              onTap: onJoinWorkspace,
            ),
          ],
        ),
        const SizedBox(height: 22),

        _GroupSection(
          title: 'ACCOUNT',
          items: [
            _MoreRow(
              icon: Icons.person_outline_rounded,
              title: isAuthenticated ? 'Profile & account' : 'Sign in',
              subtitle: isAuthenticated
                  ? 'Account details and sign-out'
                  : 'Sync across devices with cloud backup',
              onTap: onOpenProfile,
            ),
            _MoreRow(
              icon: Icons.sync_rounded,
              title: 'Backup & synchronization',
              subtitle: isAuthenticated
                  ? 'Inspect cloud sync state'
                  : 'Local encrypted storage',
              onTap: onOpenSyncStatus,
            ),
            _MoreRow(
              icon: Icons.shield_outlined,
              title: 'Security & audit trail',
              subtitle: 'Review sensitive workspace actions',
              onTap: onOpenAuditTrail,
            ),
            if (backupSupported && onExportBackup != null)
              _MoreRow(
                icon: Icons.download_outlined,
                title: 'Export backup',
                subtitle: 'Save encrypted local snapshot',
                onTap: onExportBackup!,
              ),
            if (backupSupported && onImportBackup != null)
              _MoreRow(
                icon: Icons.upload_file_outlined,
                title: 'Import backup',
                subtitle: 'Restore from backup file',
                onTap: onImportBackup!,
              ),
            if (kDebugMode && onResetSampleData != null)
              _MoreRow(
                icon: Icons.restart_alt_rounded,
                title: 'Reset sample data',
                subtitle: 'Debug mode only',
                onTap: onResetSampleData!,
                destructive: true,
              ),
          ],
        ),
      ],
    );
  }
}

class _GroupSection extends StatelessWidget {
  const _GroupSection({
    required this.title,
    required this.items,
  });

  final String title;
  final List<_MoreRow> items;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.9,
              color: t.textMuted,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: t.cardBackground,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: t.borderSubtle, width: 0.8),
          ),
          child: Column(
            children: List.generate(items.length, (i) {
              final isLast = i == items.length - 1;
              return Column(
                children: [
                  items[i],
                  if (!isLast)
                    Divider(
                      height: 1,
                      indent: 54,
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

class _MoreRow extends StatelessWidget {
  const _MoreRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final iconColor = destructive ? t.warning : t.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Icon(icon, size: 21, color: iconColor),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: destructive ? t.warning : t.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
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
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: t.textDisabled,
            ),
          ],
        ),
      ),
    );
  }
}
