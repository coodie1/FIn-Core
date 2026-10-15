# Financial Domain Model

## Core Principle

All monetary values are stored as **integers representing paisa** (1/100 of a Pakistani Rupee).

- Rs 1 = 100 paisa
- Rs 27,000 = 2,700,000 paisa
- Rs 5,000.50 = 500,050 paisa (rare but supported)

This eliminates floating-point arithmetic errors in all financial calculations.

## Entity Relationship Diagram

```mermaid
erDiagram
    USER ||--o{ WORKSPACE : owns
    USER ||--o{ PERSON : creates
    USER ||--o{ TRANSACTION : creates

    WORKSPACE ||--o{ WORKSPACE_MEMBER : has
    WORKSPACE ||--o{ TRANSACTION : contains
    WORKSPACE ||--o{ SHARED_EXPENSE : contains
    WORKSPACE ||--o{ PROPERTY : contains

    PERSON ||--o{ WORKSPACE_MEMBER : participates
    PERSON ||--o{ TRANSACTION_PARTY : involved_in
    PERSON ||--o{ EXPENSE_PARTICIPANT : participates
    PERSON ||--o{ DEBT : creditor_or_debtor
    PERSON ||--o{ INVOICE : client

    TRANSACTION ||--o{ TRANSACTION_PARTY : involves
    TRANSACTION }o--|| WORKSPACE : belongs_to

    SHARED_EXPENSE ||--o{ EXPENSE_PARTICIPANT : has
    SHARED_EXPENSE }o--|| TRANSACTION : linked_to

    DEBT ||--o{ PAYMENT : repaid_by
    DEBT }o--|| TRANSACTION : linked_to

    INVOICE ||--o{ PAYMENT : paid_by

    PROPERTY ||--o{ UNIT : has
    UNIT ||--o{ TENANCY : has
    TENANCY ||--o{ RENT_RECORD : has

    REMINDER }o--|| TRANSACTION : reminds_about
```

## Model Definitions

### Money (Value Object)
```
Money {
  int amountInPaisa     // Core value — integer, never floating point
  String currencyCode   // "PKR" for MVP

  // Operations
  Money + Money → Money
  Money - Money → Money
  Money * int → Money
  Money / int → (Money, int remainder)  // Division with remainder handling
  bool > Money
  bool < Money
  bool == Money

  // Display
  String formatted → "Rs 27,000"
  String formattedCompact → "Rs 27k"
}
```

### Person
```
Person {
  String id             // UUID
  String name           // Required
  String? phone         // Optional
  String? email         // Optional
  String? notes         // Optional
  DateTime createdAt
  DateTime updatedAt

  // Computed (not stored)
  Money totalOwedToUser  // Calculated from transactions
  Money totalUserOwes    // Calculated from transactions
  Money netBalance       // totalOwedToUser - totalUserOwes
}
```

### Transaction
```
Transaction {
  String id                    // UUID
  String? workspaceId          // Optional workspace association
  TransactionType type         // Enum (see below)
  String description           // User-provided or NLP-generated
  Money amount                 // Total amount
  DateTime date                // Transaction date
  PaymentMethod? paymentMethod // How payment was made
  TransactionStatus status     // draft, confirmed, cancelled
  String? category             // Optional categorization
  String createdBy             // User ID
  DateTime createdAt
  DateTime updatedAt
  List<TransactionParty> parties  // People involved
  String? relatedTransactionId    // Link to parent/related transaction
  String? notes
}
```

### TransactionParty
```
TransactionParty {
  String personId         // Reference to Person
  PartyRole role          // payer, recipient, participant
  Money? amount           // Amount relevant to this party's role
}
```

### TransactionType (Enum)
```
income              // Money received (salary, freelance payment, etc.)
expense             // Money spent (groceries, bills, etc.)
debt_given          // Money lent to someone
debt_received       // Money borrowed from someone
repayment_given     // Repaying a debt the user owes
repayment_received  // Receiving repayment of a debt owed to user
transfer            // Between user's own accounts (not income/expense)
shared_expense      // Group expense to be split
rent_payment        // Rent-specific payment
invoice_payment     // Payment against an invoice
deposit             // Security deposit or similar
refund              // Money returned
adjustment          // Manual correction
```

### PaymentMethod (Enum)
```
cash
bank_transfer
card
mobile_wallet        // JazzCash, EasyPaisa, etc.
cheque
other
unknown
```

### TransactionStatus (Enum)
```
draft               // Created by AI, not yet confirmed
confirmed           // User confirmed, record is active
partially_settled   // Part of the obligation fulfilled
settled             // Fully resolved
cancelled           // Voided
```

### SharedExpense
```
SharedExpense {
  String id
  String? workspaceId
  String? transactionId        // Links to the parent transaction
  String description
  Money totalAmount
  SplitMethod splitMethod
  SharedExpenseStatus status   // active, partially_settled, settled
  DateTime date
  DateTime createdAt
  List<ExpenseParticipant> participants
}
```

### ExpenseParticipant
```
ExpenseParticipant {
  String personId
  Money assignedShare          // What this person should pay
  Money actualContribution     // What this person actually paid
  // Computed:
  Money outstandingAmount      // assignedShare - actualContribution
  // Positive = owes money, Negative = overpaid (is owed money)
}
```

### SplitMethod (Enum)
```
equal               // Total ÷ participants
unequal             // User-defined amounts per person
percentage          // Percentage-based
custom              // Any other custom split
```

