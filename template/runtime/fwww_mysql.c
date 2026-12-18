/* runtime/fwww_mysql.c - MySQL / MariaDB Driver using MYSQL_STMT */
#define _POSIX_C_SOURCE 200809L

#include "fwww_db.h"
#if defined(__has_include)
#if __has_include(<mariadb/mysql.h>)
#include <mariadb/mysql.h>
#else
#include <mysql/mysql.h>
#endif
#else
#include <mysql/mysql.h>
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static MYSQL *g_mysql = NULL;

static void parse_kv_dsn(const char *dsn, char *host, size_t hcap,
                         unsigned int *port, char *db, size_t dcap,
                         char *user, size_t ucap, char *pass, size_t pcap) {
    snprintf(host, hcap, "%s", "127.0.0.1");
    *port = 3306;
    snprintf(db, dcap, "%s", "app");
    user[0] = '\0';
    pass[0] = '\0';

    char copy[1024];
    snprintf(copy, sizeof(copy), "%s", dsn);
    char *saveptr = NULL;
    char *tok = strtok_r(copy, " ", &saveptr);
    while (tok) {
        if (strncmp(tok, "host=", 5) == 0) snprintf(host, hcap, "%s", tok + 5);
        else if (strncmp(tok, "port=", 5) == 0) *port = (unsigned int)atoi(tok + 5);
        else if (strncmp(tok, "dbname=", 7) == 0) snprintf(db, dcap, "%s", tok + 7);
        else if (strncmp(tok, "user=", 5) == 0) snprintf(user, ucap, "%s", tok + 5);
        else if (strncmp(tok, "password=", 9) == 0) snprintf(pass, pcap, "%s", tok + 9);
        tok = strtok_r(NULL, " ", &saveptr);
    }
}

int fwww_db_open(const char *driver, const char *dsn_or_path) {
    if (!driver || strcmp(driver, "mysql") != 0 || !dsn_or_path || !dsn_or_path[0]) {
        return -1;
    }
    fwww_db_close();
    g_mysql = mysql_init(NULL);
    if (!g_mysql) {
        return -1;
    }
    char host[128], db[128], user[128], pass[256];
    unsigned int port = 3306;
    parse_kv_dsn(dsn_or_path, host, sizeof(host), &port, db, sizeof(db),
                 user, sizeof(user), pass, sizeof(pass));

    if (!mysql_real_connect(g_mysql, host, user[0] ? user : NULL,
                            pass[0] ? pass : NULL, db, port, NULL,
                            CLIENT_MULTI_STATEMENTS)) {
        fwww_db_close();
        return -1;
    }
    mysql_set_character_set(g_mysql, "utf8mb4");
    return 0;
}

static int mysql_query_on_conn(MYSQL *conn, const char *sql, const char **params, int count,
                               char *out_buf, size_t out_cap) {
    if (!conn || !sql || !out_buf || out_cap == 0) {
        return -1;
    }
    MYSQL_STMT *stmt = mysql_stmt_init(conn);
    if (!stmt) return -1;
    if (mysql_stmt_prepare(stmt, sql, (unsigned long)strlen(sql)) != 0) {
        mysql_stmt_close(stmt);
        return -1;
    }

    MYSQL_BIND *in_binds = NULL;
    unsigned long *in_lens = NULL;
    if (count > 0) {
        in_binds = calloc((size_t)count, sizeof(MYSQL_BIND));
        in_lens = calloc((size_t)count, sizeof(unsigned long));
        if (!in_binds || !in_lens) {
            free(in_binds);
            free(in_lens);
            mysql_stmt_close(stmt);
            return -1;
        }
        for (int i = 0; i < count; i++) {
            const char *v = params[i] ? params[i] : "";
            in_lens[i] = (unsigned long)strlen(v);
            in_binds[i].buffer_type = MYSQL_TYPE_STRING;
            in_binds[i].buffer = (void *)v;
            in_binds[i].buffer_length = in_lens[i];
            in_binds[i].length = &in_lens[i];
        }
        if (mysql_stmt_bind_param(stmt, in_binds) != 0) {
            free(in_binds);
            free(in_lens);
            mysql_stmt_close(stmt);
            return -1;
        }
    }

    MYSQL_RES *meta = mysql_stmt_result_metadata(stmt);
    int ncols = meta ? (int)mysql_num_fields(meta) : 0;
    if (meta) mysql_free_result(meta);

    if (mysql_stmt_execute(stmt) != 0 || mysql_stmt_store_result(stmt) != 0) {
        free(in_binds);
        free(in_lens);
        mysql_stmt_close(stmt);
        return -1;
    }

    size_t pos = 0;
    if (ncols > 0) {
        MYSQL_BIND *res_binds = calloc((size_t)ncols, sizeof(MYSQL_BIND));
        char **col_bufs = calloc((size_t)ncols, sizeof(char *));
        unsigned long *col_lens = calloc((size_t)ncols, sizeof(unsigned long));
        my_bool *is_null = calloc((size_t)ncols, sizeof(my_bool));
        if (!res_binds || !col_bufs || !col_lens || !is_null) {
            free(res_binds); free(col_bufs); free(col_lens); free(is_null);
            free(in_binds); free(in_lens);
            mysql_stmt_close(stmt);
            return -1;
        }
        for (int c = 0; c < ncols; c++) {
            col_bufs[c] = malloc(4096);
            res_binds[c].buffer_type = MYSQL_TYPE_STRING;
            res_binds[c].buffer = col_bufs[c];
            res_binds[c].buffer_length = 4096;
            res_binds[c].length = &col_lens[c];
            res_binds[c].is_null = &is_null[c];
        }
        if (mysql_stmt_bind_result(stmt, res_binds) == 0) {
            while (mysql_stmt_fetch(stmt) == 0) {
                for (int c = 0; c < ncols; c++) {
                    if (c > 0 && pos + 1 < out_cap) out_buf[pos++] = '\x1f';
                    if (!is_null[c]) {
                        unsigned long n = col_lens[c] < 4096 ? col_lens[c] : 4095;
                        for (unsigned long k = 0; k < n; k++) {
                            char ch = col_bufs[c][k];
                            if (ch == '\x1f' || ch == '\x1e') continue;
                            if (pos + 1 < out_cap) out_buf[pos++] = ch;
                        }
                    }
                }
                if (pos + 1 < out_cap) out_buf[pos++] = '\x1e';
            }
        }
        for (int c = 0; c < ncols; c++) free(col_bufs[c]);
        free(res_binds); free(col_bufs); free(col_lens); free(is_null);
    }

    free(in_binds);
    free(in_lens);
    mysql_stmt_close(stmt);
    out_buf[pos] = '\0';
    return (int)pos;
}

