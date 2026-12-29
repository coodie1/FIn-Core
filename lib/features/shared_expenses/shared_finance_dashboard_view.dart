import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../domain/repositories/repositories.dart';
import '../reminders/reminder_service.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import '../../presentation/home/floating_nav_bar.dart';
import 'add_recurring_bill_dialog.dart';
import 'add_shared_expense_dialog.dart';
import 'settle_debt_dialog.dart';
import 'shared_expense_calc_engine.dart';
import 'shared_expense_models.dart';
import '../statements/statement_export_dialog.dart';
import '../budgeting/budget_models.dart';
import '../budgeting/budget_analytics_view.dart';

class SharedFinanceDashboardView extends StatefulWidget {
  const SharedFinanceDashboardView({
    super.key,
    required this.transactions,
    required this.people,
    required this.workspaces,
    required this.sharedExpenses,
    required this.recurringBills,
    this.settlements = const [],
    this.budgets = const [],
    this.initialSection = 0,
    required this.activeWorkspaceName,
    required this.wide,
    required this.onDataChanged,
  });

  final List<LedgerTransaction> transactions;
  final List<Person> people;
  final List<Workspace> workspaces;
  final List<SharedExpense> sharedExpenses;
  final List<RecurringBill> recurringBills;
  final List<Settlement> settlements;
  final List<CategoryBudget> budgets;
  final int initialSection;
  final String activeWorkspaceName;
  final bool wide;
  final VoidCallback onDataChanged;

  /// Scopes settlements to the active workspace by matching against workspace
  /// transactions via [relatedTransactionId] or counterparty/amount fallback.
  ///
  /// Prevents settlements in Workspace A from leaking into Workspace B.
  /// Rejects orphaned settlements when viewing a specific workspace.
  /// Falls back to deriving settlements from recorded settlement transactions.
  static List<Settlement> scopeSettlementsToWorkspace({
    required String activeWorkspaceName,
    required String? activeWorkspaceId,
    required List<LedgerTransaction> transactions,
    required List<Settlement> settlements,
  }) {
    final isAllWorkspaces = activeWorkspaceName == 'All workspaces';
    if (!isAllWorkspaces &&
        (activeWorkspaceId == null || activeWorkspaceId.trim().isEmpty)) {
      return const <Settlement>[];
    }

    // Transactions belonging to the active workspace
    final wsTransactions = isAllWorkspaces
        ? transactions
        : transactions
            .where((t) => t.workspaceId == activeWorkspaceId)
            .toList();

    // Transactions known to belong to a DIFFERENT workspace
    final otherWsTransactions = isAllWorkspaces
        ? const <LedgerTransaction>[]
        : transactions
            .where((t) =>
                t.workspaceId != null && t.workspaceId != activeWorkspaceId)
            .toList();

    final List<Settlement> effectiveSettlements = [];
    final Set<String> matchedTxIds = {};

    // 1. Filter passed settlements by matching to workspace transactions
    for (final s in settlements) {
      // Direct match via relatedTransactionId
      final directMatch = wsTransactions
          .where((t) => t.relatedTransactionId == s.id)
          .firstOrNull;
      if (directMatch != null) {
        effectiveSettlements.add(s);
        matchedTxIds.add(directMatch.id);
        continue;
      }

      // Check if it belongs to another workspace via relatedTransactionId
      final otherWsMatch = otherWsTransactions
          .where((t) => t.relatedTransactionId == s.id)
          .firstOrNull;
      if (otherWsMatch != null) {
        // Explicitly belongs to another workspace -> exclude
        continue;
      }

      // Fallback match for legacy/imported transactions where relatedTransactionId was omitted
      final unlinkedMatch = wsTransactions.where((t) {
        if (matchedTxIds.contains(t.id)) return false;
        if (t.status == TransactionStatus.cancelled ||
            t.status == TransactionStatus.draft) {
          return false;
        }
        if (t.type != TransactionType.repaymentReceived &&
            t.type != TransactionType.repaymentGiven) {
          return false;
        }
        final hasPayer = t.parties.any(
            (p) => p.role == PartyRole.payer && p.personId == s.fromPersonId);
        final hasRecipient = t.parties.any((p) =>
            p.role == PartyRole.recipient && p.personId == s.toPersonId);
        final matchesAmount = t.amount.paisa == s.amount.paisa ||
            t.parties.any((p) => p.amount?.paisa == s.amount.paisa);
        return hasPayer && hasRecipient && matchesAmount;
      }).firstOrNull;

      if (unlinkedMatch != null) {
        effectiveSettlements.add(s);
        matchedTxIds.add(unlinkedMatch.id);
        continue;
      }

      // Check if it matches an unlinked transaction in another workspace
      final otherUnlinkedMatch = otherWsTransactions.where((t) {
        if (t.status == TransactionStatus.cancelled ||
            t.status == TransactionStatus.draft) {
          return false;
        }
        if (t.type != TransactionType.repaymentReceived &&
            t.type != TransactionType.repaymentGiven) {
          return false;
        }
        final hasPayer = t.parties.any(
            (p) => p.role == PartyRole.payer && p.personId == s.fromPersonId);
        final hasRecipient = t.parties.any((p) =>
            p.role == PartyRole.recipient && p.personId == s.toPersonId);
        final matchesAmount = t.amount.paisa == s.amount.paisa ||
            t.parties.any((p) => p.amount?.paisa == s.amount.paisa);
        return hasPayer && hasRecipient && matchesAmount;
      }).firstOrNull;

      if (otherUnlinkedMatch != null) {
        // Belongs to another workspace -> exclude
        continue;
      }

      // Orphaned settlement: has no matching transaction in any workspace.
      // In 'All workspaces', if there are no conflicting transactions, allow it.
      // In a specific workspace, DO NOT include orphaned settlements.
      if (isAllWorkspaces) {
        effectiveSettlements.add(s);
      }
    }

    // 2. Also derive settlements from any remaining settlement transactions in wsTransactions
    // that were not already accounted for by widget.settlements
    final derivedSettlements = wsTransactions.where((t) {
      if (matchedTxIds.contains(t.id)) return false;
      if (t.status == TransactionStatus.cancelled ||
          t.status == TransactionStatus.draft) {
        return false;
      }
      final payers =
          t.parties.where((p) => p.role == PartyRole.payer).toList();
      final recipients =
          t.parties.where((p) => p.role == PartyRole.recipient).toList();
      return (t.type == TransactionType.repaymentReceived ||
              t.type == TransactionType.repaymentGiven) &&
          payers.length == 1 &&
          recipients.length == 1;
    }).map((t) {
      final payer = t.parties.firstWhere((p) => p.role == PartyRole.payer);
      final recipient =
          t.parties.firstWhere((p) => p.role == PartyRole.recipient);
      final amt = payer.amount ?? recipient.amount ?? t.amount;
      return Settlement(
        fromPersonId: payer.personId,
        toPersonId: recipient.personId,
        amount: amt,
      );
    }).toList();

    effectiveSettlements.addAll(derivedSettlements);

    return effectiveSettlements;
  }

