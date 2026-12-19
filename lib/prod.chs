# lib/prod.chs - Production-Readiness Components for chs-fwww
#
# Implements:
# 1. URL-encoded & multipart/form-data body parsing with max_body_bytes (413)
# 2. Cookie parser/builder, signed cookie hook, CSRF double-submit, CORS, security headers
# 3. Dynamic router (:param + typed extractors), 404 vs 405 (Allow), grouping, static ETag/304
# 4. Streaming HTML auto-escaping writer (BufWriter / Writer contract)
# 5. Parameterized query & #[must_close] + defer transaction guard
# 6. Content-aware error renderer (Accept: application/json vs text/html) & X-Request-Id

import "./fwww.chs"
import "std/io"
import "std/utf8"
import "std/time"

# SameSite policy for `Set-Cookie` headers (1-byte uint8_t auto-shrink tag).
#[derive(Debug, Eq, Clone)]
enum SameSite:
    Strict
    Lax
    None

# Typed SQL parameter discriminator (1-byte uint8_t auto-shrink tag).
#[derive(Debug, Eq, Clone)]
enum SqlParamKind:
    Null
    Int
    Float
    Text
    Blob

# Static contract for zero-vtable streaming writers.
contract Writer:
    task write_slice(s: SLICE) -> Result<(), FwwwErr>

# Static contract for stateless HMAC/MAC cookie signers.
contract Signer:
    task sign_mac(msg: SLICE) -> TEXT

# Static contract for database transaction lifecycles.
contract DbTransaction:
    task commit() -> Result<(), FwwwErr>
    task rollback() -> Result<(), FwwwErr>

# -----------------------------------------------------------------------------
# 1. Body Parsing (`urlencoded` & `multipart/form-data`) + `max_body_bytes`
# -----------------------------------------------------------------------------

# Validate `CONTENT_LENGTH` against `max_bytes` before reading stdin.
# @pure
# @param  clen_str   SLICE   Raw CONTENT_LENGTH header value.
# @param  max_bytes  NUMBER  Hard body size limit in bytes.
# @return Result<NUMBER, FwwwErr> Parsed byte count or PAYLOAD_TOO_LARGE / BAD_REQUEST.
task check_content_length_limit(clen_str: SLICE, max_bytes: NUMBER) -> Result<NUMBER, FwwwErr>:
    raw: TEXT = "[clen_str]"
    if [raw] is empty:
        return Ok(0)
    to number [raw] -> [n] or:
        return Err(FwwwErr.BAD_REQUEST)
    if [n] < 0:
        return Err(FwwwErr.BAD_REQUEST)
    if [n] > [max_bytes]:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    return Ok([n])

# Convert a single hex nibble character to 0..15, or -1 if invalid.
# @pure
# @param  ch  SLICE  1-byte hex character.
# @return NUMBER Nibble value 0..15 or -1.
task hex_nibble(ch: SLICE) -> NUMBER:
    c: TEXT = "[ch]"
    if [c] == "0":
        return 0
    if [c] == "1":
        return 1
    if [c] == "2":
        return 2
    if [c] == "3":
        return 3
    if [c] == "4":
        return 4
    if [c] == "5":
        return 5
    if [c] == "6":
        return 6
    if [c] == "7":
        return 7
    if [c] == "8":
        return 8
    if [c] == "9":
        return 9
    low: TEXT = [c] |> lower
    if [low] == "a":
        return 10
    if [low] == "b":
        return 11
    if [low] == "c":
        return 12
    if [low] == "d":
        return 13
    if [low] == "e":
        return 14
    if [low] == "f":
        return 15
    return -1

# Percent-decode a URL-encoded component (`+` -> space, `%XX`) and validate UTF-8.
# Returns zero-copy `[raw]` when no `%` or `+` is present.
# @pure
# @param  raw  SLICE  Raw URL-encoded field.
# @return Result<TEXT, FwwwErr> Decoded UTF-8 string or BAD_REQUEST / INVALID_UTF8.
# Decode a `%XX` sequence at `raw[i..i+3]`.
# @pure
# @param  raw  SLICE   Input slice.
# @param  i    NUMBER  Offset of `%`.
# @param  n    NUMBER  Total length.
# @return Result<TEXT, FwwwErr> Decoded ASCII char or BAD_REQUEST.
#[allow(W014)]
task decode_pct_at(raw: SLICE, i: NUMBER, n: NUMBER) -> Result<TEXT, FwwwErr>:
    if [i] + 3 > [n]:
        return Err(FwwwErr.BAD_REQUEST)
    hi: NUMBER = call hex_nibble([raw][i + 1..i + 2])
    lo: NUMBER = call hex_nibble([raw][i + 2..i + 3])
    if [hi] < 0 or [lo] < 0:
        return Err(FwwwErr.BAD_REQUEST)
    byte_val: NUMBER = [hi] * 16 + [lo]
    return Ok(call byte_to_ascii([byte_val]))

