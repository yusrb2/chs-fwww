# lib/log.chs - Structured Application Logger for chs-fwww
#
# Writes single-line ISO-8601 structured logs to `LOG_PATH` from `.env`
# (default `./logs/app.log`) or falls back to `/dev/stderr`, ensuring stdout
# CGI HTTP responses are never corrupted.

# Read a configuration value from process env first, falling back to `.env`.
# Keeps `lib/log.chs` free of circular imports.
# @param  key       TEXT  Environment key name (e.g. "LOG_PATH").
# @param  fallback  TEXT  Default value if env and `.env` are missing.
# @return TEXT Trimmed configured string value or `fallback`.
task log_read_env(key: TEXT, fallback: TEXT) -> TEXT:
    env [key] or "" -> [proc_val]
    trimmed_proc: trim [proc_val]
    if [trimmed_proc] is not empty:
        return [trimmed_proc]
    if ".env" does not exist:
        return [fallback]
    read text from ".env" -> [env_raw] or:
        return [fallback]
    lines: split [env_raw] by "\n"
    each raw_line in [lines]:
        clean: trim [raw_line]
        skip if [clean] is empty or [clean] starts with "#"
        skip if not ([clean] starts with "[key]=")
        val: replace "[key]=" with "" in [clean]
        trimmed_val: trim [val]
        if [trimmed_val] is empty:
            return [fallback]
        return [trimmed_val]
    return [fallback]

# Obtain current UTC timestamp formatted in ISO-8601 via shell-free `date`.
# @return TEXT Timestamp string like "2026-12-17T16:00:00Z".
task log_timestamp() -> TEXT:
    capture exec ["date", "-u", "+%Y-%m-%dT%H:%M:%SZ"] -> [ts] or:
        return "1970-01-01T00:00:00Z"
    clean_ts: trim [ts]
    if [clean_ts] is empty:
        return "1970-01-01T00:00:00Z"
    return [clean_ts]

# Sanitize text so single-line structured log entries cannot inject forged lines.
# @param  raw  TEXT  Unescaped log field string.
# @return TEXT Single-line normalized string.
task log_clean_field(raw: TEXT) -> TEXT:
    s1: replace "\r" with "" in [raw]
    s2: replace "\n" with "\\n" in [s1]
    return replace "\t" with " " in [s2]

# Read and sanitize the current request's `X-Request-Id` from `HTTP_X_REQUEST_ID`.
# @return TEXT Sanitized request ID string, or "-" when absent.
task log_request_id() -> TEXT:
    env "HTTP_X_REQUEST_ID" or "" -> [raw_id]
    clean: call log_clean_field([raw_id]) |> trim
    if [clean] is empty:
        return "-"
    return [clean]

# Append a structured log entry line to `LOG_PATH`, creating `logs/` when needed.
# Automatically includes `req_id=<X-Request-Id>` for end-to-end request tracing.
# @param  level    TEXT  Log severity level ("INFO" or "ERROR").
# @param  context  TEXT  Logical component name (e.g. "csrf", "db", "users_create").
# @param  message  TEXT  Event summary text.
# @return void
task log_write(level: TEXT, context: TEXT, message: TEXT):
    ts: call log_timestamp()
    req_id: call log_request_id()
    safe_ctx: call log_clean_field([context])
    safe_msg: call log_clean_field([message])
    line: "[[ts]] [[level]] [[safe_ctx]] req_id=[req_id] [safe_msg]\n"
    log_path: call log_read_env("LOG_PATH", "./logs/app.log")
    if [log_path] starts with "./logs/" or [log_path] starts with "logs/":
        run exec ["mkdir", "-p", "logs"] or skip
    append [line] to [log_path] or:
        append [line] to "/dev/stderr" or skip

# Record an informational operational event in structured single-line log format.
# @param  context  TEXT  Subsystem or handler context identifier.
# @param  message  TEXT  Structured event description.
# @return void
# @example
# call log_info("users_create", "Created new user record")
task log_info(context: TEXT, message: TEXT):
    call log_write("INFO", [context], [message])

# Record an application or security error event without polluting CGI stdout.
# @param  context  TEXT  Subsystem or handler context identifier.
# @param  message  TEXT  Failure diagnostics for operators.
# @return void
# @example
# call log_error("csrf", "Rejected request with invalid CSRF token")
task log_error(context: TEXT, message: TEXT):
    call log_write("ERROR", [context], [message])
