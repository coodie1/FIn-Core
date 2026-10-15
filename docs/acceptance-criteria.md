# Acceptance Criteria

## Format
Each criterion uses Given/When/Then where applicable, with specific measurable conditions.

---

## AC-101: Record a Debt via Natural Language

**Given** the user is on the AI Assistant or Dashboard  
**When** the user types "Ali owes me Rs 5,000"  
**Then**:
- [ ] System extracts: type=debt, creditor=user, debtor=Ali, amount=500000 paisa (Rs 5,000)
- [ ] If Ali exists in contacts, Ali is linked to the draft
- [ ] If Ali does NOT exist, system offers inline option to create Ali as a contact
- [ ] A draft transaction is displayed with: Type, Amount, Creditor, Debtor
- [ ] User can confirm or cancel the draft
- [ ] On confirmation: transaction is saved, Ali's balance shows Rs 5,000 owed to user
- [ ] Dashboard receivables increase by Rs 5,000

## AC-102: Record an Expense via Natural Language

**Given** the user types "I paid Rs 8,000 for groceries"  
**Then**:
- [ ] System extracts: type=expense, payer=user, amount=Rs 8,000, description="groceries"
- [ ] Draft displayed with correct details
- [ ] On confirmation: transaction saved as expense, dashboard expenses increase by Rs 8,000

## AC-103: Split a Trip Expense (Critical Flow)

**Given** the user types "Trip cost 27,000. I paid 10k, Ali 5k, Ahmed 12k"  
**Then**:
- [ ] System extracts: total=Rs 27,000, user_paid=Rs 10,000, Ali_paid=Rs 5,000, Ahmed_paid=Rs 12,000
- [ ] System identifies known participants: user, Ali, Ahmed (3 known)
- [ ] System detects: stated total (Rs 27,000) equals sum of contributions (Rs 27,000) ✓
- [ ] System asks: "How many people shared the trip?" (contextual numeric input)
- [ ] User enters: 3
- [ ] System calculates: each share = Rs 9,000
- [ ] Settlement displayed:
  - Ali paid Rs 5,000, owes Rs 9,000 → Ali owes Rs 4,000 net
  - User paid Rs 10,000, owes Rs 9,000 → User receives Rs 1,000 net
  - Ahmed paid Rs 12,000, owes Rs 9,000 → Ahmed receives Rs 3,000 net
- [ ] Suggested transfers:
  - Ali pays User Rs 1,000
  - Ali pays Ahmed Rs 3,000
- [ ] Net verification: Ali's total payment = Rs 4,000 ✓
- [ ] User confirms → all records saved
- [ ] Ali's balance shows Rs 4,000 owed

**Alternative Flow — contributions < total**:

**Given** user types "Trip cost 27,000. I paid 10k, Ali 5k"  
- [ ] System detects: contributions (Rs 15,000) < total (Rs 27,000)
- [ ] System asks: "Who paid the remaining Rs 12,000?"
- [ ] Options include: I paid, Ali paid, Another person paid, Not yet paid, Not sure
- [ ] Correct follow-up based on selection

## AC-104: Record Partial Rent

**Given** user types "Ahmed paid 20,000 out of 25,000 rent"  
**Then**:
- [ ] System extracts: payer=Ahmed, amount_paid=Rs 20,000, total_rent=Rs 25,000
- [ ] Outstanding balance = Rs 5,000
- [ ] Draft shows: Ahmed's rent payment: Rs 20,000, Outstanding: Rs 5,000
- [ ] System does NOT mark the month as fully paid
- [ ] If rental month is ambiguous, system asks for month selection
- [ ] On confirmation: payment recorded, Ahmed's balance shows Rs 5,000 outstanding

## AC-105: Record Credit Sale

**Given** user types "Ali bought Rs 2,500 on credit"  
**Then**:
- [ ] System extracts: type=credit_sale, customer=Ali, amount=Rs 2,500
- [ ] Ali's outstanding balance increases by Rs 2,500
- [ ] Transaction recorded with description

## AC-201: Answer Missing Participant Count

**Given** the system has asked "How many people shared the trip?"  
**When** the user enters "3"  
**Then**:
- [ ] The number 3 is interpreted as participant count (not an amount)
- [ ] The system uses 3 for equal split calculation
- [ ] No additional question is asked about participant count

## AC-202: Select Who Paid Remainder

**Given** the system has asked "Who paid the remaining Rs 12,000?"  
**When** the user selects "Another person paid"  
**Then**:
- [ ] System shows person selector or new person input
- [ ] User can select from existing contacts or create new
- [ ] The selected person's contribution is set to Rs 12,000

## AC-203: Choose Split Method

**Given** the system has identified a shared expense without a split method  
**When** the user selects "Split equally"  
**Then**:
- [ ] System uses equal split calculation
- [ ] If participant count is known, calculation proceeds immediately
- [ ] If participant count is unknown, system asks for it next

## AC-204: Correct a Previous Answer

**Given** the user has answered a clarification question  
**When** the user says "Actually it was 6,000 not 5,000"  
**Then**:
- [ ] System identifies the relevant field (amount)
- [ ] System shows: Previous: Rs 5,000 → Proposed: Rs 6,000
- [ ] All dependent calculations update
- [ ] User confirms the correction
- [ ] No need to restart the conversation

