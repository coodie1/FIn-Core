import 'package:flutter/material.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/sync_models.dart';
import '../../theme/app_theme.dart';
import 'conflict_resolution_dialog.dart';

class SyncStatusIndicator extends StatelessWidget {
  final SyncEngine syncEngine;
  final String activeWorkspaceId;

  const SyncStatusIndicator({
    super.key,
    required this.syncEngine,
    required this.activeWorkspaceId,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SyncStatus>(
      stream: syncEngine.statusStream,
      initialData: syncEngine.status,
      builder: (context, snapshot) {
        final status = snapshot.data ?? const SyncStatus();
        return _buildPill(context, status);
      },
    );
  }

  Widget _buildPill(BuildContext context, SyncStatus status) {
    Color bg;
    Color fg;
    IconData icon;
    String label;

    switch (status.state) {
      case SyncState.pulling:
      case SyncState.pushing:
        bg = Colors.blueAccent.withValues(alpha: 0.15);
        fg = Colors.lightBlueAccent;
        icon = Icons.sync_rounded;
        label = 'Syncing...';
        break;
      case SyncState.resolvingConflicts:
        bg = Colors.redAccent.withValues(alpha: 0.2);
        fg = Colors.redAccent;
        icon = Icons.warning_amber_rounded;
        label = 'Conflict';
        break;
      case SyncState.offline:
      case SyncState.error:
        bg = Colors.orangeAccent.withValues(alpha: 0.15);
        fg = Colors.orangeAccent;
        icon = Icons.cloud_off_rounded;
        label = status.pendingOperationsCount > 0
            ? '${status.pendingOperationsCount} queued'
            : 'Offline';
        break;
      case SyncState.idle:
        bg = AppTheme.emerald.withValues(alpha: 0.2);
        fg = AppTheme.softEmerald;
        icon = Icons.cloud_done_rounded;
        label = status.pendingOperationsCount > 0
            ? '${status.pendingOperationsCount} pending'
            : 'Synced';
        break;
    }

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => _showSyncDetails(context, status),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: fg.withValues(alpha: 0.4), width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status.state == SyncState.pulling || status.state == SyncState.pushing)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(fg),
                ),
              )
            else
              Icon(icon, size: 15, color: fg),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSyncDetails(BuildContext context, SyncStatus status) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF071B16).withValues(alpha: 0.96),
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
                status.state.name.toUpperCase(),
                status.state == SyncState.idle ? AppTheme.softEmerald : Colors.orangeAccent,
              ),
              const SizedBox(height: 10),
              _detailRow(
                'Queued Mutations',
                '${status.pendingOperationsCount} operations',
                Colors.white70,
              ),
              const SizedBox(height: 10),
              _detailRow(
                'Server Cursor',
                'v${status.lastSyncVersion}',
                Colors.white70,
              ),
              const SizedBox(height: 10),
              _detailRow(
                'Last Synced',
                status.lastSyncTime != null
                    ? '${status.lastSyncTime!.hour.toString().padLeft(2, '0')}:${status.lastSyncTime!.minute.toString().padLeft(2, '0')}:${status.lastSyncTime!.second.toString().padLeft(2, '0')}'
                    : 'Never',
                Colors.white70,
              ),
              if (status.lastError != null) ...[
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
              if (status.state == SyncState.resolvingConflicts) ...[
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
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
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
