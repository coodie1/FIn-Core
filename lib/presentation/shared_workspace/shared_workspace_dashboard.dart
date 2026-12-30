import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/domain/entities.dart';
import '../../features/shared_expenses/shared_expense_calc_engine.dart';
import '../../features/shared_expenses/shared_workspace_dashboard_calculator.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'bubble_widgets.dart';
import 'morphing_bubble_canvas.dart';
import 'shared_workspace_header.dart';
import 'shared_workspace_keys.dart';
import 'shared_workspace_sheets.dart';
import 'synchronized_money_text.dart';
import 'workspace_summary_cards.dart';
import 'workspace_view_switcher.dart';

/// Interactive Shared Workspace Dashboard for flatmates, roommates, and
/// household shared expenses.
///
/// Matches the two Phase 8E reference mockups closely while reusing UdharBook's
/// midnight-blue theme, `Manrope` typography, floating bottom navigation bar,
/// existing shared-expense creation dialog, and existing settlement dialog.
class SharedWorkspaceDashboard extends StatefulWidget {
  const SharedWorkspaceDashboard({
    super.key,
    required this.workspace,
    required this.workspaces,
    required this.people,
    required this.sharedExpenses,
    required this.transactions,
    required this.settlements,
    required this.onWorkspaceChanged,
    required this.onAddExpense,
    required this.onSettleTransfer,
    required this.onExpenseTap,
    required this.onManageWorkspaces,
    required this.onAccountTap,
    required this.bottomPadding,
    this.horizontalPadding = 20,
    this.currentUserPersonId,
    this.initialMonth,
    this.initialTab = SharedWorkspaceTab.expenses,
  });

  final Workspace workspace;
  final List<Workspace> workspaces;
  final List<Person> people;
  final List<SharedExpense> sharedExpenses;
  final List<LedgerTransaction> transactions;
  final List<Settlement> settlements;
  final ValueChanged<String> onWorkspaceChanged;
  final VoidCallback onAddExpense;
  final ValueChanged<SimplifiedDebtTransfer> onSettleTransfer;
  final ValueChanged<SharedExpense> onExpenseTap;
  final VoidCallback onManageWorkspaces;
  final VoidCallback onAccountTap;
  final double bottomPadding;
  final double horizontalPadding;
  final String? currentUserPersonId;
  final DateTime? initialMonth;
  final SharedWorkspaceTab initialTab;

  @override
  State<SharedWorkspaceDashboard> createState() =>
      _SharedWorkspaceDashboardState();
}

