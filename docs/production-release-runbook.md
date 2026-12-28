# UdharBook v1.0 — Production Release Runbook

> **Scope:** Release engineering steps for deploying UdharBook v1.0 (`0.1.0+1`) on the single-instance topology documented in [deployment_topology.md](deployment_topology.md). Backup/DR policy and drills live in [disaster_recovery_runbook.md](disaster_recovery_runbook.md).

---

## 1. Firebase Setup (Owner Action Required)

- **Android `applicationId`:** `app.udharbook.client` (`android/app/build.gradle.kts`).
- **Auth providers implemented in client:** **Email/Password** (`firebase_auth`), email verification resend, and password reset. **Google Sign-In is NOT implemented.** Server supports verified **phone** claims (`FirebaseVerifier`), though phone sign-in UI is not wired in the client.
- **Required Firebase Console actions:**
  1. Create or select the production Firebase project (`<FIREBASE_PROJECT_ID>`).
  2. Enable **Email/Password** under *Authentication → Sign-in method*.
     - **Important:** Email/Password works independently of Google Sign-In and Phone Auth, and does **not** require an upload keystore or SHA fingerprints for basic sign-in/registration testing.
  3. Register Android app `app.udharbook.client`. When configuring SHA fingerprints (required for Google Sign-In, Phone Auth / Play Integrity, App Check, or Dynamic Links):
     - **Debug SHA-1/SHA-256:** local debug keystore (dev/emulator only).
     - **Upload SHA-1/SHA-256:** your local upload keystore (`udharbook-upload.jks`, used to sign the `.aab` uploaded to Play Console).
     - **Play App Signing SHA-1/SHA-256:** Google-managed signing key from *Play Console → Setup → App integrity → App signing* (this is the key installed on end-user devices from Google Play — must be registered in Firebase for features that verify app signatures!).
  4. Download `google-services.json` → place locally at `android/app/google-services.json` (**gitignored**; Gradle applies `com.google.gms.google-services` automatically when present). Alternatively pass all `--dart-define=FIREBASE_*` keys at build time:
     - `FIREBASE_API_KEY`
     - `FIREBASE_APP_ID`
     - `FIREBASE_MESSAGING_SENDER_ID`
     - `FIREBASE_PROJECT_ID` (must match backend `FIREBASE_PROJECT_ID` verbatim)
     - Optional: `FIREBASE_AUTH_DOMAIN`, `FIREBASE_STORAGE_BUCKET`, `FIREBASE_IOS_BUNDLE_ID`
  5. For Web/Email links, add your production domain(s) under *Authentication → Settings → Authorized domains*.

---

## 2. PostgreSQL 16 Provisioning & Migrations (`001`–`013`)

Use PostgreSQL **16** with SSL enabled (`DB_SSL=true`).
> **TLS verification caveat:** `DbService.initialize()` (`server/lib/db/db_service.dart`) currently configures `package:postgres` with `SslMode.require` when `DB_SSL=true`. This encrypts transport over TLS, **but does not verify the server certificate chain or hostname** (unlike `SslMode.verifyFull`). Protect DB access with private networking/firewalling as defense in depth, and treat upgrading to `SslMode.verifyFull` (with a CA certificate bundle inside the runtime image) as a follow-up hardening item.

Two roles are required:
- **Migration/pool owner (`DB_USER`):** owns schema objects and runs migrations (`pgcrypto` and `uuid-ossp` extensions required).
- **Restricted runtime role (`APP_DB_USER`, default `udharbook_app`):** `NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS`.

```sql
-- Run as PostgreSQL admin against target database <DB_NAME>:
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

CREATE ROLE udharbook_app WITH LOGIN PASSWORD '<APP_DB_PASSWORD>'
    NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
GRANT CONNECT ON DATABASE "<DB_NAME>" TO udharbook_app;
GRANT ALL ON SCHEMA public TO "<DB_USER>";
```

Apply migrations strictly in order **`001` through `013`** from `server/lib/db/migrations/` as `<DB_USER>` via **`MigrationRunner().runPending(conn)`** (there is no standalone `bin/migrate.dart` CLI script).
- **Important (`schema_migrations` consistency):** Never execute raw `.sql` migration files manually without inserting the corresponding row into `schema_migrations` inside the **same transaction**. Manually applied SQL leaves `/api/v1/version` (`applied_migrations`) out of sync and causes subsequent `MigrationRunner().runPending(conn)` runs to re-apply migrations.
- `001_core_identity.sql` → `013_role_rls_users_isolation_and_sync_state.sql`.
- Migration `013` introduces `public.workspace_sync_state`, so `set_server_version()` works under managed-PostgreSQL `NOSUPERUSER NOBYPASSRLS` migration owners without updating `FORCE RLS public.workspaces`.

Post-migration checks:
```sql
SELECT version, name FROM schema_migrations ORDER BY version;
SELECT rolname, rolsuper, rolbypassrls FROM pg_roles WHERE rolname = 'udharbook_app';
```
Confirm `rolsuper = false` and `rolbypassrls = false`, and `schema_migrations` lists versions `1`–`13`.

---

## 3. Backend Docker Build & Single-Instance Deployment

