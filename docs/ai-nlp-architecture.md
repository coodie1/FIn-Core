# AI/NLP Architecture

## Overview

The NLP system converts natural language financial statements into structured draft transactions. It uses a **rule-based pipeline** for the MVP, with an abstraction layer that supports future LLM API integration.

## Architecture

```
┌────────────────────────────────────────────────────┐
│                  NLP SERVICE (Interface)             │
│  parse(input, context) → NlpResult                  │
├────────────────────────────────────────────────────┤
│         RULE-BASED IMPLEMENTATION (MVP)              │
│                                                      │
│  ┌──────────┐  ┌──────────┐  ┌──────────────────┐  │
│  │ Tokenizer │→│ Intent   │→│ Entity Extractor  │  │
│  │           │  │Classifier│  │                  │  │
│  └──────────┘  └──────────┘  │ • AmountParser   │  │
│                               │ • PersonParser   │  │
│                               │ • DateParser     │  │
│                               │ • MethodParser   │  │
│                               └──────────────────┘  │
│                        │                             │
│                        ▼                             │
│              ┌──────────────────┐                    │
│              │ Context Resolver │                    │
│              │ • Conversation   │                    │
│              │ • Known people   │                    │
│              │ • Active draft   │                    │
│              └──────────────────┘                    │
│                        │                             │
│                        ▼                             │
│              ┌──────────────────┐                    │
│              │ Clarification    │                    │
│              │ Engine           │                    │
│              │ • Missing fields │                    │
│              │ • Ambiguities    │                    │
│              │ • Discrepancies  │                    │
│              └──────────────────┘                    │
│                        │                             │
│                        ▼                             │
│                   NlpResult                          │
├────────────────────────────────────────────────────┤
│         FUTURE: LLM-BASED IMPLEMENTATION             │
│  • Same interface, different implementation          │
│  • Uses Gemini/OpenAI for parsing                    │
│  • Structured JSON output schema                     │
│  • Fallback to rule-based on API failure             │
└────────────────────────────────────────────────────┘
```

## Intent Classification

The intent classifier determines the type of financial action from the input.

### Supported Intents

| Intent | Trigger Keywords/Patterns | Example |
|--------|--------------------------|---------|
| `record_debt` | owes, lent, borrowed, udhar, credit, loan | "Ali owes me 5000" |
| `record_expense` | paid, spent, bought, purchased, bill | "I paid 8000 for groceries" |
| `record_income` | received, earned, salary, got paid | "Got my salary 80,000" |
| `split_expense` | split, divide, share, trip, dinner, equally | "Split 12000 between 4" |
| `record_payment` | paid back, returned, repaid, gave back | "Ali paid back 2000" |
| `record_rent` | rent, tenant, monthly | "Ahmed paid 20k rent" |
| `create_invoice` | invoice, bill, client, project, due | "Create invoice for Sara 80k" |
| `record_transfer` | transfer, moved, withdrew, deposited | "Transferred 10k to savings" |
| `query_balance` | who owes, how much, balance, summary | "Who owes me?" |
| `correction` | actually, not, wrong, change, correct | "Actually it was 6000" |
| `general_query` | show, list, find, when, how many | "Show my expenses this month" |

### Classification Rules

