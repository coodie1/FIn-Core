#!/usr/bin/env bash
set -euo pipefail

echo "========================================================"
echo "UdharBook — Production Server Docker Runtime Smoke Test"
echo "========================================================"

if ! command -v docker &> /dev/null; then
    echo "FATAL: docker is required for container runtime smoke testing."
    exit 1
fi
if ! command -v openssl &> /dev/null; then
    echo "FATAL: openssl is required to generate ephemeral TLS certs and secrets."
    exit 1
fi
if ! command -v dart &> /dev/null; then
    echo "FATAL: dart is required to run migration, HTTP, and WebSocket smoke checks."
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SERVER_DIR="${REPO_ROOT}/server"

SERVER_IMAGE="${SERVER_IMAGE:-udharbook-server:ci}"
POSTGRES_IMAGE="${POSTGRES_IMAGE:-postgres:16-alpine@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857}"

RUN_ID="$(date +%s)_$$"
NET_NAME="udharbook_smoke_net_${RUN_ID}"
PG_CONTAINER="udharbook_smoke_pg_${RUN_ID}"
SERVER_CONTAINER="udharbook_smoke_srv_${RUN_ID}"
TMP_DIR="$(mktemp -d)"
TMP_DART="${SERVER_DIR}/.smoke_test_runner_${RUN_ID}.dart"

cleanup() {
    echo "[cleanup] Removing smoke test containers, network, and temp files..."
    docker rm -f "${SERVER_CONTAINER}" > /dev/null 2>&1 || true
    docker rm -f "${PG_CONTAINER}" > /dev/null 2>&1 || true
    docker network rm "${NET_NAME}" > /dev/null 2>&1 || true
    rm -f "${TMP_DART}" > /dev/null 2>&1 || true
    rm -rf "${TMP_DIR}" > /dev/null 2>&1 || true
}
trap cleanup EXIT

# Generate ephemeral credentials and secrets (never hardcoded, never logged)
DB_PASSWORD="$(openssl rand -hex 24)"
APP_DB_PASSWORD="$(openssl rand -hex 24)"
JWT_SECRET="$(openssl rand -hex 32)"
REFRESH_SECRET="$(openssl rand -hex 32)"
FIREBASE_PROJECT_ID="udharbook-smoke-ci-${RUN_ID}"

# Helper to verify logs contain zero leaked secrets
assert_no_secret_leak() {
    local logs_file="$1"
    local label="$2"
    if grep -Fq "${DB_PASSWORD}" "${logs_file}" \
        || grep -Fq "${APP_DB_PASSWORD}" "${logs_file}" \
        || grep -Fq "${JWT_SECRET}" "${logs_file}" \
        || grep -Fq "${REFRESH_SECRET}" "${logs_file}"; then
        echo "SECURITY VIOLATION: Secret value leaked into ${label} logs!"
        exit 1
    fi
}

echo "[1/8] Verifying fail-closed startup when mandatory production env vars are missing..."
MISSING_ENV_LOG="${TMP_DIR}/missing_env.log"
set +e
docker run --rm -e ENVIRONMENT=production "${SERVER_IMAGE}" > "${MISSING_ENV_LOG}" 2>&1
MISSING_ENV_EXIT=$?
set -e
if [ "${MISSING_ENV_EXIT}" -eq 0 ]; then
    echo "FAIL: Server exited 0 despite missing mandatory production env vars."
    exit 1
fi
echo "PASS: Missing production env vars exited non-zero (${MISSING_ENV_EXIT})."

echo "[2/8] Creating isolated Docker network and TLS-enabled PostgreSQL 16 container..."
docker network create "${NET_NAME}" > /dev/null

# Generate ephemeral CA + SAN-signed PostgreSQL server certificate for strict
# SslMode.verifyFull verification (CA trust + hostname check).
openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "${TMP_DIR}/ca.key" \
    -out "${TMP_DIR}/ca.crt" \
    -days 1 \
    -subj "/CN=udharbook-smoke-ca" > /dev/null 2>&1
