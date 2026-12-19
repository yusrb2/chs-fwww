# http_hardening.chs - Zero-Copy Security, Response, Form, Cookie & JSON Helpers
#
# Built on top of `chs-str`, `chs-json`, and `chs-fs/lib/path.chs` with strict
# `# @pure` separation, exhaustive `match`, and zero heap-copy slice views.

import "../../chs-str/lib/str.chs"
import "../../chs-json/lib/json.chs"

# Strict HTTP status codes supported by the hardened response builder.
enum HttpStatus:
    S200
    S304
    S400
    S403
    S404
    S405
    S413
    S415

# Map `HttpStatus` to its numeric HTTP status code using exhaustive `match`.
# @pure
# @param  st  HttpStatus  HTTP status enum variant.
# @return NUMBER Numeric HTTP status code.
task http_status_code(st: HttpStatus) -> NUMBER:
    match [st]:
        HttpStatus.S200 -> return 200
        HttpStatus.S304 -> return 304
        HttpStatus.S400 -> return 400
        HttpStatus.S403 -> return 403
        HttpStatus.S404 -> return 404
        HttpStatus.S405 -> return 405
        HttpStatus.S413 -> return 413
        HttpStatus.S415 -> return 415

# Map `HttpStatus` to its standard HTTP status line string using exhaustive `match`.
# @pure
# @param  st  HttpStatus  HTTP status enum variant.
# @return TEXT Status line text (e.g. `"200 OK"`).
task http_status_line(st: HttpStatus) -> TEXT:
    match [st]:
        HttpStatus.S200 -> return "200 OK"
        HttpStatus.S304 -> return "304 Not Modified"
        HttpStatus.S400 -> return "400 Bad Request"
        HttpStatus.S403 -> return "403 Forbidden"
        HttpStatus.S404 -> return "404 Not Found"
        HttpStatus.S405 -> return "405 Method Not Allowed"
        HttpStatus.S413 -> return "413 Payload Too Large"
        HttpStatus.S415 -> return "415 Unsupported Media Type"

# Escape HTML special characters (`&`, `<`, `>`, `"`, `'`) to prevent XSS.
# @pure
# @param  s  SLICE  Raw untrusted text slice.
# @return TEXT HTML-escaped string safe for HTML body interpolation.
task escape_html(s: SLICE) -> TEXT:
    if [s] is empty:
        return ""
    s_txt: TEXT = "[s]"
    if not ([s] contains "&") and not ([s] contains "<") and not ([s] contains ">") and not ([s] contains "\"") and not ([s] contains "'"):
        return [s_txt]
    s1: TEXT = replace "&" with "&amp;" in [s_txt]
    s2: TEXT = replace "<" with "&lt;" in [s1]
    s3: TEXT = replace ">" with "&gt;" in [s2]
    s4: TEXT = replace "\"" with "&quot;" in [s3]
    return replace "'" with "&#39;" in [s4]

# Check whether a header name is valid and free of CRLF / NUL injection bytes.
# @pure
# @param  name  SLICE  HTTP header name slice.
# @return FLAG `true` when safe and syntactically valid.
task is_safe_header_name(name: SLICE) -> FLAG:
    if [name] is empty:
        return false
    if [name] contains "\r" or [name] contains "\n":
        return false
    name_txt: TEXT = "[name]"
    if not ([name_txt] matches "^[A-Za-z0-9-]+$"):
        return false
    return true

# Check whether a header value is free of CRLF and NUL injection bytes.
# @pure
# @param  val  SLICE  HTTP header value slice.
# @return FLAG `true` when free of `\r`, `\n`, and NUL.
task is_safe_header_value(val: SLICE) -> FLAG:
    if [val] contains "\r" or [val] contains "\n":
        return false
    val_txt: TEXT = "[val]"
    bytes: LIST<TEXT> = split [val_txt] by ""
    each b in [bytes]:
        if [b] is empty:
            return false
    return true

