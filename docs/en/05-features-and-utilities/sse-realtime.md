Language: **English** | [Bahasa Indonesia](../../id/05-features-and-utilities/sse-realtime.md)

# Server-Sent Events (`SSE`)

## 1. Purpose

Stream one-way real-time events over non-blocking `epoll` using `sse_begin()` and `sse_send()`.

## 2. Mental Model

When `handle_cgi()` in `runtime/fwww_net.c` sees `Content-Type: text/event-stream`, it sets `c->is_sse = 1`, omits `Content-Length`, keeps the TCP connection open, and exempts the connection from the short idle timeout. Client disconnects are still reclaimed automatically via `EPOLLRDHUP` / `EPOLLHUP`.

## 3. Implementation & Working Example

```chant
if call route_match("GET /events"):
    call sse_begin()
    call sse_send("ping", "ok")
    return
```

## 4. Configuration & Parameters

| Function | Signature | Output |
| --- | --- | --- |
| `sse_begin` | `() -> void` | Emits `Content-Type: text/event-stream; charset=utf-8`, `Cache-Control: no-cache`, `Connection: keep-alive`, `X-Request-Id`, security headers |
| `sse_send` | `(event_name: TEXT, data: TEXT) -> void` | Emits `event: <clean_name>\ndata: <line>\n\n` |
| `fwww_sse_format_event` | C helper in `runtime/fwww_net.h` | Zero-copy `iovec` framing using `fwww_arena_t` |

## 5. Security & Performance Implications

`sse_send()` strips `\r` and `\n` from `event_name` and splits multi-line `data` into separate `data:` lines so payloads cannot forge extra SSE frames.

## 6. Common Pitfalls

1. **Calling `sse_send()` before `sse_begin()`:** HTTP clients will reject raw `event:` lines without HTTP response headers.
2. **Reading SSE responses until EOF in test scripts:** Read line-by-line until the terminating blank line instead of blocking for EOF.

## 7. Verification

```bash
curl -N -i http://127.0.0.1:8080/events
./fwww test
```

---
Previous: [Mailer (`lib/mail.chs`)](mail.md) | Next: [HTTP Caching (`ETag`)](caching-etag.md)