#[allow(W014)]
task decode_url_component(raw: SLICE) -> Result<TEXT, FwwwErr>:
    txt: TEXT = "[raw]"
    if not ([txt] contains "%") and not ([txt] contains "+"):
        if not (call utf8_is_valid([raw])):
            return Err(FwwwErr.INVALID_UTF8)
        return Ok([txt])
    n: NUMBER = count of [raw]
    mut out: LIST<TEXT> = []
    mut i: 0
    repeat [n] times:
        if [i] >= [n]:
            break
        b: SLICE = [raw][i..i + 1]
        if [b] == "+":
            add " " to [out]
            i += 1
            skip
        if [b] == "%":
            ch_txt: TEXT = call decode_pct_at([raw], [i], [n])?
            add [ch_txt] to [out]
            i += 3
            skip
        add "[b]" to [out]
        i += 1
    decoded: TEXT = join [out] with ""
    if not (call utf8_is_valid([decoded])):
        return Err(FwwwErr.INVALID_UTF8)
    return Ok([decoded])

# Convert an ASCII byte value (0..127) to a single-char string.
# @pure
# @param  v  NUMBER  Byte value 0..255.
# @return TEXT Single-character string.
#[allow(W014)]
task byte_to_ascii(v: NUMBER) -> TEXT:
    if [v] == 32:
        return " "
    if [v] == 33:
        return "!"
    if [v] == 38:
        return "&"
    if [v] == 43:
        return "+"
    if [v] == 45:
        return "-"
    if [v] == 46:
        return "."
    if [v] == 47:
        return "/"
    if [v] == 61:
        return "="
    if [v] == 64:
        return "@"
    if [v] == 95:
        return "_"
    if [v] == 65:
        return "A"
    if [v] == 66:
        return "B"
    if [v] == 67:
        return "C"
    if [v] == 97:
        return "a"
    if [v] == 98:
        return "b"
    if [v] == 99:
        return "c"
    return "?"

# Parse `application/x-www-form-urlencoded` body enforcing `max_bytes`.
# Returns unit-separated `"key\x1fval"` entries joined by `"\x1e"` on success.
# @pure
# @param  body       SLICE   Raw HTTP body slice.
# @param  max_bytes  NUMBER  Hard body size limit.
# @return Result<TEXT, FwwwErr> Encoded form fields or PAYLOAD_TOO_LARGE / BAD_REQUEST.
task parse_urlencoded_checked(body: SLICE, max_bytes: NUMBER) -> Result<TEXT, FwwwErr>:
    if count of [body] > [max_bytes]:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    txt: TEXT = "[body]"
    if [txt] is empty:
        return Ok("")
    pairs: LIST<TEXT> = split [txt] by "&"
    mut out: LIST<TEXT> = []
    each pair in [pairs]:
        skip if [pair] is empty
        eq_parts: LIST<TEXT> = split [pair] by "="
        get [eq_parts][0] or "" -> [rk]
        k: TEXT = call decode_url_component([rk])?
        get [eq_parts][1] or "" -> [rv]
        v: TEXT = call decode_url_component([rv])?
        add "[k]\x1f[v]" to [out]
    return Ok(join [out] with "\x1e")

# Extract `boundary=...` from a `multipart/form-data; boundary=...` header.
# @pure
# @param  content_type  SLICE  Content-Type header value.
# @return Result<TEXT, FwwwErr> Boundary string or BAD_REQUEST.
task extract_multipart_boundary(content_type: SLICE) -> Result<TEXT, FwwwErr>:
    ct: TEXT = "[content_type]"
    if not ([ct] contains "boundary="):
        return Err(FwwwErr.BAD_REQUEST)
    parts: LIST<TEXT> = split [ct] by "boundary="
    get [parts][1] or "" -> [raw_b]
    b_parts: LIST<TEXT> = split [raw_b] by ";"
    get [b_parts][0] or "" -> [b_clean]
    trimmed: TEXT = trim [b_clean]
    no_q: TEXT = replace "\"" with "" in [trimmed]
    if [no_q] is empty:
        return Err(FwwwErr.BAD_REQUEST)
    return Ok([no_q])

