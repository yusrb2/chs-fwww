# lib/session.chs - Signed Cookie Sessions, PRG Flash Messages, & CSRF Protection
#
# Architecture notes (No Global `mut`, Parallel-Safe CGI):
# - Existing visitors are authenticated via HMAC-signed cookie `fwww_sid=<sid>.<sig>`
#   backed by `APP_SECRET` in `.env` (`HttpOnly; SameSite=Lax; Path=/`).
# - First-time visitors derive a deterministic per-process opaque `sid` from
#   `/proc/self/stat` `(pid, starttime)` keyed with `APP_SECRET`, so every call
#   inside one request (`session_id`, `csrf_token`, `flash_set`, `Set-Cookie`) agrees
#   without module-level mutable state (`[E011]`) and stays isolated under concurrency.

import "./log.chs"

# Clean colon-delimited OpenSSL hex output into lowercase hex characters.
# @param  raw_hex  TEXT  Hex bytes from OpenSSL CLI.
# @return TEXT Lowercase hex string.
# @pure
task sess_clean_hex(raw_hex: TEXT) -> TEXT:
    no_colons: replace ":" with "" in [raw_hex]
    trimmed: trim [no_colons]
    return lower [trimmed]

# Escape raw HTML metacharacters inside flash notification banners.
# @param  raw  TEXT  Untrusted flash text.
# @return TEXT Safe HTML text.
# @pure
task sess_html_escape(raw: TEXT) -> TEXT:
    s1: replace "&" with "&amp;" in [raw]
    s2: replace "<" with "&lt;" in [s1]
    s3: replace ">" with "&gt;" in [s2]
    s4: replace "\"" with "&quot;" in [s3]
    return replace "'" with "&#39;" in [s4]

# Compute a 32-char lowercase keyed MAC using an explicitly supplied `secret`.
# Avoids re-reading `.env` multiple times inside a single request pass.
# @param  payload  TEXT  Message string to sign.
# @param  secret   TEXT  HMAC secret loaded from `.env` or environment.
# @return TEXT 32-character hex signature.
task sess_sign_with(payload: TEXT, secret: TEXT) -> TEXT:
    capture exec ["openssl", "kdf", "-keylen", "16", "-kdfopt", "digest:SHA256", "-kdfopt", "pass:[secret]", "-kdfopt", "salt:[payload]", "-kdfopt", "iter:1", "PBKDF2"] -> [raw_mac] or:
        return "00000000000000000000000000000000"
    mac: call sess_clean_hex([raw_mac])
    if not ([mac] matches "^[0-9a-f]{32}$"):
        return "00000000000000000000000000000000"
    return [mac]

# Compute a 32-char lowercase keyed MAC using `APP_SECRET` from `.env`.
# @param  payload  TEXT  Message string to sign.
# @return TEXT 32-character hex signature.
task sess_sign(payload: TEXT) -> TEXT:
    secret: call log_read_env("APP_SECRET", "chs-fwww-dev-secret-change-me")
    return call sess_sign_with([payload], [secret])

# Derive a unique per-CGI-process token seed from Linux `/proc/self/stat`.
# @return TEXT String `"<pid>:<starttime>"` unique to this process invocation.
task sess_proc_identity() -> TEXT:
    read text from "/proc/self/stat" -> [stat_raw] or:
        return "0:0"
    parts: split [stat_raw] by " "
    get [parts][0] -> [pid_txt] or:
        return "0:0"
    get [parts][21] -> [start_txt] or:
        return "[pid_txt]:0"
    return "[pid_txt]:[start_txt]"

# Extract and verify `fwww_sid` cookie pair (`sid\x1fsig`) using `secret` without re-reading `.env`.
# Strictly validates `^[0-9a-f]{32}$` on both `sid` and `sig` to block path or cookie injection.
# @param  secret  TEXT  HMAC signing key.
# @return TEXT `"<sid>\x1f<sig>"` if valid, or "" if missing or tampered.
task sess_cookie_pair_with(secret: TEXT) -> TEXT:
    env "HTTP_COOKIE" -> [cookie_hdr] or:
        return ""
    if [cookie_hdr] is empty:
        return ""
    crumbs: split [cookie_hdr] by ";"
    each item in [crumbs]:
        trimmed: trim [item]
        skip if not ([trimmed] starts with "fwww_sid=")
        val_raw: replace "fwww_sid=" with "" in [trimmed]
        parts: split [val_raw] by "."
        calc count of [parts] -> [n]
        skip if [n] != 2
        get [parts][0] -> [cand_sid] or skip
        get [parts][1] -> [cand_sig] or skip
        skip if not ([cand_sid] matches "^[0-9a-f]{32}$")
        skip if not ([cand_sig] matches "^[0-9a-f]{32}$")
        expected_sig: call sess_sign_with([cand_sid], [secret])
        if [cand_sig] is [expected_sig]:
            return "[cand_sid]\x1f[cand_sig]"
    return ""

