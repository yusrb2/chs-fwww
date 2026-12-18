# tests/smoke_test.chs - Automated HTTP/CGI End-to-End Smoke Integration Tests
#
# Run directly with: `chant test --sanitize tests/smoke_test.chs` (or via `./fwww test`).
# Spawns isolated CGI binary executions against a temporary SQLite database in `/tmp`
# so development data (`app.db`) and `.env` are never modified.

import "../lib/fwww.chs"
import "../lib/session.chs"
import "../lib/rate_limit.chs"
import "../lib/i18n.chs"
import "../lib/mail.chs"
import "../lib/auth.chs"
import "../lib/api_auth.chs"
import "../lib/export.chs"
import "../core/validate.chs"

# Build the CGI binary into `/tmp/chs_fwww_smoke.cgi` and migrate `/tmp/chs_fwww_smoke.db`.
# @return TEXT Path to built CGI binary, or "" on setup error.
task smoke_setup() -> TEXT:
    cgi_bin: "/tmp/chs_fwww_smoke.cgi"
    test_db: "/tmp/chs_fwww_smoke.db"
    run exec ["rm", "-f", [cgi_bin], [test_db], "/tmp/chs_fwww_smoke.log"] or skip
    mut chant_bin: "chant"
    if "/home/yusrTix/Projects/chant-lang/target/release/chant" exists:
        chant_bin = "/home/yusrTix/Projects/chant-lang/target/release/chant"
    run exec [[chant_bin], "build", "main.chs", "-o", [cgi_bin]] or:
        return ""
    run exec ["sqlite3", "-batch", "-cmd", ".read migrations/001_create_users.sql", [test_db], ""] or:
        return ""
    return [cgi_bin]

# Execute one simulated CGI HTTP request against `cgi_bin` with stdin body and overrides.
# @param  cgi_bin    TEXT  Compiled CGI executable path.
# @param  method     TEXT  HTTP method ("GET" or "POST").
# @param  path_info  TEXT  CGI PATH_INFO value (e.g. "/users").
# @param  body       TEXT  URL-encoded POST body (or "" for GET).
# @param  cookie     TEXT  HTTP_COOKIE header string (or "").
# @param  app_env    TEXT  APP_ENV override ("development" or "production").
# @param  db_drv     TEXT  DB_DRIVER override (e.g. "sqlite" or "invalid").
# @param  ip_addr    TEXT  REMOTE_ADDR override (for isolated rate-limit testing).
# @return TEXT Complete raw CGI stdout (headers + blank line + HTML/JSON body).
task smoke_cgi(cgi_bin: TEXT, method: TEXT, path_info: TEXT, body: TEXT, cookie: TEXT, app_env: TEXT, db_drv: TEXT, ip_addr: TEXT) -> TEXT:
    mut py: "import os, subprocess, sys\n"
    py = "[py]cgi_bin, m, p, body, ck, env_mode, drv, ip = sys.argv\[1:9\]\n"
    py = "[py]env = os.environ.copy()\n"
    py = "[py]env\['REQUEST_METHOD'\] = m\n"
    py = "[py]env\['PATH_INFO'\] = p\n"
    py = "[py]env\['QUERY_STRING'\] = ''\n"
    py = "[py]env\['CONTENT_TYPE'\] = 'application/x-www-form-urlencoded'\n"
    py = "[py]env\['CONTENT_LENGTH'\] = str(len(body.encode('utf-8')))\n"
    py = "[py]env\['DB_TARGET'\] = '/tmp/chs_fwww_smoke.db'\n"
    py = "[py]env\['LOG_PATH'\] = '/tmp/chs_fwww_smoke.log'\n"
    py = "[py]env\['APP_ENV'\] = env_mode\n"
    py = "[py]env\['DB_DRIVER'\] = drv\n"
    py = "[py]env\['REMOTE_ADDR'\] = ip\n"
    py = "[py]env\['RATE_LIMIT_MAX'\] = '2'\n"
    py = "[py]env\['RATE_LIMIT_WINDOW_SEC'\] = '60'\n"
    py = "[py]if ck: env\['HTTP_COOKIE'\] = ck\n"
    py = "[py]else: env.pop('HTTP_COOKIE', None)\n"
    py = "[py]r = subprocess.run(\[cgi_bin\], input=body, env=env, text=True, capture_output=True)\n"
    py = "[py]print(r.stdout, end='')\n"
    capture exec ["python3", "-c", [py], [cgi_bin], [method], [path_info], [body], [cookie], [app_env], [db_drv], [ip_addr]] -> [out] or:
        return ""
    return [out]

