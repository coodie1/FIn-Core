import 'package:flutter/material.dart';
import '../../core/domain/entities.dart';
import '../../core/domain/money.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/sync_websocket_client.dart';
import '../../core/workspaces/active_workspace_controller.dart';
import '../../data/services/contact_ledger_calculator.dart';
import '../../theme/app_theme.dart';
import 'floating_nav_bar.dart';
import 'shared_ui.dart';

enum PeopleFilter { all, receive, pay, settled }

/// Redesigned Midnight-Blue People screen.
///
/// Order:
/// 1. Compact People header (+ workspace context + Add person action).
/// 2. Search field (`Search people`, matches name & phone).
/// 3. Financial status filters (`All`, `You'll receive`, `You'll pay`, `Settled`).
/// 4. Cohesive grouped contact list with hairline dividers & 2-letter initials.
///
/// Phone numbers remain available inside the contact detail sheet rather than
/// cluttering every default list row.
class PeopleScreen extends StatefulWidget {
  static const Key searchFieldKey = Key('people_search_field');

  const PeopleScreen({
    super.key,
    required this.people,
    required this.transactions,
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
    required this.onAddPerson,
    required this.onGaveMoney,
    required this.onReceivedMoney,
    required this.onSettleUp,
    required this.onScheduleReminder,
    required this.onSendReminder,
    required this.onViewStatement,
    required this.onTransactionTap,
  });

  final List<Person> people;
  final List<LedgerTransaction> transactions;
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

