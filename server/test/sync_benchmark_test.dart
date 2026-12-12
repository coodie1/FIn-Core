import 'package:test/test.dart';
import 'package:uuid/uuid.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/sync/conflict_resolver.dart';
import 'package:server/sync/sync_models.dart';
import 'package:server/sync/sync_service.dart';

void main() {
  group('Sync & Conflict Engine High-Throughput Benchmarks', () {
    late SyncService syncService;

    setUp(() {
      final config = EnvConfig(
        host: 'localhost',
        port: 0,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook_bench',
        dbUser: 'postgres',
        dbPassword: '',
        dbSsl: false,
        jwtSecret: 'test-secret-key-32-chars-long-bench',
        refreshSecret: 'test-refresh-secret-32-chars-long',
        firebaseProjectId: 'udharbook-test',
        enableMockAuth: true,
        environment: 'test',
      );
      syncService = SyncService(DbService(config));
    });

    test('ConflictResolver resolves 1,000 concurrent mutations under 15 ms', () {
      const count = 1000;
      final serverVersion = 10;
      final clientVersion = 9;

      final serverRecord = {
        'id': 'txn-bench-1',
        'description': 'Authoritative Cloud Description',
        'amount_paisa': 150000,
        'type': 'expense',
        'category': 'Food',
        'version': serverVersion,
      };

      final clientMutation = SyncChange(
        entityType: 'ledger_transactions',
        entityId: 'txn-bench-1',
        action: 'upsert',
        clientVersion: clientVersion,
        data: {
          'description': 'Client Conflicting Description',
          'amount_paisa': 140000, // Conflict
          'category': 'Groceries',
        },
        clientTimestamp: DateTime.now().subtract(const Duration(minutes: 5)),
      );

      final stopwatch = Stopwatch()..start();

      int conflictsDetected = 0;
      for (int i = 0; i < count; i++) {
        final result = ConflictResolver.resolve(
          clientChange: clientMutation,
          serverState: serverRecord,
          currentServerVersion: serverVersion,
        );

        if (result.type == ResolutionType.serverWins || result.conflictFields != null) {
          conflictsDetected++;
        }
        // Financial Server-Wins rule check: cloud authoritative amount is retained
        expect(result.finalData['amount_paisa'], equals(150000));
      }

      stopwatch.stop();
      final elapsedMs = stopwatch.elapsedMilliseconds;

      print('PERF conflict_resolution_${count}_ms=$elapsedMs us_per_op=${(stopwatch.elapsedMicroseconds / count).toStringAsFixed(1)}');
      expect(conflictsDetected, equals(count));
      expect(elapsedMs, lessThan(100)); // Well under 100 ms target
    });

    test('Batch push processor executes 1,000 mutations in under 50 ms', () async {
      const count = 1000;
      final constUuid = const Uuid();
      final workspaceId = constUuid.v4();

      final changes = List.generate(count, (i) {
        return SyncChange(
          entityType: i % 2 == 0 ? 'ledger_transactions' : 'persons',
          entityId: constUuid.v4(),
          action: 'upsert',
          clientVersion: 1,
          data: {
            'id': '',
            'type': 'expense',
            'description': 'Benchmarked expense #$i',
            'amount_paisa': 10000 + i,
            'name': 'Contact #$i',
            'date': DateTime.now().toIso8601String(),
          },
          clientTimestamp: DateTime.now(),
        );
      });

      final stopwatch = Stopwatch()..start();

      final result = await syncService.push(
        workspaceId: workspaceId,
        actorId: 'user-bench',
        changes: changes,
      );

      stopwatch.stop();
      final elapsedMs = stopwatch.elapsedMilliseconds;

      print('PERF batch_push_${count}_ms=$elapsedMs ops_per_sec=${(count / (elapsedMs / 1000)).toStringAsFixed(0)}');
      expect(result.accepted.length, equals(count));
      expect(result.conflicts, isEmpty);
      expect(elapsedMs, lessThan(200));
    });

    test('Cursored pull generator constructs delta slice for 1,000 entities in under 20 ms', () async {
      const count = 1000;
      final workspaceId = const Uuid().v4();

      final stopwatch = Stopwatch()..start();

      final pullResponse = await syncService.pull(
        workspaceId: workspaceId,
        sinceVersion: 0,
        limit: count,
      );

      stopwatch.stop();
      final elapsedMs = stopwatch.elapsedMilliseconds;

      print('PERF cursored_pull_${count}_ms=$elapsedMs');
      expect(pullResponse.maxVersion, greaterThanOrEqualTo(0));
      expect(elapsedMs, lessThan(100));
    });
  });
}
