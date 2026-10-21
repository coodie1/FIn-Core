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
      final storedBase64 = await keyStore.read(HiveEncryptionService.defaultKeyAlias);
      expect(storedBase64, isNotNull);
      expect(base64Decode(storedBase64!), equals(key1));

      // Second instance reuses identical stored key
      final secondService = HiveEncryptionService(keyStore: keyStore);
      final key2 = await secondService.getOrCreateEncryptionKey();
      expect(key2, equals(key1));
    });

    test('encrypts Hive box data with AES cipher and verifies plaintext is not readable on disk', () async {
      final keyStore = InMemorySecureKeyStore();
      final service = HiveEncryptionService(keyStore: keyStore);
      final cipher = await service.getCipher();

      const boxName = 'encrypted_ledger_test';
      const secretPayload = 'SuperSecretFinancialPayload_PKR_500000';

      final box = await Hive.openBox<String>(boxName, encryptionCipher: cipher);
      await box.put('tx_1', jsonEncode({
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
          reason: 'Plaintext secret must never appear unencrypted in raw Hive file on disk');

      // Re-opening with original cipher recovers data cleanly
      final reopenedBox = await Hive.openBox<String>(boxName, encryptionCipher: cipher);
      final decrypted = reopenedBox.get('tx_1');
      expect(decrypted, contains(secretPayload));
      await reopenedBox.close();
    });

    test('simulates normal app restart: persistence preserved across new service and fresh cipher', () async {
      final keyStore = InMemorySecureKeyStore();
      const boxName = 'restart_simulation_box';

      // Phase A: First app launch, store sensitive record
      {
        final service1 = HiveEncryptionService(keyStore: keyStore);
        final cipher1 = await service1.getCipher();
        final box = await Hive.openBox<String>(boxName, encryptionCipher: cipher1);
        await box.put('balance_key', '1500000_PAISA');
        await box.close();
      }

      // Phase B: Simulate app restart (new process/service instance, cleared memory cache)
      {
        final service2 = HiveEncryptionService(keyStore: keyStore);
        service2.clearMemoryCache();
        final cipher2 = await service2.getCipher();

        final reopenedBox = await Hive.openBox<String>(boxName, encryptionCipher: cipher2);
        expect(reopenedBox.get('balance_key'), equals('1500000_PAISA'));
        await reopenedBox.close();
      }
    });

    test('handles key loss safely by detecting mismatched cipher on encrypted box', () async {
      final originalKeyStore = InMemorySecureKeyStore();
      const boxName = 'key_loss_box';

      // Create encrypted box with Key A
      final serviceA = HiveEncryptionService(keyStore: originalKeyStore);
      final cipherA = await serviceA.getCipher();
      final box = await Hive.openBox<String>(boxName, encryptionCipher: cipherA);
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
          await Hive.openBox<String>(boxName, encryptionCipher: cipherB, crashRecovery: false);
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

    test('handles secure storage read/write exceptions safely without unhandled crashes', () async {
      // Mock key store that throws hardware exception
      final failingStore = _FailingSecureKeyStore();
      final service = HiveEncryptionService(keyStore: failingStore);

      // Should safely generate and return in-memory key instead of crashing app
      final key = await service.getOrCreateEncryptionKey();
      expect(key, isNotNull);
      expect(key.length, equals(32));

      final cipher = await service.getCipher();
      expect(cipher, isNotNull);
    });
  });
}

class _FailingSecureKeyStore implements SecureKeyStore {
  @override
  Future<String?> read(String key) async {
    throw Exception('Android KeyStore hardware failure / KeyPermanentlyInvalidatedException');
  }

  @override
  Future<void> write(String key, String value) async {
    throw Exception('KeyStore storage write error');
  }
}

