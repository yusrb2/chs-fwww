# lib/fwww.chs - Core Infrastructure & CGI Transport Abstraction for chs-fwww
#
# Architectural boundary:
# - Modules under `features/`, `models/`, and `core/` MUST NOT read `/dev/stdin`,
#   inspect CGI environment variables (`REQUEST_METHOD`, `PATH_INFO`, `QUERY_STRING`),
#   or emit HTTP headers directly via `show`.
# - All HTTP transport I/O is isolated in Section 4 below so migrating from CGI
#   to FastCGI, SCGI, or a persistent HTTP server requires zero edits in `features/`.

import "./log.chs"
import "./session.chs"
import "std/io"
import "std/utf8"
import "std/time"

# -----------------------------------------------------------------------------
# 1. Security: SQL Escaping, HTML Escaping, & URL Decoding
# -----------------------------------------------------------------------------

# Strip ASCII unit/record separator bytes (\x1f, \x1e) from text.
# Prevents user input from forging column or row boundaries in structured DB output.
# @param  raw  TEXT  Untrusted input string.
# @return TEXT Sanitized string with control separators removed.
# @pure
task strip_record_seps(raw: TEXT) -> TEXT:
    no_us: replace "\x1f" with "" in [raw]
    return replace "\x1e" with "" in [no_us]

# Escape single quotes in raw text as an educational fallback before SQL literal use.
# Production queries in `models/` and `features/` should use `db_query_params` or `db_exec_params`.
# @param  raw  TEXT  Raw text to place inside SQL single quotes.
# @return TEXT SQL-escaped string safe for single-quoted literals.
# @example
# safe_name: call sql_escape("O'Reilly")
# @pure
task sql_escape(raw: TEXT) -> TEXT:
    no_cr: replace "\r" with "" in [raw]
    clean: call strip_record_seps([no_cr])
    return replace "'" with "''" in [clean]

# Escape HTML special characters in untrusted text to prevent XSS injection.
# Ampersands are replaced first to avoid double-encoding subsequent entities.
# @param  raw  TEXT  Untrusted string destined for HTML output.
# @return TEXT HTML-entity encoded string safe inside HTML text and attributes.
# @example
# safe: call html_escape("<script>alert(1)</script>")
# @pure
task html_escape(raw: TEXT) -> TEXT:
    s1: replace "&" with "&amp;" in [raw]
    s2: replace "<" with "&lt;" in [s1]
    s3: replace ">" with "&gt;" in [s2]
    s4: replace "\"" with "&quot;" in [s3]
    return replace "'" with "&#39;" in [s4]

# Decode common percent-encoded sequences from URL query strings and form bodies.
# Percent-literal `%25` is decoded last so doubly encoded sequences stay intact.
# @param  raw  TEXT  URL-encoded form or query fragment.
# @return TEXT Decoded UTF-8 text string.
# @pure
task url_decode(raw: TEXT) -> TEXT:
    no_nul: replace "%00" with "" in [raw]
    s_sp: replace "+" with " " in [no_nul]
    s_20: replace "%20" with " " in [s_sp]
    s_21: replace "%21" with "!" in [s_20]
    s_22: replace "%22" with "\"" in [s_21]
    s_23: replace "%23" with "#" in [s_22]
    s_24: replace "%24" with "$" in [s_23]
    s_26: replace "%26" with "&" in [s_24]
    s_27: replace "%27" with "'" in [s_26]
    s_28: replace "%28" with "(" in [s_27]
    s_29: replace "%29" with ")" in [s_28]
    s_2b: replace "%2B" with "+" in [s_29]
    s_2bl: replace "%2b" with "+" in [s_2b]
    s_2c: replace "%2C" with "," in [s_2bl]
    s_2f: replace "%2F" with "/" in [s_2c]
    s_2fl: replace "%2f" with "/" in [s_2f]
    s_3a: replace "%3A" with ":" in [s_2fl]
    s_3al: replace "%3a" with ":" in [s_3a]
    s_3b: replace "%3B" with ";" in [s_3al]
    s_3c: replace "%3C" with "<" in [s_3b]
    s_3cl: replace "%3c" with "<" in [s_3c]
    s_3d: replace "%3D" with "=" in [s_3cl]
    s_3dl: replace "%3d" with "=" in [s_3d]
    s_3e: replace "%3E" with ">" in [s_3dl]
    s_3el: replace "%3e" with ">" in [s_3e]
    s_3f: replace "%3F" with "?" in [s_3el]
    s_40: replace "%40" with "@" in [s_3f]
    s_5b: replace "%5B" with "[" in [s_40]
    s_5d: replace "%5D" with "]" in [s_5b]
    s_5f: replace "%5F" with "_" in [s_5d]
    s_7c: replace "%7C" with "|" in [s_5f]
    s_7cl: replace "%7c" with "|" in [s_7c]
    s_09: replace "%09" with "\t" in [s_7cl]
    s_0d: replace "%0D" with "" in [s_09]
    s_0a: replace "%0A" with "\n" in [s_0d]
    return replace "%25" with "%" in [s_0a]

# -----------------------------------------------------------------------------
# 2. Environment Configuration (.env) & Database Connection
# -----------------------------------------------------------------------------

# Extract the value segment after the first `=` delimiter in a KEY=VALUE string.
# Preserves any additional `=` characters appearing inside the value itself.
# @param  pair  TEXT  Encoded `key=value` segment.
# @return TEXT Extracted raw value or empty string if missing.
# @pure
task extract_kv_value(pair: TEXT) -> TEXT:
    parts: split [pair] by "="
    mut acc: ""
    mut idx: 0
    each part in [parts]:
        if [idx] == 1:
            acc = [part]
        if [idx] > 1:
            acc = "[acc]=[part]"
        idx += 1
    return [acc]

# Read a configuration setting from process environment first, falling back to `.env`.
# Allows isolated CLI tests and container overrides without mutating `.env`.
# @param  target_key    TEXT  Environment key name (e.g. "DB_DRIVER", "APP_ENV").
# @param  fallback_val  TEXT  Default value returned if env, `.env`, and key are absent.
# @return TEXT Trimmed value from process env, `.env`, or `fallback_val`.
task read_env_config(target_key: TEXT, fallback_val: TEXT) -> TEXT:
    env [target_key] or "" -> [proc_val]
    trimmed_proc: trim [proc_val]
    if [trimmed_proc] is not empty:
        return [trimmed_proc]
    if ".env" does not exist:
        return [fallback_val]
    read text from ".env" -> [env_raw] or:
        return [fallback_val]
    env_lines: split [env_raw] by "\n"
    each raw_line in [env_lines]:
        clean_line: trim [raw_line]
        skip if [clean_line] is empty or [clean_line] starts with "#"
        skip if not ([clean_line] starts with "[target_key]=")
        val_part: call extract_kv_value([clean_line])
        return trim [val_part]
    return [fallback_val]

# Return the normalized runtime mode configured via `APP_ENV` ("development" or "production").
# @return TEXT Normalized environment mode string (defaults to "development").
# @example
# mode: call app_env()
task app_env() -> TEXT:
    raw_mode: call read_env_config("APP_ENV", "development")
    low_mode: lower [raw_mode]
    if [low_mode] is "production":
        return "production"
    return "development"

# Return `true` when `APP_ENV` is set to `"production"`.
# @return FLAG `true` in production mode, `false` in development mode.
# @example
# if call is_production(): ...
task is_production() -> FLAG:
    mode: call app_env()
    return [mode] is "production"

# Read `DB_DRIVER` and `DB_TARGET` from `.env` in a single file pass when needed.
# @param  drv_in  TEXT  Driver already resolved from env (or "").
# Compose a libpq/libmysqlclient key-value DSN string with sensible defaults.
# @pure
# @param  drv   TEXT  Normalized driver ("postgres" or "mysql").
# @param  host  TEXT  Database host (defaults to "127.0.0.1").
# @param  port  TEXT  Database port (defaults to "5432" or "3306").
# @param  name  TEXT  Database name (defaults to "chs_fwww").
# @param  user  TEXT  Database username.
# @param  pass  TEXT  Database password.
# @return TEXT Space-separated `host=... port=... dbname=... user=... password=...` DSN.
task build_network_dsn(drv: TEXT, host: TEXT, port: TEXT, name: TEXT, user: TEXT, pass: TEXT) -> TEXT:
    mut h: [host]
    if [h] is empty:
        h = "127.0.0.1"
    mut p: [port]
    if [p] is empty and [drv] is "postgres":
        p = "5432"
    if [p] is empty:
        p = "3306"
    mut dbn: [name]
    if [dbn] is empty:
        dbn = "chs_fwww"
    return "host=[h] port=[p] dbname=[dbn] user=[user] password=[pass]"

