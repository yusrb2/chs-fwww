/* runtime/fwww_db_cli.c - Thin CLI Bridge Exposing fwww_db.h to Chant Scripts */
#define _POSIX_C_SOURCE 200809L

#include "fwww_db.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define FWWW_OUT_CAP (1024 * 1024)

static char *read_whole_file(const char *path) {
    FILE *fp = fopen(path, "rb");
    if (!fp) return NULL;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
    long sz = ftell(fp);
    if (sz < 0 || fseek(fp, 0, SEEK_SET) != 0) { fclose(fp); return NULL; }
    char *buf = malloc((size_t)sz + 1);
    if (!buf) { fclose(fp); return NULL; }
    size_t got = fread(buf, 1, (size_t)sz, fp);
    fclose(fp);
    buf[got] = '\0';
    return buf;
}

static int unpack_params(char *buf, int expected_count, const char ***out_params) {
    if (expected_count <= 0) {
        *out_params = NULL;
        return 0;
    }
    const char **arr = malloc((size_t)expected_count * sizeof(const char *));
    if (!arr) return -1;
    int idx = 0;
    char *p = buf;
    while (idx < expected_count) {
        arr[idx++] = p;
        char *sep = strchr(p, '\x1f');
        if (sep) {
            *sep = '\0';
            p = sep + 1;
        } else {
            while (idx < expected_count) {
                arr[idx++] = "";
            }
            break;
        }
    }
    *out_params = arr;
    return idx;
}

int main(int argc, char **argv) {
    if (argc < 4) {
        fprintf(stderr, "Usage: fwww_db <ping|query|exec|query-packed|exec-packed|exec-file> <driver> <dsn> [sql|file] [params...]\n");
        return 2;
    }
    const char *op = argv[1];
    const char *driver = argv[2];
    const char *dsn = argv[3];

    if (fwww_db_open(driver, dsn) != 0) {
        return 1;
    }

    int rc = 1;
    if (strcmp(op, "ping") == 0) {
        rc = (fwww_db_ping() == 0) ? 0 : 1;
    } else if (strcmp(op, "query") == 0 && argc >= 5) {
        char *out = malloc(FWWW_OUT_CAP);
        if (!out) {
            fwww_db_close();
            return 1;
        }
        int pcount = argc - 5;
        const char **params = pcount > 0 ? (const char **)(argv + 5) : NULL;
        int n = fwww_db_query_params(argv[4], params, pcount, out, FWWW_OUT_CAP);
        if (n >= 0) {
            fwrite(out, 1, (size_t)n, stdout);
            rc = 0;
        }
        free(out);
    } else if (strcmp(op, "query-packed") == 0 && argc >= 7) {
        char *out = malloc(FWWW_OUT_CAP);
        char *pbuf = strdup(argv[6]);
        if (out && pbuf) {
            int pcount = atoi(argv[5]);
            const char **params = NULL;
            int actual = unpack_params(pbuf, pcount, &params);
            if (actual >= 0) {
                int n = fwww_db_query_params(argv[4], params, actual, out, FWWW_OUT_CAP);
                if (n >= 0) {
                    fwrite(out, 1, (size_t)n, stdout);
                    rc = 0;
                }
            }
            free((void *)params);
        }
        free(pbuf);
        free(out);
    } else if (strcmp(op, "exec") == 0 && argc >= 5) {
        int pcount = argc - 5;
        const char **params = pcount > 0 ? (const char **)(argv + 5) : NULL;
        rc = (fwww_db_exec_params(argv[4], params, pcount) == 0) ? 0 : 1;
    } else if (strcmp(op, "exec-packed") == 0 && argc >= 7) {
        char *pbuf = strdup(argv[6]);
        if (pbuf) {
            int pcount = atoi(argv[5]);
            const char **params = NULL;
            int actual = unpack_params(pbuf, pcount, &params);
            if (actual >= 0) {
                rc = (fwww_db_exec_params(argv[4], params, actual) == 0) ? 0 : 1;
            }
            free((void *)params);
            free(pbuf);
        }
    } else if (strcmp(op, "exec-file") == 0 && argc >= 5) {
        char *sql = read_whole_file(argv[4]);
        if (sql) {
            rc = (fwww_db_exec_params(sql, NULL, 0) == 0) ? 0 : 1;
            free(sql);
        }
    }

    fwww_db_close();
    return rc;
}
