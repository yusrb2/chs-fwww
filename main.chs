# main.chs - CGI Entry Point, Route Dispatcher, & Built-in Unit Tests

import "./lib/fwww.chs"
import "./lib/prod.chs"
import "./lib/v2.chs"
import "./lib/v3.chs"
import "./lib/auth.chs"
import "./lib/log.chs"
import "./lib/session.chs"
import "./lib/rate_limit.chs"
import "./lib/upload.chs"
import "./lib/metrics.chs"
import "./core/validate.chs"
import "./models/user.chs"
import "./features/users/list.chs"
import "./features/users/create.chs"
import "./features/users/delete.chs"

# Lazily initialize CGI session cookie and database connection only for DB-backed routes.
# @return FLAG `true` if database configuration is valid and reachable.
task ensure_db_ready() -> FLAG:
    _sid: call session_init()
    db_ok: call connect_db()
    if not [db_ok]:
        call render_error(500, "Missing or invalid DB_DRIVER / DB_TARGET in .env or environment")
        return false
    return true

# Dispatch an incoming HTTP request using single-pass key parsing, fast-path static routes,
# early method guard, and lazy DB/session initialization.
# @return void
task dispatch_http():
    env "REQUEST_METHOD" or "GET" -> [raw_method]
    http_m: call parse_http_method([raw_method])
    if not http_m.method_is_allowed():
        call render_error(405, "Unsupported HTTP method: [raw_method]")
        return

    req_key: call parse_request_key()
    if req_key.route_matches_key("GET /health"):
        do health_handler
        return
    if req_key.route_matches_key("GET /metrics"):
        do metrics_handler
        return
    if req_key.route_matches_key("GET /events"):
        call sse_begin()
        call sse_send("ping", "ok")
        return
    if req_key.route_matches_key("GET /") or req_key.route_matches_key("GET /users"):
        if not call ensure_db_ready():
            return
        do users_list
        return
    if req_key.route_matches_key("GET /users/:id"):
        if not call ensure_db_ready():
            return
        do users_show_json
        return
    if req_key.route_matches_key("POST /users"):
        if not call ensure_db_ready():
            return
        do users_create
        return
    if req_key.route_matches_key("POST /users/delete"):
        if not call ensure_db_ready():
            return
        do users_delete
        return
    call render_error(404, "Unmatched route: [req_key]")

do dispatch_http

# -----------------------------------------------------------------------------
# Built-in Unit Tests (`chant test --sanitize main.chs`)
# Automatically excluded from production binaries compiled via `chant build`.
# -----------------------------------------------------------------------------

test "pure text length, search, and positive ID validators":
    assert call is_length_between("Budi", 2, 80) is true
    assert call is_length_between("A", 2, 80) is false
    assert call is_length_between("   ", 2, 80) is false
    assert call is_positive_id("1") is true
    assert call is_positive_id("42") is true
    assert call is_positive_id("0") is false
    assert call is_positive_id("-5") is false
    assert call is_positive_id("1 OR 1=1") is false
    assert call validate_search_error("") is ""
    assert call validate_search_error("budi") is ""

test "pure email format and educational error messages":
    assert call is_valid_email("Budi@Example.com") is true
    assert call is_valid_email("ani.sari@kampus.ac.id") is true
    assert call is_valid_email("tanpa-at.com") is false
    assert call is_valid_email("budi@localhost") is false
    assert call validate_name_error(" ") contains "spasi"
    assert call validate_email_error("budi") contains "nama@domain.com"
    assert call validate_id_error("-1") contains "angka bulat positif"

test "sql_escape, html_escape, url_decode, and parameter binding safety":
    assert call sql_escape("' OR 1=1 --") is "'' OR 1=1 --"
    assert call html_escape("<script>alert(1)</script>") is "&lt;script&gt;alert(1)&lt;/script&gt;"
    assert call url_decode("nama=Budi%20Santoso&mail=budi%40x.com") is "nama=Budi Santoso&mail=budi@x.com"
    bound: call build_sqlite_bind_sql(["' OR 1=1 --", "a,b|c\nd"])
    assert [bound] contains "('?1', ''' OR 1=1 --')"
    assert [bound] contains "('?2', 'a,b|c\nd')"

