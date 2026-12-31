CREATE TABLE IF NOT EXISTS fd_workspaces (owner_id TEXT PRIMARY KEY, revision INTEGER NOT NULL DEFAULT 0, state_json TEXT NOT NULL, created_at TEXT NOT NULL);
--> statement-breakpoint
CREATE TABLE IF NOT EXISTS fd_sessions (token_hash TEXT PRIMARY KEY, owner_id TEXT NOT NULL REFERENCES fd_workspaces(owner_id), persona TEXT NOT NULL CHECK(persona IN ('Consumer','Sponsor','Food company','Merchant','Institution','Administrator','AI operations')), created_at TEXT NOT NULL, expires_at INTEGER NOT NULL);
--> statement-breakpoint
CREATE INDEX IF NOT EXISTS fd_sessions_owner ON fd_sessions(owner_id);
