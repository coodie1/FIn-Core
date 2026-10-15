# System Architecture

## Architecture Overview

Udhar Book follows a **modular monolith** architecture implemented entirely in Dart/Flutter. The application is structured in clearly separated layers with defined boundaries, designed so each layer can be independently tested and, if needed, extracted to a separate service.

```
┌─────────────────────────────────────────────────────────┐
│                    PRESENTATION LAYER                     │
│  Screens • Widgets • Navigation • Theme • Animations     │
├─────────────────────────────────────────────────────────┤
│                    STATE MANAGEMENT                       │
│  Riverpod Providers • Notifiers • State Objects          │
├─────────────────────────────────────────────────────────┤
│                    APPLICATION LAYER                      │
│  Use Cases • Orchestrators • Validation                  │
├──────────────┬──────────────┬───────────────────────────┤
│   NLP SERVICE │  CALC ENGINE │  WORKSPACE SERVICES       │
│  Parser       │  Splitter    │  Personal • Household     │
│  Extractor    │  Settlement  │  Rental • Freelance       │
│  Classifier   │  Balance     │  Business                 │
│  Clarifier    │  Currency    │                           │
├──────────────┴──────────────┴───────────────────────────┤
│                    DOMAIN LAYER                           │
│  Models • Entities • Value Objects • Enums               │
├─────────────────────────────────────────────────────────┤
│                    DATA LAYER                             │
│  Repositories (Interface) • Data Sources • Mappers       │
├──────────────┬──────────────────────────────────────────┤
│  LOCAL STORE │  FUTURE: REST API CLIENT                  │
│  Hive        │  Spring Boot Backend                      │
└──────────────┴──────────────────────────────────────────┘
```

## Layer Responsibilities

### 1. Presentation Layer
- **Screens**: Full-page views (Dashboard, AI Assistant, Transactions, etc.)
- **Widgets**: Reusable UI components (cards, forms, buttons, clarification cards)
- **Navigation**: go_router with bottom navigation and responsive sidebar
- **Theme**: Design tokens, dark/light theme, typography, colors

**Rules**:
- No business logic in widgets
- No direct database access
- All data flows through providers
- Widgets are stateless where possible; state lives in providers

### 2. State Management Layer
- **Riverpod providers** for reactive state
- **StateNotifier** subclasses for complex state (conversation, draft transactions)
- **AsyncValue** for loading/error/data states

**Key state domains**:
| Provider | Purpose |
|----------|---------|
| `dashboardProvider` | Aggregated financial summaries |
| `transactionsProvider` | Transaction list with filters |
| `peopleProvider` | Contact list with balances |
| `workspacesProvider` | Workspace list and active workspace |
| `conversationProvider` | AI assistant conversation state |
| `draftTransactionProvider` | In-progress transaction being built |
| `clarificationProvider` | Current clarification question state |
| `themeProvider` | Theme mode (dark/light/system) |

### 3. Application Layer
- **Use cases**: Single-purpose operations (RecordDebt, SplitExpense, RecordPayment)
- **Orchestrators**: Multi-step workflows (NLP → Clarify → Calculate → Confirm → Save)
- **Validation**: Input validation rules, business rule enforcement

### 4. NLP Service
- **Parser**: Tokenize and parse natural language input
- **Extractor**: Extract entities (amounts, people, dates, types)
- **Classifier**: Determine transaction intent (debt, expense, payment, query)
- **Clarifier**: Identify missing required fields, generate clarification questions

**Pipeline**:
```
User Input → Tokenize → Classify Intent → Extract Entities → Resolve Context
  → Identify Missing Fields → Generate Clarification Card
  → Receive Answers → Build Structured Draft → Validate
```

**Abstraction**: `NlpService` interface with `RuleBasedNlpService` implementation. Future `LlmNlpService` can be swapped in.

### 5. Calculation Engine
- **Splitter**: Equal, unequal, percentage-based expense splitting
- **Settlement**: Optimal transfer calculation to settle net balances
- **Balance**: Per-person balance computation across all transactions
- **Currency**: `Money` value class using integer paisa arithmetic

**Rules**:
- Pure functions — no side effects
- Input: structured data only (never raw text)
- Output: deterministic results
- All functions independently unit-testable
- No AI/NLP involvement in calculations

