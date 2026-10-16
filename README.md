# Udhar Book

Udhar Book is a Flutter Web prototype for tracking informal debts, contact ledgers, and shared household expenses in Pakistani rupees.

## Principles

- Store currency as integer paisa (`1 PKR = 100 paisa`) and allocate split remainders exactly.
- Keep parsing deterministic and reviewable: NLP produces an uncommitted draft that a person confirms.
- Keep persistence behind repository interfaces so the local prototype can evolve toward a cloud adapter.
- Treat local records and JSON backups as sensitive: browser IndexedDB and exported backups are currently unencrypted.

## Architecture

```mermaid
flowchart LR
  UI[Flutter presentation] --> Domain[Domain entities and Money]
  UI --> Contracts[Repository contracts]
  Contracts --> Hive[Hive on browser IndexedDB]
  NLP[Rule parser and optional LLM gateway] --> Draft[Uncommitted draft]
  Draft --> UI
  Migration[Versioned JSON backup service] --> Contracts
  UI --> Migration
```

The implementation is organized under `lib/core/domain`, `lib/domain/repositories`, `lib/data`, `lib/features/nlp`, and `lib/presentation`. No screenshots are checked into this repository yet; run the web app to view the current interface.

## Prerequisites

- Flutter 3.x with the Web target enabled (the verified environment is Flutter 3.47.4 / Dart 3.13.3).
- Google Chrome.
- Windows PowerShell for the commands below (`flutter.bat` is expected on PATH).

## Run and verify

```powershell
flutter.bat run -d chrome
flutter.bat test
flutter.bat analyze
flutter.bat build web --release
```

## Feature walkthrough

1. **Smart NLP assistant:** enter a supported English or Roman-Urdu finance phrase. Review the parsed amount, intent, date, and person; resolve any clarification and confirm to save. The rule parser works offline. The LLM gateway is a draft-only interface to an optional server proxy; no private API key belongs in this web client.
2. **Contact ledgers:** open People & Ledgers to review balances and recent activity for each contact.
3. **Settle up:** use the contact action to record a settlement and corresponding repayment ledger transaction; the net contact balance resolves to zero.
4. **Shared expenses:** create a shared bill and enter participants/contributions. Split shares use integer paisa and Largest Remainder allocation.
5. **Workspaces:** switch between Personal, Flatmates, Rental, and other available workspaces; demo data can be reset from the sidebar.
6. **Backup:** use Export Backup to download versioned JSON or Import Backup to merge/restore records. The file is unencrypted and contains financial/contact data; store and share it accordingly.

## Scope and data boundary

This is a single-user prototype. Records are stored locally in browser IndexedDB, with no cloud synchronization, automatic offsite backup, or multi-user access. Browser storage can be cleared or evicted. The release checklist and security audit document the current acceptance gaps and roadmap before any production or cloud deployment.

## Project documentation

- [Acceptance criteria](docs/acceptance-criteria.md)
- [Release readiness checklist](docs/release-readiness-checklist.md)
- [Code review and quality audit](docs/code-review-and-quality-audit.md)
- [Empirical performance report](docs/empirical-performance-report.md)
- [Project status](docs/project-status.md)