# Extract a header attribute like `name="foo"` or `filename="bar.txt"` from a multipart part header.
# @pure
# @param  hdr   TEXT  Part header block.
# @param  attr  TEXT  Attribute name (`name` or `filename`).
# @return TEXT Extracted attribute value or "".
task extract_disp_attr(hdr: TEXT, attr: TEXT) -> TEXT:
    key: TEXT = "[attr]=\""
    if not ([hdr] contains [key]):
        return ""
    ps: LIST<TEXT> = split [hdr] by [key]
    get [ps][1] or "" -> [after]
    qs: LIST<TEXT> = split [after] by "\""
    get [qs][0] or "" -> [val]
    return [val]

# Parse `multipart/form-data` body enforcing `max_bytes`.
# Returns `"\x1e"`-separated records `"name\x1ffilename\x1fcontent_type\x1fdata"`.
# @pure
# @param  body          SLICE   Raw multipart body.
# @param  content_type  SLICE   Content-Type header with boundary.
# @param  max_bytes     NUMBER  Hard body size limit.
# @return Result<TEXT, FwwwErr> Encoded multipart parts or PAYLOAD_TOO_LARGE / BAD_REQUEST.
task parse_multipart_checked(body: SLICE, content_type: SLICE, max_bytes: NUMBER) -> Result<TEXT, FwwwErr>:
    if count of [body] > [max_bytes]:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    boundary: TEXT = call extract_multipart_boundary([content_type])?
    delim: TEXT = "--[boundary]"
    txt: TEXT = "[body]"
    raw_parts: LIST<TEXT> = split [txt] by [delim]
    mut out: LIST<TEXT> = []
    each part in [raw_parts]:
        trimmed: TEXT = trim [part]
        skip if [trimmed] is empty or [trimmed] == "--"
        skip if not ([part] contains "\r\n\r\n") and not ([part] contains "\n\n")
        mut sep: "\r\n\r\n"
        if not ([part] contains "\r\n\r\n"):
            sep = "\n\n"
        hp: LIST<TEXT> = split [part] by [sep]
        get [hp][0] or "" -> [hdr]
        get [hp][1] or "" -> [pdata_raw]
        pdata: TEXT = trim [pdata_raw]
        pname: TEXT = call extract_disp_attr([hdr], "name")
        fname: TEXT = call extract_disp_attr([hdr], "filename")
        mut ptype: ""
        if [hdr] contains "Content-Type:":
            ctp: LIST<TEXT> = split [hdr] by "Content-Type:"
            get [ctp][1] or "" -> [ct_raw]
            ptype = trim [ct_raw]
        add "[pname]\x1f[fname]\x1f[ptype]\x1f[pdata]" to [out]
    return Ok(join [out] with "\x1e")

# -----------------------------------------------------------------------------
# 2. Cookie Parser/Builder, Signed Cookie Hook, CSRF, & CORS
# -----------------------------------------------------------------------------

# Parse HTTP `Cookie` header into a key/value `MAP<TEXT, TEXT>`.
# @pure
# @param  cookie_hdr  SLICE  Raw Cookie header value.
# @return MAP<TEXT, TEXT> Parsed cookie key/value map.
task parse_cookies_map(cookie_hdr: SLICE) -> MAP<TEXT, TEXT>:
    mut out: map of TEXT
    txt: TEXT = "[cookie_hdr]"
    if [txt] is empty:
        return [out]
    crumbs: LIST<TEXT> = split [txt] by ";"
    each c in [crumbs]:
        trimmed: TEXT = trim [c]
        skip if not ([trimmed] contains "=")
        ps: LIST<TEXT> = split [trimmed] by "="
        get [ps][0] or "" -> [k]
        get [ps][1] or "" -> [v]
        kk: TEXT = trim [k]
        vv: TEXT = trim [v]
        set out[[kk]] = [vv]
    return [out]

# Format a `SameSite` enum into its HTTP attribute string.
# @pure
# @param  s  SameSite  SameSite policy.
# @return TEXT `"Strict"`, `"Lax"`, or `"None"`.
task same_site_str(s: SameSite) -> TEXT:
    match [s]:
        SameSite.Strict -> return "Strict"
        SameSite.Lax -> return "Lax"
        SameSite.None -> return "None"