# Load `(DB_DRIVER, DB_TARGET)` and connection DSN fields in a single `.env` pass.
# For `postgres` / `mysql`, composes `host=... port=... dbname=... user=... password=...`
# when `DB_HOST` or `DB_NAME` is configured, falling back to `DB_TARGET`.
# @param  drv_in  TEXT  Driver already resolved from env (or "").
# @param  tgt_in  TEXT  Target already resolved from env (or "").
# @return TEXT Unit-separated `"<driver>\x1f<target_or_dsn>"` pair.
task read_db_pair_file(drv_in: TEXT, tgt_in: TEXT) -> TEXT:
    mut drv: [drv_in]
    mut tgt: [tgt_in]
    mut host: ""
    mut port: ""
    mut name: ""
    mut user: ""
    mut pass: ""
    each raw_line in file ".env" or skip:
        clean: trim [raw_line]
        skip if [clean] is empty or [clean] starts with "#"
        if [drv] is empty and [clean] starts with "DB_DRIVER=":
            drv_val: call extract_kv_value([clean])
            drv = trim [drv_val] |> lower
        if [tgt] is empty and [clean] starts with "DB_TARGET=":
            tgt_val: call extract_kv_value([clean])
            tgt = trim [tgt_val]
        if [clean] starts with "DB_HOST=":
            host_v: call extract_kv_value([clean])
            host = trim [host_v]
        if [clean] starts with "DB_PORT=":
            port_v: call extract_kv_value([clean])
            port = trim [port_v]
        if [clean] starts with "DB_NAME=":
            name_v: call extract_kv_value([clean])
            name = trim [name_v]
        if [clean] starts with "DB_USER=":
            user_v: call extract_kv_value([clean])
            user = trim [user_v]
        if [clean] starts with "DB_PASS=":
            pass_v: call extract_kv_value([clean])
            pass = trim [pass_v]
    if [drv] is empty:
        drv = "sqlite"
    if ([drv] is "postgres" or [drv] is "mysql") and ([host] is not empty or [name] is not empty):
        dsn: call build_network_dsn([drv], [host], [port], [name], [user], [pass])
        return "[drv]\x1f[dsn]"
    if [tgt] is empty:
        tgt = "app.db"
    return "[drv]\x1f[tgt]"

# Load `(DB_DRIVER, DB_TARGET)` in a single `.env` pass (honoring process env overrides).
# Eliminates repeated `.env` disk reads inside query/exec paths.
# @return TEXT Unit-separated `"<driver>\x1f<target>"` pair.
task read_db_pair() -> TEXT:
    env "DB_DRIVER" or "" -> [e_drv]
    env "DB_TARGET" or "" -> [e_tgt]
    drv: trim [e_drv] |> lower
    tgt: trim [e_tgt]
    if [drv] is not empty and [tgt] is not empty:
        return "[drv]\x1f[tgt]"
    if ".env" exists:
        return call read_db_pair_file([drv], [tgt])
    mut final_drv: [drv]
    mut final_tgt: [tgt]
    if [final_drv] is empty:
        final_drv = "sqlite"
    if [final_tgt] is empty:
        final_tgt = "app.db"
    return "[final_drv]\x1f[final_tgt]"

# Return the normalized lowercase database driver configured in `.env`.
# @return TEXT Configured driver name ("sqlite", "postgres", or "mysql").
task db_driver() -> TEXT:
    return call read_env_config("DB_DRIVER", "sqlite") |> lower

# Return the database target path or connection string configured in `.env`.
# @return TEXT Configured target (defaults to "app.db").
task db_target() -> TEXT:
    return call read_env_config("DB_TARGET", "app.db")

# Validate database settings (`DB_DRIVER` and `DB_TARGET`) in a single pass.
# @return FLAG `true` when a supported driver and non-empty target are configured.
# @example
# ok: call connect_db()
task connect_db() -> FLAG:
    pair: call read_db_pair()
    parts: split [pair] by "\x1f"
    get [parts][0] -> [driver] or:
        return false
    get [parts][1] -> [target] or:
        return false
    if [target] is empty:
        return false
    if [driver] is "sqlite" or [driver] is "postgres" or [driver] is "mysql":
        return true
    return false

# -----------------------------------------------------------------------------
# 3. Explicit Parameterized Database Primitives (?) & Transactions
# -----------------------------------------------------------------------------

# Build an isolated SQLite parameter binding statement (`temp.sqlite_parameters`).
# Separates SQL structure (`?`) from bound values to prevent SQL injection structurally.
# @param  params  LIST<TEXT>  Positional parameter values bound to `?1`, `?2`, ...
# @return TEXT SQL command initializing `temp.sqlite_parameters` before execution.
# @pure
task build_sqlite_bind_sql(params: LIST<TEXT>) -> TEXT:
    calc count of [params] -> [n]
    if [n] <= 0:
        return "SELECT 1 WHERE 0;"
    mut tuples: ""
    mut pos: 1
    each pval in [params]:
        safe_val: call sql_escape([pval])
        item: "('?[pos]', '[safe_val]')"
        if [pos] == 1:
            tuples = [item]
        else:
            tuples = "[tuples], [item]"
        pos += 1
    return "REPLACE INTO temp.sqlite_parameters(key, value) VALUES [tuples];"

# Format a single parameter as an escaped SQL string literal for non-SQLite drivers.
# @param  raw_p             TEXT  Untrusted parameter string.
# @param  escape_backslash  FLAG  Set `true` for MySQL default backslash rules.
# @return TEXT Single-quoted escaped SQL literal.
# @pure
task format_sql_param(raw_p: TEXT, escape_backslash: FLAG) -> TEXT:
    esc_base: call sql_escape([raw_p])
    if [escape_backslash]:
        esc_bs: replace "\\" with "\\\\" in [esc_base]
        return "'[esc_bs]'"
    return "'[esc_base]'"

# Bind positional `?` placeholders sequentially for Postgres and MySQL drivers.
# @param  sql               TEXT        SQL query containing `?` placeholders.
# @param  params            LIST<TEXT>  Ordered parameter values.
# @param  escape_backslash  FLAG        Whether backslashes should be doubled.
# @return TEXT Bound SQL command string.
# @pure
task bind_ordered_sql(sql: TEXT, params: LIST<TEXT>, escape_backslash: FLAG) -> TEXT:
    calc count of [params] -> [pcount]
    if [pcount] <= 0:
        return [sql]
    parts: split [sql] by "?"
    mut out: ""
    mut idx: 0
    each seg in [parts]:
        out = "[out][seg]"
        if [idx] < [pcount]:
            get [params][idx] -> [raw_p] or skip
            lit_param: call format_sql_param([raw_p], [escape_backslash])
            out = "[out][lit_param]"
        idx += 1
    return [out]

# Pack positional query parameters into a single ASCII `\x1f`-delimited string.
# @param  params  LIST<TEXT>  Positional parameter values.
# @return TEXT Unit-separated parameter payload.
# @pure
task pack_params_us(params: LIST<TEXT>) -> TEXT:
    mut packed: ""
    mut idx: 0
    each pval in [params]:
        if [idx] == 0:
            packed = [pval]
        else:
            packed = "[packed]\x1f[pval]"
        idx += 1
    return [packed]