  /// Computes total unsettled group debt in integer paisa while preserving
  /// workspace boundaries (never netting debts or generating transfers across
  /// different workspaces).
  static int computeTotalUnsettledDebtPaisa({
    required List<Person> people,
    required List<Workspace> workspaces,
    required List<SharedExpense> sharedExpenses,
    required List<LedgerTransaction> transactions,
    required List<Settlement> settlements,
    required String activeWorkspaceName,
    required String? activeWorkspaceId,
  }) {
    final isAllWorkspaces = activeWorkspaceName == 'All workspaces';
    if (!isAllWorkspaces) {
      if (activeWorkspaceId == null || activeWorkspaceId.trim().isEmpty) {
        return 0;
      }
      final wsExpenses = sharedExpenses
          .where((e) => e.workspaceId == activeWorkspaceId)
          .toList();
      final wsSettlements = scopeSettlementsToWorkspace(
        activeWorkspaceName: activeWorkspaceName,
        activeWorkspaceId: activeWorkspaceId,
        transactions: transactions,
        settlements: settlements,
      );
      final balances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: people,
        sharedExpenses: wsExpenses,
        settlements: wsSettlements,
      );
      return _sumPositiveBalancesPaisa(balances);
    }

    // In 'All workspaces', compute outstanding receivables per workspace bucket
    // independently so workspace boundaries remain intact and no cross-workspace
    // transfers are generated.
    final workspaceNamesById = <String, String>{};
    for (final w in workspaces) {
      final id = w.id.trim();
      if (id.isNotEmpty) {
        workspaceNamesById[id] = w.name;
      }
    }

    final expensesByWorkspaceId = <String, List<SharedExpense>>{};
    final unassignedExpenses = <SharedExpense>[];
    for (final exp in sharedExpenses) {
      final id = exp.workspaceId?.trim();
      if (id == null || id.isEmpty) {
        unassignedExpenses.add(exp);
      } else {
        expensesByWorkspaceId.putIfAbsent(id, () => []).add(exp);
        workspaceNamesById.putIfAbsent(id, () => id);
      }
    }

