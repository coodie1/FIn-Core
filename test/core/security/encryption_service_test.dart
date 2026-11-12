import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/security/encryption_service.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('hive_encryption_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('HiveEncryptionService & AES-256 Box Encryption', () {
    test('generates and persists 256-bit AES key in secure storage', () async {
      final keyStore = InMemorySecureKeyStore();
      final service = HiveEncryptionService(keyStore: keyStore);

      final key1 = await service.getOrCreateEncryptionKey();
      expect(key1.length, equals(32)); // 256 bits

      // Verify stored in key store as base64
      final storedBase64 =
          await keyStore.read(HiveEncryptionService.defaultKeyAlias);
      expect(storedBase64, isNotNull);
      expect(base64Decode(storedBase64!), equals(key1));

      // Second instance reuses identical stored key
      final secondService = HiveEncryptionService(keyStore: keyStore);
      final key2 = await secondService.getOrCreateEncryptionKey();
      expect(key2, equals(key1));
    });

    test(
        'encrypts Hive box data with AES cipher and verifies plaintext is not readable on disk',
        () async {
      final keyStore = InMemorySecureKeyStore();
      final service = HiveEncryptionService(keyStore: keyStore);
      final cipher = await service.getCipher();

      const boxName = 'encrypted_ledger_test';
      const secretPayload = 'SuperSecretFinancialPayload_PKR_500000';

      final box = await Hive.openBox<String>(boxName, encryptionCipher: cipher);
      await box.put(
          'tx_1',
          jsonEncode({
            'id': 'tx_1',
            'amount_paisa': 50000000,
            'description': secretPayload,
          }));

      // In-memory read through cipher succeeds
      final retrieved = box.get('tx_1');
      expect(retrieved, isNotNull);
      expect(retrieved, contains(secretPayload));
      await box.flush();
      await box.close();

      // Read raw box file from disk: must NOT contain plaintext string
      final boxFile = File('${tempDir.path}/$boxName.hive');
      expect(boxFile.existsSync(), isTrue);
      final rawBytes = boxFile.readAsBytesSync();
      final rawString = String.fromCharCodes(rawBytes);
      expect(rawString.contains(secretPayload), isFalse,
          reason:
              'Plaintext secret must never appear unencrypted in raw Hive file on disk');

      // Re-opening with original cipher recovers data cleanly
      final reopenedBox =
          await Hive.openBox<String>(boxName, encryptionCipher: cipher);
      final decrypted = reopenedBox.get('tx_1');
      expect(decrypted, contains(secretPayload));
      await reopenedBox.close();
    });

    test(
        'simulates normal app restart: persistence preserved across new service and fresh cipher',
        () async {
      final keyStore = InMemorySecureKeyStore();
      const boxName = 'restart_simulation_box';

      // Phase A: First app launch, store sensitive record
      {
        final service1 = HiveEncryptionService(keyStore: keyStore);
        final cipher1 = await service1.getCipher();
        final box =
            await Hive.openBox<String>(boxName, encryptionCipher: cipher1);
        await box.put('balance_key', '1500000_PAISA');
        await box.close();
      }

      // Phase B: Simulate app restart (new process/service instance, cleared memory cache)
      {
        final service2 = HiveEncryptionService(keyStore: keyStore);
        service2.clearMemoryCache();
        final cipher2 = await service2.getCipher();

        final reopenedBox =
            await Hive.openBox<String>(boxName, encryptionCipher: cipher2);
        expect(reopenedBox.get('balance_key'), equals('1500000_PAISA'));
        await reopenedBox.close();
      }
    });

    test(
        'handles key loss safely by detecting mismatched cipher on encrypted box',
        () async {
      final originalKeyStore = InMemorySecureKeyStore();
      const boxName = 'key_loss_box';

      // Create encrypted box with Key A
      final serviceA = HiveEncryptionService(keyStore: originalKeyStore);
      final cipherA = await serviceA.getCipher();
      final box =
          await Hive.openBox<String>(boxName, encryptionCipher: cipherA);
      await box.put('audit_token', 'token_secret_123');
      await box.close();

      // Simulate catastrophic key loss / hardware keystore reset (fresh key generated)
      final resetKeyStore = InMemorySecureKeyStore();
      final serviceB = HiveEncryptionService(keyStore: resetKeyStore);
      final cipherB = await serviceB.getCipher();

      // Opening with wrong key fails closed immediately with HiveError when crashRecovery is disabled
      final errorCompleter = Completer<Object>();
      runZonedGuarded(() async {
        try {
          await Hive.openBox<String>(boxName,
              encryptionCipher: cipherB, crashRecovery: false);
        } catch (e) {
          if (!errorCompleter.isCompleted) errorCompleter.complete(e);
        }
      }, (error, _) {
        if (!errorCompleter.isCompleted) errorCompleter.complete(error);
      });

      final caughtError = await errorCompleter.future;
      expect(caughtError, isA<HiveError>());
      expect(caughtError.toString(), contains('Wrong checksum'));
    });

    // -------------------------------------------------------------------------
    // SEC-09 REGRESSION TESTS: Fail-Closed Secure Storage & Key Persistence
    // -------------------------------------------------------------------------

    test(
        '1. throws SecureStorageException when secure storage write fails during initial key generation (SEC-09)',
        () async {
      final failingStore = _WriteFailingSecureKeyStore();
      final service = HiveEncryptionService(keyStore: failingStore);

      expect(
        () => service.getOrCreateEncryptionKey(),
        throwsA(
          isA<SecureStorageException>().having(
            (e) => e.message,
            'message',
            contains('Failed to persist newly generated encryption key'),
          ),
        ),
      );

      // Invariant: cachedKey remains null; no ephemeral in-memory key is ever retained
      expect(service.cachedKey, isNull);
    });

    test(
        '2. throws SecureStorageException on secure storage read exception and does not generate replacement (SEC-09)',
        () async {
      final failingStore = _ReadFailingSecureKeyStore();
      final service = HiveEncryptionService(keyStore: failingStore);

      expect(
        () => service.getOrCreateEncryptionKey(),
        throwsA(
          isA<SecureStorageException>().having(
            (e) => e.message,
            'message',
            contains('Failed to read encryption key from secure storage'),
          ),
        ),
      );

      // Invariant: no write was performed to overwrite or generate a key
      expect(failingStore.writeCount, equals(0));
      expect(service.cachedKey, isNull);
    });

    test(
        '3. existing encrypted Hive box data remains intact when secure storage fails on subsequent launch (SEC-09)',
        () async {
      final store = InMemorySecureKeyStore();
      const boxName = 'existing_data_protection_test';
      const secretRecord = 'ProtectedFinancialBalance_PKR_99999';

      // Launch 1: Normal startup, write sensitive data
      {
        final service1 = HiveEncryptionService(keyStore: store);
        final cipher1 = await service1.getCipher();
        final box =
            await Hive.openBox<String>(boxName, encryptionCipher: cipher1);
        await box.put('balance', secretRecord);
        await box.close();
      }

      // Launch 2: Secure storage read fails (KeyStore glitch / device locked)
      {
        final failingStore = _FailingReadStoreWithBacking(store);
        final service2 = HiveEncryptionService(keyStore: failingStore);

        // getCipher must fail closed with SecureStorageException
        expect(
          () => service2.getCipher(),
          throwsA(isA<SecureStorageException>()),
        );

        // App startup halts: no box is opened with an unverified key.
        // Invariant: on-disk box file was NOT deleted or truncated
        final boxFile = File('${tempDir.path}/$boxName.hive');
        expect(boxFile.existsSync(), isTrue);
        expect(boxFile.lengthSync(), greaterThan(0));
      }

      // Launch 3: Secure storage recovers: original data is cleanly decrypted
      {
        final service3 = HiveEncryptionService(keyStore: store);
        final cipher3 = await service3.getCipher();
        final reopenedBox =
            await Hive.openBox<String>(boxName, encryptionCipher: cipher3);
        expect(reopenedBox.get('balance'), equals(secretRecord));
        await reopenedBox.close();
      }
    });

    test(
        '4. throws SecureStorageException if read-back verification fails after write (SEC-09)',
        () async {
      final corruptStore = _CorruptReadBackSecureKeyStore();
      final service = HiveEncryptionService(keyStore: corruptStore);

      expect(
        () => service.getOrCreateEncryptionKey(),
        throwsA(
          isA<SecureStorageException>().having(
            (e) => e.message,
            'message',
            contains('Read-back verification mismatch'),
          ),
        ),
      );

      // Invariant: cachedKey remains null
      expect(service.cachedKey, isNull);
    });

    test(
        '5. successful first-time key creation generates 32 bytes, persists, verifies, and returns valid cipher (SEC-09)',
        () async {
      final store = InMemorySecureKeyStore();
      final service = HiveEncryptionService(keyStore: store);

      final cipher = await service.getCipher();
      expect(cipher, isA<HiveAesCipher>());
      expect(service.cachedKey, isNotNull);
      expect(service.cachedKey!.length, equals(32));

      // Key in store matches cached key
      final storedBase64 =
          await store.read(HiveEncryptionService.defaultKeyAlias);
      expect(base64Decode(storedBase64!), equals(service.cachedKey));
    });

    test(
        '6. successful retrieval of existing persisted key reuses it without generating new key (SEC-09)',
        () async {
      final knownKey = Hive.generateSecureKey();
      final store = InMemorySecureKeyStore({
        HiveEncryptionService.defaultKeyAlias: base64Encode(knownKey),
      });
      final service = HiveEncryptionService(keyStore: store);

      final key = await service.getOrCreateEncryptionKey();
      expect(key, equals(knownKey));
      expect(service.cachedKey, equals(knownKey));
    });

    test(
        '7. ensures no replacement key is generated after an existing key becomes unreadable (SEC-09)',
        () async {
      final originalKey = Hive.generateSecureKey();
      final store = _ToggleableSecureKeyStore(
        initialData: {
          HiveEncryptionService.defaultKeyAlias: base64Encode(originalKey)
        },
      );
      final service = HiveEncryptionService(keyStore: store);

      // Simulate transient KeyStore failure
      store.failReads = true;
      expect(() => service.getOrCreateEncryptionKey(),
          throwsA(isA<SecureStorageException>()));

      // Invariant: write was NEVER called
      expect(store.writeCount, equals(0));

      // Key in store remains untouched
      store.failReads = false;
      final retrievedKey = await service.getOrCreateEncryptionKey();
      expect(retrievedKey, equals(originalKey));
    });

    test(
        '8. ensures no unsafe Hive box initialization occurs after key failure (SEC-09)',
        () async {
      final failingStore = _WriteFailingSecureKeyStore();
      final service = HiveEncryptionService(keyStore: failingStore);

      bool boxOpened = false;
      try {
        final cipher = await service.getCipher();
        await Hive.openBox<String>('unsafe_box_test', encryptionCipher: cipher);
        boxOpened = true;
      } on SecureStorageException {
        // Safe fail-closed path: startup halts before opening box
        boxOpened = false;
      }

      // Invariant: box was never opened
      expect(boxOpened, isFalse);
    });

    test(
        '9. throws SecureStorageException if persisted key has invalid byte length or corrupt base64 (SEC-09)',
        () async {
      // Invalid length: 16 bytes instead of 32
      final shortStore = InMemorySecureKeyStore({
        HiveEncryptionService.defaultKeyAlias: base64Encode(List.filled(16, 1)),
      });
      final shortService = HiveEncryptionService(keyStore: shortStore);
      expect(
        () => shortService.getOrCreateEncryptionKey(),
        throwsA(isA<SecureStorageException>()
            .having((e) => e.message, 'message', contains('invalid length'))),
      );

      // Corrupted base64 string
      final corruptStore = InMemorySecureKeyStore({
        HiveEncryptionService.defaultKeyAlias:
            '!!!not-a-valid-base64-string!!!',
      });
      final corruptService = HiveEncryptionService(keyStore: corruptStore);
      expect(
        () => corruptService.getOrCreateEncryptionKey(),
        throwsA(isA<SecureStorageException>()
            .having((e) => e.message, 'message', contains('corrupted'))),
      );
    });
  });
}

