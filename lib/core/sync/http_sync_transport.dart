import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'sync_engine.dart';

/// Thrown when the sync server responds with a non-200 HTTP status.
class SyncHttpException implements Exception {
  final int statusCode;
  final String message;

  const SyncHttpException({required this.statusCode, required this.message});

  bool get isServerError => statusCode >= 500;

  @override
  String toString() => 'SyncHttpException($statusCode): $message';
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

class HttpSyncTransport implements ISyncTransport {
  final String baseUrl;
  final String Function()? getAuthToken;
  final http.Client _client;
  final bool _ownsClient;

  HttpSyncTransport({
    required this.baseUrl,
    this.getAuthToken,
    http.Client? client,
  })  : _ownsClient = client == null,
        _client = client ?? http.Client();

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  Map<String, String> _buildHeaders() {
    final headers = {
      'content-type': 'application/json',
      'accept': 'application/json',
    };
    if (getAuthToken != null) {
      final token = getAuthToken!();
      if (token.isNotEmpty) {
        headers['authorization'] = 'Bearer $token';
      }
    }
    return headers;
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
      res = await _client.get(uri, headers: _buildHeaders()).timeout(
            const Duration(seconds: 8),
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

    final http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: _buildHeaders(),
            body: jsonEncode({'changes': changes}),
          )
          .timeout(const Duration(seconds: 10));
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
      message: res.statusCode >= 500
          ? 'Sync server error (${res.statusCode}) during push.'
          : 'Sync push rejected (${res.statusCode}).',
    );
  }
}
