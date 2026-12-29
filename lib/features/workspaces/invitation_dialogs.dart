import 'dart:convert';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../../theme/app_theme.dart';
import '../auth/auth_session_service.dart';

class InvitationDialogs {
  static void showInviteModal(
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
      builder: (ctx) => _InviteSheet(
        workspaceId: workspaceId,
        workspaceName: workspaceName,
        authService: authService,
        client: client,
      ),
    );
  }

  static void showJoinModal(
    BuildContext context, {
    required AuthSessionService authService,
    required VoidCallback onJoined,
    http.Client? client,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _JoinSheet(
        authService: authService,
        onJoined: onJoined,
        client: client,
      ),
    );
  }

  static void showManageMembersModal(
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
      builder: (ctx) => _ManageMembersSheet(
        workspaceId: workspaceId,
        workspaceName: workspaceName,
        authService: authService,
        client: client,
      ),
    );
  }
}

class _InviteSheet extends StatefulWidget {
  final String workspaceId;
  final String workspaceName;
  final AuthSessionService authService;
  final http.Client? client;

  const _InviteSheet({
    required this.workspaceId,
    required this.workspaceName,
    required this.authService,
    this.client,
  });

  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  final _emailController = TextEditingController();
  late final http.Client _client = widget.client ?? http.Client();
  late final bool _ownsClient = widget.client == null;
  String _selectedRole = 'editor';
  String? _generatedCode;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _createInvitation() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Please enter an email or phone number.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final body = jsonEncode({
        'email': email,
        'role': _selectedRole,
      });
      final res = await widget.authService.sendAuthenticatedRequest(
        (token) => _client.post(
          Uri.parse('${widget.authService.apiBaseUrl}/api/v1/workspaces/${widget.workspaceId}/invitations'),
          headers: {
            'content-type': 'application/json',
            if (token != null && token.isNotEmpty)
              'authorization': 'Bearer $token',
          },
          body: body,
        ).timeout(const Duration(seconds: 5)),
        allowRetry: true,
        refreshClient: widget.client,
      );

