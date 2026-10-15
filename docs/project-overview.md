# Udhar Book — Project Overview

## Product Vision

Udhar Book is an AI-powered personal finance, debt, and expense management application designed for the Pakistani market. It enables users to manage complicated financial records — debts, shared expenses, rent, invoices, loans, and daily transactions — using ordinary natural language instead of manually filling out lengthy forms.

## Core Value Proposition

**"Describe your financial situation in plain language. Udhar Book understands, asks only what's missing, calculates accurately, and lets you confirm before saving."**

## Target Users

- Individuals tracking personal finances and debts
- Roommates and housemates splitting shared expenses
- Landlords managing rental properties and tenants
- Freelancers and professionals tracking client invoices
- Small business owners and shopkeepers maintaining ledgers
- Anyone who lends or borrows money informally

## Primary Currency

Pakistani Rupees (PKR / Rs), with architecture supporting future multi-currency.

## Platform Strategy

- **Primary**: Flutter Web (mobile-first, responsive)
- **Future**: Flutter mobile (Android/iOS) using the same codebase
- **Backend**: Dart-based services initially; architected for future Spring Boot extraction

## Key Differentiators

1. **Natural-language-first interaction** — no form-filling for common scenarios
2. **Contextual interactive clarification** — compact inline forms for missing info only
3. **Deterministic financial calculations** — AI extracts, math engine validates
4. **Workspace-based organization** — one app for personal, household, rental, freelance, and business use cases
5. **Pakistani financial context** — PKR, cash/JazzCash/bank, informal lending culture

## Technology Stack

| Layer | Technology | Rationale |
|-------|-----------|-----------|
| Framework | Flutter 3.47.4 (Web) | Mobile-first, single codebase, Dart for UI + business logic |
| Language | Dart 3.13.3 | Strong typing, null safety, testable |
| NLP (Phase 1) | Rule-based Dart engine | Offline, deterministic, testable, no API keys |
| NLP (Future) | LLM API (Gemini/OpenAI) | Plug-in architecture for enhanced understanding |
| Local Storage | Hive / SharedPreferences | Fast, lightweight, no server dependency |
| Future Backend | Spring Boot (Java) | When server-side persistence is needed |
| Future Database | PostgreSQL | Relational integrity for financial data |

## Project Governance

This project follows a structured SDLC with defined phases, deliverables, acceptance criteria, and verification at each stage. No phase is considered complete until its exit criteria are met.

## Repository Structure (Planned)

```
udharbook/
├── lib/                    # Flutter application source
│   ├── core/               # Design system, theme, constants, utils
│   ├── models/             # Data models
│   ├── services/           # Business logic, calculations, NLP
│   ├── providers/          # State management
│   ├── screens/            # Page-level widgets
│   ├── widgets/            # Reusable UI components
│   └── main.dart           # Entry point
├── test/                   # Unit, widget, and integration tests
├── web/                    # Web-specific assets
├── docs/                   # Project documentation
├── assets/                 # Images, fonts, icons
└── pubspec.yaml            # Dependencies
```

## Document History

| Date | Author | Change |
|------|--------|--------|
| 2026-10-15 | System | Initial creation during Phase 0 |
