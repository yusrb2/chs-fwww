# lib/api_auth.chs - Stateless HMAC-Signed API Bearer Tokens
#
# Zero disk / zero database I/O token authentication backed by `APP_SECRET`.
# Token wire format: `<payload_b64url>.<sig_hex>` where payload is `subject|role|exp_epoch`.

import "./fwww.chs"
import "./session.chs"

# Return current UNIX epoch seconds via shell-free `date +%s`.
# @return NUMBER Current UTC epoch timestamp in seconds.
task api_now_epoch() -> NUMBER:
    capture exec ["date", "+%s"] -> [raw_ts] or:
        return 0
    clean_ts: trim [raw_ts]
    to number [clean_ts] -> [epoch] or:
        return 0
    return [epoch]

# Encode a UTF-8 payload string as unpadded URL-safe Base64 (`base64url`).
# @param  raw  TEXT  Plaintext payload string.
# @return TEXT URL-safe Base64 string, or "" on encoding failure.
task api_b64url_encode(raw: TEXT) -> TEXT:
    capture exec ["python3", "-c", "import base64,sys; print(base64.urlsafe_b64encode(sys.argv[1].encode('utf-8')).decode('ascii').rstrip('='), end='')", [raw]] -> [enc] or:
        return ""
    return [enc]

# Decode an unpadded URL-safe Base64 (`base64url`) string back to UTF-8 text.
# @param  b64  TEXT  URL-safe Base64 payload segment.
# @return TEXT Decoded UTF-8 payload string, or "" on malformed input.
task api_b64url_decode(b64: TEXT) -> TEXT:
    capture exec ["python3", "-c", "import base64,sys; s=sys.argv[1]; s+='='*((4-len(s)%4)%4); print(base64.urlsafe_b64decode(s.encode('ascii')).decode('utf-8'), end='')", [b64]] -> [dec] or:
        return ""
    return [dec]

# Constant-time signature equality check using keyed double-MAC comparison.
# @param  sig_a  TEXT  Candidate 32-char hex signature.
# @param  sig_b  TEXT  Expected 32-char hex signature.
# @return FLAG `true` only when both signatures match cleanly.
task api_ct_equal(sig_a: TEXT, sig_b: TEXT) -> FLAG:
    if not ([sig_a] matches "^[0-9a-f]{32}$"):
        return false
    if not ([sig_b] matches "^[0-9a-f]{32}$"):
        return false
    mac_a: call sess_sign([sig_a])
    mac_b: call sess_sign([sig_b])
    return [mac_a] is [mac_b] and [sig_a] is [sig_b]

# Strip delimiter and control characters from token claim fields.
# @pure
# @param  raw  TEXT  Raw claim value (`subject` or `role`).
# @return TEXT Sanitized single-line claim without `|`, CR, LF, or NUL.
task api_clean_claim(raw: TEXT) -> TEXT:
    s1: replace "|" with "" in [raw]
    s2: replace "\r" with "" in [s1]
    s3: replace "\n" with "" in [s2]
    return replace "\x00" with "" in [s3] |> trim

# Issue a stateless HMAC-SHA256 signed Bearer token (`<payload_b64>.<sig_hex>`).
# Uses `API_TOKEN_TTL_SECONDS` from `.env` (default 86400) when `ttl_seconds <= 0`.
# @param  subject      TEXT    Authenticated user or client identifier.
# @param  role         TEXT    Role claim (e.g. "admin", "member").
# @param  ttl_seconds  NUMBER  Token lifetime in seconds (`<= 0` uses `.env` default).
# @return TEXT Signed Bearer token string, or "" on error.
# @example
# tok: call api_token_issue("user-7", "admin", 3600)
task api_token_issue(subject: TEXT, role: TEXT, ttl_seconds: NUMBER) -> TEXT:
    clean_sub: call api_clean_claim([subject])
    if [clean_sub] is empty:
        return ""
    mut clean_role: call api_clean_claim([role])
    if [clean_role] is empty:
        clean_role = "member"
    mut ttl: [ttl_seconds]
    if [ttl] <= 0:
        ttl_raw: call read_env_config("API_TOKEN_TTL_SECONDS", "86400")
        to number [ttl_raw] -> [parsed_ttl] or:
            ttl = 86400
        if [parsed_ttl] > 0:
            ttl = [parsed_ttl]
        else:
            ttl = 86400
    now: call api_now_epoch()
    if [now] <= 0:
        return ""
    exp: [now] + [ttl]
    payload: "[clean_sub]|[clean_role]|[exp]"
    b64: call api_b64url_encode([payload])
    if [b64] is empty:
        return ""
    sig: call sess_sign([b64])
    return "[b64].[sig]"

# Verify a stateless Bearer token signature and expiration timestamp.
# Returns the decoded `"subject|role|exp_epoch"` payload if valid, or `""` otherwise.
# @param  token  TEXT  Bearer token `<payload_b64>.<sig_hex>`.
# @return TEXT Decoded payload string when valid and unexpired, or `""`.
# @example
# payload: call api_token_verify([tok])
task api_token_verify(token: TEXT) -> TEXT:
    clean_tok: trim [token]
    if [clean_tok] is empty:
        return ""
    parts: split [clean_tok] by "."
    calc count of [parts] -> [n]
    if [n] != 2:
        return ""
    get [parts][0] -> [b64] or:
        return ""
    get [parts][1] -> [sig] or:
        return ""
    if not ([b64] matches "^[A-Za-z0-9_-]+$"):
        return ""
    expected_sig: call sess_sign([b64])
    if not (call api_ct_equal([sig], [expected_sig])):
        return ""
    payload: call api_b64url_decode([b64])
    if [payload] is empty:
        return ""
    claims: split [payload] by "|"
    calc count of [claims] -> [cn]
    if [cn] != 3:
        return ""
    get [claims][2] -> [exp_txt] or:
        return ""
    to number [exp_txt] -> [exp_epoch] or:
        return ""
    now: call api_now_epoch()
    if [now] <= 0 or [exp_epoch] <= [now]:
        return ""
    return [payload]

# Extract a Bearer token from CGI `HTTP_AUTHORIZATION` (`Authorization: Bearer <token>`).
# Rejects missing headers, non-Bearer schemes, and whitespace-corrupted tokens.
# @return TEXT Extracted token string, or "" if absent or malformed.
task bearer_token_from_header() -> TEXT:
    env "HTTP_AUTHORIZATION" -> [auth_hdr] or:
        return ""
    trimmed: trim [auth_hdr]
    if [trimmed] is empty:
        return ""
    if not ([trimmed] starts with "Bearer " or [trimmed] starts with "bearer "):
        return ""
    raw_tok: replace "Bearer " with "" in [trimmed]
    tok2: replace "bearer " with "" in [raw_tok]
    clean_tok: trim [tok2]
    if [clean_tok] is empty or [clean_tok] contains " " or [clean_tok] contains "\n":
        return ""
    return [clean_tok]

# Enforce Bearer token authentication on API endpoints.
# Emits JSON `401 Unauthorized` (`{"error":"Unauthorized"}`) and returns `""` on failure.
# @return TEXT Decoded token payload `"subject|role|exp_epoch"` when authorized, or `""`.
# @example
# payload: call require_bearer()
# if [payload] is empty: return
task require_bearer() -> TEXT:
    tok: call bearer_token_from_header()
    if [tok] is empty:
        call render_json(401, "{\"error\":\"Unauthorized\"}")
        return ""
    payload: call api_token_verify([tok])
    if [payload] is empty:
        call render_json(401, "{\"error\":\"Unauthorized\"}")
        return ""
    return [payload]
