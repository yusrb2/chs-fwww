Language: **English** | [Bahasa Indonesia](../../id/04-security-and-auth/security-by-default.md)

# Security by Default

## 1. Purpose

Detail the automatic HTTP security headers, CSRF + PRG enforcement, and `Cache-Control: no-store, private` defaults emitted by `lib/fwww.chs`.

## 2. Mental Model

Every response from `redirect()`, `render_json()`, `write_cgi_response_with()`, and `sse_begin()` calls `emit_security_headers()`, which writes:
- `X-Content-Type-Options: nosniff`
- `X-Frame-Options: DENY`
- `Referrer-Policy: strict-origin-when-cross-origin`
- `Content-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:`

Dynamic HTML/JSON responses also include `Cache-Control: no-store, private` and `X-Request-Id`.

## 3. Implementation & Working Example

```chant
body: call read_body()
_csrf: call input_text([body], "_csrf")
if not (call csrf_verify([_csrf])):
    call log_error("csrf", "Rejected request with invalid CSRF token")
    call render_error(403, "Invalid CSRF token")
    return
```

## 4. Configuration & Parameters

| Security Control | `.env` Key | Default |
| --- | --- | --- |
| HMAC secret | `APP_SECRET` | `change-this-to-a-long-random-hex-secret-in-production` |
| Error detail masking | `APP_ENV` | `development` (set `production` live) |
| Max request body | `UPLOAD_MAX_BYTES` | `1048576` (1 MB) |

## 5. Security & Performance Implications

All security headers are static string writes (`0` allocations). `CSP` blocks inline `<script>` execution even if an application bug ever leaked unescaped text.

## 6. Common Pitfalls

1. **Omitting `csrf_verify()` on `POST` routes:** Always verify `_csrf` before mutating database state.
2. **Keeping default `APP_SECRET` in production:** Replace with a unique 64-hex-character secret.

## 7. Verification

```bash
curl -i http://127.0.0.1:8080/users | grep -E "X-Frame-Options|Content-Security-Policy|Cache-Control"
```

---
Previous: [Threat Model](threat-model.md) | Next: [Sessions and Role Guards](sessions-and-roles.md)
