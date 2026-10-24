import 'dart:convert';
import 'dart:io';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';

/// Contract for retrieving and caching Google's public signing keys for Firebase ID tokens.
abstract class GoogleKeyStore {
  /// Returns the RSAPublicKey corresponding to [kid], or null if not found.
  Future<RSAPublicKey?> getKey(String kid);

  /// Forces a refresh of the public keys from the provider.
  Future<void> refreshKeys();
}

/// In-memory implementation of [GoogleKeyStore] for unit testing and offline environments.
class InMemoryGoogleKeyStore implements GoogleKeyStore {
  final Map<String, RSAPublicKey> _keys = {};

  InMemoryGoogleKeyStore([Map<String, String>? certificatePemMap]) {
    if (certificatePemMap != null) {
      for (final entry in certificatePemMap.entries) {
        _keys[entry.key] = RSAPublicKey.cert(entry.value);
      }
    }
  }

  void setCertificate(String kid, String certPem) {
    _keys[kid] = RSAPublicKey.cert(certPem);
  }

  void setKey(String kid, RSAPublicKey key) {
    _keys[kid] = key;
  }

  void clear() {
    _keys.clear();
  }

  @override
  Future<RSAPublicKey?> getKey(String kid) async => _keys[kid];

  @override
  Future<void> refreshKeys() async {}
}

/// Production implementation of [GoogleKeyStore] fetching X.509 certificates from Google.
class HttpGoogleKeyStore implements GoogleKeyStore {
  static const defaultCertificatesUrl =
      'https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com';

  final Uri certificatesUri;
  final HttpClient Function()? clientFactory;

  Map<String, RSAPublicKey> _cachedKeys = {};
  DateTime? _cacheExpiry;
  DateTime? _lastRefreshAttempt;
  static const Duration _refreshThrottle = Duration(seconds: 15);

  HttpGoogleKeyStore({
    String certificatesUrl = defaultCertificatesUrl,
    this.clientFactory,
  }) : certificatesUri = Uri.parse(certificatesUrl);

  Map<String, RSAPublicKey> get cachedKeys => Map.unmodifiable(_cachedKeys);
  DateTime? get cacheExpiry => _cacheExpiry;

  @override
  Future<RSAPublicKey?> getKey(String kid) async {
    final now = DateTime.now().toUtc();

    // 1. If cache is empty or expired, refresh keys
    if (_cachedKeys.isEmpty || _cacheExpiry == null || now.isAfter(_cacheExpiry!)) {
      await refreshKeys();
    }

    if (_cachedKeys.containsKey(kid)) {
      return _cachedKeys[kid];
    }

    // 2. Unknown kid - Google may have rotated keys recently.
    // Refresh if not throttled.
    final lastRefresh = _lastRefreshAttempt;
    if (lastRefresh == null || now.difference(lastRefresh) > _refreshThrottle) {
      await refreshKeys();
      return _cachedKeys[kid];
    }

    return null;
  }

  @override
  Future<void> refreshKeys() async {
    _lastRefreshAttempt = DateTime.now().toUtc();
    final client = clientFactory != null ? clientFactory!() : HttpClient();
    client.connectionTimeout = const Duration(seconds: 5);

    try {
      final request = await client.getUrl(certificatesUri);
      final response = await request.close().timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) {
        throw HttpException(
          'Failed to retrieve Google public certificates: HTTP ${response.statusCode}',
          uri: certificatesUri,
        );
      }

      // Parse Cache-Control header for max-age
      int maxAgeSeconds = 21600; // Default 6 hours
      final cacheControl = response.headers.value('cache-control');
      if (cacheControl != null) {
        final match = RegExp(r'max-age=(\d+)').firstMatch(cacheControl);
        if (match != null) {
          final parsed = int.tryParse(match.group(1)!);
          if (parsed != null) {
            maxAgeSeconds = parsed.clamp(300, 86400); // Between 5 minutes and 24 hours
          }
        }
      }

      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) {
        throw const FormatException('Invalid certificates payload: expected JSON object');
      }

      final newKeys = <String, RSAPublicKey>{};
      for (final entry in json.entries) {
        final certPem = entry.value;
        if (certPem is String && certPem.contains('-----BEGIN CERTIFICATE-----')) {
          try {
            newKeys[entry.key] = RSAPublicKey.cert(certPem);
          } catch (_) {
            // Ignore individual malformed certificate and continue
          }
        }
      }

      if (newKeys.isEmpty) {
        throw const FormatException('No valid certificates parsed from Google response');
      }

      _cachedKeys = newKeys;
      _cacheExpiry = DateTime.now().toUtc().add(Duration(seconds: maxAgeSeconds));
    } finally {
      if (clientFactory == null) {
        client.close();
      }
    }
  }
}