# Extract `fwww_sid=...` cookie string and `_csrf` hidden input value from a GET response.
# @param  raw_resp  TEXT  Raw CGI response from `smoke_cgi`.
# @return TEXT Pipe-delimited `"cookie|csrf"` string.
task smoke_extract_session(raw_resp: TEXT) -> TEXT:
    mut py: "import re, sys\n"
    py = "[py]txt = sys.argv\[1\]\n"
    py = "[py]cm = re.search(r'^Set-Cookie:\\s*(fwww_sid=\[^;\\r\\n\]+)', txt, re.M)\n"
    py = "[py]tm = re.search(r'name=\"_csrf\" value=\"(\[0-9a-f\]{32})\"', txt)\n"
    py = "[py]print((cm.group(1) if cm else '') + '|' + (tm.group(1) if tm else ''), end='')\n"
    capture exec ["python3", "-c", [py], [raw_resp]] -> [pair] or:
        return "|"
    return [pair]

test "smoke HTTP/CGI GET 200, security headers, 404, 403, PRG 303, XSS, SQLi, 429, and 500 prod":
    cgi_bin: call smoke_setup()
    assert [cgi_bin] is not ""

    # 1. GET /users -> 200 + security headers + _csrf
    r_get: call smoke_cgi([cgi_bin], "GET", "/users", "", "", "development", "sqlite", "10.8.0.1")
    assert [r_get] contains "Status: 200 OK"
    assert [r_get] contains "X-Content-Type-Options: nosniff"
    assert [r_get] contains "X-Frame-Options: DENY"
    assert [r_get] contains "Referrer-Policy: strict-origin-when-cross-origin"
    assert [r_get] contains "Content-Security-Policy: default-src 'self'"
    assert [r_get] contains "name=\"_csrf\""

    sess_pair: call smoke_extract_session([r_get])
    split [sess_pair] by "|" -> [ck, csrf] or stop "Failed extracting session"

    # 2. Unknown route -> custom 404 template
    r_404: call smoke_cgi([cgi_bin], "GET", "/route-tidak-ada", "", [ck], "development", "sqlite", "10.8.0.1")
    assert [r_404] contains "Status: 404 Not Found"
    assert [r_404] contains "Halaman Tidak Ditemukan"

    # 3. POST /users without CSRF -> custom 403 template
    r_403: call smoke_cgi([cgi_bin], "POST", "/users", "name=Mallory&email=m%40x.com", [ck], "development", "sqlite", "10.8.0.2")
    assert [r_403] contains "Status: 403 Forbidden"
    assert [r_403] contains "Akses Ditolak"

    # 4. POST /users with valid CSRF -> 303 PRG redirect
    r_303: call smoke_cgi([cgi_bin], "POST", "/users", "_csrf=[csrf]&name=Budi&email=budi%40x.com", [ck], "development", "sqlite", "10.8.0.3")
    assert [r_303] contains "Status: 303 See Other"
    assert [r_303] contains "Location: /users"

    # 5. XSS + SQLi payloads escaped in HTML & isolated from SQL
    r_xss: call smoke_cgi([cgi_bin], "POST", "/users", "_csrf=[csrf]&name=%3Cscript%3Ealert(1)%3C%2Fscript%3E&email=xss%40x.com", [ck], "development", "sqlite", "10.8.0.4")
    assert [r_xss] contains "Status: 303 See Other"
    r_sqli: call smoke_cgi([cgi_bin], "POST", "/users", "_csrf=[csrf]&name=%27%20OR%201%3D1%20--&email=sqli%40x.com", [ck], "development", "sqlite", "10.8.0.5")
    assert [r_sqli] contains "Status: 303 See Other"
    r_list: call smoke_cgi([cgi_bin], "GET", "/users", "", [ck], "development", "sqlite", "10.8.0.1")
    assert [r_list] contains "&lt;script&gt;alert(1)&lt;/script&gt;"
    assert not ([r_list] contains "<script>alert(1)</script>")
    assert [r_list] contains "&#39; OR 1=1 --"

    # 6. Rate limit exceeded (RATE_LIMIT_MAX=2 on 10.8.0.9 -> 3rd request hits 429)
    _rl1: call smoke_cgi([cgi_bin], "POST", "/users", "_csrf=[csrf]&name=A1&email=a1%40x.com", [ck], "development", "sqlite", "10.8.0.9")
    _rl2: call smoke_cgi([cgi_bin], "POST", "/users", "_csrf=[csrf]&name=A2&email=a2%40x.com", [ck], "development", "sqlite", "10.8.0.9")
    r_429: call smoke_cgi([cgi_bin], "POST", "/users", "_csrf=[csrf]&name=A3&email=a3%40x.com", [ck], "development", "sqlite", "10.8.0.9")
    assert [r_429] contains "Status: 429 Too Many Requests"

    # 7. APP_ENV=production hides technical detail on 500 Internal Server Error
    r_500: call smoke_cgi([cgi_bin], "GET", "/users", "", [ck], "production", "invalid_driver", "10.8.0.1")
    assert [r_500] contains "Status: 500 Internal Server Error"
    assert not ([r_500] contains "Missing or invalid DB_DRIVER")

    run exec ["rm", "-f", "/tmp/chs_fwww_smoke.cgi", "/tmp/chs_fwww_smoke.db", "/tmp/chs_fwww_smoke.log"] or skip

