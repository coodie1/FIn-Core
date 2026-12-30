import 'package:flutter/material.dart';
import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/sync_websocket_client.dart';
import '../../core/workspaces/active_workspace_controller.dart';
import '../../theme/app_theme.dart';
import 'floating_nav_bar.dart';
import 'shared_ui.dart';

/// Redesigned Midnight-Blue Ledger screen.
///
/// - Title: `Ledger`
/// - Compact shared header with workspace switcher and overflow menu
///   (`Export Statement / CSV`).
/// - One search field + dedicated Filter button opening a filter bottom sheet
///   (date range, transaction type, category, contact, workspace, reset).
/// - Date-grouped transaction list (`Today`, `Yesterday`, earlier dates) using
///   shared [TransactionActivityRow] — no repetitive Edit buttons or per-row
///   bordered cards.
class LedgerScreen extends StatefulWidget {
  static const Key searchFieldKey = Key('ledger_search_field');

  const LedgerScreen({
    super.key,
    required this.transactions,
    required this.people,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.onWorkspaceChanged,
    required this.syncEngine,
    required this.isAuthenticated,
    required this.activeWorkspaceId,
    this.isSigningIn = false,
    this.workspaceController,
    this.wsClient,
    required this.wide,
    required this.onTransactionTap,
    required this.onExportStatements,
    this.onAddTransaction,
    this.concealed = false,
  });

  final List<LedgerTransaction> transactions;
  final List<Person> people;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final ValueChanged<String> onWorkspaceChanged;
  final SyncEngine syncEngine;
  final bool isAuthenticated;
  final String activeWorkspaceId;
  final bool isSigningIn;
  final ActiveWorkspaceController? workspaceController;
  final SyncWebSocketClient? wsClient;
  final bool wide;
  final ValueChanged<LedgerTransaction> onTransactionTap;
  final ValueChanged<List<LedgerTransaction>> onExportStatements;
  final VoidCallback? onAddTransaction;
  final bool concealed;

  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  String _dateFilter = 'all'; // all, today, week, month
  TransactionType? _typeFilter;
  String? _categoryFilter;
  String? _personIdFilter;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  int get _activeFilterCount {
    var count = 0;
    if (_dateFilter != 'all') count++;
    if (_typeFilter != null) count++;
    if (_categoryFilter != null) count++;
    if (_personIdFilter != null) count++;
    return count;
  }

  void _resetFilters() {
    _searchCtrl.clear();
    setState(() {
      _query = '';
      _dateFilter = 'all';
      _typeFilter = null;
      _categoryFilter = null;
      _personIdFilter = null;
    });
  }

  List<LedgerTransaction> _filtered() {
    final now = DateTime.now();
    final q = _query.trim().toLowerCase();

    final list = widget.transactions.where((tx) {
      if (_typeFilter != null && tx.type != _typeFilter) return false;
      if (_categoryFilter != null &&
          (tx.category ?? '').toLowerCase() !=
              _categoryFilter!.toLowerCase()) {
        return false;
      }
      if (_personIdFilter != null &&
          !tx.parties.any((p) => p.personId == _personIdFilter)) {
        return false;
      }
      if (_dateFilter == 'today') {
        if (tx.date.year != now.year ||
            tx.date.month != now.month ||
            tx.date.day != now.day) {
          return false;
        }
      } else if (_dateFilter == 'week') {
        if (tx.date.isBefore(now.subtract(const Duration(days: 7)))) {
          return false;
        }
      } else if (_dateFilter == 'month') {
        if (tx.date.isBefore(now.subtract(const Duration(days: 30)))) {
          return false;
        }
      }
      if (q.isNotEmpty) {
        final matchesDesc = tx.description.toLowerCase().contains(q);
        final matchesCat = (tx.category ?? '').toLowerCase().contains(q);
        final matchesParty = tx.parties.any((party) {
          final p = widget.people
              .where((x) => x.id == party.personId)
              .firstOrNull;
          return p != null && p.name.toLowerCase().contains(q);
        });
        if (!matchesDesc && !matchesCat && !matchesParty) return false;
      }
      return true;
    }).toList();

    list.sort((a, b) => b.date.compareTo(a.date));
    return list;
  }

