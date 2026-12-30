import 'package:flutter/material.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'shared_workspace_keys.dart';

enum SharedWorkspaceTab { expenses, roommates }

/// Equal-width two-option segmented control (`Expenses | Roommates`) matching
/// the Phase 8E reference mockups with smooth animated pill indicator.
class WorkspaceViewSwitcher extends StatelessWidget {
  const WorkspaceViewSwitcher({
    super.key,
    required this.selected,
    required this.onChanged,
    this.horizontalPadding = 20,
  });

  final SharedWorkspaceTab selected;
  final ValueChanged<SharedWorkspaceTab> onChanged;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final isExpenses = selected == SharedWorkspaceTab.expenses;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Container(
        height: 44,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: t.cardBackground,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: t.borderStandard, width: 0.9),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final pillWidth = constraints.maxWidth / 2;
            return Stack(
              children: [
                AnimatedAlign(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 300),
                  curve: AppCurves.liquid,
                  alignment: isExpenses
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Container(
                    width: pillWidth,
                    height: double.infinity,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF16324E), Color(0xFF1C3F61)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(
                        color: t.primaryBlue.withValues(alpha: 0.30),
                        width: 0.8,
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: _SegmentButton(
                        key: SharedWorkspaceKeys.expensesTabButton,
                        label: 'Expenses',
                        selected: isExpenses,
                        onTap: () => onChanged(SharedWorkspaceTab.expenses),
                      ),
                    ),
                    Expanded(
                      child: _SegmentButton(
                        key: SharedWorkspaceKeys.roommatesTabButton,
                        label: 'Roommates',
                        selected: !isExpenses,
                        onTap: () => onChanged(SharedWorkspaceTab.roommates),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(19),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? t.textPrimary : t.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