# Check database connectivity (`SELECT 1`) across the configured driver.
# Uses `./fwww_db` when compiled, falling back to CLI client probing.
# @return FLAG `true` if the database responds cleanly.
task db_ping() -> FLAG:
    pair: call read_db_pair()
    parts: split [pair] by "\x1f"
    get [parts][0] -> [driver] or:
        return false
    get [parts][1] -> [target] or:
        return false
    if "./fwww_db" exists:
        run exec ["./fwww_db", "ping", [driver], [target]] or:
            return false
        return true
    if [driver] is "sqlite":
        capture exec ["sqlite3", "-batch", "-noheader", [target], "SELECT 1;"] -> [out] or:
            return false
        return trim [out] is "1"
    if [driver] is "postgres":
        capture exec ["psql", [target], "-t", "-A", "-c", "SELECT 1;"] -> [pg_out] or:
            return false
        return trim [pg_out] is "1"
    if [driver] is "mysql":
        capture exec ["mysql", "-B", "-N", [target], "-e", "SELECT 1;"] -> [my_out] or:
            return false
        return trim [my_out] is "1"
    return false

# Execute a parameterized read query via shell-free `capture exec` ([E006] safe).
# Prefers the compiled `./fwww_db` C driver bridge (`libsqlite3`/`libpq`/`libmariadb`),
# falling back to CLI tools when `./fwww_db` is not built.
# @param  sql     TEXT        Explicit SQL SELECT statement with `?` placeholders.
# @param  params  LIST<TEXT>  Positional arguments bound to `?`.
# @return TEXT Raw structured record stream or empty string on error.
task db_capture_params_raw(sql: TEXT, params: LIST<TEXT>) -> TEXT:
    pair: call read_db_pair()
    parts: split [pair] by "\x1f"
    get [parts][0] -> [driver] or:
        return ""
    get [parts][1] -> [target] or:
        return ""
    if "./fwww_db" exists:
        calc count of [params] -> [pcount]
        packed: call pack_params_us([params])
        capture exec ["./fwww_db", "query-packed", [driver], [target], [sql], "[pcount]", [packed]] -> [c_out] or:
            call log_error("db", "Database query failed via fwww_db ([driver])")
            return ""
        return [c_out]
    if [driver] is "sqlite":
        bind_sql: call build_sqlite_bind_sql([params])
        capture exec ["sqlite3", "-batch", "-noheader", "-ascii", "-cmd", ".timeout 5000", "-cmd", "PRAGMA synchronous = NORMAL;", "-cmd", "PRAGMA foreign_keys = ON;", "-cmd", ".parameter init", "-cmd", [bind_sql], [target], [sql]] -> [sql_out] or:
            call log_error("db", "SQLite query failed")
            return ""
        return [sql_out]
    if [driver] is "postgres":
        bound_pg: call bind_ordered_sql([sql], [params], false)
        capture exec ["psql", [target], "-t", "-A", "-F", "\x1f", "-R", "\x1e", "-c", [bound_pg]] -> [pg_out] or:
            call log_error("db", "PostgreSQL query failed")
            return ""
        return [pg_out]
    if [driver] is "mysql":
        bound_my: call bind_ordered_sql([sql], [params], true)
        capture exec ["mysql", "-B", "-N", [target], "-e", [bound_my]] -> [my_out] or:
            call log_error("db", "MySQL query failed")
            return ""
        my_us: replace "\t" with "\x1f" in [my_out]
        return replace "\n" with "\x1e" in [my_us]
    return ""

# Execute a parameterized SQL SELECT query and return structured row records.
# Use `split_fields(record)` on each item to extract individual column values.
# @param  sql     TEXT        Explicit SQL SELECT query with `?` placeholders.
# @param  params  LIST<TEXT>  Positional parameter values matching `?`.
# @return LIST<TEXT> Structured row records encoded safely against delimiter conflicts.
# @example
# rows: call db_query_params("SELECT id, name FROM users WHERE id = ?;", ["1"])
task db_query_params(sql: TEXT, params: LIST<TEXT>) -> LIST<TEXT>:
    raw_out: call db_capture_params_raw([sql], [params])
    mut rows: []
    if [raw_out] is not empty:
        raw_records: split [raw_out] by "\x1e"
        each rec in [raw_records]:
            skip if [rec] is empty
            add [rec] to [rows]
    return [rows]

# Execute a SQL SELECT query without bound parameters.
# @param  sql  TEXT  Static SQL SELECT query string.
# @return LIST<TEXT> Structured row records.
task db_query(sql: TEXT) -> LIST<TEXT>:
    no_params: LIST<TEXT> = []
    return call db_query_params([sql], [no_params])

# Split one structured row returned by `db_query_params` into column strings.
# @param  record  TEXT  Single record entry from `db_query_params`.
# @return LIST<TEXT> List of raw column values in SELECT order.
# @pure
task split_fields(record: TEXT) -> LIST<TEXT>:
    return split [record] by "\x1f"

# Execute a parameterized write query (INSERT, UPDATE, DELETE) shell-free ([E006]).
# Logs failures to `LOG_PATH` without leaking SQL details to HTTP output.
# @param  sql     TEXT        Explicit SQL statement with `?` placeholders.
# @param  params  LIST<TEXT>  Positional parameter values matching `?`.
# @return FLAG `true` if the database command exited with code 0.
# @example
# ok: call db_exec_params("INSERT INTO users (name, email) VALUES (?, ?);", [[name], [email]])
task db_exec_params(sql: TEXT, params: LIST<TEXT>) -> FLAG:
    pair: call read_db_pair()
    parts: split [pair] by "\x1f"
    get [parts][0] -> [driver] or:
        return false
    get [parts][1] -> [target] or:
        return false
    if "./fwww_db" exists:
        calc count of [params] -> [pcount]
        packed: call pack_params_us([params])
        run exec ["./fwww_db", "exec-packed", [driver], [target], [sql], "[pcount]", [packed]] or:
            call log_error("db", "Database write failed via fwww_db ([driver])")
            return false
        return true
    if [driver] is "sqlite":
        bind_sql: call build_sqlite_bind_sql([params])
        run exec ["sqlite3", "-batch", "-cmd", ".timeout 5000", "-cmd", "PRAGMA synchronous = NORMAL;", "-cmd", "PRAGMA foreign_keys = ON;", "-cmd", ".parameter init", "-cmd", [bind_sql], [target], [sql]] or:
            call log_error("db", "SQLite write failed")
            return false
        return true
    if [driver] is "postgres":
        bound_pg: call bind_ordered_sql([sql], [params], false)
        run exec ["psql", [target], "-v", "ON_ERROR_STOP=1", "-c", [bound_pg]] or:
            call log_error("db", "PostgreSQL write failed")
            return false
        return true
    if [driver] is "mysql":
        bound_my: call bind_ordered_sql([sql], [params], true)
        run exec ["mysql", [target], "-e", [bound_my]] or:
            call log_error("db", "MySQL write failed")
            return false
        return true
    return false

# Execute a write query without bound parameters.
# @param  sql  TEXT  Static SQL write statement.
# @return FLAG `true` on success.
task db_exec(sql: TEXT) -> FLAG:
    no_params: LIST<TEXT> = []
    return call db_exec_params([sql], [no_params])

# Begin a database transaction (intended for persistent connection transports).
# Note: in one-shot CGI CLI mode each invocation closes its DB session on exit;
# use `db_exec_tx(statements)` for atomic multi-statement CGI transactions.
# @return FLAG `true` on success.
task db_begin() -> FLAG:
    return call db_exec("BEGIN;")

# Commit the active database transaction.
# @return FLAG `true` on success.
task db_commit() -> FLAG:
    return call db_exec("COMMIT;")

# Roll back the active database transaction.
# @return FLAG `true` on success.
task db_rollback() -> FLAG:
    return call db_exec("ROLLBACK;")

# Execute multiple SQL write statements atomically within one transaction.
# Wraps statements in `BEGIN IMMEDIATE ... COMMIT` so any error rolls back all writes.
# @param  statements  LIST<TEXT>  Ordered SQL statements to commit together.
# @return FLAG `true` if all statements succeed and commit cleanly.
task db_exec_tx(statements: LIST<TEXT>) -> FLAG:
    driver: call db_driver()
    mut batch_sql: "BEGIN IMMEDIATE;\n"
    if [driver] is "mysql":
        batch_sql = "START TRANSACTION;\n"
    each stmt in [statements]:
        clean_stmt: trim [stmt]
        skip if [clean_stmt] is empty
        batch_sql = "[batch_sql][clean_stmt]\n"
    batch_sql = "[batch_sql]COMMIT;"
    return call db_exec([batch_sql])

