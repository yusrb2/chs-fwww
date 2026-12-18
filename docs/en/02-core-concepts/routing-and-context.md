Language: **English** | [Bahasa Indonesia](../../id/02-core-concepts/routing-and-context.md)

# Routing and Context

## 1. Purpose

Explain how `chs-fwww` normalizes request URIs, matches static and dynamic (`:param`) routes, and reads form, query, and client IP context.

## 2. Mental Model

`route()` reads `REQUEST_METHOD` and `PATH_INFO` (or falls back to `REQUEST_URI` via `resolve_uri_route()`), strips query strings and trailing slashes (`normalize_path()`), and produces `"METHOD /path"` (for example `"GET /users/42"`). `route_match("GET /users/:id")` compares segment counts and treats any `:name` segment as a non-empty wildcard, which `route_param("GET /users/:id", "id")` then extracts.

## 3. Implementation & Working Example

```chant
# Dynamic route matching and parameter extraction
if call route_match("GET /users/:id"):
    raw_id: call route_param("GET /users/:id", "id")
    page: call query_param("page")
    ip: call client_ip()
```

Reading an `application/x-www-form-urlencoded` POST body safely:

```chant
body: call read_body()
name: call input_text([body], "name")
email: call input_text([body], "email")
```

## 4. Configuration & Parameters

| Helper | Source | Description |
| --- | --- | --- |
| `route()` | `REQUEST_METHOD`, `PATH_INFO` / `REQUEST_URI` | Normalized `"METHOD /path"` string |
| `route_match(pattern)` | Current route | Exact or `:param` segment matcher |
| `route_param(pattern, name)` | Current route | Extracts `:name` value or `""` |
| `query_param(key)` | `QUERY_STRING` | URL-decoded query parameter |
| `read_body()` | `/dev/stdin` + `CONTENT_LENGTH` | Bounded body read (respects `UPLOAD_MAX_BYTES`) |
| `input_text(body, key)` | String from `read_body()` | URL-decoded form field |
| `client_ip()` | `REMOTE_ADDR` | Sanitized IP (defaults to `"127.0.0.1"`) |

## 5. Security & Performance Implications

`read_body()` checks `CONTENT_LENGTH` against `max_body_bytes()` (`UPLOAD_MAX_BYTES`, default 1 MB) before reading `/dev/stdin`, preventing memory exhaustion and stdin blocking. `client_ip()` strips `\r` and `\n` via `sanitize_header_value()`.

## 6. Common Pitfalls

1. **Calling `read_body()` twice in one request:** `/dev/stdin` is a stream; read it once into `body` and pass `[body]` to `input_text([body], key)`.
2. **Expecting `route_match("/users")` without HTTP method:** Always include the method prefix (`"GET /users"`, `"POST /users"`).

## 7. Verification

```bash
./fwww route:list
curl -i "http://127.0.0.1:8080/users?page=1"
```

---
Previous: [Request Lifecycle](request-lifecycle.md) | Next: [Pure Validation (`[pure]`)](validation-pure.md)
