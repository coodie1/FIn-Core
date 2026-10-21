-- ============================================================
-- MIGRATION 003: Feature Tables (Reminders, Bills, Budgets)
-- ============================================================

-- Scheduled Reminders
CREATE TABLE IF NOT EXISTS reminders (
    id              UUID PRIMARY KEY,
    workspace_id    UUID NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    recipient_name  TEXT NOT NULL,
    recipient_phone TEXT,
    amount_paisa    BIGINT NOT NULL,
    currency_code   TEXT DEFAULT 'PKR',
    reason          TEXT NOT NULL,
    scheduled_date  TIMESTAMPTZ NOT NULL,
    interval_label  TEXT NOT NULL,
    reference_id    TEXT NOT NULL,
    status          TEXT NOT NULL DEFAULT 'scheduled'
                    CHECK (status IN ('scheduled','due','dispatched','cancelled')),
    is_deleted      BOOLEAN DEFAULT FALSE,
    created_by      UUID NOT NULL REFERENCES users(id),
    created_at      TIMESTAMPTZ DEFAULT now(),
    version         BIGINT NOT NULL DEFAULT 1
);

CREATE INDEX IF NOT EXISTS idx_reminders_workspace ON reminders(workspace_id) WHERE NOT is_deleted;
CREATE INDEX IF NOT EXISTS idx_reminders_status ON reminders(workspace_id, status, scheduled_date);

-- Recurring Bills
CREATE TABLE IF NOT EXISTS recurring_bills (
    id              UUID PRIMARY KEY,
    workspace_id    UUID REFERENCES workspaces(id) ON DELETE CASCADE,
    title           TEXT NOT NULL CHECK (char_length(trim(title)) > 0),
    category        TEXT NOT NULL CHECK (category IN (
        'rent','electricity','internet','gas','groceries','cleaning','water','other'
    )),
    total_paisa     BIGINT NOT NULL CHECK (total_paisa > 0),
    currency_code   TEXT DEFAULT 'PKR',
    frequency       TEXT NOT NULL DEFAULT 'monthly'
                    CHECK (frequency IN ('monthly','biweekly','weekly')),
    due_day         INTEGER NOT NULL CHECK (due_day BETWEEN 1 AND 31),
    next_due_date   DATE NOT NULL,
    notes           TEXT,
    is_deleted      BOOLEAN DEFAULT FALSE,
    created_by      UUID NOT NULL REFERENCES users(id),
    created_at      TIMESTAMPTZ DEFAULT now(),
    updated_at      TIMESTAMPTZ DEFAULT now(),
    version         BIGINT NOT NULL DEFAULT 1
);

CREATE INDEX IF NOT EXISTS idx_bills_workspace ON recurring_bills(workspace_id) WHERE NOT is_deleted;

-- Recurring Bill Members
CREATE TABLE IF NOT EXISTS recurring_bill_members (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    bill_id         UUID NOT NULL REFERENCES recurring_bills(id) ON DELETE CASCADE,
    person_id       UUID NOT NULL REFERENCES persons(id),
    share_paisa     BIGINT NOT NULL,
    currency_code   TEXT DEFAULT 'PKR',
    is_paid         BOOLEAN DEFAULT FALSE,
    paid_date       TIMESTAMPTZ,
    payment_method  TEXT,
    reference_note  TEXT,
    UNIQUE(bill_id, person_id)
);

-- Category Budgets
CREATE TABLE IF NOT EXISTS category_budgets (
    id              UUID PRIMARY KEY,
    workspace_id    UUID REFERENCES workspaces(id) ON DELETE CASCADE,
    category        TEXT NOT NULL,
    month           INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
    year            INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
    limit_paisa     BIGINT NOT NULL CHECK (limit_paisa > 0),
    currency_code   TEXT DEFAULT 'PKR',
    alert_threshold NUMERIC(3,2) NOT NULL DEFAULT 0.80,
    is_deleted      BOOLEAN DEFAULT FALSE,
    created_by      UUID NOT NULL REFERENCES users(id),
    created_at      TIMESTAMPTZ DEFAULT now(),
    updated_at      TIMESTAMPTZ DEFAULT now(),
    version         BIGINT NOT NULL DEFAULT 1,
    UNIQUE(workspace_id, category, month, year)
);

CREATE INDEX IF NOT EXISTS idx_budgets_workspace ON category_budgets(workspace_id) WHERE NOT is_deleted;