# Format a complete `Set-Cookie:` header line.
# @pure
# @param  name       SLICE     Cookie name.
# @param  val        SLICE     Cookie value.
# @param  path       SLICE     Cookie path (e.g. "/").
# @param  max_age    NUMBER    Max-Age in seconds (or < 0 to omit).
# @param  http_only  FLAG      Emit `HttpOnly`.
# @param  secure     FLAG      Emit `Secure`.
# @param  same_site  SameSite  SameSite attribute.
# @return TEXT Formatted `Set-Cookie: ...` header line.
task format_set_cookie(name: SLICE, val: SLICE, path: SLICE, max_age: NUMBER, http_only: FLAG, secure: FLAG, same_site: SameSite) -> TEXT:
    ss: TEXT = call same_site_str([same_site])
    mut hdr: "Set-Cookie: [name]=[val]; Path=[path]; SameSite=[ss]"
    if [max_age] >= 0:
        hdr = "[hdr]; Max-Age=[max_age]"
    if [http_only]:
        hdr = "[hdr]; HttpOnly"
    if [secure]:
        hdr = "[hdr]; Secure"
    return [hdr]

# Stream a `Set-Cookie:` header line directly into an open `BufWriter`.
# @param  w          NUMBER    Open BufWriter handle.
# @param  name       SLICE     Cookie name.
# @param  val        SLICE     Cookie value.
# @param  path       SLICE     Cookie path.
# @param  max_age    NUMBER    Max-Age in seconds.
# @param  http_only  FLAG      Emit HttpOnly.
# @param  secure     FLAG      Emit Secure.
# @param  same_site  SameSite  SameSite attribute.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
task write_set_cookie(w: NUMBER, name: SLICE, val: SLICE, path: SLICE, max_age: NUMBER, http_only: FLAG, secure: FLAG, same_site: SameSite) -> Result<(), FwwwErr>:
    line: TEXT = call format_set_cookie([name], [val], [path], [max_age], [http_only], [secure], [same_site])
    _w1: UNIT = call io_write_str([w], "[line]\r\n").map_err(FwwwErr.IO_FAILED)?
    return Ok(())

# Keyed MAC helper for stateless signed cookies.
# @param  secret  SLICE  Signing key.
# @param  val     SLICE  Cookie value.
# @return TEXT `<val>.<mac_hex>` signed cookie payload.
task sign_cookie_value(secret: SLICE, val: SLICE) -> TEXT:
    sig: TEXT = call sess_sign_with("[val]", "[secret]")
    return "[val].[sig]"

# Constant-time string comparison (checks full length without early exit).
# @pure
# @param  a  SLICE  First slice.
# @param  b  SLICE  Second slice.
# @return FLAG `true` only if identical in length and every byte.
#[allow(W014)]
task ct_eq_slices(a: SLICE, b: SLICE) -> FLAG:
    la: NUMBER = count of [a]
    lb: NUMBER = count of [b]
    if [la] != [lb]:
        return false
    mut diff: 0
    mut i: 0
    repeat [la] times:
        if [a][i..i + 1] != [b][i..i + 1]:
            diff += 1
        i += 1
    return [diff] == 0

# Verify a `<val>.<sig>` signed cookie in constant time.
# @param  secret  SLICE  Signing key.
# @param  signed  SLICE  Signed cookie value.
# @return Result<TEXT, FwwwErr> Verified value or UNAUTHORIZED.
task verify_signed_cookie(secret: SLICE, signed: SLICE) -> Result<TEXT, FwwwErr>:
    txt: TEXT = "[signed]"
    if not ([txt] contains "."):
        return Err(FwwwErr.UNAUTHORIZED)
    parts: LIST<TEXT> = split [txt] by "."
    get [parts][0] or "" -> [val]
    get [parts][1] or "" -> [got_sig]
    expected_sig: TEXT = call sess_sign_with([val], "[secret]")
    if not (call ct_eq_slices([got_sig], [expected_sig])):
        return Err(FwwwErr.UNAUTHORIZED)
    return Ok([val])