test "password_hash, password_verify, and auth session guards":
    hashed: call password_hash("secret-chant-pass")
    assert [hashed] starts with "pbkdf2-sha256$100000$"
    assert call password_verify("secret-chant-pass", [hashed]) is true
    assert call password_verify("wrong-password", [hashed]) is false
    call auth_logout()
    assert call auth_current_user_id() is 0
    assert call auth_login(7) is true
    assert call auth_current_user_id() is 7
    assert call require_auth() is true
    call auth_logout()
    assert call auth_current_user_id() is 0

test "upload_save_safe enforces traversal, extension whitelist, and max bytes":
    bad_trav: call upload_save_safe("../../evil.sh", "echo pwn", "txt,png", 1024)
    assert [bad_trav] is ""
    bad_ext: call upload_save_safe("shell.php", "<?php ?>", "txt,png,jpg,pdf", 1024)
    assert [bad_ext] is ""
    bad_size: call upload_save_safe("big.txt", "1234567890", "txt", 5)
    assert [bad_size] is ""
    good_txt: call upload_save_safe("notes.txt", "hello-safe", "txt,png", 1024)
    assert [good_txt] ends with ".txt"
    run exec ["rm", "-f", "./uploads/[good_txt]"] or skip

test "etag_hash and cache_control generate deterministic safe headers":
    e1: call etag_hash("<h1>Hello Chant</h1>")
    e2: call etag_hash("<h1>Hello Chant</h1>")
    e3: call etag_hash("<h1>Hello World</h1>")
    assert [e1] is [e2]
    assert [e1] is not [e3]
    assert [e1] starts with "\""
    assert [e1] ends with "\""
    cc1: call cache_control("public, max-age=60")
    assert [cc1] is "Cache-Control: public, max-age=60"
    cc2: call cache_control("")
    assert [cc2] is "Cache-Control: no-store, private"

test "metrics_prometheus_body formats standard Prometheus counters and gauges":
    txt: call metrics_prometheus_body("42", "1", "5", "8192", "3", "1")
    assert [txt] contains "# TYPE fwww_requests_total counter"
    assert [txt] contains "fwww_requests_total 42"
    assert [txt] contains "fwww_responses_304_total 5"
    assert [txt] contains "fwww_bytes_sent_total 8192"
    assert [txt] contains "fwww_active_connections 3"
    assert [txt] contains "fwww_db_up 1"

test "request_id and log_request_id return non-empty tracing IDs":
    rid: call request_id()
    assert [rid] is not empty
    lrid: call log_request_id()
    assert [lrid] is not empty

test "std/utf8 validation, slice_utf8_input, and FwwwErr Result propagation":
    ok_res: call validate_utf8_input("Halo Chant")
    assert ok_res.is_ok()
    sub_res: call slice_utf8_input("Halo Chant", 0, 4)
    assert sub_res.is_ok()
    bad_slice: call slice_utf8_input("Halo", 10, 2)
    assert not bad_slice.is_ok()
    e1: FwwwErr = FwwwErr.INVALID_UTF8
    e2: FwwwErr = e1.clone()
    assert [e1] == [e2]

test "exhaustive enum middleware dispatch":
    h1: call apply_middleware(MiddlewareKind.SECURITY_HEADERS)
    assert [h1] contains "X-Frame-Options: DENY"
    h2: call apply_middleware(MiddlewareKind.CORS_PUBLIC)
    assert [h2] contains "Access-Control-Allow-Origin: *"
    h3: call apply_middleware(MiddlewareKind.NO_CACHE)
    assert [h3] contains "Cache-Control: no-store"
    h4: call apply_middleware(MiddlewareKind.REQUEST_TRACE)
    assert [h4] contains "X-Powered-By: chs-fwww"