1. Check for correction keywords first (highest priority)
2. Check for query keywords (questions don't create records)
3. Match against intent-specific keyword sets
4. Score each intent based on keyword matches + pattern confidence
5. If top score < threshold, classify as `ambiguous` → ask user to clarify

## Entity Extraction

### Amount Parser

Handles variations in how Pakistanis express monetary amounts:

| Pattern | Example | Extracted |
|---------|---------|-----------|
| Plain number | "5000" | 500,000 paisa |
| With commas | "5,000" | 500,000 paisa |
| With Rs prefix | "Rs 5,000" | 500,000 paisa |
| With Rs. prefix | "Rs. 5,000" | 500,000 paisa |
| K suffix | "5k" | 500,000 paisa |
| Lakh | "1.5 lakh" | 15,000,000 paisa |
| Word form | "five thousand" | 500,000 paisa |
| Mixed | "Rs 5k" | 500,000 paisa |
| Multiple amounts | "I paid 10k, Ali paid 5k" | [1,000,000, 500,000] paisa |

### Person Parser

- Extracts proper nouns (capitalized words not in keyword dictionary)
- Handles "I", "me", "my" as current user references
- Handles "we" as group indicator (user + others)
- Matches against existing contacts (fuzzy matching for similar names)
- Extracts multiple people: "Ali, Ahmed, and Sara"

### Date Parser

| Pattern | Example | Resolution |
|---------|---------|-----------|
| Relative today | "today" | Current date |
| Relative yesterday | "yesterday" | Current date - 1 |
| Relative future | "tomorrow", "next Friday" | Calculated |
| Month reference | "November", "last month" | Resolved to date range |
| Explicit date | "15 October", "Oct 15" | Parsed date |
| No date mentioned | — | null (may trigger optional clarification) |

### Payment Method Parser

| Keywords | Extracted Method |
|----------|-----------------|
| cash, naqad | cash |
| bank, transfer, bank transfer | bank_transfer |
| card, credit card, debit card | card |
| JazzCash, EasyPaisa, wallet, mobile | mobile_wallet |
| cheque, check | cheque |

## Context Resolution

The context resolver uses information from:

1. **Current conversation**: Previous messages and answers in this session
2. **Active draft**: The transaction being built (maintains state across clarifications)
3. **Known contacts**: Existing people in the user's data (for name matching)
4. **Current workspace**: Active workspace context (rental, household, etc.)

### Context Rules

- If user says "3" and the pending question asks for participant count → interpret as count
- If user mentions a name that matches an existing contact → link to that contact
- If user mentions a name similar to multiple contacts → ask for disambiguation
- If user says "he" or "she" and only one person is in context → resolve pronoun
- If multiple people in context → ask for clarification

## Clarification Engine

The clarification engine examines the draft transaction and identifies what's missing or ambiguous.

### Required Fields by Intent

| Intent | Required Fields | Optional Fields |
|--------|----------------|-----------------|
| record_debt | amount, creditor, debtor | dueDate, notes |
| record_expense | amount, payer | category, date, paymentMethod |
| split_expense | totalAmount, participantCount, splitMethod | contributions, date |
| record_payment | amount, payer, recipient | paymentMethod, relatedDebt |
| record_rent | amount, tenant, month | property, unit |
| create_invoice | amount, client, dueDate | invoiceNumber, description |

### Discrepancy Detection

| Discrepancy | Detection Rule | Clarification Action |
|-------------|---------------|---------------------|
| Contributions < total | sum(contributions) < totalAmount | Ask who paid the remainder |
| Contributions > total | sum(contributions) > totalAmount | Flag inconsistency, ask to verify |
| Unknown person | Name not in contacts | Offer to create contact |
| Ambiguous person | Name matches multiple contacts | Ask to disambiguate |
| Missing payer | Expense without payer identified | Ask "Who paid?" |
| Missing participant count | Shared expense without clear count | Ask "How many people?" |
| Missing split method | Shared expense without split info | Ask "How should it be divided?" |

### Clarification Question Generation

Each missing/ambiguous field maps to a specific UI component:

| Missing Field | Component | Type |
|---------------|-----------|------|
| participantCount | NumericQuestion | Numeric input with min/max |
| splitMethod | OptionQuestion | Single choice from options |
| payer | PersonQuestion | Person selector |
| recipient | PersonQuestion | Person selector |
| dueDate | DateQuestion | Date picker |
| remainingAmount | OptionQuestion | Who paid? (options) |
| amount | AmountQuestion | Currency input |
| category | OptionQuestion | Category selector |
| paymentMethod | OptionQuestion | Payment method options |

## NlpResult Structure

```
NlpResult {
  TransactionType intent
  double confidence            // 0.0 - 1.0
  Money? amount
  Money? totalExpense
  List<PersonMatch> people     // Matched or new people
  Map<String, Money>? contributions  // person → amount paid
  DateTime? date
  PaymentMethod? paymentMethod
  SplitMethod? splitMethod
  int? participantCount
  String? description
  String? category
  List<ClarificationQuestion> missingFields
  List<String> warnings        // Non-blocking issues
  bool isComplete              // All required fields present
  bool hasDiscrepancies        // Financial inconsistencies found
}
```

## Error Handling

| Scenario | Behavior |
|----------|----------|
| Unparseable input | "I couldn't understand that. Could you describe the transaction differently?" |
| No amount found | Ask: "What was the amount?" (AmountQuestion) |
| No intent detected | Ask: "What would you like to record?" (OptionQuestion with common types) |
| Multiple intents detected | Ask: "Which of these did you mean?" (OptionQuestion) |
| API failure (future LLM) | Fall back to rule-based parser |
| Contradictory information | Flag contradiction, ask user to clarify |

## LLM Gateway Contract (Phase 6)

The Flutter client may call only a configured server-side proxy through
`ILlmGateway`. The proxy owns authentication, rate limits, provider credentials,
and upstream model requests. No provider key or private credential may appear
in app configuration, source, headers, or web storage. The prototype defaults
to `MockLlmGateway`, which returns no suggestion unless a test response is
explicitly supplied.

The gateway response is JSON with exactly these keys (no additional
properties):

```json
{
  "schemaVersion": 1,
  "intent": "gaveMoney",
  "amountInPaisa": 500000,
  "personName": "Ali",
  "description": "Loan",
  "workspaceHint": null,
  "date": null,
  "missingFields": [],
  "confidence": 0.9
}
```

All keys are required. `intent` must be a supported, non-ambiguous
`NlpIntent.name`; `amountInPaisa` must be null or non-zero integer paisa within
`Money` bounds; text fields must be strings or null; `date` must be a valid ISO
date; `missingFields` must be a list of strings; and confidence must be finite
in `[0, 1]`. Required amount/contact clarifications are added by the client if
the response omitted them. The gateway returns only an uncommitted
`DraftTransaction`; user confirmation and normal domain validation remain
required before persistence. The UI asks the gateway only when local parser
confidence is below `0.6`, and keeps the deterministic draft if the proxy fails.

## Test Coverage Plan

Minimum 80% coverage on common input patterns. See `docs/testing-strategy.md` for the full NLP test dataset.
