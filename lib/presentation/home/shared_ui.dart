import 'package:flutter/material.dart';
import '../../core/domain/entities.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/sync_websocket_client.dart';
import '../../core/workspaces/active_workspace_controller.dart';
import '../../theme/app_theme.dart';
import '../widgets/sync_status_indicator.dart';

/// Produces up to two meaningful uppercase initials from [name], handling
/// multi-word names (`Ali Raza` → `AR`), single-word names (`Ali` → `A`),
/// extra whitespace, and Unicode letters safely.
String avatarInitials(String name) {
  final cleaned = name.trim();
  if (cleaned.isEmpty) return '?';
  final parts = cleaned
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.length >= 2) {
    final first = String.fromCharCode(parts.first.runes.first);
    final last = String.fromCharCode(parts.last.runes.first);
    return '$first$last'.toUpperCase();
  }
  return String.fromCharCode(parts.first.runes.first).toUpperCase();
}

/// Finds exact and partial existing contact matches for [query].
///
/// Guarantees:
/// - Exact case-insensitive matches are returned in [exactMatch].
/// - Partial/token/prefix matches (e.g. `"Ali"` matching `"Ali Raza"`) are
///   returned in [suggestions] so the UI can ask the user for explicit
///   confirmation — never silently binding ambiguous names.
({Person? exactMatch, List<Person> suggestions}) findContactSuggestions(
  String query,
  List<Person> people,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return (exactMatch: null, suggestions: const []);

  final exact = people
      .where((p) => p.name.trim().toLowerCase() == q)
      .firstOrNull;
  if (exact != null) return (exactMatch: exact, suggestions: const []);

  final matches = <Person>[];
  for (final p in people) {
    final lower = p.name.trim().toLowerCase();
    final tokens = lower.split(RegExp(r'\s+'));
    if (tokens.any((tok) => tok.startsWith(q))) {
      matches.add(p);
    }
  }
  return (exactMatch: null, suggestions: matches);
}

/// Unified compact header for secondary mobile screens (People, Ledger, etc.).
///
/// Consistent with the redesigned Home header: screen title, discreet workspace
/// switcher, optional inline sync indicator, and one clean contextual trailing
/// action / overflow menu. Zero big logos, oversized status pills, or redundant
/// settings/key icons.
class SecondaryScreenHeader extends StatelessWidget {
  const SecondaryScreenHeader({
    super.key,
    required this.title,
    required this.workspaces,
    required this.activeWorkspaceName,
    required this.onWorkspaceChanged,
    this.syncEngine,
    this.isAuthenticated = false,
    this.activeWorkspaceId,
    this.isSigningIn = false,
    this.workspaceController,
    this.wsClient,
    this.trailing,
    this.horizontalPadding = 20,
    this.showSyncWhenNotable = true,
  });

