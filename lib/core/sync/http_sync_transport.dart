import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'sync_engine.dart';

/// Thrown when the sync server responds with a non-200 HTTP status.
class SyncHttpException implements Exception {
  final int statusCode;
  final String message;
  final String? errorCode;

  const SyncHttpException({
    required this.statusCode,
    required this.message,
    this.errorCode,
  });

  bool get isServerError => statusCode >= 500;

  /// True strictly when the server confirmed absent/inactive workspace
  /// membership (`403` + `error.code == WORKSPACE_MEMBERSHIP_REVOKED`).
  /// Ordinary action-level 403s, 401s, timeouts, and 5xx never match.
  bool get isWorkspaceMembershipRevoked =>
      statusCode == 403 && errorCode == 'WORKSPACE_MEMBERSHIP_REVOKED';

  static String? parseErrorCode(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map && err['code'] is String) {
          return err['code'] as String;
        }
      }
    } catch (_) {
      // Ignore malformed error body; leave errorCode null so callers fail safely.
    }
    return null;
  }

  @override
  String toString() => errorCode != null
      ? 'SyncHttpException($statusCode, $errorCode): $message'
      : 'SyncHttpException($statusCode): $message';
}

/// Thrown when a sync request fails at the transport layer (offline, DNS,
/// socket error, or timeout) without receiving an HTTP response.
class SyncNetworkException implements Exception {
  final String message;
  final Object cause;

  const SyncNetworkException({required this.message, required this.cause});

  @override
  String toString() => 'SyncNetworkException: $message';
}

typedef AuthenticatedRequestExecutor = Future<http.Response> Function(
  Future<http.Response> Function(String? accessToken) send, {
  bool allowRetry,
});

class HttpSyncTransport implements ISyncTransport {
  final String baseUrl;
  final String Function()? getAuthToken;
  final AuthenticatedRequestExecutor? authenticatedRequest;
  final http.Client _client;
  final bool _ownsClient;
  final Duration pullTimeout;
  final Duration pushTimeout;

  HttpSyncTransport({
    required this.baseUrl,
    this.getAuthToken,
    this.authenticatedRequest,
    http.Client? client,
    this.pullTimeout = const Duration(seconds: 35),
    this.pushTimeout = const Duration(seconds: 45),
  })  : _ownsClient = client == null,
        _client = client ?? http.Client();

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  Map<String, String> _buildHeaders({String? tokenOverride}) {
    final headers = {
      'content-type': 'application/json',
      'accept': 'application/json',
    };
    final token = tokenOverride ?? (getAuthToken != null ? getAuthToken!() : '');
    if (token.isNotEmpty) {
      headers['authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Future<http.Response> _execute(
    Future<http.Response> Function(String? accessToken) send, {
    required bool allowRetry,
  }) {
    final executor = authenticatedRequest;
    if (executor != null) {
      return executor(send, allowRetry: allowRetry);
    }
    return send(null);
  }

  @override
  Future<Map<String, dynamic>> pull({
    required String workspaceId,
    required int sinceVersion,
    String? afterId,
    int limit = 200,
  }) async {
    var url =
        '$baseUrl/api/v1/workspaces/$workspaceId/sync/pull?since_version=$sinceVersion&limit=$limit';
    if (afterId != null && afterId.isNotEmpty) {
      url += '&after_id=$afterId';
    }
    final uri = Uri.parse(url);

    final http.Response res;
    try {
      res = await _execute(
        (token) => _client
            .get(uri, headers: _buildHeaders(tokenOverride: token))
            .timeout(pullTimeout),
        allowRetry: true,
      );
    } on TimeoutException catch (e) {
      throw SyncNetworkException(
        message: 'Sync pull timed out while waiting for server.',
        cause: e,
      );
    } on SocketException catch (e) {
      throw SyncNetworkException(
        message: 'Offline or unable to reach sync server during pull.',
        cause: e,
      );
    } on http.ClientException catch (e) {
      throw SyncNetworkException(
        message: 'Transport error during sync pull.',
        cause: e,
      );
    }

    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) {
        throw const FormatException('Expected JSON object from sync pull.');
      }
      return Map<String, dynamic>.from(decoded);
    }
    throw SyncHttpException(
      statusCode: res.statusCode,
      errorCode: SyncHttpException.parseErrorCode(res.body),
      message: res.statusCode >= 500
          ? 'Sync server error (${res.statusCode}) during pull.'
          : 'Sync pull rejected (${res.statusCode}).',
    );
  }

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/workspaces/$workspaceId/sync/push');

    final encodedBody = jsonEncode({'changes': changes});
    final http.Response res;
    try {
      // allowRetry is safe exclusively for HTTP 401: server authMiddleware
      // rejects expired JWTs before SyncRoutes executes any write, and the
      // exact serialized body (preserving entity/operation UUIDs) is reused.
      // Transport errors, timeouts, 403, and 5xx are NEVER retried here.
      res = await _execute(
        (token) => _client
            .post(
              uri,
              headers: _buildHeaders(tokenOverride: token),
              body: encodedBody,
            )
            .timeout(pushTimeout),
        allowRetry: true,
      );
    } on TimeoutException catch (e) {
      throw SyncNetworkException(
        message: 'Sync push timed out while waiting for server.',
        cause: e,
      );
    } on SocketException catch (e) {
      throw SyncNetworkException(
        message: 'Offline or unable to reach sync server during push.',
        cause: e,
      );
    } on http.ClientException catch (e) {
      throw SyncNetworkException(
        message: 'Transport error during sync push.',
        cause: e,
      );
    }

    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) {
        throw const FormatException('Expected JSON object from sync push.');
      }
      return Map<String, dynamic>.from(decoded);
    }
    throw SyncHttpException(
      statusCode: res.statusCode,
      errorCode: SyncHttpException.parseErrorCode(res.body),
      message: res.statusCode >= 500
          ? 'Sync server error (${res.statusCode}) during push.'
          : 'Sync push rejected (${res.statusCode}).',
    );
  }
}
