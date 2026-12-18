-- Down migration 002: remove performance indexes and rate-limit storage.
DROP INDEX IF EXISTS idx_rate_limits_reset_at;
DROP TABLE IF EXISTS _rate_limits;
DROP INDEX IF EXISTS idx_users_created_at;
DROP INDEX IF EXISTS idx_users_name;
