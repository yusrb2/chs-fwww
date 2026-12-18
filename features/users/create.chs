# features/users/create.chs - User Creation Handler (POST /users)

import "../../lib/fwww.chs"
import "../../lib/log.chs"
import "../../lib/session.chs"
import "../../lib/rate_limit.chs"
import "../../core/validate.chs"
import "../../models/user.chs"

# Enforce rate limit and CSRF guard, validate form fields, insert user, and PRG redirect.
# Rejects flooded clients with `429 Too Many Requests` and invalid CSRF with `403 Forbidden`.
# @return void
task users_create():
    # 1. INPUT      - Check rate limit, verify CSRF token, and normalize submitted fields
    ip: call client_ip()
    if not (call rate_limit_check("users_create:[ip]", 0, 0)):
        call render_error(429, "Rate limit exceeded on POST /users for IP [ip]")
        return

    body: call read_body()
    csrf_tok: call input_text([body], "_csrf")
    if not (call csrf_verify([csrf_tok])):
        call render_error(403, "Invalid or missing _csrf token on POST /users")
        return
    raw_name: call input_text([body], "name")
    raw_email: call input_text([body], "email")
    name: trim [raw_name]
    email_trimmed: trim [raw_email]
    email: lower [email_trimmed]

    # 2. VALIDATION - Enforce business rules using pure core functions
    name_err: call validate_name_error([name])
    if [name_err] is not empty:
        call flash_set("error", [name_err])
        call redirect("/users")
        return
    email_err: call validate_email_error([email])
    if [email_err] is not empty:
        call flash_set("error", [email_err])
        call redirect("/users")
        return

    # 3. PARAMS     - Typed `[name]` and `[email]` bound directly to `?` placeholders
    # 4. SQL        - Execute compiled Micro-ORM INSERT (`user_create`)
    ok: call user_create([name], [email])
    if not [ok]:
        call log_error("users_create", "Failed inserting user record for email: [email]")
        call flash_set("error", "Pengguna gagal disimpan. Pastikan email belum terdaftar.")
        call redirect("/users")
        return

    # 5. RENDER     - Store one-time flash message and issue 303 See Other PRG redirect
    call flash_set("success", "Pengguna [name] ([email]) berhasil ditambahkan.")
    call redirect("/users")