  final String title;
  final List<Workspace> workspaces;
  final String activeWorkspaceName;
  final ValueChanged<String> onWorkspaceChanged;
  final SyncEngine? syncEngine;
  final bool isAuthenticated;
  final String? activeWorkspaceId;
  final bool isSigningIn;
  final ActiveWorkspaceController? workspaceController;
  final SyncWebSocketClient? wsClient;
  final Widget? trailing;
  final double horizontalPadding;
  final bool showSyncWhenNotable;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final names = <String>['All workspaces', ...workspaces.map((w) => w.name)];
    final selectedWs = names.contains(activeWorkspaceName)
        ? activeWorkspaceName
        : 'All workspaces';

    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 12, horizontalPadding, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                    color: t.textPrimary,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PopupMenuButton<String>(
                      tooltip: 'Switch workspace',
                      initialValue: selectedWs,
                      onSelected: onWorkspaceChanged,
                      color: t.elevatedSurface,
                      offset: const Offset(0, 26),
                      itemBuilder: (ctx) => names.map((name) {
                        final active = name == selectedWs;
                        return PopupMenuItem<String>(
                          value: name,
                          child: Row(
                            children: [
                              Icon(
                                active
                                    ? Icons.check_rounded
                                    : Icons.layers_outlined,
                                size: 16,
                                color: active ? t.primaryBlue : t.textMuted,
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  name,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: active
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: active
                                        ? t.textPrimary
                                        : t.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 160),
                            child: Text(
                              selectedWs,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: t.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: t.textMuted,
                          ),
                        ],
                      ),
                    ),
                    if (syncEngine != null &&
                        activeWorkspaceId != null &&
                        showSyncWhenNotable)
                      SyncStatusIndicator(
                        syncEngine: syncEngine!,
                        isAuthenticated: isAuthenticated,
                        isSigningIn: isSigningIn,
                        workspaceController: workspaceController,
                        wsClient: wsClient,
                        activeWorkspaceId: activeWorkspaceId!,
                        compact: true,
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Shared clean transaction row used by both Home `Recent activity` and the
/// grouped `Ledger` list.
///
/// Uses two-letter initials avatars, coral for outgoing cash flows, icy blue
/// for incoming cash flows, tabular figures, and responsive stacking under
/// narrow widths or large accessibility text scales.
class TransactionActivityRow extends StatelessWidget {
  const TransactionActivityRow({
    super.key,
    required this.transaction,
    required this.people,
    this.workspaces = const [],
    this.concealed = false,
    this.showWorkspaceTag = false,
    this.showDate = true,
    this.onTap,
  });

  final LedgerTransaction transaction;
  final List<Person> people;
  final List<Workspace> workspaces;
  final bool concealed;
  final bool showWorkspaceTag;
  final bool showDate;
  final VoidCallback? onTap;

  static bool isOutgoing(TransactionType type) => const {
        TransactionType.expense,
        TransactionType.debtGiven,
        TransactionType.repaymentGiven,
      }.contains(type);

  static String friendlyType(TransactionType type) => switch (type) {
        TransactionType.debtGiven => 'Gave',
        TransactionType.debtReceived => 'Borrowed',
        TransactionType.repaymentReceived => 'Received',
        TransactionType.repaymentGiven => 'Paid back',
        TransactionType.sharedExpense => 'Split bill',
        TransactionType.rentPayment => 'Rent',
        TransactionType.invoicePayment => 'Invoice',
        TransactionType.deposit => 'Deposit',
        TransactionType.refund => 'Refund',
        TransactionType.adjustment => 'Adjustment',
        TransactionType.transfer => 'Transfer',
        TransactionType.expense => 'Expense',
        TransactionType.income => 'Income',
      };

  static IconData iconForType(TransactionType type) => switch (type) {
        TransactionType.debtGiven => Icons.north_east_rounded,
        TransactionType.debtReceived => Icons.south_west_rounded,
        TransactionType.repaymentReceived => Icons.south_west_rounded,
        TransactionType.repaymentGiven => Icons.north_east_rounded,
        TransactionType.sharedExpense => Icons.call_split_rounded,
        TransactionType.rentPayment => Icons.home_outlined,
        TransactionType.income => Icons.arrow_downward_rounded,
        _ => Icons.receipt_long_outlined,
      };

  static String formatShortDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final local = d.toLocal();
    final now = DateTime.now();
    final sameDay = local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    if (sameDay) return 'Today';
    final yesterday = now.subtract(const Duration(days: 1));
    if (local.year == yesterday.year &&
        local.month == yesterday.month &&
        local.day == yesterday.day) {
      return 'Yesterday';
    }
    return '${months[local.month - 1]} ${local.day}';
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final party = transaction.parties.isEmpty
        ? null
        : people
            .where((p) => p.id == transaction.parties.first.personId)
            .firstOrNull;
    final ws = showWorkspaceTag && transaction.workspaceId != null
        ? workspaces
            .where((w) => w.id == transaction.workspaceId)
            .firstOrNull
        : null;

    final outgoing = isOutgoing(transaction.type);
    final amountColor = outgoing ? t.payable : t.receivable;
    final amountText = concealed
        ? '••••'
        : '${outgoing ? '−' : '+'}${transaction.amount.formatted}';
    final dateStr = formatShortDate(transaction.date);

    final metaParts = <String>[
      if (party != null && party.name.trim().isNotEmpty)
        party.name
      else if (transaction.category != null &&
          transaction.category!.trim().isNotEmpty)
        transaction.category!
      else
        friendlyType(transaction.type),
      if (ws != null) ws.name,
      if (showDate) dateStr,
    ];
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    final avatar = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: t.inputBackground,
      ),
      alignment: Alignment.center,
      child: party != null && party.name.trim().isNotEmpty
          ? Text(
              avatarInitials(party.name),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
                color: t.lightBlue,
              ),
            )
          : Icon(
              iconForType(transaction.type),
              size: 18,
              color: t.textSecondary,
            ),
    );

    final amountWidget = Semantics(
      label: concealed
          ? 'Amount hidden'
          : '${outgoing ? 'Outgoing' : 'Incoming'} ${transaction.amount.formatted}',
      excludeSemantics: true,
      child: Text(
        amountText,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: concealed ? t.textSecondary : amountColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final stackAmount =
                constraints.maxWidth < 250 || textScale >= 1.4;
            if (stackAmount) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  avatar,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          transaction.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: t.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          metaParts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: t.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        amountWidget,
                      ],
                    ),
                  ),
                ],
              );
            }

            return Row(
              children: [
                avatar,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        transaction.description,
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
                        metaParts.join(' · '),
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
                amountWidget,
              ],
            );
          },
        ),
      ),
    );
  }
}