# Insert a header into `headers` only if both name and value pass injection checks.
# @pure
# @param  headers  MAP<TEXT, TEXT>  Existing response header map.
# @param  name     SLICE            Header name.
# @param  val      SLICE            Header value.
# @return MAP<TEXT, TEXT> Updated header map (unchanged if unsafe).
task set_safe_header(headers: MAP<TEXT, TEXT>, name: SLICE, val: SLICE) -> MAP<TEXT, TEXT>:
    if not (call is_safe_header_name([name])) or not (call is_safe_header_value([val])):
        return [headers]
    mut out: map of TEXT
    get [headers]["__keys"] or "" -> [existing_keys]
    mut key_list: LIST<TEXT> = []
    if not ([existing_keys] is empty):
        key_list = split [existing_keys] by "\n"
    mut seen: FLAG = false
    name_txt: TEXT = "[name]"
    val_txt: TEXT = "[val]"
    each k in [key_list]:
        skip if [k] is empty
        get [headers][[k]] or "" -> [old_v]
        set out[[k]] = [old_v]
        if [k] == [name_txt]:
            seen = true
    set out[[name_txt]] = [val_txt]
    if not [seen]:
        add [name_txt] to [key_list]
    set out["__keys"] = join [key_list] with "\n"
    return [out]

# Attach default security headers (`nosniff`, `DENY`, `no-referrer`, `Cache-Control`).
# @pure
# @param  headers  MAP<TEXT, TEXT>  Existing response header map.
# @return MAP<TEXT, TEXT> Header map with security headers applied.
task with_security_headers(headers: MAP<TEXT, TEXT>) -> MAP<TEXT, TEXT>:
    mut h: MAP<TEXT, TEXT> = call set_safe_header([headers], "X-Content-Type-Options", "nosniff")
    h = call set_safe_header([h], "X-Frame-Options", "DENY")
    h = call set_safe_header([h], "Referrer-Policy", "no-referrer")
    get [h]["Cache-Control"] or "" -> [cc]
    if [cc] is empty:
        h = call set_safe_header([h], "Cache-Control", "no-store")
    return [h]

# Build a complete single-buffer HTTP/CGI response string (status + headers + body).
# @pure
# @param  st       HttpStatus       HTTP status enum.
# @param  headers  MAP<TEXT, TEXT>  Response header map.
# @param  body     TEXT             Response body (empty for 304).
# @return TEXT Complete HTTP/CGI response ready for single-flush output.
task build_http_response(st: HttpStatus, headers: MAP<TEXT, TEXT>, body: TEXT) -> TEXT:
    status_line: TEXT = call http_status_line([st])
    mut lines: LIST<TEXT> = ["Status: [status_line]"]
    get [headers]["__keys"] or "" -> [raw_keys]
    if not ([raw_keys] is empty):
        key_list: LIST<TEXT> = split [raw_keys] by "\n"
        each k in [key_list]:
            skip if [k] is empty or [k] == "__keys"
            get [headers][[k]] or "" -> [v]
            skip if not (call is_safe_header_name([k])) or not (call is_safe_header_value([v]))
            add "[k]: [v]" to [lines]
    head_txt: TEXT = join [lines] with "\r\n"
    if [st] is HttpStatus.S304:
        return "[head_txt]\r\n\r\n"
    return "[head_txt]\r\n\r\n[body]"

# Flush a pre-built HTTP/CGI response buffer to stdout in a single call.
# @param  resp_text  TEXT  Complete response buffer from `build_http_response`.
task flush_http_response(resp_text: TEXT):
    show "[resp_text]"

