# MVP Scope

## Guiding Principle

The MVP must demonstrate the core product differentiator: **natural-language financial input with contextual clarification and deterministic calculations**. It must be functional, not just a visual prototype.

## In Scope for MVP

### Core Features (Must Have)

| # | Feature | Priority | Persona |
|---|---------|----------|---------|
| F1 | Natural-language financial input (AI Assistant) | P0 | All |
| F2 | Contextual interactive clarification system | P0 | All |
| F3 | Deterministic financial calculation engine | P0 | All |
| F4 | Transaction management (create, view, edit, filter) | P0 | All |
| F5 | People/contact management | P0 | All |
| F6 | Dashboard with financial summaries | P0 | All |
| F7 | Shared expense splitting (equal, unequal, percentage) | P0 | Kamran, Ayesha |
| F8 | Settlement calculation and suggestions | P0 | Kamran, Ayesha |
| F9 | Debt tracking (lend/borrow) | P0 | All |
| F10 | Partial payment recording | P0 | Fatima, Bilal |
| F11 | Workspace system (personal, household, rental, freelance, business) | P1 | All |
| F12 | Conversation context and corrections | P1 | All |
| F13 | In-app notifications and reminders | P1 | All |
| F14 | Transaction search and filtering | P1 | All |
| F15 | Basic reports (income/expense, receivables, payables) | P1 | All |

### Workspace Types for MVP

| Workspace | Core Feature Set | Priority |
|-----------|-----------------|----------|
| Personal Finance | Income, expenses, debts, transfers | P0 |
| Shared Household | Shared expenses, bill splitting, contributions | P0 |
| Rental Property | Properties, tenants, rent tracking, partial payments | P1 |
| Freelancer | Clients, invoices, payment tracking | P1 |
| Small Business | Customer/supplier ledger, credit sales | P2 |

### UI/UX Requirements for MVP

| # | Requirement | Priority |
|---|------------|----------|
| U1 | Dark and light theme | P0 |
| U2 | Bottom navigation (mobile-first) | P0 |
| U3 | Responsive layout (mobile + desktop) | P0 |
| U4 | Reusable design system and component library | P0 |
| U5 | Loading, empty, and error states | P0 |
| U6 | Confirmation dialogs for financial changes | P0 |
| U7 | Toast notifications | P1 |
| U8 | Sidebar navigation for desktop | P1 |

### Data & Persistence for MVP

| # | Requirement | Priority |
|---|------------|----------|
| D1 | Local persistence (Hive) | P0 |
| D2 | Realistic sample/demo data | P0 |
| D3 | Clear separation of sample vs. user data | P0 |
| D4 | Data reset capability | P1 |

---

## Out of Scope for MVP (Deferred)

| Feature | Reason for Deferral |
|---------|-------------------|
| Real bank/wallet integrations | Requires provider agreements, OAuth, compliance |
| CSV import | Post-MVP; interface designed but not implemented |
| PDF receipt/statement generation | Post-MVP; receipt UI designed but not exportable |
| Push notifications | Requires mobile builds + notification service |
| Multi-language NLP (Urdu, Roman Urdu) | Architecture supports it; implementation deferred |
| Multi-currency support | Architecture supports it; PKR only for MVP |
| Multi-user collaboration | Requires server-side auth + real-time sync |
| Installment schedules | Can be tracked as recurring debts for MVP |
| Savings goals | Post-MVP feature |
| Payment provider integration (JazzCash, etc.) | Requires API agreements |
| Automated invoice sending | Requires email/messaging service |
| Data encryption at rest | Browser isolation sufficient for MVP |
| Audit trail UI | Backend audit ready; dedicated UI deferred |

---

## MVP User Flows (Must Work End-to-End)

### Flow 1: Record a Simple Debt ✦ Critical
1. User types: "Ali owes me Rs 5,000"
2. System extracts: debt, Ali, Rs 5,000, user is creditor
3. If Ali not found → offer to create contact
4. Show draft → user confirms → saved
5. Dashboard and Ali's balance update

### Flow 2: Split a Trip Expense ✦ Critical
1. User types: "Trip cost 27,000. I paid 10k, Ali paid 5k, Ahmed paid 12k"
2. System extracts amounts and people
3. Asks: "How many people shared the trip?" → contextual numeric input
4. User enters: 3
5. System detects Rs 12,000 unaccounted → asks who paid remainder
6. Calculates equal shares → shows settlement
7. User confirms → saved

### Flow 3: Record Partial Rent ✦ Important
1. User types: "Ahmed paid 20,000 out of 25,000 rent"
2. System records partial payment, shows 5,000 outstanding
3. If month ambiguous → asks for month selection
4. User confirms → saved

### Flow 4: Track Freelance Invoice ✦ Important
1. User types: "Create invoice for Sara, 80,000, due next Friday"
2. System extracts and creates draft invoice
3. User confirms → saved
4. Overdue invoice appears in dashboard

### Flow 5: Record Household Bill ✦ Important
1. User types: "Electricity bill 4,500, split between 4 roommates"
2. System calculates Rs 1,125 each
3. Asks who paid → user selects
4. Shows settlement → user confirms

### Flow 6: Correct a Record ✦ Important
1. User says: "Actually I paid 6,000 not 5,000"
2. System identifies relevant transaction
3. Shows before/after → user confirms → updated

### Flow 7: Financial Query ✦ Nice to Have
1. User asks: "Who owes me the most?"
2. System queries saved records → shows ranked list

---

## MVP Acceptance Criteria

The MVP is considered complete when:

- [ ] Application runs successfully on Flutter Web (Chrome)
- [ ] Visual design reflects the blue-themed, dark+light reference aesthetic
- [ ] Navigation works across all primary sections
- [ ] Dashboard shows coherent financial summaries from sample data
- [ ] All 7 user flows above function end-to-end
- [ ] Natural-language input produces structured transaction drafts
- [ ] Missing information triggers contextual interactive forms (not generic long forms)
- [ ] Numeric answers (e.g., "3") are interpreted in conversational context
- [ ] Users can correct answers without restarting entire workflow
- [ ] Conflicting amounts trigger clarification questions
- [ ] All financial calculations are deterministic and tested
- [ ] Important financial changes require confirmation
- [ ] Sample data is clearly identified and consistent
- [ ] At least 20 financial calculation unit tests pass
- [ ] Application is responsive on mobile and desktop viewports
- [ ] Loading, empty, and error states are implemented
- [ ] No critical calculation errors or data corruption bugs