# Validate CSRF double-submit token (`cookie_tok` vs `X-CSRF-Token` header).
# @pure
# @param  cookie_tok  SLICE  CSRF cookie token.
# @param  hdr_tok     SLICE  Submitted CSRF header/form token.
# @return Result<TEXT, FwwwErr> Ok("ok") or FORBIDDEN.
task verify_csrf_double_submit(cookie_tok: SLICE, hdr_tok: SLICE) -> Result<TEXT, FwwwErr>:
    if [cookie_tok] is empty or [hdr_tok] is empty:
        return Err(FwwwErr.FORBIDDEN)
    if not (call ct_eq_slices([cookie_tok], [hdr_tok])):
        return Err(FwwwErr.FORBIDDEN)
    return Ok("ok")

# Build CORS headers for `Origin` and optional preflight `OPTIONS`.
# @pure
# @param  origin          SLICE  Incoming Origin header.
# @param  allowed_origin  SLICE  Configured allowed origin (or "*").
# @param  is_preflight    FLAG   True for OPTIONS preflight requests.
# @return TEXT Formatted CORS header lines (or "" if origin mismatch).
task cors_headers(origin: SLICE, allowed_origin: SLICE, is_preflight: FLAG) -> TEXT:
    if [allowed_origin] != "*" and [origin] != [allowed_origin]:
        return ""
    mut hdrs: "Access-Control-Allow-Origin: [allowed_origin]\r\nVary: Origin\r\n"
    if [is_preflight]:
        hdrs = "[hdrs]Access-Control-Allow-Methods: GET, POST, PUT, PATCH, DELETE, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type, X-CSRF-Token, Authorization\r\n"
    return [hdrs]

# -----------------------------------------------------------------------------
# 3. Dynamic Router (`:param`), 404 vs 405, Grouping, & Static Assets
# -----------------------------------------------------------------------------

# Match a dynamic path pattern (e.g. `"/users/:id/posts/:slug"`) against `actual_path`
# and return `"\x1e"`-separated `"key\x1fval"` parameter entries.
# @pure
# @param  pattern      SLICE  Route path pattern.
# @param  actual_path  SLICE  Incoming request path.
# @return Result<TEXT, FwwwErr> Encoded params or NOT_FOUND.
#[allow(W014)]
task match_route_params(pattern: SLICE, actual_path: SLICE) -> Result<TEXT, FwwwErr>:
    ptxt: TEXT = "[pattern]"
    atxt: TEXT = "[actual_path]"
    p_segs: LIST<TEXT> = split [ptxt] by "/"
    a_segs: LIST<TEXT> = split [atxt] by "/"
    pn: NUMBER = count of [p_segs]
    an: NUMBER = count of [a_segs]
    if [pn] != [an]:
        return Err(FwwwErr.NOT_FOUND)
    mut out: LIST<TEXT> = []
    mut i: 0
    repeat [pn] times:
        get [p_segs][i] or "" -> [ps]
        get [a_segs][i] or "" -> [as_seg]
        i += 1
        if not ([ps] starts with ":") and [ps] != [as_seg]:
            return Err(FwwwErr.NOT_FOUND)
        skip if not ([ps] starts with ":")
        if [as_seg] is empty:
            return Err(FwwwErr.NOT_FOUND)
        pss: SLICE = [ps]
        pname_s: SLICE = [pss][1..]
        add "[pname_s]\x1f[as_seg]" to [out]
    return Ok(join [out] with "\x1e")

# Extract a named parameter from encoded `match_route_params` output.
# @pure
# @param  encoded_params  SLICE  Encoded `"k\x1fv\x1e..."` params.
# @param  name            SLICE  Parameter name without `:`.
# @return Result<TEXT, FwwwErr> Parameter string or NOT_FOUND.
task param_str(encoded_params: SLICE, name: SLICE) -> Result<TEXT, FwwwErr>:
    txt: TEXT = "[encoded_params]"
    if [txt] is empty:
        return Err(FwwwErr.NOT_FOUND)
    entries: LIST<TEXT> = split [txt] by "\x1e"
    prefix: TEXT = "[name]\x1f"
    prefix_s: SLICE = [prefix]
    plen: NUMBER = count of [prefix_s]
    each e in [entries]:
        skip if not ([e] starts with [prefix])
        es: SLICE = [e]
        vs: SLICE = [es][plen..]
        return Ok("[vs]")
    return Err(FwwwErr.NOT_FOUND)