class _SharedWorkspaceDashboardState extends State<SharedWorkspaceDashboard>
    with SingleTickerProviderStateMixin {
  late SharedWorkspaceTab _selectedTab;
  late DateTime _selectedMonth;
  bool _showListView = false;
  late SharedWorkspaceDashboardData _data;
  late final SharedFinancialTimeline _moneyTimeline;
  bool _moneySeeded = false;
  Map<String, ParticipantStandingKind> _previousStandingById = {};
  Set<String> _newlySettledIds = const {};

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab;
    final base = widget.initialMonth ?? DateTime.now();
    _selectedMonth = DateTime(base.year, base.month);
    _moneyTimeline = SharedFinancialTimeline(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
    _recompute(isInitial: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_moneySeeded) {
      _moneySeeded = true;
      _syncMoneyTimeline();
    }
  }

  @override
  void dispose() {
    _moneyTimeline.dispose();
    super.dispose();
  }

  Map<String, int> _buildMoneyTargets() {
    final openTotal = _data.simplifiedTransfers
        .fold<int>(0, (sum, tr) => sum + tr.amount.paisa);
    return <String, int>{
      'summary:monthTotal': _data.monthTotalExpenses.paisa,
      'summary:userMonthShare': _data.userMonthShare.paisa,
      'summary:userMonthPaid': _data.userMonthPaid.paisa,
      'summary:userMonthNet':
          _data.userMonthNet.isZero ? 0 : _data.userMonthNet.abs.paisa,
      'summary:openBalances': openTotal,
      for (final p in _data.participants)
        'balance:${p.personId}': p.displayAmount.paisa,
    };
  }

  void _syncMoneyTimeline() {
    final reduceMotion =
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
            (MediaQuery.maybeAccessibleNavigationOf(context) ?? false);
    _moneyTimeline.updateTargets(
      _buildMoneyTargets(),
      reduceMotion: reduceMotion,
    );
  }

  @override
  void didUpdateWidget(covariant SharedWorkspaceDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final switchedWorkspace = oldWidget.workspace.id != widget.workspace.id;
    if (switchedWorkspace) {
      _showListView = false;
      _previousStandingById = {};
      _newlySettledIds = const {};
    }
    _recompute(isInitial: switchedWorkspace);
    if (_moneySeeded) _syncMoneyTimeline();
  }

  void _recompute({bool isInitial = false}) {
    _data = SharedWorkspaceDashboardCalculator.compute(
      workspace: widget.workspace,
      selectedMonth: _selectedMonth,
      people: widget.people,
      sharedExpenses: widget.sharedExpenses,
      transactions: widget.transactions,
      settlements: widget.settlements,
      currentUserPersonId: widget.currentUserPersonId,
    );

    final nextStandings = <String, ParticipantStandingKind>{
      for (final p in _data.participants) p.personId: p.standing,
    };

    if (isInitial) {
      _newlySettledIds = const {};
    } else {
      final newlySettled = <String>{};
      for (final p in _data.participants) {
        final prev = _previousStandingById[p.personId];
        if (prev != null &&
            prev != ParticipantStandingKind.settled &&
            p.standing == ParticipantStandingKind.settled) {
          newlySettled.add(p.personId);
        }
      }
      if (newlySettled.isNotEmpty) {
        _newlySettledIds = newlySettled;
        HapticFeedback.mediumImpact();
      } else {
        // Keep ids only while participant stays settled; clear if balance re-opens.
        _newlySettledIds = _newlySettledIds
            .where((id) => nextStandings[id] == ParticipantStandingKind.settled)
            .toSet();
      }
    }
    _previousStandingById = nextStandings;
  }

  Future<void> _pickMonth() async {
    final picked = await showMonthYearPickerSheet(
      context,
      initialMonth: _selectedMonth,
    );
    if (picked == null || !mounted) return;
    if (picked.year == _selectedMonth.year &&
        picked.month == _selectedMonth.month) {
      return;
    }
    setState(() {
      _selectedMonth = DateTime(picked.year, picked.month);
      _recompute();
      if (_moneySeeded) _syncMoneyTimeline();
    });
  }

  void _openWorkspacePicker() {
    showWorkspacePickerSheet(
      context,
      workspaces: widget.workspaces,
      activeWorkspaceName: widget.workspace.name,
      onSelected: widget.onWorkspaceChanged,
      onManageWorkspaces: widget.onManageWorkspaces,
      onAccountTap: widget.onAccountTap,
    );
  }

  void _openCategorySheet(ExpenseCategoryBucket cat) {
    showCategoryExpenseSheet(
      context,
      category: cat,
      data: _data,
      onExpenseTap: widget.onExpenseTap,
    );
  }

  void _openParticipantSheet(WorkspaceParticipantSummary p) {
    showParticipantBalanceSheet(
      context,
      participant: p,
      data: _data,
      onSettleTransfer: widget.onSettleTransfer,
    );
  }

  void _openSettleUp() {
    if (_data.isFullySettled) return;
    if (_data.simplifiedTransfers.length == 1) {
      widget.onSettleTransfer(_data.simplifiedTransfers.first);
      return;
    }
    showSettleUpPickerSheet(
      context,
      data: _data,
      onSelectTransfer: widget.onSettleTransfer,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final hPad = widget.horizontalPadding;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    // Auto-prefer accessible list layout for dense groups or large text scale.
    final isDenseRoommates = _selectedTab == SharedWorkspaceTab.roommates &&
        _data.participants.length > 8;
    final preferListForTextScale = textScale >= 1.65;
    final showList = _showListView || isDenseRoommates || preferListForTextScale;
    final canShowMorphCanvas = !showList &&
        ((_selectedTab == SharedWorkspaceTab.expenses &&
                _data.hasMonthExpenses) ||
            (_selectedTab == SharedWorkspaceTab.roommates &&
                _data.participants.isNotEmpty));
    final showListToggle = !_isTrulyEmpty &&
        ((_selectedTab == SharedWorkspaceTab.expenses &&
                _data.visibleCategories.length > 4) ||
            (_selectedTab == SharedWorkspaceTab.roommates &&
                _data.participants.length > 4) ||
            textScale >= 1.35);

    final screenH = MediaQuery.sizeOf(context).height;
    final screenW = MediaQuery.sizeOf(context).width;
    final chartHeight = screenH < 640
        ? 238.0
        : screenW < 340
            ? 268.0
            : screenH >= 900
                ? 350.0
                : 312.0;

    return SingleChildScrollView(
      key: SharedWorkspaceKeys.dashboard,
      padding: EdgeInsets.fromLTRB(0, 0, 0, widget.bottomPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SharedWorkspaceHeader(
            workspaceName: widget.workspace.name,
            participantSubtitle: _data.participantSubtitle,
            selectedMonth: _selectedMonth,
            onWorkspaceTap: _openWorkspacePicker,
            onMonthTap: _pickMonth,
            onAccountTap: widget.onAccountTap,
            horizontalPadding: hPad,
          ),
          if (!_isTrulyEmpty) ...[
            const SizedBox(height: 6),
            WorkspaceViewSwitcher(
              selected: _selectedTab,
              horizontalPadding: hPad,
              onChanged: (tab) {
                if (tab == _selectedTab) return;
                setState(() => _selectedTab = tab);
              },
            ),
          ],
          const SizedBox(height: 10),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: _isTrulyEmpty
                ? _buildSingleEmptyState(t)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Smoothly animate vertical height when List/Bubbles toggle appears
                      // or disappears between Expenses and Roommates (zero abrupt jump!).
                      // Bypass AnimatedCrossFade entirely when reduceMotion is true to avoid
                      // Duration.zero layout assertions.
                      Builder(
                        builder: (_) {
                          final toggleRow = Align(
                            alignment: Alignment.centerRight,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  key: SharedWorkspaceKeys.bubbleListToggle,
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => setState(
                                    () => _showListView = !_showListView,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          showList
                                              ? Icons.bubble_chart_outlined
                                              : Icons.format_list_bulleted_rounded,
                                          size: 14,
                                          color: t.lightBlue,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          showList ? 'Bubbles' : 'List',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: t.lightBlue,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                          const emptyRow = SizedBox(width: double.infinity, height: 0);
                          if (reduceMotion) {
                            return showListToggle ? toggleRow : emptyRow;
                          }
                          return AnimatedCrossFade(
                            duration: const Duration(milliseconds: 280),
                            sizeCurve: AppCurves.liquid,
                            firstCurve: AppCurves.enter,
                            secondCurve: AppCurves.exit,
                            crossFadeState: showListToggle
                                ? CrossFadeState.showFirst
                                : CrossFadeState.showSecond,
                            firstChild: toggleRow,
                            secondChild: emptyRow,
                          );
                        },
                      ),
                      if (canShowMorphCanvas)
                        _buildPersistentMorphCanvas(chartHeight: chartHeight)
                      else
                        AnimatedSwitcher(
                          duration: reduceMotion
                              ? Duration.zero
                              : AppDurations.navigation,
                          switchInCurve: AppCurves.enter,
                          switchOutCurve: AppCurves.exit,
                          child: _selectedTab == SharedWorkspaceTab.expenses
                              ? _buildExpensesBody(
                                  key: ValueKey(
                                    'exp_${_selectedMonth.year}_${_selectedMonth.month}_$showList',
                                  ),
                                  showList: showList,
                                )
                              : _buildRoommatesBody(
                                  key: ValueKey('rm_$showList'),
                                  showList: showList,
                                ),
                        ),
                      const SizedBox(height: 12),
                      if (reduceMotion)
                        _selectedTab == SharedWorkspaceTab.expenses
                            ? WorkspaceExpenseSummary(
                                data: _data,
                                moneyTimeline: _moneyTimeline,
                              )
                            : WorkspaceSettlementSummary(
                                data: _data,
                                moneyTimeline: _moneyTimeline,
                                onParticipantTap: _openParticipantSheet,
                              )
                      else
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 260),
                          switchInCurve: AppCurves.liquid,
                          switchOutCurve: AppCurves.exit,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                            opacity: animation,
                            child: SizeTransition(
                              sizeFactor: animation,
                              axisAlignment: -1.0,
                              child: child,
                            ),
                          ),
                          child: _selectedTab == SharedWorkspaceTab.expenses
                              ? WorkspaceExpenseSummary(
                                  key: const ValueKey(SharedWorkspaceTab.expenses),
                                  data: _data,
                                  moneyTimeline: _moneyTimeline,
                                )
                              : WorkspaceSettlementSummary(
                                  key: const ValueKey(SharedWorkspaceTab.roommates),
                                  data: _data,
                                  moneyTimeline: _moneyTimeline,
                                  onParticipantTap: _openParticipantSheet,
                                ),
                        ),
                      const SizedBox(height: 12),
                      _ActionBar(
                        isSettled: _data.isFullySettled,
                        onAddExpense: widget.onAddExpense,
                        onSettleUp: _openSettleUp,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  bool get _isTrulyEmpty =>
      !_data.hasMonthExpenses && _data.isFullySettled && !_data.hasEarlierActivity;

  Widget _buildSingleEmptyState(UdharThemeTokens t) {
    return Container(
      height: 300,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.receipt_long_outlined,
            size: 36,
            color: t.textMuted,
          ),
          const SizedBox(height: 12),
          Text(
            'No expenses this month',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: t.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: SharedWorkspaceKeys.emptyAddExpenseButton,
            onPressed: widget.onAddExpense,
            icon: const Icon(Icons.add_rounded, size: 19),
            label: const Text('Add expense'),
            style: FilledButton.styleFrom(
              backgroundColor: t.primaryBlue,
              foregroundColor: const Color(0xFF071321),
              minimumSize: const Size(168, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontFamily: AppTheme.fontFamily,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPersistentMorphCanvas({required double chartHeight}) {
    final isExpenses = _selectedTab == SharedWorkspaceTab.expenses;
    final items = isExpenses
        ? buildExpenseMorphItems(_data.visibleCategories)
        : buildParticipantMorphItems(
            _data.participants,
            newlySettledIds: _newlySettledIds,
          );
    final viewTag = isExpenses ? 'expenses' : 'roommates';

    return MorphingBubbleCanvas(
      key: const ValueKey('shared_workspace_morph_canvas'),
      items: items,
      viewTag: viewTag,
      height: chartHeight,
      moneyTimeline: _moneyTimeline,
      onItemTap: (item) {
        if (item.isCategory && item.category != null) {
          _openCategorySheet(item.category!);
        } else if (!item.isCategory && item.participant != null) {
          _openParticipantSheet(item.participant!);
        }
      },
    );
  }

  Widget _buildExpensesBody({
    required Key key,
    required bool showList,
  }) {
    final t = AppTheme.tokensOf(context);
    if (!_data.hasMonthExpenses) {
      return Container(
        key: key,
        height: 220,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.receipt_long_outlined,
              size: 32,
              color: t.textMuted,
            ),
            const SizedBox(height: 10),
            Text(
              'No expenses this month',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: t.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              key: SharedWorkspaceKeys.emptyAddExpenseButton,
              onPressed: widget.onAddExpense,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add expense'),
              style: FilledButton.styleFrom(
                backgroundColor: t.primaryBlue,
                foregroundColor: const Color(0xFF071321),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return KeyedSubtree(
      key: key,
      child: ExpenseCategoryListView(
        categories: _data.allCategories,
        onCategoryTap: _openCategorySheet,
      ),
    );
  }

  Widget _buildRoommatesBody({
    required Key key,
    required bool showList,
  }) {
    final t = AppTheme.tokensOf(context);
    if (_data.participants.isEmpty) {
      return Container(
        key: key,
        height: 220,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.people_outline_rounded, size: 32, color: t.textMuted),
            const SizedBox(height: 10),
            Text(
              'No roommate activity yet',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: t.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    return KeyedSubtree(
      key: key,
      child: ParticipantBalanceListView(
        participants: _data.participants,
        onParticipantTap: _openParticipantSheet,
      ),
    );
  }
}

class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.isSettled,
    required this.onAddExpense,
    required this.onSettleUp,
  });

  final bool isSettled;
  final VoidCallback onAddExpense;
  final VoidCallback onSettleUp;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack = constraints.maxWidth < 260;
        final addBtn = FilledButton.icon(
          key: SharedWorkspaceKeys.addExpenseButton,
          onPressed: onAddExpense,
          icon: const Icon(Icons.add_rounded, size: 19),
          label: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('Add expense', maxLines: 1),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: t.primaryBlue,
            foregroundColor: const Color(0xFF071321),
            minimumSize: const Size(0, 50),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            textStyle: const TextStyle(
              fontFamily: AppTheme.fontFamily,
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
        final settleBtn = OutlinedButton(
          key: SharedWorkspaceKeys.settleUpButton,
          onPressed: isSettled ? null : onSettleUp,
          style: OutlinedButton.styleFrom(
            backgroundColor: t.cardBackground,
            foregroundColor: isSettled ? t.textDisabled : t.textPrimary,
            disabledForegroundColor: t.textDisabled,
            minimumSize: const Size(0, 50),
            side: BorderSide(
              color: isSettled ? t.borderSubtle : t.borderStandard,
              width: 1.0,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            textStyle: const TextStyle(
              fontFamily: AppTheme.fontFamily,
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(isSettled ? 'Settled' : 'Settle up', maxLines: 1),
          ),
        );

        if (stack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              addBtn,
              const SizedBox(height: 10),
              settleBtn,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: addBtn),
            const SizedBox(width: 12),
            Expanded(child: settleBtn),
          ],
        );
      },
    );
  }
}
