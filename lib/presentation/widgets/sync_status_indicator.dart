import 'package:flutter/material.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/sync_models.dart';
import '../../theme/app_animations.dart';
import '../../theme/app_theme.dart';
import 'conflict_resolution_dialog.dart';

class SyncIndicatorDisplay {
  final String label;
  final String stateText;
  final Color bgColor;
  final Color fgColor;
  final IconData icon;
  final bool showSpinner;

  const SyncIndicatorDisplay({
    required this.label,
    required this.stateText,
    required this.bgColor,
    required this.fgColor,
    required this.icon,
    this.showSpinner = false,
  });
}

class SyncStatusIndicator extends StatelessWidget {
  final SyncEngine syncEngine;
  final String activeWorkspaceId;
  final bool? isAuthenticated;
  final bool compact;

  const SyncStatusIndicator({
    super.key,
    required this.syncEngine,
    required this.activeWorkspaceId,
    this.isAuthenticated,
    this.compact = false,
  });

  /// Maps raw [SyncStatus] + auth/workspace context to an honest status label.
  ///
  /// Guarantees:
  /// - Signed-out local-only mode never shows "Synced".
  /// - Never shows "Synced" unless authenticated, idle, queue is empty, and
  ///   [activeWorkspaceId] has actually completed a sync in this session.
  /// - Pending operations, in-flight syncs, conflicts, offline states, and
  ///   errors remain clearly distinguishable.
  static SyncIndicatorDisplay resolveDisplay(
    SyncStatus status, {
    required bool isAuthenticated,
    required String activeWorkspaceId,
  }) {
    if (!isAuthenticated) {
      return SyncIndicatorDisplay(
        label: 'Local only',
        stateText: 'LOCAL ONLY (SIGNED OUT)',
        bgColor: Colors.white.withValues(alpha: 0.08),
        fgColor: AppTheme.mutedLight,
        icon: Icons.smartphone_rounded,
      );
    }

    switch (status.state) {
      case SyncState.pulling:
      case SyncState.pushing:
        return SyncIndicatorDisplay(
          label: 'Syncing...',
          stateText: status.state.name.toUpperCase(),
          bgColor: Colors.blueAccent.withValues(alpha: 0.15),
          fgColor: Colors.lightBlueAccent,
          icon: Icons.sync_rounded,
          showSpinner: true,
        );
      case SyncState.resolvingConflicts:
        return SyncIndicatorDisplay(
          label: 'Conflict',
          stateText: 'RESOLVING CONFLICTS',
          bgColor: Colors.redAccent.withValues(alpha: 0.2),
          fgColor: Colors.redAccent,
          icon: Icons.warning_amber_rounded,
        );
      case SyncState.offline:
        return SyncIndicatorDisplay(
          label: status.pendingOperationsCount > 0
              ? '${status.pendingOperationsCount} queued'
              : 'Offline',
          stateText: 'OFFLINE',
          bgColor: Colors.orangeAccent.withValues(alpha: 0.15),
          fgColor: Colors.orangeAccent,
          icon: Icons.cloud_off_rounded,
        );
      case SyncState.error:
        return SyncIndicatorDisplay(
          label: status.pendingOperationsCount > 0
              ? '${status.pendingOperationsCount} queued'
              : 'Sync error',
          stateText: 'ERROR',
          bgColor: Colors.redAccent.withValues(alpha: 0.18),
          fgColor: Colors.redAccent,
          icon: Icons.error_outline_rounded,
        );
      case SyncState.idle:
        if (status.pendingOperationsCount > 0) {
          return SyncIndicatorDisplay(
            label: '${status.pendingOperationsCount} pending',
            stateText: 'PENDING SYNC',
            bgColor: Colors.amber.withValues(alpha: 0.15),
            fgColor: AppTheme.amber,
            icon: Icons.cloud_upload_outlined,
          );
        }
        final hasSyncedActiveWorkspace = status.lastSyncTime != null &&
            status.lastSyncedWorkspaceId == activeWorkspaceId;
        if (hasSyncedActiveWorkspace) {
          return SyncIndicatorDisplay(
            label: 'Synced',
            stateText: 'SYNCED',
            bgColor: AppTheme.emerald.withValues(alpha: 0.2),
            fgColor: AppTheme.softEmerald,
            icon: Icons.cloud_done_rounded,
          );
        }
        return SyncIndicatorDisplay(
          label: 'Not synced',
          stateText: 'NOT SYNCED',
          bgColor: Colors.white.withValues(alpha: 0.08),
          fgColor: AppTheme.mutedLight,
          icon: Icons.cloud_queue_rounded,
        );
    }
  }

  bool get _effectiveAuthenticated =>
      isAuthenticated ?? syncEngine.isAuthenticated?.call() ?? false;

