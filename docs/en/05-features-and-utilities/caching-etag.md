Language: **English** | [Bahasa Indonesia](../../id/05-features-and-utilities/caching-etag.md)

# HTTP Caching (`ETag`)

## 1. Purpose

Reduce bandwidth and CPU work for static assets and public endpoints using `ETag`, `304 Not Modified`, and explicit `Cache-Control` policies.

## 2. Mental Model

`chs-fwww` separates private dynamic responses (`Cache-Control: no-store, private` by default) from cacheable public responses:
- `/public/*` files in `fwww_httpd` compute a 64-bit FNV-1a `ETag` in C and return `304 Not Modified` with an empty body when `If-None-Match` matches.
- Public Chant endpoints use `render_json_cached()` or `render_cached_page()`, which compute `etag_hash(body)` in pure Chant and call `write_cgi_not_modified()` when `etag_matches()` succeeds.

## 3. Implementation & Working Example

```chant
call render_json_cached(200, "{\"status\":\"public\"}", "public, max-age=30")
```

```chant
call render_cached_page(200, "views/message.html", "About", "msg", "Public page", "public, max-age=60")
```

## 4. Configuration & Parameters

| Helper (`lib/fwww.chs`) | Signature | Behavior |
| --- | --- | --- |
| `etag_hash` | `(body: TEXT) -> TEXT` | `[pure]` deterministic quoted ETag `"<h1>-<h2>"` |
| `cache_control` | `(policy: TEXT) -> TEXT` | `[pure]` sanitized `Cache-Control: ...` header |
| `etag_matches` | `(etag: TEXT) -> FLAG` | Checks `HTTP_IF_NONE_MATCH` (including `W/` and `*`) |
| `render_json_cached` | `(status, json_body, cc_policy)` | Sends `304` on match or `200` with `ETag` + `Cache-Control` |
| `render_cached_page` | `(status, view_path, title, key, value, cc_policy)` | Cached public HTML page (empty `{{csrf}}` and `{{flash}}`) |

## 5. Security & Performance Implications

`render_cached_page()` intentionally leaves `{{csrf}}` and `{{flash}}` blank so per-user secrets are never cached across clients.

## 6. Common Pitfalls

1. **Using `render_cached_page()` on authenticated or form pages:** Use `render_page()` (`no-store, private`) whenever CSRF or user state is present.
2. **Expecting `304` responses to contain a body:** `fwww_net.c` forces `cgi_blen = 0` on `304` per HTTP/1.1 semantics.

## 7. Verification

```bash
./fwww test
```

---
Previous: [Server-Sent Events (`SSE`)](sse-realtime.md) | Next: [CSV Export](export-csv.md)
