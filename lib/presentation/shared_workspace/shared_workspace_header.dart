import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/domain/entities.dart';
import '../../theme/app_theme.dart';
import 'shared_workspace_keys.dart';

/// Compact header for the interactive Shared Workspace Dashboard.
///
/// Left: actual workspace name (`⌄` selector) + singular/plural roommate count.
/// Right: calendar pill showing active local month/year (`Dec 2026`).
class SharedWorkspaceHeader extends StatelessWidget {
  const SharedWorkspaceHeader({
    super.key,
    required this.workspaceName,
    required this.participantSubtitle,
    required this.selectedMonth,
    required this.onWorkspaceTap,
    required this.onMonthTap,
    this.onAccountTap,
    this.horizontalPadding = 20,
  });

  final String workspaceName;
  final String participantSubtitle;
  final DateTime selectedMonth;
  final VoidCallback onWorkspaceTap;
  final VoidCallback onMonthTap;
  final VoidCallback? onAccountTap;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final monthLabel = DateFormat('MMM yyyy').format(selectedMonth);
    final isCompact = MediaQuery.sizeOf(context).width < 340;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final isLargeText = textScale >= 1.5;
    final stackHeader = isLargeText;

    final workspaceSelector = Semantics(
      button: true,
      label: 'Switch workspace, currently $workspaceName',
      child: InkWell(
        key: SharedWorkspaceKeys.workspaceSelectorButton,
        onTap: onWorkspaceTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: isLargeText
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      workspaceName,
                      maxLines: isLargeText ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: isCompact
                            ? 18
                            : isLargeText
                                ? 19
                                : 22,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.45,
                        color: t.textPrimary,
                        height: 1.15,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Padding(
                    padding: EdgeInsets.only(top: isLargeText ? 3 : 0),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: t.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.people_outline_rounded,
                    size: 14,
                    color: t.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      participantSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: t.textMuted,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final monthButton = Semantics(
      button: true,
      label: 'Select month, currently $monthLabel',
      child: InkWell(
        key: SharedWorkspaceKeys.monthSelectorButton,
        onTap: onMonthTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: t.cardBackground,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: t.borderStandard),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.calendar_today_outlined,
                size: 14,
                color: t.textSecondary,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    monthLabel,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: t.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Padding(
      key: SharedWorkspaceKeys.header,
      padding: EdgeInsets.fromLTRB(horizontalPadding, 10, horizontalPadding, 8),
      child: stackHeader
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                workspaceSelector,
                const SizedBox(height: 8),
                monthButton,
              ],
            )
          : Row(
              crossAxisAlignment: isLargeText
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                Expanded(child: workspaceSelector),
                const SizedBox(width: 10),
                monthButton,
              ],
            ),
    );
  }
}

/// Themed workspace selector modal bottom sheet reusing existing workspaces.
Future<void> showWorkspacePickerSheet(
  BuildContext context, {
  required List<Workspace> workspaces,
  required String activeWorkspaceName,
  required ValueChanged<String> onSelected,
  VoidCallback? onManageWorkspaces,
  VoidCallback? onAccountTap,
}) async {
  final t = AppTheme.tokensOf(context);
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: t.elevatedSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      final options = <({String name, WorkspaceType? type, bool isShared})>[
        (name: 'All workspaces', type: null, isShared: false),
        for (final w in workspaces)
          (name: w.name, type: w.type, isShared: w.isSharedWorkspace),
      ];
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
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
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Switch workspace',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                  ),
                  if (onAccountTap != null)
                    IconButton(
                      tooltip: 'Account',
                      onPressed: () {
                        Navigator.pop(ctx);
                        onAccountTap();
                      },
                      icon: Icon(
                        Icons.account_circle_outlined,
                        color: t.textSecondary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: options.length,
                  separatorBuilder: (_, __) => Divider(
                    height: 1,
                    color: t.borderSubtle,
                  ),
                  itemBuilder: (_, idx) {
                    final opt = options[idx];
                    final active = opt.name == activeWorkspaceName;
                    final icon = switch (opt.type) {
                      null => Icons.layers_outlined,
                      WorkspaceType.personal => Icons.person_outline_rounded,
                      WorkspaceType.household => Icons.apartment_rounded,
                      WorkspaceType.rental => Icons.home_work_outlined,
                      WorkspaceType.freelance => Icons.laptop_mac_outlined,
                      WorkspaceType.business => Icons.business_outlined,
                    };
                    final subtitle = switch (opt.type) {
                      null => 'Combined overview',
                      WorkspaceType.household => 'Shared workspace',
                      final other =>
                        '${other.name[0].toUpperCase()}${other.name.substring(1)}',
                    };
                    return ListTile(
                      key: SharedWorkspaceKeys.workspaceOption(opt.name),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      leading: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: active
                              ? t.interactiveBlue.withValues(alpha: 0.18)
                              : t.inputBackground,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: active
                                ? t.primaryBlue.withValues(alpha: 0.45)
                                : t.borderSubtle,
                          ),
                        ),
                        child: Icon(
                          icon,
                          size: 18,
                          color: active ? t.primaryBlue : t.textSecondary,
                        ),
                      ),
                      title: Text(
                        opt.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight:
                              active ? FontWeight.w600 : FontWeight.w500,
                          color: t.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        subtitle,
                        style: TextStyle(fontSize: 11.5, color: t.textMuted),
                      ),
                      trailing: active
                          ? Icon(
                              Icons.check_rounded,
                              size: 19,
                              color: t.primaryBlue,
                            )
                          : null,
                      onTap: () {
                        Navigator.pop(ctx);
                        onSelected(opt.name);
                      },
                    );
                  },
                ),
              ),
              if (onManageWorkspaces != null) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    onManageWorkspaces();
                  },
                  icon: const Icon(Icons.tune_rounded, size: 17),
                  label: const Text('Manage workspaces'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: t.textPrimary,
                    side: BorderSide(color: t.borderStandard),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

/// Themed month/year picker modal bottom sheet for scoping shared expenses.
Future<DateTime?> showMonthYearPickerSheet(
  BuildContext context, {
  required DateTime initialMonth,
}) async {
  final t = AppTheme.tokensOf(context);
  var year = initialMonth.year;
  const monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  return showModalBottomSheet<DateTime>(
    context: context,
    backgroundColor: t.elevatedSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: t.borderHighlighted,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      tooltip: 'Previous year',
                      onPressed: () => setSheetState(() => year--),
                      icon: Icon(
                        Icons.chevron_left_rounded,
                        color: t.textPrimary,
                      ),
                    ),
                    Text(
                      '$year',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: t.textPrimary,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Next year',
                      onPressed: () => setSheetState(() => year++),
                      icon: Icon(
                        Icons.chevron_right_rounded,
                        color: t.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.85,
                  ),
                  itemCount: 12,
                  itemBuilder: (_, idx) {
                    final month = idx + 1;
                    final selected =
                        year == initialMonth.year && month == initialMonth.month;
                    return InkWell(
                      onTap: () => Navigator.pop(ctx, DateTime(year, month)),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected
                              ? t.interactiveBlue.withValues(alpha: 0.24)
                              : t.inputBackground,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: selected
                                ? t.primaryBlue.withValues(alpha: 0.65)
                                : t.borderSubtle,
                          ),
                        ),
                        child: Text(
                          monthNames[idx],
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                            color: selected ? t.textPrimary : t.textSecondary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
