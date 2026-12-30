import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../domain/repositories/repositories.dart';
import '../../features/auth/auth_session_service.dart';
import '../domain/entities.dart';
import '../security/encryption_service.dart';
import '../security/workspace_access_controller.dart';

/// Secure-storage key persisting per-account last selected cloud workspace UUID.
const String kActiveWorkspaceSelectionKey = 'udharbook_active_ws_v1';

/// Lifecycle states of cloud workspace resolution for the active session.
enum WorkspaceInitStatus {
  localOnly,
  loading,
  creating,
  ready,
  needsSelection,
  failed,
  accessRevoked,
  sessionExpired,
}

/// Authoritative cloud workspace metadata returned by `GET/POST /api/v1/workspaces`.
class CloudWorkspaceInfo {
  final String id;
  final String name;
  final String type;
  final String color;
  final String? description;
  final String role;
  final DateTime? createdAt;

  const CloudWorkspaceInfo({
    required this.id,
    required this.name,
    this.type = 'personal',
    this.color = '#0F766E',
    this.description,
    this.role = 'owner',
    this.createdAt,
  });

  WorkspaceType get workspaceType => WorkspaceType.values.firstWhere(
        (t) => t.name == type.toLowerCase(),
        orElse: () => WorkspaceType.personal,
      );

  Workspace toLocalWorkspace() => Workspace(
        id: id,
        name: name,
        type: workspaceType,
        color: color.isNotEmpty ? color : '#0F766E',
        description: description,
        createdAt: createdAt ?? DateTime.now().toUtc(),
        isDemo: false,
      );

  static CloudWorkspaceInfo? tryFromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';
    if (!WorkspaceIdValidator.isValidUuid(id) || name.isEmpty) {
      return null;
    }
    final createdRaw = json['created_at']?.toString();
    return CloudWorkspaceInfo(
      id: id,
      name: name,
      type: json['type']?.toString().trim() ?? 'personal',
      color: json['color']?.toString().trim() ?? '#0F766E',
      description: json['description']?.toString(),
      role: json['role']?.toString().trim().toLowerCase() ?? 'owner',
      createdAt: createdRaw != null ? DateTime.tryParse(createdRaw)?.toUtc() : null,
    );
  }
}

/// Shared UUID and placeholder validation helpers to ensure `'default-workspace'`
/// or synthetic IDs are never dispatched to PostgreSQL endpoints.
abstract final class WorkspaceIdValidator {
  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static bool isValidUuid(String? id) {
    if (id == null) return false;
    return _uuidRegex.hasMatch(id.trim());
  }

  static bool isPlaceholder(String? id) {
    final trimmed = id?.trim().toLowerCase() ?? '';
    return trimmed.isEmpty ||
        trimmed == 'default-workspace' ||
        trimmed == 'all' ||
        trimmed == 'all workspaces';
  }
}

/// Persistence boundary for per-account last selected cloud workspace UUID.
abstract class IActiveWorkspaceStore {
  Future<String?> readLastWorkspaceId(String accountId);
  Future<void> writeLastWorkspaceId(String accountId, String workspaceId);
  Future<void> clearLastWorkspaceId(String accountId);
}

class InMemoryActiveWorkspaceStore implements IActiveWorkspaceStore {
  final Map<String, String> _selected = {};

  @override
  Future<String?> readLastWorkspaceId(String accountId) async =>
      _selected[accountId.trim()];

  @override
  Future<void> writeLastWorkspaceId(
    String accountId,
    String workspaceId,
  ) async {
    _selected[accountId.trim()] = workspaceId.trim();
  }

  @override
  Future<void> clearLastWorkspaceId(String accountId) async {
    _selected.remove(accountId.trim());
  }
}

class SecureActiveWorkspaceStore implements IActiveWorkspaceStore {
  final SecureKeyStore keyStore;
  final String storageKey;

  const SecureActiveWorkspaceStore({
    required this.keyStore,
    this.storageKey = kActiveWorkspaceSelectionKey,
  });

