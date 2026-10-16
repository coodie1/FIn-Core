# Technical Constraints & Architectural Decisions

## Document Overview & Governance

This document establishes the binding technical constraints, architectural boundaries, and delivery standards for **Udhar Book**. It disentangles transient local development environment limitations from permanent architectural decisions, enforces exact financial modeling rules, strengthens security posture, and establishes two explicit delivery targets.

---

## 1. Delivery Targets & Project Phasing

To prevent presenting temporary prototype capabilities as production-ready features, Udhar Book maintains two distinct, explicit delivery targets:

```mermaid
graph LR
    A[Phase 1 & 2: Architecture & Specs] --> B[Phase 3: Prototype Target]
    B --> C[Phase 4: Multi-User Cloud MVP Target]
    
    subgraph "Target 1: Prototype (Current)"
        B1[Flutter Web Interface]
        B2[Local Hive / IndexedDB]
        B3[Integer Money Value Object]
        B4[Deterministic Rule-Based NLP]
        B5[Local Repository Pattern]
    end
    
    subgraph "Target 2: Multi-User MVP (Targeted)"
        C1[Cross-Platform Web & Mobile]
        C2[Managed PostgreSQL Database]
        C3[Secure Cloud Auth & RBAC]
        C4[Server-Side LLM Proxy]
        C5[Multi-Tenant Workspace Sync]
    end
```

### 1.1 Target 1: Prototype (Current Target in Progress)
* **Goal**: Deliver a functional, interactive, visually compelling Flutter Web application validating core UX, financial calculation correctness, and natural language command parsing.
* **Scope**:
  * Fully responsive Flutter Web UI with high-aesthetic financial dashboards.
  * Local persistence using Hive (IndexedDB) abstracted strictly behind repository interfaces.
  * Realistic sample datasets (users, debts, shared bills, transactions).
  * Exact integer monetary math (`Money` value object in paisa).
  * Hybrid NLP interface with a self-contained, rule-based parsing engine and conversation draft flow.
  * Deterministic test suite verifying financial math and parser accuracy.
* **Explicit Boundary**: The prototype is single-user and client-side only. It does **not** provide cross-device synchronization, cloud data backup, multi-device concurrent editing, or production authentication.

### 1.2 Target 2: Multi-User MVP (Production Cloud Target)
* **Goal**: Deliver a multi-tenant, secure, synchronized personal and small-business financial management platform.
* **Scope**:
  * Managed cloud backend with a relational database (PostgreSQL).
  * Secure authentication (OAuth 2.0 / OIDC / Supabase Auth) and server-side RBAC/ABAC authorization.
  * Real-time multi-user shared workspaces with conflict-free synchronization.
  * Server-side secure API proxy for LLM integration (protecting private API keys and enforcing rate limits).
  * Encrypted storage, audit history, automated backups, and SOC2/GDPR-compliant privacy controls.
  * Native mobile distribution (Android/iOS) built via automated cloud CI/CD pipelines.

---

## 2. Environment Limitations vs. Architectural Decisions

A developer's immediate local machine capabilities must **never** automatically dictate the permanent application architecture. Udhar Book strictly separates what is locally absent from how the system is architected for production.

### 2.1 Capability Resolution Matrix

| Component | Local Development Machine Status | Architectural Decision & Production Resolution |
| :--- | :--- | :--- |
| **Java Runtime** | Unavailable locally (no JDK/JRE installed). | **Architecture**: Backend microservices or serverless functions do not require Java. Production backend will leverage Dart Frog, Go, Node.js, or managed backend-as-a-service (e.g., Supabase / PostgreSQL). Local Dart logic implements domain contracts ready for remote backend consumption. |
| **Relational Database (PostgreSQL)** | Unavailable locally (no local PostgreSQL daemon). | **Architecture**: Prototype uses Hive behind a Repository pattern. Stable entity schemas, domain models, and ULID/UUID keys are structured to map directly to PostgreSQL relational tables upon backend deployment. |
| **Android SDK & Toolchain** | Unavailable locally (no `adb`, Android SDK, or emulator). | **Architecture**: Core application code is 100% portable Flutter. Initial local runtime target is Flutter Web. Mobile APKs/AABs will be compiled via remote CI/CD build environments (e.g., GitHub Actions Ubuntu runners with Android SDK). |
| **macOS & Xcode** | Unavailable locally (running on Windows OS). | **Architecture**: Shared Flutter codebase preserves iOS/macOS compatibility. Apple builds will be built and signed via cloud CI/CD (GitHub Actions macOS runners / Codemagic). |
| **Windows Desktop Build Tools** | Visual Studio C++ build tools not installed. | **Architecture**: Desktop Windows release will be compiled via CI/CD. Local execution targets Chrome/Edge web engines. |
| **Managed Services & APIs** | Internet connection available; cloud providers reachable. | Cloud-managed PostgreSQL, remote auth providers, and serverless LLM gateways can be connected without local server runtime dependencies. |