# Validate `CONTENT_LENGTH` against `max_bytes` (default 1048576 / 1 MB).
# @pure
# @param  content_len_raw  SLICE   Raw `CONTENT_LENGTH` header/env value.
# @param  max_bytes        NUMBER  Maximum allowed payload size in bytes.
# @return MAP<TEXT, TEXT> Map with `ok` ("1"/"0"), `status` ("200"/"400"/"413"), `bytes`, `error`.
task check_body_size(content_len_raw: SLICE, max_bytes: NUMBER) -> MAP<TEXT, TEXT>:
    mut limit: NUMBER = [max_bytes]
    if [limit] <= 0:
        limit = 1048576
    mut res: map of TEXT
    clen_txt: TEXT = "[content_len_raw]"
    clean: TEXT = trim [clen_txt]
    if [clean] is empty:
        set res["ok"] = "1"
        set res["status"] = "200"
        set res["bytes"] = "0"
        set res["error"] = ""
        return [res]
    parsed: MAP<TEXT, TEXT> = call parse_int([clean])
    if not (call parse_status([parsed]) is ParseStatus.OK):
        set res["ok"] = "0"
        set res["status"] = "400"
        set res["bytes"] = "0"
        set res["error"] = "Invalid CONTENT_LENGTH"
        return [res]
    get [parsed]["value"] or "0" -> [val_s]
    to number [val_s] -> [n] or:
        set res["ok"] = "0"
        set res["status"] = "400"
        set res["bytes"] = "0"
        set res["error"] = "Invalid CONTENT_LENGTH"
        return [res]
    if [n] < 0:
        set res["ok"] = "0"
        set res["status"] = "400"
        set res["bytes"] = "0"
        set res["error"] = "Negative CONTENT_LENGTH"
        return [res]
    if [n] > [limit]:
        set res["ok"] = "0"
        set res["status"] = "413"
        set res["bytes"] = "[n]"
        set res["error"] = "Payload Too Large ([n] > [limit] bytes)"
        return [res]
    set res["ok"] = "1"
    set res["status"] = "200"
    set res["bytes"] = "[n]"
    set res["error"] = ""
    return [res]

# Read CGI stdin body bounded by `max_bytes` (default 1048576).
# @param  max_bytes  NUMBER  Maximum allowed body size in bytes.
# @return MAP<TEXT, TEXT> Map with `ok`, `status`, `body`, `error`.
task read_body_bounded(max_bytes: NUMBER) -> MAP<TEXT, TEXT>:
    env "CONTENT_LENGTH" or "" -> [clen]
    chk: MAP<TEXT, TEXT> = call check_body_size([clen], [max_bytes])
    get [chk]["ok"] or "0" -> [ok]
    if [ok] != "1":
        mut err_res: map of TEXT
        get [chk]["status"] or "400" -> [st]
        get [chk]["error"] or "Bad Request" -> [err]
        set err_res["ok"] = "0"
        set err_res["status"] = [st]
        set err_res["body"] = ""
        set err_res["error"] = [err]
        return [err_res]
    get [chk]["bytes"] or "0" -> [sz_s]
    mut body_txt: TEXT = ""
    if [sz_s] != "0":
        read text from "/dev/stdin" -> [raw_stdin] or:
            body_txt = ""
        body_txt = [raw_stdin]
    mut out: map of TEXT
    set out["ok"] = "1"
    set out["status"] = "200"
    set out["body"] = [body_txt]
    set out["error"] = ""
    return [out]

# Normalize a POSIX-style HTTP/static path lexically (`/` separators, `.`, `..`, `//`).
# @pure
# @param  p  SLICE  Raw path slice.
# @return TEXT Normalized path string.
task normalize_http_path(p: SLICE) -> TEXT:
    if [p] is empty:
        return "."
    abs: FLAG = [p] starts with "/" or [p] starts with "\\"
    p_txt: TEXT = "[p]"
    posix: TEXT = replace "\\" with "/" in [p_txt]
    bytes: LIST<TEXT> = split [posix] by ""
    total: NUMBER = count of [bytes]
    mut stack: LIST<TEXT> = []
    mut cur: LIST<TEXT> = []
    mut i: NUMBER = 0
    repeat [total] times:
        get [bytes][i] or "" -> [ch]
        i += 1
        if [ch] != "/":
            add [ch] to [cur]
            skip
        if count of [cur] > 0:
            seg: TEXT = join [cur] with ""
            empty_cur: LIST<TEXT> = []
            cur = [empty_cur]
            stack = call http_push_seg([stack], [seg], [abs])
    if count of [cur] > 0:
        seg: TEXT = join [cur] with ""
        stack = call http_push_seg([stack], [seg], [abs])
    joined: TEXT = join [stack] with "/"
    if [abs]:
        if [joined] is empty:
            return "/"
        return "/[joined]"
    if [joined] is empty:
        return "."
    return [joined]