### 6. Domain Layer
- Core models (Transaction, Person, Workspace, SharedExpense, etc.)
- Value objects (Money, TransactionType, SplitMethod, PaymentMethod)
- Enums (WorkspaceType, TransactionStatus, ObligationStatus)
- No framework dependencies — pure Dart

### 7. Data Layer
- **Repository interfaces** defined in domain layer
- **Implementations** in data layer (HiveTransactionRepository, etc.)
- **Data sources**: Hive boxes for local persistence
- **Mappers**: Convert between domain models and storage models

**Repository pattern**: Enables swapping Hive for SQLite, REST API, or PostgreSQL without changing business logic.

## Directory Structure

```
lib/
├── main.dart                          # App entry point
├── app.dart                           # MaterialApp configuration
│
├── core/                              # Cross-cutting concerns
│   ├── theme/                         # Design system
│   │   ├── app_theme.dart             # ThemeData configuration
│   │   ├── app_colors.dart            # Color tokens
│   │   ├── app_typography.dart        # Text styles
│   │   ├── app_spacing.dart           # Spacing constants
│   │   └── app_radii.dart             # Border radius constants
│   ├── constants/                     # App-wide constants
│   ├── extensions/                    # Dart extensions
│   ├── utils/                         # Utility functions
│   └── router/                        # Navigation configuration
│       └── app_router.dart
│
├── models/                            # Domain models
│   ├── money.dart                     # Money value class (paisa-based)
│   ├── transaction.dart               # Transaction entity
│   ├── person.dart                    # Person entity
│   ├── workspace.dart                 # Workspace entity
│   ├── shared_expense.dart            # Shared expense with participants
│   ├── expense_participant.dart       # Participant in shared expense
│   ├── debt.dart                      # Debt/obligation entity
│   ├── invoice.dart                   # Invoice entity
│   ├── property.dart                  # Rental property entity
│   ├── tenant.dart                    # Tenant entity
│   ├── reminder.dart                  # Reminder entity
│   ├── settlement.dart                # Settlement suggestion
│   ├── draft_transaction.dart         # AI-generated draft
│   ├── clarification_question.dart    # Clarification question model
│   └── enums/                         # Enumerations
│       ├── transaction_type.dart
│       ├── payment_method.dart
│       ├── split_method.dart
│       ├── workspace_type.dart
│       ├── transaction_status.dart
│       └── obligation_status.dart
│
├── services/                          # Business logic
│   ├── calculation/                   # Financial calculations
│   │   ├── calculation_service.dart   # Main calculation interface
│   │   ├── split_calculator.dart      # Expense splitting
│   │   ├── settlement_calculator.dart # Settlement optimization
│   │   ├── balance_calculator.dart    # Balance computation
│   │   └── currency_formatter.dart    # PKR formatting
│   ├── nlp/                           # Natural language processing
│   │   ├── nlp_service.dart           # NLP interface
│   │   ├── rule_based_nlp.dart        # Rule-based implementation
│   │   ├── intent_classifier.dart     # Intent classification
│   │   ├── entity_extractor.dart      # Entity extraction
│   │   ├── amount_parser.dart         # Parse "5k", "5,000", etc.
│   │   ├── date_parser.dart           # Parse "yesterday", "next Friday"
│   │   └── clarification_engine.dart  # Missing info detection
│   ├── workspace/                     # Workspace-specific logic
│   │   ├── personal_finance_service.dart
│   │   ├── household_service.dart
│   │   ├── rental_service.dart
│   │   ├── freelancer_service.dart
│   │   └── business_service.dart
│   └── notification/                  # In-app notifications
│       ├── notification_service.dart
│       └── reminder_generator.dart
│
├── providers/                         # State management (Riverpod)
│   ├── dashboard_provider.dart
│   ├── transaction_provider.dart
│   ├── people_provider.dart
│   ├── workspace_provider.dart
│   ├── conversation_provider.dart
│   ├── draft_provider.dart
│   ├── theme_provider.dart
│   └── notification_provider.dart
│
├── data/                              # Data layer
│   ├── repositories/                  # Repository implementations
│   │   ├── transaction_repository.dart
│   │   ├── person_repository.dart
│   │   ├── workspace_repository.dart
│   │   └── draft_repository.dart
│   ├── datasources/                   # Hive data sources
│   │   ├── hive_transaction_source.dart
│   │   ├── hive_person_source.dart
│   │   └── hive_workspace_source.dart
│   ├── mappers/                       # Model ↔ Storage mappers
│   └── seed/                          # Sample data
│       └── sample_data.dart
│
├── screens/                           # Page-level widgets
│   ├── dashboard/
│   │   └── dashboard_screen.dart
│   ├── assistant/
│   │   └── assistant_screen.dart
│   ├── transactions/
│   │   ├── transaction_list_screen.dart
│   │   └── transaction_detail_screen.dart
│   ├── people/
│   │   ├── people_list_screen.dart
│   │   └── person_detail_screen.dart
│   ├── workspaces/
│   │   ├── workspace_list_screen.dart
│   │   └── workspace_detail_screen.dart
│   ├── reports/
│   │   └── reports_screen.dart
│   └── settings/
│       └── settings_screen.dart
│
└── widgets/                           # Reusable components
    ├── common/                        # Generic components
    │   ├── app_button.dart
    │   ├── app_input.dart
    │   ├── app_card.dart
    │   ├── currency_input.dart
    │   ├── person_selector.dart
    │   ├── date_picker_field.dart
    │   ├── confirmation_dialog.dart
    │   ├── empty_state.dart
    │   ├── loading_skeleton.dart
    │   ├── error_state.dart
    │   └── toast_notification.dart
    ├── clarification/                 # AI clarification components
    │   ├── clarification_card.dart
    │   ├── numeric_question.dart
    │   ├── option_question.dart
    │   ├── person_question.dart
    │   ├── date_question.dart
    │   └── amount_question.dart
    ├── financial/                     # Financial display components
    │   ├── balance_card.dart
    │   ├── transaction_tile.dart
    │   ├── settlement_card.dart
    │   ├── expense_breakdown.dart
    │   ├── summary_card.dart
    │   └── financial_chart.dart
    └── navigation/                    # Navigation components
        ├── app_bottom_nav.dart
        ├── app_sidebar.dart
        └── responsive_scaffold.dart
```