  Future<Map<String, String>> _readAll() async {
    try {
      final raw = await keyStore.read(storageKey);
      if (raw == null || raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, String>{};
      for (final entry in decoded.entries) {
        final k = entry.key.toString().trim();
        final v = entry.value?.toString().trim() ?? '';
        if (k.isNotEmpty && WorkspaceIdValidator.isValidUuid(v)) {
          result[k] = v;
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeAll(Map<String, String> map) async {
    await keyStore.write(storageKey, jsonEncode(map));
  }

  @override
  Future<String?> readLastWorkspaceId(String accountId) async {
    final all = await _readAll();
    return all[accountId.trim()];
  }

  @override
  Future<void> writeLastWorkspaceId(
    String accountId,
    String workspaceId,
  ) async {
    final acct = accountId.trim();
    final ws = workspaceId.trim();
    if (acct.isEmpty || !WorkspaceIdValidator.isValidUuid(ws)) return;
    final all = await _readAll();
    all[acct] = ws;
    await _writeAll(all);
  }

  @override
  Future<void> clearLastWorkspaceId(String accountId) async {
    final acct = accountId.trim();
    if (acct.isEmpty) return;
    final all = await _readAll();
    if (all.remove(acct) != null) {
      await _writeAll(all);
    }
  }
}

/// Centralized single source of truth for the active authenticated cloud
/// workspace UUID.
///
/// Safety invariants:
/// - Never creates a workspace after network failure, timeout, HTTP 401/403/5xx,
///   or malformed JSON.
/// - Only calls `POST /api/v1/workspaces` after `GET /api/v1/workspaces` returns
///   HTTP 200 with a verified empty list.
/// - Coalesces concurrent initialization calls into one single-flight request.
/// - If a `POST /api/v1/workspaces` outcome is ambiguous (timeout / dropped
///   socket), re-queries `GET /api/v1/workspaces` before retrying to prevent
///   duplicate workspace creation.
/// - Restores the previous workspace selection strictly per `(accountId)` and
///   only when still authorized by the server and unrestricted locally.
/// - Never falls back to `'default-workspace'` or another workspace when access
///   is revoked.
class ActiveWorkspaceController extends ChangeNotifier {
  final AuthSessionService authService;
  final IActiveWorkspaceStore store;
  final WorkspaceAccessController? accessController;
  final IWorkspaceRepository? localWorkspaceRepo;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Duration requestTimeout;

  WorkspaceInitStatus _status = WorkspaceInitStatus.localOnly;
  List<CloudWorkspaceInfo> _workspaces = const [];
  String? _activeWorkspaceId;
  String? _lastError;
  int? _lastHttpStatus;
  String? _lastAccountId;
  bool _createOutcomeAmbiguous = false;
  Future<void>? _initInFlight;
  int _generation = 0;

  ActiveWorkspaceController({
    required this.authService,
    IActiveWorkspaceStore? store,
    this.accessController,
    this.localWorkspaceRepo,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 45),
  })  : store = store ?? InMemoryActiveWorkspaceStore(),
        _ownsClient = client == null,
        _httpClient = client ?? http.Client();

  WorkspaceInitStatus get status => _status;
  List<CloudWorkspaceInfo> get workspaces => List.unmodifiable(_workspaces);
  String? get activeWorkspaceId => _activeWorkspaceId;
  String? get lastError => _lastError;
  int? get lastHttpStatus => _lastHttpStatus;
  bool get needsSelection => _status == WorkspaceInitStatus.needsSelection;
  bool get isBusy =>
      _status == WorkspaceInitStatus.loading ||
      _status == WorkspaceInitStatus.creating;
  bool get createOutcomeAmbiguous => _createOutcomeAmbiguous;

  CloudWorkspaceInfo? get activeWorkspace {
    final id = _activeWorkspaceId;
    if (id == null) return null;
    for (final ws in _workspaces) {
      if (ws.id == id) return ws;
    }
    return null;
  }

  /// True only when authenticated with a verified, non-restricted cloud UUID.
  bool get isReadyForCloudSync {
    if (!authService.isAuthenticated || authService.isMockSession) return false;
    final id = _activeWorkspaceId;
    if (_status != WorkspaceInitStatus.ready ||
        !WorkspaceIdValidator.isValidUuid(id)) {
      return false;
    }
    final userId = authService.currentUser?.id;
    if (accessController != null &&
        accessController!.isWorkspaceRestricted(id!, accountId: userId)) {
      return false;
    }
    return true;
  }

  /// Clears in-memory cloud workspace state immediately on logout or switch.
  void resetForLogout() {
    _generation++;
    _initInFlight = null;
    _workspaces = const [];
    _activeWorkspaceId = null;
    _lastError = null;
    _lastHttpStatus = null;
    _lastAccountId = null;
    _createOutcomeAmbiguous = false;
    _status = WorkspaceInitStatus.localOnly;
    notifyListeners();
  }

  /// Initializes authorized cloud workspaces for the current authenticated user.
  /// Coalesces concurrent calls into a single-flight Future.
  Future<void> initializeForCurrentSession({
    bool allowAutoCreate = true,
    bool forceRefresh = false,
  }) {
    if (!authService.isAuthenticated) {
      resetForLogout();
      return Future.value();
    }

    final currentUserId = authService.currentUser?.id;
    if (currentUserId != null && _lastAccountId != currentUserId) {
      _generation++;
      _initInFlight = null;
      _workspaces = const [];
      _activeWorkspaceId = null;
      _createOutcomeAmbiguous = false;
      _lastAccountId = currentUserId;
    }

    if (authService.isMockSession) {
      final mockWsId = authService.currentUser?.workspaces.keys.firstOrNull;
      if (mockWsId != null && mockWsId.isNotEmpty) {
        _activeWorkspaceId = mockWsId;
        _workspaces = [
          CloudWorkspaceInfo(
            id: mockWsId,
            name: 'Dev Workspace',
            role: authService.currentUser?.workspaces[mockWsId] ?? 'owner',
          ),
        ];
        _status = WorkspaceInitStatus.ready;
      } else {
        _status = WorkspaceInitStatus.localOnly;
      }
      _lastError = null;
      notifyListeners();
      return Future.value();
    }

    if (!forceRefresh &&
        _status == WorkspaceInitStatus.ready &&
        WorkspaceIdValidator.isValidUuid(_activeWorkspaceId)) {
      return Future.value();
    }

    final existing = _initInFlight;
    if (existing != null) {
      return existing;
    }

    final gen = _generation;
    final future = _runInitialize(
      expectedGeneration: gen,
      expectedAccountId: currentUserId!,
      allowAutoCreate: allowAutoCreate,
    );
    _initInFlight = future;
    future.whenComplete(() {
      if (identical(_initInFlight, future)) {
        _initInFlight = null;
      }
    });
    return future;
  }

  Future<void> _runInitialize({
    required int expectedGeneration,
    required String expectedAccountId,
    required bool allowAutoCreate,
  }) async {
    _status = WorkspaceInitStatus.loading;
    _lastError = null;
    _lastHttpStatus = null;
    notifyListeners();

    final fetchResult = await _fetchAuthorizedWorkspaces();
    if (!_isGenerationCurrent(expectedGeneration, expectedAccountId)) return;

    if (fetchResult.sessionExpired) {
      _workspaces = const [];
      _activeWorkspaceId = null;
      _status = WorkspaceInitStatus.sessionExpired;
      _lastError = 'Your session expired. Please sign in again.';
      notifyListeners();
      return;
    }

    if (!fetchResult.success) {
      _status = WorkspaceInitStatus.failed;
      _lastError = fetchResult.errorMessage ??
          'Could not load workspaces from UdharBook server.';
      notifyListeners();
      return;
    }

    final fetched = fetchResult.workspaces!;
    await _reconcileMemberships(expectedAccountId, fetched);
    if (!_isGenerationCurrent(expectedGeneration, expectedAccountId)) return;

    final accessible = _filterAccessible(expectedAccountId, fetched);
    if (fetched.isNotEmpty && accessible.isEmpty) {
      _workspaces = fetched;
      _activeWorkspaceId = null;
      _status = WorkspaceInitStatus.accessRevoked;
      _lastError = 'Access to your cloud workspace(s) has been revoked.';
      notifyListeners();
      return;
    }

    if (accessible.isNotEmpty) {
      _createOutcomeAmbiguous = false;
      _workspaces = accessible;
      await _cacheWorkspacesLocally(accessible);
      if (!_isGenerationCurrent(expectedGeneration, expectedAccountId)) return;
      await _applySelectionFromList(expectedAccountId, accessible);
      notifyListeners();
      return;
    }

    // Verified HTTP 200 empty list!
    if (!allowAutoCreate) {
      _workspaces = const [];
      _activeWorkspaceId = null;
      _status = WorkspaceInitStatus.needsSelection;
      notifyListeners();
      return;
    }

    // If a prior creation request timed out / dropped ambiguously, do NOT
    // blindly POST again — require explicit user retry after confirming empty.
    if (_createOutcomeAmbiguous) {
      _workspaces = const [];
      _activeWorkspaceId = null;
      _status = WorkspaceInitStatus.failed;
      _lastError =
          'A previous workspace creation request did not receive confirmation. Tap Retry to verify and continue.';
      _createOutcomeAmbiguous = false;
      notifyListeners();
      return;
    }

    _status = WorkspaceInitStatus.creating;
    _lastError = null;
    notifyListeners();

    final created = await _createWorkspaceRemote(
      name: 'Personal Ledger',
      type: 'personal',
      color: '#0F766E',
      description: 'Default personal cloud workspace',
    );
    if (!_isGenerationCurrent(expectedGeneration, expectedAccountId)) return;

    if (created.sessionExpired) {
      _status = WorkspaceInitStatus.sessionExpired;
      _lastError = 'Your session expired. Please sign in again.';
      notifyListeners();
      return;
    }

    if (created.workspace != null) {
      _createOutcomeAmbiguous = false;
      final ws = created.workspace!;
      _workspaces = [ws];
      _activeWorkspaceId = ws.id;
      _status = WorkspaceInitStatus.ready;
      await store.writeLastWorkspaceId(expectedAccountId, ws.id);
      await _cacheWorkspacesLocally([ws]);
      notifyListeners();
      return;
    }

    if (created.ambiguousOutcome) {
      _createOutcomeAmbiguous = true;
      // Immediately re-query GET once to adopt the workspace if server committed it.
      final verifyFetch = await _fetchAuthorizedWorkspaces();
      if (!_isGenerationCurrent(expectedGeneration, expectedAccountId)) return;
      if (verifyFetch.success &&
          verifyFetch.workspaces != null &&
          verifyFetch.workspaces!.isNotEmpty) {
        _createOutcomeAmbiguous = false;
        final verified = _filterAccessible(
          expectedAccountId,
          verifyFetch.workspaces!,
        );
        if (verified.isNotEmpty) {
          _workspaces = verified;
          await _cacheWorkspacesLocally(verified);
          await _applySelectionFromList(expectedAccountId, verified);
          notifyListeners();
          return;
        }
      }
    }

    _status = WorkspaceInitStatus.failed;
    _lastError = created.errorMessage ??
        'Could not create your initial cloud workspace. Please try again.';
    notifyListeners();
  }

  /// Selects an authorized cloud workspace UUID for the active user.
  Future<bool> selectWorkspace(String workspaceId) async {
    final userId = authService.currentUser?.id;
    if (userId == null || !authService.isAuthenticated) return false;
    final trimmed = workspaceId.trim();
    if (WorkspaceIdValidator.isPlaceholder(trimmed) ||
        (!authService.isMockSession && !WorkspaceIdValidator.isValidUuid(trimmed))) {
      return false;
    }
    if (accessController != null &&
        accessController!.isWorkspaceRestricted(trimmed, accountId: userId)) {
      return false;
    }
    final match = _workspaces.where((w) => w.id == trimmed).firstOrNull;
    if (match == null) return false;

    _activeWorkspaceId = match.id;
    _status = WorkspaceInitStatus.ready;
    _lastError = null;
    if (!authService.isMockSession) {
      await store.writeLastWorkspaceId(userId, match.id);
    }
    notifyListeners();
    return true;
  }

  /// Explicitly creates a new cloud workspace via `POST /api/v1/workspaces`.
  Future<CloudWorkspaceInfo?> createWorkspace({
    required String name,
    String type = 'personal',
    String color = '#0F766E',
    String? description,
  }) async {
    final userId = authService.currentUser?.id;
    if (userId == null || !authService.isAuthenticated || authService.isMockSession) {
      return null;
    }
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      _lastError = 'Workspace name cannot be empty.';
      notifyListeners();
      return null;
    }

    final gen = _generation;
    _status = WorkspaceInitStatus.creating;
    _lastError = null;
    notifyListeners();

    final created = await _createWorkspaceRemote(
      name: trimmedName,
      type: type,
      color: color,
      description: description,
    );
    if (!_isGenerationCurrent(gen, userId)) return null;

    if (created.sessionExpired) {
      _status = WorkspaceInitStatus.sessionExpired;
      _lastError = 'Your session expired. Please sign in again.';
      notifyListeners();
      return null;
    }

    if (created.workspace != null) {
      final ws = created.workspace!;
      _workspaces = [
        ws,
        ..._workspaces.where((existing) => existing.id != ws.id),
      ];
      _activeWorkspaceId = ws.id;
      _status = WorkspaceInitStatus.ready;
      await store.writeLastWorkspaceId(userId, ws.id);
      await _cacheWorkspacesLocally([ws]);
      notifyListeners();
      return ws;
    }

    _status = _workspaces.isEmpty
        ? WorkspaceInitStatus.failed
        : (_activeWorkspaceId != null
            ? WorkspaceInitStatus.ready
            : WorkspaceInitStatus.needsSelection);
    _lastError = created.errorMessage ?? 'Could not create workspace.';
    notifyListeners();
    return null;
  }

  /// Handles confirmed revocation for [workspaceId] without ever silently
  /// jumping to a placeholder ID.
  Future<void> handleWorkspaceRevoked(String workspaceId) async {
    final userId = authService.currentUser?.id;
    if (userId == null) return;
    final trimmed = workspaceId.trim();

    if (accessController != null) {
      final observedGen = accessController!.generationFor(userId, trimmed);
      await accessController!.markRevoked(
        accountId: userId,
        workspaceId: trimmed,
        observedGeneration: observedGen,
      );
    }

    final remaining = _workspaces
        .where(
          (w) =>
              w.id != trimmed &&
              !(accessController?.isWorkspaceRestricted(
                    w.id,
                    accountId: userId,
                  ) ??
                  false),
        )
        .toList();

    _workspaces = remaining;
    if (_activeWorkspaceId == trimmed) {
      _activeWorkspaceId = null;
      await store.clearLastWorkspaceId(userId);
      if (remaining.isEmpty) {
        _status = WorkspaceInitStatus.accessRevoked;
        _lastError = 'Access to your workspace has been revoked.';
      } else if (remaining.length == 1) {
        _activeWorkspaceId = remaining.first.id;
        _status = WorkspaceInitStatus.ready;
        await store.writeLastWorkspaceId(userId, remaining.first.id);
      } else {
        _status = WorkspaceInitStatus.needsSelection;
      }
    }
    notifyListeners();
  }

  bool _isGenerationCurrent(int expectedGen, String expectedAccountId) {
    return _generation == expectedGen &&
        authService.isAuthenticated &&
        authService.currentUser?.id == expectedAccountId;
  }

  List<CloudWorkspaceInfo> _filterAccessible(
    String accountId,
    List<CloudWorkspaceInfo> items,
  ) {
    final ac = accessController;
    if (ac == null) return items;
    return items
        .where((w) => !ac.isWorkspaceRestricted(w.id, accountId: accountId))
        .toList();
  }

  Future<void> _reconcileMemberships(
    String accountId,
    List<CloudWorkspaceInfo> fetched,
  ) async {
    final ac = accessController;
    if (ac == null) return;
    final activeIds = <String>{for (final w in fetched) w.id};
    for (final ws in fetched) {
      if (ac.isWorkspaceRestricted(ws.id, accountId: accountId)) {
        final gen = ac.generationFor(accountId, ws.id);
        await ac.restoreAccess(
          accountId: accountId,
          workspaceId: ws.id,
          observedGeneration: gen,
          verifiedRole: ws.role,
        );
      }
    }
    for (final prevId in ac.restrictedWorkspaceIdsFor(accountId)) {
      if (!activeIds.contains(prevId)) continue;
    }
  }

  Future<void> _applySelectionFromList(
    String accountId,
    List<CloudWorkspaceInfo> accessible,
  ) async {
    final savedId = await store.readLastWorkspaceId(accountId);
    if (savedId != null && accessible.any((w) => w.id == savedId)) {
      _activeWorkspaceId = savedId;
      _status = WorkspaceInitStatus.ready;
      return;
    }
    if (accessible.length == 1) {
      _activeWorkspaceId = accessible.first.id;
      _status = WorkspaceInitStatus.ready;
      await store.writeLastWorkspaceId(accountId, accessible.first.id);
      return;
    }
    _activeWorkspaceId = null;
    _status = WorkspaceInitStatus.needsSelection;
  }

  Future<void> _cacheWorkspacesLocally(List<CloudWorkspaceInfo> items) async {
    final repo = localWorkspaceRepo;
    if (repo == null) return;
    for (final ws in items) {
      try {
        await repo.save(ws.toLocalWorkspace());
      } catch (e) {
        developer.log(
          'Failed to cache cloud workspace locally: ${e.runtimeType}',
          name: 'UdharBook.Workspace',
        );
      }
    }
  }

  Future<_FetchWorkspacesResult> _fetchAuthorizedWorkspaces() async {
    final uri = Uri.parse('${authService.apiBaseUrl}/api/v1/workspaces');
    try {
      final res = await authService.sendAuthenticatedRequest(
        (token) {
          final headers = <String, String>{
            'accept': 'application/json',
            if (token != null && token.isNotEmpty)
              'authorization': 'Bearer $token',
          };
          return _httpClient.get(uri, headers: headers).timeout(requestTimeout);
        },
        allowRetry: true,
      );
      _lastHttpStatus = res.statusCode;

      if (res.statusCode == 401) {
        return const _FetchWorkspacesResult.sessionExpired();
      }
      if (res.statusCode != 200) {
        return _FetchWorkspacesResult.failed(
          'Could not load cloud workspaces (HTTP ${res.statusCode}).',
        );
      }

      final dynamic decoded = jsonDecode(res.body);
      final List<dynamic> rawList;
      if (decoded is Map && decoded['workspaces'] is List) {
        rawList = decoded['workspaces'] as List<dynamic>;
      } else if (decoded is List) {
        rawList = decoded;
      } else {
        return const _FetchWorkspacesResult.failed(
          'Received an invalid workspace list from server.',
        );
      }

      final parsed = <CloudWorkspaceInfo>[];
      for (final item in rawList) {
        if (item is Map) {
          final ws = CloudWorkspaceInfo.tryFromJson(
            Map<String, dynamic>.from(item),
          );
          if (ws != null) {
            parsed.add(ws);
          }
        }
      }
      return _FetchWorkspacesResult.ok(parsed);
    } on TimeoutException {
      return const _FetchWorkspacesResult.failed(
        'Timed out loading cloud workspaces. The server may be waking up — tap Retry.',
      );
    } on FormatException {
      return const _FetchWorkspacesResult.failed(
        'Received a malformed workspace response from server.',
      );
    } catch (e) {
      developer.log(
        'Workspace fetch error: type=${e.runtimeType}',
        name: 'UdharBook.Workspace',
      );
      return const _FetchWorkspacesResult.failed(
        'Unable to reach UdharBook server to load workspaces. Offline mode remains active.',
      );
    }
  }

  Future<_CreateWorkspaceResult> _createWorkspaceRemote({
    required String name,
    required String type,
    required String color,
    String? description,
  }) async {
    final uri = Uri.parse('${authService.apiBaseUrl}/api/v1/workspaces');
    final payload = jsonEncode({
      'name': name,
      'type': type,
      'color': color,
      if (description != null && description.trim().isNotEmpty)
        'description': description.trim(),
    });
    try {
      // allowRetry is strictly for HTTP 401 token refresh (rejected before handler).
      final res = await authService.sendAuthenticatedRequest(
        (token) {
          final headers = <String, String>{
            'content-type': 'application/json',
            'accept': 'application/json',
            if (token != null && token.isNotEmpty)
              'authorization': 'Bearer $token',
          };
          return _httpClient
              .post(uri, headers: headers, body: payload)
              .timeout(requestTimeout);
        },
        allowRetry: true,
      );
      _lastHttpStatus = res.statusCode;

      if (res.statusCode == 401) {
        return const _CreateWorkspaceResult.sessionExpired();
      }
      if (res.statusCode != 200 && res.statusCode != 201) {
        return _CreateWorkspaceResult.failed(
          'Could not create cloud workspace (HTTP ${res.statusCode}).',
        );
      }

      final dynamic decoded = jsonDecode(res.body);
      if (decoded is! Map) {
        return const _CreateWorkspaceResult.failed(
          'Server returned an unexpected workspace creation response.',
        );
      }
      final ws = CloudWorkspaceInfo.tryFromJson(
        Map<String, dynamic>.from(decoded),
      );
      if (ws == null) {
        return const _CreateWorkspaceResult.failed(
          'Server returned a workspace without a valid UUID.',
        );
      }
      return _CreateWorkspaceResult.ok(ws);
    } on TimeoutException {
      return const _CreateWorkspaceResult.ambiguous(
        'Timed out creating cloud workspace. Verifying server state before retrying.',
      );
    } on FormatException {
      return const _CreateWorkspaceResult.failed(
        'Received a malformed response while creating workspace.',
      );
    } catch (e) {
      developer.log(
        'Workspace create error: type=${e.runtimeType}',
        name: 'UdharBook.Workspace',
      );
      return const _CreateWorkspaceResult.ambiguous(
        'Connection interrupted while creating workspace. Tap Retry to verify.',
      );
    }
  }

  @override
  void dispose() {
    if (_ownsClient) {
      _httpClient.close();
    }
    super.dispose();
  }
}

class _FetchWorkspacesResult {
  final bool success;
  final bool sessionExpired;
  final List<CloudWorkspaceInfo>? workspaces;
  final String? errorMessage;

  const _FetchWorkspacesResult._({
    required this.success,
    this.sessionExpired = false,
    this.workspaces,
    this.errorMessage,
  });

  const _FetchWorkspacesResult.ok(List<CloudWorkspaceInfo> list)
      : this._(success: true, workspaces: list);
  const _FetchWorkspacesResult.sessionExpired()
      : this._(success: false, sessionExpired: true);
  const _FetchWorkspacesResult.failed(String msg)
      : this._(success: false, errorMessage: msg);
}

class _CreateWorkspaceResult {
  final CloudWorkspaceInfo? workspace;
  final bool sessionExpired;
  final bool ambiguousOutcome;
  final String? errorMessage;

  const _CreateWorkspaceResult._({
    this.workspace,
    this.sessionExpired = false,
    this.ambiguousOutcome = false,
    this.errorMessage,
  });

  const _CreateWorkspaceResult.ok(CloudWorkspaceInfo ws)
      : this._(workspace: ws);
  const _CreateWorkspaceResult.sessionExpired()
      : this._(sessionExpired: true);
  const _CreateWorkspaceResult.ambiguous(String msg)
      : this._(ambiguousOutcome: true, errorMessage: msg);
  const _CreateWorkspaceResult.failed(String msg)
      : this._(errorMessage: msg);
}