task http_pop_last(stack: LIST<TEXT>) -> LIST<TEXT>:
    n: NUMBER = count of [stack]
    mut out: LIST<TEXT> = []
    if [n] <= 1:
        return [out]
    mut k: NUMBER = 0
    keep: NUMBER = [n] - 1
    repeat [keep] times:
        get [stack][k] or "" -> [v]
        add [v] to [out]
        k += 1
    return [out]

# Helper for `normalize_http_path` to push `.`, `..`, or normal segments.
# @pure
# @param  stack  LIST<TEXT>  Current segment stack.
# @param  seg    TEXT        Segment to apply.
# @param  abs    FLAG        Whether path is absolute.
# @return LIST<TEXT> Updated segment stack.
task http_push_seg(stack: LIST<TEXT>, seg: TEXT, abs: FLAG) -> LIST<TEXT>:
    if [seg] is empty or [seg] == ".":
        return [stack]
    if [seg] != "..":
        mut next_s: LIST<TEXT> = [stack]
        add [seg] to [next_s]
        return [next_s]
    n: NUMBER = count of [stack]
    if [n] > 0:
        get [stack][[n] - 1] or "" -> [top]
        if [top] != "..":
            return call http_pop_last([stack])
    mut rel_s: LIST<TEXT> = [stack]
    if not [abs]:
        add ".." to [rel_s]
    return [rel_s]

# Match an HTTP request path against a route pattern supporting `:param` segments.
# @pure
# @param  pattern      SLICE  Route pattern (e.g. `"/users/:id/posts"`).
# @param  actual_path  SLICE  Actual request path slice.
# @return MAP<TEXT, TEXT> Map with `matched` ("1"/"0") and extracted `:param` keys.
task match_route_slice(pattern: SLICE, actual_path: SLICE) -> MAP<TEXT, TEXT>:
    mut res: map of TEXT
    set res["matched"] = "0"
    p_norm: TEXT = call normalize_http_path([pattern])
    a_norm: TEXT = call normalize_http_path([actual_path])
    if [p_norm] == "/" and [a_norm] == "/":
        set res["matched"] = "1"
        return [res]
    p_clean: TEXT = call strip_prefix([p_norm], "/")
    a_clean: TEXT = call strip_prefix([a_norm], "/")
    p_segs: LIST<TEXT> = split [p_clean] by "/"
    a_segs: LIST<TEXT> = split [a_clean] by "/"
    pn: NUMBER = count of [p_segs]
    an: NUMBER = count of [a_segs]
    if [pn] != [an]:
        return [res]
    mut i: NUMBER = 0
    repeat [pn] times:
        get [p_segs][i] or "" -> [ps]
        get [a_segs][i] or "" -> [as_seg]
        i += 1
        skip if [ps] == [as_seg]
        if not ([ps] starts with ":"):
            return [res]
        if [as_seg] is empty:
            return [res]
        pname: TEXT = call strip_prefix([ps], ":")
        set res[[pname]] = [as_seg]
    set res["matched"] = "1"
    return [res]

