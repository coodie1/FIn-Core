# UdharBook — Deployment Topology & Operational Constraints

> **Release Candidate:** UdharBook RC1  
> **Target Status:** Controlled Single-Instance Production Candidate  
> **Classification:** Architectural & Deployment Specification  

---

## 1. Supported Deployment Topology (Release Candidate 1)

UdharBook Cloud API is certified for **Single-Instance Authoritative Container Deployment**.

```mermaid
graph TD
    subgraph Clients["Clients"]
        MobileApp["UdharBook Flutter App (Android / Web)"]
    end

    subgraph Ingress["Ingress & Edge Security"]
        ReverseProxy["Trusted Reverse Proxy (Cloud Run / Nginx / Envoy)"]
    end

    subgraph AuthoritativeContainer["Authoritative Backend (Single Instance: maxScale = 1)"]
        ServerApp["UdharBook Dart Server (Port 8080)"]
        RateLimiter["In-Memory Rate Limiter (Sliding Window)"]
        SyncHub["WebSocket Hub (Local PubSub Registry)"]
    end

    subgraph Persistence["Persistence & Security"]
        PostgresDB[("PostgreSQL 16 (RLS + pgcrypto)")]
        AuditLog[("Immutable Audit Trail")]
    end

    MobileApp -->|"HTTPS / WSS"| ReverseProxy
    ReverseProxy -->|"Forwarded-For + Verified Peer IP"| ServerApp
    ServerApp --> RateLimiter
    ServerApp --> SyncHub
    ServerApp -->|"Parameterized Session SQL"| PostgresDB
    PostgresDB --- AuditLog
```

### 1.1 Architectural Justification & Operational Invariants

1. **Sliding-Window Rate Limiting (`RateLimiter`)**:
   - Maintains client request timestamps in-memory.
   - Accurately enforces path policies (Auth: 10/15m, Push: 60/1m, Pull: 120/1m, Default: 300/1m) without network latency overhead.
   - Evaluates client IP using `resolveClientIp` strictly through verified trusted reverse proxies (`trustedProxies`).
2. **Realtime WebSocket Notification Dispatch (`SyncWebSocketHandler`)**:
   - Manages connected client channels per workspace.
   - Immediately dispatches `workspace_mutation` events with deduplication IDs (`event_id`) to all connected active workspace members.
3. **Database Concurrency & Financial Locks**:
   - PostgreSQL Row-Level Security (`RLS`) isolates workspace tenants at the query layer.
   - Optimistic concurrency control via `client_version` and atomic `runTx` transactions prevents race conditions.

---

## 2. Horizontal Scale-Out Roadmap & Constraints (Phase 9)

Running multiple API instances behind a round-robin load balancer without shared state introduces two specific operational risks:
- **Distributed Rate Limit Drift:** Attackers could spray across $N$ instances, multiplying request quota by $N$.
- **Split-Brain WebSocket Events:** A push sent to Instance A would not notify clients connected to Instance B.

To scale beyond a single container, the following distributed components are scheduled for Phase 9:

| Subsystem | Single-Instance (Current RC1) | Multi-Instance Scale-Out (Phase 9) |
|---|---|---|
| **Rate Limiter** | In-memory sliding window timestamps | Redis sliding-window counter (`ZADD` / `ZREMRANGEBYSCORE`) |
| **WebSocket Events** | Local channel registry | PostgreSQL `LISTEN` / `NOTIFY` or Redis Streams Pub/Sub |
| **Session Stickiness** | Not required | Ingress hash-based affinity on `workspace_id` |
| **Audit Trail** | PostgreSQL `audit_log` (append-only) | PostgreSQL `audit_log` (append-only) |

---

## 3. Recommended Production Run Configuration

### Google Cloud Run Deployment
```bash
gcloud run deploy udharbook-api \
    --image gcr.io/udharbook-prod/api:1.0.0-rc1 \
    --platform managed \
    --region asia-south1 \
    --min-instances 1 \
    --max-instances 1 \
    --memory 1Gi \
    --cpu 1 \
    --set-env-vars ENVIRONMENT=production,HOST=0.0.0.0,DB_HOST=<postgres-host>,DB_PORT=5432,DB_NAME=udharbook_prod,DB_USER=<migration-owner-role>,APP_DB_USER=udharbook_app,DB_SSL=true,ENABLE_MOCK_AUTH=false,FIREBASE_PROJECT_ID=<firebase-project-id>,TRUSTED_PROXIES="127.0.0.1,::1,169.254.8.1",CORS_ALLOWED_ORIGINS="" \
    --set-secrets JWT_SECRET=udhar-jwt-secret:latest,REFRESH_SECRET=udhar-refresh-secret:latest,DB_PASSWORD=udhar-db-password:latest,APP_DB_PASSWORD=udhar-app-db-password:latest
```

> **Operational Warning:** Setting `--max-instances > 1` on RC1 is strictly unsupported until the Phase 9 Redis rate-limiting and pub/sub broker module is integrated.
