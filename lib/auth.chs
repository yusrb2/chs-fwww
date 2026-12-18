# lib/auth.chs - Password Hashing, Verification, & Authentication Guard Pipeline
#
# Security notes:
# - Uses OpenSSL PBKDF2-HMAC-SHA256 (`openssl kdf`) with 100,000 iterations and a
#   fresh 128-bit cryptographic random salt per password via shell-free `capture exec`
#   ([E006] compliant; passes plain password safely via `-kdfopt pass:...` without `/bin/sh`).
# - Output format: `pbkdf2-sha256$100000$<32-hex-salt>$<64-hex-derived-key>`.
# - Authentication state (`auth_login` / `auth_logout` / `require_auth`) is stored per
#   signed `session_id()` under `logs/.auth_<sid>` outside `public/` without global `mut`.

import "./fwww.chs"
import "./session.chs"
import "./log.chs"

# Normalize colon-separated OpenSSL hex output to lowercase hexadecimal text.
# @param  raw_hex  TEXT  Hex output formatted by OpenSSL (`AA:BB:...`).
# @return TEXT Lowercase continuous hex digest string.
# @pure
task auth_clean_hex(raw_hex: TEXT) -> TEXT:
    no_colons: replace ":" with "" in [raw_hex]
    trimmed: trim [no_colons]
    return lower [trimmed]

# Compute PBKDF2-HMAC-SHA256 derived key hex using OpenSSL without shell interpolation.
# @param  plain  TEXT  Plaintext password input.
# @param  salt   TEXT  Hexadecimal salt string.
# @param  iters  TEXT  Decimal iteration count (e.g. "100000").
# @return TEXT 64-character lowercase hex key, or "" if derivation fails.
task auth_derive_pbkdf2(plain: TEXT, salt: TEXT, iters: TEXT) -> TEXT:
    capture exec ["openssl", "kdf", "-keylen", "32", "-kdfopt", "digest:SHA256", "-kdfopt", "pass:[plain]", "-kdfopt", "salt:[salt]", "-kdfopt", "iter:[iters]", "PBKDF2"] -> [raw_dk] or:
        return ""
    return call auth_clean_hex([raw_dk])

# Hash a plaintext password with a random 16-byte salt and 100,000 PBKDF2 iterations.
# Store only the returned encoded hash string in your database—never plaintext passwords.
# @param  plain  TEXT  User plaintext password.
# @return TEXT Encoded hash string `pbkdf2-sha256$100000$<salt>$<hash>`, or "" on error.
# @example
# hashed: call password_hash("correct-horse-battery-staple")
task password_hash(plain: TEXT) -> TEXT:
    capture exec ["openssl", "rand", "-hex", "16"] -> [raw_salt] or:
        return ""
    salt: trim [raw_salt] |> lower
    if not ([salt] matches "^[0-9a-f]{32}$"):
        return ""
    iters: "100000"
    dk_hex: call auth_derive_pbkdf2([plain], [salt], [iters])
    if [dk_hex] is empty:
        return ""
    return "pbkdf2-sha256$[iters]$[salt]$[dk_hex]"

# Verify a plaintext password against a stored `pbkdf2-sha256` hash string.
# Validates stored algorithm metadata and salt format before re-deriving the key.
# @param  plain   TEXT  Candidate plaintext password submitted by the user.
# @param  hashed  TEXT  Stored hash string produced by `password_hash()`.
# @return FLAG `true` when the derived key matches the stored hash cleanly.
# @example
# valid: call password_verify([submitted_pw], [stored_hash])
task password_verify(plain: TEXT, hashed: TEXT) -> FLAG:
    parts: split [hashed] by "$"
    calc count of [parts] -> [n]
    if [n] != 4:
        return false
    get [parts][0] -> [alg] or:
        return false
    get [parts][1] -> [iters] or:
        return false
    get [parts][2] -> [salt] or:
        return false
    get [parts][3] -> [expected_raw] or:
        return false
    if [alg] is not "pbkdf2-sha256":
        return false
    if not ([iters] matches "^[0-9]{4,7}$"):
        return false
    if not ([salt] matches "^[0-9a-f]{16,64}$"):
        return false
    expected_hex: lower [expected_raw]
    if not ([expected_hex] matches "^[0-9a-f]{64}$"):
        return false
    computed_hex: call auth_derive_pbkdf2([plain], [salt], [iters])
    if [computed_hex] is empty:
        return false
    return [computed_hex] is [expected_hex]

# Mark the active signed session as authenticated for `user_id`.
# @param  user_id  NUMBER  Positive numeric user ID from database.
# @return FLAG `true` if authentication session state was persisted cleanly.
# @example
# _ok: call auth_login([uid])
task auth_login(user_id: NUMBER) -> FLAG:
    if [user_id] <= 0:
        return false
    sid: call session_id()
    if not ([sid] matches "^[0-9a-f]{32}$"):
        return false
    run exec ["mkdir", "-p", "logs"] or skip
    auth_path: "logs/.auth_[sid]"
    write "[user_id]" to [auth_path] or:
        call log_error("auth", "Failed persisting session login marker")
        return false
    call log_info("auth", "User ID [user_id] signed in")
    return true