bench "route_matches_key and middleware dispatch":
    k: TEXT = black_box("GET /users/42")
    m: FLAG = call route_matches_key([k], "GET /users/:id")
    h: TEXT = call apply_middleware(MiddlewareKind.SECURITY_HEADERS)
    _sink1: black_box([m])
    _sink2: black_box([h])

bench "html_escape and utf8_is_valid":
    s: TEXT = black_box("<script>alert('xss')</script>")
    esc: TEXT = call html_escape([s])
    ok: FLAG = call utf8_is_valid([s])
    _sink1: black_box([esc])
    _sink2: black_box([ok])

test "prod: urlencoded, multipart, and 413 max_body_bytes":
    assert call check_content_length_limit("1024", 2048).is_ok()
    assert not call check_content_length_limit("4096", 2048).is_ok()
    form_res: call parse_urlencoded_checked("name=Budi+Santoso&msg=Hi%21", 1024)
    assert form_res.is_ok()
    bad_pct: call parse_urlencoded_checked("name=%ZZ", 1024)
    assert not bad_pct.is_ok()
    mp_body: SLICE = "--b123\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.txt\"\r\nContent-Type: text/plain\r\n\r\nhello\r\n--b123--\r\n"
    mp_res: call parse_multipart_checked([mp_body], "multipart/form-data; boundary=b123", 1024)
    assert mp_res.is_ok()

test "prod: cookies, signed cookies, CSRF double-submit, and CORS":
    cmap: MAP<TEXT, TEXT> = call parse_cookies_map("sid=abc; csrf=tok123")
    get [cmap]["csrf"] or "" -> [ctok]
    assert [ctok] == "tok123"
    sc: TEXT = call format_set_cookie("sid", "abc", "/", 3600, true, true, SameSite.Lax)
    assert [sc] contains "HttpOnly"
    assert [sc] contains "SameSite=Lax"
    signed: TEXT = call sign_cookie_value("my-secret", "user42")
    assert call verify_signed_cookie("my-secret", [signed]).is_ok()
    assert not call verify_signed_cookie("my-secret", "user42.00000000000000000000000000000000").is_ok()
    assert call verify_csrf_double_submit("tok123", "tok123").is_ok()
    assert not call verify_csrf_double_submit("tok123", "wrong").is_ok()
    chdrs: TEXT = call cors_headers("https://app.test", "https://app.test", true)
    assert [chdrs] contains "Access-Control-Allow-Methods"

test "prod: dynamic router (:param), 404 vs 405 Allow, group, static ETag/304":
    pr: call match_route_params("/users/:id/posts/:slug", "/users/42/posts/hello")
    assert pr.is_ok()
    routes: LIST<TEXT> = ["GET /users/:id", "POST /users"]
    r_ok: call dispatch_404_or_405("GET", "/users/42", [routes])
    assert r_ok.is_ok()
    r_405: call dispatch_404_or_405("DELETE", "/users/42", [routes])
    assert r_405.is_ok()
    assert not call dispatch_404_or_405("GET", "/missing", [routes]).is_ok()
    assert call group_route("/api/v1/", "/users/:id") == "/api/v1/users/:id"
    assert not call serve_static_checked("../../etc/passwd", "", "x").is_ok()
    st_ok: call serve_static_checked("app.css", "", "body{}")
    assert st_ok.is_ok()