# Decode a `application/x-www-form-urlencoded` token (`+` -> space, `%XX` hex).
# @pure
# @param  raw  SLICE  Encoded token slice.
# @return MAP<TEXT, TEXT> Map with `ok` ("1"/"0"), `value`, and `error`.
task url_decode_strict(raw: SLICE) -> MAP<TEXT, TEXT>:
    mut res: map of TEXT
    if [raw] is empty:
        set res["ok"] = "1"
        set res["value"] = ""
        set res["error"] = ""
        return [res]
    raw_txt: TEXT = "[raw]"
    plus_sp: TEXT = replace "+" with " " in [raw_txt]
    if not ([plus_sp] contains "%"):
        set res["ok"] = "1"
        set res["value"] = [plus_sp]
        set res["error"] = ""
        return [res]
    bytes: LIST<TEXT> = split [plus_sp] by ""
    total: NUMBER = count of [bytes]
    mut out: LIST<TEXT> = []
    mut i: NUMBER = 0
    repeat [total] times:
        if [i] >= [total]:
            break
        get [bytes][i] or "" -> [ch]
        if [ch] != "%":
            add [ch] to [out]
            i += 1
            skip
        if [i] + 2 >= [total]:
            set res["ok"] = "0"
            set res["value"] = ""
            set res["error"] = "Truncated percent-encoding"
            return [res]
        get [bytes][[i] + 1] or "" -> [h1]
        get [bytes][[i] + 2] or "" -> [h2]
        if not (call is_ascii_hex_digit([h1])) or not (call is_ascii_hex_digit([h2])):
            set res["ok"] = "0"
            set res["value"] = ""
            set res["error"] = "Invalid percent-encoding `%[h1][h2]`"
            return [res]
        cp: NUMBER = (call hex_val([h1]) * 16) + call hex_val([h2])
        add call encode_utf8_cp([cp]) to [out]
        i += 3
    set res["ok"] = "1"
    set res["value"] = join [out] with ""
    set res["error"] = ""
    return [res]

# Parse an `application/x-www-form-urlencoded` body or query string into a map.
# @pure
# @param  encoded  SLICE  Raw query string or form body slice.
# @return MAP<TEXT, TEXT> Map with `ok` ("1"/"0"), `error`, and decoded `key -> value` entries.
task parse_form_urlencoded(encoded: SLICE) -> MAP<TEXT, TEXT>:
    mut out: map of TEXT
    set out["ok"] = "1"
    set out["error"] = ""
    if [encoded] is empty:
        return [out]
    enc_txt: TEXT = "[encoded]"
    pairs: LIST<TEXT> = split [enc_txt] by "&"
    each pair in [pairs]:
        skip if [pair] is empty
        sp: MAP<TEXT, TEXT> = call split_once([pair], "=")
        get [sp]["left"] or "" -> [raw_k]
        get [sp]["right"] or "" -> [raw_v]
        dk: MAP<TEXT, TEXT> = call url_decode_strict([raw_k])
        dv: MAP<TEXT, TEXT> = call url_decode_strict([raw_v])
        get [dk]["ok"] or "0" -> [k_ok]
        get [dv]["ok"] or "0" -> [v_ok]
        if [k_ok] != "1" or [v_ok] != "1":
            set out["ok"] = "0"
            set out["error"] = "Malformed URL-encoded parameter"
            return [out]
        get [dk]["value"] or "" -> [k_val]
        get [dv]["value"] or "" -> [v_val]
        set out[[k_val]] = [v_val]
    return [out]

# Parse `QUERY_STRING` slice into a decoded key-value map.
# @pure
# @param  query  SLICE  Raw `QUERY_STRING` slice.
# @return MAP<TEXT, TEXT> Decoded query parameter map with `ok` and `error` keys.
task parse_query_slice(query: SLICE) -> MAP<TEXT, TEXT>:
    return call parse_form_urlencoded([query])

# Check whether an `If-None-Match` header matches a response `ETag` (handles `*`, `W/`, lists).
# @pure
# @param  if_none_match  SLICE  Incoming `If-None-Match` header slice.
# @param  etag           SLICE  Current resource `ETag` (e.g. `"abc123"`).
# @return FLAG `true` when client cache is fresh and `304 Not Modified` applies.
task etag_matches(if_none_match: SLICE, etag: SLICE) -> FLAG:
    if [if_none_match] is empty or [etag] is empty:
        return false
    inm_txt: TEXT = call trim([if_none_match])
    if [inm_txt] == "*":
        return true
    etag_clean: TEXT = call strip_prefix(call trim([etag]), "W/")
    candidates: LIST<TEXT> = split [inm_txt] by ","
    each cand in [candidates]:
        c_clean: TEXT = call strip_prefix(call trim([cand]), "W/")
        if [c_clean] == [etag_clean]:
            return true
    return false