# Clear the authentication state bound to the active session.
# @return void
# @example
# call auth_logout()
task auth_logout():
    sid: call session_id()
    if not ([sid] matches "^[0-9a-f]{32}$"):
        return
    auth_path: "logs/.auth_[sid]"
    if [auth_path] exists:
        run exec ["rm", "-f", [auth_path]] or skip
    role_path: "logs/.role_[sid]"
    if [role_path] exists:
        run exec ["rm", "-f", [role_path]] or skip
    call log_info("auth", "Session signed out")

# Return the authenticated numeric user ID for the active session, or `0` if anonymous.
# @return NUMBER Positive user ID when logged in, or `0`.
task auth_current_user_id() -> NUMBER:
    sid: call session_id()
    if not ([sid] matches "^[0-9a-f]{32}$"):
        return 0
    auth_path: "logs/.auth_[sid]"
    if [auth_path] does not exist:
        return 0
    read text from [auth_path] -> [raw_uid] or:
        return 0
    clean_uid: trim [raw_uid]
    to number [clean_uid] -> [uid] or:
        return 0
    if [uid] <= 0:
        return 0
    return [uid]

# Enforce authenticated HTML access via guard clause: logs, sets PRG flash, redirects `/login`.
# @return FLAG `true` if authenticated; `false` after issuing `303 See Other` to `/login`.
# @example
# if not (call require_auth()): return
task require_auth() -> FLAG:
    uid: call auth_current_user_id()
    if [uid] > 0:
        return true
    call log_info("auth", "Blocked unauthenticated HTML access; redirecting to /login")
    call flash_set("error", "Please sign in first.")
    call redirect("/login")
    return false

# Enforce authenticated API/JSON access: returns `401 Unauthorized` JSON payload if guest.
# @return FLAG `true` if authenticated; `false` after sending `401` JSON response.
# @example
# if not (call require_auth_json()): return
task require_auth_json() -> FLAG:
    uid: call auth_current_user_id()
    if [uid] > 0:
        return true
    call log_info("auth", "Rejected unauthenticated JSON request with 401")
    call render_json(401, "{\"ok\":false,\"error\":\"Unauthorized\"}")
    return false

# Bind a role name (e.g. "admin", "member") to the active signed session.
# @param  role  TEXT  Role identifier stored outside `public/`.
# @return FLAG `true` when role state was persisted cleanly.
# @example
# _ok: call auth_set_role("admin")
task auth_set_role(role: TEXT) -> FLAG:
    clean_role: trim [role] |> lower
    if [clean_role] is empty:
        return false
    sid: call session_id()
    if not ([sid] matches "^[0-9a-f]{32}$"):
        return false
    run exec ["mkdir", "-p", "logs"] or skip
    role_path: "logs/.role_[sid]"
    write [clean_role] to [role_path] or:
        return false
    return true

# Return the role bound to the active session, or `"guest"` if unset.
# @return TEXT Lowercase role name.
task auth_current_role() -> TEXT:
    sid: call session_id()
    if not ([sid] matches "^[0-9a-f]{32}$"):
        return "guest"
    role_path: "logs/.role_[sid]"
    if [role_path] does not exist:
        return "guest"
    read text from [role_path] -> [raw_role] or:
        return "guest"
    clean: trim [raw_role] |> lower
    if [clean] is empty:
        return "guest"
    return [clean]

# Compare `current_role` against `required_role` cleanly (trimmed, case-insensitive).
# @pure
# @param  current_role   TEXT  Role assigned to the caller.
# @param  required_role  TEXT  Role required by the route or action.
# @return FLAG `true` when both roles are non-empty and match case-insensitively.
# @example
# allowed: call has_role("Admin", "admin")
task has_role(current_role: TEXT, required_role: TEXT) -> FLAG:
    cur: trim [current_role] |> lower
    req: trim [required_role] |> lower
    if [cur] is empty or [req] is empty:
        return false
    return [cur] is [req]

# Enforce authenticated HTML access and verify the session has `required_role`.
# Calls `require_auth()` first; on role mismatch logs via `log_error("auth", ...)` and
# renders `403 Forbidden` via `render_error(403, "Insufficient role")`.
# @param  required_role  TEXT  Required role name (e.g. "admin").
# @return FLAG `true` if authorized; `false` after emitting `303` or `403` response.
# @example
# if not (call require_role("admin")): return
task require_role(required_role: TEXT) -> FLAG:
    if not (call require_auth()):
        return false
    cur_role: call auth_current_role()
    if call has_role([cur_role], [required_role]):
        return true
    call log_error("auth", "Insufficient role: required=[required_role] actual=[cur_role]")
    call render_error(403, "Insufficient role")
    return false

# Enforce authenticated JSON API access and verify the session has `required_role`.
# Returns `401` if unauthenticated or `403` JSON if role does not match.
# @param  required_role  TEXT  Required role name (e.g. "admin").
# @return FLAG `true` if authorized; `false` after emitting `401` or `403` JSON.
# @example
# if not (call require_role_json("admin")): return
task require_role_json(required_role: TEXT) -> FLAG:
    if not (call require_auth_json()):
        return false
    cur_role: call auth_current_role()
    if call has_role([cur_role], [required_role]):
        return true
    call log_error("auth", "Insufficient role for JSON API: required=[required_role] actual=[cur_role]")
    call render_json(403, "{\"ok\":false,\"error\":\"Forbidden: insufficient role\"}")
    return false