cat > "${TMP_DIR}/server.ext" << EXTEOF
subjectAltName = DNS:${PG_CONTAINER},DNS:localhost,IP:127.0.0.1
extendedKeyUsage = serverAuth
EXTEOF
openssl req -newkey rsa:2048 -nodes \
    -keyout "${TMP_DIR}/server.key" \
    -out "${TMP_DIR}/server.csr" \
    -subj "/CN=${PG_CONTAINER}" > /dev/null 2>&1
openssl x509 -req \
    -in "${TMP_DIR}/server.csr" \
    -CA "${TMP_DIR}/ca.crt" \
    -CAkey "${TMP_DIR}/ca.key" \
    -CAcreateserial \
    -out "${TMP_DIR}/server.crt" \
    -days 1 \
    -extfile "${TMP_DIR}/server.ext" > /dev/null 2>&1
# Generate a separate untrusted CA for negative TLS rejection check.
openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "${TMP_DIR}/untrusted_ca.key" \
    -out "${TMP_DIR}/untrusted_ca.crt" \
    -days 1 \
    -subj "/CN=udharbook-untrusted-ca" > /dev/null 2>&1
chmod 644 "${TMP_DIR}/ca.crt" "${TMP_DIR}/untrusted_ca.crt" "${TMP_DIR}/server.crt"
chmod 600 "${TMP_DIR}/server.key" "${TMP_DIR}/ca.key" "${TMP_DIR}/untrusted_ca.key"

docker run -d \
    --name "${PG_CONTAINER}" \
    --network "${NET_NAME}" \
    -e POSTGRES_PASSWORD="${DB_PASSWORD}" \
    -e POSTGRES_DB=udharbook \
    -v "${TMP_DIR}:/certs:ro" \
    -p "127.0.0.1::5432" \
    "${POSTGRES_IMAGE}" \
    sh -c 'mkdir -p /tmp/pg_ssl && cp /certs/server.crt /tmp/pg_ssl/server.crt && cp /certs/server.key /tmp/pg_ssl/server.key && chown postgres:postgres /tmp/pg_ssl/server.crt /tmp/pg_ssl/server.key && chmod 600 /tmp/pg_ssl/server.key && exec docker-entrypoint.sh postgres -c ssl=on -c ssl_cert_file=/tmp/pg_ssl/server.crt -c ssl_key_file=/tmp/pg_ssl/server.key' > /dev/null

PG_HOST_PORT="$(docker port "${PG_CONTAINER}" 5432/tcp | head -n 1 | awk -F: '{print $NF}')"
if [ -z "${PG_HOST_PORT}" ]; then
    echo "FAIL: Could not determine mapped host port for PostgreSQL container."
    exit 1
fi

for i in $(seq 1 60); do
    if docker exec -e PGPASSWORD="${DB_PASSWORD}" "${PG_CONTAINER}" \
        psql -h 127.0.0.1 -p 5432 -U postgres -d udharbook -Atc "SELECT 1" > /dev/null 2>&1; then
        break
    fi
    if [ "${i}" -eq 60 ]; then
        echo "FAIL: PostgreSQL 16 container failed to become ready over TCP with database udharbook."
        docker logs "${PG_CONTAINER}" || true
        exit 1
    fi
    sleep 0.5
done

# Provision restricted unprivileged application role
docker exec -e PGPASSWORD="${DB_PASSWORD}" "${PG_CONTAINER}" \
    psql -v ON_ERROR_STOP=1 -U postgres -d udharbook -c "
DO \$\$ BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        CREATE ROLE udharbook_app WITH LOGIN PASSWORD '${APP_DB_PASSWORD}'
            NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
        GRANT CONNECT ON DATABASE udharbook TO udharbook_app;
    END IF;
END \$\$;
" > /dev/null