int fwww_db_query_params(const char *sql, const char **params, int count,
                         char *out_buf, size_t out_cap) {
    return mysql_query_on_conn(g_mysql, sql, params, count, out_buf, out_cap);
}

int fwww_db_exec_params(const char *sql, const char **params, int count) {
    if (!g_mysql || !sql) {
        return -1;
    }
    if (count == 0) {
        return mysql_query(g_mysql, sql) == 0 ? 0 : -1;
    }
    MYSQL_STMT *stmt = mysql_stmt_init(g_mysql);
    if (!stmt) return -1;
    if (mysql_stmt_prepare(stmt, sql, (unsigned long)strlen(sql)) != 0) {
        mysql_stmt_close(stmt);
        return -1;
    }
    MYSQL_BIND *binds = calloc((size_t)count, sizeof(MYSQL_BIND));
    unsigned long *lens = calloc((size_t)count, sizeof(unsigned long));
    if (!binds || !lens) {
        free(binds); free(lens);
        mysql_stmt_close(stmt);
        return -1;
    }
    for (int i = 0; i < count; i++) {
        const char *v = params[i] ? params[i] : "";
        lens[i] = (unsigned long)strlen(v);
        binds[i].buffer_type = MYSQL_TYPE_STRING;
        binds[i].buffer = (void *)v;
        binds[i].buffer_length = lens[i];
        binds[i].length = &lens[i];
    }
    int ok = (mysql_stmt_bind_param(stmt, binds) == 0 && mysql_stmt_execute(stmt) == 0) ? 0 : -1;
    free(binds);
    free(lens);
    mysql_stmt_close(stmt);
    return ok;
}

int fwww_db_ping(void) {
    if (!g_mysql) return -1;
    return mysql_ping(g_mysql) == 0 ? 0 : -1;
}

void fwww_db_close(void) {
    if (g_mysql) {
        mysql_close(g_mysql);
        g_mysql = NULL;
    }
}

static void *pool_worker_open(const char *dsn) {
    MYSQL *m = mysql_init(NULL);
    if (!m) return NULL;
    char host[128], db[128], user[128], pass[256];
    unsigned int port = 3306;
    parse_kv_dsn(dsn, host, sizeof(host), &port, db, sizeof(db),
                 user, sizeof(user), pass, sizeof(pass));
    if (!mysql_real_connect(m, host, user[0] ? user : NULL,
                            pass[0] ? pass : NULL, db, port, NULL,
                            CLIENT_MULTI_STATEMENTS)) {
        mysql_close(m);
        return NULL;
    }
    mysql_set_character_set(m, "utf8mb4");
    return m;
}

static int pool_worker_query(void *conn, const char *sql, const char **params,
                             int count, char *out_buf, size_t out_cap) {
    return mysql_query_on_conn((MYSQL *)conn, sql, params, count, out_buf, out_cap);
}

static void pool_worker_close(void *conn) {
    if (conn) mysql_close((MYSQL *)conn);
}

#include "fwww_db_pool.inc"