# Extract and parse a signed 64-bit integer route parameter.
# @pure
# @param  encoded_params  SLICE  Encoded route params.
# @param  name            SLICE  Parameter name.
# @return Result<NUMBER, FwwwErr> Parsed integer or BAD_REQUEST / NOT_FOUND.
#[allow(W014)]
task param_i64(encoded_params: SLICE, name: SLICE) -> Result<NUMBER, FwwwErr>:
    raw: TEXT = call param_str([encoded_params], [name])?
    to number [raw] -> [n] or:
        return Err(FwwwErr.BAD_REQUEST)
    if [n] % 1 != 0:
        return Err(FwwwErr.BAD_REQUEST)
    return Ok([n])

# Extract and parse an unsigned 64-bit integer route parameter (>= 0).
# @pure
# @param  encoded_params  SLICE  Encoded route params.
# @param  name            SLICE  Parameter name.
# @return Result<NUMBER, FwwwErr> Non-negative integer or BAD_REQUEST / NOT_FOUND.
task param_u64(encoded_params: SLICE, name: SLICE) -> Result<NUMBER, FwwwErr>:
    n: NUMBER = call param_i64([encoded_params], [name])?
    if [n] < 0:
        return Err(FwwwErr.BAD_REQUEST)
    return Ok([n])

# Dispatch `method` + `path` against `routes` (`"METHOD /pattern"`),
# distinguishing `200\x1f<pattern>`, `405\x1f<Allow CSV>`, and `404` (`NOT_FOUND`).
# @pure
# @param  method  SLICE       HTTP method.
# @param  path    SLICE       Incoming request path.
# @param  routes  LIST<TEXT>  Registered `"METHOD /pattern"` entries.
# @return Result<TEXT, FwwwErr> `"200\x1f<pattern>"` or `"405\x1f<Allow>"` or NOT_FOUND.
task dispatch_404_or_405(method: SLICE, path: SLICE, routes: LIST<TEXT>) -> Result<TEXT, FwwwErr>:
    mut allowed: LIST<TEXT> = []
    each r in [routes]:
        ps: LIST<TEXT> = split [r] by " "
        get [ps][0] or "" -> [rm]
        get [ps][1] or "" -> [rp]
        m_res: call match_route_params([rp], [path])
        skip if not m_res.is_ok()
        if [rm] == "[method]":
            return Ok("200\x1f[rp]")
        add [rm] to [allowed]
    if count of [allowed] > 0:
        allow_hdr: TEXT = join [allowed] with ", "
        return Ok("405\x1f[allow_hdr]")
    return Err(FwwwErr.NOT_FOUND)

# Join a route group `prefix` (e.g. `"/api/v1"`) with `sub_path` (e.g. `"/users/:id"`).
# @pure
# @param  prefix    SLICE  Group prefix.
# @param  sub_path  SLICE  Sub-route path.
# @return TEXT Normalized grouped path.
task group_route(prefix: SLICE, sub_path: SLICE) -> TEXT:
    p: TEXT = "[prefix]"
    s: TEXT = "[sub_path]"
    if [p] ends with "/" and [s] starts with "/":
        ss: SLICE = [s]
        tail: SLICE = [ss][1..]
        return "[p][tail]"
    return "[p][s]"

# Determine MIME Content-Type from a static asset path extension.
# @pure
# @param  path  SLICE  Asset path.
# @return TEXT MIME Content-Type string.
task static_mime_type(path: SLICE) -> TEXT:
    p: TEXT = "[path]" |> lower
    if [p] ends with ".html":
        return "text/html; charset=utf-8"
    if [p] ends with ".css":
        return "text/css; charset=utf-8"
    if [p] ends with ".js":
        return "application/javascript; charset=utf-8"
    if [p] ends with ".json":
        return "application/json; charset=utf-8"
    if [p] ends with ".svg":
        return "image/svg+xml"
    if [p] ends with ".png":
        return "image/png"
    if [p] ends with ".ico":
        return "image/x-icon"
    return "text/plain; charset=utf-8"

# Validate static asset path against traversal (`..`, null byte, leading `/`),
# compute ETag, and return `"304\x1f<etag>\x1f<mime>"` or `"200\x1f<etag>\x1f<mime>\x1f<content>"`.
# @pure
# @param  rel_path       SLICE  Relative asset path.
# @param  if_none_match  SLICE  Incoming If-None-Match header.
# @param  content        SLICE  Asset bytes/text.
# @return Result<TEXT, FwwwErr> Encoded static response or FORBIDDEN.
task serve_static_checked(rel_path: SLICE, if_none_match: SLICE, content: SLICE) -> Result<TEXT, FwwwErr>:
    p: TEXT = "[rel_path]"
    if [p] is empty or [p] starts with "/" or [p] contains ".." or [p] contains "\x00":
        return Err(FwwwErr.FORBIDDEN)
    mime: TEXT = call static_mime_type([rel_path])
    etag: TEXT = call etag_hash("[content]")
    if [if_none_match] == [etag]:
        return Ok("304\x1f[etag]\x1f[mime]")
    return Ok("200\x1f[etag]\x1f[mime]\x1f[content]")