# Extract and verify the signed `fwww_sid` cookie from `HTTP_COOKIE` if present.
# @return TEXT Verified 32-hex session ID, or "" if missing or tampered.
task sess_from_cookie() -> TEXT:
    secret: call log_read_env("APP_SECRET", "chs-fwww-dev-secret-change-me")
    pair: call sess_cookie_pair_with([secret])
    if [pair] is empty:
        return ""
    parts: split [pair] by "\x1f"
    get [parts][0] -> [sid] or:
        return ""
    return [sid]

# Return the active verified 32-hex session ID for the current HTTP request.
# Reuses an existing verified cookie or generates a fresh per-request session ID.
# @return TEXT 32-character hexadecimal session identifier.
# @example
# sid: call session_id()
task session_id() -> TEXT:
    existing: call sess_from_cookie()
    if [existing] is not empty:
        return [existing]
    proc_id: call sess_proc_identity()
    return call sess_sign("sid:[proc_id]")

# Initialize session handling for the incoming request and return its session ID.
# @return TEXT Verified or newly derived 32-hex session identifier.
# @example
# _sid: call session_init()
task session_init() -> TEXT:
    return call session_id()

# Format `Set-Cookie` for an already computed `(sid, sig)` pair.
# @param  sid  TEXT  Verified 32-hex session ID.
# @param  sig  TEXT  Verified 32-hex HMAC signature.
# @return TEXT Complete `Set-Cookie: ...` HTTP header line.
# @pure
task session_cookie_for(sid: TEXT, sig: TEXT) -> TEXT:
    return "Set-Cookie: fwww_sid=[sid].[sig]; HttpOnly; SameSite=Lax; Path=/"

# Format the HTTP `Set-Cookie` header for `fwww_sid` with security flags enabled.
# @return TEXT Complete `Set-Cookie: ...` header line without trailing newline.
task session_cookie_header() -> TEXT:
    secret: call log_read_env("APP_SECRET", "chs-fwww-dev-secret-change-me")
    pair: call sess_cookie_pair_with([secret])
    if [pair] is not empty:
        parts: split [pair] by "\x1f"
        get [parts][0] -> [existing_sid] or:
            return ""
        get [parts][1] -> [existing_sig] or:
            return ""
        return call session_cookie_for([existing_sid], [existing_sig])
    proc_id: call sess_proc_identity()
    sid: call sess_sign_with("sid:[proc_id]", [secret])
    sig: call sess_sign_with([sid], [secret])
    return call session_cookie_for([sid], [sig])

# Retrieve and immediately delete the one-time flash message for an explicit session ID.
# @param  sid  TEXT  Validated 32-hex session identifier.
# @return TEXT Escaped HTML flash banner or empty string.
task flash_take_for(sid: TEXT) -> TEXT:
    if not ([sid] matches "^[0-9a-f]{32}$"):
        return ""
    flash_path: "logs/.flash_[sid]"
    if [flash_path] does not exist:
        return ""
    read text from [flash_path] -> [raw_flash] or:
        return ""
    run exec ["rm", "-f", [flash_path]] or skip
    trimmed: trim [raw_flash]
    if [trimmed] is empty:
        return ""
    parts: split [trimmed] by "\t"
    get [parts][0] -> [kind_raw] or:
        return ""
    get [parts][1] -> [msg_raw] or:
        return ""
    safe_kind: call sess_html_escape([kind_raw])
    safe_msg: call sess_html_escape([msg_raw])
    return "<div class=\"flash flash-[safe_kind]\" role=\"status\">[safe_msg]</div>"

