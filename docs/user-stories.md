# User Stories

## Format
"As a [persona], I want to [action] so that [benefit]."

Each story references acceptance criteria in `docs/acceptance-criteria.md`.

---

## US-100: Natural Language Input

### US-101: Record a debt via natural language
**As a** user, **I want to** type "Ali owes me Rs 5,000" **so that** the app records the debt without requiring me to fill out a form.

**Acceptance Criteria**: AC-101

### US-102: Record an expense via natural language
**As a** roommate (Kamran), **I want to** type "I paid Rs 8,000 for groceries" **so that** the expense is recorded with the correct category and payer.

**Acceptance Criteria**: AC-102

### US-103: Split a trip expense via natural language
**As a** trip organizer (Ayesha), **I want to** type "Trip cost 27,000. I paid 10k, Ali 5k, Ahmed 12k. We were 3 people" **so that** the app calculates who owes whom without manual spreadsheet work.

**Acceptance Criteria**: AC-103

### US-104: Record partial rent via natural language
**As a** landlord (Fatima), **I want to** type "Ahmed paid 20,000 out of 25,000 rent" **so that** the partial payment is recorded and the outstanding amount is visible.

**Acceptance Criteria**: AC-104

### US-105: Record a credit sale via natural language
**As a** shopkeeper (Bilal), **I want to** type "Ali bought Rs 2,500 on credit" **so that** the amount is added to Ali's outstanding balance.

**Acceptance Criteria**: AC-105

---

## US-200: Contextual Clarification

### US-201: Answer missing participant count
**As a** user, **I want to** enter just a number (e.g., "3") when the app asks how many people shared an expense **so that** I don't have to type a full sentence.

**Acceptance Criteria**: AC-201

### US-202: Select who paid the remainder
**As a** user, **I want to** tap on a person or select an option when asked who paid the remaining amount **so that** I can resolve the discrepancy quickly.

**Acceptance Criteria**: AC-202

### US-203: Choose split method
**As a** roommate (Kamran), **I want to** select "Split equally" from options **so that** I don't have to type out the split instructions.

**Acceptance Criteria**: AC-203

### US-204: Correct a previous answer
**As a** user, **I want to** change my answer to a previous clarification question **so that** I can fix a mistake without restarting the entire conversation.

**Acceptance Criteria**: AC-204

### US-205: Cancel an incomplete transaction
**As a** user, **I want to** cancel a clarification flow at any point **so that** no incomplete financial record is saved.

**Acceptance Criteria**: AC-205

---

## US-300: Financial Calculations

### US-301: Calculate equal expense split
**As a** roommate (Kamran), **I want** the app to correctly divide a shared expense equally among all participants **so that** everyone knows their exact share.

**Acceptance Criteria**: AC-301

### US-302: Calculate settlement suggestions
**As a** trip organizer (Ayesha), **I want** the app to suggest the minimum set of payments to settle all balances **so that** settlement is simple and clear.

**Acceptance Criteria**: AC-302

### US-303: Track partial payments
**As a** landlord (Fatima), **I want** the app to track partial rent payments and show the outstanding balance **so that** I know exactly how much each tenant still owes.

**Acceptance Criteria**: AC-303

### US-304: Detect discrepancies
**As a** user, **I want** the app to detect when recorded contributions don't match the stated total **so that** no money is unaccounted for.

**Acceptance Criteria**: AC-304

---

## US-400: Transaction Management

### US-401: View transaction history
**As a** user, **I want to** see all my transactions in chronological order **so that** I can review my financial activity.

**Acceptance Criteria**: AC-401

### US-402: Filter transactions
**As a** user, **I want to** filter transactions by type, person, and date **so that** I can find specific records quickly.

**Acceptance Criteria**: AC-402

### US-403: Edit a transaction
**As a** user, **I want to** edit a transaction and see the before/after comparison **so that** I can correct mistakes with confidence.

**Acceptance Criteria**: AC-403

### US-404: Confirm before saving
**As a** user, **I want** the app to show me a draft and ask for confirmation before saving any financial record **so that** nothing is recorded by accident.

**Acceptance Criteria**: AC-404

---

## US-500: People Management

### US-501: View person's financial summary
**As a** user, **I want to** see how much a specific person owes me and how much I owe them **so that** I have a clear financial picture for each relationship.

**Acceptance Criteria**: AC-501

### US-502: Add a new person from conversation
**As a** user, **I want** the app to offer creating a new contact when I mention someone who doesn't exist **so that** I don't have to switch screens.

**Acceptance Criteria**: AC-502

---

## US-600: Dashboard

### US-601: See financial overview at a glance
**As a** user, **I want** the dashboard to show total receivables, payables, income, and expenses **so that** I understand my financial position immediately.

**Acceptance Criteria**: AC-601

### US-602: Quick actions from dashboard
**As a** user, **I want** quick action buttons on the dashboard **so that** I can perform common tasks (record debt, split expense, etc.) in one tap.

**Acceptance Criteria**: AC-602

---

## US-700: Workspaces

### US-701: Create a household workspace
**As a** roommate (Kamran), **I want to** create a shared household workspace **so that** our shared expenses are organized separately from my personal finances.

**Acceptance Criteria**: AC-701

### US-702: Create a rental workspace
**As a** landlord (Fatima), **I want to** create a rental property workspace **so that** I can track tenant payments and property expenses in one place.

**Acceptance Criteria**: AC-702

### US-703: Create a freelancer workspace
**As a** freelancer (Hassan), **I want to** create a freelancer workspace **so that** I can manage client invoices and track payment status.

**Acceptance Criteria**: AC-703

---

## US-800: Reminders

### US-801: Generate payment reminder
**As a** freelancer (Hassan), **I want** the app to generate a polite payment reminder message **so that** I can follow up with clients without feeling awkward.

**Acceptance Criteria**: AC-801

### US-802: See upcoming payments
**As a** user, **I want to** see upcoming payment deadlines **so that** I don't miss any due dates.

**Acceptance Criteria**: AC-802

---

## US-900: Financial Queries

### US-901: Ask who owes the most
**As a** user, **I want to** ask "Who owes me the most?" **so that** I can prioritize collection.

**Acceptance Criteria**: AC-901
