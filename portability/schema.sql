-- Apply only to a newly provisioned synthetic staging database, never production.
BEGIN;
CREATE SCHEMA IF NOT EXISTS foodify_synthetic;
REVOKE ALL ON SCHEMA foodify_synthetic FROM PUBLIC;
CREATE TABLE IF NOT EXISTS foodify_synthetic.fd_environment (
 singleton SMALLINT PRIMARY KEY CHECK(singleton=1),
 purpose TEXT NOT NULL CHECK(purpose='synthetic-preview'),
 version INTEGER NOT NULL CHECK(version=1)
);
INSERT INTO foodify_synthetic.fd_environment(singleton,purpose,version)
VALUES(1,'synthetic-preview',1) ON CONFLICT(singleton) DO NOTHING;
CREATE TABLE IF NOT EXISTS foodify_synthetic.fd_workspaces (
 owner_id TEXT PRIMARY KEY, revision INTEGER NOT NULL DEFAULT 0 CHECK(revision>=0),
 state_json TEXT NOT NULL, created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS foodify_synthetic.fd_sessions (
 token_hash TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES foodify_synthetic.fd_workspaces(owner_id),
 persona TEXT NOT NULL CHECK(persona IN ('Consumer','Sponsor','Food company','Merchant','Institution','Administrator','AI operations')),
 created_at TEXT NOT NULL, expires_at BIGINT NOT NULL
);
CREATE INDEX IF NOT EXISTS fd_sessions_owner ON foodify_synthetic.fd_sessions(owner_id);
CREATE TABLE IF NOT EXISTS foodify_synthetic.fd_iam_tenants (
 tenant_id TEXT PRIMARY KEY, revision INTEGER NOT NULL DEFAULT 0 CHECK(revision>=0),
 state_json TEXT NOT NULL, created_at TEXT NOT NULL
);
REVOKE ALL ON ALL TABLES IN SCHEMA foodify_synthetic FROM PUBLIC;
COMMIT;
-- Separate runtime DB role: grant only USAGE, SELECT marker, and SELECT/INSERT/UPDATE/DELETE
-- on the three application tables; never grant CREATE, owner or superuser rights.
