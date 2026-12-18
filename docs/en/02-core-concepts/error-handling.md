Language: **English** | [Bahasa Indonesia](../../id/02-core-concepts/error-handling.md)

# Error Handling

## 1. Purpose

Explain how `render_error()` and `APP_ENV` log technical diagnostics internally while protecting production users from internal stack/SQL leaks.

## 2. Mental Model

`render_error(status, technical_detail)` logs `technical_detail` via `log_error("http_<status>", technical_detail)` to `LOG_PATH` (including `req_id=<X-Request-Id>`), selects `views/errors/<status>.html` (`403`, `404`, `429`, `500`, falling back to `views/message.html`), and adjusts output based on `is_production()`:
- When `APP_ENV=development`, `technical_detail` is HTML-escaped and appended to the error message for fast debugging.
- When `APP_ENV=production`, only `error_public_message(status)` is rendered to the browser.

## 3. Implementation & Working Example

```chant
if not (call csrf_verify([_csrf])):
    call render_error(403, "CSRF mismatch on POST /users")
    return
```

For JSON APIs, return structured JSON errors instead of HTML templates:

```chant
call log_error("api", "Invalid user payload")
call render_json(400, "{\"ok\":false,\"error\":\"Invalid input\"}")
```

## 4. Configuration & Parameters

| Status | Custom Template | Public Message Summary |
| --- | --- | --- |
| `403` | `views/errors/403.html` | Access denied / invalid CSRF token |
| `404` | `views/errors/404.html` | Resource not found |
| `429` | `views/errors/429.html` | Rate limit exceeded |
| `500` | `views/errors/500.html` | Unexpected internal error |
| `413` | Emitted by `fwww_httpd` | `413 Payload Too Large` when `Content-Length > UPLOAD_MAX_BYTES` |

## 5. Security & Performance Implications

In production (`APP_ENV=production`), SQLite paths, missing drivers, and SQL error details stay strictly in `logs/app.log` and never reach HTTP responses.

## 6. Common Pitfalls

1. **Forgetting to set `APP_ENV=production` in production `.env`:** Exposes internal diagnostics to end users.
2. **Writing raw error messages to `show` directly:** Breaks HTTP header framing in CGI; always use `render_error()` or `render_json()`.

## 7. Verification

```bash
APP_ENV=production DB_DRIVER=invalid ./app.cgi
grep "http_500" logs/app.log
```

---
Previous: [Views and Templates](views-and-templates.md) | Next: [Database Drivers Overview](../03-database/overview-drivers.md)