---

## 3. Platform Strategy: Flutter Web Initial Interface

Flutter Web serves as the primary and most suitable available execution vehicle for the prototype and rapid iteration.

### 3.1 Web-Target Architectural Principles
1. **Platform Independence**: All domain models, financial calculation logic, validation rules, and NLP parsing engines must reside in pure Dart packages with **zero** `dart:html` or `dart:js_interop` dependencies.
2. **Modular UI Layer**: The UI layer communicates strictly with domain abstractions (Blocs/Cubits/Notifiers and Repository interfaces). Switching between web and native runtimes requires no changes to business logic.
3. **Web vs. Native Capability Awareness**:
   * *Storage*: Web utilizes IndexedDB via Hive (subject to browser origin storage eviction rules and origin quotas). Native platforms utilize SQLite/file storage.
   * *Networking*: Web is subject to Browser CORS restrictions; external API requests cannot be made directly unless the target server enables CORS or requests route through a proxy.
   * *File System & Sharing*: Web uses Blob downloads and Web Share API; native uses platform file pickers and OS-level share sheets.
   * *Background Tasks*: Web background processing is constrained to Service Workers and Web Workers; no persistent OS background services.

---

## 4. Storage Architecture, Migration & Multi-User Roadmap

### 4.1 Prototype Storage Strategy (Hive / IndexedDB)
* **Encapsulation**: All persistence operations must be hidden behind abstract Repository interfaces (`ITransactionRepository`, `IPersonRepository`, `IWorkspaceRepository`).
* **Identifiers**: All domain entities must use globally unique identifiers (UUIDv4 or ULID), never local auto-incrementing integer keys, preventing ID collisions during cloud migration.
* **Serialization & Schemas**: Domain models must provide bidirectional JSON/Map serialization with explicit schema versions (`schemaVersion: 1`).
* **Non-Claim Rule**: The documentation and UI must explicitly state that local Hive storage does **not** provide cloud synchronization, automated offsite backups, or multi-user access.

### 4.2 Migration Pathway to Managed PostgreSQL
Before shared workspaces or real multi-user accounts are introduced:
1. **Relational Schema Definition**: The domain model maps directly to normalized PostgreSQL tables with foreign keys, constraints, and audit columns (`created_at`, `updated_at`, `created_by`, `version`).
2. **Data Export/Import Pipeline**: The prototype export is a versioned, unencrypted JSON backup of all local entities. Before production/cloud onboarding, add encryption in transit/at rest appropriate to the chosen account and key-management model; the current browser download must not be described as encrypted.
3. **Backend Evaluation**: Evaluate managed PostgreSQL solutions (e.g., Supabase, Neon, AWS RDS) featuring Row-Level Security (RLS) to enforce tenant isolation at the database layer.

```mermaid
graph TD
    UI[Flutter Web Presentation Layer] --> Repo[Abstract Repository Interface]
    Repo -->|Prototype Implementation| LocalHive[Hive IndexedDB Adapter]
    Repo -->|Production Implementation| CloudAPI[PostgreSQL Client / Cloud API Adapter]
    LocalHive -.->|Schema-Preserving Export| JSONArchive[Versioned JSON Backup - unencrypted prototype]
    JSONArchive -.->|Cloud Ingestion| CloudAPI
```

---

## 5. Hybrid NLP Engine & Secure AI Boundaries

Udhar Book utilizes a **hybrid NLP architecture** combining deterministic parsing with secure cloud LLM capabilities.

```mermaid
sequenceDiagram
    participant User
    participant UI as Flutter Web UI
    participant Parser as Rule-Based Parser (Client)
    participant Proxy as Secure Server-Side Proxy
    participant LLM as External LLM API
    participant Validator as Financial Domain Validator
    participant Store as Repository Store

    User->>UI: Inputs Natural Language Text
    UI->>Parser: Attempt Deterministic Match
    alt Deterministic Match Confident
        Parser-->>UI: Structured Draft Transaction
    else Ambiguous or Complex Query
        UI->>Proxy: Forward Text (Authenticated Session)
        Note over Proxy: Secure Boundary: Private API Key Stored on Server
        Proxy->>LLM: Prompt with Strict JSON Schema
        LLM-->>Proxy: Raw JSON Output
        Proxy-->>UI: Structured Draft Payload
    end
    UI->>Validator: Validate Money, Bounds, Required Fields
    alt Validation Fails or Incomplete
        Validator-->>UI: Request Contextual Clarification
        UI-->>User: "Did you pay Asad or did Asad pay you?"
    else Validation Passes
        UI-->>User: Show Editable Draft Confirmation
        User->>UI: Confirm & Save
        UI->>Store: Commit Transaction
    end
```