Build **from repository root** (copies `docs/openapi.yaml` and `server/lib/db/migrations/`):
```bash
docker build -f server/Dockerfile -t udharbook-server:1.0.0 .
```
The Dockerfile is pinned to `FROM dart:3.13.3 AS build` with `RUN dart pub get --enforce-lockfile`.

Configure **all mandatory variables** listed in [../server/.env.example](../server/.env.example) via your host's secret manager (`ENVIRONMENT=production`, `DB_SSL=true`, `ENABLE_MOCK_AUTH=false`, distinct 32+ char `JWT_SECRET` & `REFRESH_SECRET`, non-default `DB_PASSWORD`, `APP_DB_PASSWORD`, `FIREBASE_PROJECT_ID`, explicit `TRUSTED_PROXIES`, optional `CORS_ALLOWED_ORIGINS`).

**Deploy as a single authoritative instance (`maxScale = 1`)** until distributed rate limiting / WebSocket pub-sub are introduced (see [deployment_topology.md](deployment_topology.md)).
> **Cloud Run / serverless overlap caveat:** On platforms like Google Cloud Run, `--max-instances 1` is **not an absolute process-exclusivity guarantee** — instances can briefly overlap during revision rollouts/deployments or sharp traffic spikes (per-revision limit). During any overlap, in-memory rate-limit counters split, WebSocket broadcasts can miss clients connected to the other instance, and total DB connections temporarily double (plan `max_connections` accordingly, since each process opens up to `15` pooled connections). Prefer a single-container VM / container host with controlled restarts if strict single-process exclusivity is required.

### Post-Deploy Verification
- `GET https://<api-host>/health` → HTTP `200`, `status: "healthy"`, `database: "connected"`, positive `uptime_seconds` (returns `503 unhealthy` in production if DB disconnects).
- `GET https://<api-host>/api/v1/version` → HTTP `200`, `supported_migrations` and `applied_migrations` both contain `1`–`13`.
- WebSocket upgrade on `wss://<api-host>/api/v1/sync/ws` succeeds with valid JWT and rejects invalid tokens.
- Graceful shutdown: `SIGTERM` (non-Windows) / `SIGINT` closes HTTP, WebSockets, sync stream, and DB pool within bounded timeout.

---

## 4. Android Signing & Release Build (Windows PowerShell)

Locally detected toolchain:
- Android SDK: `C:\Users\Umair\AppData\Local\Android\sdk` (SDK `36.0.0`)
- `keytool.exe`: `C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe`

```powershell
$keytool = "C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe"
$apksigner = "C:\Users\Umair\AppData\Local\Android\sdk\build-tools\36.0.0\apksigner.bat"
$adb = "C:\Users\Umair\AppData\Local\Android\sdk\platform-tools\adb.exe"

# 1. ONLY if no existing upload keystore must be preserved (store outside repo!):
& $keytool -genkey -v -keystore "$HOME\.secrets\udharbook-upload.jks" `
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload

# 2. Print SHA-1 and SHA-256 fingerprints for Firebase Console:
& $keytool -list -v -keystore "$HOME\.secrets\udharbook-upload.jks" -alias upload

# 3. Supply signing credentials via env vars (or gitignored android/key.properties):
$env:KEYSTORE_PATH = "$HOME\.secrets\udharbook-upload.jks"
$env:KEYSTORE_PASSWORD = "<KEYSTORE_PASSWORD>"
$env:KEY_ALIAS = "upload"
$env:KEY_PASSWORD = "<KEY_PASSWORD>"

# 4. Build signed release APK & AAB (API_BASE_URL must be https:// in release mode):
flutter build apk --release --dart-define=API_BASE_URL=https://<api-host>
flutter build appbundle --release --dart-define=API_BASE_URL=https://<api-host>

# 5. Verify APK signature:
& $apksigner verify --print-certs build\app\outputs\flutter-apk\app-release.apk

# 6. Install on connected test device (do NOT uninstall if keeping existing user data):
& $adb install -r build\app\outputs\flutter-apk\app-release.apk
```

---

## 5. Physical-Device Acceptance Checklist

Before publishing to Google Play:
- [ ] Cold start offline and online without crashes or font errors.
- [ ] Firebase registration, email verification, sign-in, password reset, and backend token exchange.
- [ ] Local transaction creation, edit, shared expense, budget totals, and PDF export survive OS process kill & restart.
- [ ] Ordinary logout preserves encrypted local records; switching to Account B is blocked until deliberate confirmed erase or returning to Account A.
- [ ] Two-device sync, offline edit convergence, and workspace invitation/role/member flows.
- [ ] WhatsApp reminder launch (and clipboard fallback when WhatsApp is absent).

---

## 6. Backup, Restore Drill & Rollback

- Follow [disaster_recovery_runbook.md](disaster_recovery_runbook.md) for automated WAL/snapshot backups and restoring `pg_dump` into an isolated staging database before running migrations.
- **App rollback:** redeploy the previous pinned Docker image digest (`udharbook-server:<prev>`). Because migrations `001`–`013` are additive/forward-only, roll forward on schema fixes rather than dropping tables containing live financial records.