# Build a `304 Not Modified` response if `If-None-Match` matches `etag`, else `200 OK`.
# @pure
# @param  if_none_match  SLICE            Incoming `If-None-Match` header.
# @param  etag           SLICE            Resource `ETag` value.
# @param  headers        MAP<TEXT, TEXT>  Response headers.
# @param  body           TEXT             Full response body for `200 OK`.
# @return TEXT Complete HTTP/CGI response (`304` without body, or `200` with `ETag`).
task conditional_get_response(if_none_match: SLICE, etag: SLICE, headers: MAP<TEXT, TEXT>, body: TEXT) -> TEXT:
    mut h: MAP<TEXT, TEXT> = call set_safe_header([headers], "ETag", [etag])
    h = call with_security_headers([h])
    if call etag_matches([if_none_match], [etag]):
        return call build_http_response(HttpStatus.S304, [h], "")
    return call build_http_response(HttpStatus.S200, [h], [body])

# Resolve `req_path` inside `static_root`, blocking `..` traversal and null bytes.
# @pure
# @param  static_root  SLICE  Canonical root directory for static assets.
# @param  req_path     SLICE  Untrusted requested relative path.
# @return MAP<TEXT, TEXT> Map with `ok` ("1"/"0"), `status` ("200"/"403"/"404"), `path`, `error`.
task resolve_static_path(static_root: SLICE, req_path: SLICE) -> MAP<TEXT, TEXT>:
    mut res: map of TEXT
    if not (call is_safe_header_value([req_path])):
        set res["ok"] = "0"
        set res["status"] = "403"
        set res["path"] = ""
        set res["error"] = "Forbidden: invalid characters in path"
        return [res]
    root_norm: TEXT = call normalize_http_path([static_root])
    req_txt: TEXT = "[req_path]"
    clean_req: TEXT = call strip_prefix([req_txt], "/")
    if [clean_req] is empty:
        set res["ok"] = "0"
        set res["status"] = "404"
        set res["path"] = ""
        set res["error"] = "Not Found"
        return [res]
    joined: TEXT = call normalize_http_path("[root_norm]/[clean_req]")
    mut prefix_check: TEXT = "[root_norm]/"
    if [root_norm] == "/":
        prefix_check = "/"
    if [joined] != [root_norm] and not ([joined] starts with [prefix_check]):
        set res["ok"] = "0"
        set res["status"] = "403"
        set res["path"] = ""
        set res["error"] = "Forbidden: path traversal blocked"
        return [res]
    set res["ok"] = "1"
    set res["status"] = "200"
    set res["path"] = [joined]
    set res["error"] = ""
    return [res]

# Build a `405 Method Not Allowed` response with an explicit `Allow` header.
# @pure
# @param  allow_methods  TEXT  Comma-separated allowed HTTP methods (e.g. `"GET, POST"`).
# @return TEXT Complete HTTP/CGI `405` response.
task method_not_allowed_response(allow_methods: TEXT) -> TEXT:
    mut h: map of TEXT
    h = call set_safe_header([h], "Allow", [allow_methods])
    h = call set_safe_header([h], "Content-Type", "text/plain; charset=utf-8")
    h = call with_security_headers([h])
    return call build_http_response(HttpStatus.S405, [h], "405 Method Not Allowed")

