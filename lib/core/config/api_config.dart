import 'package:flutter/foundation.dart';

/// Shared fail-closed backend API base URL resolver.
///
/// Reads `API_BASE_URL` from `--dart-define=API_BASE_URL=...`:
/// - In release builds (`kReleaseMode`): requires a valid `https://` URL with a
///   non-empty host; fails closed with `StateError` / `FormatException` if
///   unset, empty, cleartext (`http://`), or malformed.
/// - In debug/profile/test builds (`!kReleaseMode`): defaults to
///   `http://localhost:8080` when unset/empty, or validates `http://` / `https://`.
class ApiConfig {
  static const String defaultDevBaseUrl = 'http://localhost:8080';
  static const String _envApiBaseUrl = String.fromEnvironment('API_BASE_URL');

  const ApiConfig._();

  /// Resolves and normalizes the backend API base URL (with trailing slashes
  /// stripped).
  static String resolve({
    String? overrideUrl,
    bool isReleaseMode = kReleaseMode,
  }) {
    final raw = (overrideUrl ?? _envApiBaseUrl).trim();

    if (raw.isEmpty) {
      if (isReleaseMode) {
        throw StateError(
          'API_BASE_URL is required in release builds. '
          'Pass --dart-define=API_BASE_URL=https://<your-api-host>.',
        );
      }
      return defaultDevBaseUrl;
    }

    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasScheme ||
        uri.host.trim().isEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw FormatException(
        'Invalid API_BASE_URL "$raw": expected scheme://host[:port][/path] '
        'without query parameters or fragments.',
      );
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw FormatException(
        'Invalid API_BASE_URL "$raw": unsupported scheme "$scheme". '
        'Expected http or https.',
      );
    }

    if (isReleaseMode && scheme != 'https') {
      throw StateError(
        'API_BASE_URL must use https:// in release builds (got "$raw").',
      );
    }

    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      throw FormatException(
        'Invalid API_BASE_URL "$raw": port ${uri.port} out of range.',
      );
    }

    return raw.replaceAll(RegExp(r'/+$'), '');
  }

  /// True when `--dart-define=API_BASE_URL=...` was explicitly supplied at
  /// compile time (so debug builds can distinguish explicit targets from the
  /// localhost developer fallback).
  static bool get hasCompileTimeApiBaseUrl => _envApiBaseUrl.trim().isNotEmpty;

  /// Returns a safe `scheme://host[:port]` label suitable for diagnostics
  /// (never includes credentials, query strings, or fragments).
  static String safeTargetLabel(String baseUrl) {
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return 'unconfigured';
    }
    final portSuffix = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}$portSuffix';
  }

  /// Returns true when [baseUrl] points to a loopback address (`localhost`,
  /// `127.0.0.1`, `::1`, or Android emulator host alias `10.0.2.2`).
  static bool isLoopbackUrl(String baseUrl) {
    final host = Uri.tryParse(baseUrl)?.host.toLowerCase() ?? '';
    return host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host == '10.0.2.2';
  }

  /// Derives the `ws://` or `wss://` WebSocket URI for [path] strictly from a
  /// validated [baseUrl] (`https://` → `wss://`, `http://` → `ws://`).
  static Uri webSocketUri(
    String baseUrl, {
    String path = '/api/v1/sync/ws',
    bool isReleaseMode = kReleaseMode,
  }) {
    final normalized = resolve(
      overrideUrl: baseUrl,
      isReleaseMode: isReleaseMode,
    );
    final uri = Uri.parse(normalized);
    final wsScheme = uri.scheme.toLowerCase() == 'https' ? 'wss' : 'ws';
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final basePath = uri.path.replaceAll(RegExp(r'/+$'), '');
    return Uri(
      scheme: wsScheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: '$basePath$normalizedPath',
    );
  }
}
