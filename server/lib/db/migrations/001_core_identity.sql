-- ============================================================
-- MIGRATION 001: Core Identity & Workspace Tables
-- ============================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- Users (maps to Firebase/Supabase Auth UID)
CREATE TABLE IF NOT EXISTS users (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    auth_provider_id TEXT NOT NULL UNIQUE,
    display_name    TEXT NOT NULL CHECK (char_length(trim(display_name)) > 0),
    email           TEXT UNIQUE,
    phone           TEXT,
    avatar_url      TEXT,
    timezone        TEXT DEFAULT 'Asia/Karachi',
    is_active       BOOLEAN DEFAULT TRUE,
    created_at      TIMESTAMPTZ DEFAULT now(),
    updated_at      TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_users_auth ON users(auth_provider_id);
CREATE INDEX IF NOT EXISTS idx_users_email ON users(email);

-- Workspaces
CREATE TABLE IF NOT EXISTS workspaces (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name            TEXT NOT NULL CHECK (char_length(trim(name)) > 0),
    type            TEXT NOT NULL DEFAULT 'personal'
                    CHECK (type IN ('personal','household','rental','freelance','business')),
    color           TEXT NOT NULL DEFAULT '#0F766E',
    description     TEXT,
    owner_id        UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    is_archived     BOOLEAN DEFAULT FALSE,
    created_at      TIMESTAMPTZ DEFAULT now(),
    updated_at      TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_workspaces_owner ON workspaces(owner_id);

-- Workspace Role Enum
DO $$ BEGIN
    CREATE TYPE workspace_role AS ENUM ('owner', 'admin', 'editor', 'viewer');
EXCEPTION
    WHEN duplicate_object THEN NULL;
END $$;

-- Workspace Memberships (RBAC)
CREATE TABLE IF NOT EXISTS workspace_memberships (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id    UUID NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    user_id         UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    role            workspace_role NOT NULL DEFAULT 'viewer',
    invited_by      UUID REFERENCES users(id),
    invited_at      TIMESTAMPTZ DEFAULT now(),
    accepted_at     TIMESTAMPTZ,
    is_active       BOOLEAN DEFAULT TRUE,
    created_at      TIMESTAMPTZ DEFAULT now(),
    updated_at      TIMESTAMPTZ DEFAULT now(),
    UNIQUE(workspace_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_memberships_workspace ON workspace_memberships(workspace_id);
CREATE INDEX IF NOT EXISTS idx_memberships_user ON workspace_memberships(user_id);

-- Workspace Invitations (pending)
CREATE TABLE IF NOT EXISTS workspace_invitations (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id    UUID NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    invited_email   TEXT,
    invited_phone   TEXT,
    invite_code     TEXT NOT NULL UNIQUE DEFAULT encode(gen_random_bytes(6), 'hex'),
    role            workspace_role NOT NULL DEFAULT 'editor',
    invited_by      UUID NOT NULL REFERENCES users(id),
    expires_at      TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '7 days'),
    accepted_by     UUID REFERENCES users(id),
    accepted_at     TIMESTAMPTZ,
    revoked_at      TIMESTAMPTZ,
    created_at      TIMESTAMPTZ DEFAULT now(),
    CHECK (invited_email IS NOT NULL OR invited_phone IS NOT NULL),
    CHECK (role IN ('editor', 'viewer'))
);

CREATE INDEX IF NOT EXISTS idx_invitations_code ON workspace_invitations(invite_code);
CREATE INDEX IF NOT EXISTS idx_invitations_workspace ON workspace_invitations(workspace_id);

-- Application Runtime Role (Unprivileged, Subject to Row-Level Security)
DO $$ BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'udharbook_app') THEN
        BEGIN
            CREATE ROLE udharbook_app WITH LOGIN PASSWORD 'udharbook_app_pw'
                NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
        EXCEPTION
            WHEN insufficient_privilege THEN NULL;
            WHEN duplicate_object THEN NULL;
        END;
    END IF;
END $$;