ROLE_FLAGS="$(docker exec -e PGPASSWORD="${DB_PASSWORD}" "${PG_CONTAINER}" \
    psql -Atc "SELECT rolsuper::text || ',' || rolbypassrls::text FROM pg_roles WHERE rolname = 'udharbook_app';" \
    -U postgres -d udharbook)"
if [ "${ROLE_FLAGS}" != "false,false" ]; then
    echo "FAIL: udharbook_app has unsafe role flags: ${ROLE_FLAGS} (expected false,false)."
    exit 1
fi
echo "PASS: PostgreSQL 16 TLS container ready; udharbook_app verified (rolsuper=false, rolbypassrls=false)."

echo "[3/8] Verifying fail-closed startup when PostgreSQL is unreachable in production mode..."
UNREACHABLE_LOG="${TMP_DIR}/unreachable_db.log"
set +e
docker run --rm --network "${NET_NAME}" \
    -e ENVIRONMENT=production \
    -e HOST=0.0.0.0 \
    -e PORT=8080 \
    -e DB_HOST=127.0.0.1 \
    -e DB_PORT=59999 \
    -e DB_NAME=udharbook \
    -e DB_USER=postgres \
    -e DB_PASSWORD="${DB_PASSWORD}" \
    -e DB_SSL=true \
    -e APP_DB_USER=udharbook_app \
    -e APP_DB_PASSWORD="${APP_DB_PASSWORD}" \
    -e JWT_SECRET="${JWT_SECRET}" \
    -e REFRESH_SECRET="${REFRESH_SECRET}" \
    -e FIREBASE_PROJECT_ID="${FIREBASE_PROJECT_ID}" \
    -e ENABLE_MOCK_AUTH=false \
    "${SERVER_IMAGE}" > "${UNREACHABLE_LOG}" 2>&1
UNREACHABLE_EXIT=$?
set -e
if [ "${UNREACHABLE_EXIT}" -eq 0 ]; then
    echo "FAIL: Server exited 0 despite unreachable PostgreSQL in production mode."
    exit 1
fi
if ! grep -Fq "PostgreSQL database is unreachable in production mode" "${UNREACHABLE_LOG}"; then
    echo "FAIL: Unexpected failure reason for unreachable DB:"
    cat "${UNREACHABLE_LOG}"
    exit 1
fi
assert_no_secret_leak "${UNREACHABLE_LOG}" "unreachable-db"
echo "PASS: Unreachable DB in production mode exited non-zero (${UNREACHABLE_EXIT})."

# Write temporary Dart smoke helper (removed by trap on exit)
cat > "${TMP_DART}" << 'EOF'
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:server/db/migration_runner.dart';

Future<void> _expectEqual<T>(T actual, T expected, String label) async {
  if (actual != expected) {
    throw StateError('FAIL [$label]: expected $expected, got $actual');
  }
}

Future<Map<String, dynamic>> _httpGetJson(
  Uri uri, {
  int expectedStatus = 200,
}) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 5));
    final res = await req.close().timeout(const Duration(seconds: 5));
    final body = await utf8.decoder.bind(res).join();
    await _expectEqual(res.statusCode, expectedStatus, 'GET ${uri.path} status');
    return jsonDecode(body) as Map<String, dynamic>;
  } finally {
    client.close(force: true);
  }
}

Future<void> _httpGetExpectStatus(Uri uri, int expectedStatus) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 5));
    final res = await req.close().timeout(const Duration(seconds: 5));
    await res.drain<void>();
    await _expectEqual(res.statusCode, expectedStatus, 'GET ${uri.path} status');
  } finally {
    client.close(force: true);
  }
}

