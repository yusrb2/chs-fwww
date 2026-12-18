Language: **English** | [Bahasa Indonesia](../../id/06-performance-and-ops/architecture-fast.md)

# Fast Mode Architecture

## 1. Purpose

Explain the Linux `epoll` multi-worker architecture behind `./fwww serve --fast` (`./fwww_httpd`).

## 2. Mental Model

`fwww_net_serve()` forks `WORKER_COUNT` worker processes, each binding the same TCP port with `SO_REUSEPORT` so the kernel distributes incoming `accept4(..., SOCK_NONBLOCK | SOCK_CLOEXEC)` connections across workers without user-space lock contention. Each accepted client socket sets `TCP_NODELAY` to disable Nagle delays on small HTTP frames.

For PostgreSQL and MySQL, `fwww_db_pool_init()` spawns `DB_POOL_THREADS` worker threads and registers an `eventfd` into `epoll_wait()` so slow database queries never stall static or keep-alive traffic on the main event loop.

## 3. Implementation & Working Example

```bash
./fwww build --db=sqlite
./fwww serve --fast
```

Release compiler flags used by `compile_fwww_httpd()` in `cli.chs`:

```text
gcc -std=c11 -O3 -flto -DNDEBUG -Wall -Wextra -Iruntime -DFWWW_NET_MAIN \
    runtime/fwww_arena.c runtime/fwww_net.c runtime/fwww_sqlite.c \
    -lsqlite3 -lpthread -o fwww_httpd
```

Pass `--native` to include `-march=native` for host-specific CPU instructions.

## 4. Configuration & Parameters

| `.env` Key | Default | Description |
| --- | --- | --- |
| `HTTP_PORT` | `8080` | Listening port |
| `WORKER_COUNT` | `2` | Number of `SO_REUSEPORT` worker processes |
| `DB_POOL_THREADS` | `4` | Background DB worker threads (Postgres/MySQL) |
| `HTTP_IDLE_TIMEOUT` | `15` | Seconds before idle non-SSE connections are closed |

## 5. Security & Performance Implications

Graceful `SIGTERM`/`SIGINT` handlers close all active connections, join DB pool threads (`pthread_join`), close sockets, and free the worker arena cleanly with exit code `0`.

## 6. Common Pitfalls

1. **Sending `SIGKILL` (`kill -9`) instead of `SIGTERM`:** Prevents `fwww_db_pool_shutdown()` and `fwww_arena_free()` from running.
2. **Using `WORKER_COUNT` far above CPU cores:** Match `WORKER_COUNT` to physical/vCPU cores for best cache locality.

## 7. Verification

```bash
./fwww test
```

---
Previous: [CSV Export](../05-features-and-utilities/export-csv.md) | Next: [Memory and I/O (`Arena` & `writev()`)](memory-and-io.md)
