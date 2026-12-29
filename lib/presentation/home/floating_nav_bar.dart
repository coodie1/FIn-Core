import 'dart:ui';
import 'package:flutter/material.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';

/// Refined floating capsule bottom navigation bar:
/// `HOME | PEOPLE | CENTRAL ADD (+) | LEDGER | MORE`.
///
/// The center Add button is an action rather than a persistent tab.
/// Scroll views should reserve [bottomClearance] to prevent occlusion.
class FloatingNavigationBar extends StatelessWidget {
  const FloatingNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.onAddTap,
  });

  /// Internal nav index matching UdharApp's shell indices:
  /// - 0: Home
  /// - 1: People
  /// - 4: Ledger
  /// - 5: More
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onAddTap;

  /// Rendered capsule height + floating bottom margin + breathing room.
  static const double barHeight = 64.0;
  static const double floatingMarginBottom = 14.0;
  static const double reservedBottomInset = barHeight + floatingMarginBottom + 24.0;

  static double bottomClearance(BuildContext context) {
    return MediaQuery.paddingOf(context).bottom + reservedBottomInset;
  }

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final showLabels = MediaQuery.textScalerOf(context).scale(1.0) <= 1.2;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        bottomInset > 0 ? bottomInset + 6 : floatingMarginBottom,
      ),
      child: Container(
        height: barHeight,
        decoration: BoxDecoration(
          color: t.bottomNavBackground.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(32),
          border: Border.all(
            color: t.borderSubtle,
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 18,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Expanded(
                    child: _NavDestinationItem(
                      icon: Icons.home_outlined,
                      activeIcon: Icons.home_rounded,
                      label: 'Home',
                      selected: selectedIndex == 0,
                      showLabel: showLabels,
                      onTap: () => onSelect(0),
                    ),
                  ),
                  Expanded(
                    child: _NavDestinationItem(
                      icon: Icons.people_outline_rounded,
                      activeIcon: Icons.people_rounded,
                      label: 'People',
                      selected: selectedIndex == 1,
                      showLabel: showLabels,
                      onTap: () => onSelect(1),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Semantics(
                      button: true,
                      label: 'Record money',
                      child: PressableScale(
                        onTap: onAddTap,
                        pressedScale: 0.92,
                        child: Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: t.primaryBlue,
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.add_rounded,
                            size: 26,
                            color: Color(0xFF06101B),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: _NavDestinationItem(
                      icon: Icons.receipt_long_outlined,
                      activeIcon: Icons.receipt_long_rounded,
                      label: 'Ledger',
                      selected: selectedIndex == 4,
                      showLabel: showLabels,
                      onTap: () => onSelect(4),
                    ),
                  ),
                  Expanded(
                    child: _NavDestinationItem(
                      icon: Icons.more_horiz_rounded,
                      activeIcon: Icons.more_horiz_rounded,
                      label: 'More',
                      selected: selectedIndex == 5,
                      showLabel: showLabels,
                      onTap: () => onSelect(5),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavDestinationItem extends StatelessWidget {
  const _NavDestinationItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.showLabel,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AppTheme.tokensOf(context);
    final reduced = AppMotion.isReducedMotion(context);
    final activeColor = t.primaryBlue;
    final inactiveColor = t.textMuted;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: SizedBox(
          height: 52,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: reduced ? Duration.zero : AppDurations.small,
                curve: AppCurves.enter,
                padding: EdgeInsets.symmetric(
                  horizontal: selected ? 10 : 4,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? activeColor.withValues(alpha: 0.14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  selected ? activeIcon : icon,
                  size: 21,
                  color: selected ? activeColor : inactiveColor,
                ),
              ),
              if (showLabel) ...[
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? activeColor : inactiveColor,
                    letterSpacing: 0.1,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
