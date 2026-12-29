// ignore_for_file: curly_braces_in_flow_control_structures

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../core/domain/entities.dart';
import '../core/domain/money.dart';
import '../data/seed_data.dart';
import '../data/services/backup_io.dart';
import '../data/services/data_migration_service.dart';
import '../data/services/settlement_service.dart';
import '../data/services/contact_ledger_calculator.dart';
import '../domain/repositories/repositories.dart';
import '../features/reminders/reminder_service.dart';
import '../features/reminders/reminder_model.dart';
import '../features/reminders/reminder_gateway.dart';
import '../theme/app_theme.dart';
import '../theme/app_animations.dart';
import '../features/import_notes/note_import_dialog.dart';
import '../features/shared_expenses/shared_finance_dashboard_view.dart';
import '../features/shared_expenses/shared_expense_dedup.dart';
import '../features/shared_expenses/shared_expense_models.dart';
import '../features/statements/statement_export_dialog.dart';
import '../features/budgeting/budget_models.dart';
import '../core/security/session_security_manager.dart';
import '../core/security/workspace_access_controller.dart';
import '../core/sync/sync_engine.dart';
import '../core/sync/sync_websocket_client.dart';
import '../core/workspaces/active_workspace_controller.dart';
import '../core/workspaces/local_data_migration_service.dart';
import '../features/auth/auth_session_service.dart';
import '../features/auth/auth_dialogs.dart';
import '../features/workspaces/invitation_dialogs.dart';
import '../features/workspaces/audit_log_dialog.dart';
import 'widgets/sync_status_indicator.dart';
import 'home/floating_nav_bar.dart';
import 'home/home_dashboard_widgets.dart';
import 'home/more_screen.dart';
import 'home/record_money_sheet.dart';
import 'home/reminders_screen.dart';

class UdharApp extends StatefulWidget {
  const UdharApp({super.key});

  @override
  State<UdharApp> createState() => _UdharAppState();
}

class _UdharAppState extends State<UdharApp> {
  int _selectedNav = 0;
  int _sharedInitialSection = 0;
  bool _hideBalances = false;
  List<Person> _latestPeople = const [];
  List<Workspace> _latestWorkspaces = const [];
  String _activeWorkspaceName = 'All workspaces';
  final _ledgerSearchController = TextEditingController();
  bool _resetting = false;
  bool _erasingDeviceData = false;

  String _ledgerSearchQuery = '';
  TransactionType? _ledgerFilterType;
  String _ledgerDateFilter = 'all';

  @override
  void dispose() {
    _ledgerSearchController.dispose();
    super.dispose();
  }

