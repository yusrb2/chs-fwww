# features/users/delete.chs - User Deletion Handler (POST /users/delete)

import "../../lib/fwww.chs"
import "../../lib/log.chs"
import "../../lib/session.chs"
import "../../core/validate.chs"
import "../../models/user.chs"

# Verify CSRF token, validate user ID, remove record via Micro-ORM, and PRG redirect.
# @return void
task users_delete():
    # 1. INPUT      - Verify CSRF token and normalize submitted user ID
    body: call read_body()
    csrf_tok: call input_text([body], "_csrf")
    if not (call csrf_verify([csrf_tok])):
        call render_error(403, "Invalid or missing _csrf token on POST /users/delete")
        return
    raw_id: call input_text([body], "id")
    user_id: trim [raw_id]

    # 2. VALIDATION - Enforce positive integer ID rules using pure core validator
    id_err: call validate_id_error([user_id])
    if [id_err] is not empty:
        call flash_set("error", [id_err])
        call redirect("/users")
        return

    # 3. PARAMS     - Convert validated ID string into typed NUMBER
    to number [user_id] -> [num_id] or:
        call flash_set("error", "ID pengguna harus berupa angka bulat positif.")
        call redirect("/users")
        return

    # 4. SQL        - Confirm user exists (`user_find`) and execute `user_delete`
    found: call user_find([num_id])
    if [found] is empty:
        call flash_set("error", "Pengguna dengan ID [user_id] tidak ditemukan.")
        call redirect("/users")
        return
    ok: call user_delete([num_id])
    if not [ok]:
        call render_error(500, "Failed deleting user ID [user_id] from database")
        return

    # 5. RENDER     - Store one-time flash message and issue 303 See Other PRG redirect
    call flash_set("success", "Pengguna dengan ID [user_id] berhasil dihapus.")
    call redirect("/users")
