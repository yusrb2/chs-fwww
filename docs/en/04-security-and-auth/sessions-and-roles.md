Language: **English** | [Bahasa Indonesia](../../id/04-security-and-auth/sessions-and-roles.md)

# Sessions and Role Guards

## 1. Purpose

Explain HMAC-signed session cookies (`lib/session.chs`), PBKDF2-HMAC-SHA256 password hashing, and role authorization guards (`lib/auth.chs`).

## 2. Mental Model

`session_id()` validates incoming `Cookie: fwww_sid=<sid>.<sig>` using `APP_SECRET` (`sess_sign_with`). New visitors receive a deterministic per-process `sid` derived from `/proc/self/stat` `(pid, starttime)` so `Set-Cookie`, `csrf_token()`, and `flash_set()` agree within one request without global `mut` (`[E011]`).

Authentication state (`auth_login(user_id)`) and role (`auth_set_role(role)`) are stored outside `public/` in `logs/.auth_<sid>` and `logs/.role_<sid>` and removed on `auth_logout()` or `./fwww cleanup`.

## 3. Implementation & Working Example

```chant
# Verify password and start authenticated admin session
if not (call password_verify([plain_pw], [stored_hash])):
    call render_error(403, "Invalid credentials")
    return
_ok: call auth_login([uid])
_r: call auth_set_role("admin")
```

Guarding HTML and JSON routes by role:

```chant
# HTML route guard (redirects to /login if guest, 403 if wrong role)
if not (call require_role("admin")):
    return

# JSON API route guard (returns 401 or 403 JSON)
if not (call require_role_json("admin")):
    return
```

## 4. Configuration & Parameters

| Function (`lib/auth.chs`) | Signature | Behavior |
| --- | --- | --- |
| `password_hash` | `(plain: TEXT) -> TEXT` | 16-byte random salt + 100,000 PBKDF2-HMAC-SHA256 iterations |
| `password_verify` | `(plain: TEXT, hashed: TEXT) -> FLAG` | Validates format and recomputes PBKDF2 digest |
| `auth_login` / `auth_logout` | `(user_id: NUMBER) -> FLAG` / `()` | Persists or clears session auth marker |
| `auth_set_role` / `auth_current_role` | `(role: TEXT) -> FLAG` / `-> TEXT` | Persists or reads session role (defaults to `"guest"`) |
| `has_role` | `(current_role: TEXT, required_role: TEXT) -> FLAG` | `[pure]` trimmed case-insensitive match |
| `require_role` / `require_role_json` | `(required_role: TEXT) -> FLAG` | Enforces auth + role; emits `403` on mismatch |

## 5. Security & Performance Implications

PBKDF2 with 100,000 iterations intentionally slows offline brute-force attacks (~10–30 ms per hash/verify via `openssl kdf`).

## 6. Common Pitfalls

1. **Ignoring the `FLAG` return value of `require_role()`:** Always `return` when it returns `false`.
2. **Storing `logs/` inside `public/`:** Keep `logs/` outside `public/` so `.auth_<sid>` and `.role_<sid>` are never web-accessible.

## 7. Verification

```bash
chant test --sanitize main.chs
chant test --sanitize tests/smoke_test.chs
```

---
Previous: [Security by Default](security-by-default.md) | Next: [API Bearer Tokens](api-bearer-tokens.md)