# -----------------------------------------------------------------------------
# 4. [CGI TRANSPORT] HTTP Request, Dynamic Routing, Redirect, & Response
# Replace only this section when migrating from CGI to FastCGI/SCGI/HTTP daemon.
# -----------------------------------------------------------------------------

# Normalize a raw URI path by removing query strings and trailing non-root slashes.
# @param  raw_path  TEXT  Raw CGI PATH_INFO or REQUEST_URI string.
# @return TEXT Normalized canonical path starting with "/".
# @pure
task normalize_path(raw_path: TEXT) -> TEXT:
    no_q_parts: split [raw_path] by "?"
    get [no_q_parts][0] -> [path_only] or:
        return "/"
    trimmed: trim [path_only]
    if [trimmed] is empty or [trimmed] is "/":
        return "/"
    if [trimmed] ends with "/":
        parts: split [trimmed] by "/"
        mut out: ""
        each seg in [parts]:
            skip if [seg] is empty
            out = "[out]/[seg]"
        if [out] is empty:
            return "/"
        return [out]
    return [trimmed]

# Return the active HTTP method and normalized path (e.g. "GET /users").
# Isolates CGI `REQUEST_METHOD` / `PATH_INFO` lookup from `features/`.
# @return TEXT Route key formatted as "<METHOD> <path>".
# @example
# current: call route()
task route() -> TEXT:
    env "REQUEST_METHOD" -> [method_raw] or:
        return "GET /"
    method: upper [method_raw]
    env "PATH_INFO" -> [path_info] or:
        return call resolve_uri_route([method])
    if [path_info] is not empty:
        clean_pi: call normalize_path([path_info])
        return "[method] [clean_pi]"
    return call resolve_uri_route([method])

# Fall back to CGI `REQUEST_URI` when the web server leaves `PATH_INFO` empty.
# @param  method  TEXT  Uppercase HTTP method.
# @return TEXT Route key formatted as "<METHOD> <path>".
task resolve_uri_route(method: TEXT) -> TEXT:
    env "REQUEST_URI" -> [req_uri] or:
        return "[method] /"
    clean_uri: call normalize_path([req_uri])
    return "[method] [clean_uri]"

# Compare one pattern segment (`:id` wildcard or literal) with an actual URI segment.
# @param  p_seg  TEXT  Segment from route pattern.
# @param  a_seg  TEXT  Segment from active request path.
# @return FLAG `true` when pattern segment matches the actual path segment.
# @pure
task route_seg_matches(p_seg: TEXT, a_seg: TEXT) -> FLAG:
    if [p_seg] starts with ":":
        return [a_seg] is not empty
    return [p_seg] is [a_seg]

# Supported HTTP methods for exhaustive request validation.
enum HttpMethod:
    GET
    POST
    HEAD
    PUT
    DELETE
    OPTIONS
    OTHER

# Parse an uppercase HTTP method string into an `HttpMethod` enum variant.
# @param  raw  TEXT  HTTP method string (e.g. "GET", "POST").
# @return HttpMethod Parsed method variant.
# @pure
task parse_http_method(raw: TEXT) -> HttpMethod:
    upper_m: upper [raw]
    m: trim [upper_m]
    match [m]:
        "GET" -> return HttpMethod.GET
        "POST" -> return HttpMethod.POST
        "HEAD" -> return HttpMethod.HEAD
        "PUT" -> return HttpMethod.PUT
        "DELETE" -> return HttpMethod.DELETE
        "OPTIONS" -> return HttpMethod.OPTIONS
        _ -> return HttpMethod.OTHER

# Check whether an HTTP method is permitted by the application pipeline.
# Uses exhaustive enum matching without a catch-all arm.
# @param  m  HttpMethod  Parsed HTTP method.
# @return FLAG `true` for supported methods.
# @pure
task method_is_allowed(m: HttpMethod) -> FLAG:
    match [m]:
        HttpMethod.GET -> return true
        HttpMethod.POST -> return true
        HttpMethod.HEAD -> return true
        HttpMethod.PUT -> return false
        HttpMethod.DELETE -> return false
        HttpMethod.OPTIONS -> return true
        HttpMethod.OTHER -> return false

# Format an `HttpMethod` enum variant back into its canonical ASCII name.
# @param  m  HttpMethod  Parsed HTTP method.
# @return TEXT Uppercase method name.
# @pure
task method_name(m: HttpMethod) -> TEXT:
    match [m]:
        HttpMethod.GET -> return "GET"
        HttpMethod.POST -> return "POST"
        HttpMethod.HEAD -> return "HEAD"
        HttpMethod.PUT -> return "PUT"
        HttpMethod.DELETE -> return "DELETE"
        HttpMethod.OPTIONS -> return "OPTIONS"
        HttpMethod.OTHER -> return "OTHER"

# Return the active HTTP method and normalized path (e.g. "GET /users") in one pass.
# @return TEXT Route key formatted as "<METHOD> <path>".
task parse_request_key() -> TEXT:
    return call route()

# Fast-path route matcher against a pre-parsed "<METHOD> <path>" key.
# Checks exact string equality first before splitting dynamic `:id` segments.
# @param  active_key  TEXT  Pre-parsed "<METHOD> <path>" key from `parse_request_key()`.
# @param  pattern     TEXT  Route specification "<METHOD> <path_pattern>".
# @return FLAG `true` when the key matches the static or dynamic route pattern.
# @pure
#[allow(W014)]
task route_matches_key(active_key: TEXT, pattern: TEXT) -> FLAG:
    if [active_key] is [pattern]:
        return true
    if not ([pattern] contains ":"):
        return false
    p_parts: split [pattern] by " "
    a_parts: split [active_key] by " "
    get [p_parts][0] -> [p_method] or:
        return false
    get [p_parts][1] -> [p_path] or:
        return false
    get [a_parts][0] -> [a_method] or:
        return false
    get [a_parts][1] -> [a_path] or:
        return false
    if [p_method] is not [a_method]:
        return false
    p_segs: split [p_path] by "/"
    a_segs: split [a_path] by "/"
    calc count of [p_segs] -> [p_len]
    calc count of [a_segs] -> [a_len]
    if [p_len] != [a_len]:
        return false
    mut idx: 0
    each p_seg in [p_segs]:
        get [a_segs][idx] -> [a_seg] or:
            return false
        if not (call route_seg_matches([p_seg], [a_seg])):
            return false
        idx += 1
    return true

# Match the active request against a static or dynamic route pattern (e.g. "GET /users/:id").
# Supports named parameter placeholders prefixed with `:` without global `mut` state.
# @param  pattern  TEXT  Route specification "<METHOD> <path_pattern>".
# @return FLAG `true` if HTTP method and every path segment match the active request.
# @example
# if call route_match("GET /users/:id"): ...
#[allow(W014)]
task route_match(pattern: TEXT) -> FLAG:
    active: call route()
    p_parts: split [pattern] by " "
    a_parts: split [active] by " "
    get [p_parts][0] -> [p_method] or:
        return false
    get [p_parts][1] -> [p_path] or:
        return false
    get [a_parts][0] -> [a_method] or:
        return false
    get [a_parts][1] -> [a_path] or:
        return false
    if [p_method] is not [a_method]:
        return false
    if [p_path] is "/":
        return [a_path] is "/"
    if not ([p_path] starts with "/") or not ([a_path] starts with "/"):
        return false
    p_segs: split [p_path] by "/"
    a_segs: split [a_path] by "/"
    calc count of [p_segs] -> [plen]
    calc count of [a_segs] -> [alen]
    if [plen] != [alen]:
        return false
    mut idx: 0
    each p_seg in [p_segs]:
        cur: [idx]
        idx += 1
        skip if [cur] == 0
        get [a_segs][cur] -> [a_seg] or:
            return false
        if not (call route_seg_matches([p_seg], [a_seg])):
            return false
    return true

# Parse a positive integer string or return `fallback` on empty/non-positive input.
# @param  s         TEXT    Raw input text.
# @param  fallback  NUMBER  Default positive number when parsing fails.
# @return NUMBER Parsed positive number or `fallback`.
# @pure
task parse_pos_num_or(s: TEXT, fallback: NUMBER) -> NUMBER:
    to number [s] -> [n] or:
        return [fallback]
    if [n] > 0:
        return [n]
    return [fallback]

