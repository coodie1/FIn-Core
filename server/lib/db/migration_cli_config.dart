import 'dart:io';

import 'package:postgres/postgres.dart';

/// Modes supported by `server/bin/migrate.dart`.
enum MigrationCliMode { check, apply }

/// Validated, secret-safe configuration for the standalone administrative
/// migration CLI (`server/bin/migrate.dart`).
///
/// Security invariants:
/// - Credentials are read strictly from environment variables (never CLI args).
/// - Remote hosts (including Neon) unconditionally enforce [SslMode.verifyFull]
///   (certificate chain + hostname verification) and refuse insecure fallback.
/// - Pooled Neon endpoints (`-pooler.`) are refused for `--apply`.
/// - [sanitizedSummary] never exposes passwords or full connection strings.
class MigrationCliConfig {
  final MigrationCliMode mode;
  final String host;
  final int port;
  final String database;
  final String username;
  final String password;
  final SslMode sslMode;
  final String? caCertPath;
  final String? confirmTarget;

  const MigrationCliConfig({
    required this.mode,
    required this.host,
    required this.port,
    required this.database,
    required this.username,
    required this.password,
    required this.sslMode,
    this.caCertPath,
    this.confirmTarget,
  });

  /// Canonical confirmation target string required before applying migrations.
  String get targetLabel => '$database@$host';

  /// True for Neon pooled endpoints (PgBouncer), which must NOT run DDL migrations.
  bool get isPooledHost {
    final lower = host.toLowerCase();
    return lower.contains('-pooler.') || lower.contains('pooler.neon.tech');
  }

  /// True strictly for local loopback hosts where `--allow-insecure-local` is allowed.
  static bool isLoopbackHost(String host) {
    final lower = host.trim().toLowerCase();
    return lower == 'localhost' || lower == '127.0.0.1' || lower == '::1';
  }

  /// True for Neon hosts (`*.neon.tech`).
  bool get isNeonHost => host.trim().toLowerCase().endsWith('.neon.tech');

  /// Secret-free connection summary safe for terminal logs.
  String get sanitizedSummary => [
        'mode=${mode.name}',
        'host=$host',
        'port=$port',
        'database=$database',
        'user=$username',
        'ssl_mode=${sslMode.name}',
        'ca_cert=${caCertPath ?? "system_default"}',
        'neon_host=$isNeonHost',
        'pooled_host=$isPooledHost',
      ].join(' ');

  /// Builds a [SecurityContext] for strict TLS verification.
  /// When [caCertPath] is provided, only that CA bundle is trusted (so invalid
  /// or untrusted server certificates fail deterministically).
  SecurityContext? buildSecurityContext() {
    if (sslMode == SslMode.disable) return null;
    final path = caCertPath;
    if (path == null || path.isEmpty) {
      return SecurityContext(withTrustedRoots: true);
    }
    final file = File(path);
    if (!file.existsSync()) {
      throw FormatException('CA certificate file does not exist: $path');
    }
    final ctx = SecurityContext(withTrustedRoots: false);
    ctx.setTrustedCertificates(path);
    return ctx;
  }

  /// Parses CLI arguments and environment variables fail-closed.
  /// Rejects passwords passed as command-line arguments.
  static MigrationCliConfig parse({
    required List<String> args,
    required Map<String, String> env,
  }) {
    bool checkFlag = false;
    bool applyFlag = false;
    bool allowInsecureLocal = false;
    String? caCertPath;
    String? confirmTarget;

    for (int i = 0; i < args.length; i++) {
      final arg = args[i];
      switch (arg) {
        case '--check':
          checkFlag = true;
        case '--apply':
          applyFlag = true;
        case '--allow-insecure-local':
          allowInsecureLocal = true;
        case '--ca-cert':
          if (i + 1 >= args.length || args[i + 1].trim().isEmpty) {
            throw const FormatException('--ca-cert requires a file path.');
          }
          caCertPath = args[++i].trim();
        case '--confirm-target':
          if (i + 1 >= args.length || args[i + 1].trim().isEmpty) {
            throw const FormatException(
              '--confirm-target requires "<database>@<host>".',
            );
          }
          confirmTarget = args[++i].trim();
        default:
          if (arg.toLowerCase().contains('password') ||
              arg.startsWith('postgres://') ||
              arg.startsWith('postgresql://')) {
            throw const FormatException(
              'SECURITY: Do not pass passwords or connection strings as CLI arguments. Use environment variables.',
            );
          }
          throw FormatException('Unknown argument: $arg');
      }
    }

    if (checkFlag == applyFlag) {
      throw const FormatException(
        'Specify exactly one mode flag: --check (read-only) or --apply (write).',
      );
    }
    final mode = applyFlag ? MigrationCliMode.apply : MigrationCliMode.check;

    String requireEnv(String key) {
      final val = env[key]?.trim() ?? '';
      if (val.isEmpty) {
        throw FormatException('Missing required environment variable: $key');
      }
      return val;
    }

    final host = requireEnv('DB_HOST');
    final portRaw = env['DB_PORT']?.trim();
    final int port;
    if (portRaw == null || portRaw.isEmpty) {
      port = 5432;
    } else {
      final parsed = int.tryParse(portRaw);
      if (parsed == null || parsed < 1 || parsed > 65535) {
        throw const FormatException(
          'DB_PORT must be an integer between 1 and 65535.',
        );
      }
      port = parsed;
    }
    final database = requireEnv('DB_NAME');
    final username = requireEnv('DB_USER');
    final password = env['DB_PASSWORD'] ?? '';
    if (password.isEmpty) {
      throw const FormatException(
        'Missing required environment variable: DB_PASSWORD',
      );
    }

    final envCa = env['DB_CA_CERT']?.trim();
    final resolvedCa = caCertPath ?? ((envCa != null && envCa.isNotEmpty) ? envCa : null);

    if (allowInsecureLocal && !isLoopbackHost(host)) {
      throw FormatException(
        'SECURITY: --allow-insecure-local is forbidden for non-loopback host "$host". '
        'Remote/Neon connections strictly require SslMode.verifyFull.',
      );
    }

    final sslMode = allowInsecureLocal ? SslMode.disable : SslMode.verifyFull;

    if (mode == MigrationCliMode.apply &&
        host.toLowerCase().contains('-pooler.')) {
      throw FormatException(
        'Refusing --apply against pooled endpoint "$host". '
        'Use Neon\'s direct (unpooled) connection endpoint for migrations.',
      );
    }
    if (mode == MigrationCliMode.apply &&
        host.toLowerCase().contains('pooler.neon.tech')) {
      throw FormatException(
        'Refusing --apply against pooled Neon endpoint "$host". '
        'Use Neon\'s direct (unpooled) connection endpoint for migrations.',
      );
    }

    return MigrationCliConfig(
      mode: mode,
      host: host,
      port: port,
      database: database,
      username: username,
      password: password,
      sslMode: sslMode,
      caCertPath: resolvedCa,
      confirmTarget: confirmTarget,
    );
  }
}