## AC-205: Cancel Incomplete Transaction

**Given** the user is mid-way through a clarification flow  
**When** the user taps cancel or navigates away  
**Then**:
- [ ] No financial record is saved
- [ ] Draft may be preserved for later (optional)
- [ ] User is informed that no record was saved

## AC-301: Equal Expense Split

**Given** total expense = Rs 27,000 and participants = 3  
**Then**:
- [ ] Each person's share = Rs 9,000 exactly
- [ ] No floating-point rounding error
- [ ] If total doesn't divide evenly, remainder distributed fairly (e.g., 10,001 ÷ 3 = 3,334 + 3,334 + 3,333)

## AC-302: Settlement Suggestions

**Given** net balances: Ali = -4,000, User = +1,000, Ahmed = +3,000  
**Then**:
- [ ] Suggested transfers settle all balances to zero
- [ ] Number of transfers is minimized where practical
- [ ] Sum of all transfers in = sum of all transfers out
- [ ] Valid example: Ali→User Rs 1,000, Ali→Ahmed Rs 3,000

## AC-303: Track Partial Payments

**Given** total obligation = Rs 25,000 and payment = Rs 20,000  
**Then**:
- [ ] Outstanding balance = Rs 5,000
- [ ] Obligation status = "partially_paid"
- [ ] History shows the partial payment with timestamp

## AC-304: Detect Discrepancies

**Given** stated total = Rs 27,000 and recorded contributions = Rs 15,000  
**Then**:
- [ ] System identifies discrepancy of Rs 12,000
- [ ] System asks who paid the difference
- [ ] System does NOT silently assign the difference to any person
- [ ] System does NOT proceed to calculate without resolving

## AC-401: View Transaction History
- [ ] Transactions displayed in reverse chronological order
- [ ] Each transaction shows: date, type icon, description, amount, person(s), status
- [ ] Color coding: income=green, expense=neutral, debt=blue, overdue=red

## AC-402: Filter Transactions
- [ ] Filter by transaction type (multi-select)
- [ ] Filter by date range (start/end date)
- [ ] Filter by person
- [ ] Filters combinable
- [ ] Clear all filters option

## AC-403: Edit Transaction
- [ ] Edit shows current values pre-filled
- [ ] Financial amount changes show before/after
- [ ] Confirmation required before saving
- [ ] Dependent balances update after save

## AC-404: Confirm Before Saving
- [ ] Every new financial transaction shows a confirmation dialog
- [ ] Dialog shows all material details
- [ ] User must explicitly confirm or cancel
- [ ] No auto-save for financial records

## AC-501: Person Financial Summary
- [ ] Shows: total owed to user, total user owes, net balance
- [ ] Shows: recent transactions with this person
- [ ] Shows: pending obligations
- [ ] Net balance is color-coded: green (they owe), red (you owe), neutral (settled)

## AC-502: Add Person from Conversation
- [ ] When NLP mentions an unknown name, inline "Create contact" option appears
- [ ] Requires only name (phone is optional)
- [ ] Person immediately available for the current transaction
- [ ] No full-screen navigation required

## AC-601: Dashboard Financial Overview
- [ ] Total receivables displayed with green indicator
- [ ] Total payables displayed with red indicator
- [ ] Income and expenses for current month
- [ ] Numbers update when transactions are added/edited

## AC-602: Dashboard Quick Actions
- [ ] At least 4 quick action buttons visible
- [ ] Actions include: Record Debt, Split Expense, Record Payment, Add Income
- [ ] Each action navigates to appropriate flow
- [ ] Circular icon containers matching design reference style

## AC-701: Create Household Workspace
- [ ] Template creates workspace with household defaults
- [ ] Common categories pre-filled: Rent, Electricity, Gas, Internet, Groceries, Maintenance
- [ ] Members can be added
- [ ] Shared expense tracking enabled

## AC-702: Create Rental Workspace
- [ ] Template creates workspace with rental defaults
- [ ] Properties and units can be added
- [ ] Tenant assignment supported
- [ ] Monthly rent and due dates configurable

## AC-703: Create Freelancer Workspace
- [ ] Template creates workspace with freelancer defaults
- [ ] Client profiles can be created
- [ ] Invoice creation with amount, date, due date
- [ ] Invoice status tracking: draft, sent, partially_paid, paid, overdue

## AC-801: Generate Payment Reminder
- [ ] System generates a polite, professional message
- [ ] Message includes: person name, amount, original date/invoice reference
- [ ] User can edit the message before copying
- [ ] Copy to clipboard functionality
- [ ] System does NOT send the message automatically

## AC-802: Upcoming Payments
- [ ] List of obligations due in next 7/30 days
- [ ] Sorted by due date (soonest first)
- [ ] Overdue items highlighted with warning color
- [ ] Tap to view obligation details

## AC-901: Ask Who Owes Most
**Given** user asks "Who owes me the most?"  
**Then**:
- [ ] System queries all confirmed debt records where user is creditor
- [ ] Returns ranked list of people by net outstanding amount
- [ ] Shows amount for each person
- [ ] Does NOT invent data — only uses saved records