  Widget _buildLockedAccountGate(
    BuildContext context,
    AuthSessionService authService,
    SessionSecurityManager securityManager,
  ) {
    final owner = securityManager.activeStorageOwner;
    final restoreResult = authService.lastRestoreResult;
    final canRetry = restoreResult?.canRetry == true;
    final ownerLabel = (owner?.email != null && owner!.email!.isNotEmpty)
        ? owner.email!
        : (owner?.displayName ?? 'Previous Account');

    return Scaffold(
      backgroundColor: AppTheme.canvas,
      body: Container(
        decoration: const BoxDecoration(gradient: AppTheme.backgroundGradient),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: AppTheme.emerald.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: AppTheme.emerald.withValues(alpha: 0.4)),
                      ),
                      child: Icon(
                        canRetry
                            ? Icons.cloud_off_rounded
                            : Icons.lock_outline_rounded,
                        color: AppTheme.softEmerald,
                        size: 34,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      canRetry
                          ? 'Offline — Local Data Preserved'
                          : 'Sign In Required',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      restoreResult?.message ??
                          'Encrypted financial records on this device belong to $ownerLabel. Sign in to unlock your ledger and pending sync queue.',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                        height: 1.5,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    if (canRetry) ...[
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: ElevatedButton(
                          onPressed: () async {
                            await authService.restoreSession();
                            if (mounted) setState(() {});
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.emerald,
                            foregroundColor: const Color(0xFF06101B),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text('Retry Connection & Restore Session'),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        onPressed: () => AuthDialogs.showLoginModal(
                          context,
                          authService,
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: canRetry
                              ? Colors.white.withValues(alpha: 0.12)
                              : AppTheme.emerald,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: Text('Sign In as $ownerLabel'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: _erasingDeviceData
                          ? null
                          : () => _confirmAndEraseLockedData(
                                context,
                                securityManager,
                              ),
                      child: _erasingDeviceData
                          ? const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.redAccent,
                                  ),
                                ),
                                SizedBox(width: 8),
                                Text(
                                  'Erasing Device Data...',
                                  style: TextStyle(color: Colors.redAccent),
                                ),
                              ],
                            )
                          : const Text(
                              'Erase Local Device Data',
                              style: TextStyle(color: Colors.redAccent),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndEraseLockedData(
    BuildContext context,
    SessionSecurityManager securityManager,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Erase Local Device Data?'),
        content: const Text(
          'This will permanently delete all encrypted offline ledger records, '
          'contacts, workspaces, and pending sync queue operations stored on '
          'this device. This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('Erase Data'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(this.context);
    setState(() => _erasingDeviceData = true);
    try {
      await securityManager.eraseLockedPreviousAccountData();
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: Colors.redAccent,
            content: Text('Failed to erase device data: $e'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _erasingDeviceData = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final authService = context.watch<AuthSessionService>();
    final securityManager = context.read<SessionSecurityManager>();
    WorkspaceAccessController? accessController;
    try {
      accessController = Provider.of<WorkspaceAccessController>(context);
    } on ProviderNotFoundException {
      accessController = null;
    }
    final restrictedWorkspaceIds = authService.isAuthenticated
        ? (accessController?.restrictedWorkspaceIdsFor(
              authService.currentUser?.id,
            ) ??
            const <String>{})
        : const <String>{};
    final accessMetadataCorrupted = authService.isAuthenticated &&
        (accessController?.isAccountMetadataCorrupted(
              authService.currentUser?.id,
            ) ??
            false);
    if (!authService.isAuthenticated &&
        (securityManager.hasLockedOwnerData || _erasingDeviceData)) {
      return _buildLockedAccountGate(context, authService, securityManager);
    }

    final wide = MediaQuery.sizeOf(context).width >= 940;
    final txRepo = context.read<ITransactionRepository>();
    final personRepo = context.read<IPersonRepository>();
    final wsRepo = context.read<IWorkspaceRepository>();
    final expRepo = context.read<ISharedExpenseRepository>();
    final remRepo = context.read<IReminderRepository>();
    final billRepo = context.read<IRecurringBillRepository>();
    final budgetRepo = context.read<IBudgetRepository>();
    final setRepo = context.read<ISettlementRepository>();

    return Scaffold(
      backgroundColor: AppTheme.canvas,
      extendBody: true,
      body: Container(
        decoration: const BoxDecoration(
          gradient: AppTheme.backgroundGradient,
        ),
        child: SafeArea(
          bottom: false,
          child: Row(
            children: [
              if (wide) _buildSidebar(context),
              Expanded(
                child: FutureBuilder<List<dynamic>>(
                  future: Future.wait([
                    txRepo.getAll(),
                    personRepo.getAll(),
                    wsRepo.getAll(),
                    expRepo.getAll(),
                    remRepo.getAll(),
                    billRepo.getAll(),
                    budgetRepo.getAll(),
                    setRepo.getAll(),
                  ]),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceCard,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: AppTheme.amber.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    color: AppTheme.amber,
                                    size: 40,
                                  ),
                                  const SizedBox(height: 12),
                                  const Text(
                                    'Could not load ledger data',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '${snapshot.error}',
                                    textAlign: TextAlign.center,
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppTheme.mutedLight,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  FilledButton.icon(
                                    onPressed: () => setState(() {}),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppTheme.emerald,
                                      foregroundColor: const Color(0xFF06101B),
                                    ),
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: const Text('Retry'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    final rawTransactions =
                        snapshot.data![0] as List<LedgerTransaction>;
                    final people = snapshot.data![1] as List<Person>;
                    final rawWorkspaces = snapshot.data![2] as List<Workspace>;
                    final rawSharedExpenses =
                        snapshot.data![3] as List<SharedExpense>;
                    final rawReminders =
                        snapshot.data![4] as List<ScheduledReminder>;
                    final rawRecurringBills =
                        snapshot.data![5] as List<RecurringBill>;
                    final rawBudgets =
                        snapshot.data![6] as List<CategoryBudget>;
                    final rawSettlements =
                        snapshot.data![7] as List<Settlement>;

                    // Single shared boundary: exclude records belonging to any
                    // workspace with confirmed revoked membership for this account
                    // (or fail closed for workspace-scoped records if restriction
                    // metadata itself is corrupted/unreadable).
                    bool isAllowedWs(String? wsId) {
                      if (wsId == null) return true;
                      if (accessMetadataCorrupted) return false;
                      return !restrictedWorkspaceIds.contains(wsId);
                    }

                    final workspaces = rawWorkspaces
                        .where((w) => isAllowedWs(w.id))
                        .toList();
                    final allTransactions = rawTransactions
                        .where((t) => isAllowedWs(t.workspaceId))
                        .toList();
                    final sharedExpenses = rawSharedExpenses
                        .where((e) => isAllowedWs(e.workspaceId))
                        .toList();
                    final reminders = rawReminders
                        .where((r) => isAllowedWs(r.workspaceId))
                        .toList();
                    final recurringBills = rawRecurringBills
                        .where((b) => isAllowedWs(b.workspaceId))
                        .toList();
                    final budgets = rawBudgets
                        .where((b) => isAllowedWs(b.workspaceId))
                        .toList();
                    final settlements = rawSettlements
                        .where((s) => isAllowedWs(s.workspaceId))
                        .toList();

                    final effectiveWorkspaceName =
                        _activeWorkspaceName == 'All workspaces' ||
                                workspaces.any(
                                  (w) => w.name == _activeWorkspaceName,
                                )
                            ? _activeWorkspaceName
                            : 'All workspaces';

                    final filteredTransactions =
                        effectiveWorkspaceName == 'All workspaces'
                            ? allTransactions
                            : allTransactions.where((t) {
                                return workspaces.any((w) =>
                                    w.id == t.workspaceId &&
                                    w.name == effectiveWorkspaceName);
                              }).toList();

                    _latestPeople = people;
                    _latestWorkspaces = workspaces;

                    final showTopBar = wide ||
                        (_selectedNav != 0 &&
                            _selectedNav != 5 &&
                            _selectedNav != 6);

                    return Column(
                      children: [
                        if (showTopBar)
                          _buildTopBar(context, wide, workspaces),
                        _buildCloudWorkspaceBanner(context, authService),
                        Expanded(
                          child: _buildMainContent(
                            context,
                            wide,
                            filteredTransactions,
                            people,
                            workspaces,
                            sharedExpenses,
                            recurringBills,
                            budgets,
                            reminders,
                            settlements,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : FloatingNavigationBar(
              selectedIndex: _selectedNav,
              onSelect: (idx) => setState(() => _selectedNav = idx),
              onAddTap: () => showRecordMoneySheet(
                context,
                people: _latestPeople,
                workspaces: _latestWorkspaces,
                activeWorkspaceName: _activeWorkspaceName,
                onSaved: () {
                  if (mounted) setState(() {});
                },
              ),
            ),
    );
  }

  Widget _buildSidebar(BuildContext context) {
    return Container(
      width: 220,
      padding: const EdgeInsets.fromLTRB(18, 20, 14, 16),
      decoration: const BoxDecoration(
        color: AppTheme.darkTeal,
        border:
            Border(right: BorderSide(color: AppTheme.borderColor, width: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildBrand(),
          const SizedBox(height: 32),
          _buildNavItem(Icons.space_dashboard_outlined, 'Overview', 0),
          _buildNavItem(Icons.people_outline, 'People & ledgers', 1),
          _buildNavItem(Icons.receipt_long_outlined, 'Transactions', 4),
          _buildNavItem(Icons.call_split_outlined, 'Shared expenses', 2),
          _buildNavItem(Icons.notifications_none_rounded, 'Reminders', 6),
          _buildNavItem(Icons.grid_view_rounded, 'Workspaces', 3),
          _buildNavItem(Icons.more_horiz_rounded, 'More', 5),
          const Spacer(),
          if (kDebugMode || isBackupIoSupported)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (kDebugMode) ...[
                    const Row(
                      children: [
                        Icon(Icons.shield_outlined,
                            size: 14, color: AppTheme.brightEmerald),
                        SizedBox(width: 6),
                        Text(
                          'LOCAL PROTOTYPE',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.1,
                            color: AppTheme.brightEmerald,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Debug mode sample controls.',
                      style: TextStyle(
                          fontSize: 10, color: AppTheme.mutedLight, height: 1.3),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _resetting ? null : _confirmResetData,
                      icon: const Icon(Icons.refresh, size: 13),
                      label: Text(_resetting ? 'Resetting…' : 'Reset sample data',
                          style: const TextStyle(fontSize: 10)),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        foregroundColor: AppTheme.amber,
                      ),
                    ),
                  ],
                  if (isBackupIoSupported) ...[
                    TextButton.icon(
                      onPressed: _exportBackup,
                      icon: const Icon(Icons.download_outlined, size: 13),
                      label: const Text('Export backup',
                          style: TextStyle(fontSize: 10)),
                      style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          foregroundColor: AppTheme.mutedLight,
                          visualDensity: VisualDensity.compact),
                    ),
                    TextButton.icon(
                      onPressed: _importBackup,
                      icon: const Icon(Icons.upload_file_outlined, size: 13),
                      label: const Text('Import backup',
                          style: TextStyle(fontSize: 10)),
                      style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          foregroundColor: AppTheme.mutedLight,
                          visualDensity: VisualDensity.compact),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBrand() {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: AppTheme.emerald,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: AppTheme.emerald.withValues(alpha: 0.35),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: const Icon(Icons.account_balance_wallet_rounded,
              color: Colors.white, size: 20),
        ),
        const SizedBox(width: 10),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('udharbook',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6)),
            Text('MONEY, CLEARLY.',
                style: TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.3,
                    color: AppTheme.mutedLight)),
          ],
        ),
      ],
    );
  }

  Widget _buildNavItem(IconData icon, String text, int index) {
    final isSelected = _selectedNav == index;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          dense: true,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          selected: isSelected,
          selectedTileColor: AppTheme.glassEmerald,
          leading: Icon(
            icon,
            size: 19,
            color: isSelected ? AppTheme.brightEmerald : AppTheme.mutedLight,
          ),
          title: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? Colors.white : AppTheme.mutedLight,
            ),
          ),
          onTap: () => setState(() => _selectedNav = index),
        ),
      ),
    );
  }

  Widget _buildCloudWorkspaceBanner(
    BuildContext context,
    AuthSessionService authService,
  ) {
    if (!authService.isAuthenticated || authService.isMockSession) {
      return const SizedBox.shrink();
    }

    ActiveWorkspaceController? wsController;
    LocalDataMigrationService? migrationService;
    try {
      wsController = Provider.of<ActiveWorkspaceController>(context);
    } on ProviderNotFoundException {
      wsController = null;
    }
    try {
      migrationService = Provider.of<LocalDataMigrationService>(context, listen: false);
    } on ProviderNotFoundException {
      migrationService = null;
    }

    if (wsController == null) return const SizedBox.shrink();
    final ctrl = wsController;

    if (ctrl.status == WorkspaceInitStatus.failed ||
        ctrl.status == WorkspaceInitStatus.accessRevoked ||
        ctrl.status == WorkspaceInitStatus.sessionExpired) {
      final isSessionExpired =
          ctrl.status == WorkspaceInitStatus.sessionExpired;
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            const Icon(Icons.cloud_off_rounded,
                size: 18, color: Colors.redAccent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                ctrl.lastError ??
                    (isSessionExpired
                        ? 'Your session expired. Sign in again to resume cloud sync.'
                        : 'Cloud workspace setup could not complete. Your local data is safe.'),
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () {
                if (isSessionExpired) {
                  AuthDialogs.showLoginModal(context, authService);
                } else {
                  ctrl.initializeForCurrentSession(forceRefresh: true);
                }
              },
              child: Text(
                isSessionExpired ? 'Sign In' : 'Retry',
                style: const TextStyle(
                    color: AppTheme.softEmerald, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );
    }

    if (ctrl.status == WorkspaceInitStatus.needsSelection &&
        ctrl.workspaces.isNotEmpty) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.amber.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.amber.withValues(alpha: 0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Select an active cloud workspace for sync:',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: ctrl.workspaces
                  .map(
                    (ws) => ActionChip(
                      backgroundColor: AppTheme.emerald.withValues(alpha: 0.25),
                      side: const BorderSide(color: AppTheme.emerald),
                      label: Text(
                        ws.name,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                      onPressed: () async {
                        final ok = await ctrl.selectWorkspace(ws.id);
                        if (ok && mounted) {
                          setState(() => _activeWorkspaceName = ws.name);
                        }
                      },
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      );
    }

    if (ctrl.isReadyForCloudSync && migrationService != null) {
      final acctId = authService.currentUser?.id;
      final ws = ctrl.activeWorkspace;
      if (acctId != null && ws != null) {
        return FutureBuilder<bool>(
          future: migrationService.isPromptDismissed(
            accountId: acctId,
            targetWorkspaceId: ws.id,
          ),
          builder: (ctx, dismissedSnap) {
            if (dismissedSnap.data != false) return const SizedBox.shrink();
            return FutureBuilder<LocalDataImportSummary>(
              future: migrationService!.inspectEligibleLocalData(
                accountId: acctId,
                targetWorkspaceId: ws.id,
              ),
              builder: (ctx2, sumSnap) {
                final summary = sumSnap.data;
                if (summary == null || !summary.hasEligibleRecords) {
                  return const SizedBox.shrink();
                }
                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceCard,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: AppTheme.emerald.withValues(alpha: 0.45)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${summary.totalRecords} local-only record(s) found on this device. Nothing was uploaded automatically.',
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          OutlinedButton(
                            onPressed: () async {
                              await migrationService!.keepLocal(
                                accountId: acctId,
                                targetWorkspaceId: ws.id,
                              );
                              if (mounted) setState(() {});
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white70,
                              side: const BorderSide(color: Colors.white24),
                            ),
                            child: const Text('Keep Local'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () => _confirmImportLocalRecords(
                              migrationService: migrationService!,
                              accountId: acctId,
                              workspace: ws,
                              summary: summary,
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.emerald,
                            ),
                            child: Text('Import to ${ws.name}'),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      }
    }

    return const SizedBox.shrink();
  }

  Future<void> _confirmImportLocalRecords({
    required LocalDataMigrationService migrationService,
    required String accountId,
    required CloudWorkspaceInfo workspace,
    required LocalDataImportSummary summary,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Import into ${workspace.name}?'),
        content: Text(
          'This will queue ${summary.totalRecords} non-demo local record(s) '
          'for upload to "${workspace.name}". Demo/sample records are never '
          'uploaded and local originals remain on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.emerald),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final syncEngine = context.read<SyncEngine>();
    final result = await migrationService.importToCloudWorkspace(
      accountId: accountId,
      targetWorkspaceId: workspace.id,
    );
    if (!mounted) return;
    if (result.success) {
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.emerald,
          content: Text(
            'Queued ${result.enqueuedCount} record(s) for sync to ${workspace.name}.',
          ),
        ),
      );
      syncEngine
          .synchronize(workspace.id)
          .catchError((_) => SyncResult(success: false));
    } else {
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text(result.errorMessage ?? 'Could not import local records.'),
        ),
      );
    }
    setState(() {});
  }

  Widget _buildTopBar(
      BuildContext context, bool wide, List<Workspace> workspaces) {
    final names = ['All workspaces', ...workspaces.map((w) => w.name)];
    final value = names.contains(_activeWorkspaceName)
        ? _activeWorkspaceName
        : 'All workspaces';

    final workspaceDropdown = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          dropdownColor: AppTheme.darkTeal,
          value: value,
          isDense: true,
          items: names.map((x) {
            return DropdownMenuItem(
              value: x,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.grid_view_rounded,
                      size: 13, color: AppTheme.brightEmerald),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 140 : 120),
                    child: Text(
                      x,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
          onChanged: (v) =>
              setState(() => _activeWorkspaceName = v ?? 'All workspaces'),
        ),
      ),
    );

    final authForIndicator = context.watch<AuthSessionService>();
    ActiveWorkspaceController? wsController;
    SyncWebSocketClient? wsClient;
    try {
      wsController = Provider.of<ActiveWorkspaceController>(context);
    } on ProviderNotFoundException {
      wsController = null;
    }
    try {
      wsClient = Provider.of<SyncWebSocketClient>(context);
    } on ProviderNotFoundException {
      wsClient = null;
    }

    final resolvedActiveWsId = workspaces
            .where((w) => w.name == _activeWorkspaceName)
            .firstOrNull
            ?.id ??
        wsController?.activeWorkspaceId ??
        '';

    final syncIndicator = SyncStatusIndicator(
      syncEngine: context.watch<SyncEngine>(),
      isAuthenticated: authForIndicator.isAuthenticated,
      isSigningIn: authForIndicator.isLoading && !authForIndicator.isAuthenticated,
      workspaceController: wsController,
      wsClient: wsClient,
      activeWorkspaceId: resolvedActiveWsId,
    );

    final workspaceActions = <Widget>[
      if (workspaces.any((w) => w.name == _activeWorkspaceName)) ...[
        IconButton(
          tooltip: 'Invite member to workspace',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.group_add_rounded,
              size: 19, color: AppTheme.brightEmerald),
          onPressed: () {
            final ws =
                workspaces.firstWhere((w) => w.name == _activeWorkspaceName);
            InvitationDialogs.showInviteModal(
              context,
              workspaceId: ws.id,
              workspaceName: ws.name,
              authService: context.read<AuthSessionService>(),
            );
          },
        ),
        IconButton(
          tooltip: 'Manage workspace members',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.people_outline_rounded,
              size: 19, color: AppTheme.mutedLight),
          onPressed: () {
            final ws =
                workspaces.firstWhere((w) => w.name == _activeWorkspaceName);
            InvitationDialogs.showManageMembersModal(
              context,
              workspaceId: ws.id,
              workspaceName: ws.name,
              authService: context.read<AuthSessionService>(),
            );
          },
        ),
      ],
      IconButton(
        tooltip: 'Join workspace with code',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.vpn_key_outlined,
            size: 18, color: AppTheme.mutedLight),
        onPressed: () {
          InvitationDialogs.showJoinModal(
            context,
            authService: context.read<AuthSessionService>(),
            onJoined: () => setState(() {}),
          );
        },
      ),
    ];

    final settingsButton = PopupMenuButton<String>(
      tooltip: 'Settings & data',
      icon: const Icon(Icons.settings_outlined,
          size: 20, color: AppTheme.mutedLight),
      padding: EdgeInsets.zero,
      color: AppTheme.darkTeal,
      constraints: const BoxConstraints(),
      onSelected: (action) {
        if (action == 'export' && isBackupIoSupported) _exportBackup();
        if (action == 'import' && isBackupIoSupported) _importBackup();
        if (action == 'reset' && kDebugMode) _confirmResetData();
        if (action == 'audit_log') {
          if (workspaces.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                    'Create or join a workspace to view its audit trail.'),
              ),
            );
            return;
          }
          final ws = workspaces.firstWhere(
            (w) => w.name == _activeWorkspaceName,
            orElse: () => workspaces.first,
          );
          AuditLogDialog.show(
            context,
            workspaceId: ws.id,
            workspaceName: ws.name,
            authService: context.read<AuthSessionService>(),
          );
        }
      },
      itemBuilder: (context) => [
        if (!wide && kDebugMode)
          const PopupMenuItem(
              value: 'reset',
              child: Text('Reset sample data',
                  style: TextStyle(color: Colors.white))),
        if (isBackupIoSupported) ...[
          const PopupMenuItem(
              value: 'export',
              child: Text('Export backup',
                  style: TextStyle(color: Colors.white))),
          const PopupMenuItem(
              value: 'import',
              child: Text('Import backup',
                  style: TextStyle(color: Colors.white))),
        ],
        const PopupMenuItem(
            value: 'audit_log',
            child: Row(
              children: [
                Icon(Icons.security_rounded,
                    size: 16, color: AppTheme.softEmerald),
                SizedBox(width: 8),
                Text('Audit Trail', style: TextStyle(color: Colors.white)),
              ],
            )),
      ],
    );

    final avatarButton = Consumer<AuthSessionService>(
      builder: (context, auth, _) {
        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            if (auth.isAuthenticated) {
              AuthDialogs.showProfileModal(context, auth);
            } else {
              AuthDialogs.showLoginModal(context, auth);
            }
          },
          child: CircleAvatar(
            radius: 14,
            backgroundColor: auth.isAuthenticated
                ? AppTheme.emerald
                : AppTheme.surfaceCard,
            child: Text(
              auth.currentUser?.displayName.isNotEmpty == true
                  ? auth.currentUser!.displayName[0].toUpperCase()
                  : 'U',
              style: TextStyle(
                color: auth.isAuthenticated
                    ? Colors.white
                    : AppTheme.brightEmerald,
                fontWeight: FontWeight.bold,
                fontSize: 11,
              ),
            ),
          ),
        );
      },
    );

    if (!wide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: AppTheme.emerald,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.emerald.withValues(alpha: 0.3),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.account_balance_wallet_rounded,
                      color: Colors.white, size: 18),
                ),
                const SizedBox(width: 8),
                const Text('udharbook',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5)),
                const Spacer(),
                syncIndicator,
                const SizedBox(width: 8),
                settingsButton,
                const SizedBox(width: 8),
                avatarButton,
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Flexible(child: workspaceDropdown),
                const Spacer(),
                ...workspaceActions,
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 16, 32, 12),
      child: Row(
        children: [
          Text(_todayLabel(),
              style: const TextStyle(
                  color: AppTheme.mutedLight,
                  fontSize: 13,
                  fontWeight: FontWeight.w500)),
          const Spacer(),
          workspaceDropdown,
          const SizedBox(width: 8),
          syncIndicator,
          const SizedBox(width: 4),
          ...workspaceActions,
          if (kDebugMode) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Reset sample data',
              icon: const Icon(Icons.restart_alt_rounded,
                  size: 20, color: AppTheme.mutedLight),
              onPressed: _confirmResetData,
            ),
          ],
          settingsButton,
          const SizedBox(width: 6),
          avatarButton,
        ],
      ),
    );
  }

  String _todayLabel() {
    final d = DateTime.now();
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday'
    ];
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December'
    ];
    return '${days[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}';
  }

  Widget _buildMainContent(
    BuildContext context,
    bool wide,
    List<LedgerTransaction> transactions,
    List<Person> people,
    List<Workspace> workspaces,
    List<SharedExpense> sharedExpenses,
    List<RecurringBill> recurringBills,
    List<CategoryBudget> budgets,
    List<ScheduledReminder> reminders,
    List<Settlement> settlements,
  ) {
    final Widget page;
    if (_selectedNav == 1) {
      page = _buildPeoplePage(context, people, transactions, workspaces, wide);
    } else if (_selectedNav == 2) {
      page = _buildExpensesPage(
        context,
        transactions,
        people,
        workspaces,
        sharedExpenses,
        recurringBills,
        budgets,
        settlements,
        wide,
      );
    } else if (_selectedNav == 3) {
      page = _buildWorkspacePage(context, workspaces, wide);
    } else if (_selectedNav == 4) {
      page = _buildTransactionsPage(
          context, transactions, people, workspaces, wide);
    } else if (_selectedNav == 5) {
      final auth = context.read<AuthSessionService>();
      final syncEngine = context.read<SyncEngine>();
      final selectedWs = workspaces
          .where((w) => w.name == _activeWorkspaceName)
          .firstOrNull;
      final activeWsId = selectedWs?.id ?? 'default-workspace';
      final dueCount = reminders
          .where((r) => r.status == ReminderStatus.scheduled)
          .length;
      page = MoreScreen(
        wide: wide,
        activeWorkspaceName: _activeWorkspaceName,
        isAuthenticated: auth.isAuthenticated,
        backupSupported: isBackupIoSupported,
        hasSelectedWorkspace: selectedWs != null,
        dueRemindersCount: dueCount,
        onOpenSharedExpenses: () => setState(() {
          _sharedInitialSection = 0;
          _selectedNav = 2;
        }),
        onOpenRecurringBills: () => setState(() {
          _sharedInitialSection = 1;
          _selectedNav = 2;
        }),
        onOpenBudgets: () => setState(() {
          _sharedInitialSection = 3;
          _selectedNav = 2;
        }),
        onOpenReminders: () => setState(() => _selectedNav = 6),
        onOpenSettlements: () => setState(() {
          _sharedInitialSection = 0;
          _selectedNav = 2;
        }),
        onOpenAnalytics: () => setState(() {
          _sharedInitialSection = 3;
          _selectedNav = 2;
        }),
        onOpenStatements: () => showStatementExportDialog(
          context,
          transactions: transactions,
        ),
        onOpenImportNotes: () => showNoteImportDialog(
          context,
          people: people,
          workspaces: workspaces,
          activeWorkspaceName: _activeWorkspaceName,
          onImportSuccess: () => setState(() {}),
        ),
        onOpenRentalReceipt: () => showRecordMoneySheet(
          context,
          people: people,
          workspaces: workspaces,
          activeWorkspaceName: _activeWorkspaceName,
          initialMode: RecordMoneyMode.manual,
          initialType: TransactionType.rentPayment,
          initialDescription: 'Monthly rent',
          initialCategory: 'Rent',
          onSaved: () => setState(() {}),
        ),
        onManageWorkspaces: () => setState(() => _selectedNav = 3),
        onInviteMember: () {
          if (selectedWs == null) return;
          InvitationDialogs.showInviteModal(
            context,
            workspaceId: selectedWs.id,
            workspaceName: selectedWs.name,
            authService: auth,
          );
        },
        onManageMembers: () {
          if (selectedWs == null) return;
          InvitationDialogs.showManageMembersModal(
            context,
            workspaceId: selectedWs.id,
            workspaceName: selectedWs.name,
            authService: auth,
          );
        },
        onJoinWorkspace: () => InvitationDialogs.showJoinModal(
          context,
          authService: auth,
          onJoined: () => setState(() {}),
        ),
        onOpenProfile: () {
          if (auth.isAuthenticated) {
            AuthDialogs.showProfileModal(context, auth);
          } else {
            AuthDialogs.showLoginModal(context, auth);
          }
        },
        onOpenAuditTrail: () {
          if (workspaces.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Create or join a workspace to view its audit trail.',
                ),
              ),
            );
            return;
          }
          final ws = selectedWs ?? workspaces.first;
          AuditLogDialog.show(
            context,
            workspaceId: ws.id,
            workspaceName: ws.name,
            authService: auth,
          );
        },
        onOpenSyncStatus: () => SyncStatusIndicator.showDetailsSheet(
          context,
          syncEngine: syncEngine,
          isAuthenticated: auth.isAuthenticated,
          activeWorkspaceId: activeWsId,
        ),
        onExportBackup: isBackupIoSupported ? _exportBackup : null,
        onImportBackup: isBackupIoSupported ? _importBackup : null,
        onResetSampleData: kDebugMode ? _confirmResetData : null,
      );
    } else if (_selectedNav == 6) {
      page = RemindersScreen(
        reminders: reminders,
        people: people,
        wide: wide,
        onBack: () => setState(() => _selectedNav = 0),
        onScheduleNew: () => _showScheduleReminderDialog(
          context,
          recipientName: people.isNotEmpty ? people.first.name : '',
          amount: Money.fromRupees(1000),
          phoneNumber: people.isNotEmpty ? people.first.phone : null,
        ),
        onSendReminder: (rem) => _showReminderDialog(
          context,
          recipientName: rem.recipientName,
          amount: rem.amount,
          reason: rem.reason,
          phoneNumber: rem.recipientPhone,
        ),
        onDispatchReminder: (rem) => _dispatchAutomatedReminder(context, rem),
      );
    } else {
      page = _buildDashboardPage(
        context,
        wide,
        transactions,
        people,
        workspaces,
        reminders,
      );
    }

    return AppTabContentSwitcher(
      selectedIndex: _selectedNav,
      child: page,
    );
  }