    int totalUnsettledPaisa = 0;
    for (final entry in expensesByWorkspaceId.entries) {
      final wsId = entry.key;
      final wsName = workspaceNamesById[wsId] ?? wsId;
      final wsSettlements = scopeSettlementsToWorkspace(
        activeWorkspaceName: wsName,
        activeWorkspaceId: wsId,
        transactions: transactions,
        settlements: settlements,
      );
      final balances = SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: people,
        sharedExpenses: entry.value,
        settlements: wsSettlements,
      );
      totalUnsettledPaisa += _sumPositiveBalancesPaisa(balances);
    }

    if (unassignedExpenses.isNotEmpty) {
      final unassignedBalances =
          SharedExpenseCalcEngine.computeGroupMemberBalances(
        people: people,
        sharedExpenses: unassignedExpenses,
        settlements: const [],
      );
      totalUnsettledPaisa += _sumPositiveBalancesPaisa(unassignedBalances);
    }

    return totalUnsettledPaisa;
  }

  static int _sumPositiveBalancesPaisa(List<GroupMemberBalance> balances) {
    int sum = 0;
    for (final b in balances) {
      final net = b.netBalance.paisa;
      if (net > 0) {
        sum += net;
      }
    }
    return sum;
  }

  @override
  State<SharedFinanceDashboardView> createState() =>
      _SharedFinanceDashboardViewState();
}

class _SharedFinanceDashboardViewState extends State<SharedFinanceDashboardView> {
  late int _selectedSection; // 0: Overview & Debts, 1: Recurring Bills & Rent, 2: Shared Expenses Ledger, 3: Budgets & Analytics

  @override
  void initState() {
    super.initState();
    _selectedSection = widget.initialSection.clamp(0, 3);
  }