Future<void> _runMigrations() async {
  final port = int.parse(Platform.environment['SMOKE_PG_PORT']!);
  final password = Platform.environment['SMOKE_DB_PASSWORD']!;
  final caCertPath = Platform.environment['SMOKE_CA_CERT']!;
  final secCtx = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificates(caCertPath);
  final conn = await Connection.open(
    Endpoint(
      host: '127.0.0.1',
      port: port,
      database: 'udharbook',
      username: 'postgres',
      password: password,
    ),
    settings: ConnectionSettings(
      sslMode: SslMode.verifyFull,
      securityContext: secCtx,
    ),
  );
  try {
    final sslRows = await conn.execute(
      'SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid()',
    );
    await _expectEqual(sslRows.first[0], true, 'migration connection TLS');

    final runner = MigrationRunner();
    final firstRun = await runner.runPending(conn);
    await _expectEqual(firstRun.length, 14, 'initial applied migration count');

    final secondRun = await runner.runPending(conn);
    await _expectEqual(secondRun.length, 0, 'idempotent re-run migration count');

    final versions = await runner.getAppliedVersions(conn);
    await _expectEqual(
      versions.join(','),
      List.generate(14, (i) => i + 1).join(','),
      'schema_migrations versions 1..14',
    );
    print('PASS: Migrations 001-014 applied over SslMode.verifyFull and re-run idempotently (0 pending).');
  } finally {
    await conn.close();
  }
}

Future<void> _verifyRuntimeEndpoints() async {
  final base = Platform.environment['SMOKE_BASE_URL']!;
  final wsBase = base.replaceFirst('http://', 'ws://');

  final health = await _httpGetJson(Uri.parse('$base/health'));
  await _expectEqual(health['status'], 'healthy', '/health status');
  await _expectEqual(health['database'], 'connected', '/health database');
  final uptime = health['uptime_seconds'];
  if (uptime is! int || uptime < 0) {
    throw StateError('FAIL [/health uptime_seconds]: invalid value $uptime');
  }

  final version = await _httpGetJson(Uri.parse('$base/api/v1/version'));
  final expectedMigrations = List.generate(14, (i) => i + 1).join(',');
  final supported = (version['supported_migrations'] as List).join(',');
  final applied = (version['applied_migrations'] as List).join(',');
  await _expectEqual(supported, expectedMigrations, '/api/v1/version supported_migrations');
  await _expectEqual(applied, expectedMigrations, '/api/v1/version applied_migrations');
  await _expectEqual(version['database'], 'connected', '/api/v1/version database');

  await _httpGetExpectStatus(Uri.parse('$base/docs/openapi.yaml'), 200);
  await _httpGetExpectStatus(Uri.parse('$base/api/v1/workspaces'), 401);

  // WebSocket contract 1: invalid query token must return UNAUTHORIZED and close 4001.
  final wsInvalid = await WebSocket.connect(
    '$wsBase/api/v1/sync/ws?token=invalid_smoke_token',
  ).timeout(const Duration(seconds: 5));
  final invalidEvents = await wsInvalid
      .timeout(const Duration(seconds: 5))
      .toList();
  if (invalidEvents.isEmpty) {
    throw StateError('FAIL [ws invalid token]: expected UNAUTHORIZED frame before close');
  }
  final invalidFirstMsg = jsonDecode(invalidEvents.first as String) as Map<String, dynamic>;
  await _expectEqual(invalidFirstMsg['type'], 'error', 'ws invalid token type');
  await _expectEqual(invalidFirstMsg['code'], 'UNAUTHORIZED', 'ws invalid token code');
  await _expectEqual(wsInvalid.closeCode, 4001, 'ws invalid token close code');

  // WebSocket contract 2: unauthenticated subscribe message must return UNAUTHORIZED.
  final wsAnon = await WebSocket.connect(
    '$wsBase/api/v1/sync/ws',
  ).timeout(const Duration(seconds: 5));
  wsAnon.add(jsonEncode({
    'type': 'subscribe',
    'workspace_id': '00000000-0000-0000-0000-000000000000',
  }));
  final anonFirstMsg = jsonDecode((await wsAnon.first.timeout(const Duration(seconds: 5))) as String)
      as Map<String, dynamic>;
  await _expectEqual(anonFirstMsg['type'], 'error', 'ws anon subscribe type');
  await _expectEqual(anonFirstMsg['code'], 'UNAUTHORIZED', 'ws anon subscribe code');
  await wsAnon.close().catchError((_) {});

  // Verify the backend container established TLS connection(s) to PostgreSQL.
  final pgPort = int.parse(Platform.environment['SMOKE_PG_PORT']!);
  final pgPassword = Platform.environment['SMOKE_DB_PASSWORD']!;
  final caCertPath = Platform.environment['SMOKE_CA_CERT']!;
  final secCtx = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificates(caCertPath);
  final conn = await Connection.open(
    Endpoint(
      host: '127.0.0.1',
      port: pgPort,
      database: 'udharbook',
      username: 'postgres',
      password: pgPassword,
    ),
    settings: ConnectionSettings(
      sslMode: SslMode.verifyFull,
      securityContext: secCtx,
    ),
  );
  try {
    final rows = await conn.execute('''
      SELECT count(*)::int
      FROM pg_stat_ssl s
      JOIN pg_stat_activity a ON a.pid = s.pid
      WHERE a.datname = 'udharbook'
        AND a.pid <> pg_backend_pid()
        AND s.ssl = true
    ''');
    final activeTlsCount = rows.first[0] as int;
    if (activeTlsCount < 1) {
      throw StateError(
        'FAIL [pg_stat_ssl]: expected >= 1 active TLS connection from server container, got $activeTlsCount',
      );
    }
    print('PASS: /health, /api/v1/version (1..14), /docs/openapi.yaml, 401 guard, WS auth contract, and active PG verifyFull TLS ($activeTlsCount conn).');
  } finally {
    await conn.close();
  }
}

