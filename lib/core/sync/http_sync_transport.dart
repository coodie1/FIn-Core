import 'dart:convert';
import 'package:http/http.dart' as http;
import 'sync_engine.dart';

class HttpSyncTransport implements ISyncTransport {
  final String baseUrl;
  final String Function()? getAuthToken;

  HttpSyncTransport({
    required this.baseUrl,
    this.getAuthToken,
  });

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

    try {
      final res = await http.get(uri, headers: _buildHeaders()).timeout(
            const Duration(seconds: 8),
          );

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        return (decoded as Map).cast<String, dynamic>();
      } else {
        throw StateError(
            'Pull failed with status ${res.statusCode}: ${res.body}');
      }
    } catch (e) {
      throw StateError('Network error during sync pull: $e');
    }
  }

  @override
  Future<Map<String, dynamic>> push({
    required String workspaceId,
    required List<Map<String, dynamic>> changes,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/workspaces/$workspaceId/sync/push');

    try {
      final res = await http
          .post(
            uri,
            headers: _buildHeaders(),
            body: jsonEncode({'changes': changes}),
          )
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        return (decoded as Map).cast<String, dynamic>();
      } else {
        throw StateError(
            'Push failed with status ${res.statusCode}: ${res.body}');
      }
    } catch (e) {
      throw StateError('Network error during sync push: $e');
    }
  }
}
