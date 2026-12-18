/* runtime/fwww_db_pool.inc - Shared Non-Blocking DB Worker Pool with eventfd */
#include <pthread.h>
#include <stdint.h>
#include <sys/eventfd.h>
#include <unistd.h>

typedef struct fwww_db_job {
    char *sql;
    char **params;
    int count;
    fwww_db_cb_t cb;
    void *user_data;
    int status;
    char *result;
    size_t result_len;
    struct fwww_db_job *next;
} fwww_db_job_t;

static struct {
    pthread_t *threads;
    int num_threads;
    int evfd;
    int stop;
    char dsn[1024];
    pthread_mutex_t mu;
    pthread_cond_t cv;
    fwww_db_job_t *q_head;
    fwww_db_job_t *q_tail;
    fwww_db_job_t *done_head;
    fwww_db_job_t *done_tail;
} g_pool = {
    .threads = NULL,
    .num_threads = 0,
    .evfd = -1,
    .stop = 0,
    .mu = PTHREAD_MUTEX_INITIALIZER,
    .cv = PTHREAD_COND_INITIALIZER,
};

static void *pool_worker_open(const char *dsn);
static int pool_worker_query(void *conn, const char *sql, const char **params,
                             int count, char *out_buf, size_t out_cap);
static void pool_worker_close(void *conn);

static void pool_free_job(fwww_db_job_t *j) {
    if (!j) return;
    free(j->sql);
    if (j->params) {
        for (int i = 0; i < j->count; i++) free(j->params[i]);
        free(j->params);
    }
    free(j->result);
    free(j);
}

static void *pool_worker_main(void *arg) {
    (void)arg;
    void *conn = pool_worker_open(g_pool.dsn);
    for (;;) {
        pthread_mutex_lock(&g_pool.mu);
        while (!g_pool.stop && !g_pool.q_head) {
            pthread_cond_wait(&g_pool.cv, &g_pool.mu);
        }
        if (g_pool.stop && !g_pool.q_head) {
            pthread_mutex_unlock(&g_pool.mu);
            break;
        }
        fwww_db_job_t *job = g_pool.q_head;
        g_pool.q_head = job->next;
        if (!g_pool.q_head) g_pool.q_tail = NULL;
        job->next = NULL;
        pthread_mutex_unlock(&g_pool.mu);

        if (!conn) {
            conn = pool_worker_open(g_pool.dsn);
        }
        if (conn) {
            char *buf = malloc(262144);
            if (buf) {
                int n = pool_worker_query(conn, job->sql,
                                          (const char **)job->params,
                                          job->count, buf, 262144);
                if (n >= 0) {
                    job->status = 0;
                    job->result = buf;
                    job->result_len = (size_t)n;
                } else {
                    job->status = -1;
                    free(buf);
                }
            } else {
                job->status = -1;
            }
        } else {
            job->status = -1;
        }

        pthread_mutex_lock(&g_pool.mu);
        if (g_pool.done_tail) g_pool.done_tail->next = job;
        else g_pool.done_head = job;
        g_pool.done_tail = job;
        pthread_mutex_unlock(&g_pool.mu);

        uint64_t one = 1;
        ssize_t wr = write(g_pool.evfd, &one, sizeof(one));
        (void)wr;
    }
    if (conn) pool_worker_close(conn);
    return NULL;
}

int fwww_db_pool_init(const char *driver, const char *dsn_or_path, int num_threads) {
    (void)driver;
    if (!dsn_or_path || g_pool.threads) return -1;
    if (num_threads <= 0) num_threads = 4;
    if (num_threads > 32) num_threads = 32;

    g_pool.evfd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    if (g_pool.evfd < 0) return -1;

    snprintf(g_pool.dsn, sizeof(g_pool.dsn), "%s", dsn_or_path);
    g_pool.stop = 0;
    g_pool.threads = calloc((size_t)num_threads, sizeof(pthread_t));
    if (!g_pool.threads) {
        close(g_pool.evfd);
        g_pool.evfd = -1;
        return -1;
    }
    g_pool.num_threads = num_threads;
    for (int i = 0; i < num_threads; i++) {
        if (pthread_create(&g_pool.threads[i], NULL, pool_worker_main, NULL) != 0) {
            g_pool.num_threads = i;
            fwww_db_pool_shutdown();
            return -1;
        }
    }
    return 0;
}

int fwww_db_pool_eventfd(void) {
    return g_pool.evfd;
}

int fwww_db_submit_query(const char *sql, const char **params, int count,
                         fwww_db_cb_t cb, void *user_data) {
    if (!g_pool.threads || !sql || !cb) return -1;
    fwww_db_job_t *job = calloc(1, sizeof(fwww_db_job_t));
    if (!job) return -1;
    job->sql = strdup(sql);
    job->count = count;
    job->cb = cb;
    job->user_data = user_data;
    if (count > 0 && params) {
        job->params = calloc((size_t)count, sizeof(char *));
        if (!job->params) { pool_free_job(job); return -1; }
        for (int i = 0; i < count; i++) {
            job->params[i] = strdup(params[i] ? params[i] : "");
            if (!job->params[i]) { pool_free_job(job); return -1; }
        }
    }
    pthread_mutex_lock(&g_pool.mu);
    if (g_pool.q_tail) g_pool.q_tail->next = job;
    else g_pool.q_head = job;
    g_pool.q_tail = job;
    pthread_cond_signal(&g_pool.cv);
    pthread_mutex_unlock(&g_pool.mu);
    return 0;
}

void fwww_db_pool_drain_completions(void) {
    if (g_pool.evfd < 0) return;
    uint64_t val = 0;
    while (read(g_pool.evfd, &val, sizeof(val)) > 0) {
    }
    pthread_mutex_lock(&g_pool.mu);
    fwww_db_job_t *cur = g_pool.done_head;
    g_pool.done_head = NULL;
    g_pool.done_tail = NULL;
    pthread_mutex_unlock(&g_pool.mu);

    while (cur) {
        fwww_db_job_t *next = cur->next;
        if (cur->cb) {
            cur->cb(cur->status, cur->result ? cur->result : "", cur->result_len, cur->user_data);
        }
        pool_free_job(cur);
        cur = next;
    }
}

void fwww_db_pool_shutdown(void) {
    if (g_pool.threads) {
        pthread_mutex_lock(&g_pool.mu);
        g_pool.stop = 1;
        pthread_cond_broadcast(&g_pool.cv);
        pthread_mutex_unlock(&g_pool.mu);

        for (int i = 0; i < g_pool.num_threads; i++) {
            pthread_join(g_pool.threads[i], NULL);
        }
        free(g_pool.threads);
        g_pool.threads = NULL;
        g_pool.num_threads = 0;
    }
    fwww_db_pool_drain_completions();
    while (g_pool.q_head) {
        fwww_db_job_t *next = g_pool.q_head->next;
        pool_free_job(g_pool.q_head);
        g_pool.q_head = next;
    }
    g_pool.q_tail = NULL;
    if (g_pool.evfd >= 0) {
        close(g_pool.evfd);
        g_pool.evfd = -1;
    }
    fwww_db_close();
}