Future<void> main(List<String> args) async {
  switch (args.first) {
    case 'migrate':
      await _runMigrations();
      break;
    case 'verify':
      await _verifyRuntimeEndpoints();
      break;
    default:
      throw ArgumentError('Unknown mode: ${args.first}');
  }
}
EOF

echo "[4/8] Applying migrations 001-014 over SslMode.verifyFull and checking idempotency..."
(
    cd "${SERVER_DIR}"
    SMOKE_PG_PORT="${PG_HOST_PORT}" \
    SMOKE_DB_PASSWORD="${DB_PASSWORD}" \
    SMOKE_CA_CERT="${TMP_DIR}/ca.crt" \
    dart run "${TMP_DART}" migrate
)

echo "[4b/8] Verifying SslMode.verifyFull rejects untrusted CA certificate..."
UNTRUSTED_LOG="${TMP_DIR}/untrusted_ca.log"
set +e
docker run --rm --network "${NET_NAME}" \
    -v "${TMP_DIR}/untrusted_ca.crt:/certs/ca.crt:ro" \
    -e ENVIRONMENT=production \
    -e HOST=0.0.0.0 \
    -e PORT=8080 \
    -e DB_HOST="${PG_CONTAINER}" \
    -e DB_PORT=5432 \
    -e DB_NAME=udharbook \
    -e DB_USER=udharbook_app \
    -e DB_PASSWORD="${APP_DB_PASSWORD}" \
    -e DB_SSL=true \
    -e DB_CA_CERT=/certs/ca.crt \
    -e APP_DB_USER=udharbook_app \
    -e APP_DB_PASSWORD="${APP_DB_PASSWORD}" \
    -e JWT_SECRET="${JWT_SECRET}" \
    -e REFRESH_SECRET="${REFRESH_SECRET}" \
    -e FIREBASE_PROJECT_ID="${FIREBASE_PROJECT_ID}" \
    -e ENABLE_MOCK_AUTH=false \
    "${SERVER_IMAGE}" > "${UNTRUSTED_LOG}" 2>&1
UNTRUSTED_EXIT=$?
set -e
if [ "${UNTRUSTED_EXIT}" -eq 0 ]; then
    echo "FAIL: Server exited 0 despite untrusted CA certificate under SslMode.verifyFull."
    exit 1
