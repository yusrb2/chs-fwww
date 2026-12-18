/* runtime/fwww_net.h - Non-Blocking epoll HTTP/1.1 Runtime & Metrics Hooks */
#ifndef FWWW_NET_H
#define FWWW_NET_H

#include "fwww_arena.h"
#include <stddef.h>
#include <sys/uio.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Zero-copy string slice pointing directly into socket read buffer or arena.
 */
typedef struct {
    const char *ptr;
    size_t len;
} fwww_slice_t;

/**
 * Scatter-gather `writev()` queue state for non-blocking partial writes.
 */
typedef struct {
    struct iovec vecs[16];
    int cnt;
    int idx;
    size_t off;
} fwww_iov_queue_t;

/**
 * In-memory worker observability counters exposed to `GET /metrics`.
 */
typedef struct {
    unsigned long long requests_total;
    unsigned long long errors_total;
    unsigned long long responses_304_total;
    unsigned long long bytes_sent;
    unsigned long long active_connections;
    size_t arena_peak_bytes;
    unsigned long long arena_resets;
} fwww_metrics_t;

/**
 * Configuration passed to `fwww_net_serve()`.
 */
typedef struct {
    int port;
    int worker_count;
    int idle_timeout_sec;
    size_t max_header_bytes;
    size_t max_body_bytes;
    size_t arena_bytes;
    int db_pool_threads;
    const char *cgi_bin;
} fwww_net_config_t;

/**
 * Global per-worker metrics counter instance.
 */
extern fwww_metrics_t g_fwww_metrics;

/**
 * Non-blocking scatter-gather `writev()` helper that advances `iov_idx` and `iov_off`
 * across partial writes.
 * @return 1 when all `iovcnt` vectors are sent, 0 on `EAGAIN`/`EWOULDBLOCK`, -1 on error/EOF.
 */
int fwww_net_writev(int fd, struct iovec *iov, int iovcnt, int *iov_idx, size_t *iov_off);

/**
 * Format an SSE `event: <name>\ndata: <data>\n\n` frame into `iov` using `arena`
 * without copying `data` into a monolithic buffer.
 * @return 0 on success, -1 on invalid input or OOM.
 */
int fwww_sse_format_event(fwww_arena_t *arena, const char *event_name, const char *data,
                          struct iovec *iov, int *iovcnt);

/**
 * Start the pre-forked Linux epoll HTTP/1.1 keep-alive server.
 * Handles SIGTERM/SIGINT for graceful socket, arena, and DB pool shutdown.
 * @param cfg  Server configuration parameters.
 * @return 0 on clean shutdown, -1 on startup error.
 */
int fwww_net_serve(const fwww_net_config_t *cfg);

#ifdef __cplusplus
}
#endif

#endif /* FWWW_NET_H */
