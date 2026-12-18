/* runtime/fwww_db.h - Pluggable Database Driver Contract for chs-fwww */
#ifndef FWWW_DB_H
#define FWWW_DB_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Open a database connection for the selected driver (`sqlite`, `postgres`, or `mysql`).
 * @param driver       Lowercase driver name.
 * @param dsn_or_path  File path (SQLite) or DSN/conninfo string (Postgres/MySQL).
 * @return 0 on success, -1 on failure.
 */
int fwww_db_open(const char *driver, const char *dsn_or_path);

/**
 * Execute a parameterized SELECT query using `?` placeholders.
 * Writes rows into `out_buf` delimited by `\x1f` (columns) and `\x1e` (rows).
 * @param sql      SQL query containing `?` placeholders.
 * @param params   Array of `count` NUL-terminated parameter strings.
 * @param count    Number of bound parameters.
 * @param out_buf  Destination buffer for structured records.
 * @param out_cap  Capacity of `out_buf` in bytes.
 * @return Number of bytes written to `out_buf` (>= 0), or -1 on error.
 */
int fwww_db_query_params(const char *sql, const char **params, int count,
                         char *out_buf, size_t out_cap);

/**
 * Execute a parameterized write statement (INSERT/UPDATE/DELETE) using `?` placeholders.
 * @param sql     SQL statement containing `?` placeholders.
 * @param params  Array of `count` NUL-terminated parameter strings.
 * @param count   Number of bound parameters.
 * @return 0 on success, -1 on failure.
 */
int fwww_db_exec_params(const char *sql, const char **params, int count);

/**
 * Check active database connectivity (used by `GET /health`).
 * @return 0 if database responds to a lightweight ping/query, -1 otherwise.
 */
int fwww_db_ping(void);

/**
 * Close the active database connection and release prepared statement caches.
 */
void fwww_db_close(void);

/**
 * Callback invoked on the main epoll thread when an async pool query completes.
 * @param status     0 on success, -1 on error.
 * @param data       `\x1f`/`\x1e` result payload (valid during callback).
 * @param len        Byte length of `data`.
 * @param user_data  Opaque caller pointer passed to `fwww_db_submit_query()`.
 */
typedef void (*fwww_db_cb_t)(int status, const char *data, size_t len, void *user_data);

/**
 * Initialize a small worker thread-pool for non-blocking Postgres/MySQL queries.
 * SQLite uses a fast single-connection per-worker path and returns 0 with no threads.
 * @param driver       Lowercase driver name (`sqlite`, `postgres`, or `mysql`).
 * @param dsn_or_path  DSN or path passed to worker connections.
 * @param num_threads  Pool size (`DB_POOL_THREADS`, default 4).
 * @return 0 on success, -1 on failure.
 */
int fwww_db_pool_init(const char *driver, const char *dsn_or_path, int num_threads);

/**
 * Return the non-blocking `eventfd` descriptor signaled when async DB jobs finish,
 * or -1 if the active driver does not use a thread-pool (e.g. SQLite).
 */
int fwww_db_pool_eventfd(void);

/**
 * Submit a parameterized SELECT query to the background DB worker pool.
 * @return 0 if queued, -1 on error or if pool is not initialized.
 */
int fwww_db_submit_query(const char *sql, const char **params, int count,
                         fwww_db_cb_t cb, void *user_data);

/**
 * Drain completed DB jobs on the main epoll thread and invoke their callbacks.
 */
void fwww_db_pool_drain_completions(void);

/**
 * Gracefully stop all DB pool worker threads (`pthread_join`) and close connections.
 */
void fwww_db_pool_shutdown(void);

#ifdef __cplusplus
}
#endif

#endif /* FWWW_DB_H */
