import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../theme/app_theme.dart';
import '../auth/auth_session_service.dart';

class AuditLogDialog {
  static void show(
    BuildContext context, {
    required String workspaceId,
    required String workspaceName,
    required AuthSessionService authService,
    http.Client? client,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _AuditLogSheet(
        workspaceId: workspaceId,
        workspaceName: workspaceName,
        authService: authService,
        client: client,
      ),
    );
  }
}

class _AuditLogSheet extends StatefulWidget {
  final String workspaceId;
  final String workspaceName;
  final AuthSessionService authService;
  final http.Client? client;

  const _AuditLogSheet({
    required this.workspaceId,
    required this.workspaceName,
    required this.authService,
    this.client,
  });

  @override
  State<_AuditLogSheet> createState() => _AuditLogSheetState();
}

class _AuditLogSheetState extends State<_AuditLogSheet> {
  final List<Map<String, dynamic>> _entries = [];
  late final http.Client _client;
  late final bool _ownsClient;
  bool _loading = true;
  String? _error;
  String _actionFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _ownsClient = widget.client == null;
    _client = widget.client ?? http.Client();
    _fetchAuditLogs();
  }

  @override
  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
    super.dispose();
  }

  Future<void> _fetchAuditLogs() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final uri = Uri.parse(
        '${widget.authService.apiBaseUrl}/api/v1/workspaces/${widget.workspaceId}/audit-log',
      );
      final res = await widget.authService.sendAuthenticatedRequest(
        (token) => _client.get(
          uri,
          headers: {
            'content-type': 'application/json',
            if (token != null && token.isNotEmpty)
              'authorization': 'Bearer $token',
          },
        ).timeout(const Duration(seconds: 4)),
        allowRetry: true,
        refreshClient: widget.client,
      );

      if (!mounted) return;
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is! Map<String, dynamic>) {
          setState(() {
            _entries.clear();
            _error = 'Audit log response format was invalid.';
            _loading = false;
          });
          return;
        }
        final rawList = decoded['entries'];
        final list = rawList is List
            ? rawList
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[];
        setState(() {
          _entries
            ..clear()
            ..addAll(list);
          _loading = false;
        });
      } else if (res.statusCode == 401) {
        setState(() {
          _entries.clear();
          _error = 'Please sign in to view workspace audit logs.';
          _loading = false;
        });
      } else if (res.statusCode == 403) {
        setState(() {
          _entries.clear();
          _error = 'Access restricted: Only Workspace Owners and Admins can view audit logs.';
          _loading = false;
        });
      } else {
        setState(() {
          _entries.clear();
          _error = 'Could not load audit logs (HTTP ${res.statusCode}). Please try again.';
          _loading = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _entries.clear();
        _error = 'Audit logs are unavailable while offline or the server cannot be reached.';
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _filteredEntries {
    if (_actionFilter == 'ALL') return _entries;
    return _entries.where((e) => e['action'] == _actionFilter).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        left: 20,
        right: 20,
        top: 24,
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: BoxDecoration(
        color: AppTheme.elevatedSurface.withValues(alpha: 0.96),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: Colors.white12),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppTheme.emerald.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.security_rounded, color: AppTheme.softEmerald, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Audit Trail Log',
                            style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'Immutable append-only ledger (${widget.workspaceName})',
                            style: const TextStyle(color: Colors.white54, fontSize: 11),
                          ),
                        ],
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
                    onPressed: _fetchAuditLogs,
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Filter Chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ['ALL', 'INSERT', 'UPDATE', 'DELETE'].map((action) {
                    final isSel = _actionFilter == action;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(action, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                        selected: isSel,
                        selectedColor: AppTheme.emerald.withValues(alpha: 0.35),
                        backgroundColor: Colors.white.withValues(alpha: 0.05),
                        side: BorderSide(
                          color: isSel ? AppTheme.brightEmerald : Colors.white12,
                        ),
                        onSelected: (_) => setState(() => _actionFilter = action),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 12),

              if (_loading)
                const Center(
                  child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.lock_person_outlined, color: Colors.redAccent),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                      ),
                    ],
                  ),
                )
              else if (_filteredEntries.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text('No audit events found.', style: TextStyle(color: Colors.white54)),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _filteredEntries.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (ctx, idx) {
                      final item = _filteredEntries[idx];
                      return _buildAuditCard(item);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAuditCard(Map<String, dynamic> item) {
    final action = item['action'] as String? ?? 'INSERT';
    final table = item['table_name'] as String? ?? 'ledger_transactions';
    final user = item['changed_by'] as String? ?? 'System';
    final createdAt = item['created_at'] != null ? DateTime.tryParse(item['created_at'].toString()) : null;
    final timeStr = createdAt != null
        ? '${createdAt.hour.toString().padLeft(2, '0')}:${createdAt.minute.toString().padLeft(2, '0')}'
        : '';

    Color actionColor = AppTheme.softEmerald;
    if (action == 'UPDATE') actionColor = Colors.cyanAccent;
    if (action == 'DELETE') actionColor = Colors.redAccent;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: actionColor.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      action,
                      style: TextStyle(color: actionColor, fontSize: 10, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    table,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ],
              ),
              Text(
                timeStr,
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Actor: $user', style: const TextStyle(color: Colors.white70, fontSize: 11)),
              Text(
                () {
                  final rawId = (item['record_id'] ?? '').toString();
                  final shortId =
                      rawId.length > 8 ? '${rawId.substring(0, 8)}...' : rawId;
                  return 'ID: ${shortId.isEmpty ? 'n/a' : shortId}';
                }(),
                style: const TextStyle(color: Colors.white38, fontSize: 10, fontFamily: 'monospace'),
              ),
            ],
          ),
          if (item['new_data'] != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black38,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                jsonEncode(item['new_data']),
                style: const TextStyle(color: AppTheme.softEmerald, fontSize: 10, fontFamily: 'monospace'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
