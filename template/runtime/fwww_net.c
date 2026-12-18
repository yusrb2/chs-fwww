/* runtime/fwww_net.c - Linux epoll Non-Blocking HTTP/1.1 Keep-Alive Multi-Worker Server */
#define _POSIX_C_SOURCE 200809L
#define _GNU_SOURCE

#include "fwww_net.h"
#include "fwww_db.h"
#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define FWWW_MAX_CONNS 4096
#define FWWW_MAX_EVENTS 256
#define FWWW_MAX_IOV 16

fwww_metrics_t g_fwww_metrics = {0, 0, 0, 0, 0, 0, 0};

static volatile sig_atomic_t g_running = 1;
static atomic_ullong g_req_seq = 0;
static fwww_arena_t g_worker_arena;
static int g_arena_in_flight = 0;

static void on_signal(int sig) {
    (void)sig;
    g_running = 0;
}

typedef struct {
    int fd;
    int in_use;
    char remote_ip[64];
    char req_id[65];
    char *rbuf;
    size_t rlen;
    size_t rcap;
    struct iovec wiov[FWWW_MAX_IOV];
    int wiov_cnt;
    int wiov_idx;
    size_t wiov_off;
    void *w_owned_buf;
    int uses_arena;
    int keep_alive;
    int is_sse;
    time_t last_active;
} conn_t;

static conn_t g_conns[FWWW_MAX_CONNS];

