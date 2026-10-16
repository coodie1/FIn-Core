# Release Readiness Checklist

**Assessment date:** 2026-10-16. Status describes the current Flutter Web prototype, not a cloud service. “Pass” means the acceptance criterion is implemented in the current slice; “Documented Limitation” means it is absent or materially incomplete and must not be represented as delivered.

## Acceptance criteria

| Criterion | Status | Verification / limitation |
|---|---|---|
| AC-101 | Documented Limitation | Draft parsing and confirmation exist, but the complete debt wording/unknown-contact creation and all specified dashboard effects are not implemented as one workflow. |
| AC-102 | Documented Limitation | No complete natural-language personal expense workflow with the specified saved category/summary behavior. |
| AC-103 | Documented Limitation | Manual split supports exact allocation; contribution reconciliation, contextual follow-ups, transfer minimization, and atomic multi-record confirmation are not implemented. |
| AC-104 | Documented Limitation | Partial rent obligation/month tracking and ambiguity clarification are not implemented. |
| AC-105 | Documented Limitation | Credit-sale-specific customer/outstanding workflow is not implemented. |
| AC-201 | Documented Limitation | No persistent multi-turn clarification state that interprets a numeric answer as participant count. |
| AC-202 | Documented Limitation | No remainder-payer follow-up flow. |
| AC-203 | Documented Limitation | Manual split entry is present, but conversational split-method clarification is not. |
| AC-204 | Documented Limitation | Draft fields can be adjusted through available controls; conversational correction comparison and confirmation are absent. |
| AC-205 | Pass | Unconfirmed NLP drafts are not persisted; cancel/clear leaves no transaction record. |
| AC-301 | Pass | Integer paisa allocation uses Largest Remainder Method and conserves totals. |
| AC-302 | Documented Limitation | Contact settle-up is implemented; general multi-party suggested-transfer optimization is not. |
| AC-303 | Documented Limitation | Settlements are recorded, but a general obligation lifecycle with partial-paid status/history is not implemented. |
| AC-304 | Documented Limitation | NLP does not reconcile stated totals against payer contributions with a blocking discrepancy prompt. |
| AC-401 | Documented Limitation | Recent activity is displayed, but the full required status/color-coded transaction history contract is incomplete. |
| AC-402 | Documented Limitation | Combinable type/date/person filters and clear-all are not available. |
| AC-403 | Documented Limitation | Transaction editing and before/after confirmation are not implemented. |
| AC-404 | Pass | New NLP financial records require explicit draft review and confirmation before save. |
| AC-501 | Pass | People/ledger view shows contact balances and transaction history, including settled state. |
| AC-502 | Documented Limitation | Unknown-person draft clarification is available, but inline creation of a new person directly from the conversation is not complete. |
| AC-601 | Documented Limitation | Receivable/payable overview and recent data exist; current-month income and expenses and full adjustment coverage are incomplete. |
| AC-602 | Documented Limitation | Dashboard exposes core navigation/actions, but not all four specified quick actions and their dedicated flows. |
| AC-701 | Documented Limitation | Workspace switching and seeded household data exist; household template defaults/member management are incomplete. |
| AC-702 | Documented Limitation | Rental sample workspace exists; configurable properties, units, tenant assignment, and due dates are absent. |
| AC-703 | Documented Limitation | Freelancer workspace/invoice lifecycle is not implemented. |
| AC-801 | Documented Limitation | Reminder generation, editing, and clipboard workflow are absent. |
| AC-802 | Documented Limitation | Upcoming/overdue obligations list is absent. |
| AC-901 | Documented Limitation | No natural-language query/ranked “who owes most” assistant workflow. |

## Current prototype deliverables

- Flutter Web responsive shell with dashboard, contact ledgers, workspaces, shared expenses, and seeded Pakistani demo data.
- Bounded integer-paisa money model and exact split allocation.
- Offline rule-based NLP drafts (including supported Roman-Urdu/date patterns); optional LLM gateway remains a draft-only proxy interface.
- Contact settle-up ledger flow, Hive-backed browser persistence, and versioned JSON backup export/import.
- Automated unit/integration/benchmark tests and static analysis are release gates; run the commands in the root README on the release checkout.

## Documented limitations and Cloud Multi-User MVP roadmap

Current storage is browser IndexedDB via Hive: local, unencrypted, subject to browser eviction, with no cloud sync, offsite backup, authentication, or multi-user access. JSON backups are also unencrypted. Cross-browser/manual browser QA and the initial-load target miss are recorded in `empirical-performance-report.md`.

Before a cloud MVP: implement authenticated accounts and tenant-scoped authorization; managed database/API and audit/version fields; transactional backup import; encryption/key management; secure reminders and sharing; production monitoring and backup/restore; complete obligations, invoices, search/filter/edit and conversational clarification workflows; then run end-to-end and cross-browser acceptance tests. Do not market this prototype as production-ready financial record storage.

## Release gate

- [x] Scope and prototype security limitations disclosed.
- [x] Acceptance criteria mapped individually above.
- [ ] Human product-owner acceptance of documented limitations for the intended demo audience.
- [ ] Browser smoke test on the target deployment origin; local automated verification alone does not prove hosted behavior.
