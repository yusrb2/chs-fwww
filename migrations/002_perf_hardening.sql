-- Migration 002: SQLite performance, concurrency, and rate-limit storage hardening.
-- WAL mode is persistent in the database file and removes most SQLITE_BUSY errors.
PRAGMA journal_mode = WAL;

CREATE INDEX IF NOT EXISTS idx_users_name ON users (name);
CREATE INDEX IF NOT EXISTS idx_users_created_at ON users (created_at);

CREATE TABLE IF NOT EXISTS _rate_limits (
    bucket TEXT PRIMARY KEY,
    hits INTEGER NOT NULL,
    reset_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_rate_limits_reset_at ON _rate_limits (reset_at);
