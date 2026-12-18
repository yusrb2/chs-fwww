# features/users/list.chs - User Listing, Pagination & JSON Detail Handler

import "../../lib/fwww.chs"
import "../../core/validate.chs"
import "../../models/user.chs"

# Escape JSON special characters for string values in lightweight `render_json` output.
# @param  raw  TEXT  Untrusted string value.
# @return TEXT JSON-safe escaped string content without outer quotes.
task json_escape_str(raw: TEXT) -> TEXT:
    s1: replace "\\" with "\\\\" in [raw]
    s2: replace "\"" with "\\\"" in [s1]
    s3: replace "\r" with "" in [s2]
    s4: replace "\n" with "\\n" in [s3]
    return replace "\t" with "\\t" in [s4]

# Build HTML pagination navigation bar (`Prev`, page status, `Next`) for `/users`.
# @param  page        NUMBER  Current 1-based page number.
# @param  total_rows  NUMBER  Total user rows stored in database.
# @param  per_page    NUMBER  Maximum rows rendered per page.
# @return TEXT Pre-escaped pagination HTML controls.
task build_users_pagination(page: NUMBER, total_rows: NUMBER, per_page: NUMBER) -> TEXT:
    mut total_pages: 1
    if [total_rows] > [per_page]:
        rem: [total_rows] % [per_page]
        whole: ([total_rows] - [rem]) / [per_page]
        if [rem] > 0:
            total_pages = [whole] + 1
        else:
            total_pages = [whole]
    mut prev_html: "<span class=\"page-link-disabled\">Prev</span>"
    if [page] > 1:
        prev_n: [page] - 1
        prev_html = "<a href=\"/users?page=[prev_n]\" class=\"btn-secondary\">Prev</a>"
    mut next_html: "<span class=\"page-link-disabled\">Next</span>"
    if [page] < [total_pages]:
        next_n: [page] + 1
        next_html = "<a href=\"/users?page=[next_n]\" class=\"btn-secondary\">Next</a>"
    return "<span>Halaman [page] dari [total_pages] ([total_rows] data)</span><div class=\"page-links\">[prev_html][next_html]</div>"

# Render the paginated or filtered user directory using `models/user.chs` and `views/users/row.html`.
# Automatically displays one-time PRG flash messages and attaches `_csrf` form tokens.
# @return void
task users_list():
    # 1. INPUT      - Read optional search query `q` and pagination `page`
    raw_query: call query_param("q")
    keyword: trim [raw_query]
    raw_page: call query_param("page")
    mut page: 1
    to number [raw_page] -> [parsed_page] or:
        page = 1
    if [parsed_page] >= 1:
        page = [parsed_page]

    # 2. VALIDATION - Enforce business rules using pure core functions
    search_err: call validate_search_error([keyword])
    if [search_err] is not empty:
        call render_page(400, "views/message.html", "Pencarian Tidak Valid", "msg", [search_err])
        return

    # 3. PARAMS     - Compute limit and zero-based SQL OFFSET
    per_page: 10
    offset: ([page] - 1) * [per_page]
    total_rows: call user_count()

    # 4. SQL        - Execute compiled Micro-ORM model queries
    mut records: call user_paginate([per_page], [offset])
    mut nav_html: call build_users_pagination([page], [total_rows], [per_page])
    if [keyword] is not empty:
        records = call user_search([keyword])
        safe_kw: call html_escape([keyword])
        nav_html = "<span>Hasil pencarian untuk: [safe_kw]</span><div class=\"page-links\"><a href=\"/users\" class=\"btn-secondary\">Reset</a></div>"

    # 5. RENDER     - Send HTTP status code, flash banner, CSRF tokens, and escaped HTML rows
    # Escape each column individually with `html_escape()` before injecting into row.html
    # so untrusted data cannot execute XSS while keeping table markup intact.
    row_tpl: call load_view("views/users/row.html")
    mut table_rows: ""
    each record in [records]:
        fields: call split_fields([record])
        get [fields][0] -> [raw_id] or skip
        get [fields][1] -> [raw_name] or skip
        get [fields][2] -> [raw_email] or skip
        get [fields][3] -> [raw_created] or skip
        safe_id: call html_escape([raw_id])
        safe_name: call html_escape([raw_name])
        safe_email: call html_escape([raw_email])
        safe_created: call html_escape([raw_created])
        r1: call tpl_replace([row_tpl], "id", [safe_id])
        r2: call tpl_replace([r1], "name", [safe_name])
        r3: call tpl_replace([r2], "email", [safe_email])
        r4: call tpl_replace([r3], "created_at", [safe_created])
        table_rows = "[table_rows][r4]"

    if [table_rows] is empty:
        table_rows = "<tr><td colspan=\"5\" class=\"empty-row\">Belum ada data pengguna.</td></tr>"

    call render_page_vars(200, "views/users/list.html", "Daftar Pengguna", "rows", [table_rows], "pagination", [nav_html])

# Return a single user record as JSON via dynamic `:id` routing (`GET /users/:id`).
# Demonstrates `route_param()`, pure ID validation, Micro-ORM `user_find()`, and `render_json()`.
# @return void
task users_show_json():
    # 1. INPUT      - Extract dynamic `:id` route parameter
    raw_id: call route_param("GET /users/:id", "id")

    # 2. VALIDATION - Reject malformed or non-positive identifiers cleanly
    id_err: call validate_id_error([raw_id])
    if [id_err] is not empty:
        call render_json(400, "{\"ok\":false,\"error\":\"Invalid user ID\"}")
        return

    # 3. PARAMS     - Convert validated ID string into NUMBER
    to number [raw_id] -> [num_id] or:
        call render_json(400, "{\"ok\":false,\"error\":\"Invalid user ID\"}")
        return

    # 4. SQL        - Query user via `user_find` Micro-ORM helper
    found: call user_find([num_id])
    get [found][0] -> [record] or:
        call render_json(404, "{\"ok\":false,\"error\":\"User not found\"}")
        return
    fields: call split_fields([record])
    get [fields][1] -> [raw_name] or:
        call render_json(500, "{\"ok\":false,\"error\":\"Corrupt record\"}")
        return
    get [fields][2] -> [raw_email] or:
        call render_json(500, "{\"ok\":false,\"error\":\"Corrupt record\"}")
        return

    # 5. RENDER     - Emit safe UTF-8 JSON response
    j_name: call json_escape_str([raw_name])
    j_email: call json_escape_str([raw_email])
    call render_json(200, "{\"ok\":true,\"id\":[num_id],\"name\":\"[j_name]\",\"email\":\"[j_email]\"}")
