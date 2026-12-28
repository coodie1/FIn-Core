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

class MigrationException implements Exception {
  final String migrationName;
  final int version;
  final int statementIndex;
  final String statement;
  final Object cause;
  final StackTrace stackTrace;

  MigrationException({
    required this.migrationName,
    required this.version,
    required this.statementIndex,
    required this.statement,
    required this.cause,
    required this.stackTrace,
  });

  @override
  String toString() {
    return 'MigrationException: Failed applying $migrationName (v$version) at statement #$statementIndex: $cause\n'
        'Statement: ${statement.length > 250 ? "${statement.substring(0, 250)}..." : statement}';
  }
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
    {
      'version': '005',
      'name': '005_sync_persistence_fix.sql',
      'path': 'lib/db/migrations/005_sync_persistence_fix.sql',
    },
    {
      'version': '006',
      'name': '006_commit_safe_sync_cursor.sql',
      'path': 'lib/db/migrations/006_commit_safe_sync_cursor.sql',
    },
    {
      'version': '007',
      'name': '007_cross_workspace_person_integrity.sql',
      'path': 'lib/db/migrations/007_cross_workspace_person_integrity.sql',
    },
    {
      'version': '008',
      'name': '008_invitation_governance.sql',
      'path': 'lib/db/migrations/008_invitation_governance.sql',
    },
    {
      'version': '009',
      'name': '009_refresh_tokens_and_sessions.sql',
      'path': 'lib/db/migrations/009_refresh_tokens_and_sessions.sql',
    },
    {
      'version': '010',
      'name': '010_audit_log_hardening.sql',
      'path': 'lib/db/migrations/010_audit_log_hardening.sql',
    },
    {
      'version': '011',
      'name': '011_workspace_rls_and_invitation_security.sql',
      'path': 'lib/db/migrations/011_workspace_rls_and_invitation_security.sql',
    },
    {
      'version': '012',
      'name': '012_fail_closed_authorization_helpers.sql',
      'path': 'lib/db/migrations/012_fail_closed_authorization_helpers.sql',
    },
    {
      'version': '013',
      'name': '013_role_rls_users_isolation_and_sync_state.sql',
      'path': 'lib/db/migrations/013_role_rls_users_isolation_and_sync_state.sql',
    },
    {
      'version': '014',
      'name': '014_protect_schema_migrations_and_harden_triggers.sql',
      'path': 'lib/db/migrations/014_protect_schema_migrations_and_harden_triggers.sql',
    },
    {
      'version': '015',
      'name': '015_revoke_excessive_table_privileges_and_defaults.sql',
      'path': 'lib/db/migrations/015_revoke_excessive_table_privileges_and_defaults.sql',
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

  /// Safely split a multi-statement SQL script into individual executable statements.
  /// Correctly handles:
  /// - Single line comments (`-- ... \n`)
  /// - Nested block comments (`/* ... */`)
  /// - Single-quoted string literals (`'...'` and `''` escaping)
  /// - Dollar-quoted blocks (`$$ ... $$` and `$tag$ ... $tag$`)
  /// - Semicolons outside comments, quotes, and dollar-quotes.
  static List<String> splitSqlStatements(String sql) {
    final statements = <String>[];
    final length = sql.length;
    int start = 0;
    int i = 0;

    bool inSingleQuote = false;
    String? dollarTag;
    bool inLineComment = false;
    int blockCommentDepth = 0;

    while (i < length) {
      // 1. Inside a line comment: consume until newline
      if (inLineComment) {
        if (sql[i] == '\n') {
          inLineComment = false;
        }
        i++;
        continue;
      }

      // 2. Inside block comments (PostgreSQL supports nesting)
      if (blockCommentDepth > 0) {
        if (i + 1 < length && sql[i] == '*' && sql[i + 1] == '/') {
          blockCommentDepth--;
          i += 2;
          continue;
        } else if (i + 1 < length && sql[i] == '/' && sql[i + 1] == '*') {
          blockCommentDepth++;
          i += 2;
          continue;
        }
        i++;
        continue;
      }

      // 3. Inside a single-quoted string literal
      if (inSingleQuote) {
        if (sql[i] == "'") {
          // SQL '' represents an escaped single quote
          if (i + 1 < length && sql[i + 1] == "'") {
            i += 2;
            continue;
          }
          inSingleQuote = false;
        }
        i++;
        continue;
      }

      // 4. Inside a dollar-quoted block ($tag$...$tag$ or $$...$$)
      if (dollarTag != null) {
        if (sql.startsWith(dollarTag, i)) {
          i += dollarTag.length;
          dollarTag = null;
          continue;
        }
        i++;
        continue;
      }

      // 5. Normal code: check delimiters & comments
      // Line comment: --
      if (i + 1 < length && sql[i] == '-' && sql[i + 1] == '-') {
        inLineComment = true;
        i += 2;
        continue;
      }

      // Block comment: /*
      if (i + 1 < length && sql[i] == '/' && sql[i + 1] == '*') {
        blockCommentDepth = 1;
        i += 2;
        continue;
      }

      // String literal: '
      if (sql[i] == "'") {
        inSingleQuote = true;
        i++;
        continue;
      }

      // Dollar-quoted block: $[A-Za-z0-9_]*$
      if (sql[i] == '\$') {
        final match = RegExp(r'^\$[A-Za-z0-9_]*\$')
            .matchAsPrefix(sql.substring(i));
        if (match != null) {
          dollarTag = match.group(0);
          i += dollarTag!.length;
          continue;
        }
      }

      // Statement terminator: ;
      if (sql[i] == ';') {
        final stmt = sql.substring(start, i).trim();
        if (stmt.isNotEmpty) {
          statements.add(stmt);
        }
        i++;
        start = i;
        continue;
      }

      i++;
    }

    // Trailing statement without trailing semicolon
    if (start < length) {
      final stmt = sql.substring(start, length).trim();
      if (stmt.isNotEmpty) {
        statements.add(stmt);
      }
    }

    return statements;
  }

  /// Run all pending migrations in version order inside transactional boundaries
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
        final statements = splitSqlStatements(sql);

        // Run entire migration file within a single transaction
        await conn.runTx((session) async {
          for (int stmtIdx = 0; stmtIdx < statements.length; stmtIdx++) {
            final stmt = statements[stmtIdx];
            try {
              // Execute each statement via simple query protocol to allow DDL commands without prepared statement limits
              await session.execute(stmt, queryMode: QueryMode.simple);
            } catch (e, st) {
              stderr.writeln(
                '[MigrationRunner] FATAL: Error applying migration $name (v$version) at statement #$stmtIdx:\n$e\nStatement:\n$stmt',
              );
              throw MigrationException(
                migrationName: name,
                version: version,
                statementIndex: stmtIdx,
                statement: stmt,
                cause: e,
                stackTrace: st,
              );
            }
          }

          // Record successful migration in schema_migrations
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
