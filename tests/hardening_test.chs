# tests/hardening_test.chs - Unit tests for HTTP/CGI hardening & zero-copy helpers
#
# Run with: `chant test tests/hardening_test.chs`

import "../lib/http_hardening.chs"

test "header injection guard and default security headers":
    assert call is_safe_header_name("Content-Type") is true
    assert call is_safe_header_name("X-Custom\r\nEvil") is false
    assert call is_safe_header_name("") is false
    assert call is_safe_header_value("text/html; charset=utf-8") is true
    assert call is_safe_header_value("ok\r\nSet-Cookie: admin=1") is false
    assert call is_safe_header_value("bad\nline") is false

    mut hdrs: map of TEXT
    hdrs = call set_safe_header([hdrs], "X-Bad\r\nKey", "val")
    hdrs = call set_safe_header([hdrs], "X-Test", "bad\nval")
    hdrs = call set_safe_header([hdrs], "Content-Type", "text/plain")
    hdrs = call with_security_headers([hdrs])

    resp: call build_http_response(HttpStatus.S200, [hdrs], "hello")
    assert [resp] contains "Status: 200 OK"
    assert [resp] contains "Content-Type: text/plain"
    assert [resp] contains "X-Content-Type-Options: nosniff"
    assert [resp] contains "X-Frame-Options: DENY"
    assert [resp] contains "Referrer-Policy: no-referrer"
    assert [resp] contains "Cache-Control: no-store"
    assert not ([resp] contains "X-Bad")
    assert not ([resp] contains "X-Test")

test "static path traversal guard":
    bad: call resolve_static_path("public", "../../etc/passwd")
    get [bad]["ok"] -> [bad_ok] or stop "missing"
    get [bad]["status"] -> [bad_st] or stop "missing"
    assert [bad_ok] is "0"
    assert [bad_st] is "403"

    bad_back: call resolve_static_path("public", "..\\secret")
    get [bad_back]["ok"] -> [bb_ok] or stop "missing"
    get [bad_back]["status"] -> [bb_st] or stop "missing"
    assert [bb_ok] is "0"
    assert [bb_st] is "403"

    good: call resolve_static_path("public", "/css/app.css")
    get [good]["ok"] -> [g_ok] or stop "missing"
    get [good]["status"] -> [g_st] or stop "missing"
    get [good]["path"] -> [g_path] or stop "missing"
    assert [g_ok] is "1"
    assert [g_st] is "200"
    assert [g_path] is "public/css/app.css"

    root_req: call resolve_static_path("public", "/")
    get [root_req]["ok"] -> [rr_ok] or stop "missing"
    get [root_req]["status"] -> [rr_st] or stop "missing"
    assert [rr_ok] is "0"
    assert [rr_st] is "404"

test "bounded CONTENT_LENGTH validation":
    ok_empty: call check_body_size("", 1048576)
    get [ok_empty]["ok"] -> [oe_ok] or stop "missing"
    get [ok_empty]["bytes"] -> [oe_b] or stop "missing"
    assert [oe_ok] is "1"
    assert [oe_b] is "0"

    ok_fit: call check_body_size("1024", 1048576)
    get [ok_fit]["ok"] -> [of_ok] or stop "missing"
    get [ok_fit]["bytes"] -> [of_b] or stop "missing"
    assert [of_ok] is "1"
    assert [of_b] is "1024"

    too_big: call check_body_size("1048577", 1048576)
    get [too_big]["ok"] -> [tb_ok] or stop "missing"
    get [too_big]["status"] -> [tb_st] or stop "missing"
    assert [tb_ok] is "0"
    assert [tb_st] is "413"

    invalid_num: call check_body_size("abc", 1048576)
    get [invalid_num]["ok"] -> [in_ok] or stop "missing"
    get [invalid_num]["status"] -> [in_st] or stop "missing"
    assert [in_ok] is "0"
    assert [in_st] is "400"

    neg_num: call check_body_size("-5", 1048576)
    get [neg_num]["ok"] -> [nn_ok] or stop "missing"
    get [neg_num]["status"] -> [nn_st] or stop "missing"
    assert [nn_ok] is "0"
    assert [nn_st] is "400"