test "i18n_load, t() fallback, and path traversal guard":
    assert call i18n_load("../etc/passwd") is false
    assert call i18n_load("en/../../bad") is false
    assert call i18n_load("nonexistent") is false
    assert call i18n_load("id") is true
    assert call t("welcome.title") is "Selamat Datang di chs-fwww"
    assert call t("error.only_en") is "English fallback message"
    assert call t("missing.translation.key") is "missing.translation.key"

test "mail_send logs in dev mode and blocks CRLF header injection":
    run exec ["rm", "-f", "./logs/mail.log"] or skip
    assert call mail_send("budi@example.com\r\nBcc: evil@x.com", "Hi", "Body") is false
    assert call mail_send("budi@example.com", "Hi\nBcc: evil@x.com", "Body") is false
    assert call mail_send("not-an-email", "Hi", "Body") is false
    assert call mail_send("budi@example.com", "Welcome to Chant", "Hello Budi") is true
    read text from "./logs/mail.log" -> [mlog] or stop "Missing mail.log"
    assert [mlog] contains "To=budi@example.com"
    assert [mlog] contains "Subject=\"Welcome to Chant\""
    run exec ["rm", "-f", "./logs/mail.log"] or skip

test "role guard has_role, require_role, and require_role_json":
    assert call has_role("Admin", "admin") is true
    assert call has_role("member", "admin") is false
    assert call has_role("", "admin") is false
    call auth_logout()
    assert call auth_login(12) is true
    assert call auth_set_role("member") is true
    assert call auth_current_role() is "member"
    assert call require_role_json("admin") is false
    assert call require_role("admin") is false
    assert call auth_set_role("admin") is true
    assert call require_role("admin") is true
    assert call require_role_json("admin") is true
    call auth_logout()

test "structured request validators in core/validate.chs":
    assert call validate_email("user@domain.com") is true
    assert call validate_email("bad") is false
    assert call validate_min_len("hello", 5) is true
    assert call validate_min_len("hi", 5) is false
    assert call validate_max_len("hi", 5) is true
    assert call validate_max_len("too long", 5) is false
    assert call validate_numeric("-42.5") is true
    assert call validate_numeric("abc") is false
    assert call validate_in("member", "admin,member,guest") is true
    assert call validate_in(" member ", "admin, member, guest") is true
    assert call validate_in("superuser", "admin,member,guest") is false
    assert call validate_in("", "admin,member,guest") is false
    assert call validate_email("  ani.sari@kampus.ac.id ") is true
    assert call validate_email("") is false
    assert call validate_email("   ") is false
    assert call validate_min_len("", 1) is false
    assert call validate_min_len("", 0) is true
    assert call validate_max_len("   ", 0) is true
    assert call validate_numeric("  100 ") is true
    assert call validate_numeric("") is false
    assert call validate_numeric("1.2.3") is false

test "api_token_issue, api_token_verify (valid, expired, tampered), and require_bearer":
    tok: call api_token_issue("user-7", "admin", 3600)
    assert [tok] contains "."
    payload: call api_token_verify([tok])
    assert [payload] starts with "user-7|admin|"

    # Tamper 1 character in signature -> rejected
    split [tok] by "." -> [tb64, tsig] or stop "Bad token format"
    tampered_sig: replace "0" with "1" in [tsig]
    mut bad_sig: [tampered_sig]
    if [bad_sig] is [tsig]:
        bad_sig = replace "a" with "b" in [tsig]
    assert call api_token_verify("[tb64].[bad_sig]") is ""

    # Expired token (exp_epoch in the past) -> rejected
    past_b64: call api_b64url_encode("user-7|admin|1000000")
    past_sig: call sess_sign([past_b64])
    assert call api_token_verify("[past_b64].[past_sig]") is ""

    # require_bearer without HTTP_AUTHORIZATION -> returns "" (and emits 401 JSON)
    assert call bearer_token_from_header() is ""
    assert call require_bearer() is ""

test "csv_escape_cell, csv_row, and send_csv prevent formula injection and traversal":
    assert call csv_escape_cell("plain") is "plain"
    assert call csv_escape_cell("a,b") is "\"a,b\""
    assert call csv_escape_cell("say \"hi\"") is "\"say \"\"hi\"\"\""
    assert call csv_escape_cell("line1\nline2") is "\"line1\nline2\""
    assert call csv_escape_cell("=CMD|' /C calc'!A0") is "'=CMD|' /C calc'!A0"
    assert call csv_escape_cell("+1+1") is "'+1+1"
    assert call csv_escape_cell("@SUM(1+1)") is "'@SUM(1+1)"
    assert call csv_escape_cell("-2+3") is "'-2+3"
    row_txt: call csv_row(["1", "a,b", "=1+1"])
    assert [row_txt] is "1,\"a,b\",'=1+1\r\n"
    assert call csv_is_safe_filename("../../secret.csv") is false
    assert call csv_is_safe_filename("users.csv") is true
    call send_csv("../../secret.csv", [row_txt])