  final VoidCallback onAddPerson;
  final ValueChanged<Person> onGaveMoney;
  final ValueChanged<Person> onReceivedMoney;
  final void Function(Person person, Money balance) onSettleUp;
  final void Function(Person person, Money balance) onScheduleReminder;
  final void Function(Person person, Money balance) onSendReminder;
  final void Function(
    Person person,
    List<LedgerTransaction> entries,
    int netPaisa,
  ) onViewStatement;
  final ValueChanged<LedgerTransaction> onTransactionTap;

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  PeopleFilter _filter = PeopleFilter.all;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _openContactDetail(
    BuildContext context,
    Person person,
    List<LedgerTransaction> entries,
    int netPaisa,
  ) {
    final t = AppTheme.tokensOf(context);
    final sorted = List<LedgerTransaction>.from(entries)
      ..sort((a, b) => b.date.compareTo(a.date));
    final isReceivable = netPaisa > 0;
    final isPayable = netPaisa < 0;
    final balanceColor = isReceivable
        ? t.receivable
        : isPayable
            ? t.payable
            : t.textSecondary;
    final balanceLabel = isReceivable
        ? "You'll receive"
        : isPayable
            ? "You'll pay"
            : 'Settled';
    final balanceMoney = Money.fromPaisa(netPaisa.abs());

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.85,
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
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Flexible(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                shrinkWrap: true,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: t.inputBackground,
                          border: Border.all(color: t.borderSubtle),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          avatarInitials(person.name),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: t.lightBlue,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              person.name,
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w600,
                                color: t.textPrimary,
                              ),
                            ),
                            if (person.phone != null &&
                                person.phone!.trim().isNotEmpty)
                              Text(
                                person.phone!,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: t.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheetCtx),
                        icon: Icon(Icons.close_rounded, color: t.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: t.cardBackground,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: t.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                balanceLabel,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: t.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                balanceMoney.formatted,
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600,
                                  color: balanceColor,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '${entries.length} ${entries.length == 1 ? 'entry' : 'entries'}',
                          style: TextStyle(fontSize: 12, color: t.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          widget.onGaveMoney(person);
                        },
                        icon: const Icon(Icons.north_east_rounded, size: 15),
                        label: const Text('Gave'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          widget.onReceivedMoney(person);
                        },
                        icon: const Icon(Icons.south_west_rounded, size: 15),
                        label: const Text('Received'),
                      ),
                      if (netPaisa != 0)
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetCtx);
                            widget.onSettleUp(person, Money.fromPaisa(netPaisa));
                          },
                          icon: const Icon(Icons.check_circle_outline, size: 15),
                          label: const Text('Settle up'),
                        ),
                      if (netPaisa > 0) ...[
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetCtx);
                            widget.onSendReminder(
                              person,
                              Money.fromPaisa(netPaisa),
                            );
                          },
                          icon: const Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 15,
                          ),
                          label: const Text('Remind'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetCtx);
                            widget.onScheduleReminder(
                              person,
                              Money.fromPaisa(netPaisa),
                            );
                          },
                          icon: const Icon(Icons.schedule_outlined, size: 15),
                          label: const Text('Schedule reminder'),
                        ),
                      ],
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          widget.onViewStatement(person, entries, netPaisa);
                        },
                        icon: const Icon(Icons.description_outlined, size: 15),
                        label: const Text('Statement'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'History',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: t.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (sorted.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        'No transactions with ${person.name} yet.',
                        style: TextStyle(fontSize: 13, color: t.textMuted),
                      ),
                    )
                  else
                    Container(
                      decoration: BoxDecoration(
                        color: t.cardBackground,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: t.borderSubtle),
                      ),
                      child: Column(
                        children: List.generate(sorted.length, (i) {
                          final tx = sorted[i];
                          return Column(
                            children: [
                              TransactionActivityRow(
                                transaction: tx,
                                people: widget.people,
                                onTap: () {
                                  Navigator.pop(sheetCtx);
                                  widget.onTransactionTap(tx);
                                },
                              ),
                              if (i < sorted.length - 1)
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
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final hPad = widget.wide ? 28.0 : 20.0;
    final bottomPad = widget.wide
        ? 28.0
        : FloatingNavigationBar.bottomClearance(context);
    final q = _query.trim().toLowerCase();

    final rows = widget.people.map((p) {
      final entries = widget.transactions
          .where((tx) => tx.parties.any((x) => x.personId == p.id))
          .toList();
      final netPaisa = ContactLedgerCalculator.calculateNetPaisa(
        personId: p.id,
        transactions: entries,
      );
      return (person: p, entries: entries, netPaisa: netPaisa);
    }).where((row) {
      if (_filter == PeopleFilter.receive && row.netPaisa <= 0) return false;
      if (_filter == PeopleFilter.pay && row.netPaisa >= 0) return false;
      if (_filter == PeopleFilter.settled && row.netPaisa != 0) return false;
      if (q.isNotEmpty) {
        final nameMatch = row.person.name.toLowerCase().contains(q);
        final phoneMatch =
            (row.person.phone ?? '').toLowerCase().contains(q);
        if (!nameMatch && !phoneMatch) return false;
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final absCmp = b.netPaisa.abs().compareTo(a.netPaisa.abs());
        if (absCmp != 0) return absCmp;
        return a.person.name.toLowerCase().compareTo(b.person.name.toLowerCase());
      });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.wide)
          SecondaryScreenHeader(
            title: 'People',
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
            trailing: FilledButton.icon(
              onPressed: widget.onAddPerson,
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
              label: const Text('Add', style: TextStyle(fontSize: 13)),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
              ),
            ),
          )
        else
          Padding(
            padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'People',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      color: t.textPrimary,
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: widget.onAddPerson,
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
                  label: const Text('Add person', style: TextStyle(fontSize: 13)),
                ),
              ],
            ),
          ),

        // Search field
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 10),
          child: TextField(
            key: PeopleScreen.searchFieldKey,
            controller: _searchCtrl,
            onChanged: (val) => setState(() => _query = val),
            style: TextStyle(fontSize: 14, color: t.textPrimary),
            decoration: InputDecoration(
              hintText: 'Search people',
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

        // Financial status filters (all 4 immediately visible without clipping)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _filterChip(t, 'All', PeopleFilter.all),
              _filterChip(t, "You'll receive", PeopleFilter.receive),
              _filterChip(t, "You'll pay", PeopleFilter.pay),
              _filterChip(t, 'Settled', PeopleFilter.settled),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Grouped contact list
        Expanded(
          child: rows.isEmpty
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
                            widget.people.isEmpty
                                ? 'No contacts yet'
                                : 'No people match this filter',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: t.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextButton.icon(
                            onPressed: widget.people.isEmpty
                                ? widget.onAddPerson
                                : () {
                                    _searchCtrl.clear();
                                    setState(() {
                                      _query = '';
                                      _filter = PeopleFilter.all;
                                    });
                                  },
                            icon: Icon(
                              widget.people.isEmpty
                                  ? Icons.person_add_alt_1_outlined
                                  : Icons.refresh_rounded,
                              size: 16,
                            ),
                            label: Text(
                              widget.people.isEmpty
                                  ? 'Add person'
                                  : 'Clear filters',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : ListView(
                  padding: EdgeInsets.fromLTRB(hPad, 0, hPad, bottomPad),
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: t.cardBackground,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: t.borderSubtle, width: 0.8),
                      ),
                      child: Column(
                        children: List.generate(rows.length, (i) {
                          final row = rows[i];
                          final isLast = i == rows.length - 1;
                          final isReceive = row.netPaisa > 0;
                          final isPay = row.netPaisa < 0;
                          final amtColor = isReceive
                              ? t.receivable
                              : isPay
                                  ? t.payable
                                  : t.textMuted;
                          final amtLabel = row.netPaisa == 0
                              ? 'Settled'
                              : '${isReceive ? '+' : '−'}${Money.fromPaisa(row.netPaisa.abs()).formatted}';
                          final statusHint = isReceive
                              ? 'To receive'
                              : isPay
                                  ? 'To pay'
                                  : 'Even';
                          final countLabel =
                              '${row.entries.length} ${row.entries.length == 1 ? 'entry' : 'entries'}';

                          return Column(
                            children: [
                              InkWell(
                                onTap: () => _openContactDetail(
                                  context,
                                  row.person,
                                  row.entries,
                                  row.netPaisa,
                                ),
                                borderRadius: BorderRadius.circular(18),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 13,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 40,
                                        height: 40,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: t.inputBackground,
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          avatarInitials(row.person.name),
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: t.lightBlue,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              row.person.name,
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
                                              '$countLabel · $statusHint',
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
                                      Text(
                                        amtLabel,
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w600,
                                          color: amtColor,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (!isLast)
                                Divider(
                                  height: 1,
                                  indent: 68,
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
        ),
      ],
    );
  }

  Widget _filterChip(UdharThemeTokens t, String label, PeopleFilter filter) {
    final selected = _filter == filter;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? t.softHighlight : t.textSecondary,
        ),
      ),
      selected: selected,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => setState(() => _filter = filter),
    );
  }
}
