# UdharBook — Database Backup & Disaster Recovery Runbook

> **Target Platform:** PostgreSQL 16 on Google Cloud SQL / Self-Hosted Managed Database  
> **Recovery Targets:** RPO $\le$ 15 Minutes (Maximum tolerable data loss) | RTO $\le$ 30 Minutes (Maximum tolerable downtime)  
> **Classification:** Confidential / Operational Engineering Runbook  

---

## 1. Executive Summary & Recovery Objectives

| Metric | Target | Operational Mechanism |
|---|---|---|
| **RPO (Recovery Point Objective)** | $\le$ 15 Minutes | Continuous Write-Ahead Log (WAL) archiving to encrypted GCS bucket + hourly delta snapshots |
| **RTO (Recovery Time Objective)** | $\le$ 30 Minutes | Automated Cloud SQL point-in-time restore or pre-configured standby failover script |
| **Backup Retention** | 30 Days (Hot) / 7 Years (Cold) | Object Lifecycle Management with Object Retention Lock (WORM compliant) |
| **Backup Encryption** | AES-256 (KMS / Customer-Managed) | At rest via Cloud KMS / GPG 4096-bit key pair |
| **Integrity Drills** | Automated Weekly | Disposable instance spawn and automated integrity verification test suite |

---

## 2. Backup Strategy Architecture

```mermaid
flowchart TD
    subgraph PrimaryDB["Primary PostgreSQL Instance"]
        LiveDB[("PostgreSQL 16 Engine")]
        WALBuffer["WAL Archiver (wal_level = replica)"]
    end

    subgraph StorageLayer["Encrypted Cold Storage (GCS / S3)"]
        DailyDumps[("Daily pg_dump / Basebackup (AES-256)")]
        WALArchives[("Archived WAL Segments (16MB chunks)")]
    end

    subgraph DRTarget["Disaster Recovery / Standby Target"]
        RestoreTarget[("Disposable / Standby DB")]
    end

    LiveDB -->|"Nightly 02:00 UTC (pg_dump)"| DailyDumps
    WALBuffer -->|"Continuous archive_command"| WALArchives
    DailyDumps -.->|"Weekly Verification Drill"| RestoreTarget
    WALArchives -.->|"Point-in-Time Roll Forward"| RestoreTarget
```

### 2.1 Backup Tiers

1. **Logical Backups (`pg_dump`)**:
   - Executed daily at 02:00 UTC.
   - Preserves portable SQL schema and data with explicit ownership and RLS definitions.
   - Command:
     ```bash
     pg_dump -h $DB_HOST -U $DB_USER -d $DB_NAME -F c -b -v -f /backups/udharbook_$(date +%Y%m%d_%H%M%S).dump
     ```
2. **Physical Base Backups & Continuous WAL Archiving (`pgBackRest` / `WAL-G`)**:
   - `wal_level = replica`
   - `archive_mode = on`
   - `archive_command = 'wal-g wal-push %p'`
   - Enables point-in-time recovery (PITR) to any second within the retention window.

---

## 3. Point-In-Time Recovery (PITR) Procedure

### Scenario: Accidental Data Truncation or Catastrophic Server Corruption

#### Step 1: Identify Target Timestamp
Determine the exact timestamp immediately preceding the disaster event from the immutable audit log:
```sql
SELECT created_at, table_name, action, changed_by 
FROM audit_log 
ORDER BY created_at DESC 
LIMIT 10;
```
*Example Target Time:* `'2026-10-21 14:15:00 UTC'`

#### Step 2: Provision Recovery Database
Never perform destructive recovery in place on the active production cluster.
1. Spin up a new target container or Cloud SQL replica:
   ```bash
   gcloud sql instances create udharbook-recovery-instance \
       --database-version=POSTGRES_16 \
       --tier=db-custom-4-16384 \
       --region=asia-south1
   ```
2. Or on self-hosted Docker:
   ```bash
   docker run --name udharbook_recovery_db -e POSTGRES_PASSWORD=$SECRET -p 5433:5432 -d postgres:16
   ```

#### Step 3: Execute Base Backup Restoration & WAL Roll-Forward
Configure `postgresql.conf` on the recovery target:
```ini
restore_command = 'wal-g wal-fetch %f %p'
recovery_target_time = '2026-10-21 14:15:00 UTC'
recovery_target_action = 'promote'
```
Start PostgreSQL to replay transactions until the exact recovery timestamp.

#### Step 4: Verify Consistency
Run sanity reconciliation queries:
```sql
-- 1. Verify schema migrations
SELECT version, name, applied_at FROM schema_migrations ORDER BY version;

-- 2. Verify total ledger balance conservation
SELECT 
    COALESCE(SUM(CASE WHEN type IN ('income','debtReceived','repaymentReceived') THEN amount_paisa ELSE -amount_paisa END), 0) AS net_drift_paisa
FROM ledger_transactions 
WHERE NOT is_deleted;

-- 3. Verify audit log integrity
SELECT count(*) FROM audit_log;
```

#### Step 5: Traffic Cutover
1. Update application `DB_HOST` in Cloud Run / Kubernetes ConfigMap:
   ```bash
   kubectl set env deployment/udharbook-api DB_HOST=10.0.0.15
   ```
2. Restart API containers to connect to the verified restored database.

---

## 4. Migration Rollback & Emergency Recovery Runbook

UdharBook tracks all schema mutations in the `schema_migrations` table.

### 4.1 Migration Architecture
- `001_core_schema.sql`: Workspaces, Users, Memberships, Invitations.
- `002_financial_entities.sql`: Persons, Ledger Transactions, Shared Expenses, Settlements.
- `003_rls_policies.sql`: Row-Level Security policies and app context session isolation.
- `004_sync_and_audit.sql`: Server version sequences, audit_log table, triggers.

### 4.2 Migration Rollback Rules
1. **Never drop tables directly in production.** If a migration defect occurs, apply a forward corrective migration (e.g., `005_fix_column.sql`).
2. **Schema Rollback Protocol:**
   - In the event that a migration must be reverted on a staging or recovery instance:
     ```sql
     BEGIN;
     -- Example reverting 004 audit triggers
     DROP TRIGGER IF EXISTS audit_ledger_transactions_trigger ON ledger_transactions;
     DROP FUNCTION IF EXISTS log_audit_trail();
     DELETE FROM schema_migrations WHERE version = 4;
     COMMIT;
     ```

---

## 5. Automated Backup Verification Runbook

Automated verification runs every Sunday at 04:00 UTC via GitHub Actions / Cloud Build:

1. Downloads the latest logical `.dump` file from encrypted cold storage.
2. Spins up an ephemeral container: `postgres:16-alpine`.
3. Runs `pg_restore --schema-only --exit-on-error`.
4. Runs `pg_restore --data-only --exit-on-error`.
5. Executes the UdharBook integration test suite against the restored instance.
6. Emits a Slack / PagerDuty verification alert with backup checksum and restoration latency.
