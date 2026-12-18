Language: **English** | [Bahasa Indonesia](../../id/06-performance-and-ops/memory-and-io.md)

# Memory and I/O (`Arena` & `writev()`)

## 1. Purpose

Detail the per-request `Arena Allocator`, zero-copy `fwww_slice_t` HTTP parser, and scatter-gather `writev()` pipeline in `runtime/fwww_arena.c` and `runtime/fwww_net.c`.

## 2. Mental Model

```text
c->rbuf (socket read buffer)
  ├── fwww_slice_t s_method, s_path, s_query, s_clen, s_inm (0 malloc)
  └── size/header limits checked BEFORE allocation (431 / 413)

g_worker_arena (128 KB fixed block, 8-byte aligned bump pointer)
  ├── HTTP response headers + extra CGI headers
  └── Reset offset = 0 in O(1) when g_arena_in_flight == 0

struct iovec[16]
  ├── iov[0]: HTTP/1.1 status + headers + X-Request-Id
  └── iov[1]: body pointer (zero-copy static/CGI buffer)
        └── flush_or_arm_write() -> writev() -> partial write via EPOLLOUT
```

## 3. Implementation & Working Example

Arena API in `runtime/fwww_arena.h`:

```c
int fwww_arena_init(fwww_arena_t *arena, size_t cap);
void *fwww_arena_alloc(fwww_arena_t *arena, size_t size);
char *fwww_arena_dup(fwww_arena_t *arena, const char *src, size_t len);
void fwww_arena_reset(fwww_arena_t *arena);
void fwww_arena_free(fwww_arena_t *arena);
```

## 4. Configuration & Parameters

| Parameter | Default | Description |
| --- | --- | --- |
| `ARENA_BYTES` | `131072` (128 KB) | Fixed per-worker arena size |
| `FWWW_MAX_IOV` | `16` | Max `struct iovec` segments per connection |
| `max_header_bytes` | `16384` (16 KB) | Rejects oversized headers with `431` |
| `max_body_bytes` | `UPLOAD_MAX_BYTES` (`1048576`) | Rejects oversized bodies with `413` |

## 5. Security & Performance Implications

If a single request exceeds `ARENA_BYTES`, `fwww_arena_alloc()` allocates a tracked `fwww_arena_overflow_t` node freed immediately in `fwww_arena_reset()`, preventing buffer overflows without leaking memory. `fwww_net_writev()` cleanly closes the connection on `EPIPE`/`ECONNRESET`.

## 6. Common Pitfalls

1. **Resetting the arena while an async/partial `writev()` still references `iov`:** `fwww_net.c` guards resets with `g_arena_in_flight == 0`.
2. **Setting `ARENA_BYTES` too low (< 4096):** Triggers frequent overflow fallback allocations.

## 7. Verification

```bash
./fwww bench
```

---
Previous: [Fast Mode Architecture](architecture-fast.md) | Next: [Benchmarking](benchmarking.md)