# Build cookie header, CSRF token, and flash HTML banner in one single-secret pass.
# Eliminates duplicate `.env` reads and duplicate `session_id()` derivations per render.
# @return TEXT Unit-separated record `"<cookie_hdr>\x1f<csrf_tok>\x1f<flash_html>"`.
task session_render_bundle() -> TEXT:
    secret: call log_read_env("APP_SECRET", "chs-fwww-dev-secret-change-me")
    pair: call sess_cookie_pair_with([secret])
    mut sid: ""
    mut sig: ""
    if [pair] is not empty:
        parts: split [pair] by "\x1f"
        get [parts][0] -> [p_sid] or:
            sid = ""
        get [parts][1] -> [p_sig] or:
            sig = ""
        sid = [p_sid]
        sig = [p_sig]
    if [sid] is empty:
        proc_id: call sess_proc_identity()
        sid = call sess_sign_with("sid:[proc_id]", [secret])
        sig = call sess_sign_with([sid], [secret])
    cookie_hdr: call session_cookie_for([sid], [sig])
    csrf_tok: call sess_sign_with("csrf:[sid]", [secret])
    flash_html: call flash_take_for([sid])
    return "[cookie_hdr]\x1f[csrf_tok]\x1f[flash_html]"

# Store a one-time PRG flash notification (`success`, `error`, or `info`) for this session.
# @param  kind     TEXT  Banner style kind ("success", "error", or "info").
# @param  message  TEXT  Human-readable flash notification message.
# @return void
# @example
# call flash_set("success", "Pengguna baru berhasil disimpan.")
task flash_set(kind: TEXT, message: TEXT):
    sid: call session_id()
    if not ([sid] matches "^[0-9a-f]{32}$"):
        return
    mut clean_kind: "info"
    low_kind: trim [kind] |> lower
    if [low_kind] is "success" or [low_kind] is "error":
        clean_kind = [low_kind]
    s1: replace "\r" with "" in [message]
    s2: replace "\n" with " " in [s1]
    clean_msg: replace "\t" with " " in [s2]
    run exec ["mkdir", "-p", "logs"] or skip
    flash_path: "logs/.flash_[sid]"
    write "[clean_kind]\t[clean_msg]" to [flash_path] or:
        call log_error("session", "Failed writing flash file")

# Retrieve and immediately delete the one-time flash message for the active session.
# Returns an escaped HTML banner `<div class="flash flash-...">...</div>` or "".
# @return TEXT Escaped HTML flash banner ready for `{{flash}}`, or empty string.
# @example
# banner: call flash_take()
task flash_take() -> TEXT:
    sid: call session_id()
    return call flash_take_for([sid])

# Generate the CSRF token tied cryptographically to the active session ID.
# @return TEXT 32-hex per-session CSRF token for `<input type="hidden" name="_csrf">`.
# @example
# token: call csrf_token()
task csrf_token() -> TEXT:
    sid: call session_id()
    return call sess_sign("csrf:[sid]")

# Verify that a submitted form `_csrf` token matches the active session CSRF token.
# @param  submitted_token  TEXT  Raw `_csrf` field received from POST form body.
# @return FLAG `true` when `submitted_token` is valid 32-hex and matches session token.
# @example
# if not (call csrf_verify([token])): ...
task csrf_verify(submitted_token: TEXT) -> FLAG:
    clean: trim [submitted_token]
    if not ([clean] matches "^[0-9a-f]{32}$"):
        return false
    expected: call csrf_token()
    return [clean] is [expected]

# Remove expired per-session flash and auth marker files older than `max_age_sec`.
# Prevents unbounded inode growth in `logs/` when invoked via `./fwww cleanup`.
# @param  max_age_sec  NUMBER  Maximum session file age in seconds (<= 0 defaults to 86400).
# @return NUMBER Total number of expired session/flash files removed.
# @example
# removed: call session_cleanup(86400)
task session_cleanup(max_age_sec: NUMBER) -> NUMBER:
    if "logs" does not exist:
        return 0
    mut age: [max_age_sec]
    if [age] <= 0:
        age = 86400
    capture exec ["date", "+%s"] -> [now_raw] or:
        return 0
    clean_now: trim [now_raw]
    to number [clean_now] -> [now_epoch] or:
        return 0
    cutoff: [now_epoch] - [age]
    entries: files in "logs"
    mut deleted: 0
    each fname in [entries]:
        skip if not ([fname] starts with ".flash_" or [fname] starts with ".auth_")
        fpath: "logs/[fname]"
        capture exec ["stat", "-c", "%Y", [fpath]] -> [mt_raw] or skip
        clean_mt: trim [mt_raw]
        to number [clean_mt] -> [mtime] or skip
        skip if [mtime] >= [cutoff]
        run exec ["rm", "-f", [fpath]] or skip
        deleted += 1
    return [deleted]
