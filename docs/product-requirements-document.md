# Product Requirements Document (PRD)

## Product Name
Udhar Book

## Version
1.0 MVP

## Date
2026-10-15

## Document Status
Draft — Phase 1

---

## 1. Executive Summary

Udhar Book is an AI-powered personal finance and debt management application designed for the Pakistani market. It enables users to manage financial records — debts, shared expenses, rent, invoices, and daily transactions — using natural language instead of manual form entry.

The core differentiator is the **natural-language-first interaction model**: users describe financial situations in plain English (and later Urdu/Roman Urdu), and the system extracts structured data, asks only for missing information through compact interactive controls, performs deterministic calculations, and saves records only after user confirmation.

## 2. Problem Statement

People in Pakistan frequently manage informal financial records — money lent to friends, shared household expenses, tenant rent, freelance invoices, shopkeeper credit. These records are maintained in notebooks, WhatsApp messages, spreadsheets, and memory.

**Problems with current approaches:**
- Records are scattered, incomplete, and disputable
- Calculating "who owes whom" after group expenses is tedious and error-prone
- Partial payments (e.g., tenant pays part of rent) are hard to track
- No easy way to generate polite payment reminders
- Existing finance apps require too many form fields for simple scenarios
- Cultural reluctance to use formal accounting tools for informal transactions

## 3. Product Goals

| # | Goal | Metric |
|---|------|--------|
| G1 | Reduce time to record a financial transaction | < 30 seconds for common scenarios |
| G2 | Accurate expense splitting | 100% mathematical correctness in all calculations |
| G3 | Clear financial visibility | User can answer "who owes me?" within 5 seconds |
| G4 | Contextual clarification | Average < 2 follow-up questions per transaction |
| G5 | User trust | No silent data fabrication; confirmation before saves |

## 4. Target Users

See `docs/user-personas.md` for detailed personas.

| Segment | Primary Need |
|---------|-------------|
| Roommates/Students | Split shared expenses fairly |
| Landlords | Track tenant rent and partial payments |
| Freelancers | Manage client invoices and follow up on payments |
| Shopkeepers | Digital ledger for credit sales |
| Individuals | Track personal debts, loans, and daily expenses |
| Trip organizers | Quick group expense settlement |

## 5. Core Value Proposition

**"Tell Udhar Book what happened. It understands, asks what's missing, does the math, and saves it when you say so."**

## 6. Feature Summary

### 6.1 Natural Language Financial Input
- Parse English financial statements
- Extract: amount, people, type, date, payment method, split method
- Handle variations in how amounts are expressed (5k, 5,000, five thousand)
- Support multiple transaction types from a single input

### 6.2 Contextual Interactive Clarification
- Detect missing or ambiguous information
- Display inline contextual forms (not generic full-page forms)
- Support: numeric input, person selection, option selection, date selection
- Accept simple answers (a number, a tap, a selection)
- Preserve conversation context across clarification steps
- Allow corrections without restarting

### 6.3 Financial Calculation Engine
- Equal, unequal, and percentage-based expense splitting
- Settlement optimization (minimize transfers)
- Partial payment tracking
- Outstanding balance computation
- Net balance calculation across all transactions
- Integer-based arithmetic (paisa) to prevent rounding errors
- All calculations deterministic and independently testable

### 6.4 Transaction Management
- Create, view, edit transactions
- Transaction types: income, expense, debt, repayment, transfer, shared expense, rent, invoice
- Payment methods: cash, bank transfer, card, mobile wallet, other
- Search and filter by date, type, person, workspace, amount
- Transaction detail view
- Correction workflow with confirmation

### 6.5 People Management
- Add and manage financial contacts
- View per-person: money owed, money owing, net balance, history
- Quick actions: record payment, record debt, view history
- People shared across workspaces where appropriate

### 6.6 Workspace System
- Personal Finance, Shared Household, Rental Property, Freelancer, Small Business
- Each workspace has its own people, transactions, and summaries
- Shared financial core with specialized workspace features
- Workspace templates for quick setup

### 6.7 Dashboard
- Total receivables and payables
- Income and expense summaries
- Upcoming and overdue payments
- Recent transactions
- Quick actions grid
- Prominent AI input area

### 6.8 Reports
- Monthly income/expense summary
- Outstanding receivables/payables
- Debt summary
- Category breakdowns
- Payment history

### 6.9 Reminders & Notifications
- In-app notification system
- Reminder generation for upcoming/overdue payments
- Professional reminder message generation (copy/share)
- User-configurable reminder settings

## 7. Non-Functional Requirements

See `docs/nonfunctional-requirements.md` for detailed specifications.

| Category | Requirement |
|----------|------------|
| Performance | < 3s initial load, < 500ms NLP parsing, < 100ms calculations |
| Responsiveness | Mobile-first, functional on 360px–1920px+ |
| Accessibility | Proper contrast, focus indicators, screen reader labels |
| Data Integrity | Integer arithmetic for money, confirmation before save |
| Security | Local data isolation, no credential storage, input validation |
| Reliability | Graceful error handling, offline capability, draft preservation |

## 8. Success Criteria for MVP

See `docs/mvp-scope.md` for detailed acceptance criteria.

The MVP is successful when all 7 critical user flows work end-to-end, financial calculations are tested and correct, and the application provides a premium, trustworthy user experience on both mobile and desktop browsers.

## 9. Risks

See `docs/risks-and-dependencies.md` for detailed risk register.

| Risk | Severity | Mitigation |
|------|----------|------------|
| Rule-based NLP too limited | Medium | Design for LLM fallback; cover 80% cases |
| Hive storage limitations | Low | Sufficient for personal use; PostgreSQL ready |
| Browser compatibility issues | Low | Primary target Chrome; graceful degradation |
| Scope creep | High | Strict MVP definition; backlog management |
