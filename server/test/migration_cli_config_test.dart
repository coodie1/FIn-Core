import 'package:postgres/postgres.dart';
import 'package:server/config/env_config.dart';
import 'package:server/db/db_service.dart';
import 'package:server/db/migration_cli_config.dart';
import 'package:test/test.dart';

void main() {
  const baseEnv = {
    'DB_HOST': 'ep-example-direct.us-east-2.aws.neon.tech',
    'DB_PORT': '5432',
    'DB_NAME': 'neondb',
    'DB_USER': 'neondb_owner',
    'DB_PASSWORD': 'super-secret-value-never-logged',
  };

  group('MigrationCliConfig (Phase 8B)', () {
    test('enforces SslMode.verifyFull on Neon hosts and hides password in summary', () {
      final cfg = MigrationCliConfig.parse(
        args: const ['--check'],
        env: baseEnv,
      );
      expect(cfg.mode, equals(MigrationCliMode.check));
      expect(cfg.sslMode, equals(SslMode.verifyFull));
      expect(cfg.isNeonHost, isTrue);
      expect(cfg.isPooledHost, isFalse);
      expect(cfg.targetLabel, equals('neondb@ep-example-direct.us-east-2.aws.neon.tech'));
      expect(cfg.sanitizedSummary, contains('ssl_mode=verifyFull'));
      expect(cfg.sanitizedSummary, isNot(contains('super-secret-value-never-logged')));
    });

    test('fails safely when required env variables are missing or port is invalid', () {
      for (final key in ['DB_HOST', 'DB_NAME', 'DB_USER', 'DB_PASSWORD']) {
        final env = Map<String, String>.from(baseEnv)..remove(key);
        expect(
          () => MigrationCliConfig.parse(args: const ['--check'], env: env),
          throwsFormatException,
          reason: 'Missing $key must fail closed',
        );
      }
      expect(
        () => MigrationCliConfig.parse(
          args: const ['--check'],
          env: {...baseEnv, 'DB_PORT': '99999'},
        ),
        throwsFormatException,
      );
      expect(
        () => MigrationCliConfig.parse(
          args: const ['--check'],
          env: {...baseEnv, 'DB_PORT': 'abc'},
        ),
        throwsFormatException,
      );
    });

    test('requires exactly one of --check or --apply', () {
      expect(
        () => MigrationCliConfig.parse(args: const [], env: baseEnv),
        throwsFormatException,
      );
      expect(
        () => MigrationCliConfig.parse(
          args: const ['--check', '--apply'],
          env: baseEnv,
        ),
        throwsFormatException,
      );
    });

    test('rejects passwords or connection strings passed on command line', () {
      expect(
        () => MigrationCliConfig.parse(
          args: const ['--check', 'postgresql://user:pw@host/db'],
          env: baseEnv,
        ),
        throwsFormatException,
      );
      expect(
        () => MigrationCliConfig.parse(
          args: const ['--check', '--password=abc'],
          env: baseEnv,
        ),
        throwsFormatException,
      );
    });

    test('rejects pooled Neon endpoints for --apply while allowing --check', () {
      final pooledEnv = {
        ...baseEnv,
        'DB_HOST': 'ep-example-pooler.us-east-2.aws.neon.tech',
      };
      final checkCfg = MigrationCliConfig.parse(
        args: const ['--check'],
        env: pooledEnv,
      );
      expect(checkCfg.isPooledHost, isTrue);

      expect(
        () => MigrationCliConfig.parse(
          args: const ['--apply'],
          env: pooledEnv,
        ),
        throwsFormatException,
      );
    });

    test('refuses insecure SSL fallback on remote/Neon hosts while allowing loopback only', () {
      expect(
        () => MigrationCliConfig.parse(
          args: const ['--check', '--allow-insecure-local'],
          env: baseEnv,
        ),
        throwsFormatException,
      );

      final localCfg = MigrationCliConfig.parse(
        args: const ['--check', '--allow-insecure-local'],
        env: {...baseEnv, 'DB_HOST': '127.0.0.1'},
      );
      expect(localCfg.sslMode, equals(SslMode.disable));
    });

    test('missing CA cert path fails closed in buildSecurityContext', () {
      final cfg = MigrationCliConfig.parse(
        args: const ['--check', '--ca-cert', 'does-not-exist-ca.pem'],
        env: baseEnv,
      );
      expect(() => cfg.buildSecurityContext(), throwsFormatException);
    });

    test('DbService.buildPoolSettings enforces SslMode.verifyFull whenever dbSsl=true', () {
      final prodEnv = EnvConfig(
        host: '0.0.0.0',
        port: 8080,
        dbHost: 'ep-example.ap-southeast-1.aws.neon.tech',
        dbPort: 5432,
        dbName: 'neondb',
        dbUser: 'udharbook_app',
        dbPassword: 'non-default-runtime-password',
        dbSsl: true,
        jwtSecret: 'prod_jwt_secret_distinct_and_at_least_32_chars',
        refreshSecret: 'prod_refresh_secret_distinct_and_at_least_32_chars',
        firebaseProjectId: 'udharbook-prod-id',
        environment: 'production',
        appDbUser: 'udharbook_app',
        appDbPassword: 'non-default-runtime-password',
      );
      final settings = DbService.buildPoolSettings(prodEnv);
      expect(settings.sslMode, equals(SslMode.verifyFull));
      expect(settings.securityContext, isNotNull);

      final badCaEnv = EnvConfig(
        host: '0.0.0.0',
        port: 8080,
        dbHost: 'ep-example.ap-southeast-1.aws.neon.tech',
        dbPort: 5432,
        dbName: 'neondb',
        dbUser: 'udharbook_app',
        dbPassword: 'non-default-runtime-password',
        dbSsl: true,
        dbCaCertPath: 'does-not-exist-runtime-ca.pem',
        jwtSecret: 'prod_jwt_secret_distinct_and_at_least_32_chars',
        refreshSecret: 'prod_refresh_secret_distinct_and_at_least_32_chars',
        firebaseProjectId: 'udharbook-prod-id',
        environment: 'production',
        appDbUser: 'udharbook_app',
        appDbPassword: 'non-default-runtime-password',
      );
      expect(() => DbService.buildPoolSettings(badCaEnv), throwsFormatException);

      final devEnv = EnvConfig(
        host: '127.0.0.1',
        port: 8080,
        dbHost: 'localhost',
        dbPort: 5432,
        dbName: 'udharbook',
        dbUser: 'postgres',
        dbPassword: 'postgres',
        dbSsl: false,
        environment: 'development',
        jwtSecret: EnvConfig.defaultDevJwtSecret,
        refreshSecret: EnvConfig.defaultDevRefreshSecret,
        firebaseProjectId: 'udharbook-app',
      );
      expect(DbService.buildPoolSettings(devEnv).sslMode, equals(SslMode.disable));
    });
  });
}