fi
assert_no_secret_leak "${UNTRUSTED_LOG}" "untrusted-ca"
echo "PASS: Untrusted CA certificate rejected cleanly (exit ${UNTRUSTED_EXIT})."

echo "[4c/8] Verifying SslMode.verifyFull rejects wrong server hostname..."
WRONG_HOST_ALIAS="wrong-pg-host-${RUN_ID}"
docker network disconnect "${NET_NAME}" "${PG_CONTAINER}" > /dev/null
docker network connect --alias "${PG_CONTAINER}" --alias "${WRONG_HOST_ALIAS}" "${NET_NAME}" "${PG_CONTAINER}" > /dev/null
WRONG_HOST_LOG="${TMP_DIR}/wrong_host.log"
set +e
docker run --rm --network "${NET_NAME}" \
    -v "${TMP_DIR}/ca.crt:/certs/ca.crt:ro" \
    -e ENVIRONMENT=production \
    -e HOST=0.0.0.0 \
    -e PORT=8080 \
    -e DB_HOST="${WRONG_HOST_ALIAS}" \
    -e DB_PORT=5432 \
    -e DB_NAME=udharbook \
    -e DB_USER=udharbook_app \
    -e DB_PASSWORD="${APP_DB_PASSWORD}" \
    -e DB_SSL=true \
    -e DB_CA_CERT=/certs/ca.crt \
    -e APP_DB_USER=udharbook_app \
    -e APP_DB_PASSWORD="${APP_DB_PASSWORD}" \
    -e JWT_SECRET="${JWT_SECRET}" \
    -e REFRESH_SECRET="${REFRESH_SECRET}" \
    -e FIREBASE_PROJECT_ID="${FIREBASE_PROJECT_ID}" \
    -e ENABLE_MOCK_AUTH=false \
    "${SERVER_IMAGE}" > "${WRONG_HOST_LOG}" 2>&1
WRONG_HOST_EXIT=$?
set -e
if [ "${WRONG_HOST_EXIT}" -eq 0 ]; then
    echo "FAIL: Server exited 0 despite hostname mismatch under SslMode.verifyFull."
    exit 1
fi
assert_no_secret_leak "${WRONG_HOST_LOG}" "wrong-host"
echo "PASS: Hostname mismatch rejected cleanly (exit ${WRONG_HOST_EXIT})."

echo "[5/8] Starting production server container (${SERVER_IMAGE}) with ENVIRONMENT=production, DB_SSL=true (verifyFull), and udharbook_app..."
docker run -d \
    --name "${SERVER_CONTAINER}" \
    --network "${NET_NAME}" \
    -v "${TMP_DIR}/ca.crt:/certs/ca.crt:ro" \
    -p "127.0.0.1::8080" \
    -e ENVIRONMENT=production \
    -e HOST=0.0.0.0 \
    -e PORT=8080 \
    -e DB_HOST="${PG_CONTAINER}" \
    -e DB_PORT=5432 \
    -e DB_NAME=udharbook \
    -e DB_USER=udharbook_app \
    -e DB_PASSWORD="${APP_DB_PASSWORD}" \
    -e DB_SSL=true \
    -e DB_CA_CERT=/certs/ca.crt \
    -e APP_DB_USER=udharbook_app \
    -e APP_DB_PASSWORD="${APP_DB_PASSWORD}" \
    -e JWT_SECRET="${JWT_SECRET}" \
    -e REFRESH_SECRET="${REFRESH_SECRET}" \
    -e FIREBASE_PROJECT_ID="${FIREBASE_PROJECT_ID}" \
    -e ENABLE_MOCK_AUTH=false \
    "${SERVER_IMAGE}" > /dev/null