  @override
  void didUpdateWidget(SharedFinanceDashboardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSection != widget.initialSection) {
      _selectedSection = widget.initialSection.clamp(0, 3);
    }
  }

  String _formatDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final isAllWorkspaces = widget.activeWorkspaceName == 'All workspaces';
    final activeWs = isAllWorkspaces
        ? null
        : widget.workspaces
            .where((w) => w.name == widget.activeWorkspaceName)
            .firstOrNull;
    final activeWsId = activeWs?.id;
    final canSimplifyDebts =
        !isAllWorkspaces && activeWsId != null && activeWsId.trim().isNotEmpty;

    // Filter shared expenses by active workspace
    final filteredExpenses = isAllWorkspaces
        ? widget.sharedExpenses
        : (canSimplifyDebts
            ? widget.sharedExpenses
                .where((e) => e.workspaceId == activeWsId)
                .toList()
            : const <SharedExpense>[]);

    // Filter recurring bills by active workspace
    final filteredRecurringBills = isAllWorkspaces
        ? widget.recurringBills
        : (canSimplifyDebts
            ? widget.recurringBills
                .where((b) => b.workspaceId == activeWsId)
                .toList()
            : const <RecurringBill>[]);

    // Compute effective settlements scoped to the active workspace
    final effectiveSettlements = (isAllWorkspaces || canSimplifyDebts)
        ? SharedFinanceDashboardView.scopeSettlementsToWorkspace(
            activeWorkspaceName: widget.activeWorkspaceName,
            activeWorkspaceId: activeWsId,
            transactions: widget.transactions,
            settlements: widget.settlements,
          )
        : const <Settlement>[];

    // Compute Group Balances and Simplified Debt Transfers
    final memberBalances = SharedExpenseCalcEngine.computeGroupMemberBalances(
      people: widget.people,
      sharedExpenses: filteredExpenses,
      settlements: effectiveSettlements,
    );

    // Debt simplification is disabled when viewing 'All workspaces' or when
    // no valid workspace ID can be resolved.
    final debtTransfers = !canSimplifyDebts
        ? const <SimplifiedDebtTransfer>[]
        : SharedExpenseCalcEngine.calculateSimplifiedDebts(
            memberBalances: memberBalances,
          );

    // Compute Metrics
    int totalGroupSpendPaisa = 0;
    for (final exp in filteredExpenses) {
      totalGroupSpendPaisa += exp.totalAmount.paisa;
    }
    final totalGroupSpend = Money.fromPaisa(totalGroupSpendPaisa);

    int unsettledDebtsPaisa = 0;
    if (canSimplifyDebts) {
      for (final t in debtTransfers) {
        unsettledDebtsPaisa += t.amount.paisa;
      }
    } else if (isAllWorkspaces) {
      unsettledDebtsPaisa =
          SharedFinanceDashboardView.computeTotalUnsettledDebtPaisa(
        people: widget.people,
        workspaces: widget.workspaces,
        sharedExpenses: widget.sharedExpenses,
        transactions: widget.transactions,
        settlements: widget.settlements,
        activeWorkspaceName: widget.activeWorkspaceName,
        activeWorkspaceId: activeWsId,
      );
    }
    final totalUnsettled = Money.fromPaisa(unsettledDebtsPaisa);

    // Find top contributor based strictly on upfront expense contributions
    GroupMemberBalance? topPayer;
    for (final m in memberBalances) {
      if (topPayer == null || m.expensePaid.paisa > topPayer.expensePaid.paisa) {
        topPayer = m;
      }
    }

    // Active bills due soon or overdue
    final pendingRecurring =
        filteredRecurringBills.where((b) => !b.isFullyPaid).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Page Header
        _buildHeader(context, activeWs, filteredExpenses, filteredRecurringBills),

        // Main Scrollable Dashboard
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              widget.wide ? 28 : 16,
              0,
              widget.wide ? 32 : 16,
              widget.wide ? 24 : FloatingNavigationBar.bottomClearance(context),
            ),
            children: [
              // 1. Group Health Summary Cards
              _buildMetricsRow(
                totalSpend: totalGroupSpend,
                totalUnsettled: totalUnsettled,
                topPayer: topPayer,
                pendingBillsCount: pendingRecurring.length,
                isAllWorkspaces: isAllWorkspaces,
                hasValidWorkspace: canSimplifyDebts,
              ),
              const SizedBox(height: 18),

              // 2. Segmented Section Navigation
              _buildSectionTabs(),
              const SizedBox(height: 18),

              // 3. Dynamic Section Content
              if (_selectedSection == 0) ...[
                // Overview: Simplified Transfers + Member Balances
                _buildDebtSimplificationCard(
                  debtTransfers,
                  activeWsId,
                  isAllWorkspaces: isAllWorkspaces,
                  canSimplifyDebts: canSimplifyDebts,
                ),
                const SizedBox(height: 16),
                _buildMemberBalancesGrid(memberBalances),
                const SizedBox(height: 16),
                _buildBudgetTeaserCard(activeWsId),
              ] else if (_selectedSection == 1) ...[
                // Recurring Bills & Rent Tracker
                _buildRecurringBillsSection(filteredRecurringBills, activeWsId),
              ] else if (_selectedSection == 2) ...[
                // Shared Expenses Ledger
                _buildExpensesLedgerSection(filteredExpenses),
              ] else ...[
                // Budgets & Visual Spending Analytics
                BudgetAnalyticsView(
                  transactions: widget.transactions,
                  sharedExpenses: widget.sharedExpenses,
                  recurringBills: widget.recurringBills,
                  budgets: widget.budgets,
                  people: widget.people,
                  workspaces: widget.workspaces,
                  activeWorkspaceName: widget.activeWorkspaceName,
                  wide: widget.wide,
                  onDataChanged: widget.onDataChanged,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(
    BuildContext context,
    Workspace? activeWs,
    List<SharedExpense> filteredExpenses,
    List<RecurringBill> filteredRecurringBills,
  ) {
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'Shared Expenses & Rent',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: Colors.white,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 3,
              ),
              decoration: BoxDecoration(
                color: AppTheme.glassEmerald,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppTheme.brightEmerald.withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                widget.activeWorkspaceName,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.brightEmerald,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        const Text(
          'Group balances, unequal splits, recurring rent, and 1-tap debt settlements.',
          style: TextStyle(fontSize: 12, color: AppTheme.mutedLight),
        ),
      ],
    );

    final actions = Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        AppScaleTap(
          onTap: () => showStatementExportDialog(
            context,
            workspace: activeWs,
            transactions: widget.transactions,
            sharedExpenses: filteredExpenses,
            recurringBills: filteredRecurringBills,
          ),
          child: OutlinedButton.icon(
            onPressed: () => showStatementExportDialog(
              context,
              workspace: activeWs,
              transactions: widget.transactions,
              sharedExpenses: filteredExpenses,
              recurringBills: filteredRecurringBills,
            ),
            icon: const Icon(Icons.share_rounded, size: 15),
            label: Text(widget.wide ? 'Flat Statement' : 'Export'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.brightEmerald,
              side: BorderSide(
                color: AppTheme.brightEmerald.withValues(alpha: 0.4),
              ),
              backgroundColor: AppTheme.glassEmerald,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        AppScaleTap(
          onTap: () => showAddRecurringBillDialog(
            context,
            people: widget.people,
            workspaces: widget.workspaces,
            activeWorkspaceName: widget.activeWorkspaceName,
            onBillAdded: widget.onDataChanged,
          ),
          child: OutlinedButton.icon(
            onPressed: () => showAddRecurringBillDialog(
              context,
              people: widget.people,
              workspaces: widget.workspaces,
              activeWorkspaceName: widget.activeWorkspaceName,
              onBillAdded: widget.onDataChanged,
            ),
            icon: const Icon(Icons.event_repeat_rounded, size: 15),
            label: Text(widget.wide ? 'Add Recurring Bill' : 'Recurring'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.amber,
              side: BorderSide(
                color: AppTheme.amber.withValues(alpha: 0.4),
              ),
              backgroundColor: AppTheme.amber.withValues(alpha: 0.08),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        AppScaleTap(
          onTap: () => showAddSharedExpenseDialog(
            context,
            people: widget.people,
            workspaces: widget.workspaces,
            activeWorkspaceName: widget.activeWorkspaceName,
            onExpenseAdded: widget.onDataChanged,
          ),
          child: FilledButton.icon(
            onPressed: () => showAddSharedExpenseDialog(
              context,
              people: widget.people,
              workspaces: widget.workspaces,
              activeWorkspaceName: widget.activeWorkspaceName,
              onExpenseAdded: widget.onDataChanged,
            ),
            icon: const Icon(Icons.call_split_rounded, size: 16),
            label: Text(widget.wide ? 'Add Shared Bill' : 'Add Bill'),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.emerald,
              foregroundColor: const Color(0xFF06101B),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.wide ? 28 : 16,
        widget.wide ? 12 : 8,
        widget.wide ? 32 : 16,
        14,
      ),
      child: widget.wide
          ? Row(
              children: [
                Expanded(child: titleBlock),
                const SizedBox(width: 12),
                actions,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleBlock,
                const SizedBox(height: 12),
                actions,
              ],
            ),
    );
  }

  Widget _buildMetricsRow({
    required Money totalSpend,
    required Money totalUnsettled,
    required GroupMemberBalance? topPayer,
    required int pendingBillsCount,
    required bool isAllWorkspaces,
    required bool hasValidWorkspace,
  }) {
    final unsettledSubtitle = (!isAllWorkspaces && !hasValidWorkspace)
        ? 'Select a valid workspace'
        : totalUnsettled.isZero
            ? 'All debts are balanced!'
            : (isAllWorkspaces
                ? 'Pending settlements across workspaces'
                : 'Pending member settlements');

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 680;
        final cards = [
          _buildMetricCard(
            title: 'TOTAL GROUP SPEND',
            value: totalSpend.formatted,
            subtitle: 'Across all recorded bills',
            icon: Icons.receipt_long_rounded,
            accentColor: AppTheme.brightEmerald,
          ),
          _buildMetricCard(
            title: 'UNSETTLED GROUP DEBT',
            value: totalUnsettled.formatted,
            subtitle: unsettledSubtitle,
            icon: Icons.balance_rounded,
            accentColor:
                totalUnsettled.isZero ? AppTheme.brightEmerald : AppTheme.amber,
          ),
          _buildMetricCard(
            title: 'PRIMARY CONTRIBUTOR',
            value: topPayer != null && topPayer.expensePaid.paisa > 0
                ? topPayer.personName
                : 'Balanced',
            subtitle: topPayer != null && topPayer.expensePaid.paisa > 0
                ? 'Paid ${topPayer.expensePaid.formatted} upfront'
                : 'No contributions yet',
            icon: Icons.star_rounded,
            accentColor: AppTheme.receivable,
          ),
          _buildMetricCard(
            title: 'RECURRING BILLS',
            value: '$pendingBillsCount Pending',
            subtitle: 'Rent & utilities this month',
            icon: Icons.calendar_month_rounded,
            accentColor: pendingBillsCount > 0 ? AppTheme.amber : AppTheme.brightEmerald,
          ),
        ];

        if (isCompact) {
          return Column(
            children: cards
                .map((c) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: c,
                    ))
                .toList(),
          );
        }

        return Row(
          children: cards
              .map((c) => Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: c,
                    ),
                  ))
              .toList(),
        );
      },
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color accentColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accentColor.withValues(alpha: 0.3)),
                ),
                child: Icon(icon, size: 17, color: accentColor),
              ),
              const Spacer(),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                  color: AppTheme.mutedLight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 11, color: AppTheme.mutedLight),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTabs() {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: AnimatedSelectionIndicator(
        selectedIndex: _selectedSection,
        itemCount: 4,
        pillColor: AppTheme.emerald.withValues(alpha: 0.24),
        borderColor: AppTheme.emerald.withValues(alpha: 0.45),
        borderRadius: 12,
        padding: const EdgeInsets.all(4),
        children: [
          _buildNavTab(
            index: 0,
            icon: Icons.account_balance_wallet_outlined,
            label: widget.wide ? 'Debts & Balances' : 'Debts',
          ),
          _buildNavTab(
            index: 1,
            icon: Icons.event_repeat_rounded,
            label: widget.wide ? 'Rent & Recurring Bills' : 'Bills',
          ),
          _buildNavTab(
            index: 2,
            icon: Icons.receipt_long_outlined,
            label: widget.wide ? 'Shared Expenses Ledger' : 'Ledger',
          ),
          _buildNavTab(
            index: 3,
            icon: Icons.insights_rounded,
            label: widget.wide ? 'Budgets & Analytics' : 'Analytics',
          ),
        ],
      ),
    );
  }

  Widget _buildBudgetTeaserCard(String? activeWsId) {
    final now = DateTime.now();
    final monthBudgets = widget.budgets.where((b) {
      if (b.year != now.year || b.month != now.month) return false;
      if (activeWsId != null && b.workspaceId != null && b.workspaceId != activeWsId) {
        return false;
      }
      return true;
    }).toList();

    int totalBudgetPaisa = 0;
    for (final b in monthBudgets) {
      totalBudgetPaisa += b.limitAmount.paisa;
    }

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppTheme.glassEmerald,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: AppTheme.brightEmerald.withValues(alpha: 0.3)),
            ),
            child: const Icon(Icons.insights_rounded,
                color: AppTheme.brightEmerald, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Workspace Budget & Burn Rate',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  monthBudgets.isNotEmpty
                      ? '${monthBudgets.length} categories budgeted • Total target ${Money.fromPaisa(totalBudgetPaisa).formatted}'
                      : 'No monthly spending targets set for this workspace yet.',
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.mutedLight),
                ),
              ],
            ),
          ),
          AppScaleTap(
            onTap: () => setState(() => _selectedSection = 3),
            child: FilledButton.tonal(
              onPressed: () => setState(() => _selectedSection = 3),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.glassEmerald,
                foregroundColor: AppTheme.brightEmerald,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('View Analytics',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  SizedBox(width: 4),
                  Icon(Icons.arrow_forward_rounded, size: 14),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavTab({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final isSelected = _selectedSection == index;
    return PressableScale(
      onTap: () => setState(() => _selectedSection = index),
      enableHaptics: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: isSelected ? 1.08 : 1.0,
              duration: AppDurations.small,
              curve: AppCurves.enter,
              child: Icon(
                icon,
                size: 16,
                color: isSelected ? AppTheme.brightEmerald : AppTheme.mutedLight,
              ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: isSelected ? AppTheme.textPrimary : AppTheme.mutedLight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Section 0: Debts & Balances
  Widget _buildDebtSimplificationCard(
    List<SimplifiedDebtTransfer> transfers,
    String? activeWsId, {
    required bool isAllWorkspaces,
    required bool canSimplifyDebts,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: transfers.isNotEmpty
              ? AppTheme.emerald.withValues(alpha: 0.5)
              : AppTheme.borderColor,
          width: transfers.isNotEmpty ? 1.2 : 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppTheme.glassEmerald,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppTheme.emerald.withValues(alpha: 0.4),
                  ),
                ),
                child: const Icon(
                  Icons.auto_graph_rounded,
                  color: AppTheme.brightEmerald,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Debt Simplification Matrix',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      isAllWorkspaces
                          ? 'Debt simplification is workspace-scoped'
                          : (!canSimplifyDebts
                              ? 'Workspace selection required'
                              : (transfers.isEmpty
                                  ? 'Zero net debt • All shared bills are fully balanced'
                                  : '${transfers.length} direct payment${transfers.length > 1 ? 's' : ''} clears all group debts')),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.mutedLight,
                      ),
                    ),
                  ],
                ),
              ),
              if (canSimplifyDebts && transfers.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.glassEmerald,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppTheme.brightEmerald.withValues(alpha: 0.3),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bolt_rounded,
                          size: 13, color: AppTheme.brightEmerald),
                      SizedBox(width: 4),
                      Text(
                        'Simplified',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brightEmerald,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          if (!canSimplifyDebts) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AppTheme.darkTeal.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: Row(
                children: [
                  const Icon(Icons.workspaces_outlined,
                      size: 18, color: AppTheme.amber),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isAllWorkspaces
                          ? 'Debt simplification is disabled when viewing all workspaces to prevent cross-workspace transfer pairing. Please select a specific workspace to view and settle group debts.'
                          : 'Selected workspace could not be resolved to a valid workspace ID. Please select a valid workspace to simplify and settle group debts.',
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.mutedLight),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (transfers.isEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AppTheme.darkTeal.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderColor),
              ),
              child: const Row(
                children: [
                  Icon(Icons.check_circle_outline,
                      size: 18, color: AppTheme.brightEmerald),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Everyone is even! No pending debt transfers needed.',
                      style: TextStyle(fontSize: 12, color: AppTheme.mutedLight),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppTheme.borderColor),
            const SizedBox(height: 12),
            ...transfers.map((t) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.darkTeal.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.borderColor, width: 0.8),
                ),
                child: Row(
                  children: [
                    // Debtor
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppTheme.amber.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: AppTheme.amber.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        t.fromPersonName,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.amber,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Icon(Icons.arrow_forward_rounded,
                        size: 15, color: AppTheme.mutedLight),
                    const SizedBox(width: 10),
                    // Creditor
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: AppTheme.glassEmerald,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: AppTheme.emerald.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        t.toPersonName,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brightEmerald,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      t.amount.formatted,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 14),
                    AppScaleTap(
                      onTap: () => showSettleDebtDialog(
                        context,
                        transfer: t,
                        workspaceId: activeWsId,
                        onSettled: widget.onDataChanged,
                      ),
                      child: FilledButton.tonal(
                        onPressed: () => showSettleDebtDialog(
                          context,
                          transfer: t,
                          workspaceId: activeWsId,
                          onSettled: widget.onDataChanged,
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.emerald,
                          foregroundColor: const Color(0xFF06101B),
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('Settle Up',
                            style: TextStyle(fontSize: 11)),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildMemberBalancesGrid(List<GroupMemberBalance> balances) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Individual Member Balances',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          ...balances.map((m) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: m.isCreditor
                        ? AppTheme.glassEmerald
                        : m.isDebtor
                            ? AppTheme.amber.withValues(alpha: 0.15)
                            : AppTheme.darkTeal,
                    child: Text(
                      m.personName[0],
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: m.isCreditor
                            ? AppTheme.brightEmerald
                            : m.isDebtor
                                ? AppTheme.amber
                                : AppTheme.mutedLight,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.personName,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          'Paid: ${m.expensePaid.formatted} • Share: ${m.expenseConsumed.formatted}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.mutedLight,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: m.isCreditor
                          ? AppTheme.glassEmerald
                          : m.isDebtor
                              ? AppTheme.amber.withValues(alpha: 0.15)
                              : AppTheme.darkTeal,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      m.isCreditor
                          ? '+ ${m.netBalance.formatted} (gets back)'
                          : m.isDebtor
                              ? '- ${Money.fromPaisa(-m.netBalance.paisa).formatted} (owes)'
                              : 'Settled',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: m.isCreditor
                            ? AppTheme.brightEmerald
                            : m.isDebtor
                                ? AppTheme.amber
                                : AppTheme.mutedLight,
                      ),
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

  // Section 1: Recurring Bills & Rent Tracker
  Widget _buildRecurringBillsSection(
    List<RecurringBill> bills,
    String? activeWsId,
  ) {
    if (bills.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.borderColor),
        ),
        alignment: Alignment.center,
        child: Column(
          children: [
            const Icon(Icons.event_repeat_rounded,
                size: 36, color: AppTheme.mutedLight),
            const SizedBox(height: 12),
            const Text(
              'No recurring bills or rent profiles created yet.',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Create profiles for Rent, K-Electric, WiFi, Maid, or Groceries.',
              style: TextStyle(color: AppTheme.mutedLight, fontSize: 12),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => showAddRecurringBillDialog(
                context,
                people: widget.people,
                workspaces: widget.workspaces,
                activeWorkspaceName: widget.activeWorkspaceName,
                onBillAdded: widget.onDataChanged,
              ),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add First Recurring Bill'),
              style: FilledButton.styleFrom(backgroundColor: AppTheme.emerald),
            ),
          ],
        ),
      );
    }

    return Column(
      children: bills.map((bill) {
        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppTheme.surfaceCard,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: bill.isOverdue
                  ? AppTheme.error.withValues(alpha: 0.5)
                  : bill.isDueSoon
                      ? AppTheme.amber.withValues(alpha: 0.5)
                      : AppTheme.borderColor,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header row
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppTheme.glassEmerald,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.borderColor),
                    ),
                    child: Icon(
                      switch (bill.category) {
                        RecurringCategory.rent => Icons.home_work_rounded,
                        RecurringCategory.electricity => Icons.bolt_rounded,
                        RecurringCategory.internet => Icons.wifi_rounded,
                        RecurringCategory.gas => Icons.local_fire_department_rounded,
                        RecurringCategory.cleaning => Icons.cleaning_services_rounded,
                        RecurringCategory.groceries => Icons.shopping_basket_rounded,
                        RecurringCategory.water => Icons.water_drop_rounded,
                        RecurringCategory.other => Icons.receipt_rounded,
                      },
                      color: AppTheme.brightEmerald,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bill.title,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          '${bill.category.name.toUpperCase()} • Due on ${_formatDate(bill.nextDueDate)}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.mutedLight,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Status chip
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: bill.isFullyPaid
                          ? AppTheme.glassEmerald
                          : bill.isOverdue
                              ? AppTheme.error.withValues(alpha: 0.15)
                              : AppTheme.amber.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: bill.isFullyPaid
                            ? AppTheme.brightEmerald.withValues(alpha: 0.4)
                            : bill.isOverdue
                                ? AppTheme.error.withValues(alpha: 0.4)
                                : AppTheme.amber.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      bill.isFullyPaid
                          ? '✓ Fully Paid'
                          : bill.isOverdue
                              ? 'Overdue (${bill.daysUntilDue.abs()} days)'
                              : 'Due in ${bill.daysUntilDue} days',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: bill.isFullyPaid
                            ? AppTheme.brightEmerald
                            : bill.isOverdue
                                ? AppTheme.error
                                : AppTheme.amber,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    bill.totalAmount.formatted,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, color: AppTheme.borderColor),
              const SizedBox(height: 12),

              // Roommates contribution checklist
              const Text(
                'Roommate Contributions (Tap to toggle payment):',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.mutedLight,
                ),
              ),
              const SizedBox(height: 6),
              ...bill.members.map((m) {
                final person =
                    widget.people.where((p) => p.id == m.personId).firstOrNull;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Checkbox(
                        value: m.isPaid,
                        activeColor: AppTheme.emerald,
                        onChanged: (val) async {
                          final updated = bill.members.map((mem) {
                            if (mem.personId == m.personId) {
                              return mem.copyWith(
                                isPaid: val ?? false,
                                paidDate: (val ?? false) ? DateTime.now() : null,
                                paymentMethod: (val ?? false)
                                    ? PaymentMethod.bankTransfer
                                    : null,
                              );
                            }
                            return mem;
                          }).toList();
                          final newBill = bill.copyWith(members: updated);
                          final messenger = ScaffoldMessenger.of(context);
                          try {
                            await context
                                .read<IRecurringBillRepository>()
                                .save(newBill);
                            widget.onDataChanged();
                          } catch (e) {
                            if (context.mounted) {
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Could not update recurring bill payment: $e',
                                  ),
                                ),
                              );
                            }
                          }
                        },
                      ),
                      CircleAvatar(
                        radius: 10,
                        backgroundColor: AppTheme.darkTeal,
                        child: Text(
                          person?.name[0] ?? '?',
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppTheme.brightEmerald,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        person?.name ?? 'Unknown',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              m.isPaid ? FontWeight.w600 : FontWeight.w400,
                          color: m.isPaid ? Colors.white : Colors.white70,
                        ),
                      ),
                      if (m.isPaid) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.glassEmerald,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Paid',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.brightEmerald,
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      Text(
                        m.shareAmount.formatted,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: m.isPaid
                              ? AppTheme.brightEmerald
                              : AppTheme.mutedLight,
                        ),
                      ),
                      if (!m.isPaid && person?.phone != null) ...[
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: 'Send WhatsApp reminder',
                          icon: const Icon(
                            Icons.send_rounded,
                            size: 14,
                            color: AppTheme.amber,
                          ),
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final msg =
                                'Hi ${person!.name}, your share of ${m.shareAmount.formatted} for ${bill.title} is due on ${_formatDate(bill.nextDueDate)}.';
                            final uri = const ReminderService().buildWhatsAppUri(
                              message: msg,
                              phoneNumber: person.phone,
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
                              await Clipboard.setData(ClipboardData(text: msg));
                            }
                            if (!mounted) return;
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  launched
                                      ? 'Opened WhatsApp reminder for ${person.name}.'
                                      : 'Could not launch WhatsApp. Reminder for ${person.name} copied to clipboard.',
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                );
              }),
            ],
          ),
        );
      }).toList(),
    );
  }

  // Section 2: Shared Expenses Ledger
  Widget _buildExpensesLedgerSection(List<SharedExpense> expenses) {
    if (expenses.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: AppTheme.surfaceCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.borderColor),
        ),
        alignment: Alignment.center,
        child: const Column(
          children: [
            Icon(Icons.receipt_rounded, size: 36, color: AppTheme.mutedLight),
            SizedBox(height: 12),
            Text(
              'No shared bills recorded in this workspace.',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Click “Add Shared Bill” above to split your first expense.',
              style: TextStyle(color: AppTheme.mutedLight, fontSize: 12),
            ),
          ],
        ),
      );
    }

    return Column(
      children: expenses.map((exp) {
        return Card(
          margin: const EdgeInsets.only(bottom: 12),
          color: AppTheme.surfaceCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: AppTheme.borderColor, width: 0.8),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppTheme.glassEmerald,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.borderColor),
                      ),
                      child: const Icon(
                        Icons.receipt_rounded,
                        color: AppTheme.brightEmerald,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            exp.description,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '${exp.splitMethod.name.toUpperCase()} split • ${_formatDate(exp.date)}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.mutedLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      exp.totalAmount.formatted,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: AppTheme.brightEmerald,
                      ),
                    ),
                  ],
                ),
                const Divider(height: 22, color: AppTheme.borderColor),
                const Text(
                  'Participant Breakdown:',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.mutedLight,
                  ),
                ),
                const SizedBox(height: 6),
                ...exp.participants.map((part) {
                  final person = widget.people
                      .where((p) => p.id == part.personId)
                      .firstOrNull;
                  final hasPaid = part.actualContribution.paisa > 0;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 10,
                          backgroundColor: AppTheme.darkTeal,
                          child: Text(
                            person?.name[0] ?? '?',
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppTheme.brightEmerald,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          person?.name ?? 'Unknown',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        if (hasPaid) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.glassEmerald,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Paid ${part.actualContribution.formatted}',
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.brightEmerald,
                              ),
                            ),
                          ),
                        ],
                        const Spacer(),
                        Text(
                          'Share: ${part.assignedShare.formatted}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.brightEmerald,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}