test "url_decode_strict, form parsing, query parsing, and route matching":
    dec_ok: call url_decode_strict("hello+world%21%20%40")
    get [dec_ok]["ok"] -> [do_ok] or stop "missing do_ok"
    get [dec_ok]["value"] -> [do_val] or stop "missing do_val"
    assert [do_ok] is "1"
    assert [do_val] is "hello world! @"

    dec_bad: call url_decode_strict("bad%ZZval")
    get [dec_bad]["ok"] -> [db_ok] or stop "missing db_ok"
    assert [db_ok] is "0"

    dec_trunc: call url_decode_strict("trunc%2")
    get [dec_trunc]["ok"] -> [dt_ok] or stop "missing dt_ok"
    assert [dt_ok] is "0"

    form: call parse_form_urlencoded("name=Budi+Santoso&role=dev%20ops")
    get [form]["ok"] -> [f_ok] or stop "missing f_ok"
    get [form]["name"] -> [f_name] or stop "missing f_name"
    get [form]["role"] -> [f_role] or stop "missing f_role"
    assert [f_ok] is "1"
    assert [f_name] is "Budi Santoso"
    assert [f_role] is "dev ops"

    form_bad: call parse_form_urlencoded("name=bad%ZZ")
    get [form_bad]["ok"] -> [fb_ok] or stop "missing fb_ok"
    assert [fb_ok] is "0"

    q: call parse_query_slice("page=2&sort=asc")
    get [q]["ok"] -> [q_ok] or stop "missing q_ok"
    get [q]["page"] -> [q_page] or stop "missing q_page"
    get [q]["sort"] -> [q_sort] or stop "missing q_sort"
    assert [q_ok] is "1"
    assert [q_page] is "2"
    assert [q_sort] is "asc"

    r_hit: call match_route_slice("/users/:id/posts/:post_id", "/users/42/posts/99")
    get [r_hit]["matched"] -> [rh_m] or stop "missing rh_m"
    get [r_hit]["id"] -> [rh_id] or stop "missing rh_id"
    get [r_hit]["post_id"] -> [rh_pid] or stop "missing rh_pid"
    assert [rh_m] is "1"
    assert [rh_id] is "42"
    assert [rh_pid] is "99"

    r_miss: call match_route_slice("/users/:id", "/posts/42")
    get [r_miss]["matched"] -> [rm_m] or stop "missing rm_m"
    assert [rm_m] is "0"

test "cookie parsing and format_set_cookie hardening":
    ck: call parse_cookies("sid=abc123; theme=dark; empty=")
    get [ck]["sid"] -> [ck_sid] or stop "missing"
    get [ck]["theme"] -> [ck_theme] or stop "missing"
    assert [ck_sid] is "abc123"
    assert [ck_theme] is "dark"

    sc_sec: call format_set_cookie("sid", "tok1", "/", 3600, true)
    assert [sc_sec] contains "sid=tok1; HttpOnly; SameSite=Lax; Path=/; Max-Age=3600; Secure"

    sc_bad: call format_set_cookie("sid;bad", "tok1", "/", 3600, false)
    assert [sc_bad] is ""

    sc_crlf: call format_set_cookie("sid", "tok1\r\nEvil: 1", "/", 0, false)
    assert [sc_crlf] is ""

test "escape_html, ETag 304 conditional GET, and 405 Allow":
    esc: call escape_html("<script>\"a\" & 'b'</script>")
    assert [esc] is "&lt;script&gt;&quot;a&quot; &amp; &#39;b&#39;&lt;/script&gt;"

    assert call etag_matches("\"v1\"", "\"v1\"") is true
    assert call etag_matches("W/\"v1\"", "\"v1\"") is true
    assert call etag_matches("*", "\"v1\"") is true
    assert call etag_matches("\"v2\"", "\"v1\"") is false

    mut hdrs: map of TEXT
    hdrs = call set_safe_header([hdrs], "Content-Type", "text/plain")
    r_304: call conditional_get_response("\"v1\"", "\"v1\"", [hdrs], "payload")
    assert [r_304] contains "Status: 304 Not Modified"
    assert [r_304] contains "ETag: \"v1\""
    assert not ([r_304] contains "payload")

    r_200: call conditional_get_response("\"v0\"", "\"v1\"", [hdrs], "payload")
    assert [r_200] contains "Status: 200 OK"
    assert [r_200] contains "ETag: \"v1\""
    assert [r_200] contains "payload"

    r_405: call method_not_allowed_response("GET, POST")
    assert [r_405] contains "Status: 405 Method Not Allowed"
    assert [r_405] contains "Allow: GET, POST"

test "parse_json_body diagnostics and json_response":
    bad_json: call parse_json_body("{\"a\": ")
    get [bad_json]["ok"] -> [bj_ok] or stop "missing"
    get [bad_json]["status"] -> [bj_st] or stop "missing"
    get [bad_json]["error"] -> [bj_err] or stop "missing"
    assert [bj_ok] is "0"
    assert [bj_st] is "400"
    assert [bj_err] contains ":"

    good_json: call parse_json_body("{\"ok\":true,\"n\":7}")
    get [good_json]["ok"] -> [gj_ok] or stop "missing"
    get [good_json]["status"] -> [gj_st] or stop "missing"
    get [good_json]["doc"] -> [gj_doc] or stop "missing"
    assert [gj_ok] is "1"
    assert [gj_st] is "200"
    assert [gj_doc] contains "7"

    payload: MAP<TEXT, TEXT> = call parse("{\"status\":\"ok\"}")
    j_resp: call json_response(HttpStatus.S200, [payload])
    assert [j_resp] contains "Status: 200 OK"
    assert [j_resp] contains "Content-Type: application/json; charset=utf-8"
    assert [j_resp] contains "\"status\""