# Extract a dynamic route parameter value from the active path given `pattern`.
# Returns empty string when the pattern does not match or `name` is absent.
# @param  pattern  TEXT  Route pattern containing `:name` (e.g. "GET /users/:id").
# @param  name     TEXT  Parameter name without leading colon (e.g. "id").
# @return TEXT Extracted URI segment value or empty string.
# @example
# user_id: call route_param("GET /users/:id", "id")
task route_param(pattern: TEXT, name: TEXT) -> TEXT:
    if not (call route_match([pattern])):
        return ""
    active: call route()
    p_parts: split [pattern] by " "
    a_parts: split [active] by " "
    get [p_parts][1] -> [p_path] or:
        return ""
    get [a_parts][1] -> [a_path] or:
        return ""
    p_segs: split [p_path] by "/"
    a_segs: split [a_path] by "/"
    target_tok: ":[name]"
    mut idx: 0
    each p_seg in [p_segs]:
        if [idx] > 0 and [p_seg] is [target_tok]:
            get [a_segs][idx] -> [val] or skip
            return trim [val]
        idx += 1
    return ""

# Read the entire HTTP POST request body stream once per request from `/dev/stdin`.
# Uses no global `mut` cache ([E011] compliant) and no temp files (parallel-safe).
# @return TEXT Raw URL-encoded request body string.
# @example
# body: call read_body()
# Return configured request body size cap in whole bytes (defaults to 1,048,576 bytes).
# @return NUMBER Positive maximum permitted POST body byte length.
task max_body_bytes() -> NUMBER:
    cfg_raw: call read_env_config("UPLOAD_MAX_BYTES", "1048576")
    to number [cfg_raw] -> [parsed] or:
        return 1048576
    if [parsed] <= 0:
        return 1048576
    return [parsed]

# Check whether incoming `CONTENT_LENGTH` exceeds the configured safe body cap.
# @return FLAG `true` when `CONTENT_LENGTH` is numeric and exceeds `max_body_bytes()`.
task is_body_too_large() -> FLAG:
    env "CONTENT_LENGTH" or "" -> [clen_txt]
    clean: trim [clen_txt]
    if [clean] is empty:
        return false
    to number [clean] -> [clen_num] or:
        return false
    limit: call max_body_bytes()
    return [clen_num] > [limit]

# Read the HTTP POST request body stream once per request with strict DoS bounds checking.
# Rejects negative, malformed, or oversized `CONTENT_LENGTH` values without blocking on stdin.
# @return TEXT Raw URL-encoded request body string or "" when empty/rejected.
# @example
# body: call read_body()
task read_body() -> TEXT:
    env "REQUEST_METHOD" -> [method_raw] or:
        return ""
    method: upper [method_raw]
    if [method] is "GET" or [method] is "HEAD":
        return ""
    env "CONTENT_LENGTH" -> [clen_txt] or:
        return call read_stdin_stream()
    clean_len: trim [clen_txt]
    if [clean_len] is empty:
        return ""
    to number [clean_len] -> [clen_num] or:
        call log_error("http", "Rejected malformed CONTENT_LENGTH: [clean_len]")
        return ""
    if [clen_num] <= 0:
        return ""
    limit: call max_body_bytes()
    if [clen_num] > [limit]:
        call log_error("http", "Rejected oversized CONTENT_LENGTH ([clen_num] > [limit] bytes)")
        return ""
    return call read_stdin_stream()

# Read stdin until EOF, returning an empty string if the stream cannot be read.
# @return TEXT Raw bytes read from `/dev/stdin`.
task read_stdin_stream() -> TEXT:
    read text from "/dev/stdin" -> [raw_stdin] or:
        return ""
    return [raw_stdin]

# Extract and decode one named field from an `application/x-www-form-urlencoded` string.
# @param  encoded     TEXT  Raw form body or query string.
# @param  target_key  TEXT  Field name to look up.
# @return TEXT Decoded field value or empty string if absent.
# @pure
task find_urlencoded_field(encoded: TEXT, target_key: TEXT) -> TEXT:
    clean_src: trim [encoded]
    if [clean_src] is empty:
        return ""
    pairs: split [clean_src] by "&"
    each pair in [pairs]:
        skip if [pair] is empty
        kv: split [pair] by "="
        get [kv][0] -> [raw_k] or skip
        decoded_k: call url_decode([raw_k])
        skip if [decoded_k] is not [target_key]
        raw_v: call extract_kv_value([pair])
        return call url_decode([raw_v])
    return ""

# Read one named form field from the body returned by `read_body()`.
# @param  body  TEXT  Raw request body obtained via `read_body()`.
# @param  key   TEXT  Form input `name` attribute.
# @return TEXT Decoded field value or empty string if missing.
# @example
# name: call input_text([body], "name")
# @pure
task input_text(body: TEXT, key: TEXT) -> TEXT:
    return call find_urlencoded_field([body], [key])

# Read one query string parameter from CGI `QUERY_STRING`.
# @param  key  TEXT  Query parameter name.
# @return TEXT Decoded parameter value or empty string if absent.
# @example
# page_raw: call query_param("page")
task query_param(key: TEXT) -> TEXT:
    env "QUERY_STRING" -> [qs] or:
        return ""
    return call find_urlencoded_field([qs], [key])

# Load an HTML template file from `views/` without exposing file I/O to `features/`.
# @param  view_path  TEXT  Relative path to an HTML template (e.g. "views/users/row.html").
# @return TEXT Raw HTML template content or empty string if unreadable.
task load_view(view_path: TEXT) -> TEXT:
    read text from [view_path] -> [tpl] or:
        return ""
    return [tpl]

# Substitute one `{{key}}` placeholder inside an HTML template string.
# @param  tpl         TEXT  HTML template string.
# @param  key         TEXT  Placeholder identifier without braces.
# @param  value_html  TEXT  Escaped text or trusted HTML fragment to inject.
# @return TEXT Updated HTML string.
# @pure
task tpl_replace(tpl: TEXT, key: TEXT, value_html: TEXT) -> TEXT:
    return replace "{{[key]}}" with [value_html] in [tpl]

# Map a numeric HTTP status code to its standard CGI status reason string.
# @param  code  NUMBER  HTTP status code (200, 201, 303, 400, 401, 403, 404, 405, 429, 500).
# @return TEXT Formatted CGI status string (e.g. "429 Too Many Requests").
# @pure
task http_status_text(code: NUMBER) -> TEXT:
    match [code]:
        200 -> return "200 OK"
        201 -> return "201 Created"
        303 -> return "303 See Other"
        400 -> return "400 Bad Request"
        401 -> return "401 Unauthorized"
        403 -> return "403 Forbidden"
        404 -> return "404 Not Found"
        405 -> return "405 Method Not Allowed"
        429 -> return "429 Too Many Requests"
        500 -> return "500 Internal Server Error"
        503 -> return "503 Service Unavailable"
        _ -> return "200 OK"

# Remove CR and LF characters from HTTP header values to prevent CRLF header injection.
# @param  raw  TEXT  Header component string.
# @return TEXT Single-line header-safe string.
# @pure
task sanitize_header_value(raw: TEXT) -> TEXT:
    no_cr: replace "\r" with "" in [raw]
    return replace "\n" with "" in [no_cr]

# Read the client IP address from CGI `REMOTE_ADDR` while hiding transport details from `features/`.
# @return TEXT Normalized client IP address string (defaults to "127.0.0.1").
# @example
# ip: call client_ip()
task client_ip() -> TEXT:
    env "REMOTE_ADDR" -> [addr_raw] or:
        return "127.0.0.1"
    clean_addr: call sanitize_header_value([addr_raw])
    trimmed: trim [clean_addr]
    if [trimmed] is empty:
        return "127.0.0.1"
    return [trimmed]

# Build the standard defense-in-depth HTTP security headers block as one string.
# @return TEXT Multi-line HTTP security headers block.
# @pure
task security_headers_block() -> TEXT:
    return "X-Content-Type-Options: nosniff\nX-Frame-Options: DENY\nReferrer-Policy: strict-origin-when-cross-origin\nContent-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:"