// ---------------------------------------------------------------------------
// TEST MOCK KEY STORES
// ---------------------------------------------------------------------------

class _WriteFailingSecureKeyStore implements SecureKeyStore {
  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {
    throw Exception(
        'KeyStore storage write error: disk full / permission denied');
  }
}

class _ReadFailingSecureKeyStore implements SecureKeyStore {
  int writeCount = 0;

  @override
  Future<String?> read(String key) async {
    throw Exception(
        'Android KeyStore hardware failure / KeyPermanentlyInvalidatedException');
  }

  @override
  Future<void> write(String key, String value) async {
    writeCount++;
  }
}

class _FailingReadStoreWithBacking implements SecureKeyStore {
  final SecureKeyStore backingStore;
  _FailingReadStoreWithBacking(this.backingStore);

  @override
  Future<String?> read(String key) async {
    throw Exception('KeyStore daemon unavailable / locked screen');
  }

  @override
  Future<void> write(String key, String value) =>
      backingStore.write(key, value);
}

class _CorruptReadBackSecureKeyStore implements SecureKeyStore {
  int _readCalls = 0;

  @override
  Future<String?> read(String key) async {
    _readCalls++;
    if (_readCalls == 1) {
      // Initial check before generation: key is absent
      return null;
    }
    // Read-back verification check: simulate corrupted persistence
    return base64Encode(List.filled(32, 99)); // Mismatched bytes
  }

  @override
  Future<void> write(String key, String value) async {}
}

class _ToggleableSecureKeyStore implements SecureKeyStore {
  final Map<String, String> _store = {};
  bool failReads = false;
  int writeCount = 0;

  _ToggleableSecureKeyStore({Map<String, String>? initialData}) {
    if (initialData != null) _store.addAll(initialData);
  }

  @override
  Future<String?> read(String key) async {
    if (failReads) {
      throw Exception('Simulated KeyStore read failure');
    }
    return _store[key];
  }

  @override
  Future<void> write(String key, String value) async {
    writeCount++;
    _store[key] = value;
  }
}