  @override
  Widget build(BuildContext context) {
    final authed = _effectiveAuthenticated;
    return StreamBuilder<SyncStatus>(
      stream: syncEngine.statusStream,
      initialData: syncEngine.status,
      builder: (context, snapshot) {
        final status = snapshot.data ?? const SyncStatus();
        return _buildPill(context, status, authed);
      },
    );
  }

  Widget _buildPill(
    BuildContext context,
    SyncStatus status,
    bool authed,
  ) {
    final display = resolveDisplay(
      status,
      isAuthenticated: authed,
      activeWorkspaceId: activeWorkspaceId,
    );

    if (compact) {
      return Semantics(
        button: true,
        label: 'Sync status: ${display.label}',
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _showSyncDetails(context, status, display, authed),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
            child: AnimatedStateSwitcher(
              child: Row(
                key: ValueKey<String>('compact-${display.stateText}-${display.label}'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (display.showSpinner)
                    SizedBox(
                      width: 9,
                      height: 9,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        valueColor: AlwaysStoppedAnimation<Color>(display.fgColor),
                      ),
                    )
                  else
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: display.fgColor,
                      ),
                    ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      display.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: display.fgColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => _showSyncDetails(context, status, display, authed),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: display.bgColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: display.fgColor.withValues(alpha: 0.4),
            width: 1,
          ),
        ),
        child: AnimatedStateSwitcher(
          child: Row(
            key: ValueKey<String>('${display.stateText}-${display.label}'),
            mainAxisSize: MainAxisSize.min,
            children: [
              if (display.showSpinner)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(display.fgColor),
                  ),
                )
              else
                Icon(display.icon, size: 15, color: display.fgColor),
              const SizedBox(width: 6),
              Text(
                display.label,
                style: TextStyle(
                  color: display.fgColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Opens the Cloud Sync Status details modal from anywhere (e.g. More).
  static void showDetailsSheet(
    BuildContext context, {
    required SyncEngine syncEngine,
    required bool isAuthenticated,
    required String activeWorkspaceId,
  }) {
    final status = syncEngine.status;
    final display = resolveDisplay(
      status,
      isAuthenticated: isAuthenticated,
      activeWorkspaceId: activeWorkspaceId,
    );
    SyncStatusIndicator(
      syncEngine: syncEngine,
      isAuthenticated: isAuthenticated,
      activeWorkspaceId: activeWorkspaceId,
    )._showSyncDetails(context, status, display, isAuthenticated);
  }

  void _showSyncDetails(
    BuildContext context,
    SyncStatus status,
    SyncIndicatorDisplay display,
    bool authed,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppTheme.elevatedSurface.withValues(alpha: 0.96),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Cloud Sync Status',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white60),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _detailRow(
                'Sync State',
                display.stateText,
                display.fgColor,
              ),
              if (!authed) ...[
                const SizedBox(height: 10),
                const Text(
                  'Records are stored locally in encrypted storage on this device. Sign in to enable cloud backup and multi-device sync.',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
              const SizedBox(height: 10),
              _detailRow(
                'Queued Mutations',
                '${status.pendingOperationsCount} operations',
                Colors.white70,
              ),
              const SizedBox(height: 10),
              _detailRow(
                'Server Cursor',
                'v${status.versionForWorkspace(activeWorkspaceId)}',
                Colors.white70,
              ),
              const SizedBox(height: 10),
              _detailRow(
                'Last Synced',
                (authed &&
                        status.lastSyncTime != null &&
                        status.lastSyncedWorkspaceId == activeWorkspaceId)
                    ? '${status.lastSyncTime!.hour.toString().padLeft(2, '0')}:${status.lastSyncTime!.minute.toString().padLeft(2, '0')}:${status.lastSyncTime!.second.toString().padLeft(2, '0')}'
                    : 'Never',
                Colors.white70,
              ),
              if (status.lastError != null && authed) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    status.lastError!,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 11),
                  ),
                ),
              ],
              const SizedBox(height: 22),
              if (authed && status.state == SyncState.resolvingConflicts) ...[
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      ConflictResolutionDialog.show(
                        context,
                        title: 'Financial Amount Conflict',
                        description:
                            'A concurrent edit changed the amount. Under server-wins integrity rules, the authoritative cloud amount was retained.',
                        serverValue: 'Rs 15,000.00 (v12)',
                        clientValue: 'Rs 14,000.00 (local draft)',
                      );
                    },
                    icon: const Icon(Icons.warning_amber_rounded),
                    label: const Text('Review Financial Conflict'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.amber.shade800,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (authed)
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      syncEngine.synchronize(activeWorkspaceId);
                      Navigator.pop(ctx);
                    },
                    icon: const Icon(Icons.sync_rounded),
                    label: const Text('Sync Now'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.emerald,
                      foregroundColor: const Color(0xFF06101B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _detailRow(String label, String value, Color valueColor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Colors.white60, fontSize: 13)),
        Text(
          value,
          style: TextStyle(color: valueColor, fontWeight: FontWeight.bold, fontSize: 13),
        ),
      ],
    );
  }
}