# Emit standard defense-in-depth HTTP security headers exactly once before body separation.
# @return void
task emit_security_headers():
    block: call security_headers_block()
    show "[block]"
    show "Referrer-Policy: strict-origin-when-cross-origin"
    show "Content-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:"

# Build a sanitized `Cache-Control` header line from a caching policy string.
# @pure
# @param  policy  TEXT  Cache-Control directive (e.g. "public, max-age=60").
# @return TEXT Complete `Cache-Control: ...` header line.
task cache_control(policy: TEXT) -> TEXT:
    safe_pol: call sanitize_header_value([policy])
    clean_pol: trim [safe_pol]
    if [clean_pol] is empty:
        return "Cache-Control: no-store, private"
    return "Cache-Control: [clean_pol]"

# Compute a deterministic quoted HTTP ETag for a response payload.
# Uses structural character probe mixing (zero I/O, zero subprocesses).
# @pure
# @param  body  TEXT  Response body content.
# @return TEXT Quoted strong ETag header value (e.g. "\"etag-38912-904\"").
task etag_hash(body: TEXT) -> TEXT:
    probes: ["e", "t", "a", "o", "i", "n", "s", "r", "h", "l", "d", "c", "u", "m", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "<", ">", "/", "=", "\"", ":", " ", "\n"]
    mut h1: 5381
    mut h2: 216613626
    mut weight: 1
    each ch in [probes]:
        segs: split [body] by [ch]
        calc count of [segs] -> [sc]
        h1 = (([h1] * 33) + ([sc] * [weight])) % 2147483647
        h2 = (([h2] * 131) + ([sc] * ([weight] + 7))) % 2147483647
        weight += 3
    return "\"[h1]-[h2]\""

# Read the client's `If-None-Match` header value from CGI environment.
# @return TEXT Trimmed `If-None-Match` header or empty string if absent.
task client_if_none_match() -> TEXT:
    env "HTTP_IF_NONE_MATCH" -> [raw_inm] or:
        return ""
    return call sanitize_header_value([raw_inm]) |> trim

# Return `true` when the incoming `If-None-Match` header matches `etag`.
# Handles weak `W/` prefix and wildcard `*` safely.
# @param  etag  TEXT  Quoted ETag generated by `etag_hash()`.
# @return FLAG `true` if a `304 Not Modified` response should be emitted.
task etag_matches(etag: TEXT) -> FLAG:
    inm: call client_if_none_match()
    if [inm] is empty:
        return false
    if [inm] is "*" or [inm] is [etag]:
        return true
    if [inm] is "W/[etag]":
        return true
    return false

# Return the current request's `X-Request-Id` tracing identifier.
# Reuses valid `HTTP_X_REQUEST_ID` forwarded by `fwww_httpd`, or generates a
# deterministic per-process fallback ID in standalone CGI mode.
# @return TEXT Sanitized request tracing ID (up to 64 safe characters).
# @example
# rid: call request_id()
task request_id() -> TEXT:
    env "HTTP_X_REQUEST_ID" -> [raw_id] or:
        return "req-cgi"
    clean: call sanitize_header_value([raw_id]) |> trim
    if [clean] matches "^[A-Za-z0-9._-]{1,64}$":
        return [clean]
    read text from "/proc/self/stat" -> [stat_raw] or:
        return "req-cgi"
    parts: split [stat_raw] by " "
    get [parts][0] -> [pid_txt] or:
        return "req-cgi"
    return "req-cgi-[pid_txt]"

# Combine CGI headers and body into a single buffered response string.
# @param  headers  TEXT  Newline-separated CGI header lines.
# @param  body     TEXT  Response body payload (empty for 304/303).
# @return TEXT Complete CGI HTTP response ready for single-flush output.
# @pure
task build_cgi_response(headers: TEXT, body: TEXT) -> TEXT:
    if [body] is empty:
        return "[headers]\n"
    return "[headers]\n\n[body]"

# Flush a complete buffered CGI response to stdout in a single `show` call.
# @param  payload  TEXT  Complete response string from `build_cgi_response()`.
# @return void
task flush_response(payload: TEXT):
    show [payload]

# Stream a large response in explicit chunks after emitting the header block once.
# @param  headers  TEXT        Newline-separated CGI header lines.
# @param  chunks   LIST<TEXT>  Pre-chunked body segments (e.g. 8-16 KB each).
# @return void
task send_chunked_stream(headers: TEXT, chunks: LIST<TEXT>):
    show "[headers]\n"
    each chunk in [chunks]:
        show [chunk]

# Emit an HTTP `304 Not Modified` response without a message body.
# @param  etag       TEXT  Strong quoted ETag header value.
# @param  cc_policy  TEXT  Cache-Control policy string.
# @return void
task write_cgi_not_modified(etag: TEXT, cc_policy: TEXT):
    safe_etag: call sanitize_header_value([etag])
    cc_hdr: call cache_control([cc_policy])
    rid: call request_id()
    sec: call security_headers_block()
    hdrs: "Status: 304 Not Modified\nETag: [safe_etag]\n[cc_hdr]\nX-Request-Id: [rid]\n[sec]"
    call flush_response(call build_cgi_response([hdrs], ""))

# Emit an HTTP 303 See Other redirect response with session cookie and security headers.
# Used by POST handlers following the PRG (Post-Redirect-Get) pattern.
# @param  location  TEXT  Relative destination URL path (e.g. "/users").
# @return void
# @example
# call redirect("/users")
task redirect(location: TEXT):
    safe_loc: call sanitize_header_value([location])
    cookie_raw: call session_cookie_header()
    safe_cookie: call sanitize_header_value([cookie_raw])
    rid: call request_id()
    sec: call security_headers_block()
    hdrs: "Status: 303 See Other\nLocation: [safe_loc]\nCache-Control: no-store, private\nX-Request-Id: [rid]\n[safe_cookie]\n[sec]"
    call flush_response(call build_cgi_response([hdrs], ""))

# Emit a JSON HTTP response with CGI headers, `no-store` cache policy, and security headers.
# @param  status     NUMBER  HTTP status code (e.g. 200, 400, 401, 404).
# @param  json_body  TEXT    Serialized JSON response string.
# @return void
# @example
# call render_json(200, "{\"ok\":true}")
task render_json(status: NUMBER, json_body: TEXT):
    status_line: call http_status_text([status])
    cookie_raw: call session_cookie_header()
    safe_cookie: call sanitize_header_value([cookie_raw])
    rid: call request_id()
    sec: call security_headers_block()
    hdrs: "Status: [status_line]\nContent-Type: application/json; charset=utf-8\nCache-Control: no-store, private\nX-Request-Id: [rid]\n[safe_cookie]\n[sec]"
    call flush_response(call build_cgi_response([hdrs], [json_body]))

# Emit a cacheable JSON HTTP response with `ETag` and `304 Not Modified` support.
# @param  status     NUMBER  HTTP status code (typically 200).
# @param  json_body  TEXT    Serialized JSON response string.
# @param  cc_policy  TEXT    Cache-Control policy (e.g. "public, max-age=5").
# @return void
task render_json_cached(status: NUMBER, json_body: TEXT, cc_policy: TEXT):
    etag: call etag_hash([json_body])
    if [status] == 200 and (call etag_matches([etag])):
        call write_cgi_not_modified([etag], [cc_policy])
        return
    status_line: call http_status_text([status])
    cc_hdr: call cache_control([cc_policy])
    rid: call request_id()
    sec: call security_headers_block()
    hdrs: "Status: [status_line]\nContent-Type: application/json; charset=utf-8\nETag: [etag]\n[cc_hdr]\nX-Request-Id: [rid]\n[sec]"
    call flush_response(call build_cgi_response([hdrs], [json_body]))