SERVER_HOST_PORT="$(docker port "${SERVER_CONTAINER}" 8080/tcp | head -n 1 | awk -F: '{print $NF}')"
if [ -z "${SERVER_HOST_PORT}" ]; then
    echo "FAIL: Could not determine mapped host port for server container."
    exit 1
fi

wait_for_health() {
    local port="$1"
    for i in $(seq 1 40); do
        if curl -sf "http://127.0.0.1:${port}/health" > /dev/null 2>&1; then
            return 0
        fi
        sleep 0.25
    done
    echo "FAIL: Server container failed to answer /health on port ${port}."
    docker logs "${SERVER_CONTAINER}" || true
    exit 1
}

wait_for_health "${SERVER_HOST_PORT}"

echo "[6/8] Verifying live HTTP routes, migrations 1-14, protected-route 401, WebSocket auth, and PG verifyFull TLS..."
(
    cd "${SERVER_DIR}"
    SMOKE_BASE_URL="http://127.0.0.1:${SERVER_HOST_PORT}" \
    SMOKE_PG_PORT="${PG_HOST_PORT}" \
    SMOKE_DB_PASSWORD="${DB_PASSWORD}" \
    SMOKE_CA_CERT="${TMP_DIR}/ca.crt" \
    dart run "${TMP_DART}" verify
)

echo "[7/8] Verifying bounded graceful SIGTERM shutdown..."
STOP_START=$(date +%s)
docker stop --time=10 "${SERVER_CONTAINER}" > /dev/null
STOP_END=$(date +%s)
STOP_ELAPSED=$((STOP_END - STOP_START))
STOP_EXIT_CODE="$(docker inspect --format '{{.State.ExitCode}}' "${SERVER_CONTAINER}")"
if [ "${STOP_EXIT_CODE}" -ne 0 ]; then
    echo "FAIL: Server did not exit cleanly on SIGTERM (exit code: ${STOP_EXIT_CODE})."
    docker logs "${SERVER_CONTAINER}" || true
    exit 1
fi
SRV_LOG_FILE="${TMP_DIR}/server.log"
docker logs "${SERVER_CONTAINER}" > "${SRV_LOG_FILE}" 2>&1
if ! grep -Fq "Server listening on http://0.0.0.0:8080" "${SRV_LOG_FILE}"; then
    echo "FAIL: Server logs missing expected bind address http://0.0.0.0:8080."
    cat "${SRV_LOG_FILE}"
    exit 1
fi
if ! grep -Fq "Shutting down UdharBook server" "${SRV_LOG_FILE}"; then
    echo "FAIL: Server logs missing graceful shutdown message."
    cat "${SRV_LOG_FILE}"
    exit 1
fi
assert_no_secret_leak "${SRV_LOG_FILE}" "server-pre-restart"
echo "PASS: Graceful SIGTERM shutdown completed in ${STOP_ELAPSED}s with exit code 0."

echo "[8/8] Verifying restart idempotency against the same migrated database..."
docker start "${SERVER_CONTAINER}" > /dev/null
RESTART_PORT="$(docker port "${SERVER_CONTAINER}" 8080/tcp | head -n 1 | awk -F: '{print $NF}')"
wait_for_health "${RESTART_PORT}"
(
    cd "${SERVER_DIR}"
    SMOKE_BASE_URL="http://127.0.0.1:${RESTART_PORT}" \
    SMOKE_PG_PORT="${PG_HOST_PORT}" \
    SMOKE_DB_PASSWORD="${DB_PASSWORD}" \
    SMOKE_CA_CERT="${TMP_DIR}/ca.crt" \
    dart run "${TMP_DART}" verify
)
docker logs "${SERVER_CONTAINER}" > "${TMP_DIR}/server_restart.log" 2>&1
assert_no_secret_leak "${TMP_DIR}/server_restart.log" "server-post-restart"

echo "========================================================"
echo "SUCCESS: Production Docker container smoke test PASSED."
echo "Verified SslMode.verifyFull (CA trust + hostname check) with udharbook_app."
echo "========================================================"
