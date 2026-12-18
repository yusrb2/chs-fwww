Language: **English** | [Bahasa Indonesia](../../id/02-core-concepts/request-lifecycle.md)

# Request Lifecycle

## 1. Purpose

Compare how `chs-fwww` executes requests under classic one-shot CGI versus the persistent Linux `epoll` runtime (`./fwww_httpd` with `Arena Allocator` and `writev()`).

## 2. Mental Model

Business handlers in `features/` never touch sockets directly; they read from `lib/fwww.chs` (`route_match`, `read_body`, `query_param`) and write CGI-formatted headers + body to `stdout`. This transport boundary lets the exact same compiled `./app.cgi` run either under classic CGI or behind `./fwww_httpd`.

```text
Classic CGI Mode:
  Client -> Web Server -> fork/exec(./app.cgi) -> stdout headers+body -> Client

Persistent epoll Mode (./fwww serve --fast -> ./fwww_httpd):
  Client --(TCP_NODELAY)--> epoll_wait()
                              |
                              +--> Zero-Copy Parser (fwww_slice_t in c->rbuf)
                              +--> Header/Length Check (431 / 413 before alloc)
                              +--> Resolve X-Request-Id (sanitize or generate)
                              |
                              +--> GET /public/* ? --> Read + FNV-1a ETag / 304 in C
                              +--> Dynamic route ? --> ./app.cgi (FWWW_METRIC_* env)
                              |
                              +--> Arena Allocator (headers) + struct iovec[16]
                              +--> flush_or_arm_write() -> writev() scatter-gather
                              +--> fwww_arena_reset() O(1)
```

## 3. Implementation & Working Example

Launch either transport mode from the CLI:

```bash
# Classic Python CGI dev server on :8080
./fwww serve

# Persistent Linux epoll multi-worker server on :8080
./fwww serve --fast
```

Inside `main.chs`, every request initializes its signed session and checks DB configuration before routing:

```chant
_sid: call session_init()
db_ready: call connect_db()
if not [db_ready]:
    call render_error(500, "Missing or invalid DB_DRIVER / DB_TARGET in .env or environment")
else:
    do dispatch_http
```

## 4. Configuration & Parameters

| `.env` Key | Default | Role in Lifecycle |
| --- | --- | --- |
| `TRANSPORT_MODE` | `http` | Documents intended runtime (`cgi` or `http`) |
| `HTTP_PORT` | `8080` | Listening TCP port for `fwww_httpd` |
| `WORKER_COUNT` | `2` | Pre-forked `SO_REUSEPORT` worker processes |
| `ARENA_BYTES` | `131072` | Per-worker bump-pointer arena capacity (128 KB) |
| `UPLOAD_MAX_BYTES` | `1048576` | Max request body size (`413 Payload Too Large` above limit) |

## 5. Security & Performance Implications

In `--fast` mode, static `/public/*` requests never fork a CGI process and achieve >10,000 req/s with flat `VmRSS`. Dynamic routes still fork `./app.cgi` (~13–15 ms per request), which isolates per-request crashes and guarantees zero cross-request memory corruption.

## 6. Common Pitfalls

1. **Assuming `fwww_httpd` runs when invoking `./fwww serve`:** `./fwww serve` starts the Python CGI dev server; pass `--fast` to compile and run `./fwww_httpd`.
2. **Expecting CGI `main.chs` globals to persist across HTTP requests:** Each CGI invocation is stateless; persist data in SQLite/Postgres/MySQL or signed cookies.

## 7. Verification

```bash
./fwww test
./fwww bench
```

---
Previous: [First Endpoint](../01-getting-started/first-endpoint.md) | Next: [Routing and Context](routing-and-context.md)