  String _groupHeaderFor(DateTime d) {
    final local = d.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[local.month - 1]} ${local.day}, ${local.year}';
  }

  Future<void> _openFilterSheet() async {
    final t = AppTheme.tokensOf(context);
    var tempDate = _dateFilter;
    var tempType = _typeFilter;
    var tempCat = _categoryFilter;
    var tempPerson = _personIdFilter;
    var tempWs = widget.activeWorkspaceName;
    var typesExpanded = tempType != null;

    final categories = widget.transactions
        .map((e) => e.category?.trim() ?? '')
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheet) => Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
          ),
          decoration: BoxDecoration(
            color: t.elevatedSurface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: t.borderStandard, width: 0.9),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 6),
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Filter ledger',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: t.textPrimary,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setSheet(() {
                        tempDate = 'all';
                        tempType = null;
                        tempCat = null;
                        tempPerson = null;
                        tempWs = 'All workspaces';
                      }),
                      child: const Text('Reset'),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sheetLabel(t, 'DATE RANGE'),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ('all', 'All time'),
                          ('today', 'Today'),
                          ('week', '7 days'),
                          ('month', '30 days'),
                        ].map((opt) {
                          return ChoiceChip(
                            label: Text(
                              opt.$2,
                              style: const TextStyle(
                                fontFamily: AppTheme.fontFamily,
                                fontSize: 12,
                              ),
                            ),
                            selected: tempDate == opt.$1,
                            showCheckmark: false,
                            onSelected: (_) =>
                                setSheet(() => tempDate = opt.$1),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 18),
                      InkWell(
                        onTap: () =>
                            setSheet(() => typesExpanded = !typesExpanded),
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: _sheetLabel(
                                  t,
                                  tempType == null
                                      ? 'TRANSACTION TYPE (ALL)'
                                      : 'TRANSACTION TYPE (${TransactionActivityRow.friendlyType(tempType!).toUpperCase()})',
                                ),
                              ),
                              Icon(
                                typesExpanded
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                size: 18,
                                color: t.textMuted,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (typesExpanded) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text(
                                'All types',
                                style: TextStyle(
                                  fontFamily: AppTheme.fontFamily,
                                  fontSize: 12,
                                ),
                              ),
                              selected: tempType == null,
                              showCheckmark: false,
                              onSelected: (_) =>
                                  setSheet(() => tempType = null),
                            ),
                            ...TransactionType.values.map((type) {
                              return ChoiceChip(
                                label: Text(
                                  TransactionActivityRow.friendlyType(type),
                                  style: const TextStyle(
                                    fontFamily: AppTheme.fontFamily,
                                    fontSize: 12,
                                  ),
                                ),
                                selected: tempType == type,
                                showCheckmark: false,
                                onSelected: (_) => setSheet(
                                  () => tempType =
                                      tempType == type ? null : type,
                                ),
                              );
                            }),
                          ],
                        ),
                      ],
                      if (widget.workspaces.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _sheetLabel(t, 'WORKSPACE'),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: [
                            'All workspaces',
                            ...widget.workspaces.map((w) => w.name),
                          ].contains(tempWs)
                              ? tempWs
                              : 'All workspaces',
                          dropdownColor: t.elevatedSurface,
                          isExpanded: true,
                          items: [
                            'All workspaces',
                            ...widget.workspaces.map((w) => w.name),
                          ]
                              .map(
                                (w) => DropdownMenuItem(
                                  value: w,
                                  child: Text(w),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setSheet(() => tempWs = v);
                          },
                        ),
                      ],
                      if (widget.people.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _sheetLabel(t, 'CONTACT'),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String?>(
                          initialValue: tempPerson,
                          dropdownColor: t.elevatedSurface,
                          isExpanded: true,
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('All contacts'),
                            ),
                            ...widget.people.map(
                              (p) => DropdownMenuItem<String?>(
                                value: p.id,
                                child: Text(
                                  p.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) => setSheet(() => tempPerson = v),
                        ),
                      ],
                      if (categories.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        _sheetLabel(t, 'CATEGORY'),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: categories.map((cat) {
                            return ChoiceChip(
                              label: Text(
                                cat,
                                style: const TextStyle(
                                  fontFamily: AppTheme.fontFamily,
                                  fontSize: 12,
                                ),
                              ),
                              selected: tempCat == cat,
                              showCheckmark: false,
                              onSelected: (_) => setSheet(
                                () => tempCat = tempCat == cat ? null : cat,
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton(
                    onPressed: () {
                      setState(() {
                        _dateFilter = tempDate;
                        _typeFilter = tempType;
                        _categoryFilter = tempCat;
                        _personIdFilter = tempPerson;
                      });
                      if (tempWs != widget.activeWorkspaceName) {
                        widget.onWorkspaceChanged(tempWs);
                      }
                      Navigator.pop(sheetCtx);
                    },
                    child: const Text('Apply filters'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetLabel(UdharThemeTokens t, String text) => Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.9,
          color: t.textMuted,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final hPad = widget.wide ? 28.0 : 20.0;
    final bottomPad = widget.wide
        ? 28.0
        : FloatingNavigationBar.bottomClearance(context);
    final filtered = _filtered();
    final totalPaisa =
        filtered.fold<int>(0, (sum, tx) => sum + tx.amount.paisa);

    // Group chronologically by date heading.
    final groups = <String, List<LedgerTransaction>>{};
    for (final tx in filtered) {
      final key = _groupHeaderFor(tx.date);
      groups.putIfAbsent(key, () => []).add(tx);
    }

    final overflowMenu = PopupMenuButton<String>(
      tooltip: 'Ledger options',
      color: t.elevatedSurface,
      icon: Icon(Icons.more_vert_rounded, color: t.textSecondary),
      onSelected: (action) {
        if (action == 'export') widget.onExportStatements(filtered);
        if (action == 'reset') _resetFilters();
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'export',
          child: Row(
            children: [
              Icon(Icons.file_download_outlined, size: 18),
              SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Export Statement / CSV',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        if (_activeFilterCount > 0 || _query.isNotEmpty)
          const PopupMenuItem(
            value: 'reset',
            child: Row(
              children: [
                Icon(Icons.refresh_rounded, size: 18),
                SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Reset filters',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.wide)
          SecondaryScreenHeader(
            title: 'Ledger',
            workspaces: widget.workspaces,
            activeWorkspaceName: widget.activeWorkspaceName,
            onWorkspaceChanged: widget.onWorkspaceChanged,
            syncEngine: widget.syncEngine,
            isAuthenticated: widget.isAuthenticated,
            activeWorkspaceId: widget.activeWorkspaceId,
            isSigningIn: widget.isSigningIn,
            workspaceController: widget.workspaceController,
            wsClient: widget.wsClient,
            horizontalPadding: hPad,
            trailing: overflowMenu,
          )
        else
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Ledger',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      color: t.textPrimary,
                    ),
                  ),
                ),
                if (widget.onAddTransaction != null) ...[
                  FilledButton.icon(
                    onPressed: widget.onAddTransaction,
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add transaction'),
                  ),
                  const SizedBox(width: 8),
                ],
                overflowMenu,
              ],
            ),
          ),

        // Search + Filter control row
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: LedgerScreen.searchFieldKey,
                  controller: _searchCtrl,
                  onChanged: (val) => setState(() => _query = val),
                  style: TextStyle(fontSize: 14, color: t.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Search ledger',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 19,
                      color: t.textMuted,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: Icon(
                              Icons.close_rounded,
                              size: 17,
                              color: t.textMuted,
                            ),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                button: true,
                label: 'Filter ledger',
                child: InkWell(
                  onTap: _openFilterSheet,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: _activeFilterCount > 0
                          ? t.interactiveBlue.withValues(alpha: 0.16)
                          : t.inputBackground,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _activeFilterCount > 0
                            ? t.primaryBlue.withValues(alpha: 0.45)
                            : t.borderSubtle,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.tune_rounded,
                          size: 18,
                          color: _activeFilterCount > 0
                              ? t.lightBlue
                              : t.textSecondary,
                        ),
                        if (_activeFilterCount > 0) ...[
                          const SizedBox(width: 5),
                          Text(
                            '$_activeFilterCount',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: t.lightBlue,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Concise summary line + reset button if filtered
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.concealed
                      ? '${filtered.length} ${filtered.length == 1 ? 'entry' : 'entries'}'
                      : '${filtered.length} ${filtered.length == 1 ? 'entry' : 'entries'} · ${Money.fromPaisa(totalPaisa).formatted} volume',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: t.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (_activeFilterCount > 0 || _query.isNotEmpty)
                InkWell(
                  onTap: _resetFilters,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      'Reset',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: t.primaryBlue,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),

        // Grouped transactions list
        Expanded(
          child: filtered.isEmpty
              ? ListView(
                  padding: EdgeInsets.fromLTRB(hPad, 28, hPad, bottomPad),
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 32,
                      ),
                      decoration: BoxDecoration(
                        color: t.cardBackground,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: t.borderSubtle, width: 0.8),
                      ),
                      child: Column(
                        children: [
                          Text(
                            widget.transactions.isEmpty
                                ? 'No transactions yet'
                                : 'No matching transactions',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: t.textSecondary,
                            ),
                          ),
                          if (_activeFilterCount > 0 || _query.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            TextButton(
                              onPressed: _resetFilters,
                              child: const Text('Reset filters'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                )
              : ListView(
                  padding: EdgeInsets.fromLTRB(hPad, 0, hPad, bottomPad),
                  children: groups.entries.map((entry) {
                    final groupItems = entry.value;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 8),
                            child: Text(
                              entry.key.toUpperCase(),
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
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: t.borderSubtle,
                                width: 0.8,
                              ),
                            ),
                            child: Column(
                              children: List.generate(groupItems.length, (i) {
                                final tx = groupItems[i];
                                final isLast = i == groupItems.length - 1;
                                return Column(
                                  children: [
                                    TransactionActivityRow(
                                      transaction: tx,
                                      people: widget.people,
                                      workspaces: widget.workspaces,
                                      concealed: widget.concealed,
                                      showWorkspaceTag:
                                          widget.activeWorkspaceName ==
                                              'All workspaces',
                                      showDate: false,
                                      onTap: () => widget.onTransactionTap(tx),
                                    ),
                                    if (!isLast)
                                      Divider(
                                        height: 1,
                                        indent: 66,
                                        endIndent: 16,
                                        color: t.borderSubtle,
                                      ),
                                  ],
                                );
                              }),
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }
}