## Key Design Decisions

### Decision 1: Monolith in Dart, not separate frontend+backend
**Rationale**: No Java runtime available; Dart handles both UI and business logic well; service interfaces allow future extraction to Spring Boot.

### Decision 2: Integer-based monetary arithmetic
**Rationale**: Prevents floating-point rounding errors that are unacceptable in financial calculations. `Money` value class enforces this.

### Decision 3: Repository pattern for data access
**Rationale**: Hive today, PostgreSQL tomorrow. Business logic never knows the storage mechanism.

### Decision 4: NLP as a pluggable service interface
**Rationale**: Rule-based implementation for MVP; LLM API can be added without changing the rest of the system.

### Decision 5: Riverpod for state management
**Rationale**: Compile-time safety, testability, no BuildContext dependency for services, natural async support.

### Decision 6: Clarification as a state machine
**Rationale**: Each clarification step has a defined state (pending, answered, skipped). The state machine ensures context is preserved and corrections propagate correctly.

## Data Flow: Natural Language → Saved Transaction

```
1. User types message
   │
2. ConversationProvider receives input
   │
3. NlpService.parse(input, context) → NlpResult
   │  ├── intent: TransactionType
   │  ├── entities: {amount, people, date, method, ...}
   │  ├── confidence: double
   │  └── missingFields: [field1, field2, ...]
   │
4. If missingFields.isNotEmpty:
   │  ├── ClarificationEngine.generateQuestion(missingField, context)
   │  ├── Display ClarificationCard widget
   │  ├── User answers → update NlpResult
   │  └── Loop back to step 3 with updated data
   │
5. DraftTransaction created from complete NlpResult
   │
6. CalculationService validates and computes
   │  ├── splitCalculator.calculate(draft)
   │  ├── settlementCalculator.suggest(participants)
   │  └── balanceCalculator.computeNet(participants)
   │
7. Confirmation screen displayed
   │  ├── Shows: type, amount, people, shares, settlements
   │  └── User confirms or cancels
   │
8. On confirm:
   │  ├── TransactionRepository.save(transaction)
   │  ├── Balance updates propagated
   │  ├── Dashboard refreshed
   │  └── Success feedback shown
   │
9. On cancel:
      ├── Draft discarded (or saved for later)
      └── No records changed
```