# Parse an HTTP `Cookie` request header into a `name -> value` map.
# @pure
# @param  cookie_header  SLICE  Raw `Cookie` header slice.
# @return MAP<TEXT, TEXT> Map of cookie names to values.
task parse_cookies(cookie_header: SLICE) -> MAP<TEXT, TEXT>:
    mut out: map of TEXT
    if [cookie_header] is empty:
        return [out]
    hdr_txt: TEXT = "[cookie_header]"
    crumbs: LIST<TEXT> = split [hdr_txt] by ";"
    each item in [crumbs]:
        trimmed: TEXT = call trim([item])
        skip if [trimmed] is empty
        sp: MAP<TEXT, TEXT> = call split_once([trimmed], "=")
        get [sp]["found"] or "0" -> [found]
        skip if [found] != "1"
        get [sp]["left"] or "" -> [ck_name]
        get [sp]["right"] or "" -> [ck_val]
        k_clean: TEXT = call trim([ck_name])
        v_clean: TEXT = call trim([ck_val])
        skip if [k_clean] is empty
        set out[[k_clean]] = [v_clean]
    return [out]

# Format a secure `Set-Cookie` header value with `HttpOnly; SameSite=Lax` defaults.
# @pure
# @param  name     TEXT    Cookie name.
# @param  value    TEXT    Cookie value.
# @param  path     TEXT    Cookie `Path` attribute (defaults to `"/"`).
# @param  max_age  NUMBER  `Max-Age` in seconds (omitted if < 0).
# @param  secure   FLAG    Whether to include the `Secure` flag.
# @return TEXT Safe `Set-Cookie` header value, or `""` if CRLF/semicolon injection is detected.
task format_set_cookie(name: TEXT, value: TEXT, path: TEXT, max_age: NUMBER, secure: FLAG) -> TEXT:
    if not (call is_safe_header_name([name])) or not (call is_safe_header_value([value])):
        return ""
    if [value] contains ";":
        return ""
    mut ck_path: TEXT = call trim([path])
    if [ck_path] is empty:
        ck_path = "/"
    if not (call is_safe_header_value([ck_path])) or [ck_path] contains ";":
        return ""
    mut parts: LIST<TEXT> = ["[name]=[value]", "HttpOnly", "SameSite=Lax", "Path=[ck_path]"]
    if [max_age] >= 0:
        add "Max-Age=[max_age]" to [parts]
    if [secure]:
        add "Secure" to [parts]
    return join [parts] with "; "

# Parse a JSON request body via `chs-json`, returning `400` diagnostics (`line:col`) on error.
# @pure
# @param  body  SLICE  Raw JSON request body slice.
# @return MAP<TEXT, TEXT> Map with `ok` ("1"/"0"), `status` ("200"/"400"), `error`, and `doc` (JSON).
task parse_json_body(body: SLICE) -> MAP<TEXT, TEXT>:
    mut res: map of TEXT
    parsed: MAP<TEXT, TEXT> = call parse([body])
    if call json_is_error([parsed]):
        err_msg: TEXT = call json_error_message([parsed])
        set res["ok"] = "0"
        set res["status"] = "400"
        set res["error"] = [err_msg]
        set res["doc"] = ""
        return [res]
    set res["ok"] = "1"
    set res["status"] = "200"
    set res["error"] = ""
    set res["doc"] = call stringify([parsed])
    return [res]

# Build an HTTP/CGI JSON response with `Content-Type: application/json; charset=utf-8`.
# @pure
# @param  st   HttpStatus       HTTP status enum.
# @param  val  MAP<TEXT, TEXT>  Parsed or constructed `JsonValue` map.
# @return TEXT Complete HTTP/CGI JSON response with security headers.
task json_response(st: HttpStatus, val: MAP<TEXT, TEXT>) -> TEXT:
    mut h: map of TEXT
    h = call set_safe_header([h], "Content-Type", "application/json; charset=utf-8")
    h = call with_security_headers([h])
    body: TEXT = call stringify([val])
    return call build_http_response([st], [h], [body])

# Write a compact one-line access log (`METHOD PATH STATUS`) to stderr without touching stdout.
# @param  method       TEXT    HTTP method.
# @param  path         TEXT    Request path.
# @param  status_code  NUMBER  HTTP status code.
task log_access_stderr(method: TEXT, path: TEXT, status_code: NUMBER):
    m_clean: TEXT = call escape_ascii([method])
    p_clean: TEXT = call escape_ascii([path])
    append "[m_clean] [p_clean] [status_code]\n" to "/dev/stderr" or skip