# Emit standard CGI HTTP HTML headers with provided `cookie_hdr` and security headers.
# Enforces `Cache-Control: no-store, private` so dynamic CSRF/flash pages are never cached.
# @param  status_code  NUMBER  HTTP status code.
# @param  html_body    TEXT    Complete HTML payload to write to stdout.
# @param  cookie_hdr   TEXT    Prepared `Set-Cookie: ...` header line.
# @return void
task write_cgi_response_with(status_code: NUMBER, html_body: TEXT, cookie_hdr: TEXT):
    status_line: call http_status_text([status_code])
    safe_cookie: call sanitize_header_value([cookie_hdr])
    rid: call request_id()
    sec: call security_headers_block()
    hdrs: "Status: [status_line]\nContent-Type: text/html; charset=utf-8\nCache-Control: no-store, private\nX-Request-Id: [rid]\n[safe_cookie]\n[sec]"
    call flush_response(call build_cgi_response([hdrs], [html_body]))

# Begin a lightweight Server-Sent Events (SSE) HTTP stream over non-blocking `epoll`.
# Emits `Content-Type: text/event-stream; charset=utf-8`, `Cache-Control: no-cache`,
# `Connection: keep-alive`, and `X-Request-Id`.
# @return void
# @example
# call sse_begin()
# call sse_send("ping", "ok")
task sse_begin():
    rid: call request_id()
    show "Status: 200 OK"
    show "Content-Type: text/event-stream; charset=utf-8"
    show "Cache-Control: no-cache"
    show "Connection: keep-alive"
    show "X-Request-Id: [rid]"
    call emit_security_headers()
    show ""

# Format and emit a single Server-Sent Events (SSE) message frame (`event:` / `data:`).
# Sanitizes CR/LF from `event_name` and formats multi-line `data` safely.
# @param  event_name  TEXT  Optional SSE event name (pass "" to omit `event:` line).
# @param  data        TEXT  Event payload text.
# @return void
# @example
# call sse_send("status", "connected")
task sse_send(event_name: TEXT, data: TEXT):
    clean_ev: call sanitize_header_value([event_name]) |> trim
    if [clean_ev] is not empty:
        show "event: [clean_ev]"
    no_cr: replace "\r" with "" in [data]
    lines: split [no_cr] by "\n"
    each ln in [lines]:
        show "data: [ln]"
    show ""

# Emit standard CGI HTTP HTML headers with session `Set-Cookie` and security headers.
# @param  status_code  NUMBER  HTTP status code.
# @param  html_body    TEXT    Complete HTML payload to write to stdout.
# @return void
task write_cgi_response(status_code: NUMBER, html_body: TEXT):
    cookie_raw: call session_cookie_header()
    call write_cgi_response_with([status_code], [html_body], [cookie_raw])

# Render a standalone HTML view with automatic `html_escape()` applied to `value`.
# @param  status     NUMBER  HTTP status code.
# @param  view_path  TEXT    Relative path to the view template.
# @param  key        TEXT    Template placeholder name without braces.
# @param  value      TEXT    Raw value automatically HTML-escaped before substitution.
# @return void
task render_view(status: NUMBER, view_path: TEXT, key: TEXT, value: TEXT):
    tpl: call load_view([view_path])
    if [tpl] is empty:
        call log_error("render", "Missing view template: [view_path]")
        call write_cgi_response(500, "<h1>500 Internal Server Error</h1><p>View template not found.</p>")
        return
    bundle: call session_render_bundle()
    bparts: split [bundle] by "\x1f"
    get [bparts][0] -> [cookie_hdr] or:
        return
    get [bparts][1] -> [csrf_tok] or:
        return
    safe_val: call html_escape([value])
    rendered: call tpl_replace([tpl], [key], [safe_val])
    with_csrf: call tpl_replace([rendered], "csrf", [csrf_tok])
    call write_cgi_response_with([status], [with_csrf], [cookie_hdr])

# Render a view wrapped in `views/layout.html` with auto `html_escape()` on `title` and `value`.
# Also populates `{{flash}}` (PRG notification) and `{{csrf}}` automatically.
# @param  status     NUMBER  HTTP status code.
# @param  view_path  TEXT    Relative path to the inner view template.
# @param  title      TEXT    Page title automatically HTML-escaped into `{{title}}`.
# @param  key        TEXT    Inner view placeholder name without braces.
# @param  value      TEXT    Untrusted text automatically HTML-escaped before rendering.
# @return void
# @example
# call render_page(403, "views/message.html", "Forbidden", "msg", "Invalid CSRF token.")
task render_page(status: NUMBER, view_path: TEXT, title: TEXT, key: TEXT, value: TEXT):
    safe_val: call html_escape([value])
    call render_page_html([status], [view_path], [title], [key], [safe_val])

# Render a view wrapped in `views/layout.html` with up to two pre-escaped HTML slots.
# Uses `session_render_bundle()` to fetch cookie, CSRF token, and flash banner in one pass.
# @param  status      NUMBER  HTTP status code.
# @param  view_path   TEXT    Relative path to the inner view template.
# @param  title       TEXT    Page title automatically HTML-escaped into `{{title}}`.
# @param  k1          TEXT    First inner view placeholder name without braces.
# @param  v1_html     TEXT    First pre-escaped HTML fragment.
# @param  k2          TEXT    Optional second placeholder name (pass "" to skip).
# @param  v2_html     TEXT    Second pre-escaped HTML fragment.
# @return void
task render_page_vars(status: NUMBER, view_path: TEXT, title: TEXT, k1: TEXT, v1_html: TEXT, k2: TEXT, v2_html: TEXT):
    view_tpl: call load_view([view_path])
    if [view_tpl] is empty:
        call log_error("render", "Missing view template: [view_path]")
        call write_cgi_response(500, "<h1>500 Internal Server Error</h1><p>View template not found.</p>")
        return
    layout_tpl: call load_view("views/layout.html")
    if [layout_tpl] is empty:
        call log_error("render", "Missing main layout views/layout.html")
        call write_cgi_response(500, "<h1>500 Internal Server Error</h1><p>Main layout not found.</p>")
        return
    bundle: call session_render_bundle()
    bparts: split [bundle] by "\x1f"
    get [bparts][0] -> [cookie_hdr] or:
        return
    get [bparts][1] -> [csrf_tok] or:
        return
    mut flash_html: ""
    calc count of [bparts] -> [blen]
    if [blen] >= 3:
        get [bparts][2] -> [fh_val] or:
            return
        flash_html = [fh_val]
    safe_title: call html_escape([title])
    mut inner_html: call tpl_replace([view_tpl], [k1], [v1_html])
    if [k2] is not empty:
        inner_html = call tpl_replace([inner_html], [k2], [v2_html])
    with_title: call tpl_replace([layout_tpl], "title", [safe_title])
    with_flash: call tpl_replace([with_title], "flash", [flash_html])
    with_content: call tpl_replace([with_flash], "content", [inner_html])
    full_page: call tpl_replace([with_content], "csrf", [csrf_tok])
    call write_cgi_response_with([status], [full_page], [cookie_hdr])

# Render a view wrapped in `views/layout.html` for one pre-escaped HTML fragment (`trusted_html`).
# Automatically injects one-time `flash_take()` into `{{flash}}` and `csrf_token()` into `{{csrf}}`.
# Caller MUST escape every untrusted column via `html_escape()` before composing `trusted_html`.
# @param  status        NUMBER  HTTP status code.
# @param  view_path     TEXT    Relative path to the inner view template.
# @param  title         TEXT    Page title automatically HTML-escaped into `{{title}}`.
# @param  key           TEXT    Inner view placeholder name without braces.
# @param  trusted_html  TEXT    Assembled HTML fragment whose dynamic values are already escaped.
# @return void
# @example
# call render_page_html(200, "views/users/list.html", "Users", "rows", [table_rows])
task render_page_html(status: NUMBER, view_path: TEXT, title: TEXT, key: TEXT, trusted_html: TEXT):
    call render_page_vars([status], [view_path], [title], [key], [trusted_html], "", "")

# Resolve custom error template path for an HTTP status code, falling back to `views/message.html`.
# @param  status  NUMBER  HTTP error status code (403, 404, 429, 500).
# @return TEXT Relative view template path.
task error_view_path(status: NUMBER) -> TEXT:
    candidate: "views/errors/[status].html"
    if [candidate] exists:
        return [candidate]
    return "views/message.html"