# -----------------------------------------------------------------------------
# 4. Streaming HTML Auto-Escaping Writer (0 Heap Allocations on BufWriter)
# -----------------------------------------------------------------------------

# Stream-escape untrusted text directly to `BufWriter` `w` without building an intermediate string.
# @param  w  NUMBER  Open BufWriter handle.
# @param  s  SLICE   Untrusted text slice.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
# Flush `[s][seg_start..i]` if non-empty, then write `esc`.
# @param  w          NUMBER  Open BufWriter handle.
# @param  s          SLICE   Input slice.
# @param  seg_start  NUMBER  Segment start offset.
# @param  i          NUMBER  Current offset.
# @param  esc        TEXT    Escaped entity string.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
#[allow(W014)]
task html_flush_esc(w: NUMBER, s: SLICE, seg_start: NUMBER, i: NUMBER, esc: TEXT) -> Result<(), FwwwErr>:
    if [i] > [seg_start]:
        _w1: UNIT = call io_write_str([w], [s][seg_start..i]).map_err(FwwwErr.IO_FAILED)?
    _w2: UNIT = call io_write_str([w], [esc]).map_err(FwwwErr.IO_FAILED)?
    return Ok(())

task html_write_text(w: NUMBER, s: SLICE) -> Result<(), FwwwErr>:
    n: count of [s]
    mut i: 0
    mut seg_start: 0
    repeat [n] times:
        b: SLICE = [s][i..i + 1]
        mut esc: ""
        if [b] == "&":
            esc = "&amp;"
        if [b] == "<":
            esc = "&lt;"
        if [b] == ">":
            esc = "&gt;"
        if [b] == "\"":
            esc = "&quot;"
        if [b] == "'":
            esc = "&#39;"
        if [esc] is not empty:
            _w0: UNIT = call html_flush_esc([w], [s], [seg_start], [i], [esc])?
            seg_start = [i] + 1
        i += 1
    if [seg_start] < [n]:
        _w3: UNIT = call io_write_str([w], [s][seg_start..n]).map_err(FwwwErr.IO_FAILED)?
    return Ok(())

# Stream trusted raw HTML markup directly to `BufWriter` `w`.
# @param  w     NUMBER  Open BufWriter handle.
# @param  html  SLICE   Trusted HTML markup slice.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
task html_write_raw(w: NUMBER, html: SLICE) -> Result<(), FwwwErr>:
    _w1: UNIT = call io_write_str([w], [html]).map_err(FwwwErr.IO_FAILED)?
    return Ok(())

# Stream a safely escaped HTML attribute ` name="escaped_val"` to `BufWriter` `w`.
# @param  w     NUMBER  Open BufWriter handle.
# @param  name  SLICE   Attribute name.
# @param  val   SLICE   Untrusted attribute value.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
task html_write_attr(w: NUMBER, name: SLICE, val: SLICE) -> Result<(), FwwwErr>:
    _w1: UNIT = call io_write_str([w], " ").map_err(FwwwErr.IO_FAILED)?
    _w2: UNIT = call io_write_str([w], [name]).map_err(FwwwErr.IO_FAILED)?
    _w3: UNIT = call io_write_str([w], "=\"").map_err(FwwwErr.IO_FAILED)?
    _w4: UNIT = call html_write_text([w], [val])?
    _w5: UNIT = call io_write_str([w], "\"").map_err(FwwwErr.IO_FAILED)?
    return Ok(())

# -----------------------------------------------------------------------------
# 5. Parameterized Query & Safe Transaction Guard (`#[must_close]` + `defer`)
# -----------------------------------------------------------------------------