### 5.1 Deterministic Rule-Based Engine (Client-Side)
* Implemented in pure Dart with zero external network dependencies.
* Parses common transactional patterns (e.g., *"Gave 5000 to Ali for dinner"*, *"Received 25000 from tenant Ahmed for October rent"*).
* Sub-millisecond execution time, 100% offline functionality, and predictable outcomes.

### 5.2 LLM Integration & Secure Server-Side Boundary
* **Credential Isolation**: Client-side web builds must **never** bundle or expose private LLM API keys (e.g., OpenAI, Anthropic, Gemini).
* **Proxy Architecture**: Any LLM interaction must route through a secure server-side boundary or cloud function that validates client sessions, applies rate limits, and appends private credentials.
* **Structured JSON Schema Enforcement**: AI model responses must be validated against a strict JSON schema before being processed by application logic.
* **Context & Clarification**: When statements are ambiguous (e.g., *"Paid 1200"* without mentioning the payee), the system must maintain conversational context and present targeted clarification chips/questions to the user.
* **Non-Bypassable Financial Validation**: Under no circumstances is an AI output permitted to commit directly to the database. AI generates an uncommitted **Draft Transaction** that must pass all domain invariants and receive user verification.

---

## 6. Exact Monetary Arithmetic & Financial Invariants

Floating-point representations (IEEE 754 `double` in Dart and JavaScript) introduce unacceptable precision errors in financial accounting (e.g., `0.1 + 0.2 = 0.30000000000000004`).

### 6.1 Absolute Monetary Rules
1. **Integer Minor Units**: All monetary values are represented internally as 64-bit signed integers (`int`) denoting the smallest currency unit (paisa for PKR, cents for USD/EUR; $1\text{ PKR} = 100\text{ paisa}$).
2. **Dedicated `Money` Value Object**:
   * All calculations (addition, subtraction, multiplication, division, percentage) must occur exclusively through an immutable `Money` class.
   * Direct arithmetic on raw primitive integers or doubles is prohibited in business logic.
3. **Range Validation & Overflow Prevention**:
   * Maximum transaction amount: $\pm 99,999,999,999$ paisa (Rs 999,999,999.99).
   * Minimum non-zero transaction amount: $1$ paisa (Rs 0.01).
   * Strict bounds checks prevent integer overflow on all operations.
4. **Deterministic Remainder Allocation (Split Calculations)**:
   * When dividing expenses among participants (e.g., split Rs 100 among 3 people = 33.333... paisa), division must allocate exact integer paisas with zero loss.
   * Use the **Largest Remainder Method** (Hare-Niemeyer): calculate whole paisas, determine remainder paisas, and allocate odd paisas deterministically (e.g., Person 1: Rs 33.34, Person 2: Rs 33.33, Person 3: Rs 33.33; Total = Rs 100.00).
5. **Zero-Tolerance Testing**:
   * Unit tests must cover all arithmetic edge cases: fractional splits, negative debt balances, currency formatting, boundary overflows, and round-trip serialization.

---

## 7. Security Architecture & Threat Model

### 7.1 Client-Side Browser Storage Reality
* Local browser storage (IndexedDB/Hive) is **unencrypted by default** and accessible via browser developer inspection tools.
* Web storage is isolated on a per-origin basis (`scheme://domain:port`), but provides zero defense against local unauthorized physical access to an unlocked device or malicious browser extensions with broad permissions.
* The prototype must explicitly document that it does not offer hardware-backed cryptographic storage.

### 7.2 Multi-User Security & Authorization Mandates
Before multi-user cloud capabilities are enabled:
1. **Authentication**: Mandatory secure authentication (PKCE OAuth 2.0 / secure session tokens in HTTP-only, secure, SameSite cookies).
2. **Server-Side Authorization**: Every API request must verify user permissions and workspace membership on the server. Never rely on client-side role checks for data access control.
3. **Workspace Boundary Isolation**: Queries must enforce strict workspace isolation (e.g., `WHERE workspace_id = :active_workspace_id`). Multi-tenant data leakage is a critical severity failure.
4. **Audit History & Immutability**: All financial entries must generate an immutable audit log recording author, timestamp, delta, and prior state. Soft deletions only (`deleted_at`); hard deletes are prohibited on financial transactions.
5. **Secrets Hygiene**: No API secrets, private keys, or credentials stored in repository code, client bundles, or web storage.