test "prod: parameterized query, defer tx state, and content-aware errors":
    mut ps: LIST<TEXT> = []
    add call sql_param(SqlParamKind.Int, "42") to [ps]
    add call sql_param(SqlParamKind.Text, "Budi") to [ps]
    pq: TEXT = call build_param_query("SELECT * FROM users WHERE id=? AND name=?", [ps])
    assert [pq] contains "int:42"
    assert call tx_finalize_state(false) == "rolled_back"
    assert call tx_finalize_state(true) == "committed"
    rid: TEXT = call resolve_request_id("req-abc-123", 1)
    assert [rid] == "req-abc-123"
    j_err: TEXT = call format_content_aware_error(FwwwErr.NOT_FOUND, "application/json", [rid], false, "secret sql")
    assert [j_err] contains "\"status\":404"
    assert not ([j_err] contains "secret sql")
    h_err: TEXT = call format_content_aware_error(FwwwErr.BAD_REQUEST, "text/html", [rid], false, "<script>")
    assert [h_err] contains "<!doctype html>"
    assert not ([h_err] contains "<script>")

bench "prod: dynamic router match_route_params":
    p: SLICE = black_box("/users/:id/posts/:slug")
    a: SLICE = black_box("/users/42/posts/hello-world")
    r: call match_route_params([p], [a])
    _sink: black_box([r])

bench "prod: decode_url_component zero-copy fast path":
    s: SLICE = black_box("plain_ascii_field_value_12345")
    r: call decode_url_component([s])
    _sink: black_box([r])

test "v2: HTTP/1.1 parser, smuggling 400, header limit 413, and Keep-Alive":
    ok_req: call parse_http1_request("GET /api/users HTTP/1.1\r\nHost: localhost\r\nConnection: keep-alive\r\n", 8192, 64)
    assert ok_req.is_ok()
    smuggle: call parse_http1_request("POST / HTTP/1.1\r\nContent-Length: 5\r\nTransfer-Encoding: chunked\r\n", 8192, 64)
    assert not smuggle.is_ok()
    too_big: call parse_http1_request("GET / HTTP/1.1\r\nHost: localhost\r\n", 10, 64)
    assert not too_big.is_ok()

test "v2: streaming limit, chunked framing, SSE, and sendfile headers":
    assert call stream_body_check(512, 1024, 1048576).is_ok()
    assert not call stream_body_check(2097152, 1024, 1048576).is_ok()
    assert call format_chunk("hello") == "5\r\nhello\r\n"
    sse: TEXT = call format_sse_event("msg", "7", "hi")
    assert [sse] contains "event: msg"
    assert [sse] contains "data: hi"
    sf: call serve_file_headers("app.css", 128, "", "W/\"1\"")
    assert sf.is_ok()
    assert not call serve_file_headers("../etc/passwd", 128, "", "W/\"1\"").is_ok()

test "v2: WebSocket RFC 6455 SHA-1/Base64 vector and frame parser":
    acc: TEXT = call ws_accept_key("dGhlIHNhbXBsZSBub25jZQ==")
    assert [acc] == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="
    hs: TEXT = call ws_handshake_response("dGhlIHNhbXBsZSBub25jZQ==")
    assert [hs] contains "HTTP/1.1 101 Switching Protocols"
    f_ok: call parse_ws_frame_header(129, 133, 0, 65536)
    assert f_ok.is_ok()
    f_big: call parse_ws_frame_header(130, 254, 131072, 65536)
    assert not f_big.is_ok()

test "v2: fixed ring-buffer JobQueue backpressure":
    q: LIST<TEXT> = []
    assert call ring_enqueue([q], 1, "j1").is_ok()
    full_q: LIST<TEXT> = ["j1"]
    assert not call ring_enqueue([full_q], 1, "j2").is_ok()
    assert call ring_dequeue([full_q]).is_ok()
    empty_q: LIST<TEXT> = []
    assert not call ring_dequeue([empty_q]).is_ok()

bench "v2: HTTP/1.1 zero-copy request parser":
    raw: SLICE = black_box("GET /users/42 HTTP/1.1\r\nHost: localhost\r\nConnection: keep-alive\r\n")
    r: call parse_http1_request([raw], 8192, 64)
    _sink: black_box([r])

