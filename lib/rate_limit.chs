# lib/rate_limit.chs - Atomic SQLite Fixed-Window Rate Limiter
#
# Stores hit counters in `_rate_limits (bucket TEXT PRIMARY KEY, hits INTEGER, reset_at INTEGER)`
# (created by `migrations/002_perf_hardening.sql`). Each check is ONE atomic
# `INSERT ... ON CONFLICT DO UPDATE ... RETURNING hits` statement, so concurrent CGI
# processes cannot race between a read and a write.

import "./fwww.chs"
import "./log.chs"

# Return current UNIX epoch timestamp in whole seconds via shell-free `date +%s`.
# @return NUMBER Current UNIX epoch seconds (>= 0).
task rate_now_epoch() -> NUMBER:
    capture exec ["date", "+%s"] -> [raw_ts] or:
        return 0
    clean: trim [raw_ts]
    to number [clean] -> [ts] or:
        return 0
    return [ts]

# Read a strictly positive integer setting from env/.env, falling back safely.
# Rejects empty, non-numeric, zero, and negative values.
# @param  key       TEXT    Configuration key (e.g. "RATE_LIMIT_MAX").
# @param  fallback  NUMBER  Positive default used when the value is missing or invalid.
# @return NUMBER Positive configured integer or `fallback`.
task rate_cfg_number(key: TEXT, fallback: NUMBER) -> NUMBER:
    raw: call read_env_config([key], "")
    if [raw] is empty:
        return [fallback]
    to number [raw] -> [parsed] or:
        return [fallback]
    if [parsed] <= 0:
        return [fallback]
    return [parsed]

# Ensure the `_rate_limits` table exists (fallback for databases not yet migrated).
# @return FLAG `true` when table creation/check succeeds.
task rate_ensure_table() -> FLAG:
    sql: TEXT = "CREATE TABLE IF NOT EXISTS _rate_limits (bucket TEXT PRIMARY KEY, hits INTEGER NOT NULL, reset_at INTEGER NOT NULL);"
    return call db_exec([sql])

# Atomically register one hit for `bucket_key` and return the resulting hit counter.
# @param  bucket_key  TEXT    Stable rate-limit key.
# @param  now         NUMBER  Current epoch seconds.
# @param  win         NUMBER  Window length in seconds.
# @return NUMBER Hit count within the active window, or `0` if the database call failed.
task rate_hit(bucket_key: TEXT, now: NUMBER, win: NUMBER) -> NUMBER:
    new_reset: [now] + [win]
    sql: TEXT = "INSERT INTO _rate_limits (bucket, hits, reset_at) VALUES (?, 1, ?) ON CONFLICT(bucket) DO UPDATE SET hits = CASE WHEN reset_at <= ? THEN 1 ELSE hits + 1 END, reset_at = CASE WHEN reset_at <= ? THEN ? ELSE reset_at END RETURNING hits;"
    params: [[bucket_key], "[new_reset]", "[now]", "[now]", "[new_reset]"]
    rows: call db_query_params([sql], [params])
    get [rows][0] -> [rec] or:
        return 0
    fields: call split_fields([rec])
    get [fields][0] -> [hits_txt] or:
        return 0
    to number [hits_txt] -> [hits] or:
        return 0
    return [hits]

# Check and increment the request quota for `bucket_key` within `window_sec` seconds.
# Logs via `log_error("rate_limit", ...)` and returns `false` when the quota is exceeded
# so handlers can respond with `429 Too Many Requests`. Database failures fail open.
# @param  bucket_key    TEXT    Stable rate-limit key (e.g. "users_create:127.0.0.1").
# @param  max_requests  NUMBER  Maximum allowed requests per window (<= 0 reads RATE_LIMIT_MAX).
# @param  window_sec    NUMBER  Window duration in seconds (<= 0 reads RATE_LIMIT_WINDOW_SEC).
# @return FLAG `true` if the request is within quota, `false` if the limit is exceeded.
# @example
# if not (call rate_limit_check("users_create:[ip]", 0, 0)): ...
task rate_limit_check(bucket_key: TEXT, max_requests: NUMBER, window_sec: NUMBER) -> FLAG:
    mut limit: [max_requests]
    if [limit] <= 0:
        limit = call rate_cfg_number("RATE_LIMIT_MAX", 20)
    mut win: [window_sec]
    if [win] <= 0:
        win = call rate_cfg_number("RATE_LIMIT_WINDOW_SEC", 60)
    now: call rate_now_epoch()
    mut hits: call rate_hit([bucket_key], [now], [win])
    if [hits] <= 0:
        _ensured: call rate_ensure_table()
        hits = call rate_hit([bucket_key], [now], [win])
    if [hits] <= 0:
        call log_error("rate_limit", "Rate limiter storage unavailable; failing open")
        return true
    if [hits] > [limit]:
        call log_error("rate_limit", "Rate limit exceeded for bucket: [bucket_key] ([hits]/[limit])")
        return false
    return true

# Remove expired rate-limit entries (`reset_at < now_epoch`) from `_rate_limits`.
# Safe for periodic invocation via `./fwww cleanup` on cron or systemd timers.
# @param  now_epoch  NUMBER  Current UNIX epoch timestamp in seconds (<= 0 reads clock).
# @return NUMBER Count of deleted expired rate-limit rows.
# @example
# purged: call rate_limit_cleanup(0)
task rate_limit_cleanup(now_epoch: NUMBER) -> NUMBER:
    if not (call rate_ensure_table()):
        return 0
    mut cutoff: [now_epoch]
    if [cutoff] <= 0:
        cutoff = call rate_now_epoch()
    cnt_sql: TEXT = "SELECT COUNT(*) FROM _rate_limits WHERE reset_at < ?;"
    rows: call db_query_params([cnt_sql], ["[cutoff]"])
    get [rows][0] -> [rec] or:
        return 0
    fields: call split_fields([rec])
    get [fields][0] -> [cnt_txt] or:
        return 0
    to number [cnt_txt] -> [expired_count] or:
        return 0
    if [expired_count] <= 0:
        return 0
    del_sql: TEXT = "DELETE FROM _rate_limits WHERE reset_at < ?;"
    if not (call db_exec_params([del_sql], ["[cutoff]"])):
        return 0
    return [expired_count]
