CREATE TABLE IF NOT EXISTS fd_iam_tenants (tenant_id TEXT PRIMARY KEY, revision INTEGER NOT NULL DEFAULT 0, state_json TEXT NOT NULL, created_at TEXT NOT NULL);