static unsigned long long fnv1a_64(const char *data, size_t len) {
    unsigned long long h = 14695981039346656037ULL;
    for (size_t i = 0; i < len; i++) {
        h ^= (unsigned char)data[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static void conn_clear_write(conn_t *c) {
    free(c->w_owned_buf);
    c->w_owned_buf = NULL;
    c->wiov_cnt = 0;
    c->wiov_idx = 0;
    c->wiov_off = 0;
    if (c->uses_arena) {
        c->uses_arena = 0;
        if (g_arena_in_flight > 0) g_arena_in_flight--;
        if (g_arena_in_flight == 0) {
            fwww_arena_reset(&g_worker_arena);
            g_fwww_metrics.arena_resets++;
        }
    }
}

static void conn_reset_buffers(conn_t *c) {
    free(c->rbuf);
    c->rbuf = NULL;
    c->rlen = 0;
    c->rcap = 0;
    conn_clear_write(c);
}

int fwww_net_writev(int fd, struct iovec *iov, int iovcnt, int *iov_idx, size_t *iov_off) {
    if (!iov || !iov_idx || !iov_off || iovcnt <= 0) return 1;
    while (*iov_idx < iovcnt) {
        int rem_cnt = iovcnt - *iov_idx;
        if (rem_cnt > FWWW_MAX_IOV) rem_cnt = FWWW_MAX_IOV;
        struct iovec vecs[FWWW_MAX_IOV];
        for (int k = 0; k < rem_cnt; k++) {
            vecs[k] = iov[*iov_idx + k];
        }
        if (*iov_off > 0) {
            if (*iov_off >= vecs[0].iov_len) {
                *iov_off -= vecs[0].iov_len;
                (*iov_idx)++;
                continue;
            }
            vecs[0].iov_base = (char *)vecs[0].iov_base + *iov_off;
            vecs[0].iov_len -= *iov_off;
        }
        ssize_t w = writev(fd, vecs, rem_cnt);
        if (w > 0) {
            g_fwww_metrics.bytes_sent += (unsigned long long)w;
            size_t left = (size_t)w;
            while (*iov_idx < iovcnt && left > 0) {
                size_t cur_rem = iov[*iov_idx].iov_len - *iov_off;
                if (left >= cur_rem) {
                    left -= cur_rem;
                    (*iov_idx)++;
                    *iov_off = 0;
                } else {
                    *iov_off += left;
                    left = 0;
                }
            }
        } else if (w < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            return 0;
        } else if (w < 0 && errno == EINTR) {
            continue;
        } else {
            return -1;
        }
    }
    return 1;
}

int fwww_sse_format_event(fwww_arena_t *arena, const char *event_name, const char *data,
                          struct iovec *iov, int *iovcnt) {
    if (!arena || !data || !iov || !iovcnt) return -1;
    int idx = 0;
    if (event_name && event_name[0]) {
        size_t elen = strlen(event_name);
        char *clean_ev = fwww_arena_alloc(arena, elen + 16);
        if (!clean_ev) return -1;
        size_t p = 0;
        memcpy(clean_ev, "event: ", 7);
        p = 7;
        for (size_t i = 0; i < elen; i++) {
            char ch = event_name[i];
            if (ch == '\r' || ch == '\n' || ch == '\0') continue;
            clean_ev[p++] = ch;
        }
        clean_ev[p++] = '\n';
        iov[idx].iov_base = clean_ev;
        iov[idx].iov_len = p;
        idx++;
    }
    iov[idx].iov_base = "data: ";
    iov[idx].iov_len = 6;
    idx++;
    size_t dlen = strlen(data);
    char *dcopy = fwww_arena_dup(arena, data, dlen);
    if (!dcopy) return -1;
    iov[idx].iov_base = dcopy;
    iov[idx].iov_len = dlen;
    idx++;
    iov[idx].iov_base = "\n\n";
    iov[idx].iov_len = 2;
    idx++;
    *iovcnt = idx;
    return 0;
}

static void resolve_request_id(const char *incoming, char *out, size_t out_cap) {
    if (incoming && incoming[0]) {
        size_t n = 0;
        int valid = 1;
        for (size_t i = 0; incoming[i] != '\0'; i++) {
            unsigned char ch = (unsigned char)incoming[i];
            if (!(isalnum(ch) || ch == '-' || ch == '_' || ch == '.') || n >= 64) {
                valid = 0;
                break;
            }
            out[n++] = (char)ch;
        }
        if (valid && n > 0) {
            out[n] = '\0';
            return;
        }
    }
    unsigned long long seq = atomic_fetch_add(&g_req_seq, 1) + 1;
    snprintf(out, out_cap, "req-%lx-%llx-%llx",
             (unsigned long)getpid(), (unsigned long long)time(NULL), seq);
}

static void conn_close(int epfd, conn_t *c) {
    if (!c->in_use) return;
    epoll_ctl(epfd, EPOLL_CTL_DEL, c->fd, NULL);
    close(c->fd);
    conn_reset_buffers(c);
    c->fd = -1;
    c->in_use = 0;
    if (g_fwww_metrics.active_connections > 0) {
        g_fwww_metrics.active_connections--;
    }
}

static conn_t *conn_alloc(int fd, const char *ip) {
    for (int i = 0; i < FWWW_MAX_CONNS; i++) {
        if (!g_conns[i].in_use) {
            memset(&g_conns[i], 0, sizeof(conn_t));
            g_conns[i].fd = fd;
            g_conns[i].in_use = 1;
            snprintf(g_conns[i].remote_ip, sizeof(g_conns[i].remote_ip), "%s", ip);
            g_conns[i].last_active = time(NULL);
            g_fwww_metrics.active_connections++;
            return &g_conns[i];
        }
    }
    return NULL;
}

static fwww_slice_t find_header_slice(const char *hdrs, size_t hlen, const char *key) {
    fwww_slice_t empty = {NULL, 0};
    size_t klen = strlen(key);
    size_t pos = 0;
    while (pos < hlen) {
        const char *eol = memchr(hdrs + pos, '\n', hlen - pos);
        size_t line_len = eol ? (size_t)(eol - (hdrs + pos)) : (hlen - pos);
        if (line_len > 0 && hdrs[pos + line_len - 1] == '\r') {
            line_len--;
        }
        if (line_len > klen + 1 && strncasecmp(hdrs + pos, key, klen) == 0 &&
            hdrs[pos + klen] == ':') {
            size_t vpos = pos + klen + 1;
            while (vpos < pos + line_len && (hdrs[vpos] == ' ' || hdrs[vpos] == '\t')) {
                vpos++;
            }
            size_t vlen = (pos + line_len) - vpos;
            fwww_slice_t s = {hdrs + vpos, vlen};
            return s;
        }
        pos = eol ? (size_t)(eol - hdrs) + 1 : hlen;
    }
    return empty;
}

static int slice_eq_ci(fwww_slice_t s, const char *lit) {
    size_t n = strlen(lit);
    return s.ptr && s.len == n && strncasecmp(s.ptr, lit, n) == 0;
}

static size_t slice_to_size(fwww_slice_t s) {
    size_t val = 0;
    if (!s.ptr || s.len == 0) return 0;
    for (size_t i = 0; i < s.len; i++) {
        unsigned char ch = (unsigned char)s.ptr[i];
        if (ch < '0' || ch > '9') break;
        val = val * 10 + (size_t)(ch - '0');
    }
    return val;
}

static void slice_copy_clean(fwww_slice_t s, char *dst, size_t cap) {
    if (!dst || cap == 0) return;
    if (!s.ptr || s.len == 0) { dst[0] = '\0'; return; }
    size_t p = 0;
    for (size_t i = 0; i < s.len && p + 1 < cap; i++) {
        char ch = s.ptr[i];
        if (ch == '\r' || ch == '\n' || ch == '\0') continue;
        dst[p++] = ch;
    }
    dst[p] = '\0';
}

static const char *find_header_value(const char *hdrs, size_t hlen, const char *key,
                                     char *out, size_t out_cap) {
    fwww_slice_t s = find_header_slice(hdrs, hlen, key);
    if (!s.ptr) {
        out[0] = '\0';
        return NULL;
    }
    slice_copy_clean(s, out, out_cap);
    return out;
}

static const char *guess_mime(const char *path) {
    const char *dot = strrchr(path, '.');
    if (!dot) return "application/octet-stream";
    if (strcmp(dot, ".css") == 0) return "text/css; charset=utf-8";
    if (strcmp(dot, ".js") == 0) return "application/javascript; charset=utf-8";
    if (strcmp(dot, ".html") == 0) return "text/html; charset=utf-8";
    if (strcmp(dot, ".png") == 0) return "image/png";
    if (strcmp(dot, ".svg") == 0) return "image/svg+xml";
    return "application/octet-stream";
}

static void queue_iov_response(conn_t *c, const char *head, size_t hlen,
                               const char *body, size_t blen,
                               void *owned_buf, int uses_arena) {
    c->wiov_cnt = 0;
    c->wiov_idx = 0;
    c->wiov_off = 0;
    c->w_owned_buf = owned_buf;
    c->uses_arena = uses_arena;
    if (uses_arena) {
        g_arena_in_flight++;
        if (g_worker_arena.peak > g_fwww_metrics.arena_peak_bytes) {
            g_fwww_metrics.arena_peak_bytes = g_worker_arena.peak;
        }
    }
    if (hlen > 0 && head) {
        c->wiov[c->wiov_cnt].iov_base = (void *)head;
        c->wiov[c->wiov_cnt].iov_len = hlen;
        c->wiov_cnt++;
    }
    if (blen > 0 && body) {
        c->wiov[c->wiov_cnt].iov_base = (void *)body;
        c->wiov[c->wiov_cnt].iov_len = blen;
        c->wiov_cnt++;
    }
}

static void build_simple_response(conn_t *c, int code, const char *reason,
                                  const char *ctype, const char *extra_hdrs,
                                  const char *body, size_t body_len,
                                  void *owned_body_buf) {
    char *head = fwww_arena_alloc(&g_worker_arena, 1280);
    if (!head) {
        free(owned_body_buf);
        return;
    }
    int hlen = snprintf(
        head, 1280,
        "HTTP/1.1 %d %s\r\n"
        "Content-Type: %s\r\n"
        "Content-Length: %zu\r\n"
        "Connection: %s\r\n"
        "X-Request-Id: %s\r\n"
        "%s\r\n",
        code, reason, ctype, body_len,
        c->keep_alive ? "keep-alive" : "close",
        c->req_id[0] ? c->req_id : "-",
        extra_hdrs ? extra_hdrs : "");
    if (hlen <= 0) {
        free(owned_body_buf);
        return;
    }
    const char *body_ptr = body;
    if (!owned_body_buf && body && body_len > 0) {
        body_ptr = fwww_arena_dup(&g_worker_arena, body, body_len);
    }
    queue_iov_response(c, head, (size_t)hlen, body_ptr, body_len, owned_body_buf, 1);
}

static void handle_static(conn_t *c, const char *path, const char *if_none_match) {
    if (strstr(path, "..") != NULL) {
        g_fwww_metrics.errors_total++;
        build_simple_response(c, 403, "Forbidden", "text/plain", NULL, "Forbidden\n", 10, NULL);
        return;
    }
    char rel[1024];
    snprintf(rel, sizeof(rel), "%s", path + 1);
    FILE *fp = fopen(rel, "rb");
    if (!fp) {
        build_simple_response(c, 404, "Not Found", "text/plain", NULL, "Not Found\n", 10, NULL);
        return;
    }
    fseek(fp, 0, SEEK_END);
    long sz = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    if (sz < 0 || sz > 4 * 1024 * 1024) {
        fclose(fp);
        build_simple_response(c, 404, "Not Found", "text/plain", NULL, "Not Found\n", 10, NULL);
        return;
    }
    char *buf = malloc((size_t)sz + 1);
    if (!buf) {
        fclose(fp);
        build_simple_response(c, 500, "Internal Server Error", "text/plain", NULL, "OOM\n", 4, NULL);
        return;
    }
    size_t got = fread(buf, 1, (size_t)sz, fp);
    fclose(fp);

    unsigned long long h = fnv1a_64(buf, got);
    char etag[40];
    snprintf(etag, sizeof(etag), "\"%016llx\"", h);

    if (if_none_match && if_none_match[0] && strcmp(if_none_match, etag) == 0) {
        free(buf);
        g_fwww_metrics.responses_304_total++;
        char extra[160];
        snprintf(extra, sizeof(extra), "ETag: %s\r\nCache-Control: public, max-age=60\r\n", etag);
        build_simple_response(c, 304, "Not Modified", guess_mime(rel), extra, NULL, 0, NULL);
        return;
    }

    char extra[256];
    snprintf(extra, sizeof(extra),
             "ETag: %s\r\nCache-Control: public, max-age=60\r\nX-Content-Type-Options: nosniff\r\n",
             etag);
    build_simple_response(c, 200, "OK", guess_mime(rel), extra, buf, got, buf);
}

static void handle_cgi(conn_t *c, const fwww_net_config_t *cfg,
                       const char *method, const char *path, const char *query,
                       const char *cookie, const char *ctype, const char *if_none_match,
                       const char *body, size_t body_len) {
    int in_pipe[2] = {-1, -1};
    int out_pipe[2] = {-1, -1};
    if (pipe(in_pipe) != 0 || pipe(out_pipe) != 0) {
        if (in_pipe[0] >= 0) { close(in_pipe[0]); close(in_pipe[1]); }
        g_fwww_metrics.errors_total++;
        build_simple_response(c, 500, "Internal Server Error", "text/plain", NULL, "Pipe error\n", 11, NULL);
        return;
    }

    pid_t pid = fork();
    if (pid < 0) {
        close(in_pipe[0]); close(in_pipe[1]);
        close(out_pipe[0]); close(out_pipe[1]);
        g_fwww_metrics.errors_total++;
        build_simple_response(c, 500, "Internal Server Error", "text/plain", NULL, "Fork error\n", 11, NULL);
        return;
    }

    if (pid == 0) {
        dup2(in_pipe[0], STDIN_FILENO);
        dup2(out_pipe[1], STDOUT_FILENO);
        close(in_pipe[0]); close(in_pipe[1]);
        close(out_pipe[0]); close(out_pipe[1]);

        char clen_s[32], m_req[32], m_err[32], m_304[32], m_byt[32], m_act[32];
        snprintf(clen_s, sizeof(clen_s), "%zu", body_len);
        snprintf(m_req, sizeof(m_req), "%llu", g_fwww_metrics.requests_total);
        snprintf(m_err, sizeof(m_err), "%llu", g_fwww_metrics.errors_total);
        snprintf(m_304, sizeof(m_304), "%llu", g_fwww_metrics.responses_304_total);
        snprintf(m_byt, sizeof(m_byt), "%llu", g_fwww_metrics.bytes_sent);
        snprintf(m_act, sizeof(m_act), "%llu", g_fwww_metrics.active_connections);

        setenv("REQUEST_METHOD", method, 1);
        setenv("PATH_INFO", path, 1);
        setenv("QUERY_STRING", query ? query : "", 1);
        setenv("CONTENT_LENGTH", clen_s, 1);
        setenv("REMOTE_ADDR", c->remote_ip, 1);
        setenv("HTTP_X_REQUEST_ID", c->req_id[0] ? c->req_id : "-", 1);
        if (ctype && ctype[0]) setenv("CONTENT_TYPE", ctype, 1);
        if (cookie && cookie[0]) setenv("HTTP_COOKIE", cookie, 1);
        else unsetenv("HTTP_COOKIE");
        if (if_none_match && if_none_match[0]) setenv("HTTP_IF_NONE_MATCH", if_none_match, 1);
        else unsetenv("HTTP_IF_NONE_MATCH");

        setenv("FWWW_METRIC_REQUESTS", m_req, 1);
        setenv("FWWW_METRIC_ERRORS", m_err, 1);
        setenv("FWWW_METRIC_304", m_304, 1);
        setenv("FWWW_METRIC_BYTES", m_byt, 1);
        setenv("FWWW_METRIC_ACTIVE", m_act, 1);

        char *const argv_exec[] = {(char *)cfg->cgi_bin, NULL};
        execv(cfg->cgi_bin, argv_exec);
        _exit(127);
    }

    close(in_pipe[0]);
    close(out_pipe[1]);

    size_t written = 0;
    while (written < body_len) {
        ssize_t w = write(in_pipe[1], body + written, body_len - written);
        if (w <= 0) break;
        written += (size_t)w;
    }
    close(in_pipe[1]);

    size_t cap = 65536, len = 0;
    char *out = malloc(cap);
    if (out) {
        for (;;) {
            if (len + 4096 > cap) {
                if (cap >= 4 * 1024 * 1024) break;
                cap *= 2;
                char *nb = realloc(out, cap);
                if (!nb) break;
                out = nb;
            }
            ssize_t r = read(out_pipe[0], out + len, cap - len - 1);
            if (r > 0) len += (size_t)r;
            else if (r == 0 || errno != EINTR) break;
        }
        out[len] = '\0';
    }
    close(out_pipe[0]);

    int status = 0;
    waitpid(pid, &status, 0);

    if (!out || len == 0) {
        free(out);
        g_fwww_metrics.errors_total++;
        build_simple_response(c, 502, "Bad Gateway", "text/plain", NULL, "CGI empty response\n", 19, NULL);
        return;
    }

    char *sep = strstr(out, "\n\n");
    size_t sep_len = 2;
    if (!sep) {
        sep = strstr(out, "\r\n\r\n");
        sep_len = 4;
    }
    if (!sep) {
        free(out);
        g_fwww_metrics.errors_total++;
        build_simple_response(c, 502, "Bad Gateway", "text/plain", NULL, "Invalid CGI headers\n", 20, NULL);
        return;
    }

    size_t cgi_hlen = (size_t)(sep - out);
    const char *cgi_body = sep + sep_len;
    size_t cgi_blen = len - (size_t)(cgi_body - out);

    int code = 200;
    char reason[64] = "OK";
    int has_req_id = 0;
    int is_sse = 0;
    char *extra = fwww_arena_alloc(&g_worker_arena, cgi_hlen + 256);
    if (!extra) {
        free(out);
        build_simple_response(c, 500, "Internal Server Error", "text/plain", NULL, "Arena OOM\n", 10, NULL);
        return;
    }
    size_t epos = 0;

    size_t pos = 0;
    while (pos < cgi_hlen) {
        const char *eol = memchr(out + pos, '\n', cgi_hlen - pos);
        size_t l = eol ? (size_t)(eol - (out + pos)) : (cgi_hlen - pos);
        if (l > 0 && out[pos + l - 1] == '\r') l--;
        if (l > 7 && strncasecmp(out + pos, "Status:", 7) == 0) {
            const char *v = out + pos + 7;
            while (*v == ' ' || *v == '\t') v++;
            code = atoi(v);
            const char *sp = strchr(v, ' ');
            if (sp && (size_t)(sp - (out + pos)) < l) {
                size_t rlen = l - (size_t)((sp + 1) - (out + pos));
                if (rlen >= sizeof(reason)) rlen = sizeof(reason) - 1;
                memcpy(reason, sp + 1, rlen);
                reason[rlen] = '\0';
            }
        } else if (l > 0) {
            if (l >= 13 && strncasecmp(out + pos, "X-Request-Id:", 13) == 0) {
                has_req_id = 1;
            }
            if (l >= 13 && strncasecmp(out + pos, "Content-Type:", 13) == 0) {
                if (memmem(out + pos, l, "text/event-stream", 17) != NULL) {
                    is_sse = 1;
                }
            }
            memcpy(extra + epos, out + pos, l);
            epos += l;
            extra[epos++] = '\r';
            extra[epos++] = '\n';
        }
        pos = eol ? (size_t)(eol - out) + 1 : cgi_hlen;
    }
    extra[epos] = '\0';

    if (code == 304) {
        g_fwww_metrics.responses_304_total++;
        cgi_blen = 0;
    } else if (code >= 500) {
        g_fwww_metrics.errors_total++;
    }
    if (is_sse) {
        c->is_sse = 1;
        c->keep_alive = 1;
    }

    char *http_head = fwww_arena_alloc(&g_worker_arena, epos + 512);
    if (!http_head) {
        free(out);
        return;
    }
    int n = 0;
    if (is_sse) {
        n = snprintf(http_head, epos + 512,
                     "HTTP/1.1 %d %s\r\n"
                     "%s%s%s"
                     "%s\r\n",
                     code, reason,
                     has_req_id ? "" : "X-Request-Id: ",
                     has_req_id ? "" : c->req_id,
                     has_req_id ? "" : "\r\n",
                     extra);
    } else {
        n = snprintf(http_head, epos + 512,
                     "HTTP/1.1 %d %s\r\n"
                     "Content-Length: %zu\r\n"
                     "Connection: %s\r\n"
                     "%s%s%s"
                     "%s\r\n",
                     code, reason, cgi_blen,
                     c->keep_alive ? "keep-alive" : "close",
                     has_req_id ? "" : "X-Request-Id: ",
                     has_req_id ? "" : c->req_id,
                     has_req_id ? "" : "\r\n",
                     extra);
    }
    if (n <= 0) {
        free(out);
        return;
    }
    queue_iov_response(c, http_head, (size_t)n, cgi_body, cgi_blen, out, 1);
}

static void flush_or_arm_write(int epfd, conn_t *c) {
    if (c->wiov_cnt <= 0) return;
    int wres = fwww_net_writev(c->fd, c->wiov, c->wiov_cnt, &c->wiov_idx, &c->wiov_off);
    if (wres < 0) {
        conn_close(epfd, c);
        return;
    }
    if (wres > 0) {
        conn_clear_write(c);
        if (!c->keep_alive) {
            conn_close(epfd, c);
        }
        return;
    }
    struct epoll_event ev = { .events = EPOLLIN | EPOLLOUT | EPOLLRDHUP, .data = { .ptr = c } };
    epoll_ctl(epfd, EPOLL_CTL_MOD, c->fd, &ev);
}

static int try_process_request(int epfd, conn_t *c, const fwww_net_config_t *cfg) {
    if (c->rlen == 0) return 0;
    char *hdr_end = NULL;
    for (size_t i = 0; i + 3 < c->rlen; i++) {
        if (c->rbuf[i] == '\r' && c->rbuf[i + 1] == '\n' &&
            c->rbuf[i + 2] == '\r' && c->rbuf[i + 3] == '\n') {
            hdr_end = c->rbuf + i;
            break;
        }
    }
    if (!hdr_end) {
        if (c->rlen > cfg->max_header_bytes) {
            c->keep_alive = 0;
            resolve_request_id(NULL, c->req_id, sizeof(c->req_id));
            build_simple_response(c, 431, "Request Header Fields Too Large", "text/plain", NULL, "Header too large\n", 17, NULL);
            flush_or_arm_write(epfd, c);
            return 1;
        }
        return 0;
    }

    size_t hlen = (size_t)(hdr_end - c->rbuf);
    if (hlen > cfg->max_header_bytes) {
        c->keep_alive = 0;
        resolve_request_id(NULL, c->req_id, sizeof(c->req_id));
        build_simple_response(c, 431, "Request Header Fields Too Large", "text/plain", NULL, "Header too large\n", 17, NULL);
        flush_or_arm_write(epfd, c);
        return 1;
    }

    fwww_slice_t s_clen = find_header_slice(c->rbuf, hlen, "Content-Length");
    size_t body_len = slice_to_size(s_clen);
    if (body_len > cfg->max_body_bytes) {
        c->keep_alive = 0;
        resolve_request_id(NULL, c->req_id, sizeof(c->req_id));
        build_simple_response(c, 413, "Payload Too Large", "text/plain", NULL, "Payload too large\n", 18, NULL);
        flush_or_arm_write(epfd, c);
        return 1;
    }

    size_t req_total = hlen + 4 + body_len;
    if (c->rlen < req_total) {
        return 0;
    }

    fwww_slice_t s_conn = find_header_slice(c->rbuf, hlen, "Connection");
    fwww_slice_t s_rid = find_header_slice(c->rbuf, hlen, "X-Request-Id");
    char rid_buf[128];
    slice_copy_clean(s_rid, rid_buf, sizeof(rid_buf));
    resolve_request_id(rid_buf, c->req_id, sizeof(c->req_id));

    /* Zero-copy request line slicing directly on c->rbuf */
    const char *eol = memchr(c->rbuf, '\n', hlen);
    size_t rline_len = eol ? (size_t)(eol - c->rbuf) : hlen;
    if (rline_len > 0 && c->rbuf[rline_len - 1] == '\r') rline_len--;

    const char *sp1 = memchr(c->rbuf, ' ', rline_len);
    if (!sp1 || sp1 == c->rbuf) {
        c->keep_alive = 0;
        build_simple_response(c, 400, "Bad Request", "text/plain", NULL, "Bad Request\n", 12, NULL);
        flush_or_arm_write(epfd, c);
        return 1;
    }
    fwww_slice_t s_method = {c->rbuf, (size_t)(sp1 - c->rbuf)};
    const char *uri_start = sp1 + 1;
    while (uri_start < c->rbuf + rline_len && *uri_start == ' ') uri_start++;
    size_t rem_line = (size_t)((c->rbuf + rline_len) - uri_start);
    const char *sp2 = memchr(uri_start, ' ', rem_line);
    fwww_slice_t s_target = {uri_start, sp2 ? (size_t)(sp2 - uri_start) : rem_line};
    fwww_slice_t s_proto = {NULL, 0};
    if (sp2) {
        const char *pstart = sp2 + 1;
        while (pstart < c->rbuf + rline_len && *pstart == ' ') pstart++;
        s_proto.ptr = pstart;
        s_proto.len = (size_t)((c->rbuf + rline_len) - pstart);
    }
    if (s_target.len == 0) {
        c->keep_alive = 0;
        build_simple_response(c, 400, "Bad Request", "text/plain", NULL, "Bad Request\n", 12, NULL);
        flush_or_arm_write(epfd, c);
        return 1;
    }

    c->keep_alive = slice_eq_ci(s_proto, "HTTP/1.1");
    if (slice_eq_ci(s_conn, "close")) c->keep_alive = 0;
    else if (slice_eq_ci(s_conn, "keep-alive")) c->keep_alive = 1;

    const char *qmark = memchr(s_target.ptr, '?', s_target.len);
    size_t path_len = qmark ? (size_t)(qmark - s_target.ptr) : s_target.len;
    fwww_slice_t s_path = {s_target.ptr, path_len};
    fwww_slice_t s_query = {qmark ? qmark + 1 : "", qmark ? (s_target.len - path_len - 1) : 0};

    fwww_slice_t s_inm = find_header_slice(c->rbuf, hlen, "If-None-Match");
    char inm_buf[128];
    slice_copy_clean(s_inm, inm_buf, sizeof(inm_buf));

    g_fwww_metrics.requests_total++;
    if (s_method.len == 3 && memcmp(s_method.ptr, "GET", 3) == 0 &&
        s_path.len >= 8 && memcmp(s_path.ptr, "/public/", 8) == 0) {
        char path_buf[1024];
        slice_copy_clean(s_path, path_buf, sizeof(path_buf));
        handle_static(c, path_buf, inm_buf);
    } else {
        char method[16], path_buf[1024], query_buf[1024], ck_buf[1024], ct_buf[128];
        slice_copy_clean(s_method, method, sizeof(method));
        slice_copy_clean(s_path, path_buf, sizeof(path_buf));
        slice_copy_clean(s_query, query_buf, sizeof(query_buf));
        find_header_value(c->rbuf, hlen, "Cookie", ck_buf, sizeof(ck_buf));
        find_header_value(c->rbuf, hlen, "Content-Type", ct_buf, sizeof(ct_buf));
        handle_cgi(c, cfg, method, path_buf, query_buf, ck_buf, ct_buf, inm_buf,
                   c->rbuf + hlen + 4, body_len);
    }

    size_t rem = c->rlen - req_total;
    if (rem > 0) memmove(c->rbuf, c->rbuf + req_total, rem);
    c->rlen = rem;

    flush_or_arm_write(epfd, c);
    return 1;
}

static int g_db_evfd_sentinel = 0;

static int run_worker(const fwww_net_config_t *cfg) {
    size_t acap = cfg->arena_bytes > 0 ? cfg->arena_bytes : 131072;
    if (fwww_arena_init(&g_worker_arena, acap) != 0) {
        return -1;
    }
    g_arena_in_flight = 0;

    const char *drv = getenv("DB_DRIVER");
    const char *tgt = getenv("DB_TARGET");
    if (drv && (strcmp(drv, "postgres") == 0 || strcmp(drv, "mysql") == 0) && tgt && tgt[0]) {
        fwww_db_pool_init(drv, tgt, cfg->db_pool_threads > 0 ? cfg->db_pool_threads : 4);
    }

    int lfd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if (lfd < 0) {
        fwww_db_pool_shutdown();
        fwww_arena_free(&g_worker_arena);
        return -1;
    }

    int opt = 1;
    setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));
    setsockopt(lfd, SOL_SOCKET, SO_REUSEPORT, &opt, sizeof(opt));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons((uint16_t)cfg->port);

    if (bind(lfd, (struct sockaddr *)&addr, sizeof(addr)) != 0 ||
        listen(lfd, 1024) != 0) {
        close(lfd);
        fwww_db_pool_shutdown();
        fwww_arena_free(&g_worker_arena);
        return -1;
    }

    int epfd = epoll_create1(EPOLL_CLOEXEC);
    if (epfd < 0) {
        close(lfd);
        fwww_db_pool_shutdown();
        fwww_arena_free(&g_worker_arena);
        return -1;
    }

    struct epoll_event lev = { .events = EPOLLIN, .data = { .ptr = NULL } };
    epoll_ctl(epfd, EPOLL_CTL_ADD, lfd, &lev);

    int db_evfd = fwww_db_pool_eventfd();
    if (db_evfd >= 0) {
        struct epoll_event dev = { .events = EPOLLIN, .data = { .ptr = &g_db_evfd_sentinel } };
        epoll_ctl(epfd, EPOLL_CTL_ADD, db_evfd, &dev);
    }

    struct epoll_event events[FWWW_MAX_EVENTS];
    while (g_running) {
        int nfds = epoll_wait(epfd, events, FWWW_MAX_EVENTS, 1000);
        if (nfds < 0 && errno == EINTR) continue;
        if (nfds < 0) break;

        time_t now = time(NULL);
        for (int i = 0; i < nfds; i++) {
            if (events[i].data.ptr == &g_db_evfd_sentinel) {
                fwww_db_pool_drain_completions();
                continue;
            }
            if (events[i].data.ptr == NULL) {
                for (;;) {
                    struct sockaddr_in caddr;
                    socklen_t clen = sizeof(caddr);
                    int cfd = accept4(lfd, (struct sockaddr *)&caddr, &clen,
                                      SOCK_NONBLOCK | SOCK_CLOEXEC);
                    if (cfd < 0) break;
                    int nodelay = 1;
                    setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &nodelay, sizeof(nodelay));
                    char ip[64] = "127.0.0.1";
                    inet_ntop(AF_INET, &caddr.sin_addr, ip, sizeof(ip));
                    conn_t *c = conn_alloc(cfd, ip);
                    if (!c) { close(cfd); continue; }
                    struct epoll_event cev = { .events = EPOLLIN | EPOLLRDHUP, .data = { .ptr = c } };
                    if (epoll_ctl(epfd, EPOLL_CTL_ADD, cfd, &cev) != 0) {
                        conn_close(epfd, c);
                    }
                }
                continue;
            }

            conn_t *c = (conn_t *)events[i].data.ptr;
            if (!c->in_use) continue;
            c->last_active = now;

            if (events[i].events & (EPOLLERR | EPOLLHUP | EPOLLRDHUP)) {
                conn_close(epfd, c);
                continue;
            }

            if (events[i].events & EPOLLIN) {
                for (;;) {
                    if (c->rlen + 4096 > c->rcap) {
                        size_t ncap = c->rcap == 0 ? 8192 : c->rcap * 2;
                        if (ncap > cfg->max_header_bytes + cfg->max_body_bytes + 4096) break;
                        char *nb = realloc(c->rbuf, ncap);
                        if (!nb) break;
                        c->rbuf = nb;
                        c->rcap = ncap;
                    }
                    ssize_t r = read(c->fd, c->rbuf + c->rlen, c->rcap - c->rlen);
                    if (r > 0) {
                        c->rlen += (size_t)r;
                    } else if (r == 0) {
                        if (c->rlen == 0 && c->wiov_cnt == 0) conn_close(epfd, c);
                        break;
                    } else {
                        if (errno != EAGAIN && errno != EWOULDBLOCK) conn_close(epfd, c);
                        break;
                    }
                }
                if (c->in_use && c->wiov_cnt == 0) {
                    try_process_request(epfd, c, cfg);
                }
            }

            if (c->in_use && (events[i].events & EPOLLOUT) && c->wiov_cnt > 0) {
                int wres = fwww_net_writev(c->fd, c->wiov, c->wiov_cnt, &c->wiov_idx, &c->wiov_off);
                if (wres < 0) {
                    conn_close(epfd, c);
                } else if (wres > 0) {
                    conn_clear_write(c);
                    if (!c->keep_alive) {
                        conn_close(epfd, c);
                    } else {
                        struct epoll_event ev = { .events = EPOLLIN | EPOLLRDHUP, .data = { .ptr = c } };
                        epoll_ctl(epfd, EPOLL_CTL_MOD, c->fd, &ev);
                        if (c->rlen > 0) try_process_request(epfd, c, cfg);
                    }
                }
            }
        }

        for (int k = 0; k < FWWW_MAX_CONNS; k++) {
            if (g_conns[k].in_use && !g_conns[k].is_sse &&
                (now - g_conns[k].last_active) > cfg->idle_timeout_sec) {
                conn_close(epfd, &g_conns[k]);
            }
        }
    }

    for (int k = 0; k < FWWW_MAX_CONNS; k++) {
        if (g_conns[k].in_use) conn_close(epfd, &g_conns[k]);
    }
    close(epfd);
    close(lfd);
    fwww_db_pool_shutdown();
    fwww_arena_free(&g_worker_arena);
    return 0;
}

