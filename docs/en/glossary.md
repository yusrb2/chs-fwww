Language: **English** | [Bahasa Indonesia](../id/glossary.md)

# Glossary

## 1. Purpose

Define the core systems, compiler, and security terminology used throughout `chs-fwww`.

## 2. Mental Model

Clear shared definitions prevent ambiguity between Chant compile-time checks (`[E002]`, `[E005]`, `[E006]`, `[E011]`) and C runtime mechanisms (`Arena Allocator`, `epoll`, `writev()`, `WAL`).

## 3. Implementation & Working Example

| Term | Definition |
| --- | --- |
| **Arena Allocator** | Fixed per-worker memory block (`fwww_arena_t`) using an 8-byte aligned bump pointer with $O(1)$ reset (`offset = 0`) after each request. |
| **Codegen Micro-ORM** | Compile-time code generator (`./fwww make:model`) producing explicit parameterized `?` SQL functions in `models/` with zero runtime reflection. |
| **CSRF** | Cross-Site Request Forgery; mitigated via per-session tokens (`csrf_token()`, `csrf_verify()`) and `SameSite=Lax` cookies. |
| **`epoll`** | Linux kernel I/O event notification mechanism used by `fwww_httpd` to multiplex thousands of non-blocking `keep-alive` sockets. |
| **`ETag` / `304`** | Entity tag hash (`etag_hash()` / FNV-1a) enabling conditional HTTP caching with empty-body `304 Not Modified` responses. |
| **`eventfd`** | Linux kernel event descriptor used by PostgreSQL/MySQL worker threads to wake the main `epoll` loop upon query completion. |
| **Guard Clause** | Early `if ... return` check that keeps function indentation shallow (`[E005]`, max depth 3). |
| **HMAC** | Hash-based Message Authentication Code (`HMAC-SHA256`) used to sign session cookies (`fwww_sid`) and stateless Bearer tokens. |
| **Low Magic** | Architectural style where routing, validation, SQL, and rendering appear explicitly top-to-bottom without hidden interceptors. |
| **PBKDF2** | Password-Based Key Derivation Function 2 (`100,000` SHA-256 iterations + random 128-bit salt) used by `password_hash()`. |
| **PRG** | Post-Redirect-Get pattern (`303 See Other` + one-time `flash_set()`) preventing duplicate `POST` submissions on browser refresh. |
| **`[pure]`** | Chant compiler classification (`chant inspect`) guaranteeing a `task` has zero I/O, environment, DB, or stdout side effects. |
| **`SO_REUSEPORT`** | Socket option allowing multiple `fwww_httpd` worker processes to bind the same port and share kernel connection distribution. |
| **`SSE`** | Server-Sent Events (`Content-Type: text/event-stream`), one-way HTTP streaming over non-blocking `epoll`. |
| **`[TAINTED]`** | Chant compiler taint label assigned to external input (`env`, `read`, `query_param`, `input_text`) that blocks shell interpolation (`[E006]`). |
| **`TCP_NODELAY`** | Socket option disabling Nagle's algorithm so small HTTP headers/frames are transmitted immediately. |
| **`WAL`** | SQLite Write-Ahead Logging (`PRAGMA journal_mode = WAL;`) allowing concurrent readers alongside a writer. |
| **`writev()`** | Linux scatter-gather syscall writing an array of `struct iovec` buffers in a single kernel call without copying into a single buffer. |
| **Zero-Copy Slice** | `fwww_slice_t { ptr, len }` referencing header/URI substrings directly inside the socket read buffer without `malloc`/`strdup`. |

## 4. Configuration & Parameters

All runtime parameters corresponding to these terms are listed in [Environment Reference (`.env`)](07-reference/env-reference.md).

## 5. Security & Performance Implications

Understanding `[TAINTED]` boundaries, `WAL`, and `Arena Allocator` lifecycles prevents both security regressions and memory growth.

## 6. Common Pitfalls

1. **Confusing `writev()` with asynchronous disk I/O:** `writev()` is non-blocking socket scatter-gather I/O driven by `EPOLLOUT`.
2. **Confusing `Codegen Micro-ORM` with a runtime ORM:** `models/*.chs` contain static compiled SQL, not runtime query builders.

## 7. Verification

```bash
chant inspect core/validate.chs
./fwww test
```

---
Previous: [Troubleshooting](07-reference/troubleshooting.md) | Next: —