### Debt
```
Debt {
  String id
  String creditorId            // Person who is owed money
  String debtorId              // Person who owes money
  Money originalAmount
  Money outstandingAmount      // Decreases with payments
  DateTime? dueDate
  ObligationStatus status      // active, partially_paid, paid, overdue, forgiven
  String? workspaceId
  String? transactionId        // Related transaction
  DateTime createdAt
  DateTime updatedAt
  List<Payment> payments       // Repayment history
}
```

### ObligationStatus (Enum)
```
active              // Obligation exists, no payment yet
partially_paid      // Some payment received
paid                // Fully paid
overdue             // Past due date and not fully paid
forgiven            // Explicitly written off
cancelled           // Voided
```

### Payment
```
Payment {
  String id
  String? debtId               // Related debt/obligation
  String? invoiceId            // Related invoice
  String payerId
  String recipientId
  Money amount
  DateTime date
  PaymentMethod paymentMethod
  String? notes
  DateTime createdAt
}
```

### Invoice
```
Invoice {
  String id
  String clientId              // Person (the client)
  String? workspaceId
  String invoiceNumber
  Money totalAmount
  Money paidAmount             // Sum of payments
  // Computed: outstandingAmount = totalAmount - paidAmount
  DateTime issueDate
  DateTime dueDate
  InvoiceStatus status         // draft, sent, partially_paid, paid, overdue, cancelled
  String? description
  DateTime createdAt
  DateTime updatedAt
  List<Payment> payments
}
```

### Workspace
```
Workspace {
  String id
  String name
  WorkspaceType type
  String ownerId
  String currencyCode          // "PKR"
  String? description
  Map<String, dynamic>? settings
  DateTime createdAt
  DateTime updatedAt
  List<WorkspaceMember> members
}
```

### WorkspaceType (Enum)
```
personal
household
rental
freelance
business
```

### WorkspaceMember
```
WorkspaceMember {
  String personId
  WorkspaceRole role           // owner, admin, member, viewer
  DateTime joinedAt
}
```

### Property (Rental workspace)
```
Property {
  String id
  String workspaceId
  String name                  // e.g., "Blue Heights Apartment"
  String? address
  List<Unit> units
  DateTime createdAt
}
```

### Unit
```
Unit {
  String id
  String propertyId
  String name                  // e.g., "Unit 3A"
  Money monthlyRent
  Tenancy? currentTenancy
}
```

### Tenancy
```
Tenancy {
  String id
  String unitId
  String tenantId              // Person reference
  Money monthlyRent
  int rentDueDay               // Day of month (1-28)
  DateTime startDate
  DateTime? endDate
  Money? securityDeposit
  TenancyStatus status         // active, ended
  List<RentRecord> rentRecords
}
```

### RentRecord
```
RentRecord {
  String id
  String tenancyId
  int year
  int month
  Money rentDue
  Money amountPaid
  // Computed: outstanding = rentDue - amountPaid
  RentStatus status            // pending, partially_paid, paid, overdue
  List<Payment> payments
}
```

### Reminder
```
Reminder {
  String id
  String? relatedEntityId     // Transaction, Debt, Invoice, RentRecord ID
  String relatedEntityType    // "debt", "invoice", "rent", etc.
  DateTime dueDate
  DateTime? reminderDate      // When to remind (before due date)
  ReminderStatus status       // pending, sent, dismissed
  String? generatedMessage    // Pre-generated reminder text
  DateTime createdAt
}
```

### DraftTransaction (AI working state)
```
DraftTransaction {
  String id
  String? conversationId
  TransactionType? type
  Money? amount
  String? description
  List<String> personIds
  DateTime? date
  PaymentMethod? paymentMethod
  SplitMethod? splitMethod
  Map<String, Money>? contributions    // personId → amount paid
  int? participantCount
  Money? totalExpense
  List<ClarificationQuestion> pendingQuestions
  List<ClarificationQuestion> answeredQuestions
  DraftStatus status                    // incomplete, complete, confirmed, expired
  DateTime createdAt
  DateTime expiresAt                    // Auto-cleanup after 24h
}
```

### ClarificationQuestion
```
ClarificationQuestion {
  String id
  ClarificationType type       // numeric, person_select, option_select, date, amount
  String question               // Display text
  String? description           // Additional context
  String targetField            // Which draft field this resolves
  List<String>? options         // For option_select type
  dynamic answer                // The user's response
  ClarificationStatus status   // pending, answered, skipped, resolved
  int order                    // Display sequence
}
```

## Critical Business Rules

1. **Money is never floating-point.** All Money instances use int paisa.
2. **Settlements must balance.** Sum of all settlement transfers in = sum out.
3. **Drafts are never treated as confirmed records.** Separate storage, separate queries.
4. **Partial payments reduce outstanding, never reset it.** Rs 20,000 of Rs 25,000 → Rs 5,000 outstanding.
5. **Transfers between own accounts are NOT income or expense.**
6. **Loan repayments are NOT new income.** They reduce a debt balance.
7. **Contributions < total expense triggers clarification**, not silent assumption.
8. **No financial record is saved without user confirmation.**
9. **Corrections create a new entry, preserving audit trail.** Original values are kept in history.
10. **Equal split remainder handling**: e.g., Rs 10,001 ÷ 3 = Rs 3,334 + Rs 3,334 + Rs 3,333. Last person gets the smallest share. Always verified: sum of shares = total.
