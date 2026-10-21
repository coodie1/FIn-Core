import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive/hive.dart';

/// Abstract contract for secure key persistence.
abstract class SecureKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Production implementation backed by FlutterSecureStorage (KeyStore on Android / Keychain on iOS).
class PlatformSecureKeyStore implements SecureKeyStore {
  final FlutterSecureStorage _storage;

  const PlatformSecureKeyStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);
}

/// In-memory implementation for test suites and headless environments.
class InMemorySecureKeyStore implements SecureKeyStore {
  final Map<String, String> _store = {};

  InMemorySecureKeyStore([Map<String, String>? initialData]) {
    if (initialData != null) _store.addAll(initialData);
  }

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async {
    _store[key] = value;
  }

  bool containsKey(String key) => _store.containsKey(key);
}

/// Platform-backed encryption service providing AES-256 keys for Hive boxes.
class HiveEncryptionService {
  static const String defaultKeyAlias = 'udharbook_hive_aes256_key_v1';
  final SecureKeyStore _keyStore;
  final String keyAlias;
  List<int>? _cachedKey;

  HiveEncryptionService({
    SecureKeyStore? keyStore,
    this.keyAlias = defaultKeyAlias,
    List<int>? preconfiguredKey,
  })  : _keyStore = keyStore ?? const PlatformSecureKeyStore(),
        _cachedKey = preconfiguredKey;

  /// Retrieves or generates a 256-bit AES encryption key backed by platform secure storage.
  Future<List<int>> getOrCreateEncryptionKey() async {
    if (_cachedKey != null) {
      return _cachedKey!;
    }

    try {
      final existingKeyBase64 = await _keyStore.read(keyAlias);
      if (existingKeyBase64 != null && existingKeyBase64.isNotEmpty) {
        final keyBytes = base64Decode(existingKeyBase64);
        if (keyBytes.length == 32) {
          _cachedKey = keyBytes;
          return keyBytes;
        }
      }
    } catch (_) {
      // In unsupported environments or headless tests, fall through to generation
    }

    // Generate fresh 32-byte cryptographic key (256-bit AES)
    final newKey = Hive.generateSecureKey();
    try {
      await _keyStore.write(keyAlias, base64Encode(newKey));
    } catch (_) {
      // Retain generated key in memory if secure storage write fails
    }

    _cachedKey = newKey;
    return newKey;
  }

  /// Returns a HiveAesCipher configured with the platform-backed 256-bit key.
  Future<HiveAesCipher> getCipher() async {
    final key = await getOrCreateEncryptionKey();
    return HiveAesCipher(key);
  }

  /// Clears in-memory key cache.
  void clearMemoryCache() {
    _cachedKey = null;
  }
}