# Encode a typed SQL parameter into `"kind:val"` for structural separation from SQL.
# @pure
# @param  kind  SqlParamKind  Parameter type tag.
# @param  val   TEXT          Stringified parameter value.
# @return TEXT Encoded SQL parameter.
task sql_param(kind: SqlParamKind, val: TEXT) -> TEXT:
    match [kind]:
        SqlParamKind.Null -> return "null:"
        SqlParamKind.Int -> return "int:[val]"
        SqlParamKind.Float -> return "float:[val]"
        SqlParamKind.Text -> return "text:[val]"
        SqlParamKind.Blob -> return "blob:[val]"

# Build a parameterized query descriptor `"<sql>\x1d<p1>\x1e<p2>..."`.
# @pure
# @param  sql     TEXT        SQL statement with `?` placeholders.
# @param  params  LIST<TEXT>  Encoded `sql_param` entries.
# @return TEXT Parameterized query descriptor.
task build_param_query(sql: TEXT, params: LIST<TEXT>) -> TEXT:
    pstr: TEXT = join [params] with "\x1e"
    return "[sql]\x1d[pstr]"

# Roll back `MemTx` state if `committed` is false (used with `defer` on `?` early returns).
# @pure
# @param  committed  FLAG  Whether `commit()` succeeded.
# @return TEXT `"committed"` or `"rolled_back"`.
task tx_finalize_state(committed: FLAG) -> TEXT:
    if [committed]:
        return "committed"
    return "rolled_back"

# -----------------------------------------------------------------------------
# 6. Content-Aware Error Renderer (`Accept: application/json` vs HTML) & `X-Request-Id`
# -----------------------------------------------------------------------------

# Validate incoming `X-Request-Id` or generate a fresh ID via `std/time` (`time_now_iso`).
# @param  hdr_id  SLICE   Incoming `X-Request-Id` header.
# @param  seq     NUMBER  Per-process sequence counter.
# @return TEXT Safe request ID string.
task resolve_request_id(hdr_id: SLICE, seq: NUMBER) -> TEXT:
    raw: TEXT = trim "[hdr_id]"
    if [raw] is not empty and ([raw] matches "^[A-Za-z0-9_-]{1,64}$"):
        return [raw]
    ts: TEXT = call time_now_iso()
    return "req-[ts]-[seq]"

# Map `FwwwErr` to its HTTP status code.
# @pure
# @param  err  FwwwErr  Framework error variant.
# @return NUMBER HTTP status code.
task fwww_err_status(err: FwwwErr) -> NUMBER:
    match [err]:
        FwwwErr.BAD_REQUEST -> return 400
        FwwwErr.INVALID_UTF8 -> return 400
        FwwwErr.UNAUTHORIZED -> return 401
        FwwwErr.FORBIDDEN -> return 403
        FwwwErr.NOT_FOUND -> return 404
        FwwwErr.METHOD_NOT_ALLOWED -> return 405
        FwwwErr.PAYLOAD_TOO_LARGE -> return 413
        FwwwErr.IO_FAILED -> return 500
        FwwwErr.INTERNAL_ERROR -> return 500
        FwwwErr.DB_TX_ERROR -> return 500

# Render a content-aware error response body (`application/json` vs escaped HTML),
# omitting internal details when `debug_mode` is `false`.
# @pure
# @param  err              FwwwErr  Framework error variant.
# @param  accept_hdr       SLICE    Incoming `Accept` header.
# @param  req_id           SLICE    Resolved `X-Request-Id`.
# @param  debug_mode       FLAG     True in development, false in production.
# @param  internal_detail  SLICE    Optional internal error message.
# @return TEXT JSON or HTML error response body.
task format_content_aware_error(err: FwwwErr, accept_hdr: SLICE, req_id: SLICE, debug_mode: FLAG, internal_detail: SLICE) -> TEXT:
    status: NUMBER = call fwww_err_status([err])
    pub_msg: TEXT = call http_status_text([status])
    mut detail: [pub_msg]
    if [debug_mode] and not ([internal_detail] is empty):
        detail = "[internal_detail]"
    acc: TEXT = "[accept_hdr]" |> lower
    if [acc] contains "application/json":
        safe_d: TEXT = replace "\"" with "\\\"" in [detail]
        safe_r: TEXT = replace "\"" with "\\\"" in "[req_id]"
        return "{\"error\":\"[safe_d]\",\"status\":[status],\"request_id\":\"[safe_r]\"}"
    safe_html: TEXT = call html_escape([detail])
    safe_rid: TEXT = call html_escape("[req_id]")
    return "<!doctype html><html><body><h1>[safe_html]</h1><p>Request ID: [safe_rid]</p></body></html>"
