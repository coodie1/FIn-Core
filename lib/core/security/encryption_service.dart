import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive/hive.dart';

/// Typed exception thrown when secure storage read, write, or verification fails.
class SecureStorageException implements Exception {
  final String message;
  final Object? cause;

  const SecureStorageException(this.message, [this.cause]);

  @override
  String toString() => cause != null
      ? 'SecureStorageException: $message (cause: $cause)'
      : 'SecureStorageException: $message';
}

/// Abstract contract for secure key persistence.
abstract class SecureKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Optional deletion capability for [SecureKeyStore] implementations so
/// persisted session credentials can be removed cleanly without breaking
/// existing test doubles implementing [SecureKeyStore].
abstract class DeletableSecureKeyStore implements SecureKeyStore {
  Future<void> delete(String key);
}

/// Production implementation backed by FlutterSecureStorage (KeyStore on Android / Keychain on iOS).
class PlatformSecureKeyStore implements DeletableSecureKeyStore {
  final FlutterSecureStorage _storage;

  const PlatformSecureKeyStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// In-memory implementation for test suites and headless environments.
class InMemorySecureKeyStore implements DeletableSecureKeyStore {
  final Map<String, String> _store = {};
  bool failWrites = false;
  bool failReads = false;
  bool failDeletes = false;

  InMemorySecureKeyStore([Map<String, String>? initialData]) {
    if (initialData != null) _store.addAll(initialData);
  }

  @override
  Future<String?> read(String key) async {
    if (failReads) {
      throw const SecureStorageException('Simulated secure storage read failure');
    }
    return _store[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) {
      throw const SecureStorageException('Simulated secure storage write failure');
    }
    _store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (failDeletes) {
      throw const SecureStorageException('Simulated secure storage delete failure');
    }
    _store.remove(key);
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

  /// Cached 256-bit key in memory. Exposed for testing fail-closed invariants.
  List<int>? get cachedKey => _cachedKey;

  /// Underlying secure key store instance.
  SecureKeyStore get keyStore => _keyStore;

  /// Retrieves or generates a 256-bit AES encryption key backed by platform secure storage.
  ///
  /// Enforces fail-closed semantics:
  /// - Throws [SecureStorageException] if secure storage read or write fails.
  /// - Never falls back to an ephemeral in-memory key on persistence failure.
  /// - Never generates a replacement key when an existing key cannot be read due to error.
  /// - Performs read-back verification on newly persisted keys before caching or returning.
  Future<List<int>> getOrCreateEncryptionKey() async {
    if (_cachedKey != null) {
      return _cachedKey!;
    }

    String? existingKeyBase64;
    try {
      existingKeyBase64 = await _keyStore.read(keyAlias);
    } catch (e) {
      _cachedKey = null;
      throw SecureStorageException(
        'Failed to read encryption key from secure storage. Halting to prevent data loss or key overwrite.',
        e,
      );
    }

    if (existingKeyBase64 != null && existingKeyBase64.isNotEmpty) {
      try {
        final keyBytes = base64Decode(existingKeyBase64);
        if (keyBytes.length == 32) {
          _cachedKey = keyBytes;
          return keyBytes;
        } else {
          _cachedKey = null;
          throw SecureStorageException(
            'Persisted encryption key has invalid length: expected 32 bytes, got ${keyBytes.length}.',
          );
        }
      } on FormatException catch (e) {
        _cachedKey = null;
        throw SecureStorageException(
          'Persisted encryption key is corrupted or not valid base64.',
          e,
        );
      }
    }

    // Key is genuinely absent; generate a fresh 32-byte cryptographic key (256-bit AES)
    final newKey = Hive.generateSecureKey();
    final encodedNewKey = base64Encode(newKey);

    try {
      await _keyStore.write(keyAlias, encodedNewKey);
    } catch (e) {
      _cachedKey = null;
      throw SecureStorageException(
        'Failed to persist newly generated encryption key to secure storage. Halting to avoid ephemeral key usage.',
        e,
      );
    }

    // Read-back verification to guarantee durability before caching
    String? verifiedKeyBase64;
    try {
      verifiedKeyBase64 = await _keyStore.read(keyAlias);
    } catch (e) {
      _cachedKey = null;
      throw SecureStorageException(
        'Failed to read back newly persisted encryption key for verification.',
        e,
      );
    }

    if (verifiedKeyBase64 != encodedNewKey) {
      _cachedKey = null;
      throw const SecureStorageException(
        'Read-back verification mismatch: persisted key does not match generated key.',
      );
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