  Widget _buildDashboardPage(
    BuildContext context,
    bool wide,
    List<LedgerTransaction> transactions,
    List<Person> people,
    List<Workspace> workspaces,
    List<ScheduledReminder> reminders,
  ) {
    final auth = context.read<AuthSessionService>();
    final syncEngine = context.read<SyncEngine>();
    final activeWsId = workspaces
            .where((w) => w.name == _activeWorkspaceName)
            .firstOrNull
            ?.id ??
        'default-workspace';

    final allPersonIds = {
      ...people.map((p) => p.id),
      ...transactions.expand((t) => t.parties.map((p) => p.personId)),
    };
    final metrics = ContactLedgerCalculator.calculateReceivableAndPayable(
      personIds: allPersonIds,
      transactions: transactions,
    );
    final hPad = wide ? 28.0 : 20.0;
    final bottomPad = wide ? 28.0 : FloatingNavigationBar.bottomClearance(context);
    final hasScheduledReminders =
        reminders.any((r) => r.status == ReminderStatus.scheduled);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(0, 0, 0, bottomPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!wide)
            StaggeredEntrance(
              baseDelay: const Duration(milliseconds: 40),
              duration: const Duration(milliseconds: 300),
              slideOffset: const Offset(0, 10),
              child: HomeHeader(
                displayName: auth.currentUser?.displayName,
                workspaces: workspaces,
                activeWorkspaceName: _activeWorkspaceName,
                onWorkspaceChanged: (name) =>
                    setState(() => _activeWorkspaceName = name),
                syncEngine: syncEngine,
                isAuthenticated: auth.isAuthenticated,
                activeWorkspaceId: activeWsId,
                horizontalPadding: hPad,
                onAvatarTap: () {
                  if (auth.isAuthenticated) {
                    AuthDialogs.showProfileModal(context, auth);
                  } else {
                    AuthDialogs.showLoginModal(context, auth);
                  }
                },
              ),
            )
          else
            const SizedBox(height: 8),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 8),
                StaggeredEntrance(
                  baseDelay: const Duration(milliseconds: 90),
                  duration: const Duration(milliseconds: 360),
                  slideOffset: const Offset(0, 14),
                  child: FinancialOverviewCard(
                    receivablePaisa: metrics.receivablePaisa,
                    payablePaisa: metrics.payablePaisa,
                    concealed: _hideBalances,
                    onTogglePrivacy: () =>
                        setState(() => _hideBalances = !_hideBalances),
                    onReceiveTap: () => setState(() => _selectedNav = 1),
                    onPayTap: () => setState(() => _selectedNav = 1),
                  ),
                ),
                const SizedBox(height: 24),
                HomeQuickActionsRow(
                  onGave: () => showRecordMoneySheet(
                    context,
                    people: people,
                    workspaces: workspaces,
                    activeWorkspaceName: _activeWorkspaceName,
                    initialMode: RecordMoneyMode.manual,
                    initialType: TransactionType.debtGiven,
                    onSaved: () => setState(() {}),
                  ),
                  onReceived: () => showRecordMoneySheet(
                    context,
                    people: people,
                    workspaces: workspaces,
                    activeWorkspaceName: _activeWorkspaceName,
                    initialMode: RecordMoneyMode.manual,
                    initialType: TransactionType.repaymentReceived,
                    onSaved: () => setState(() {}),
                  ),
                  onSplitBill: () => setState(() {
                    _sharedInitialSection = 0;
                    _selectedNav = 2;
                  }),
                  onReminders: () => setState(() => _selectedNav = 6),
                ),
                const SizedBox(height: 28),
                StaggeredEntrance(
                  baseDelay: const Duration(milliseconds: 260),
                  duration: const Duration(milliseconds: 320),
                  slideOffset: const Offset(0, 12),
                  child: RecentActivitySection(
                    transactions: transactions,
                    people: people,
                    concealed: _hideBalances,
                    onViewAll: () => setState(() => _selectedNav = 4),
                    onTransactionTap: (tx) => _showEditTransactionDialog(
                      context,
                      tx,
                      people,
                      workspaces,
                    ),
                    onEmptyRecordTap: () => showRecordMoneySheet(
                      context,
                      people: people,
                      workspaces: workspaces,
                      activeWorkspaceName: _activeWorkspaceName,
                      onSaved: () => setState(() {}),
                    ),
                  ),
                ),
                if (hasScheduledReminders) ...[
                  const SizedBox(height: 28),
                  UpcomingPaymentsSection(
                    reminders: reminders,
                    concealed: _hideBalances,
                    onViewAll: () => setState(() => _selectedNav = 6),
                    onViewReminder: (_) => setState(() => _selectedNav = 6),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPeoplePage(
    BuildContext context,
    List<Person> people,
    List<LedgerTransaction> transactions,
    List<Workspace> workspaces,
    bool wide,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPageHeader(
          'People',
          'Track open balances, repayments, and contact history.',
          action: AppScaleTap(
            onTap: () => _showAddPersonDialog(context),
            child: FilledButton.icon(
              onPressed: () => _showAddPersonDialog(context),
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 17),
              label: const Text('Add person', style: TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.interactiveBlue,
                foregroundColor: const Color(0xFF06101B),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              wide ? 28 : 20,
              0,
              wide ? 32 : 20,
              wide ? 28 : FloatingNavigationBar.bottomClearance(context),
            ),
            children: List.generate(people.length, (index) {
              final p = people[index];
              final entries = transactions
                  .where((t) => t.parties.any((x) => x.personId == p.id))
                  .toList();
              final netPaisa = ContactLedgerCalculator.calculateNetPaisa(
                personId: p.id,
                transactions: entries,
              );

              return AppStaggeredEntrance(
                index: index,
                child: Card(
                  color: AppTheme.surfaceCard,
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: AppTheme.borderColor, width: 0.8),
                  ),
                  child: ExpansionTile(
                    leading: Hero(
                      tag: 'person_avatar_${p.id}',
                      child: CircleAvatar(
                        backgroundColor: AppTheme.darkTeal,
                        child: Text(
                          p.name.isEmpty ? '?' : p.name[0].toUpperCase(),
                          style: const TextStyle(
                              color: AppTheme.brightEmerald,
                              fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    title: Text(p.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, color: Colors.white)),
                    subtitle: Text(
                      '${entries.length} ${entries.length == 1 ? 'entry' : 'entries'} • ${p.phone ?? 'No phone'}',
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.mutedLight),
                    ),
                    trailing: Text(
                      netPaisa == 0
                          ? 'Rs 0.00'
                          : '${netPaisa >= 0 ? '+' : '−'}${Money.fromPaisa(netPaisa.abs()).formatted}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: netPaisa >= 0
                            ? AppTheme.brightEmerald
                            : AppTheme.amber,
                      ),
                    ),
                    children: [
                      if (entries.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                              'No transactions recorded for this contact yet.',
                              style: TextStyle(color: AppTheme.mutedLight)),
                        )
                      else
                        ...entries.map((t) => _buildTransactionTile(t, people)),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            AppScaleTap(
                              onTap: () => _showRecordMoneyDialog(context, p,
                                  isGiving: true),
                              child: FilledButton.icon(
                                onPressed: () => _showRecordMoneyDialog(context, p,
                                    isGiving: true),
                                icon: const Icon(Icons.arrow_upward_rounded,
                                    size: 14),
                                label: const Text('Gave money'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppTheme.emerald,
                                  foregroundColor: const Color(0xFF06101B),
                                  visualDensity: VisualDensity.compact,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                            AppScaleTap(
                              onTap: () => _showRecordMoneyDialog(context, p,
                                  isGiving: false),
                              child: OutlinedButton.icon(
                                onPressed: () => _showRecordMoneyDialog(context, p,
                                    isGiving: false),
                                icon: const Icon(Icons.arrow_downward_rounded,
                                    size: 14, color: AppTheme.brightEmerald),
                                label: const Text('Received money',
                                    style: TextStyle(color: Colors.white)),
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: AppTheme.surfaceCard,
                                  side: const BorderSide(
                                      color: AppTheme.borderColor),
                                  visualDensity: VisualDensity.compact,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                            if (netPaisa != 0) ...[
                              AppScaleTap(
                                onTap: () => _confirmSettlement(
                                    context, p, Money.fromPaisa(netPaisa)),
                                child: FilledButton.tonalIcon(
                                  onPressed: () => _confirmSettlement(
                                      context, p, Money.fromPaisa(netPaisa)),
                                  icon: const Icon(Icons.check_circle_outline,
                                      size: 14),
                                  label: const Text('Settle up'),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppTheme.surfaceCardLight,
                                    foregroundColor: Colors.white,
                                    visualDensity: VisualDensity.compact,
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ],
                            if (netPaisa > 0) ...[
                              AppScaleTap(
                                onTap: () => _showScheduleReminderDialog(
                                  context,
                                  recipientName: p.name,
                                  amount: Money.fromPaisa(netPaisa),
                                  phoneNumber: p.phone,
                                ),
                                child: OutlinedButton.icon(
                                  onPressed: () => _showScheduleReminderDialog(
                                    context,
                                    recipientName: p.name,
                                    amount: Money.fromPaisa(netPaisa),
                                    phoneNumber: p.phone,
                                  ),
                                  icon: const Icon(Icons.schedule_send_rounded,
                                      size: 14, color: AppTheme.brightEmerald),
                                  label: const Text('Schedule reminder',
                                      style: TextStyle(color: Colors.white)),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: AppTheme.surfaceCard,
                                    side: const BorderSide(
                                        color: AppTheme.borderColor),
                                    visualDensity: VisualDensity.compact,
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                              AppScaleTap(
                                onTap: () => _showReminderDialog(
                                  context,
                                  recipientName: p.name,
                                  amount: Money.fromPaisa(netPaisa),
                                  phoneNumber: p.phone,
                                ),
                                child: OutlinedButton.icon(
                                  onPressed: () => _showReminderDialog(
                                    context,
                                    recipientName: p.name,
                                    amount: Money.fromPaisa(netPaisa),
                                    phoneNumber: p.phone,
                                  ),
                                  icon: const Icon(
                                      Icons.chat_bubble_outline_rounded,
                                      size: 14,
                                      color: Color(0xFF25D366)),
                                  label: const Text('Send Reminder',
                                      style: TextStyle(color: Colors.white)),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: AppTheme.surfaceCard,
                                    side: const BorderSide(
                                        color: AppTheme.borderColor),
                                    visualDensity: VisualDensity.compact,
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12)),
                                  ),
                                ),
                              ),
                            ],
                            AppScaleTap(
                              onTap: () => _showContactStatementDialog(
                                context,
                                person: p,
                                entries: entries,
                                netPaisa: netPaisa,
                              ),
                              child: OutlinedButton.icon(
                                onPressed: () => _showContactStatementDialog(
                                  context,
                                  person: p,
                                  entries: entries,
                                  netPaisa: netPaisa,
                                ),
                                icon: const Icon(Icons.receipt_long_outlined,
                                    size: 14, color: AppTheme.amber),
                                label: const Text('Statement',
                                    style: TextStyle(color: Colors.white)),
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: AppTheme.surfaceCard,
                                  side: const BorderSide(
                                      color: AppTheme.borderColor),
                                  visualDensity: VisualDensity.compact,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmSettlement(
      BuildContext context, Person person, Money balance) async {
    final contactOwes = !balance.isNegative;
    final action =
        contactOwes ? 'receive from ${person.name}' : 'pay ${person.name}';
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Settle this balance?'),
        content: Text(
            'Record ${balance.abs.formatted} to $action. This closes the current ledger balance for ${person.name}.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Confirm settlement')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final service = SettlementService(
      transactions: context.read<ITransactionRepository>(),
      settlements: context.read<ISettlementRepository>(),
    );
    final workspaces = await context.read<IWorkspaceRepository>().getAll();
    final workspaceId = workspaces
        .where((workspace) => workspace.name == _activeWorkspaceName)
        .firstOrNull
        ?.id;
    await service.settle(person.id, balance, workspaceId: workspaceId);
    if (mounted) setState(() {});
  }

  Future<void> _showContactStatementDialog(
    BuildContext context, {
    required Person person,
    required List<LedgerTransaction> entries,
    required int netPaisa,
  }) async {
    await showStatementExportDialog(
      context,
      person: person,
      transactions: entries,
    );
  }

  DataMigrationService _migrationService(BuildContext context) =>
      DataMigrationService(
        workspaces: context.read<IWorkspaceRepository>(),
        people: context.read<IPersonRepository>(),
        transactions: context.read<ITransactionRepository>(),
        sharedExpenses: context.read<ISharedExpenseRepository>(),
        settlements: context.read<ISettlementRepository>(),
      );

  Future<void> _exportBackup() async {
    try {
      final name = await _migrationService(context).downloadBackup();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Backup downloaded: $name')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Backup export failed: $error')));
      }
    }
  }

  Future<void> _importBackup() async {
    final service = _migrationService(context);
    try {
      final json = await service.pickBackupJson();
      if (json == null || !mounted) return;
      final restore = await showAppDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Import backup'),
          content: const Text(
              'Merge adds or updates records by ID. Restore replaces the data stored in this browser.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel')),
            OutlinedButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Merge')),
            FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Restore')),
          ],
        ),
      );
      if (restore == null || !mounted) return;
      final result = await service.importJson(json, merge: !restore);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Imported ${result.total} records.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Backup import failed: $error')));
      }
    }
  }

  Widget _buildExpensesPage(
    BuildContext context,
    List<LedgerTransaction> transactions,
    List<Person> people,
    List<Workspace> workspaces,
    List<SharedExpense> sharedExpenses,
    List<RecurringBill> recurringBills,
    List<CategoryBudget> budgets,
    List<Settlement> settlements,
    bool wide,
  ) {
    return SharedFinanceDashboardView(
      transactions: transactions,
      people: people,
      workspaces: workspaces,
      sharedExpenses: sharedExpenses,
      recurringBills: recurringBills,
      settlements: settlements,
      budgets: budgets,
      initialSection: _sharedInitialSection,
      activeWorkspaceName: _activeWorkspaceName,
      wide: wide,
      onDataChanged: () => setState(() {}),
    );
  }

  Widget _buildWorkspacePage(
      BuildContext context, List<Workspace> workspaces, bool wide) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPageHeader(
          'Your workspaces',
          'Organize finances across personal, household, rental, and freelance contexts.',
          action: OutlinedButton.icon(
            onPressed: () => _showAddWorkspaceDialog(context),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('New workspace'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: AppTheme.surfaceCard,
              side: const BorderSide(color: AppTheme.borderColor),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              wide ? 28 : 20,
              0,
              wide ? 32 : 20,
              wide ? 28 : FloatingNavigationBar.bottomClearance(context),
            ),
            children: workspaces.map((w) {
              final active = _activeWorkspaceName == w.name;
              final color = Color(
                  int.parse(w.color.substring(1), radix: 16) + 0xFF000000);
              return Card(
                color: AppTheme.surfaceCard,
                margin: const EdgeInsets.only(bottom: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                      color: active
                          ? AppTheme.emerald
                          : AppTheme.borderColor,
                      width: active ? 1.5 : 0.8),
                ),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: color.withValues(alpha: 0.3)),
                    ),
                    child: Icon(
                      switch (w.type) {
                        WorkspaceType.personal => Icons.person_outline,
                        WorkspaceType.household => Icons.people_outline,
                        WorkspaceType.rental => Icons.home_work_outlined,
                        WorkspaceType.freelance => Icons.laptop_mac_outlined,
                        WorkspaceType.business => Icons.business_outlined,
                      },
                      color: color,
                      size: 20,
                    ),
                  ),
                  title: Text(w.name,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          color: Colors.white)),
                  subtitle: Text(
                      '${w.type.name.toUpperCase()} • ${kIsWeb ? 'Local browser workspace' : 'Local device workspace'}',
                      style: const TextStyle(fontSize: 11, color: AppTheme.mutedLight)),
                  trailing: active
                      ? Chip(
                          label: const Text('ACTIVE',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.brightEmerald)),
                          backgroundColor: AppTheme.glassEmerald,
                          side: BorderSide(color: AppTheme.emerald.withValues(alpha: 0.5)),
                        )
                      : TextButton(
                          onPressed: () =>
                              setState(() => _activeWorkspaceName = w.name),
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.brightEmerald,
                          ),
                          child: const Text('Switch'),
                        ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildTransactionsPage(
    BuildContext context,
    List<LedgerTransaction> transactions,
    List<Person> people,
    List<Workspace> workspaces,
    bool wide,
  ) {
    final now = DateTime.now();
    final query = _ledgerSearchQuery.trim().toLowerCase();

    final filtered = transactions.where((t) {
      // Type filter
      if (_ledgerFilterType != null && t.type != _ledgerFilterType) {
        return false;
      }
      // Date filter
      if (_ledgerDateFilter == 'today') {
        if (t.date.year != now.year ||
            t.date.month != now.month ||
            t.date.day != now.day) {
          return false;
        }
      } else if (_ledgerDateFilter == 'week') {
        if (t.date.isBefore(now.subtract(const Duration(days: 7)))) {
          return false;
        }
      } else if (_ledgerDateFilter == 'month') {
        if (t.date.isBefore(now.subtract(const Duration(days: 30)))) {
          return false;
        }
      }
      // Search query
      if (query.isNotEmpty) {
        final matchesDesc = t.description.toLowerCase().contains(query);
        final matchesCat = (t.category ?? '').toLowerCase().contains(query);
        final matchesParty = t.parties.any((party) {
          final p = people.where((x) => x.id == party.personId).firstOrNull;
          return p != null && p.name.toLowerCase().contains(query);
        });
        if (!matchesDesc && !matchesCat && !matchesParty) {
          return false;
        }
      }
      return true;
    }).toList();

    filtered.sort((a, b) => b.date.compareTo(a.date));

    final totalPaisa =
        filtered.fold<int>(0, (sum, t) => sum + t.amount.paisa);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPageHeader(
          'Transaction ledger',
          '${filtered.length} entries matching filters • Total volume: ${Money.fromPaisa(totalPaisa).formatted}',
          action: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppScaleTap(
                onTap: () => showStatementExportDialog(
                  context,
                  transactions: filtered,
                ),
                child: OutlinedButton.icon(
                  onPressed: () => showStatementExportDialog(
                    context,
                    transactions: filtered,
                  ),
                  icon: const Icon(Icons.file_download_outlined,
                      size: 15, color: AppTheme.brightEmerald),
                  label: const Text('Export Statement / CSV',
                      style: TextStyle(fontSize: 12, color: Colors.white)),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: AppTheme.surfaceCard,
                    side: const BorderSide(color: AppTheme.borderColor),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              AppScaleTap(
                onTap: () => showNoteImportDialog(
                  context,
                  people: people,
                  workspaces: workspaces,
                  activeWorkspaceName: _activeWorkspaceName,
                  onImportSuccess: () => setState(() {}),
                ),
                child: FilledButton.tonalIcon(
                  onPressed: () => showNoteImportDialog(
                    context,
                    people: people,
                    workspaces: workspaces,
                    activeWorkspaceName: _activeWorkspaceName,
                    onImportSuccess: () => setState(() {}),
                  ),
                  icon: const Icon(Icons.document_scanner_rounded,
                      size: 15, color: AppTheme.brightEmerald),
                  label: const Text('Import Keep / Notes',
                      style: TextStyle(fontSize: 12)),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.glassEmerald,
                    foregroundColor: Colors.white,
                    side: BorderSide(
                        color: AppTheme.brightEmerald.withValues(alpha: 0.3)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: () =>
                    _showAddTransactionDialog(context, people, workspaces),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Add transaction'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  foregroundColor: const Color(0xFF06101B),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ),
        // Search & Filter Bar
        Padding(
          padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 0, wide ? 32 : 16, 12),
          child: Column(
            children: [
              // Search input
              Container(
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.surfaceCard,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.borderColor),
                ),
                child: TextField(
                  controller: _ledgerSearchController,
                  style: const TextStyle(fontSize: 13, color: Colors.white),
                  onChanged: (val) =>
                      setState(() => _ledgerSearchQuery = val),
                  decoration: InputDecoration(
                    hintText:
                        'Search by note, description, category, or person…',
                    hintStyle: const TextStyle(
                        fontSize: 12, color: AppTheme.mutedLight),
                    prefixIcon: const Icon(Icons.search_rounded,
                        size: 18, color: AppTheme.brightEmerald),
                    suffixIcon: _ledgerSearchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded,
                                size: 16, color: AppTheme.mutedLight),
                            onPressed: () {
                              _ledgerSearchController.clear();
                              setState(() => _ledgerSearchQuery = '');
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                        vertical: 11, horizontal: 12),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Type and Date Filter Chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // Date filters
                    _buildFilterChip(
                      label: 'All Time',
                      isSelected: _ledgerDateFilter == 'all',
                      onTap: () =>
                          setState(() => _ledgerDateFilter = 'all'),
                    ),
                    const SizedBox(width: 6),
                    _buildFilterChip(
                      label: 'Today',
                      isSelected: _ledgerDateFilter == 'today',
                      onTap: () =>
                          setState(() => _ledgerDateFilter = 'today'),
                    ),
                    const SizedBox(width: 6),
                    _buildFilterChip(
                      label: '7 Days',
                      isSelected: _ledgerDateFilter == 'week',
                      onTap: () =>
                          setState(() => _ledgerDateFilter = 'week'),
                    ),
                    const SizedBox(width: 6),
                    _buildFilterChip(
                      label: '30 Days',
                      isSelected: _ledgerDateFilter == 'month',
                      onTap: () =>
                          setState(() => _ledgerDateFilter = 'month'),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      height: 20,
                      width: 1,
                      color: AppTheme.borderColor,
                    ),
                    const SizedBox(width: 12),
                    // Type filters
                    _buildFilterChip(
                      label: 'All Types',
                      isSelected: _ledgerFilterType == null,
                      onTap: () =>
                          setState(() => _ledgerFilterType = null),
                    ),
                    const SizedBox(width: 6),
                    _buildFilterChip(
                      label: 'Debt Given',
                      icon: Icons.north_east_rounded,
                      isSelected:
                          _ledgerFilterType == TransactionType.debtGiven,
                      onTap: () => setState(() => _ledgerFilterType =
                          _ledgerFilterType == TransactionType.debtGiven
                              ? null
                              : TransactionType.debtGiven),
                    ),
                    const SizedBox(width: 6),
                    _buildFilterChip(
                      label: 'Repayment Received',
                      icon: Icons.south_west_rounded,
                      isSelected: _ledgerFilterType ==
                          TransactionType.repaymentReceived,
                      onTap: () => setState(() => _ledgerFilterType =
                          _ledgerFilterType ==
                                  TransactionType.repaymentReceived
                              ? null
                              : TransactionType.repaymentReceived),
                    ),
                    const SizedBox(width: 6),
                    _buildFilterChip(
                      label: 'Shared Bill',
                      icon: Icons.call_split_rounded,
                      isSelected:
                          _ledgerFilterType == TransactionType.sharedExpense,
                      onTap: () => setState(() => _ledgerFilterType =
                          _ledgerFilterType == TransactionType.sharedExpense
                              ? null
                              : TransactionType.sharedExpense),
                    ),
                    const SizedBox(width: 6),
                    _buildFilterChip(
                      label: 'Rent',
                      icon: Icons.home_work_outlined,
                      isSelected:
                          _ledgerFilterType == TransactionType.rentPayment,
                      onTap: () => setState(() => _ledgerFilterType =
                          _ledgerFilterType == TransactionType.rentPayment
                              ? null
                              : TransactionType.rentPayment),
                    ),
                    const SizedBox(width: 6),
                    _buildFilterChip(
                      label: 'Expense',
                      icon: Icons.receipt_long_outlined,
                      isSelected:
                          _ledgerFilterType == TransactionType.expense,
                      onTap: () => setState(() => _ledgerFilterType =
                          _ledgerFilterType == TransactionType.expense
                              ? null
                              : TransactionType.expense),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Transactions List
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceCard,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppTheme.borderColor),
                          ),
                          child: const Icon(Icons.receipt_long_outlined,
                              size: 26, color: AppTheme.mutedLight),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'No transactions match your search or filter.',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.white),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Try resetting the filters or add a new transaction above.',
                          style: TextStyle(
                              fontSize: 11, color: AppTheme.mutedLight),
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton(
                          onPressed: () {
                            _ledgerSearchController.clear();
                            setState(() {
                              _ledgerSearchQuery = '';
                              _ledgerFilterType = null;
                              _ledgerDateFilter = 'all';
                            });
                          },
                          child: const Text('Reset filters'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    wide ? 28 : 20,
                    0,
                    wide ? 32 : 20,
                    wide ? 28 : FloatingNavigationBar.bottomClearance(context),
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (context, idx) {
                    final t = filtered[idx];
                    return _buildEditableTransactionTile(
                        context, t, people, workspaces);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    return AppScaleTap(
      onTap: onTap,
      pressedScale: 0.94,
      child: AnimatedContainer(
        duration: AppMotion.shortDuration,
        curve: AppMotion.curveEnter,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.glassEmerald
              : AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? AppTheme.brightEmerald.withValues(alpha: 0.6)
                : AppTheme.borderColor,
            width: isSelected ? 1.2 : 0.8,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppTheme.emerald.withValues(alpha: 0.2),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13,
                color: isSelected ? AppTheme.brightEmerald : AppTheme.mutedLight,
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : AppTheme.mutedLight,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditableTransactionTile(
    BuildContext context,
    LedgerTransaction t,
    List<Person> people,
    List<Workspace> workspaces,
  ) {
    final party = t.parties.isEmpty
        ? null
        : people.where((p) => p.id == t.parties.first.personId).firstOrNull;
    final ws = t.workspaceId == null
        ? null
        : workspaces.where((w) => w.id == t.workspaceId).firstOrNull;
    final negative = [
      TransactionType.expense,
      TransactionType.debtGiven,
      TransactionType.repaymentGiven,
    ].contains(t.type);

    return AppScaleTap(
      onTap: () =>
          _showEditTransactionDialog(context, t, people, workspaces),
      pressedScale: 0.98,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.borderColor, width: 0.8),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: negative
                    ? AppTheme.amber.withValues(alpha: 0.15)
                    : AppTheme.glassEmerald,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: negative
                      ? AppTheme.amber.withValues(alpha: 0.3)
                      : AppTheme.borderColor,
                ),
              ),
              child: Icon(
                switch (t.type) {
                  TransactionType.debtGiven => Icons.north_east_rounded,
                  TransactionType.repaymentReceived => Icons.south_west_rounded,
                  TransactionType.rentPayment => Icons.home_work_outlined,
                  TransactionType.sharedExpense => Icons.call_split_rounded,
                  _ => Icons.receipt_long_outlined,
                },
                color: negative ? AppTheme.amber : AppTheme.brightEmerald,
                size: 19,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.description,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Text(
                        '${party?.name ?? t.category ?? t.type.name} • ${_formatDate(t.date)}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.mutedLight,
                        ),
                      ),
                      if (ws != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.darkTeal,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            ws.name,
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.mutedLight,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${negative ? '−' : '+'}${t.amount.formatted}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: negative ? AppTheme.amber : AppTheme.brightEmerald,
                  ),
                ),
                const SizedBox(height: 2),
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.edit_outlined,
                        size: 11, color: AppTheme.mutedLight),
                    SizedBox(width: 2),
                    Text(
                      'Edit',
                      style:
                          TextStyle(fontSize: 10, color: AppTheme.mutedLight),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showEditTransactionDialog(
    BuildContext context,
    LedgerTransaction t,
    List<Person> people,
    List<Workspace> workspaces,
  ) async {
    final expRepo = context.read<ISharedExpenseRepository>();
    final txRepoForLink = context.read<ITransactionRepository>();
    final workspaceExpenses = await expRepo.getAll(workspaceId: t.workspaceId);
    final workspaceTransactions =
        await txRepoForLink.getAll(workspaceId: t.workspaceId);
    if (!context.mounted) return;

    final linkResolution = resolveSharedExpenseLinkForTransaction(
      transaction: t,
      workspaceExpenses: workspaceExpenses,
      workspaceTransactions: workspaceTransactions,
    );
    final hasMultipleParties = t.parties.length > 1;
    final isExplicitlyLinked =
        linkResolution.status == LegacyExpenseLinkStatus.explicit;
    final isUniquelyLegacyLinked =
        linkResolution.status == LegacyExpenseLinkStatus.legacyUnique;
    final isAmbiguousLegacyLink =
        linkResolution.status == LegacyExpenseLinkStatus.ambiguous;
    final isLinkedToSharedExpense = isExplicitlyLinked;
    final lockAllEdits = isUniquelyLegacyLinked || isAmbiguousLegacyLink;
    final lockFinancialFields =
        hasMultipleParties || isLinkedToSharedExpense || lockAllEdits;

    final descCtrl = TextEditingController(text: t.description);
    final initialAmountText = t.amount.toDecimalString();
    final amtCtrl = TextEditingController(text: initialAmountText);
    TransactionType selectedType = t.type;
    String? selectedPersonId =
        t.parties.isNotEmpty ? t.parties.first.personId : null;
    String? selectedWorkspaceId = t.workspaceId;
    bool isSaving = false;

    await showAppDialog(
      context: context,
      builder: (dialogCtx) => _DialogControllerScope(
        controllers: [descCtrl, amtCtrl],
        builder: (_) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: AppTheme.darkTeal,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(color: AppTheme.borderColor),
            ),
            title: Row(
              children: [
                const Icon(Icons.edit_rounded,
                    size: 20, color: AppTheme.brightEmerald),
                const SizedBox(width: 10),
                const Text('Edit Transaction',
                    style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close,
                      size: 18, color: AppTheme.mutedLight),
                  onPressed: () => Navigator.pop(dialogCtx),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (lockFinancialFields) ...[
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.amber.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppTheme.amber.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Text(
                          isAmbiguousLegacyLink
                              ? 'This transaction matches multiple shared expenses. Editing is locked to avoid double-counting or corrupting allocations.'
                              : isUniquelyLegacyLinked
                                  ? 'This legacy transaction is paired with an unlinked shared expense. Editing is disabled here to prevent duplicate charges or stale sync updates.'
                                  : isLinkedToSharedExpense
                                      ? 'This transaction is linked to a shared expense. Only the description can be edited here to keep allocations consistent.'
                                      : 'This transaction has multiple parties. Only the description can be edited here to keep party allocations consistent.',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.amber,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                    const Text('Description / Note',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: descCtrl,
                      enabled: !lockAllEdits,
                      style:
                          const TextStyle(fontSize: 13, color: Colors.white),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text('Amount (Rs)',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: amtCtrl,
                      enabled: !lockFinancialFields,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      style:
                          const TextStyle(fontSize: 13, color: Colors.white),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        prefixText: 'Rs ',
                        prefixStyle: const TextStyle(
                            color: AppTheme.brightEmerald,
                            fontWeight: FontWeight.bold),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text('Transaction Type',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<TransactionType>(
                      initialValue: selectedType,
                      dropdownColor: AppTheme.darkTeal,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                      items: [
                        TransactionType.debtGiven,
                        TransactionType.repaymentReceived,
                        TransactionType.sharedExpense,
                        TransactionType.rentPayment,
                        TransactionType.expense,
                        TransactionType.income,
                      ].map((type) {
                        return DropdownMenuItem(
                          value: type,
                          child: Text(type.name,
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.white)),
                        );
                      }).toList(),
                      onChanged: lockFinancialFields
                          ? null
                          : (val) {
                              if (val != null) {
                                setDialogState(() => selectedType = val);
                              }
                            },
                    ),
                    const SizedBox(height: 14),
                    const Text('Associated Contact',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String?>(
                      initialValue: selectedPersonId,
                      dropdownColor: AppTheme.darkTeal,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None / General',
                              style: TextStyle(
                                  fontSize: 12, color: AppTheme.mutedLight)),
                        ),
                        ...people.map((p) {
                          return DropdownMenuItem<String?>(
                            value: p.id,
                            child: Text(p.name,
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.white)),
                          );
                        }),
                      ],
                      onChanged: lockFinancialFields
                          ? null
                          : (val) {
                              setDialogState(() => selectedPersonId = val);
                            },
                    ),
                    const SizedBox(height: 14),
                    const Text('Workspace',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String?>(
                      initialValue: selectedWorkspaceId,
                      dropdownColor: AppTheme.darkTeal,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Default / Global',
                              style: TextStyle(
                                  fontSize: 12, color: AppTheme.mutedLight)),
                        ),
                        ...workspaces.map((w) {
                          return DropdownMenuItem<String?>(
                            value: w.id,
                            child: Text(w.name,
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.white)),
                          );
                        }),
                      ],
                      onChanged: lockFinancialFields
                          ? null
                          : (val) {
                              setDialogState(() => selectedWorkspaceId = val);
                            },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton.icon(
                icon: const Icon(Icons.delete_outline_rounded,
                    size: 16, color: AppTheme.amber),
                label: const Text('Delete',
                    style: TextStyle(color: AppTheme.amber)),
                onPressed: () {
                  Navigator.pop(dialogCtx);
                  _confirmDeleteTransaction(context, t);
                },
              ),
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  foregroundColor: const Color(0xFF06101B),
                ),
                onPressed: (lockAllEdits || isSaving)
                    ? null
                    : () async {
                  final desc = descCtrl.text.trim();
                  if (desc.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text('Please enter a valid description.')),
                    );
                    return;
                  }

                  final amountInput = amtCtrl.text.trim();
                  final Money newAmount;
                  if (lockFinancialFields || amountInput == initialAmountText) {
                    newAmount = t.amount;
                  } else {
                    final parsed = Money.tryParsePkr(amountInput);
                    if (parsed == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Enter a positive PKR amount with up to 2 decimal places.',
                          ),
                        ),
                      );
                      return;
                    }
                    newAmount = parsed;
                  }

                  final txRepo = context.read<ITransactionRepository>();

                  final List<TransactionParty> updatedParties;
                  if (lockFinancialFields) {
                    // Preserve exact party list, roles, ordering, and paisa allocations.
                    updatedParties = List<TransactionParty>.of(t.parties);
                  } else if (selectedPersonId == null) {
                    updatedParties = const [];
                  } else if (t.parties.length == 1) {
                    final first = t.parties.first;
                    final financialUnchanged = newAmount == t.amount &&
                        selectedType == t.type &&
                        selectedWorkspaceId == t.workspaceId &&
                        selectedPersonId == first.personId;
                    updatedParties = [
                      TransactionParty(
                        personId: selectedPersonId!,
                        role: first.role,
                        // Preserve exact allocation (including null or custom amount
                        // differing from total) when only description changed.
                        amount: financialUnchanged ? first.amount : newAmount,
                      ),
                    ];
                  } else {
                    updatedParties = [
                      TransactionParty(
                        personId: selectedPersonId!,
                        role: PartyRole.participant,
                        amount: newAmount,
                      ),
                    ];
                  }

                  final updated = LedgerTransaction(
                    id: t.id,
                    workspaceId:
                        lockFinancialFields ? t.workspaceId : selectedWorkspaceId,
                    type: lockFinancialFields ? t.type : selectedType,
                    description: desc,
                    amount: newAmount,
                    date: t.date,
                    paymentMethod: t.paymentMethod,
                    status: t.status,
                    category: t.category,
                    createdBy: t.createdBy,
                    createdAt: t.createdAt,
                    updatedAt: DateTime.now().toUtc(),
                    parties: updatedParties,
                    relatedTransactionId: t.relatedTransactionId,
                    notes: t.notes,
                    isDemo: t.isDemo,
                  );

                  final messenger = ScaffoldMessenger.of(context);
                  setDialogState(() => isSaving = true);
                  try {
                    await txRepo.save(updated);
                    if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                    if (mounted) {
                      setState(() {});
                      messenger.showSnackBar(
                        const SnackBar(
                            content: Text('Transaction updated successfully.')),
                      );
                    }
                  } catch (e) {
                    if (dialogCtx.mounted) {
                      setDialogState(() => isSaving = false);
                    }
                    if (context.mounted) {
                      messenger.showSnackBar(
                        SnackBar(
                            content: Text('Could not update transaction: $e')),
                      );
                    }
                  }
                },
                child: Text(isSaving ? 'Saving…' : 'Save Changes'),
              ),
            ],
          );
        },
        ),
      ),
    );
  }

  Future<void> _confirmDeleteTransaction(
    BuildContext context,
    LedgerTransaction t,
  ) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Transaction?'),
        content: Text(
          'Are you sure you want to delete "${t.description}" (${t.amount.formatted})? This will update the ledger and cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.amber),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Transaction'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    final txRepo = context.read<ITransactionRepository>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await txRepo.delete(t.id);
      if (mounted) {
        setState(() {});
        messenger.showSnackBar(
          SnackBar(
            content: Text('Deleted transaction: ${t.description}'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Could not delete transaction: $e')),
        );
      }
    }
  }

  Future<void> _showAddTransactionDialog(
    BuildContext context,
    List<Person> people,
    List<Workspace> workspaces,
  ) async {
    final descCtrl = TextEditingController();
    final amtCtrl = TextEditingController();
    TransactionType selectedType = TransactionType.debtGiven;
    String? selectedPersonId = people.isNotEmpty ? people.first.id : null;
    String? selectedWorkspaceId = workspaces
        .where((w) => w.name == _activeWorkspaceName)
        .firstOrNull
        ?.id;
    bool isSaving = false;

    await showAppDialog(
      context: context,
      builder: (dialogCtx) => _DialogControllerScope(
        controllers: [descCtrl, amtCtrl],
        builder: (_) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: AppTheme.darkTeal,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(color: AppTheme.borderColor),
            ),
            title: Row(
              children: [
                const Icon(Icons.add_circle_outline_rounded,
                    size: 20, color: AppTheme.brightEmerald),
                const SizedBox(width: 10),
                const Text('New Transaction',
                    style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close,
                      size: 18, color: AppTheme.mutedLight),
                  onPressed: () => Navigator.pop(dialogCtx),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Description / Purpose',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: descCtrl,
                      style:
                          const TextStyle(fontSize: 13, color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'e.g. Lunch money, Freelance fee, Borrowed',
                        hintStyle: const TextStyle(
                            fontSize: 12, color: AppTheme.mutedLight),
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text('Amount (Rs)',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: amtCtrl,
                      keyboardType: TextInputType.number,
                      style:
                          const TextStyle(fontSize: 13, color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'e.g. 5000',
                        hintStyle: const TextStyle(
                            fontSize: 12, color: AppTheme.mutedLight),
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        prefixText: 'Rs ',
                        prefixStyle: const TextStyle(
                            color: AppTheme.brightEmerald,
                            fontWeight: FontWeight.bold),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text('Transaction Type',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<TransactionType>(
                      initialValue: selectedType,
                      dropdownColor: AppTheme.darkTeal,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                      items: [
                        TransactionType.debtGiven,
                        TransactionType.repaymentReceived,
                        TransactionType.sharedExpense,
                        TransactionType.rentPayment,
                        TransactionType.expense,
                        TransactionType.income,
                      ].map((type) {
                        return DropdownMenuItem(
                          value: type,
                          child: Text(type.name,
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.white)),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedType = val);
                        }
                      },
                    ),
                    const SizedBox(height: 14),
                    const Text('Contact Person',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String?>(
                      initialValue: selectedPersonId,
                      dropdownColor: AppTheme.darkTeal,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('None / General',
                              style: TextStyle(
                                  fontSize: 12, color: AppTheme.mutedLight)),
                        ),
                        ...people.map((p) {
                          return DropdownMenuItem<String?>(
                            value: p.id,
                            child: Text(p.name,
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.white)),
                          );
                        }),
                      ],
                      onChanged: (val) {
                        setDialogState(() => selectedPersonId = val);
                      },
                    ),
                    const SizedBox(height: 14),
                    const Text('Workspace',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String?>(
                      initialValue: selectedWorkspaceId,
                      dropdownColor: AppTheme.darkTeal,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: AppTheme.surfaceCard,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: AppTheme.borderColor),
                        ),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Default / Global',
                              style: TextStyle(
                                  fontSize: 12, color: AppTheme.mutedLight)),
                        ),
                        ...workspaces.map((w) {
                          return DropdownMenuItem<String?>(
                            value: w.id,
                            child: Text(w.name,
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.white)),
                          );
                        }),
                      ],
                      onChanged: (val) {
                        setDialogState(() => selectedWorkspaceId = val);
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  foregroundColor: const Color(0xFF06101B),
                ),
                onPressed: isSaving
                    ? null
                    : () async {
                  final desc = descCtrl.text.trim();
                  final newAmount = Money.tryParsePkr(amtCtrl.text.trim());
                  if (desc.isEmpty || newAmount == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text(
                              'Please enter a valid description and positive PKR amount.')),
                    );
                    return;
                  }

                  final txRepo = context.read<ITransactionRepository>();

                  final newTx = LedgerTransaction(
                    workspaceId: selectedWorkspaceId,
                    type: selectedType,
                    description: desc,
                    amount: newAmount,
                    parties: selectedPersonId != null
                        ? [
                            TransactionParty(
                              personId: selectedPersonId!,
                              role: PartyRole.participant,
                              amount: newAmount,
                            ),
                          ]
                        : const [],
                  );

                  final messenger = ScaffoldMessenger.of(context);
                  setDialogState(() => isSaving = true);
                  try {
                    await txRepo.save(newTx);
                    if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                    if (mounted) {
                      setState(() {});
                      messenger.showSnackBar(
                        SnackBar(
                            content: Text(
                                'Added transaction: $desc (${newAmount.formatted})')),
                      );
                    }
                  } catch (e) {
                    if (dialogCtx.mounted) {
                      setDialogState(() => isSaving = false);
                    }
                    if (context.mounted) {
                      messenger.showSnackBar(
                        SnackBar(
                            content: Text('Could not add transaction: $e')),
                      );
                    }
                  }
                },
                child: Text(isSaving ? 'Adding…' : 'Add Transaction'),
              ),
            ],
          );
        },
        ),
      ),
    );
  }

  Widget _buildTransactionTile(LedgerTransaction t, List<Person> people) {
    final party = t.parties.isEmpty
        ? null
        : people.where((p) => p.id == t.parties.first.personId).firstOrNull;
    final negative = [
      TransactionType.expense,
      TransactionType.debtGiven,
      TransactionType.repaymentGiven
    ].contains(t.type);

    return AppScaleTap(
      pressedScale: 0.98,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.borderColor, width: 0.8),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color:
                    negative ? AppTheme.amber.withValues(alpha: 0.15) : AppTheme.glassEmerald,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: negative ? AppTheme.amber.withValues(alpha: 0.3) : AppTheme.borderColor,
                ),
              ),
              child: Icon(
                switch (t.type) {
                  TransactionType.debtGiven => Icons.north_east_rounded,
                  TransactionType.repaymentReceived => Icons.south_west_rounded,
                  TransactionType.rentPayment => Icons.home_work_outlined,
                  TransactionType.sharedExpense => Icons.call_split_rounded,
                  _ => Icons.receipt_long_outlined,
                },
                color:
                    negative ? AppTheme.amber : AppTheme.brightEmerald,
                size: 18,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.description,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 13, color: Colors.white),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 3),
                  Text(
                    '${party?.name ?? t.category ?? t.type.name} • ${_formatDate(t.date)}',
                    style:
                        const TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                  ),
                ],
              ),
            ),
            Text(
              '${negative ? '−' : '+'}${t.amount.formatted}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color:
                    negative ? AppTheme.amber : AppTheme.brightEmerald,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPageHeader(String title, String subtitle, {Widget? action}) {
    final wide = MediaQuery.sizeOf(context).width >= 940;
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Colors.white)),
        const SizedBox(height: 4),
        Text(subtitle,
            style: const TextStyle(fontSize: 12, color: AppTheme.mutedLight)),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 4, wide ? 32 : 16, 16),
      child: wide
          ? Row(
              children: [
                Expanded(child: titleBlock),
                if (action != null) ...[
                  const SizedBox(width: 12),
                  action,
                ],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleBlock,
                if (action != null) ...[
                  const SizedBox(height: 12),
                  action,
                ],
              ],
            ),
    );
  }

  String _formatDate(DateTime d) {
    final diff = DateTime.now().difference(d).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat('d MMM').format(d);
  }

  // Dialogs & Actions
  Future<void> _showAddPersonDialog(BuildContext context) async {
    final name = await _promptString(context, 'Add contact name');
    if (name != null && name.trim().isNotEmpty && context.mounted) {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await context.read<IPersonRepository>().save(Person(name: name.trim()));
        if (mounted) setState(() {});
      } catch (e) {
        if (context.mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Could not save contact: $e')),
          );
        }
      }
    }
  }

  Future<void> _showRecordMoneyDialog(BuildContext context, Person person,
      {required bool isGiving}) async {
    final amountController = TextEditingController();
    final descriptionController = TextEditingController(
        text: isGiving ? 'Debt given' : 'Repayment received');
    bool isSaving = false;
    String? errorText;

    await showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => _DialogControllerScope(
        controllers: [amountController, descriptionController],
        builder: (_) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(
                '${isGiving ? "Give money to" : "Receive money from"} ${person.name}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: amountController,
                  enabled: !isSaving,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  autofocus: true,
                  decoration: const InputDecoration(
                      prefixText: 'Rs ', labelText: 'Amount in Rupees'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descriptionController,
                  enabled: !isSaving,
                  decoration:
                      const InputDecoration(labelText: 'Description / Note'),
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errorText!,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel')),
              FilledButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        final amount =
                            Money.tryParsePkr(amountController.text.trim());
                        final desc = descriptionController.text.trim();
                        if (amount == null || desc.isEmpty) {
                          setDialogState(() {
                            errorText =
                                'Please enter a valid positive PKR amount and description.';
                          });
                          return;
                        }
                        final tx = LedgerTransaction(
                          type: isGiving
                              ? TransactionType.debtGiven
                              : TransactionType.repaymentReceived,
                          description: desc,
                          amount: amount,
                          parties: [
                            TransactionParty(
                              personId: person.id,
                              role: isGiving
                                  ? PartyRole.recipient
                                  : PartyRole.payer,
                            ),
                          ],
                        );
                        final txRepo = context.read<ITransactionRepository>();
                        final messenger = ScaffoldMessenger.of(context);
                        setDialogState(() {
                          isSaving = true;
                          errorText = null;
                        });
                        try {
                          await txRepo.save(tx);
                          if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                          if (mounted) {
                            setState(() {});
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${isGiving ? "Recorded loan" : "Recorded repayment"}: ${amount.formatted}',
                                ),
                              ),
                            );
                          }
                        } catch (e) {
                          if (dialogCtx.mounted) {
                            setDialogState(() {
                              isSaving = false;
                              errorText = 'Could not save ledger entry: $e';
                            });
                          }
                        }
                      },
                style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.emerald),
                child: Text(isSaving ? 'Saving…' : 'Save Entry'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAddWorkspaceDialog(BuildContext context) async {
    final name = await _promptString(
        context, 'Workspace name (e.g. Flat, Office, Freelance)');
    if (name != null && name.trim().isNotEmpty && context.mounted) {
      final messenger = ScaffoldMessenger.of(context);
      final ws = Workspace(
        name: name.trim(),
        type: WorkspaceType.household,
        color: '#18765E',
      );
      try {
        await context.read<IWorkspaceRepository>().save(ws);
        if (mounted) setState(() => _activeWorkspaceName = name.trim());
      } catch (e) {
        if (context.mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Could not create workspace: $e')),
          );
        }
      }
    }
  }

  Future<void> _confirmResetData() async {
    if (!kDebugMode) return;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset Sample Data?'),
        content: const Text(
            'This will reset your local database and restore the realistic Pakistani sample financial records.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB55D28)),
            child: const Text('Reset'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final messenger = ScaffoldMessenger.of(context);
      final pRepo = context.read<IPersonRepository>();
      final tRepo = context.read<ITransactionRepository>();
      final wRepo = context.read<IWorkspaceRepository>();
      final eRepo = context.read<ISharedExpenseRepository>();
      final sRepo = context.read<ISettlementRepository>();
      final remRepo = context.read<IReminderRepository>();
      final billRepo = context.read<IRecurringBillRepository>();
      final budgetRepo = context.read<IBudgetRepository>();
      setState(() => _resetting = true);
      try {
        await SeedData.reset(
          people: pRepo,
          transactions: tRepo,
          workspaces: wRepo,
          expenses: eRepo,
          settlements: sRepo,
          reminders: remRepo,
          recurringBills: billRepo,
          budgets: budgetRepo,
        );
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('Sample data successfully restored.')),
          );
        }
      } catch (e) {
        if (mounted) {
          messenger.showSnackBar(
            SnackBar(content: Text('Could not reset sample data: $e')),
          );
        }
      } finally {
        if (mounted) setState(() => _resetting = false);
      }
    }
  }

  Future<String?> _promptString(BuildContext context, String title) async {
    final ctrl = TextEditingController();
    return showAppDialog<String>(
      context: context,
      builder: (ctx) => _DialogControllerScope(
        controllers: [ctrl],
        builder: (_) => AlertDialog(
          title: Text(title),
          content: TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'Enter text')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald),
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showReminderDialog(
    BuildContext context, {
    required String recipientName,
    required Money amount,
    String? reason,
    String? phoneNumber,
  }) async {
    const reminderService = ReminderService();
    var language = ReminderLanguage.english;
    final messageCtrl = TextEditingController(
      text: reminderService.generateMessage(
        recipientName: recipientName,
        amount: amount,
        reason: reason,
        language: language,
      ),
    );

    await showAppDialog<void>(
      context: context,
      builder: (ctx) => _DialogControllerScope(
        controllers: [messageCtrl],
        builder: (_) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          void updateLang(ReminderLanguage newLang) {
            setDialogState(() {
              language = newLang;
              messageCtrl.text = reminderService.generateMessage(
                recipientName: recipientName,
                amount: amount,
                reason: reason,
                language: language,
              );
            });
          }

          return AlertDialog(
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTheme.glassEmerald,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.borderColor),
                  ),
                  child: const Icon(Icons.share_rounded,
                      color: AppTheme.brightEmerald, size: 18),
                ),
                const SizedBox(width: 10),
                Text('Remind $recipientName',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white)),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('Language: ',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                      const Spacer(),
                      SegmentedButton<ReminderLanguage>(
                        segments: const [
                          ButtonSegment(
                            value: ReminderLanguage.english,
                            label: Text('English',
                                style: TextStyle(fontSize: 11)),
                          ),
                          ButtonSegment(
                            value: ReminderLanguage.romanUrdu,
                            label: Text('Roman Urdu',
                                style: TextStyle(fontSize: 11)),
                          ),
                        ],
                        selected: {language},
                        onSelectionChanged: (val) {
                          if (val.isNotEmpty) updateLang(val.first);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Message Preview (editable):',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.mutedLight)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: messageCtrl,
                    maxLines: 4,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: AppTheme.deepTeal,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppTheme.borderColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppTheme.borderColor),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy Text'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: AppTheme.borderColor),
                ),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: messageCtrl.text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Reminder copied to clipboard!')),
                  );
                  Navigator.pop(ctx);
                },
              ),
              FilledButton.icon(
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                label: const Text('Open WhatsApp'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF25D366),
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  final uri = reminderService.buildWhatsAppUri(
                    message: messageCtrl.text,
                    phoneNumber: phoneNumber,
                  );
                  var launched = false;
                  try {
                    launched = await launchUrl(
                      uri,
                      mode: LaunchMode.externalApplication,
                    );
                  } catch (_) {
                    launched = false;
                  }
                  if (!launched) {
                    await Clipboard.setData(
                      ClipboardData(text: messageCtrl.text),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Could not launch WhatsApp. Reminder copied to clipboard.',
                          ),
                        ),
                      );
                    }
                  } else if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Opened WhatsApp reminder draft.'),
                      ),
                    );
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          );
        },
        ),
      ),
    );
  }

  Future<void> _dispatchAutomatedReminder(
      BuildContext context, ScheduledReminder reminder) async {
    const service = ReminderService();
    final remRepo = context.read<IReminderRepository>();
    final messenger = ScaffoldMessenger.of(context);

    final msg = service.generateMessage(
      recipientName: reminder.recipientName,
      amount: reminder.amount,
      reason: reminder.reason,
      referenceId: reminder.referenceId,
      senderName: 'Umair',
      language: ReminderLanguage.english,
      formalBotStyle: true,
    );

    const gateway = LocalReminderGateway();
    final sent = await gateway.dispatchReminder(reminder, msg);

    // Update status to dispatched
    final updated = reminder.copyWith(status: ReminderStatus.dispatched);
    try {
      await remRepo.save(updated);

      if (context.mounted) {
        setState(() {});
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              sent
                  ? 'Automated bot notice dispatched for ${reminder.recipientName} (${reminder.referenceId})!'
                  : 'Bot notice copied for ${reminder.recipientName} (${reminder.referenceId}).',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Could not update reminder: $e')),
        );
      }
    }
  }

  Future<void> _showScheduleReminderDialog(
    BuildContext context, {
    required String recipientName,
    required Money amount,
    String? reason,
    String? phoneNumber,
  }) async {
    final remRepo = context.read<IReminderRepository>();
    const service = ReminderService();
    var language = ReminderLanguage.english;
    var formalBotStyle = true;
    var selectedInterval = '3 Days';
    var targetDate = DateTime.now().add(const Duration(days: 3));
    final hex = DateTime.now().millisecondsSinceEpoch.toRadixString(16).toUpperCase();
    final refId = 'UB-${hex.length > 4 ? hex.substring(hex.length - 4) : hex}';

    await showAppDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final previewText = service.generateMessage(
            recipientName: recipientName,
            amount: amount,
            reason: reason,
            referenceId: refId,
            senderName: 'Umair',
            language: language,
            formalBotStyle: formalBotStyle,
          );

          void selectInterval(String label, Duration duration) {
            setDialogState(() {
              selectedInterval = label;
              targetDate = DateTime.now().add(duration);
            });
          }

          return AlertDialog(
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTheme.glassEmerald,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.borderColor),
                  ),
                  child: const Icon(Icons.smart_toy_rounded,
                      color: AppTheme.brightEmerald, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Schedule Bot Reminder',
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white)),
                      Text('Official non-awkward notice for $recipientName',
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.mutedLight)),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Send reminder after:',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('3 Days', style: TextStyle(fontSize: 11)),
                          selected: selectedInterval == '3 Days',
                          selectedColor: AppTheme.emerald.withValues(alpha: 0.3),
                          side: const BorderSide(color: AppTheme.borderColor),
                          onSelected: (_) => selectInterval('3 Days', const Duration(days: 3)),
                        ),
                        ChoiceChip(
                          label: const Text('1 Week', style: TextStyle(fontSize: 11)),
                          selected: selectedInterval == '1 Week',
                          selectedColor: AppTheme.emerald.withValues(alpha: 0.3),
                          side: const BorderSide(color: AppTheme.borderColor),
                          onSelected: (_) => selectInterval('1 Week', const Duration(days: 7)),
                        ),
                        ChoiceChip(
                          label: const Text('15 Days', style: TextStyle(fontSize: 11)),
                          selected: selectedInterval == '15 Days',
                          selectedColor: AppTheme.emerald.withValues(alpha: 0.3),
                          side: const BorderSide(color: AppTheme.borderColor),
                          onSelected: (_) => selectInterval('15 Days', const Duration(days: 15)),
                        ),
                        ChoiceChip(
                          label: const Text('End of Month', style: TextStyle(fontSize: 11)),
                          selected: selectedInterval == 'End of Month',
                          selectedColor: AppTheme.emerald.withValues(alpha: 0.3),
                          side: const BorderSide(color: AppTheme.borderColor),
                          onSelected: (_) {
                            final now = DateTime.now();
                            final endOfMonth = DateTime(now.year, now.month + 1, 0, 18);
                            setDialogState(() {
                              selectedInterval = 'End of Month';
                              targetDate = endOfMonth;
                            });
                          },
                        ),
                        ActionChip(
                          avatar: const Icon(Icons.calendar_today, size: 12, color: AppTheme.brightEmerald),
                          label: Text(
                            selectedInterval.startsWith('Custom') ? selectedInterval : 'Custom Date',
                            style: const TextStyle(fontSize: 11, color: Colors.white),
                          ),
                          backgroundColor: AppTheme.surfaceCard,
                          side: const BorderSide(color: AppTheme.borderColor),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: targetDate,
                              firstDate: DateTime.now(),
                              lastDate: DateTime.now().add(const Duration(days: 365)),
                            );
                            if (picked != null) {
                              setDialogState(() {
                                selectedInterval = 'Custom (${DateFormat('d MMM').format(picked)})';
                                targetDate = picked;
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Text('Language:',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                        const Spacer(),
                        SegmentedButton<ReminderLanguage>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: const [
                            ButtonSegment(
                              value: ReminderLanguage.english,
                              label: Text('English', style: TextStyle(fontSize: 11)),
                            ),
                            ButtonSegment(
                              value: ReminderLanguage.romanUrdu,
                              label: Text('Roman Urdu', style: TextStyle(fontSize: 11)),
                            ),
                          ],
                          selected: {language},
                          onSelectionChanged: (val) {
                            if (val.isNotEmpty) {
                              setDialogState(() => language = val.first);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: formalBotStyle,
                      title: const Text('Send as Official UdharBook Bot Notice',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                      subtitle: const Text(
                          'Avoids personal awkwardness by presenting it as a formal system ledger receipt.',
                          style: TextStyle(fontSize: 10, color: AppTheme.mutedLight)),
                      onChanged: (v) => setDialogState(() => formalBotStyle = v),
                    ),
                    const SizedBox(height: 8),
                    const Text('Receipt Preview:',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedLight)),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.deepTeal,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.borderColor),
                      ),
                      child: Text(
                        previewText,
                        style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            height: 1.4,
                            color: AppTheme.ink),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.check_rounded, size: 16),
                label: const Text('Confirm Schedule'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  foregroundColor: const Color(0xFF06101B),
                ),
                onPressed: () async {
                  final reminder = ScheduledReminder(
                    recipientName: recipientName,
                    recipientPhone: phoneNumber,
                    amount: amount,
                    reason: reason ?? 'Outstanding balance',
                    scheduledDate: targetDate,
                    intervalLabel: selectedInterval,
                    referenceId: refId,
                  );
                  final messenger = ScaffoldMessenger.of(context);
                  try {
                    await remRepo.save(reminder);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (context.mounted) {
                      setState(() {});
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            'Automated Bot Reminder scheduled for $recipientName ($selectedInterval).',
                          ),
                        ),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text('Could not schedule reminder: $e'),
                        ),
                      );
                    }
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Owns ephemeral dialog controllers until the dialog route finishes unmounting
/// (after exit animation completes), preventing "used after being disposed" errors.
class _DialogControllerScope extends StatefulWidget {
  final List<ChangeNotifier> controllers;
  final Widget Function(BuildContext context) builder;

  const _DialogControllerScope({
    required this.controllers,
    required this.builder,
  });

  @override
  State<_DialogControllerScope> createState() => _DialogControllerScopeState();
}

class _DialogControllerScopeState extends State<_DialogControllerScope> {
  @override
  void dispose() {
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