# Return user-safe neutral message for an HTTP error code.
# @param  status  NUMBER  HTTP error status code.
# @return TEXT Neutral user-facing message safe for production output.
# @pure
task error_public_message(status: NUMBER) -> TEXT:
    match [status]:
        403 -> return "Access denied. Your CSRF security token is invalid or expired."
        404 -> return "The requested page or resource could not be found."
        429 -> return "Too many requests. Please wait a moment before trying again."
        500 -> return "An unexpected internal error occurred. Please try again later."
        _ -> return "Unable to complete the request."

# Map an HTTP error code to a concise browser `<title>` string.
# @param  status  NUMBER  HTTP error status code.
# @return TEXT Short error title.
# @pure
task error_page_title(status: NUMBER) -> TEXT:
    match [status]:
        403 -> return "403 Forbidden"
        404 -> return "404 Not Found"
        429 -> return "429 Too Many Requests"
        500 -> return "500 Internal Server Error"
        _ -> return "Error"

# Log technical diagnostics via `log_error` and render a custom HTTP error template.
# Hides internal details when `APP_ENV=production`; escapes and shows them in development.
# @param  status            NUMBER  HTTP error status code (403, 404, 429, 500).
# @param  technical_detail  TEXT    Internal diagnostic string logged to `logs/app.log`.
# @return void
# @example
# call render_error(500, "SQLite open error on app.db")
task render_error(status: NUMBER, technical_detail: TEXT):
    call log_error("http_[status]", [technical_detail])
    tpl_path: call error_view_path([status])
    title: call error_page_title([status])
    pub_msg: call error_public_message([status])
    mut display_msg: [pub_msg]
    if not (call is_production()) and [technical_detail] is not empty:
        display_msg = "[pub_msg] — Detail: [technical_detail]"
    call render_page([status], [tpl_path], [title], "msg", [display_msg])

# Render a cacheable HTML page wrapped in `views/layout.html` with `ETag` and `304 Not Modified`.
# Intended for public/read-only pages without per-user CSRF/flash state.
# @param  status     NUMBER  HTTP status code (typically 200).
# @param  view_path  TEXT    Relative path to the inner view template.
# @param  title      TEXT    Page title automatically HTML-escaped into `{{title}}`.
# @param  key        TEXT    Inner view placeholder name without braces.
# @param  value      TEXT    Untrusted text automatically HTML-escaped before substitution.
# @param  cc_policy  TEXT    Cache-Control policy (e.g. "public, max-age=60").
# @return void
task render_cached_page(status: NUMBER, view_path: TEXT, title: TEXT, key: TEXT, value: TEXT, cc_policy: TEXT):
    view_tpl: call load_view([view_path])
    if [view_tpl] is empty:
        call render_error(500, "Missing view template: [view_path]")
        return
    layout_tpl: call load_view("views/layout.html")
    if [layout_tpl] is empty:
        call render_error(500, "Missing main layout views/layout.html")
        return
    safe_title: call html_escape([title])
    safe_val: call html_escape([value])
    inner_html: call tpl_replace([view_tpl], [key], [safe_val])
    with_title: call tpl_replace([layout_tpl], "title", [safe_title])
    with_flash: call tpl_replace([with_title], "flash", "")
    with_content: call tpl_replace([with_flash], "content", [inner_html])
    full_page: call tpl_replace([with_content], "csrf", "")
    etag: call etag_hash([full_page])
    if [status] == 200 and (call etag_matches([etag])):
        call write_cgi_not_modified([etag], [cc_policy])
        return
    status_line: call http_status_text([status])
    cc_hdr: call cache_control([cc_policy])
    rid: call request_id()
    show "Status: [status_line]"
    show "Content-Type: text/html; charset=utf-8"
    show "ETag: [etag]"
    show [cc_hdr]
    show "X-Request-Id: [rid]"
    call emit_security_headers()
    show ""
    show [full_page]

# -----------------------------------------------------------------------------
# 5. Modern Chant Idioms: Enums, Error Propagation, BufWriter, UTF-8, & Contracts
# -----------------------------------------------------------------------------

# Framework-level error domain for explicit Result<T, FwwwErr> propagation.
#[derive(Debug, Eq, Clone)]
enum FwwwErr:
    IO_FAILED
    INVALID_UTF8
    BAD_REQUEST
    NOT_FOUND
    UNAUTHORIZED
    INTERNAL_ERROR
    PAYLOAD_TOO_LARGE
    FORBIDDEN
    METHOD_NOT_ALLOWED
    DB_TX_ERROR

# Closed middleware dispatch set (zero vtable / dynamic dispatch overhead).
#[derive(Debug, Eq, Clone)]
enum MiddlewareKind:
    SECURITY_HEADERS
    CORS_PUBLIC
    NO_CACHE
    REQUEST_TRACE

# Static contract for abstracting HTTP request sources in unit tests.
contract RequestSource:
    task read_method() -> TEXT
    task read_path() -> TEXT

# Validate that an incoming input slice is well-formed UTF-8.
# @param  s  SLICE  Raw input slice.
# @return Result<SLICE, FwwwErr> Validated slice or FwwwErr.INVALID_UTF8.
# @pure
task validate_utf8_input(s: SLICE) -> Result<SLICE, FwwwErr>:
    if not (call utf8_is_valid([s])):
        return Err(FwwwErr.INVALID_UTF8)
    return Ok([s])

# Safely sub-slice a UTF-8 string on codepoint boundaries using `std/utf8`.
# @param  s      SLICE   Input UTF-8 slice.
# @param  start  NUMBER  Start byte offset.
# @param  end    NUMBER  End byte offset.
# @return Result<SLICE, FwwwErr> Checked sub-slice or FwwwErr.INVALID_UTF8.
# @pure
task slice_utf8_input(s: SLICE, start: NUMBER, end: NUMBER) -> Result<SLICE, FwwwErr>:
    sub: call utf8_slice_checked([s], [start], [end]).map_err(FwwwErr.INVALID_UTF8)?
    return Ok([sub])

# Emit a complete HTTP CGI response using stack-allocated `BufWriter` (`std/io`)
# and return unused Arena pages to the OS via `arena_trim()`.
# @param  status        NUMBER  HTTP status code.
# @param  content_type  TEXT    Response MIME type.
# @param  body          TEXT    Response payload.
# @return Result<(), FwwwErr> Ok(()) or FwwwErr.IO_FAILED.
task write_http_buf(status: NUMBER, content_type: TEXT, body: TEXT) -> Result<(), FwwwErr>:
    status_line: call http_status_text([status])
    rid: call request_id()
    ts: call time_now_iso()
    w: call io_stdout_writer()
    defer call io_close([w])
    _w1: call io_write_str([w], "Status: [status_line]\r\n").map_err(FwwwErr.IO_FAILED)?
    _w2: call io_write_str([w], "Content-Type: [content_type]\r\n").map_err(FwwwErr.IO_FAILED)?
    _w3: call io_write_str([w], "X-Request-Id: [rid]\r\n").map_err(FwwwErr.IO_FAILED)?
    _w4: call io_write_str([w], "X-Timestamp: [ts]\r\n").map_err(FwwwErr.IO_FAILED)?
    _w5: call io_write_str([w], "X-Content-Type-Options: nosniff\r\n").map_err(FwwwErr.IO_FAILED)?
    _w6: call io_write_str([w], "\r\n").map_err(FwwwErr.IO_FAILED)?
    _w7: call io_write_str([w], [body]).map_err(FwwwErr.IO_FAILED)?
    _w8: call io_flush([w]).map_err(FwwwErr.IO_FAILED)?
    call arena_trim()
    return Ok(())

# Exhaustive closed-enum middleware header builder (no fallback catch-all).
# @param  kind  MiddlewareKind  Middleware variant to emit.
# @return TEXT HTTP header lines.
# @pure
task apply_middleware(kind: MiddlewareKind) -> TEXT:
    match [kind]:
        MiddlewareKind.SECURITY_HEADERS -> return "X-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\n"
        MiddlewareKind.CORS_PUBLIC -> return "Access-Control-Allow-Origin: *\r\n"
        MiddlewareKind.NO_CACHE -> return "Cache-Control: no-store, max-age=0\r\n"
        MiddlewareKind.REQUEST_TRACE -> return "X-Powered-By: chs-fwww\r\n"
