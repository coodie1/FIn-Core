#!/usr/bin/env bash
set -euo pipefail

echo "========================================================"
echo "UdharBook — Automated PostgreSQL 16 Integration Runner"
echo "========================================================"

# Check if Docker is available
if ! command -v docker &> /dev/null; then
    echo "ERROR: Docker is not installed or not in PATH."
    if [ "${CI:-false}" = "true" ] || [ "${STRICT_RLS:-false}" = "true" ]; then
        echo "FATAL: Docker is required in CI/Strict mode. Exiting with failure to prevent treating skipped tests as passed."
        exit 1
    fi
    echo "Running dart test directly (will report BLOCKED if daemon offline)..."
    cd server && dart test test/postgres_rls_integration_test.dart test/postgres_sync_integration_test.dart
    exit 0
fi

CONTAINER_NAME="udharbook_test_pg_$(date +%s)"
POSTGRES_IMAGE="${POSTGRES_IMAGE:-postgres:16-alpine@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857}"

echo "[1/4] Spawning disposable PostgreSQL 16 container: ${CONTAINER_NAME} (${POSTGRES_IMAGE})..."
docker run --name "${CONTAINER_NAME}" \
    -e POSTGRES_PASSWORD=postgres \
    -e POSTGRES_DB=udharbook \
    -p 5432:5432 \
    -d "${POSTGRES_IMAGE}"

# Trap to guarantee container teardown
cleanup() {
    echo "[4/4] Tearing down disposable container: ${CONTAINER_NAME}..."
    docker rm -f "${CONTAINER_NAME}" > /dev/null 2>&1 || true
}
trap cleanup EXIT

echo "[2/4] Waiting for PostgreSQL socket readiness..."
until docker exec "${CONTAINER_NAME}" pg_isready -U postgres > /dev/null 2>&1; do
    sleep 0.5
done
echo "PostgreSQL 16 is ready."

# Provision unprivileged runtime role udharbook_app for Row-Level Security enforcement
docker exec "${CONTAINER_NAME}" psql -U postgres -d udharbook -c "
DO \$\$ BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        CREATE ROLE udharbook_app WITH LOGIN PASSWORD 'udharbook_app_pw'
            NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
        GRANT CONNECT ON DATABASE udharbook TO udharbook_app;
    END IF;
END \$\$;
" > /dev/null 2>&1 || true

echo "[3/4] Running live RLS, migration, financial atomicity, and sync persistence test suite in strict mode..."
cd server
STRICT_RLS=true dart test -j 1 test/postgres_rls_integration_test.dart test/postgres_sync_integration_test.dart

echo "SUCCESS: PostgreSQL 16 integration suite completed with 100% live database validation."
