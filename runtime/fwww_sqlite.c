/* runtime/fwww_sqlite.c - SQLite3 Driver with Prepared Statement Cache & WAL */
#define _POSIX_C_SOURCE 200809L

#include "fwww_db.h"
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define FWWW_STMT_CACHE_CAP 16

typedef struct {
    char *sql;
    sqlite3_stmt *stmt;
    unsigned long last_used;
} stmt_cache_entry_t;

static sqlite3 *g_db = NULL;
static stmt_cache_entry_t g_cache[FWWW_STMT_CACHE_CAP];
static unsigned long g_tick = 0;

static void cache_clear(void) {
    for (int i = 0; i < FWWW_STMT_CACHE_CAP; i++) {
        if (g_cache[i].stmt) {
            sqlite3_finalize(g_cache[i].stmt);
            g_cache[i].stmt = NULL;
        }
        free(g_cache[i].sql);
        g_cache[i].sql = NULL;
        g_cache[i].last_used = 0;
    }
}

static sqlite3_stmt *cache_acquire(const char *sql) {
    if (!g_db || !sql) {
        return NULL;
    }
    g_tick++;
    int empty_slot = -1;
    int lru_slot = 0;
    for (int i = 0; i < FWWW_STMT_CACHE_CAP; i++) {
        if (g_cache[i].sql && strcmp(g_cache[i].sql, sql) == 0) {
            g_cache[i].last_used = g_tick;
            sqlite3_reset(g_cache[i].stmt);
            sqlite3_clear_bindings(g_cache[i].stmt);
            return g_cache[i].stmt;
        }
        if (!g_cache[i].stmt && empty_slot < 0) {
            empty_slot = i;
        }
        if (g_cache[i].last_used < g_cache[lru_slot].last_used) {
            lru_slot = i;
        }
    }

    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(g_db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        if (stmt) {
            sqlite3_finalize(stmt);
        }
        return NULL;
    }

    int slot = empty_slot >= 0 ? empty_slot : lru_slot;
    if (g_cache[slot].stmt) {
        sqlite3_finalize(g_cache[slot].stmt);
        g_cache[slot].stmt = NULL;
    }
    free(g_cache[slot].sql);
    g_cache[slot].sql = strdup(sql);
    if (!g_cache[slot].sql) {
        sqlite3_finalize(stmt);
        return NULL;
    }
    g_cache[slot].stmt = stmt;
    g_cache[slot].last_used = g_tick;
    return stmt;
}

int fwww_db_open(const char *driver, const char *dsn_or_path) {
    if (!driver || strcmp(driver, "sqlite") != 0 || !dsn_or_path || !dsn_or_path[0]) {
        return -1;
    }
    fwww_db_close();
    if (sqlite3_open_v2(dsn_or_path, &g_db,
                        SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL) != SQLITE_OK) {
        fwww_db_close();
        return -1;
    }
    sqlite3_busy_timeout(g_db, 5000);
    sqlite3_exec(g_db,
                 "PRAGMA journal_mode = WAL;"
                 "PRAGMA synchronous = NORMAL;"
                 "PRAGMA foreign_keys = ON;",
                 NULL, NULL, NULL);
    return 0;
}

static int bind_all(sqlite3_stmt *stmt, const char **params, int count) {
    for (int i = 0; i < count; i++) {
        const char *val = params[i] ? params[i] : "";
        if (sqlite3_bind_text(stmt, i + 1, val, -1, SQLITE_TRANSIENT) != SQLITE_OK) {
            return -1;
        }
    }
    return 0;
}

int fwww_db_query_params(const char *sql, const char **params, int count,
                         char *out_buf, size_t out_cap) {
    if (!g_db || !sql || !out_buf || out_cap == 0) {
        return -1;
    }
    out_buf[0] = '\0';
    sqlite3_stmt *stmt = cache_acquire(sql);
    if (!stmt) {
        return -1;
    }
    if (bind_all(stmt, params, count) != 0) {
        sqlite3_reset(stmt);
        return -1;
    }

    size_t pos = 0;
    int ncols = sqlite3_column_count(stmt);
    int rc;
    while ((rc = sqlite3_step(stmt)) == SQLITE_ROW) {
        for (int c = 0; c < ncols; c++) {
            if (c > 0) {
                if (pos + 1 >= out_cap) {
                    sqlite3_reset(stmt);
                    return -1;
                }
                out_buf[pos++] = '\x1f';
            }
            const unsigned char *txt = sqlite3_column_text(stmt, c);
            if (txt) {
                int len = sqlite3_column_bytes(stmt, c);
                for (int k = 0; k < len; k++) {
                    unsigned char ch = txt[k];
                    if (ch == '\x1f' || ch == '\x1e') {
                        continue;
                    }
                    if (pos + 1 >= out_cap) {
                        sqlite3_reset(stmt);
                        return -1;
                    }
                    out_buf[pos++] = (char)ch;
                }
            }
        }
        if (pos + 1 >= out_cap) {
            sqlite3_reset(stmt);
            return -1;
        }
        out_buf[pos++] = '\x1e';
    }
    sqlite3_reset(stmt);
    if (rc != SQLITE_DONE) {
        return -1;
    }
    out_buf[pos] = '\0';
    return (int)pos;
}

int fwww_db_exec_params(const char *sql, const char **params, int count) {
    if (!g_db || !sql) {
        return -1;
    }
    if (count == 0) {
        char *err = NULL;
        int rc = sqlite3_exec(g_db, sql, NULL, NULL, &err);
        if (err) {
            sqlite3_free(err);
        }
        return (rc == SQLITE_OK) ? 0 : -1;
    }
    sqlite3_stmt *stmt = cache_acquire(sql);
    if (!stmt) {
        return -1;
    }
    if (bind_all(stmt, params, count) != 0) {
        sqlite3_reset(stmt);
        return -1;
    }
    int rc = sqlite3_step(stmt);
    sqlite3_reset(stmt);
    return (rc == SQLITE_DONE || rc == SQLITE_ROW) ? 0 : -1;
}

int fwww_db_ping(void) {
    if (!g_db) {
        return -1;
    }
    char buf[32];
    return fwww_db_query_params("SELECT 1;", NULL, 0, buf, sizeof(buf)) >= 0 ? 0 : -1;
}

void fwww_db_close(void) {
    cache_clear();
    if (g_db) {
        sqlite3_close(g_db);
        g_db = NULL;
    }
}

/* SQLite uses a fast single persistent connection per worker (WAL + stmt cache). */
int fwww_db_pool_init(const char *driver, const char *dsn_or_path, int num_threads) {
    (void)num_threads;
    if (!g_db && driver && dsn_or_path) {
        return fwww_db_open(driver, dsn_or_path);
    }
    return 0;
}

int fwww_db_pool_eventfd(void) {
    return -1;
}

int fwww_db_submit_query(const char *sql, const char **params, int count,
                         fwww_db_cb_t cb, void *user_data) {
    if (!cb) return -1;
    char *buf = malloc(262144);
    if (!buf) {
        cb(-1, NULL, 0, user_data);
        return -1;
    }
    int n = fwww_db_query_params(sql, params, count, buf, 262144);
    if (n >= 0) {
        cb(0, buf, (size_t)n, user_data);
    } else {
        cb(-1, NULL, 0, user_data);
    }
    free(buf);
    return n >= 0 ? 0 : -1;
}

void fwww_db_pool_drain_completions(void) {
}

void fwww_db_pool_shutdown(void) {
    fwww_db_close();
}