      if (!mounted) return;
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final code = decoded is Map ? decoded['invite_code'] as String? : null;
        if (code == null || code.isEmpty) {
          setState(() {
            _error = 'Server did not return a valid invitation code.';
            _loading = false;
          });
          return;
        }
        setState(() {
          _generatedCode = code;
          _loading = false;
        });
      } else {
        setState(() {
          _error = 'Failed to create invitation (HTTP ${res.statusCode}). Please check permissions and try again.';
          _loading = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Invitations require an active connection to the server. Please try again when online.';
        _loading = false;
      });
    }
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
                children: [
                  const Icon(Icons.group_add_rounded, color: AppTheme.softEmerald, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Invite to ${widget.workspaceName}',
                      style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              if (_generatedCode != null) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppTheme.emerald.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppTheme.brightEmerald.withValues(alpha: 0.4)),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'Invitation Code Generated (Valid for 7 days):',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        _generatedCode!,
                        style: const TextStyle(
                          color: AppTheme.softEmerald,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _generatedCode!));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Invite code copied to clipboard!')),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Copy Code'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.emerald,
                          foregroundColor: const Color(0xFF06101B),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                TextField(
                  controller: _emailController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Invitee Email / Phone',
                    labelStyle: const TextStyle(color: Colors.white60),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.05),
                    prefixIcon: const Icon(Icons.email_outlined, color: Colors.white60),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text('Role: ', style: TextStyle(color: Colors.white70)),
                    const SizedBox(width: 8),
                    DropdownButton<String>(
                      value: _selectedRole,
                      dropdownColor: AppTheme.elevatedSurface,
                      style: const TextStyle(color: Colors.white),
                      items: const [
                        DropdownMenuItem(value: 'editor', child: Text('Editor (Can add/edit transactions)')),
                        DropdownMenuItem(value: 'viewer', child: Text('Viewer (Read-only access)')),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedRole = val);
                      },
                    ),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton(
                    onPressed: _loading ? null : _createInvitation,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.emerald,
                      foregroundColor: const Color(0xFF06101B),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: _loading
                        ? const CircularProgressIndicator(color: Colors.white)
                        : const Text('Generate 7-Day Invite Code'),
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

class _JoinSheet extends StatefulWidget {
  final AuthSessionService authService;
  final VoidCallback onJoined;
  final http.Client? client;

  const _JoinSheet({
    required this.authService,
    required this.onJoined,
    this.client,
  });

  @override
  State<_JoinSheet> createState() => _JoinSheetState();
}

class _JoinSheetState extends State<_JoinSheet> {
  final _codeController = TextEditingController();
  late final http.Client _client = widget.client ?? http.Client();
  late final bool _ownsClient = widget.client == null;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Please enter an invitation code.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final body = jsonEncode({'invite_code': code});
      final res = await widget.authService.sendAuthenticatedRequest(
        (token) => _client.post(
          Uri.parse('${widget.authService.apiBaseUrl}/api/v1/invitations/accept'),
          headers: {
            'content-type': 'application/json',
            if (token != null && token.isNotEmpty)
              'authorization': 'Bearer $token',
          },
          body: body,
        ).timeout(const Duration(seconds: 5)),
        allowRetry: true,
        refreshClient: widget.client,
      );

      if (!mounted) return;
      if (res.statusCode == 200) {
        widget.onJoined();
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppTheme.emerald,
            content: Text('Successfully joined workspace!'),
          ),
        );
      } else {
        setState(() {
          _error = res.statusCode == 401
              ? 'Please sign in before accepting an invitation.'
              : res.statusCode == 403
                  ? 'This invitation is not authorized for your account.'
                  : 'Invalid, expired, or unavailable invitation code (HTTP ${res.statusCode}).';
          _loading = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not reach the server to accept this invitation. Please try again when online.';
        _loading = false;
      });
    }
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
      decoration: BoxDecoration(
        color: AppTheme.elevatedSurface.withValues(alpha: 0.96),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Join Workspace',
            style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'Enter the 12-character invitation code sent by the workspace owner.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _codeController,
            style: const TextStyle(color: Colors.white, letterSpacing: 1.5),
            decoration: InputDecoration(
              labelText: 'Invitation Code',
              labelStyle: const TextStyle(color: Colors.white60),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.05),
              prefixIcon: const Icon(Icons.vpn_key_outlined, color: Colors.white60),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
          ],
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton(
              onPressed: _loading ? null : _join,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.emerald,
                foregroundColor: const Color(0xFF06101B),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: _loading
                  ? const CircularProgressIndicator(color: Colors.white)
                  : const Text('Accept & Join Workspace', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }
}

class WorkspaceMemberItem {
  final String id;
  final String name;
  final String email;
  String role; // owner, admin, editor, viewer
  final bool isOwner;

  WorkspaceMemberItem({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    this.isOwner = false,
  });
}

class _ManageMembersSheet extends StatefulWidget {
  final String workspaceId;
  final String workspaceName;
  final AuthSessionService authService;
  final http.Client? client;

  const _ManageMembersSheet({
    required this.workspaceId,
    required this.workspaceName,
    required this.authService,
    this.client,
  });

  @override
  State<_ManageMembersSheet> createState() => _ManageMembersSheetState();
}

