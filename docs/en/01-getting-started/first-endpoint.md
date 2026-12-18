Language: **English** | [Bahasa Indonesia](../../id/01-getting-started/first-endpoint.md)

# First Endpoint

## 1. Purpose

Demonstrate how to add a static or parameterized (`:id`) HTTP endpoint using `route_match()`, `route_param()`, pure validation, and JSON/HTML rendering.

## 2. Mental Model

`dispatch_http()` in `main.chs` evaluates `route_match("METHOD /path")` rules top-to-bottom. Each matched route delegates to a `task` in `features/` that follows a linear five-step contract: `Input -> Validate -> Parameterize -> SQL -> Render`, using early `return` guard clauses to stay within Chant's nesting limit (`[E005]`, max depth 3).

## 3. Implementation & Working Example

Create a handler module `features/ping/show.chs`:

```chant
import "../../lib/fwww.chs"
import "../../core/validate.chs"

# Handle GET /ping/:name with pure validation and JSON output.
# @return void
task ping_show():
    raw_name: call route_param("GET /ping/:name", "name")
    if not (call validate_min_len([raw_name], 2)):
        call render_json(400, "{\"ok\":false,\"error\":\"Name must be at least 2 characters\"}")
        return
    safe_name: call html_escape([raw_name])
    call render_json(200, "{\"ok\":true,\"name\":\"[safe_name]\"}")
```

Register it inside `dispatch_http()` in `main.chs`:

```chant
    if call route_match("GET /ping/:name"):
        do ping_show
        return
```

Or scaffold a complete CRUD domain automatically from `schema.sql`:

```bash
./fwww make:feature --from-schema products
```

## 4. Configuration & Parameters

| Helper | Signature | Return |
| --- | --- | --- |
| `route_match` | `route_match(pattern: TEXT)` | `FLAG` (`true` on method + segment match) |
| `route_param` | `route_param(pattern: TEXT, name: TEXT)` | `TEXT` (extracted `:name` segment or `""`) |
| `render_json` | `render_json(status: NUMBER, json_body: TEXT)` | `void` (with security & `X-Request-Id` headers) |

## 5. Security & Performance Implications

Because `route_param()` extracts raw URI segments, its return value is `[TAINTED]`. Always pass it through `core/` validators before DB queries (using `?` placeholders) and through `html_escape()` or `json_escape_str()` before rendering.

## 6. Common Pitfalls

1. **Missing `return` after `do ...` in `dispatch_http()`:** Execution falls through to `render_error(404, ...)` at the end of `dispatch_http()`.
2. **Deeply nested `if ... else` blocks:** Triggers compiler error `[E005]`; flatten control flow with early `return` guard clauses.

## 7. Verification

```bash
chant check --strict main.chs
./fwww route:list
./fwww test
```

---
Previous: [Project Structure](project-structure.md) | Next: [Request Lifecycle](../02-core-concepts/request-lifecycle.md)
