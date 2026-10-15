# Functional Requirements

## FR-100: Natural Language Input

| ID | Requirement | Priority |
|----|------------|----------|
| FR-101 | System shall accept free-text financial statements in English | P0 |
| FR-102 | System shall extract transaction type (income, expense, debt, repayment, transfer, shared expense, rent, invoice) | P0 |
| FR-103 | System shall extract monetary amounts in various formats (5000, 5,000, 5k, Rs 5000) | P0 |
| FR-104 | System shall extract person names mentioned in the statement | P0 |
| FR-105 | System shall extract dates and relative date references (yesterday, last Friday, November) | P1 |
| FR-106 | System shall extract payment methods when mentioned (cash, bank, JazzCash, card) | P1 |
| FR-107 | System shall extract split method when mentioned (equally, each person's share) | P0 |
| FR-108 | System shall identify the payer and recipient/debtor from context | P0 |
| FR-109 | System shall detect when the user is the participant (I, me, my, we) | P0 |
| FR-110 | System shall identify multiple contributions in a single statement | P0 |
| FR-111 | System shall NOT invent information not present in the input | P0 |

## FR-200: Contextual Clarification

| ID | Requirement | Priority |
|----|------------|----------|
| FR-201 | When information is missing, system shall display a contextual inline form | P0 |
| FR-202 | Clarification form shall contain only fields relevant to the missing information | P0 |
| FR-203 | System shall support numeric input questions (e.g., participant count) | P0 |
| FR-204 | System shall support single-choice option questions | P0 |
| FR-205 | System shall support person selection from existing contacts | P0 |
| FR-206 | System shall support inline person creation when the person doesn't exist | P0 |
| FR-207 | System shall support date selection questions | P1 |
| FR-208 | System shall support currency amount input questions | P0 |
| FR-209 | A numeric answer (e.g., "3") shall be interpreted in the context of the current question | P0 |
| FR-210 | User shall be able to correct a previous answer without restarting the flow | P0 |
| FR-211 | If a correction makes a previous question irrelevant, that question shall be removed or resolved | P1 |
| FR-212 | User shall be able to cancel the clarification flow without saving incomplete records | P0 |
| FR-213 | System shall ask one important question at a time (progressive disclosure) | P0 |
| FR-214 | Closely related missing fields may be grouped into one small form | P1 |

## FR-300: Financial Calculation Engine

| ID | Requirement | Priority |
|----|------------|----------|
| FR-301 | System shall calculate equal splits (total ÷ participants) | P0 |
| FR-302 | System shall calculate unequal splits (user-defined amounts per person) | P0 |
| FR-303 | System shall calculate percentage-based splits | P1 |
| FR-304 | System shall calculate net balances (paid - owed) per person | P0 |
| FR-305 | System shall generate settlement suggestions that minimize transfers | P0 |
| FR-306 | All settlement suggestions shall preserve overall financial balance | P0 |
| FR-307 | System shall track partial payments and calculate outstanding balances | P0 |
| FR-308 | System shall detect when contributions don't match the stated total | P0 |
| FR-309 | System shall use integer arithmetic (paisa) for all monetary calculations | P0 |
| FR-310 | System shall format currency as "Rs X,XXX" using Pakistani conventions | P0 |
| FR-311 | System shall NOT treat transfers between own accounts as income or expense | P0 |
| FR-312 | System shall NOT treat loan repayments as new income | P0 |

## FR-400: Transaction Management

| ID | Requirement | Priority |
|----|------------|----------|
| FR-401 | User shall be able to create transactions via natural language or manual form | P0 |
| FR-402 | System shall support transaction types: income, expense, debt_given, debt_received, repayment, transfer, shared_expense, rent, invoice_payment, deposit, refund | P0 |
| FR-403 | Each transaction shall have: type, amount, date, description, people involved, payment method, status | P0 |
| FR-404 | User shall be able to view transaction history in chronological order | P0 |
| FR-405 | User shall be able to filter transactions by type, date range, person, workspace, status | P1 |
| FR-406 | User shall be able to search transactions by description or person name | P1 |
| FR-407 | User shall be able to edit a transaction with confirmation | P0 |
| FR-408 | System shall show before/after comparison when editing financial amounts | P0 |
| FR-409 | System shall require confirmation before saving new transactions | P0 |
| FR-410 | System shall support transaction status: draft, confirmed, partially_settled, settled, cancelled | P1 |

## FR-500: People Management

| ID | Requirement | Priority |
|----|------------|----------|
| FR-501 | User shall be able to add people with name and optional phone number | P0 |
| FR-502 | System shall display per-person: amount owed to user, amount user owes, net balance | P0 |
| FR-503 | User shall be able to view per-person transaction history | P0 |
| FR-504 | System shall suggest existing contacts when a name is mentioned in NLP | P0 |
| FR-505 | System shall handle similar names by asking for clarification | P1 |
| FR-506 | User shall be able to quick-record a payment or debt from person profile | P1 |
| FR-507 | User shall be able to edit person details | P1 |

## FR-600: Dashboard

| ID | Requirement | Priority |
|----|------------|----------|
| FR-601 | Dashboard shall display total amount owed to user (receivables) | P0 |
| FR-602 | Dashboard shall display total amount user owes (payables) | P0 |
| FR-603 | Dashboard shall display total income and total expenses | P0 |
| FR-604 | Dashboard shall display upcoming payments | P1 |
| FR-605 | Dashboard shall display overdue payments | P1 |
| FR-606 | Dashboard shall display recent transactions | P0 |
| FR-607 | Dashboard shall have a prominent natural-language input area | P0 |
| FR-608 | Dashboard shall have quick action shortcuts | P0 |

## FR-700: Workspaces

| ID | Requirement | Priority |
|----|------------|----------|
| FR-701 | System shall support workspace types: personal, household, rental, freelance, business | P1 |
| FR-702 | Each workspace shall have its own transactions, people, and summaries | P1 |
| FR-703 | User shall be able to create workspaces from templates | P1 |
| FR-704 | Household workspace shall support bill splitting and contribution tracking | P1 |
| FR-705 | Rental workspace shall support properties, tenants, monthly rent, partial payments | P1 |
| FR-706 | Freelancer workspace shall support clients, invoices, payment tracking | P1 |
| FR-707 | Business workspace shall support customer/supplier ledger | P2 |

## FR-800: Reports

| ID | Requirement | Priority |
|----|------------|----------|
| FR-801 | System shall generate monthly income/expense summary | P1 |
| FR-802 | System shall show outstanding receivables breakdown | P1 |
| FR-803 | System shall show outstanding payables breakdown | P1 |
| FR-804 | System shall show category-based expense breakdown | P2 |
| FR-805 | Reports shall show meaningful empty states when no data exists | P1 |

## FR-900: Reminders

| ID | Requirement | Priority |
|----|------------|----------|
| FR-901 | System shall display in-app notifications for upcoming payments | P1 |
| FR-902 | System shall generate professional reminder messages (copy/share) | P1 |
| FR-903 | User shall be able to edit generated reminder text before sharing | P1 |
| FR-904 | System shall NOT automatically contact anyone without user authorization | P0 |

## FR-1000: Data Management

| ID | Requirement | Priority |
|----|------------|----------|
| FR-1001 | Data shall persist locally across browser sessions | P0 |
| FR-1002 | Sample data shall be clearly distinguishable from user data | P0 |
| FR-1003 | User shall be able to reset sample/demo data | P1 |
| FR-1004 | Drafts shall be preserved if user navigates away mid-flow | P1 |
| FR-1005 | Expired drafts shall be cleaned up (24h default) | P2 |