class _ManageMembersSheetState extends State<_ManageMembersSheet> {
  final List<WorkspaceMemberItem> _members = [];
  late final http.Client _client = widget.client ?? http.Client();
  late final bool _ownsClient = widget.client == null;
  bool _loading = true;
  bool _mutating = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  @override
  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
    super.dispose();
  }

  Future<void> _loadMembers() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.authService.sendAuthenticatedRequest(
        (token) => _client.get(
          Uri.parse('${widget.authService.apiBaseUrl}/api/v1/workspaces/${widget.workspaceId}/members'),
          headers: {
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
        final rawList = decoded is List
            ? decoded
            : (decoded is Map ? decoded['members'] : null);
        if (rawList is! List) {
          setState(() {
            _members.clear();
            _error = 'Member list response was invalid.';
            _loading = false;
          });
          return;
        }
        final items = rawList.whereType<Map>().map((raw) {
          final map = Map<String, dynamic>.from(raw);
          final role = map['role']?.toString() ?? 'viewer';
          return WorkspaceMemberItem(
            id: map['id']?.toString() ?? '',
            name: map['display_name']?.toString() ?? 'Member',
            email: map['email']?.toString() ?? '',
            role: role,
            isOwner: role == 'owner',
          );
        }).where((m) => m.id.isNotEmpty).toList();

        setState(() {
          _members
            ..clear()
            ..addAll(items);
          _loading = false;
        });
        return;
      }

      setState(() {
        _members.clear();
        _error = res.statusCode == 401
            ? 'Please sign in to view workspace members.'
            : res.statusCode == 403
                ? 'You do not have permission to view members of this workspace.'
                : 'Could not load workspace members (HTTP ${res.statusCode}).';
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _members.clear();
        _error = 'Workspace members are unavailable while offline or the server cannot be reached.';
        _loading = false;
      });
    }
  }

  Future<void> _changeRole(WorkspaceMemberItem member, String newRole) async {
    if (_mutating) return;
    setState(() => _mutating = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final body = jsonEncode({'role': newRole});
      final res = await widget.authService.sendAuthenticatedRequest(
        (token) => _client.put(
          Uri.parse(
            '${widget.authService.apiBaseUrl}/api/v1/workspaces/${widget.workspaceId}/members/${member.id}/role',
          ),
          headers: {
            'content-type': 'application/json',
            if (token != null && token.isNotEmpty)
              'authorization': 'Bearer $token',
          },
          body: body,
        ).timeout(const Duration(seconds: 5)),
        allowRetry: true,
        refreshClient: widget.client,
      );

      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() => member.role = newRole);
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.emerald,
            content: Text('Updated ${member.name} role to ${newRole.toUpperCase()}'),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Could not update role for ${member.name} (HTTP ${res.statusCode}).'),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not reach server to update ${member.name}\'s role.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _removeMember(WorkspaceMemberItem member) async {
    if (_mutating) return;
    setState(() => _mutating = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await widget.authService.sendAuthenticatedRequest(
        (token) => _client.delete(
          Uri.parse(
            '${widget.authService.apiBaseUrl}/api/v1/workspaces/${widget.workspaceId}/members/${member.id}',
          ),
          headers: {
            if (token != null && token.isNotEmpty)
              'authorization': 'Bearer $token',
          },
        ).timeout(const Duration(seconds: 5)),
        allowRetry: true,
        refreshClient: widget.client,
      );

      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() => _members.remove(member));
        messenger.showSnackBar(
          SnackBar(
            content: Text('Removed ${member.name} from workspace.'),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Could not remove ${member.name} (HTTP ${res.statusCode}).'),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not reach server to remove ${member.name}.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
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
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      decoration: BoxDecoration(
        color: AppTheme.elevatedSurface.withValues(alpha: 0.96),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(color: Colors.white12),
      ),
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
                  const Icon(Icons.people_alt_rounded, color: AppTheme.softEmerald, size: 22),
                  const SizedBox(width: 10),
                  Text(
                    'Members (${_members.length})',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  InvitationDialogs.showInviteModal(
                    context,
                    workspaceId: widget.workspaceId,
                    workspaceName: widget.workspaceName,
                    authService: widget.authService,
                  );
                },
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Invite'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  foregroundColor: const Color(0xFF06101B),
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (_error != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            )
          else if (_members.isEmpty)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No members found.', style: TextStyle(color: Colors.white54)),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _members.length,
                separatorBuilder: (_, __) => const Divider(color: Colors.white10, height: 1),
                itemBuilder: (ctx, index) {
                  final member = _members[index];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: member.isOwner ? AppTheme.emerald : Colors.white12,
                      child: Text(
                        member.name.isNotEmpty ? member.name[0].toUpperCase() : 'M',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                    title: Text(
                      member.name,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      member.email,
                      style: const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (member.isOwner)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppTheme.emerald.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text('OWNER', style: TextStyle(color: AppTheme.softEmerald, fontSize: 10, fontWeight: FontWeight.bold)),
                          )
                        else ...[
                          DropdownButton<String>(
                            value: member.role,
                            dropdownColor: AppTheme.elevatedSurface,
                            style: const TextStyle(color: Colors.white, fontSize: 12),
                            underline: const SizedBox(),
                            items: const [
                              DropdownMenuItem(value: 'admin', child: Text('Admin')),
                              DropdownMenuItem(value: 'editor', child: Text('Editor')),
                              DropdownMenuItem(value: 'viewer', child: Text('Viewer')),
                            ],
                            onChanged: (val) {
                              if (val != null) _changeRole(member, val);
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline, color: Colors.redAccent, size: 18),
                            tooltip: 'Remove Member',
                            onPressed: () => _removeMember(member),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