int fwww_net_serve(const fwww_net_config_t *cfg) {
    if (!cfg || cfg->port <= 0 || !cfg->cgi_bin) return -1;

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    signal(SIGPIPE, SIG_IGN);

    int workers = cfg->worker_count > 1 ? cfg->worker_count : 1;
    if (workers == 1) {
        return run_worker(cfg);
    }

    pid_t *pids = calloc((size_t)workers, sizeof(pid_t));
    if (!pids) return -1;

    for (int i = 0; i < workers; i++) {
        pid_t p = fork();
        if (p == 0) {
            free(pids);
            _exit(run_worker(cfg) == 0 ? 0 : 1);
        }
        pids[i] = p;
    }

    while (g_running) {
        pause();
    }
    for (int i = 0; i < workers; i++) {
        if (pids[i] > 0) kill(pids[i], SIGTERM);
    }
    for (int i = 0; i < workers; i++) {
        if (pids[i] > 0) waitpid(pids[i], NULL, 0);
    }
    free(pids);
    return 0;
}

#ifdef FWWW_NET_MAIN
static int read_env_int(const char *k, int defv) {
    const char *v = getenv(k);
    if (!v || !v[0]) return defv;
    int n = atoi(v);
    return n > 0 ? n : defv;
}

int main(int argc, char **argv) {
    int port = (argc >= 2 && atoi(argv[1]) > 0) ? atoi(argv[1]) : read_env_int("HTTP_PORT", 8080);
    int workers = (argc >= 3 && atoi(argv[2]) > 0) ? atoi(argv[2]) : read_env_int("WORKER_COUNT", 2);
    const char *cgi_bin = (argc >= 4 && argv[3][0]) ? argv[3] : "./app.cgi";
    fwww_net_config_t cfg = {
        .port = port,
        .worker_count = workers,
        .idle_timeout_sec = read_env_int("HTTP_IDLE_TIMEOUT", 15),
        .max_header_bytes = 16384,
        .max_body_bytes = (size_t)read_env_int("UPLOAD_MAX_BYTES", 1048576),
        .arena_bytes = (size_t)read_env_int("ARENA_BYTES", 131072),
        .db_pool_threads = read_env_int("DB_POOL_THREADS", 4),
        .cgi_bin = cgi_bin,
    };
    fprintf(stderr, "[OK]  fwww_httpd epoll listening on http://127.0.0.1:%d (workers=%d)\n",
            cfg.port, cfg.worker_count);
    return fwww_net_serve(&cfg) == 0 ? 0 : 1;
}
#endif