---

## 8. Empirical Performance & Compatibility Validation

Performance targets and compatibility claims must be treated as **verifiable, testable requirements**, not passive assumptions.

### 8.1 Empirical Performance Benchmarks

| Metric | Target Specification | Test Condition / Measurement Methodology | Verification Status |
| :--- | :--- | :--- | :--- |
| **Initial Bundle Load** | $< 3.0\text{ s}$ | Chrome DevTools Network throttling (Fast 4G, 1.6 Mbps down, 750 Kbps up, 40ms RTT) | Testable requirement |
| **Route / Tab Transition** | $< 150\text{ ms}$ | Chrome DevTools Performance profile; 60fps frame timing | Testable requirement |
| **Financial Computation Latency** | $< 10\text{ ms}$ | Benchmark: Recalculate balances across 5,000 transactions | Testable requirement |
| **Rule-Based NLP Parse** | $< 25\text{ ms}$ | Benchmark: 100-sentence test corpus evaluated in pure Dart | Testable requirement |
| **Local Database Read (Hive)** | $< 30\text{ ms}$ | IndexedDB fetch of 1,000 transaction records into domain entities | Testable requirement |

### 8.2 Browser Compatibility Matrix

| Browser Engine | Platform | Support Target | Empirical Testing Protocol |
| :--- | :--- | :--- | :--- |
| **Chromium (Chrome 110+)** | Desktop / Windows | **Tier 1 (Primary)** | Automated & manual testing in headless and desktop Chrome |
| **Chromium (Edge 110+)** | Desktop / Windows | **Tier 1 (Primary)** | Manual validation on Windows |
| **Gecko (Firefox 115+ ESR)** | Desktop | **Tier 2 (Supported)** | Layout, canvas rendering, and IndexedDB compatibility test |
| **WebKit (Safari 16+)** | Desktop / macOS | **Tier 2 (Supported)** | Cloud browser testing (BrowserStack / WebKit runner) |
| **Mobile Chrome (Android)** | Mobile | **Tier 1 (Mobile Web)**| Responsive viewport testing (360px - 430px widths), touch targets $\ge 48\text{px}$ |
| **Mobile Safari (iOS 16+)**| Mobile | **Tier 2 (Mobile Web)**| Responsive layout, iOS keyboard behavior, safe area insets |

---

## 9. Software Development Life Cycle (SDLC) Governance

Udhar Book follows a disciplined engineering lifecycle. Every change in environment conditions or project scope triggers a synchronized update across documentation, architectural artifacts, and tests.

```mermaid
graph LR
    S1[1. Discovery & Environment Assessment] --> S2[2. Requirements & Constraints]
    S2 --> S3[3. Architecture & Domain Design]
    S3 --> S4[4. Component Specifications]
    S4 --> S5[5. Incremental Implementation]
    S5 --> S6[6. Automated Testing & Verification]
    S6 --> S7[7. Security & Release Audit]
```

### 9.1 Stage Gate Checklist
1. **Discovery & Assessment**: Document workstation realities, available tools, and runtime limitations (completed in [environment-assessment.md](file:///h:/My%20Projects/Udharbook/docs/environment-assessment.md)).
2. **Requirements & Constraints**: Explicitly separate prototype from MVP requirements; lock financial and security invariants (codified in this document and [product-requirements-document.md](file:///h:/My%20Projects/Udharbook/docs/product-requirements-document.md)).
3. **Architecture & Domain Design**: Define domain models, integer math rules, and repository interfaces prior to writing application code (completed in [system-architecture.md](file:///h:/My%20Projects/Udharbook/docs/system-architecture.md) and [financial-domain-model.md](file:///h:/My%20Projects/Udharbook/docs/financial-domain-model.md)).
4. **Incremental Implementation**: Build modules in dependency order (Core Domain $\rightarrow$ Persistence Abstraction $\rightarrow$ Business Logic $\rightarrow$ UI Components $\rightarrow$ NLP Parser).
5. **Empirical Verification**: Run automated tests for all financial operations, parsing rules, and state transitions; record empirical metrics.
6. **Release-Readiness Review**: Confirm delivery target boundaries (Prototype vs. Multi-User MVP) before finalizing deliverables.
