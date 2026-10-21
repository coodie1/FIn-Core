-- ============================================================
-- MIGRATION 002: Financial Entity Tables
-- ============================================================

-- Persons (contacts within a workspace)
CREATE TABLE IF NOT EXISTS persons (
    id              UUID PRIMARY KEY,
    workspace_id    UUID NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    linked_user_id  UUID REFERENCES users(id),
    name            TEXT NOT NULL CHECK (char_length(trim(name)) > 0),
    phone           TEXT,
    email           TEXT,
    notes           TEXT,
    is_deleted      BOOLEAN DEFAULT FALSE,
    created_by      UUID NOT NULL REFERENCES users(id),
    created_at      TIMESTAMPTZ DEFAULT now(),
    updated_at      TIMESTAMPTZ DEFAULT now(),
    version         BIGINT NOT NULL DEFAULT 1
);

CREATE INDEX IF NOT EXISTS idx_persons_workspace ON persons(workspace_id) WHERE NOT is_deleted;
CREATE INDEX IF NOT EXISTS idx_persons_linked_user ON persons(linked_user_id);

-- Ledger Transactions (the core ledger)
CREATE TABLE IF NOT EXISTS ledger_transactions (
    id                      UUID PRIMARY KEY,
    workspace_id            UUID NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    type                    TEXT NOT NULL CHECK (type IN (
        'income','expense','debtGiven','debtReceived',
        'repaymentGiven','repaymentReceived','transfer',
        'sharedExpense','rentPayment','invoicePayment',
        'deposit','refund','adjustment'
    )),
    description             TEXT NOT NULL CHECK (char_length(trim(description)) > 0),
    amount_paisa            BIGINT NOT NULL CHECK (amount_paisa != 0),
    currency_code           TEXT NOT NULL DEFAULT 'PKR',
    date                    TIMESTAMPTZ NOT NULL,
    payment_method          TEXT CHECK (payment_method IN (
        'cash','bankTransfer','card','mobileWallet','cheque','other','unknown'
    )),
    status                  TEXT NOT NULL DEFAULT 'confirmed' CHECK (status IN (
        'draft','confirmed','partiallySettled','settled','cancelled'
    )),
    category                TEXT,
    related_transaction_id  UUID REFERENCES ledger_transactions(id),
    notes                   TEXT,
    is_deleted              BOOLEAN DEFAULT FALSE,
    created_by              UUID NOT NULL REFERENCES users(id),
    created_at              TIMESTAMPTZ DEFAULT now(),
    updated_at              TIMESTAMPTZ DEFAULT now(),
    version                 BIGINT NOT NULL DEFAULT 1
);

CREATE INDEX IF NOT EXISTS idx_txn_workspace ON ledger_transactions(workspace_id) WHERE NOT is_deleted;
CREATE INDEX IF NOT EXISTS idx_txn_date ON ledger_transactions(workspace_id, date DESC);
CREATE INDEX IF NOT EXISTS idx_txn_type ON ledger_transactions(workspace_id, type);
CREATE INDEX IF NOT EXISTS idx_txn_category ON ledger_transactions(workspace_id, category);

-- Transaction Parties (many-to-many)
CREATE TABLE IF NOT EXISTS transaction_parties (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    transaction_id  UUID NOT NULL REFERENCES ledger_transactions(id) ON DELETE CASCADE,
    person_id       UUID NOT NULL REFERENCES persons(id),
    role            TEXT NOT NULL CHECK (role IN ('payer','recipient','participant')),
    amount_paisa    BIGINT,
    currency_code   TEXT DEFAULT 'PKR',
    UNIQUE(transaction_id, person_id, role)
);

CREATE INDEX IF NOT EXISTS idx_txn_parties_txn ON transaction_parties(transaction_id);
CREATE INDEX IF NOT EXISTS idx_txn_parties_person ON transaction_parties(person_id);

-- Shared Expenses
CREATE TABLE IF NOT EXISTS shared_expenses (
    id              UUID PRIMARY KEY,
    workspace_id    UUID REFERENCES workspaces(id) ON DELETE CASCADE,
    transaction_id  UUID REFERENCES ledger_transactions(id),
    description     TEXT NOT NULL,
    total_paisa     BIGINT NOT NULL CHECK (total_paisa > 0),
    currency_code   TEXT NOT NULL DEFAULT 'PKR',
    split_method    TEXT NOT NULL CHECK (split_method IN ('equal','unequal','percentage','custom')),
    date            TIMESTAMPTZ NOT NULL,
    is_deleted      BOOLEAN DEFAULT FALSE,
    created_by      UUID NOT NULL REFERENCES users(id),
    created_at      TIMESTAMPTZ DEFAULT now(),
    updated_at      TIMESTAMPTZ DEFAULT now(),
    version         BIGINT NOT NULL DEFAULT 1
);

CREATE INDEX IF NOT EXISTS idx_shared_exp_workspace ON shared_expenses(workspace_id) WHERE NOT is_deleted;

-- Expense Participants
CREATE TABLE IF NOT EXISTS expense_participants (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    shared_expense_id       UUID NOT NULL REFERENCES shared_expenses(id) ON DELETE CASCADE,
    person_id               UUID NOT NULL REFERENCES persons(id),
    assigned_share_paisa    BIGINT NOT NULL,
    actual_contribution_paisa BIGINT NOT NULL DEFAULT 0,
    currency_code           TEXT DEFAULT 'PKR',
    UNIQUE(shared_expense_id, person_id)
);

-- Settlements
CREATE TABLE IF NOT EXISTS settlements (
    id              UUID PRIMARY KEY,
    workspace_id    UUID NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    from_person_id  UUID NOT NULL REFERENCES persons(id),
    to_person_id    UUID NOT NULL REFERENCES persons(id),
    amount_paisa    BIGINT NOT NULL CHECK (amount_paisa > 0),
    currency_code   TEXT NOT NULL DEFAULT 'PKR',
    is_deleted      BOOLEAN DEFAULT FALSE,
    created_by      UUID NOT NULL REFERENCES users(id),
    created_at      TIMESTAMPTZ DEFAULT now(),
    version         BIGINT NOT NULL DEFAULT 1,
    CHECK (from_person_id != to_person_id)
);

CREATE INDEX IF NOT EXISTS idx_settlements_workspace ON settlements(workspace_id) WHERE NOT is_deleted;
