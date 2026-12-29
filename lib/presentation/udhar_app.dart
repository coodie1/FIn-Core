// ignore_for_file: curly_braces_in_flow_control_structures

import 'dart:ui';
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
import '../features/nlp/rule_based_parser.dart';
import '../features/nlp/draft_transaction.dart';
import '../features/nlp/llm_gateway.dart';
import '../features/nlp/multi_payer_split.dart';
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

class UdharApp extends StatefulWidget {
  const UdharApp({super.key});

  @override
  State<UdharApp> createState() => _UdharAppState();
}

class _UdharAppState extends State<UdharApp> {
  int _selectedNav = 0;
  String _activeWorkspaceName = 'All workspaces';
  final _inputController = TextEditingController();
  final _quickAddKey = GlobalKey();
  final _ledgerSearchController = TextEditingController();
  final _parser = RuleBasedParser();

  DraftTransaction? _draft;
  String? _selectedPersonName;
  Money? _overrideAmount;
  NlpIntent? _overrideIntent;
  bool _saving = false;
  bool _resetting = false;
  bool _erasingDeviceData = false;

  String _ledgerSearchQuery = '';
  TransactionType? _ledgerFilterType;
  String _ledgerDateFilter = 'all';

  @override
  void dispose() {
    _inputController.dispose();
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
                            foregroundColor: Colors.white,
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

  Future<void> _onInputChanged(String text) async {
    final parsed = text.trim().isEmpty ? null : _parser.parse(text);
    setState(() {
      if (parsed == null) {
        _draft = null;
        _selectedPersonName = null;
        _overrideAmount = null;
        _overrideIntent = null;
      } else {
        _draft = parsed;
        _selectedPersonName = _draft?.personName;
        _overrideAmount = _draft?.amount;
        _overrideIntent = _draft?.intent;
      }
    });
    if (parsed == null || parsed.confidence >= 0.6 || !mounted) return;
    final gateway = context.read<ILlmGateway>();
    try {
      final workspaces = await context.read<IWorkspaceRepository>().getAll();
      final activeId = workspaces
          .where((workspace) => workspace.name == _activeWorkspaceName)
          .firstOrNull
          ?.id;
      final suggestion =
          await gateway.parseComplexPrompt(text, activeWorkspaceId: activeId);
      if (!mounted || _inputController.text.trim() != text.trim()) return;
      if (suggestion != null) {
        setState(() {
          _draft = suggestion;
          _selectedPersonName = suggestion.personName;
          _overrideAmount = suggestion.amount;
          _overrideIntent = suggestion.intent;
        });
      }
    } catch (_) {
      // Keep the deterministic draft visible if the remote proxy is unavailable.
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
                                      foregroundColor: Colors.white,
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

                    return Column(
                      children: [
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
      bottomNavigationBar: wide ? null : _buildGlassBottomNav(),
    );
  }

  Widget _buildGlassBottomNav() {
    final destinations = [
      (Icons.space_dashboard_outlined, Icons.space_dashboard_rounded, 'Home', 0),
      (Icons.people_outline, Icons.people_rounded, 'People', 1),
      (Icons.receipt_long_outlined, Icons.receipt_long_rounded, 'Ledger', 4),
      (Icons.call_split_outlined, Icons.call_split_rounded, 'Splits', 2),
      (Icons.grid_view_outlined, Icons.grid_view_rounded, 'Spaces', 3),
    ];

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        height: 64,
        decoration: BoxDecoration(
          color: const Color(0xFF0C241F).withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(32),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.12),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.40),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: AppTheme.emerald.withValues(alpha: 0.15),
              blurRadius: 16,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: List.generate(destinations.length, (index) {
                  final item = destinations[index];
                  final isSelected = _selectedNav == item.$4;
                  return AppScaleTap(
                    onTap: () => setState(() => _selectedNav = item.$4),
                    pressedScale: 0.94,
                    child: AnimatedContainer(
                      duration: AppMotion.shortDuration,
                      curve: AppMotion.curveEnter,
                      padding: EdgeInsets.symmetric(
                        horizontal: isSelected ? 12 : 8,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.emerald.withValues(alpha: 0.28)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                        border: isSelected
                            ? Border.all(
                                color: AppTheme.brightEmerald
                                    .withValues(alpha: 0.5),
                                width: 1,
                              )
                            : null,
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: AppTheme.emerald
                                      .withValues(alpha: 0.25),
                                  blurRadius: 10,
                                  offset: const Offset(0, 2),
                                ),
                              ]
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedScale(
                            scale: isSelected ? 1.08 : 1.0,
                            duration: AppMotion.shortDuration,
                            curve: AppMotion.curveSpring,
                            child: Icon(
                              isSelected ? item.$2 : item.$1,
                              size: 20,
                              color: isSelected ? Colors.white : Colors.white60,
                            ),
                          ),
                          AnimatedSize(
                            duration: AppMotion.shortDuration,
                            curve: AppMotion.curveEnter,
                            child: isSelected
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(width: 8),
                                      Text(
                                        item.$3,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ],
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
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
          _buildNavItem(Icons.grid_view_rounded, 'Workspaces', 3),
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

    final allPersonIds = {
      ...people.map((p) => p.id),
      ...transactions.expand((t) => t.parties.map((p) => p.personId)),
    };
    final metrics = ContactLedgerCalculator.calculateReceivableAndPayable(
      personIds: allPersonIds,
      transactions: transactions,
    );
    final receivable = metrics.receivablePaisa;
    final payable = metrics.payablePaisa;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 4, wide ? 32 : 16, wide ? 28 : 96),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppStaggeredEntrance(
            index: 0,
            child: Builder(
              builder: (context) {
                final greeting = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Good afternoon, Umair',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: wide ? 26 : 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.7)),
                    const SizedBox(height: 4),
                    const Text(
                        'Keep every debt, payment, and split in clear view.',
                        style: TextStyle(
                            color: AppTheme.mutedLight, fontSize: 13)),
                  ],
                );
                final actions = Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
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
                        label: const Text('Import Notes',
                            style: TextStyle(fontSize: 12)),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.glassEmerald,
                          foregroundColor: Colors.white,
                          side: BorderSide(
                              color: AppTheme.brightEmerald
                                  .withValues(alpha: 0.3)),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                    AppScaleTap(
                      onTap: () => _showAddPersonDialog(context),
                      child: OutlinedButton.icon(
                        onPressed: () => _showAddPersonDialog(context),
                        icon: const Icon(Icons.person_add_alt_1,
                            size: 15, color: AppTheme.brightEmerald),
                        label: const Text('Add person',
                            style:
                                TextStyle(fontSize: 12, color: Colors.white)),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: AppTheme.surfaceCard,
                          side: const BorderSide(color: AppTheme.borderColor),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                  ],
                );
                if (!wide) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      greeting,
                      const SizedBox(height: 12),
                      actions,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: greeting),
                    const SizedBox(width: 12),
                    actions,
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 20),
          _buildDueRemindersBanner(context, reminders),
          AppStaggeredEntrance(
            index: 1,
            child: _buildHero(),
          ),
          const SizedBox(height: 16),
          AppStaggeredEntrance(
            index: 2,
            child: _buildMetrics(receivable, payable, transactions, people.length),
          ),
          const SizedBox(height: 22),
          AppStaggeredEntrance(
            index: 3,
            child: _buildQuickAddCard(context, people, workspaces),
          ),
          const SizedBox(height: 26),
          AppStaggeredEntrance(
            index: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                        child: Text('Recent activity',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800))),
                    TextButton(
                      onPressed: () => setState(() => _selectedNav = 4),
                      style: TextButton.styleFrom(
                          foregroundColor: AppTheme.brightEmerald),
                      child: const Text('View ledger'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (transactions.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(24),
                    alignment: Alignment.center,
                    child: const Text('No transactions recorded for this workspace.',
                        style: TextStyle(color: AppTheme.mutedLight)),
                  )
                else
                  ...transactions
                      .take(6)
                      .map((t) => _buildTransactionTile(t, people)),
              ],
            ),
          ),
          const SizedBox(height: 24),
          AppStaggeredEntrance(
            index: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                        child: Text('Your spaces',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800))),
                    TextButton(
                      onPressed: () => setState(() => _selectedNav = 3),
                      style: TextButton.styleFrom(
                          foregroundColor: AppTheme.brightEmerald),
                      child: const Text('Manage spaces'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: workspaces.map(_buildWorkspaceCard).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHero() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0E382E), Color(0xFF135342), Color(0xFF19775E)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1B8E6E).withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -20,
            top: -30,
            child: Icon(
              Icons.account_balance_wallet_outlined,
              size: 160,
              color: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.auto_awesome_rounded,
                      color: AppTheme.amber, size: 16),
                  const SizedBox(width: 8),
                  Text(
                    'FINANCIAL CLARITY',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const Text(
                'Every rupee accounted for.\nExact paisa precision.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  height: 1.25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _buildHeroButton('Record money', Icons.add_rounded, () {
                    _inputController.text = 'Gave Ali 5k for dinner';
                    _onInputChanged(_inputController.text);
                    _revealQuickAddCard();
                  }),
                  _buildHeroButton('Split a bill', Icons.call_split_rounded,
                      () {
                    setState(() => _selectedNav = 2);
                  }),
                  _buildHeroButton('Rental receipt', Icons.home_work_outlined,
                      () {
                    _inputController.text = 'Ahmed paid 35k rent';
                    _onInputChanged(_inputController.text);
                    _revealQuickAddCard();
                  }),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeroButton(String label, IconData icon, VoidCallback onTap) {
    return AppScaleTap(
      onTap: onTap,
      pressedScale: 0.95,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Text(label,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _buildMetrics(int receivable, int payable,
      List<LedgerTransaction> transactions, int peopleCount) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        return GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: compact ? 2 : 4,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: compact ? 1.6 : 1.5,
          children: [
            _buildMetricCard(
                'You will get',
                Money.fromPaisa(receivable).formatted,
                Icons.south_west_rounded,
                AppTheme.brightEmerald,
                moneyValue: Money.fromPaisa(receivable)),
            _buildMetricCard(
                'You will give',
                Money.fromPaisa(payable).formatted,
                Icons.north_east_rounded,
                AppTheme.amber,
                moneyValue: Money.fromPaisa(payable)),
            _buildMetricCard('Active contacts', '$peopleCount people',
                Icons.people_alt_outlined, AppTheme.softEmerald),
            _buildMetricCard('Transactions', '${transactions.length} entries',
                Icons.receipt_long_outlined, const Color(0xFF388BAE)),
          ],
        );
      },
    );
  }

  Widget _buildMetricCard(
      String title, String value, IconData icon, Color color,
      {Money? moneyValue}) {
    return AppScaleTap(
      pressedScale: 0.97,
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.borderColor, width: 0.8),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 18),
            ),
            const Spacer(),
            Text(title,
                style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.mutedLight,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 4),
            if (moneyValue != null)
              AnimatedMoneyText(
                money: moneyValue,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3),
              )
            else
              Text(
                value,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
  }

  void _revealQuickAddCard() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _quickAddKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: 0.05,
        );
      }
    });
  }

  Widget _buildQuickAddCard(
      BuildContext context, List<Person> people, List<Workspace> workspaces) {
    return Container(
      key: _quickAddKey,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppTheme.borderColor, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.20),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppTheme.emerald.withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppTheme.emerald.withValues(alpha: 0.40)),
                ),
                child: const Icon(Icons.auto_awesome,
                    color: AppTheme.softEmerald, size: 18),
              ),
              const SizedBox(width: 10),
              const Text('Smart Assistant',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.emerald.withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: AppTheme.emerald.withValues(alpha: 0.35)),
                ),
                child: const Text(
                  'DRAFT FIRST',
                  style: TextStyle(
                      fontSize: 9,
                      color: AppTheme.brightEmerald,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _inputController,
            onChanged: _onInputChanged,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              filled: true,
              fillColor: AppTheme.deepTeal,
              hintText:
                  'e.g. “Gave Ali 5k for dinner” or “Received 25000 rent from Sara”',
              hintStyle:
                  const TextStyle(color: AppTheme.muted, fontSize: 13),
              prefixIcon: const Icon(Icons.edit_note_rounded,
                  color: AppTheme.mutedLight),
              suffixIcon: IconButton(
                icon: const Icon(Icons.send_rounded,
                    color: Colors.white, size: 18),
                style: IconButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () => _onInputChanged(_inputController.text),
              ),
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
            ),
          ),
          if (_draft != null) ...[
            const SizedBox(height: 14),
            _buildInteractiveDraftCard(context, people, workspaces),
          ] else ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.tips_and_updates_outlined,
                    size: 13, color: AppTheme.mutedLight),
                const SizedBox(width: 6),
                const Text(
                  'Have notes in Keep or Apple Notes?',
                  style: TextStyle(fontSize: 11, color: AppTheme.mutedLight),
                ),
                const Spacer(),
                AppScaleTap(
                  onTap: () => showNoteImportDialog(
                    context,
                    people: people,
                    workspaces: workspaces,
                    activeWorkspaceName: _activeWorkspaceName,
                    onImportSuccess: () => setState(() {}),
                  ),
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      visualDensity: VisualDensity.compact,
                      foregroundColor: AppTheme.brightEmerald,
                    ),
                    onPressed: () => showNoteImportDialog(
                      context,
                      people: people,
                      workspaces: workspaces,
                      activeWorkspaceName: _activeWorkspaceName,
                      onImportSuccess: () => setState(() {}),
                    ),
                    icon: const Icon(Icons.document_scanner_rounded, size: 14),
                    label: const Text('Import Keep / Notes',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInteractiveDraftCard(
      BuildContext context, List<Person> people, List<Workspace> workspaces) {
    final d = _draft!;
    if (d.multiPayerSplit != null) {
      return _buildMultiPayerSplitCard(context, d, people, workspaces);
    }
    final effectiveAmount = _overrideAmount ?? d.amount;
    final effectivePersonName = _selectedPersonName ?? d.personName;
    final effectiveIntent = _overrideIntent ?? d.intent;

    final matchedPerson = people
        .where((p) =>
            p.name.toLowerCase() == (effectivePersonName ?? '').toLowerCase())
        .firstOrNull;
    final isComplete = effectiveAmount != null &&
        (effectiveIntent == NlpIntent.sharedExpense ||
            effectiveIntent == NlpIntent.expense ||
            effectivePersonName != null);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCardLight,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.fact_check_outlined,
                  color: AppTheme.brightEmerald, size: 18),
              const SizedBox(width: 8),
              const Text('Draft Transaction Review',
                  style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 13)),
              const Spacer(),
              if (effectiveAmount != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.glassEmerald,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: AppTheme.brightEmerald.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    effectiveAmount.formatted,
                    style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppTheme.brightEmerald,
                        fontSize: 13),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            d.description?.isEmpty == true
                ? d.rawText
                : d.description ?? d.rawText,
            style: const TextStyle(fontSize: 12, color: AppTheme.mutedLight),
          ),
          const Divider(height: 20),

          // Interactive Clarification Controls
          const Text(
            'Interactive Clarifications',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppTheme.mutedLight),
          ),
          const SizedBox(height: 8),

          // Clarification 1: Person Selection
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('Contact: ',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ...people.map((p) {
                        final selected = effectivePersonName?.toLowerCase() ==
                            p.name.toLowerCase();
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(p.name,
                                style: TextStyle(
                                    fontSize: 11,
                                    color: selected
                                        ? Colors.white
                                        : AppTheme.mutedLight)),
                            selected: selected,
                            selectedColor: AppTheme.emerald.withValues(alpha: 0.4),
                            onSelected: (val) {
                              setState(() {
                                _selectedPersonName = val ? p.name : null;
                              });
                            },
                          ),
                        );
                      }),
                      if (matchedPerson == null &&
                          effectivePersonName != null &&
                          effectivePersonName.trim().isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ActionChip(
                            avatar: const Icon(Icons.person_add_alt_1,
                                size: 14, color: AppTheme.brightEmerald),
                            label: Text('+ Add "$effectivePersonName"',
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.brightEmerald)),
                            backgroundColor:
                                AppTheme.emerald.withValues(alpha: 0.2),
                            side: const BorderSide(
                                color: AppTheme.brightEmerald, width: 0.8),
                            onPressed: () async {
                              final personRepo =
                                  context.read<IPersonRepository>();
                              final messenger = ScaffoldMessenger.of(context);
                              try {
                                final newPerson =
                                    Person(name: effectivePersonName.trim());
                                await personRepo.save(newPerson);
                                if (mounted) {
                                  setState(() =>
                                      _selectedPersonName = newPerson.name);
                                  messenger.showSnackBar(
                                    SnackBar(
                                        content: Text(
                                            'Added "${newPerson.name}" to contacts.')),
                                  );
                                }
                              } catch (e) {
                                if (mounted) {
                                  messenger.showSnackBar(
                                    SnackBar(
                                        content: Text(
                                            'Could not add contact: $e')),
                                  );
                                }
                              }
                            },
                          ),
                        ),
                      ],
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 14),
                        label:
                            const Text('New', style: TextStyle(fontSize: 11)),
                        onPressed: () async {
                          final personRepo = context.read<IPersonRepository>();
                          final messenger = ScaffoldMessenger.of(context);
                          final name =
                              await _promptString(context, 'Add contact name');
                          if (name != null && name.isNotEmpty) {
                            try {
                              final newPerson = Person(name: name);
                              await personRepo.save(newPerson);
                              if (mounted) {
                                setState(() => _selectedPersonName = name);
                              }
                            } catch (e) {
                              if (mounted) {
                                messenger.showSnackBar(
                                  SnackBar(
                                      content:
                                          Text('Could not add contact: $e')),
                                );
                              }
                            }
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Clarification 2: Quick Amount
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('Amount: ',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ...[500, 1000, 2500, 5000, 10000, 25000].map((rupees) {
                        final selected = effectiveAmount?.rupees == rupees;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text('Rs $rupees',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: selected
                                        ? Colors.white
                                        : AppTheme.mutedLight)),
                            selected: selected,
                            selectedColor:
                                AppTheme.emerald.withValues(alpha: 0.4),
                            onSelected: (val) {
                              setState(() {
                                _overrideAmount =
                                    val ? Money.fromRupees(rupees) : null;
                              });
                            },
                          ),
                        );
                      }),
                      if (effectiveAmount != null &&
                          ![500, 1000, 2500, 5000, 10000, 25000]
                              .contains(effectiveAmount.rupees))
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(effectiveAmount.formatted,
                                style: const TextStyle(
                                    fontSize: 11, color: Colors.white)),
                            selected: true,
                            selectedColor:
                                AppTheme.emerald.withValues(alpha: 0.4),
                            onSelected: (_) {},
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 14),
                        label: const Text('Custom...',
                            style: TextStyle(fontSize: 11)),
                        onPressed: () async {
                          final rupees = await _promptNumber(
                            context,
                            'Enter amount in Rupees',
                            min: 1,
                            prefix: 'Rs ',
                          );
                          if (rupees != null && rupees > 0) {
                            setState(() {
                              _overrideAmount = Money.fromRupees(rupees);
                            });
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Clarification 3: Intent
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('Intent: ',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      NlpIntent.gaveMoney,
                      NlpIntent.gotMoney,
                      NlpIntent.sharedExpense,
                      NlpIntent.rentCollection,
                      NlpIntent.expense,
                    ].map((intent) {
                      final selected = effectiveIntent == intent;
                      final label = switch (intent) {
                        NlpIntent.gaveMoney => 'Gave Money',
                        NlpIntent.gotMoney => 'Received Money',
                        NlpIntent.sharedExpense => 'Split Bill',
                        NlpIntent.rentCollection => 'Rent',
                        NlpIntent.expense => 'Personal Expense',
                        _ => 'Other',
                      };
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(label,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: selected
                                      ? Colors.white
                                      : AppTheme.mutedLight)),
                          selected: selected,
                          selectedColor:
                              AppTheme.emerald.withValues(alpha: 0.4),
                          onSelected: (val) {
                            setState(() {
                              _overrideIntent = val ? intent : null;
                            });
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: Text(
                  isComplete
                      ? 'Ready to confirm. Will be saved to local ledger.'
                      : 'Select missing details to complete draft.',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isComplete
                        ? AppTheme.brightEmerald
                        : AppTheme.amber,
                  ),
                ),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.check, size: 16),
                label: Text(_saving ? 'Saving…' : 'Confirm & Save'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: isComplete && !_saving
                    ? () => _saveDraftTransaction(
                          d,
                          effectiveAmount,
                          effectiveIntent,
                          matchedPerson,
                          workspaces,
                        )
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMultiPayerSplitCard(
    BuildContext context,
    DraftTransaction draft,
    List<Person> people,
    List<Workspace> workspaces,
  ) {
    final split = draft.multiPayerSplit!;
    final result = split.calculateSettlement();
    final remainingGap = split.remainingUnaccounted;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCardLight,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppTheme.glassEmerald,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppTheme.brightEmerald.withValues(alpha: 0.3)),
                ),
                child: const Icon(Icons.calculate_outlined,
                    color: AppTheme.brightEmerald, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Shared ${split.title} Breakdown',
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 14),
                    ),
                    Text(
                      'Total bill: ${split.totalAmount.formatted}',
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.mutedLight),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.glassEmerald,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: AppTheme.brightEmerald.withValues(alpha: 0.3)),
                ),
                child: Text(
                  split.totalAmount.formatted,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppTheme.brightEmerald,
                      fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Contributions Summary
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.deepTeal,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Recorded Contributions:',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.mutedLight)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: split.contributions.entries.map((e) {
                    final isUser = e.key == 'You';
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 9,
                          backgroundColor: isUser
                              ? AppTheme.emerald
                              : AppTheme.surfaceCardLight,
                          child: Text(
                            isUser ? 'Y' : e.key[0].toUpperCase(),
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: isUser
                                  ? Colors.white
                                  : AppTheme.brightEmerald,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${e.key}: ${e.value.formatted}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                isUser ? FontWeight.w800 : FontWeight.w600,
                            color: isUser
                                ? AppTheme.brightEmerald
                                : Colors.white,
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
                if (remainingGap.paisa > 0) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          size: 14, color: AppTheme.amber),
                      const SizedBox(width: 6),
                      Text(
                        'Unaccounted gap: ${remainingGap.formatted} (Total paid: ${split.totalPaid.formatted} of ${split.totalAmount.formatted})',
                        style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.amber,
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Clarification 1: Participant Count
          Row(
            children: [
              const Text('Number of people sharing: ',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700)),
              const Spacer(),
              if (split.participantCount == null)
                const Text('Required to calculate',
                    style: TextStyle(
                        fontSize: 10,
                        color: AppTheme.amber,
                        fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ...[2, 3, 4, 5, 6].map((count) {
                  final isSelected = split.participantCount == count;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('$count People',
                          style: TextStyle(
                              fontSize: 12,
                              color: isSelected
                                  ? Colors.white
                                  : AppTheme.mutedLight)),
                      selected: isSelected,
                      selectedColor: AppTheme.emerald.withValues(alpha: 0.4),
                      onSelected: (val) {
                        final updated = split.copyWith(
                            participantCount: val ? count : null);
                        _updateMultiSplit(draft, updated);
                      },
                    ),
                  );
                }),
                if (split.participantCount != null &&
                    split.participantCount! > 6)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('${split.participantCount} People',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.white)),
                      selected: true,
                      selectedColor: AppTheme.emerald.withValues(alpha: 0.4),
                      onSelected: (_) {},
                    ),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 14),
                  label:
                      const Text('Custom...', style: TextStyle(fontSize: 12)),
                  onPressed: () async {
                    final custom = await _promptNumber(
                      context,
                      'Number of people sharing',
                      min: 2,
                      hintText: 'e.g. 7, 8, 12',
                    );
                    if (custom != null && custom >= 2) {
                      final updated =
                          split.copyWith(participantCount: custom);
                      _updateMultiSplit(draft, updated);
                    }
                  },
                ),
              ],
            ),
          ),

          // Clarification 2: If there is an unaccounted gap, show quick assign chips
          if (remainingGap.paisa > 0) ...[
            const SizedBox(height: 12),
            const Text(
              'Who covered the remaining bill?',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ActionChip(
                  label: Text('You (+${remainingGap.formatted})',
                      style: const TextStyle(fontSize: 11)),
                  onPressed: () {
                    final curr =
                        split.contributions['You'] ?? Money.fromPaisa(0);
                    final updatedContr =
                        Map<String, Money>.from(split.contributions);
                    updatedContr['You'] = curr + remainingGap;
                    _updateMultiSplit(
                        draft, split.copyWith(contributions: updatedContr));
                  },
                ),
                ...split.contributions.keys
                    .where((k) => k != 'You')
                    .map((name) {
                  return ActionChip(
                    label: Text('$name (+${remainingGap.formatted})',
                        style: const TextStyle(fontSize: 11)),
                    onPressed: () {
                      final curr =
                          split.contributions[name] ?? Money.fromPaisa(0);
                      final updatedContr =
                          Map<String, Money>.from(split.contributions);
                      updatedContr[name] = curr + remainingGap;
                      _updateMultiSplit(
                          draft, split.copyWith(contributions: updatedContr));
                    },
                  );
                }),
                if (split.participantCount != null &&
                    split.participantCount! > split.contributions.length)
                  ActionChip(
                    label: Text('3rd Person (+${remainingGap.formatted})',
                        style: const TextStyle(fontSize: 11)),
                    onPressed: () {
                      final updatedContr =
                          Map<String, Money>.from(split.contributions);
                      updatedContr['Person 3'] = remainingGap;
                      _updateMultiSplit(
                          draft, split.copyWith(contributions: updatedContr));
                    },
                  ),
                ActionChip(
                  avatar: const Icon(Icons.person_add_alt_1, size: 14),
                  label: const Text('+ Other / Custom',
                      style: TextStyle(fontSize: 11)),
                  onPressed: () async {
                    final custom = await _showCustomContributorDialog(
                      context,
                      remainingGap: remainingGap,
                    );
                    if (custom != null &&
                        custom.name.isNotEmpty &&
                        custom.amount.paisa > 0) {
                      final updatedContr =
                          Map<String, Money>.from(split.contributions);
                      final curr =
                          updatedContr[custom.name] ?? Money.fromPaisa(0);
                      updatedContr[custom.name] = curr + custom.amount;
                      _updateMultiSplit(
                        draft,
                        split.copyWith(contributions: updatedContr),
                      );
                    }
                  },
                ),
              ],
            ),
          ],

          // Calculation & Settlement Answer Section
          if (result != null) ...[
            const Divider(height: 24),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: result.userIsOwed
                    ? AppTheme.emerald.withValues(alpha: 0.15)
                    : AppTheme.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: result.userIsOwed
                      ? AppTheme.emerald.withValues(alpha: 0.40)
                      : AppTheme.amber.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        result.userIsOwed
                            ? Icons.check_circle_rounded
                            : Icons.info_outline_rounded,
                        color: result.userIsOwed
                            ? AppTheme.brightEmerald
                            : AppTheme.amber,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          result.userIsOwed
                              ? 'You overpaid: You need to pay Rs 0.00 and will get back ${result.userAbsoluteBalance.formatted}!'
                              : 'You need to pay: ${result.userAbsoluteBalance.formatted}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: result.userIsOwed
                                ? AppTheme.brightEmerald
                                : AppTheme.amber,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('Settlement instructions:',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.mutedLight)),
                  const SizedBox(height: 6),
                  if (result.transferInstructions.isEmpty)
                    const Text('Everyone is fully settled.',
                        style: TextStyle(fontSize: 12, color: Colors.white))
                  else
                    ...result.transferInstructions.map((transfer) {
                      final debtor = result.participants
                          .where((p) =>
                              !p.isSelf &&
                              p.owes &&
                              transfer.contains(p.name) &&
                              transfer.contains('to You'))
                          .firstOrNull;
                      final matched = debtor == null
                          ? null
                          : people
                              .where((p) =>
                                  p.name.toLowerCase() ==
                                  debtor.name.toLowerCase())
                              .firstOrNull;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            const Icon(Icons.arrow_forward_rounded,
                                size: 14, color: AppTheme.brightEmerald),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                transfer,
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white),
                              ),
                            ),
                            if (debtor != null) ...[
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => _showScheduleReminderDialog(
                                  context,
                                  recipientName: debtor.name,
                                  amount: debtor.absoluteDifference,
                                  reason: '${split.title} share',
                                  phoneNumber: matched?.phone,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surfaceCard,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: AppTheme.borderColor),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.schedule_rounded,
                                          size: 11,
                                          color: AppTheme.brightEmerald),
                                      SizedBox(width: 3),
                                      Text(
                                        'Schedule',
                                        style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.brightEmerald),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  _showReminderDialog(
                                    context,
                                    recipientName: debtor.name,
                                    amount: debtor.absoluteDifference,
                                    reason: '${split.title} share',
                                    phoneNumber: matched?.phone,
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surfaceCard,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: AppTheme.borderColor),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.chat_bubble_outline_rounded,
                                          size: 12, color: Color(0xFF25D366)),
                                      SizedBox(width: 4),
                                      Text(
                                        'Remind',
                                        style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.brightEmerald),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Participant Breakdown
            const Text('Participant breakdown:',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.mutedLight)),
            const SizedBox(height: 6),
            ...result.participants.map((p) {
              final isPositive = p.netBalance.paisa > 0;
              final isZero = p.netBalance.paisa == 0;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Text(
                      p.isSelf ? 'You' : p.name,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight:
                            p.isSelf ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '(Paid: ${p.amountPaid.formatted} • Share: ${p.fairShare.formatted})',
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.mutedLight),
                    ),
                    const Spacer(),
                    Text(
                      isZero
                          ? 'Settled (Rs 0)'
                          : '${isPositive ? "+ gets back " : "− owes "}${p.absoluteDifference.formatted}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: isZero
                            ? AppTheme.mutedLight
                            : isPositive
                                ? AppTheme.brightEmerald
                                : AppTheme.amber,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],

          const SizedBox(height: 16),
          Row(
            children: [
              TextButton(
                onPressed: () {
                  setState(() {
                    _draft = null;
                    _inputController.clear();
                  });
                },
                child: const Text('Cancel'),
              ),
              const Spacer(),
              FilledButton.icon(
                icon: const Icon(Icons.check, size: 16),
                label: Text(_saving ? 'Saving…' : 'Save Shared Bill & Debts'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: result != null && !_saving
                    ? () => _saveMultiPayerSplit(
                        result, split, people, workspaces)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _updateMultiSplit(DraftTransaction draft, MultiPayerSplit updated) {
    final missing = <String>[];
    if (updated.participantCount == null) {
      missing.add(
          'How many people shared the ${updated.title.toLowerCase()}?');
    }
    if (updated.remainingUnaccounted.paisa > 0) {
      missing.add(
          'Rs ${updated.remainingUnaccounted.rupees} is remaining on the Rs ${updated.totalAmount.rupees} bill. Who covered it?');
    }
    setState(() {
      _draft = DraftTransaction(
        rawText: draft.rawText,
        intent: draft.intent,
        amount: updated.totalAmount,
        description: updated.title,
        workspaceHint: draft.workspaceHint,
        date: draft.date,
        missingFields: missing,
        confidence: draft.confidence,
        multiPayerSplit: updated,
      );
    });
  }

  Future<void> _saveMultiPayerSplit(
    MultiPayerSplitResult result,
    MultiPayerSplit split,
    List<Person> people,
    List<Workspace> workspaces,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final pRepo = context.read<IPersonRepository>();
    final tRepo = context.read<ITransactionRepository>();
    final expRepo = context.read<ISharedExpenseRepository>();

    final ws = workspaces
            .where((w) => w.type == WorkspaceType.household)
            .firstOrNull ??
        workspaces.where((w) => w.name == _activeWorkspaceName).firstOrNull ??
        workspaces.firstOrNull;

    setState(() => _saving = true);
    try {
      // 1. Create or resolve contacts for other participants
      final participantMap = <String, Person>{};
      for (final p in result.participants.where((x) => !x.isSelf)) {
        var existing = people
            .where((e) => e.name.toLowerCase() == p.name.toLowerCase())
            .firstOrNull;
        if (existing == null) {
          existing = Person(name: p.name);
          await pRepo.save(existing);
        }
        participantMap[p.name] = existing;
      }

      // 2. Save SharedExpense record
      final participants = result.participants.map((p) {
        final personId = p.isSelf
            ? 'self-user'
            : (participantMap[p.name]?.id ?? 'unknown');
        return ExpenseParticipant(
          personId: personId,
          assignedShare: p.fairShare,
          actualContribution: p.amountPaid,
        );
      }).toList();

      final sharedExp = SharedExpense(
        workspaceId: ws?.id,
        description: split.title,
        totalAmount: split.totalAmount,
        splitMethod: SplitMethod.equal,
        participants: participants,
      );
      await expRepo.save(sharedExp);

      // 3. For any debtor owing You, record a debtGiven LedgerTransaction
      for (final p in result.participants.where((x) => !x.isSelf && x.owes)) {
        final person = participantMap[p.name]!;
        final tx = LedgerTransaction(
          workspaceId: ws?.id,
          type: TransactionType.debtGiven,
          description: '${split.title} share (paid ${p.amountPaid.formatted})',
          amount: p.absoluteDifference,
          parties: [
            TransactionParty(
              personId: person.id,
              role: PartyRole.recipient,
            ),
          ],
        );
        await tRepo.save(tx);
      }

      if (mounted) {
        setState(() {
          _draft = null;
          _inputController.clear();
        });
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Shared ${split.title} saved. Debts recorded for ${result.participants.where((x) => !x.isSelf && x.owes).map((x) => x.name).join(", ")}.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Could not save shared split: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveDraftTransaction(
    DraftTransaction draft,
    Money amount,
    NlpIntent intent,
    Person? person,
    List<Workspace> workspaces,
  ) async {
    final ws =
        workspaces.where((w) => w.name == draft.workspaceHint).firstOrNull ??
            workspaces.where((w) => w.name == _activeWorkspaceName).firstOrNull;

    final type = switch (intent) {
      NlpIntent.gaveMoney || NlpIntent.debtOwed => TransactionType.debtGiven,
      NlpIntent.gotMoney => TransactionType.repaymentReceived,
      NlpIntent.sharedExpense => TransactionType.sharedExpense,
      NlpIntent.rentCollection => TransactionType.rentPayment,
      NlpIntent.expense => TransactionType.expense,
      _ => TransactionType.adjustment,
    };

    final tx = LedgerTransaction(
      workspaceId: ws?.id,
      type: type,
      description: draft.description?.isNotEmpty == true
          ? draft.description!
          : draft.rawText,
      amount: amount,
      date: draft.date,
      category: intent == NlpIntent.rentCollection
          ? 'Rent'
          : intent == NlpIntent.sharedExpense
              ? 'Shared Bill'
              : null,
      parties: person == null
          ? const []
          : [
              TransactionParty(
                personId: person.id,
                role: type == TransactionType.debtGiven
                    ? PartyRole.recipient
                    : PartyRole.payer,
              ),
            ],
    );

    final messenger = ScaffoldMessenger.of(context);
    final txRepo = context.read<ITransactionRepository>();
    setState(() => _saving = true);
    try {
      await txRepo.save(tx);
      if (mounted) {
        setState(() {
          _draft = null;
          _selectedPersonName = null;
          _overrideAmount = null;
          _overrideIntent = null;
          _inputController.clear();
        });
        messenger.showSnackBar(
          const SnackBar(
              content:
                  Text('Transaction confirmed and saved to local ledger.')),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Could not save transaction: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
          'People & ledgers',
          'Track open debts, repayments, and full contact transaction history.',
          action: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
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
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
              AppScaleTap(
                onTap: () => _showAddPersonDialog(context),
                child: OutlinedButton.icon(
                  onPressed: () => _showAddPersonDialog(context),
                  icon: const Icon(Icons.person_add_alt_1,
                      size: 15, color: AppTheme.brightEmerald),
                  label: const Text('Add person',
                      style: TextStyle(fontSize: 12, color: Colors.white)),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: AppTheme.surfaceCard,
                    side: const BorderSide(color: AppTheme.borderColor),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding:
                EdgeInsets.fromLTRB(wide ? 28 : 16, 0, wide ? 32 : 16, wide ? 24 : 96),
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
                      '${entries.length} entries • ${p.phone ?? 'No phone'}',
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
                                  foregroundColor: Colors.white,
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
                                  label: const Text('Schedule Bot Notice',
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
            padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 0, wide ? 32 : 16, 24),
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
                  foregroundColor: Colors.white,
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
                      wide ? 28 : 16, 0, wide ? 32 : 16, 24),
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
                  foregroundColor: Colors.white,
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
                  foregroundColor: Colors.white,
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

  Color _parseWorkspaceColor(String raw) {
    final normalized = raw.trim().replaceFirst('#', '');
    if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(normalized)) {
      return Color(int.parse(normalized, radix: 16) + 0xFF000000);
    }
    if (RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(normalized)) {
      return Color(int.parse(normalized, radix: 16));
    }
    return AppTheme.emerald;
  }

  Widget _buildWorkspaceCard(Workspace w) {
    final color = _parseWorkspaceColor(w.color);
    final active = _activeWorkspaceName == w.name;
    return AppScaleTap(
      onTap: () => setState(() => _activeWorkspaceName = w.name),
      pressedScale: 0.96,
      child: AnimatedContainer(
        duration: AppMotion.shortDuration,
        curve: AppMotion.curveEnter,
        width: 160,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: active ? AppTheme.emerald : AppTheme.borderColor,
              width: active ? 1.5 : 0.8),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: AppTheme.emerald.withValues(alpha: 0.22),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  )
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: color.withValues(alpha: 0.3)),
              ),
              child: Icon(
                switch (w.type) {
                  WorkspaceType.personal => Icons.person_outline,
                  WorkspaceType.household => Icons.people_outline,
                  WorkspaceType.rental => Icons.home_work_outlined,
                  _ => Icons.business_outlined,
                },
                size: 18,
                color: color,
              ),
            ),
            const SizedBox(height: 10),
            Text(w.name,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white)),
            Text(w.type.name,
                style: const TextStyle(fontSize: 11, color: AppTheme.mutedLight)),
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

  Future<int?> _promptNumber(
    BuildContext context,
    String title, {
    int min = 1,
    String? hintText,
    String prefix = '',
  }) async {
    final ctrl = TextEditingController();
    String? errorText;

    return showAppDialog<int>(
      context: context,
      builder: (ctx) => _DialogControllerScope(
        controllers: [ctrl],
        builder: (_) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(title),
            content: TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                prefixText: prefix.isNotEmpty ? prefix : null,
                hintText: hintText ?? 'Enter a number',
                errorText: errorText,
              ),
              onSubmitted: (val) {
                final parsed = int.tryParse(val.trim());
                if (parsed == null || parsed < min) {
                  setDialogState(() => errorText = 'Minimum value is $min');
                } else {
                  Navigator.pop(ctx, parsed);
                }
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final parsed = int.tryParse(ctrl.text.trim());
                  if (parsed == null || parsed < min) {
                    setDialogState(() => errorText = 'Minimum value is $min');
                  } else {
                    Navigator.pop(ctx, parsed);
                  }
                },
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                ),
                child: const Text('Confirm'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<({String name, Money amount})?> _showCustomContributorDialog(
    BuildContext context, {
    required Money remainingGap,
  }) async {
    final nameCtrl = TextEditingController();
    final amtCtrl = TextEditingController(text: remainingGap.toDecimalString());
    String? errorText;

    return showAppDialog<({String name, Money amount})>(
      context: context,
      builder: (ctx) => _DialogControllerScope(
        controllers: [nameCtrl, amtCtrl],
        builder: (_) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Add Contributor'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Person Name',
                    hintText: 'e.g. Bilal, Usman',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amtCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Amount Contributed',
                    prefixText: 'Rs ',
                    errorText: errorText,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final name = nameCtrl.text.trim();
                  final parsedAmount = Money.tryParsePkr(amtCtrl.text.trim());
                  if (name.isEmpty) {
                    setDialogState(() => errorText = 'Name cannot be empty');
                    return;
                  }
                  if (parsedAmount == null) {
                    setDialogState(
                        () => errorText = 'Enter a valid positive PKR amount');
                    return;
                  }
                  Navigator.pop(ctx, (name: name, amount: parsedAmount));
                },
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                ),
                child: const Text('Add Contribution'),
              ),
            ],
          ),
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

  Widget _buildDueRemindersBanner(
      BuildContext context, List<ScheduledReminder> reminders) {
    final due = reminders.where((r) => r.isDue).toList();
    if (due.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderColor),
        boxShadow: [
          BoxShadow(
            color: AppTheme.deepTeal.withValues(alpha: 0.3),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppTheme.glassEmerald,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.borderColor),
                ),
                child: const Icon(Icons.smart_toy_rounded,
                    color: AppTheme.brightEmerald, size: 16),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Automated Bot Reminders Due (${due.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      color: AppTheme.brightEmerald),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.glassEmerald,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.3)),
                ),
                child: const Text(
                  'ZERO AWKWARDNESS',
                  style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.brightEmerald,
                      letterSpacing: 0.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...due.map((rem) {
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.deepTeal,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${rem.referenceId} • ${rem.recipientName} (${rem.amount.formatted})',
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 12, color: Colors.white),
                        ),
                        Text(
                          '${rem.reason} • Scheduled ${rem.intervalLabel}',
                          style: const TextStyle(
                              fontSize: 10, color: AppTheme.mutedLight),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => _dispatchAutomatedReminder(context, rem),
                    icon: const Icon(Icons.send_rounded, size: 12),
                    label: const Text('Dispatch Bot Notice',
                        style: TextStyle(fontSize: 11)),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.emerald,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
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
                  foregroundColor: Colors.white,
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
