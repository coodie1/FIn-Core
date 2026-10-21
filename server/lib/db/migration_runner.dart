import 'dart:io';
import 'package:postgres/postgres.dart';

class MigrationRecord {
  final int version;
  final String name;
  final DateTime appliedAt;

  MigrationRecord({
    required this.version,
    required this.name,
    required this.appliedAt,
  });
}

class MigrationRunner {
  final Connection? connection;

  MigrationRunner([this.connection]);

  static const List<Map<String, String>> bundledMigrations = [
    {
      'version': '001',
      'name': '001_core_identity.sql',
      'path': 'lib/db/migrations/001_core_identity.sql',
    },
    {
      'version': '002',
      'name': '002_financial_entities.sql',
      'path': 'lib/db/migrations/002_financial_entities.sql',
    },
    {
      'version': '003',
      'name': '003_feature_tables.sql',
      'path': 'lib/db/migrations/003_feature_tables.sql',
    },
    {
      'version': '004',
      'name': '004_sync_and_audit.sql',
      'path': 'lib/db/migrations/004_sync_and_audit.sql',
    },
  ];

  /// Initialize migration tracking table
  Future<void> initMigrationTable(Connection conn) async {
    await conn.execute('''
      CREATE TABLE IF NOT EXISTS schema_migrations (
        version     INTEGER PRIMARY KEY,
        name        TEXT NOT NULL,
        applied_at  TIMESTAMPTZ NOT NULL DEFAULT now()
      );
    ''');
  }

  /// Get list of applied migration versions
  Future<List<int>> getAppliedVersions(Connection conn) async {
    await initMigrationTable(conn);
    final result = await conn.execute(
      'SELECT version FROM schema_migrations ORDER BY version ASC',
    );
    return result.map((row) => row[0] as int).toList();
  }

  /// Read migration SQL from file system or fallback
  String readMigrationSql(String relativePath) {
    // Try current directory, then parent directory, then relative to script
    final candidates = [
      File(relativePath),
      File('server/$relativePath'),
      File('${Directory.current.path}/$relativePath'),
      File('${Directory.current.path}/server/$relativePath'),
    ];

    for (final file in candidates) {
      if (file.existsSync()) {
        return file.readAsStringSync();
      }
    }

    throw StateError('Migration file not found at: $relativePath');
  }

  /// Run all pending migrations
  Future<List<String>> runPending(Connection conn) async {
    await initMigrationTable(conn);
    final applied = await getAppliedVersions(conn);
    final appliedNow = <String>[];

    for (final migration in bundledMigrations) {
      final version = int.parse(migration['version']!);
      final name = migration['name']!;
      final path = migration['path']!;

      if (!applied.contains(version)) {
        final sql = readMigrationSql(path);

        // Run migration within transaction
        await conn.runTx((session) async {
          await session.execute(sql);
          await session.execute(
            Sql.named(
              'INSERT INTO schema_migrations (version, name, applied_at) VALUES (@version, @name, now())',
            ),
            parameters: {'version': version, 'name': name},
          );
        });

        appliedNow.add('$name (v$version)');
      }
    }

    return appliedNow;
  }
}
