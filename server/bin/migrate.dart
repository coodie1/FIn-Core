import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:server/db/migration_cli_config.dart';
import 'package:server/db/migration_runner.dart';

/// Fixed PostgreSQL advisory lock key preventing concurrent migration runs.
const int _kMigrationAdvisoryLockKey = 842100013;

/// Standalone administrative CLI entry point wrapping the canonical
/// [MigrationRunner].
///
/// Examples (run from `server/`):
///   dart run bin/migrate.dart --check
///   dart run bin/migrate.dart --apply
///
/// Credentials are read strictly from environment variables:
///   DB_HOST, DB_PORT, DB_NAME, DB_USER, DB_PASSWORD (optional: DB_CA_CERT)
///
/// NEVER prints passwords or full connection strings.
Future<void> main(List<String> args) async {
  final MigrationCliConfig config;
  try {
    config = MigrationCliConfig.parse(
      args: args,
      env: Platform.environment,
    );
  } catch (e) {
    stderr.writeln('[migrate] Configuration error: $e');
    exitCode = 2;
    return;
  }

  stdout.writeln('[migrate] Target: ${config.sanitizedSummary}');

  // Verify every bundled migration file exists before touching the database.
  final runner = MigrationRunner();
  try {
    for (final m in MigrationRunner.bundledMigrations) {
      runner.readMigrationSql(m['path']!);
    }
  } catch (e) {
    stderr.writeln('[migrate] Bundled migration verification failed: $e');
    exitCode = 2;
    return;
  }

  SecurityContext? securityContext;
  try {
    securityContext = config.buildSecurityContext();
  } catch (e) {
    stderr.writeln('[migrate] TLS configuration error: $e');
    exitCode = 2;
    return;
  }

  Connection? conn;
  var lockHeld = false;
  try {
    conn = await Connection.open(
      Endpoint(
        host: config.host,
        port: config.port,
        database: config.database,
        username: config.username,
        password: config.password,
      ),
      settings: ConnectionSettings(
        sslMode: config.sslMode,
        securityContext: securityContext,
        connectTimeout: const Duration(seconds: 10),
        queryTimeout: const Duration(seconds: 60),
      ),
    );

    // Confirm actual connected database, role, and PostgreSQL version.
    final infoRows = await conn.execute(
      'SELECT current_database(), current_user, session_user, version()',
    );
    final actualDb = infoRows.first[0].toString();
    final currentUser = infoRows.first[1].toString();
    final sessionUser = infoRows.first[2].toString();
    final pgVersion = infoRows.first[3].toString();

    stdout.writeln(
      '[migrate] Connected: database=$actualDb current_user=$currentUser session_user=$sessionUser',
    );
    stdout.writeln('[migrate] Server: $pgVersion');

    if (actualDb != config.database) {
      stderr.writeln(
        '[migrate] ABORT: Connected database "$actualDb" does not match DB_NAME "${config.database}".',
      );
      exitCode = 3;
      return;
    }

    if (config.mode == MigrationCliMode.check) {
      // Strictly read-only check: NEVER creates schema_migrations or writes anything.
      final regRows = await conn.execute(
        "SELECT to_regclass('public.schema_migrations')::text",
      );
      final tableExists = regRows.first[0] != null;
      final appliedVersions = <int>{};
      if (tableExists) {
        final vRows = await conn.execute(
          'SELECT version FROM public.schema_migrations ORDER BY version ASC',
        );
        for (final row in vRows) {
          appliedVersions.add(row[0] as int);
        }
      }
      final pending = <String>[];
      for (final m in MigrationRunner.bundledMigrations) {
        final v = int.parse(m['version']!);
        if (!appliedVersions.contains(v)) {
          pending.add('${m['version']} (${m['name']})');
        }
      }
      stdout.writeln(
        '[migrate] CHECK ONLY (no writes performed): '
        'schema_migrations_exists=$tableExists '
        'applied=${appliedVersions.length} pending=${pending.length}',
      );
      if (pending.isNotEmpty) {
        stdout.writeln('[migrate] Pending migrations:');
        for (final p in pending) {
          stdout.writeln('  - $p');
        }
      } else {
        stdout.writeln('[migrate] Database schema is up to date.');
      }
      return;
    }

    // --apply mode: explicit target confirmation required before any write.
    final expected = config.targetLabel;
    final provided = config.confirmTarget;
    if (provided != null) {
      if (provided != expected) {
        stderr.writeln(
          '[migrate] ABORT: --confirm-target "$provided" does not match "$expected".',
        );
        exitCode = 4;
        return;
      }
    } else {
      stdout.write(
        '[migrate] About to APPLY pending migrations to "$expected" as "$currentUser".\n'
        'Type "$expected" to confirm (anything else aborts): ',
      );
      final input = stdin.readLineSync()?.trim() ?? '';
      if (input != expected) {
        stderr.writeln('[migrate] ABORT: Confirmation did not match "$expected".');
        exitCode = 4;
        return;
      }
    }

    // Acquire session-level advisory lock to prevent concurrent migrations.
    final lockRows = await conn.execute(
      'SELECT pg_try_advisory_lock($_kMigrationAdvisoryLockKey)',
    );
    lockHeld = lockRows.first[0] == true;
    if (!lockHeld) {
      stderr.writeln(
        '[migrate] ABORT: Another migration process currently holds the advisory lock.',
      );
      exitCode = 5;
      return;
    }

    final appliedNow = await runner.runPending(conn);
    if (appliedNow.isEmpty) {
      stdout.writeln('[migrate] No pending migrations. Schema already up to date.');
    } else {
      stdout.writeln('[migrate] Applied ${appliedNow.length} migration(s):');
      for (final name in appliedNow) {
        stdout.writeln('  + $name');
      }
    }
  } catch (e) {
    stderr.writeln('[migrate] FAILED: $e');
    exitCode = 1;
  } finally {
    if (conn != null) {
      if (lockHeld) {
        try {
          await conn.execute(
            'SELECT pg_advisory_unlock($_kMigrationAdvisoryLockKey)',
          );
        } catch (_) {
          // Connection closing will release session-level advisory lock.
        }
      }
      await conn.close();
    }
  }
}
