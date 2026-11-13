import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:udhar_book/core/sync/sync_models.dart';
import 'package:udhar_book/core/sync/sync_queue.dart';

void main() {
  late Directory tempDir;
  late HiveAesCipher cipher;

  setUp(() async {
    tempDir =
        await Directory.systemTemp.createTemp('udhar_hive_sync_queue_test_');
    Hive.init(tempDir.path);
    cipher = HiveAesCipher(Hive.generateSecureKey());
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  PendingSyncOperation createOp({
    required String id,
    required DateTime createdAt,
    String workspaceId = 'ws-test',
    String entityType = 'transaction',
    String action = 'upsert',
    int retryCount = 0,
    Map<String, dynamic>? snapshot,
  }) {
    return PendingSyncOperation(
      id: id,
      entityType: entityType,
      entityId: 'entity-$id',
      action: action,
      snapshot: snapshot ??
          {'amount_paisa': 100000, 'description': 'Test operation $id'},
      clientVersion: 1,
      createdAt: createdAt,
      retryCount: retryCount,
      workspaceId: workspaceId,
    );
  }

  group('Production HiveSyncQueue Comprehensive Suite', () {
    test('1. Enqueue, count, and clear', () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox);

      expect(await queue.count(), equals(0));

      final op1 =
          createOp(id: 'op-1', createdAt: DateTime.utc(2026, 11, 10, 10, 0));
      final op2 =
          createOp(id: 'op-2', createdAt: DateTime.utc(2026, 11, 10, 10, 5));

      await queue.enqueue(op1);
      await queue.enqueue(op2);

      expect(await queue.count(), equals(2));
      expect(queueBox.containsKey('op-1'), isTrue);
      expect(queueBox.containsKey('op-2'), isTrue);

      await queue.clear();
      expect(await queue.count(), equals(0));
      expect(queueBox.isEmpty, isTrue);
    });

    test('2. Strict FIFO ordering across varied creation times', () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox);

      final t1 = DateTime.utc(2026, 11, 10, 9, 0);
      final t2 = DateTime.utc(2026, 11, 10, 10, 0);
      final t3 = DateTime.utc(2026, 11, 10, 11, 0);

      // Enqueue out-of-order: t3, then t1, then t2
      await queue.enqueue(createOp(id: 'op-late', createdAt: t3));
      await queue.enqueue(createOp(id: 'op-early', createdAt: t1));
      await queue.enqueue(createOp(id: 'op-mid', createdAt: t2));

      final batch = await queue.peekBatch(limit: 10);
      expect(batch.length, equals(3));
      expect(batch[0].id, equals('op-early'));
      expect(batch[1].id, equals('op-mid'));
      expect(batch[2].id, equals('op-late'));
    });

    test(
        '3. FIFO Regression: batch limit applied AFTER sorting so older records beyond limit position are never skipped',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox);

      // Insert 50 newer operations first (created at 11:00)
      final newerTime = DateTime.utc(2026, 11, 10, 11, 0);
      for (int i = 1; i <= 50; i++) {
        final id = 'op-new-${i.toString().padLeft(3, '0')}';
        await queue.enqueue(createOp(id: id, createdAt: newerTime));
      }

      // Insert 5 older operations after the first 50 (created at 09:00)
      final olderTime = DateTime.utc(2026, 11, 10, 9, 0);
      for (int i = 1; i <= 5; i++) {
        final id = 'op-old-${i.toString().padLeft(3, '0')}';
        await queue.enqueue(createOp(id: id, createdAt: olderTime));
      }

      expect(await queue.count(), equals(55));

      // With batch limit = 10, the defective implementation only looked at the first 10 items
      // in Hive insertion order (which were all "new") and completely missed the older items.
      // The corrected implementation must return all 5 older operations first!
      final batch = await queue.peekBatch(limit: 10);
      expect(batch.length, equals(10));

      // First 5 must be the older operations
      for (int i = 0; i < 5; i++) {
        expect(batch[i].id, startsWith('op-old-'));
        expect(batch[i].createdAt, equals(olderTime));
      }

      // Remaining 5 are from the newer group
      for (int i = 5; i < 10; i++) {
        expect(batch[i].id, startsWith('op-new-'));
        expect(batch[i].createdAt, equals(newerTime));
      }
    });

    test(
        '4. Deterministic secondary ordering by operation ID when createdAt timestamps are identical',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox);

      final sameTime = DateTime.utc(2026, 11, 10, 12, 0);

      // Insert in random ID order
      await queue.enqueue(createOp(id: 'op-gamma', createdAt: sameTime));
      await queue.enqueue(createOp(id: 'op-alpha', createdAt: sameTime));
      await queue.enqueue(createOp(id: 'op-beta', createdAt: sameTime));

      final batch = await queue.peekBatch(limit: 10);
      expect(batch.length, equals(3));
      expect(batch[0].id, equals('op-alpha'));
      expect(batch[1].id, equals('op-beta'));
      expect(batch[2].id, equals('op-gamma'));

      // Also verify InMemorySyncQueue has the identical deterministic tie-breaking behavior
      final inMemoryQueue = InMemorySyncQueue();
      await inMemoryQueue
          .enqueue(createOp(id: 'op-gamma', createdAt: sameTime));
      await inMemoryQueue
          .enqueue(createOp(id: 'op-alpha', createdAt: sameTime));
      await inMemoryQueue.enqueue(createOp(id: 'op-beta', createdAt: sameTime));

      final inMemBatch = await inMemoryQueue.peekBatch(limit: 10);
      expect(inMemBatch.map((o) => o.id),
          equals(['op-alpha', 'op-beta', 'op-gamma']));
    });

    test('5. Workspace filtering in peekBatch and count', () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox);

      final now = DateTime.utc(2026, 11, 10, 10, 0);

      await queue.enqueue(
          createOp(id: 'op-ws1-a', workspaceId: 'ws-1', createdAt: now));
      await queue.enqueue(
          createOp(id: 'op-ws2-a', workspaceId: 'ws-2', createdAt: now));
      await queue.enqueue(
          createOp(id: 'op-ws1-b', workspaceId: 'ws-1', createdAt: now));

      expect(await queue.count(), equals(3));
      expect(await queue.count(workspaceId: 'ws-1'), equals(2));
      expect(await queue.count(workspaceId: 'ws-2'), equals(1));
      expect(await queue.count(workspaceId: 'ws-unknown'), equals(0));

      final ws1Batch = await queue.peekBatch(workspaceId: 'ws-1');
      expect(ws1Batch.length, equals(2));
      expect(ws1Batch.every((o) => o.workspaceId == 'ws-1'), isTrue);

      final ws2Batch = await queue.peekBatch(workspaceId: 'ws-2');
      expect(ws2Batch.length, equals(1));
      expect(ws2Batch.single.id, equals('op-ws2-a'));
    });

    test('6. Dequeue removes specified operations atomically', () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox);

      final now = DateTime.utc(2026, 11, 10, 10, 0);

      await queue.enqueue(createOp(id: 'op-1', createdAt: now));
      await queue.enqueue(createOp(id: 'op-2', createdAt: now));
      await queue.enqueue(createOp(id: 'op-3', createdAt: now));

      await queue.dequeue(['op-1', 'op-3']);

      expect(await queue.count(), equals(1));
      final remaining = await queue.peekBatch();
      expect(remaining.single.id, equals('op-2'));
      expect(queueBox.containsKey('op-1'), isFalse);
      expect(queueBox.containsKey('op-3'), isFalse);
    });

    test('7. Retry-count increment and persistence', () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox);

      final op = createOp(
          id: 'op-retry-test', createdAt: DateTime.utc(2026, 11, 10, 10, 0));
      await queue.enqueue(op);

      expect((await queue.peekBatch()).single.retryCount, equals(0));

      await queue.incrementRetry('op-retry-test');
      expect((await queue.peekBatch()).single.retryCount, equals(1));

      await queue.incrementRetry('op-retry-test');
      final fetched = (await queue.peekBatch()).single;
      expect(fetched.retryCount, equals(2));
      expect(fetched.id, equals('op-retry-test'));
      expect(fetched.snapshot['amount_paisa'], equals(100000));
    });

    test('8. Serialization fidelity across full payload properties', () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox);

      final complexSnapshot = {
        'amount_paisa': 123456789,
        'description': 'Complex multi-field payload with unicode & numbers',
        'parties': [
          {'person_id': 'p-1', 'role': 'payer', 'amount_paisa': 60000000},
          {'person_id': 'p-2', 'role': 'recipient', 'amount_paisa': 63456789},
        ],
        'metadata': {
          'offline_created': true,
          'tags': ['urgent', 'commercial', 'tax-deductible'],
        },
      };

      final op = PendingSyncOperation(
        id: 'op-complex',
        entityType: 'shared_expense',
        entityId: 'exp-999',
        action: 'upsert',
        snapshot: complexSnapshot,
        clientVersion: 3,
        createdAt: DateTime.utc(2026, 11, 10, 15, 30, 45, 123),
        retryCount: 4,
        workspaceId: 'ws-corporate',
      );

      await queue.enqueue(op);

      final retrieved = (await queue.peekBatch()).single;
      expect(retrieved.id, equals('op-complex'));
      expect(retrieved.entityType, equals('shared_expense'));
      expect(retrieved.entityId, equals('exp-999'));
      expect(retrieved.action, equals('upsert'));
      expect(retrieved.clientVersion, equals(3));
      expect(retrieved.retryCount, equals(4));
      expect(retrieved.workspaceId, equals('ws-corporate'));
      expect(retrieved.createdAt,
          equals(DateTime.utc(2026, 11, 10, 15, 30, 45, 123)));
      expect(retrieved.snapshot['amount_paisa'], equals(123456789));
      expect(
          retrieved.snapshot['parties'][0]['amount_paisa'], equals(60000000));
      expect(retrieved.snapshot['metadata']['tags'],
          equals(['urgent', 'commercial', 'tax-deductible']));
    });

    test(
        '9. Cold-restart durability: operations survive full Hive close and reopen with key',
        () async {
      final now = DateTime.utc(2026, 11, 10, 10, 0);

      // Session 1: Enqueue operations
      {
        final queueBox = await Hive.openBox<String>('sync_queue_v1',
            encryptionCipher: cipher);
        final queue = HiveSyncQueue(queueBox);

        await queue.enqueue(createOp(id: 'cold-op-1', createdAt: now));
        await queue.enqueue(createOp(
            id: 'cold-op-2', createdAt: now.add(const Duration(minutes: 5))));
        await queue.incrementRetry('cold-op-1');

        await queueBox.flush();
        await Hive.close();
      }

      // Session 2: Cold start
      {
        Hive.init(tempDir.path);
        final freshCipher = cipher;
        final reopenedBox = await Hive.openBox<String>('sync_queue_v1',
            encryptionCipher: freshCipher);
        final reopenedQueue = HiveSyncQueue(reopenedBox);

        expect(await reopenedQueue.count(), equals(2));
        final batch = await reopenedQueue.peekBatch();
        expect(batch.length, equals(2));
        expect(batch[0].id, equals('cold-op-1'));
        expect(batch[0].retryCount, equals(1));
        expect(batch[1].id, equals('cold-op-2'));
        expect(batch[1].retryCount, equals(0));
      }
    });

    // -------------------------------------------------------------------------
    // MANDATORY TASK D: DURABLE MALFORMED-RECORD QUARANTINE TESTS
    // -------------------------------------------------------------------------

    test(
        '10. Quarantine: malformed records do not crash queue processing, and valid operations remain available',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      final validOp1 = createOp(
          id: 'valid-op-1', createdAt: DateTime.utc(2026, 11, 10, 10, 0));
      final validOp2 = createOp(
          id: 'valid-op-2', createdAt: DateTime.utc(2026, 11, 10, 10, 10));

      await queue.enqueue(validOp1);

      // Inject malformed records directly into the queue box
      await queueBox.put('corrupt-non-json', '{{not-valid-json!!');
      await queueBox.put('corrupt-missing-fields',
          jsonEncode({'id': 'bad-fields', 'partial': true}));

      await queue.enqueue(validOp2);

      // Normal peekBatch must NOT throw and must return valid operations
      final batch = await queue.peekBatch();
      expect(batch.length, equals(2));
      expect(batch.map((o) => o.id), equals(['valid-op-1', 'valid-op-2']));

      // Quarantined items are now in quarantineBox
      expect(await queue.quarantinedCount(), equals(2));
    });

    test(
        '11. Quarantine: original malformed raw contents and storage identifiers are preserved byte-for-byte',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      const rawCorruptString =
          '{"id":"bad-123","entity_type":"transaction","truncated_json...';
      await queueBox.put('storage-key-bad-1', rawCorruptString);

      // Trigger detection through peekBatch
      await queue.peekBatch();

      // Retrieve from quarantine
      final quarantined =
          await queue.getQuarantinedOperation('storage-key-bad-1');
      expect(quarantined, isNotNull);
      expect(quarantined!.storageKey, equals('storage-key-bad-1'));
      expect(quarantined.rawPayload, equals(rawCorruptString));
      expect(quarantined.errorCategory,
          equals(QuarantineErrorCategory.corruptedJson));
      expect(quarantined.quarantinedAt, isNotNull);
    });

    test(
        '12. Quarantine: count() remains safe and does not count malformed records as valid operations',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      await queue.enqueue(createOp(id: 'valid-1', createdAt: DateTime.now()));
      await queueBox.put('bad-entry', 'completely broken payload');

      // Before peekBatch has even run to quarantine it, count() must safely return 1
      expect(await queue.count(), equals(1));
    });

    test(
        '13. Quarantine: repeated reads do not create duplicate quarantine records (Idempotency)',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      await queueBox.put('corrupt-entry-1', 'unparseable');

      // First read detects and quarantines
      await queue.peekBatch();
      expect(await queue.quarantinedCount(), equals(1));
      final firstRecord =
          await queue.getQuarantinedOperation('corrupt-entry-1');

      // Second read should be idempotent
      await queue.peekBatch();
      expect(await queue.quarantinedCount(), equals(1));
      final secondRecord =
          await queue.getQuarantinedOperation('corrupt-entry-1');
      expect(secondRecord!.quarantinedAt, equals(firstRecord!.quarantinedAt));
    });

    test('14. Quarantine: survives Hive close and reopen', () async {
      // Session 1: Detect and quarantine
      {
        final queueBox = await Hive.openBox<String>('sync_queue_v1',
            encryptionCipher: cipher);
        final quarantineBox = await Hive.openBox<String>(
            'sync_queue_quarantine_v1',
            encryptionCipher: cipher);
        final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

        await queueBox.put('corrupt-entry-restart', 'broken-restart-json');
        await queue.peekBatch();
        expect(await queue.quarantinedCount(), equals(1));

        await queueBox.flush();
        await quarantineBox.flush();
        await Hive.close();
      }

      // Session 2: Cold start
      {
        Hive.init(tempDir.path);
        final freshCipher = cipher;
        final queueBox = await Hive.openBox<String>('sync_queue_v1',
            encryptionCipher: freshCipher);
        final quarantineBox = await Hive.openBox<String>(
            'sync_queue_quarantine_v1',
            encryptionCipher: freshCipher);
        final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

        expect(await queue.quarantinedCount(), equals(1));
        final record =
            await queue.getQuarantinedOperation('corrupt-entry-restart');
        expect(record, isNotNull);
        expect(record!.rawPayload, equals('broken-restart-json'));
      }
    });

    test(
        '15. Quarantine: failure to write quarantine surfaces error and preserves original record without silent deletion',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      const rawBroken = 'unparseable-data-storage-failure-test';
      await queueBox.put('corrupt-save-fail-key', rawBroken);

      // Simulate quarantine storage failure by closing the quarantine box
      await quarantineBox.close();

      // Explicit quarantine attempt or peekBatch should surface storage error
      expect(
        () => queue.quarantineRecord('corrupt-save-fail-key', rawBroken),
        throwsA(isA<HiveError>()),
      );

      // Invariant: original record was NOT deleted from main queue
      expect(queueBox.containsKey('corrupt-save-fail-key'), isTrue);
      expect(queueBox.get('corrupt-save-fail-key'), equals(rawBroken));
    });

    test(
        '16. Quarantine: explicit developer recovery restores repaired operation into active queue',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      // Inject malformed record missing required fields
      await queueBox.put('broken-repair-key',
          jsonEncode({'id': 'repaired-op-1', 'corrupted': true}));
      await queue.peekBatch();

      expect(await queue.quarantinedCount(), equals(1));
      expect(await queue.count(), equals(0));

      // Developer inspects quarantined item
      final quarantined = (await queue.getQuarantinedOperations()).single;
      expect(quarantined.storageKey, equals('broken-repair-key'));

      // Developer constructs valid repaired operation
      final repaired = createOp(
        id: 'repaired-op-1',
        createdAt: DateTime.utc(2026, 11, 10, 10, 0),
        snapshot: {'amount_paisa': 500000, 'repaired': true},
      );

      // Explicit recovery action
      await queue.restoreQuarantinedOperation(quarantined.storageKey, repaired);

      // Quarantined item removed, restored item now active in queue
      expect(await queue.quarantinedCount(), equals(0));
      expect(await queue.count(), equals(1));
      final batch = await queue.peekBatch();
      expect(batch.single.id, equals('repaired-op-1'));
      expect(batch.single.snapshot['repaired'], isTrue);
    });

    test(
        '17. Quarantine: explicit discard permanently deletes from quarantine box',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      await queueBox.put('corrupt-to-delete', 'unrecoverable trash');
      await queue.peekBatch();

      expect(await queue.quarantinedCount(), equals(1));

      // Explicit discard
      await queue.deleteQuarantinedOperation('corrupt-to-delete');
      expect(await queue.quarantinedCount(), equals(0));
    });

    test(
        '18. Production Quarantine Wiring: default box name and lazy lookup when opened in Hive',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          HiveSyncQueue.defaultQuarantineBoxName,
          encryptionCipher: cipher);

      // Construct queue without explicitly passing quarantineBox
      final queue = HiveSyncQueue(queueBox);

      // Verify defaultQuarantineBoxName equals production constant
      expect(HiveSyncQueue.defaultQuarantineBoxName,
          equals('sync_queue_quarantine_v1'));

      // It should automatically discover the opened default quarantine box
      await queueBox.put('broken-auto-detect', 'corrupted-data');
      await queue.peekBatch();

      expect(await queue.quarantinedCount(), equals(1));
      expect(quarantineBox.containsKey('broken-auto-detect'), isTrue);
    });

    test(
        '19. Collision Safety: same storage key with identical payload is idempotent',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      const rawPayload = 'identical-corrupted-json-content';
      await queueBox.put('idempotent-key', rawPayload);

      // Pre-quarantine it as if an earlier run got interrupted after write
      final preRecord = QuarantinedSyncOperation(
        storageKey: 'idempotent-key',
        rawPayload: rawPayload,
        quarantinedAt: DateTime.utc(2026, 11, 10),
        errorCategory: QuarantineErrorCategory.corruptedJson,
        errorMessage: 'Pre-existing quarantine record',
      );
      await quarantineBox.put('idempotent-key', preRecord.serialize());
      await quarantineBox.flush();

      expect(queueBox.containsKey('idempotent-key'), isTrue);
      expect(quarantineBox.length, equals(1));

      // peekBatch runs
      await queue.peekBatch();

      // Idempotency: exact same payload deletes active key, does not add duplicates
      expect(quarantineBox.length, equals(1));
      expect(queueBox.containsKey('idempotent-key'), isFalse);
      final item = await queue.getQuarantinedOperation('idempotent-key');
      expect(item!.rawPayload, equals(rawPayload));
    });

    test(
        '20. Collision Safety: same storage key with different payload preserves both records',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      const oldPayload = 'first-corrupt-payload';
      const newPayload = 'second-corrupt-payload-collision';

      // Pre-populate quarantine with oldPayload under key 'shared-key'
      final oldRecord = QuarantinedSyncOperation(
        storageKey: 'shared-key',
        rawPayload: oldPayload,
        quarantinedAt: DateTime.utc(2026, 11, 10),
        errorCategory: QuarantineErrorCategory.corruptedJson,
        errorMessage: 'Initial failure',
      );
      await quarantineBox.put('shared-key', oldRecord.serialize());
      await quarantineBox.flush();

      // Active queue contains a DIFFERENT payload with the SAME key
      await queueBox.put('shared-key', newPayload);

      // peekBatch detects collision and disambiguates
      await queue.peekBatch();

      // Both records must be preserved: total quarantine count is 2
      expect(await queue.quarantinedCount(), equals(2));
      expect(queueBox.containsKey('shared-key'), isFalse);

      // Verify original record is unchanged
      final original = await queue.getQuarantinedOperation('shared-key');
      expect(original, isNotNull);
      expect(original!.rawPayload, equals(oldPayload));

      // Verify newly quarantined record exists under disambiguated key
      final allQuarantined = await queue.getQuarantinedOperations();
      final collisionRecord =
          allQuarantined.firstWhere((q) => q.rawPayload == newPayload);
      expect(collisionRecord.storageKey, startsWith('shared-key_collision_'));
    });

    test(
        '21. Collision Safety: unreadable existing quarantine entry does not cause active data loss',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      // Put unparseable garbage in quarantine under key 'bad-quar-key'
      await quarantineBox.put(
          'bad-quar-key', '{this is not valid json for quarantine}');
      await quarantineBox.flush();

      // Put malformed active payload with the same key
      const activePayload = 'active-malformed-payload-must-be-saved';
      await queueBox.put('bad-quar-key', activePayload);

      // peekBatch should NOT blindly delete activePayload
      await queue.peekBatch();

      // The unreadable quarantine entry was preserved, and the active payload was quarantined safely under a new key
      expect(quarantineBox.containsKey('bad-quar-key'), isTrue);
      expect(quarantineBox.get('bad-quar-key'),
          equals('{this is not valid json for quarantine}'));

      // Active queue deleted only after activePayload was saved to quarantine
      expect(queueBox.containsKey('bad-quar-key'), isFalse);

      final allQuarantined = await queue.getQuarantinedOperations();
      final savedRecord =
          allQuarantined.firstWhere((q) => q.rawPayload == activePayload);
      expect(savedRecord.storageKey, startsWith('bad-quar-key_collision_'));
    });

    test(
        '22. Recovery Safety: recovery with duplicate active operation ID throws and preserves both records',
        () async {
      final queueBox =
          await Hive.openBox<String>('sync_queue_v1', encryptionCipher: cipher);
      final quarantineBox = await Hive.openBox<String>(
          'sync_queue_quarantine_v1',
          encryptionCipher: cipher);
      final queue = HiveSyncQueue(queueBox, quarantineBox: quarantineBox);

      // Enqueue an active operation with ID 'op-active-123'
      final existingActive = createOp(
        id: 'op-active-123',
        createdAt: DateTime.utc(2026, 11, 10, 8, 0),
        snapshot: {'balance': 1000},
      );
      await queue.enqueue(existingActive);

      // Quarantine has a record under 'quar-key-1'
      const brokenPayload = '{"corrupted": true}';
      final quarRecord = QuarantinedSyncOperation(
        storageKey: 'quar-key-1',
        rawPayload: brokenPayload,
        quarantinedAt: DateTime.utc(2026, 11, 10),
        errorCategory: QuarantineErrorCategory.missingRequiredFields,
        errorMessage: 'Missing fields',
      );
      await quarantineBox.put('quar-key-1', quarRecord.serialize());
      await quarantineBox.flush();

      // Attempt to restore with the SAME ID as existingActive
      final collidingRepaired = createOp(
        id: 'op-active-123',
        createdAt: DateTime.utc(2026, 11, 10, 9, 0),
        snapshot: {'balance': 999999}, // would overwrite!
      );

      expect(
        () =>
            queue.restoreQuarantinedOperation('quar-key-1', collidingRepaired),
        throwsA(isA<StateError>()),
      );

      // Verify active queue is untouched
      final activeBatch = await queue.peekBatch();
      expect(activeBatch.single.id, equals('op-active-123'));
      expect(activeBatch.single.snapshot['balance'], equals(1000));

      // Verify quarantine entry is untouched
      expect(quarantineBox.containsKey('quar-key-1'), isTrue);
      expect(await queue.quarantinedCount(), equals(1));
    });
  });
}