bench "v2: SSE event formatting":
    ev: SLICE = black_box("ping")
    id_s: SLICE = black_box("42")
    data: SLICE = black_box("{\"ok\":true}")
    out: call format_sse_event([ev], [id_s], [data])
    _sink: black_box([out])

test "v3: cross-platform Poller backend selection & PollEvent":
    assert call poller_backend_for_os("linux") is PollBackend.Epoll
    assert call poller_backend_for_os("macos") is PollBackend.Kqueue
    assert call poller_backend_for_os("windows") is PollBackend.WsaPoll
    ev: TEXT = call poll_event_encode(7, PollInterest.ReadWrite)
    assert [ev] contains "7"
    assert call poll_event_fd([ev]).is_ok()

test "v3: HTTP/2 preface, 9-byte frame header, and HPACK static table":
    pref: SLICE = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\nextra"
    assert call h2_check_preface([pref]).is_ok()
    assert not call h2_check_preface("GET / HTTP/1.1\r\n").is_ok()
    enc_h: TEXT = call h2_encode_frame_header(16, H2FrameType.Settings, 0, 0)
    assert [enc_h] == "0,0,16,4,0,0,0,0,0"
    assert call h2_decode_frame_header(0, 0, 16, 4, 0, 0, 0, 0, 0).is_ok()
    assert not call h2_decode_frame_header(0, 0, 1, 99, 0, 0, 0, 0, 0).is_ok()
    assert call hpack_static_entry(2).is_ok()
    assert not call hpack_static_entry(99).is_ok()

test "v3: Accept-Encoding negotiation, pre-compressed sendfile, and min_bytes":
    assert call parse_accept_encoding("gzip;q=0.5, br;q=0.9, zstd;q=1.0") is Encoding.Zstd
    assert call parse_accept_encoding("gzip;q=0.8, br;q=0.4") is Encoding.Gzip
    assert call parse_accept_encoding("") is Encoding.Identity
    assert not call should_compress_body("text/html", 512, 1024, false)
    assert call should_compress_body("application/json", 2048, 1024, false)
    ch: call send_file_compressed_headers("app.js", "gzip, br", true, true, 100, "W/\"1\"")
    assert ch.is_ok()

test "v3: FanOut deadline & distributed RateLimiter / RESP2 protocol":
    assert call fanout_plan_check(3, 16, 500).is_ok()
    assert not call fanout_plan_check(32, 16, 500).is_ok()
    assert call fanout_remaining_ms(1000, 1200, 500) is 300
    assert call fanout_remaining_ms(1000, 1600, 500) is 0
    assert call inmem_rate_limit(2, 5).is_ok()
    assert not call inmem_rate_limit(5, 5).is_ok()
    cmd_args: LIST<TEXT> = ["GET", "hello"]
    assert call resp_encode_cmd([cmd_args]) == "*2\r\n$3\r\nGET\r\n$5\r\nhello\r\n"
    assert call resp_decode_reply("+OK\r\n").is_ok()
    assert call resp_decode_reply("$5\r\nhello\r\n").is_ok()
    assert not call resp_decode_reply("-ERR bad\r\n").is_ok()
    assert not call resp_decode_reply("$-1\r\n").is_ok()

bench "v3: HTTP/2 frame header + HPACK static decode":
    h: call h2_decode_frame_header(0, 0, 16, 1, 4, 0, 0, 0, 1)
    e: call hpack_static_entry(2)
    _s1: black_box([h])
    _s2: black_box([e])

bench "v3: parse_accept_encoding negotiation":
    hdr: SLICE = black_box("gzip;q=0.5, br;q=0.9, zstd;q=1.0")
    enc: call parse_accept_encoding([hdr])
    _sink: black_box([enc])

bench "v3: RESP2 bulk reply decode":
    raw: SLICE = black_box("$5\r\nhello\r\n")
    r: call resp_decode_reply([raw])
    _sink: black_box([r])
