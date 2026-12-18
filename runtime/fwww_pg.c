/* runtime/fwww_pg.c - PostgreSQL Driver (libpq + safe ? -> $1,$2 normalization) */
#define _POSIX_C_SOURCE 200809L

#include "fwww_db.h"
#include <libpq-fe.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static PGconn *g_conn = NULL;

/*
 * Rewrite positional `?` placeholders into PostgreSQL `$1`, `$2`, ...
 * Skips `?` inside single-quoted SQL literals ('...') and double-quoted identifiers.
 */
static int pg_rewrite_placeholders(const char *sql, char *out, size_t out_cap) {
    size_t pos = 0;
    int param_idx = 0;
    int in_sq = 0;
    int in_dq = 0;

    for (size_t i = 0; sql[i] != '\0'; i++) {
        char ch = sql[i];
        if (!in_dq && ch == '\'') {
            if (in_sq && sql[i + 1] == '\'') {
                if (pos + 2 >= out_cap) return -1;
                out[pos++] = ch;
                out[pos++] = sql[++i];
                continue;
            }
            in_sq = !in_sq;
            if (pos + 1 >= out_cap) return -1;
            out[pos++] = ch;
            continue;
        }
        if (!in_sq && ch == '"') {
            in_dq = !in_dq;
            if (pos + 1 >= out_cap) return -1;
            out[pos++] = ch;
            continue;
        }
        if (!in_sq && !in_dq && ch == '?') {
            param_idx++;
            int n = snprintf(out + pos, out_cap - pos, "$%d", param_idx);
            if (n < 0 || pos + (size_t)n >= out_cap) return -1;
            pos += (size_t)n;
            continue;
        }
        if (pos + 1 >= out_cap) return -1;
        out[pos++] = ch;
    }
    out[pos] = '\0';
    return 0;
}

int fwww_db_open(const char *driver, const char *dsn_or_path) {
    if (!driver || strcmp(driver, "postgres") != 0 || !dsn_or_path || !dsn_or_path[0]) {
        return -1;
    }
    fwww_db_close();
    g_conn = PQconnectdb(dsn_or_path);
    if (!g_conn || PQstatus(g_conn) != CONNECTION_OK) {
        fwww_db_close();
        return -1;
    }
    return 0;
}

static int pg_query_on_conn(PGconn *conn, const char *sql, const char **params, int count,
                            char *out_buf, size_t out_cap) {
    if (!conn || !sql || !out_buf || out_cap == 0) {
        return -1;
    }
    char pg_sql[8192];
    if (pg_rewrite_placeholders(sql, pg_sql, sizeof(pg_sql)) != 0) {
        return -1;
    }
    PGresult *res = PQexecParams(conn, pg_sql, count, NULL, params, NULL, NULL, 0);
    if (!res || PQresultStatus(res) != PGRES_TUPLES_OK) {
        if (res) PQclear(res);
        return -1;
    }

    size_t pos = 0;
    int nrows = PQntuples(res);
    int ncols = PQnfields(res);
    for (int r = 0; r < nrows; r++) {
        for (int c = 0; c < ncols; c++) {
            if (c > 0) {
                if (pos + 1 >= out_cap) { PQclear(res); return -1; }
                out_buf[pos++] = '\x1f';
            }
            if (!PQgetisnull(res, r, c)) {
                const char *val = PQgetvalue(res, r, c);
                for (size_t k = 0; val[k] != '\0'; k++) {
                    if (val[k] == '\x1f' || val[k] == '\x1e') continue;
                    if (pos + 1 >= out_cap) { PQclear(res); return -1; }
                    out_buf[pos++] = val[k];
                }
            }
        }
        if (pos + 1 >= out_cap) { PQclear(res); return -1; }
        out_buf[pos++] = '\x1e';
    }
    PQclear(res);
    out_buf[pos] = '\0';
    return (int)pos;
}

int fwww_db_query_params(const char *sql, const char **params, int count,
                         char *out_buf, size_t out_cap) {
    return pg_query_on_conn(g_conn, sql, params, count, out_buf, out_cap);
}

int fwww_db_exec_params(const char *sql, const char **params, int count) {
    if (!g_conn || !sql) {
        return -1;
    }
    if (count == 0) {
        PGresult *res = PQexec(g_conn, sql);
        ExecStatusType st = res ? PQresultStatus(res) : PGRES_FATAL_ERROR;
        if (res) PQclear(res);
        return (st == PGRES_COMMAND_OK || st == PGRES_TUPLES_OK) ? 0 : -1;
    }
    char pg_sql[8192];
    if (pg_rewrite_placeholders(sql, pg_sql, sizeof(pg_sql)) != 0) {
        return -1;
    }
    PGresult *res = PQexecParams(g_conn, pg_sql, count, NULL, params, NULL, NULL, 0);
    ExecStatusType st = res ? PQresultStatus(res) : PGRES_FATAL_ERROR;
    if (res) PQclear(res);
    return (st == PGRES_COMMAND_OK || st == PGRES_TUPLES_OK) ? 0 : -1;
}

int fwww_db_ping(void) {
    if (!g_conn) {
        return -1;
    }
    PGresult *res = PQexec(g_conn, "SELECT 1;");
    int ok = (res && PQresultStatus(res) == PGRES_TUPLES_OK) ? 0 : -1;
    if (res) PQclear(res);
    return ok;
}

void fwww_db_close(void) {
    if (g_conn) {
        PQfinish(g_conn);
        g_conn = NULL;
    }
}

static void *pool_worker_open(const char *dsn) {
    PGconn *c = PQconnectdb(dsn);
    if (!c || PQstatus(c) != CONNECTION_OK) {
        if (c) PQfinish(c);
        return NULL;
    }
    return c;
}

static int pool_worker_query(void *conn, const char *sql, const char **params,
                             int count, char *out_buf, size_t out_cap) {
    return pg_query_on_conn((PGconn *)conn, sql, params, count, out_buf, out_cap);
}

static void pool_worker_close(void *conn) {
    if (conn) PQfinish((PGconn *)conn);
}

#include "fwww_db_pool.inc"
