/*
 * Thin C bridge between the Blood UI app and libtalk (`include/talk.h`).
 *
 * Everything about the app is Blood; this file only handles the C ABI:
 *   - installing the background event callback from talk_start and exposing
 *     received JSON events through a bounded poll queue,
 *   - boxing the `talk_call` request/response strings so Blood can use slices,
 *   - leaving the process without running ggml's static destructors.
 */
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "talk.h"

typedef struct BtmEvent {
    char *json;
    struct BtmEvent *next;
} BtmEvent;

static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;
static BtmEvent *g_head = NULL;
static BtmEvent *g_tail = NULL;
static uint64_t g_count = 0;
static int32_t g_started = 0;
static int32_t g_wake_r = -1;
static int32_t g_wake_w = -1;
void btm_wake_notify(void);

#define BTM_MAX_QUEUED_EVENTS 1024u
#define BTM_EVENT_BUF 4096u

static void btm_on_event(void *user, const char *json) {
    (void)user;
    if (!json) return;
    BtmEvent *e = (BtmEvent *)malloc(sizeof(BtmEvent));
    if (!e) return;
    e->json = strdup(json);
    e->next = NULL;
    if (!e->json) {
        free(e);
        return;
    }
    pthread_mutex_lock(&g_mu);
    if (g_tail) g_tail->next = e;
    else g_head = e;
    g_tail = e;
    g_count++;
    while (g_count > BTM_MAX_QUEUED_EVENTS && g_head) {
        BtmEvent *old = g_head;
        g_head = old->next;
        if (!g_head) g_tail = NULL;
        free(old->json);
        free(old);
        g_count--;
    }
    pthread_mutex_unlock(&g_mu);
    btm_wake_notify();
}

int32_t btm_wake_fd(void) { return g_wake_r; }

/* Wake the UI's blocking poll whenever background core or platform events arrive. */
void btm_wake_notify(void) {
    int fd = g_wake_w;
    if (fd >= 0) {
        char b = 1;
        ssize_t ignored = write(fd, &b, 1);
        (void)ignored;
    }
}

void btm_wake_drain(void) {
    int fd = g_wake_r;
    if (fd < 0) return;
    char buf[128];
    while (read(fd, buf, sizeof(buf)) > 0) {}
}

static char *btm_zdup(const char *s, size_t n) {
    char *out = (char *)malloc(n + 1);
    if (!out) return NULL;
    if (n && s) memcpy(out, s, n);
    out[n] = '\0';
    return out;
}

int32_t btm_start(const char *home, size_t home_len, char *err, size_t err_cap) {
    if (err && err_cap) err[0] = '\0';
    if (g_started) {
        if (err && err_cap) snprintf(err, err_cap, "already started");
        return TALK_ERR_STARTED;
    }
    char *h = NULL;
    if (home && home_len) {
        h = btm_zdup(home, home_len);
        if (!h) {
            if (err && err_cap) snprintf(err, err_cap, "out of memory");
            return TALK_ERR_INTERNAL;
        }
    }
    if (g_wake_r < 0) {
        int fds[2] = { -1, -1 };
        if (pipe(fds) == 0) {
            fcntl(fds[0], F_SETFD, FD_CLOEXEC);
            fcntl(fds[1], F_SETFD, FD_CLOEXEC);
            fcntl(fds[0], F_SETFL, O_NONBLOCK);
            fcntl(fds[1], F_SETFL, O_NONBLOCK);
            g_wake_r = fds[0];
            g_wake_w = fds[1];
        }
    }
    int32_t rc = talk_start(h, btm_on_event, NULL);
    free(h);
    if (rc == TALK_OK) {
        g_started = 1;
    } else if (err && err_cap) {
        if (rc == TALK_ERR_PORT) snprintf(err, err_cap, "another process holds the Talk to Me port");
        else if (rc == TALK_ERR_SETUP) snprintf(err, err_cap, "could not load Talk to Me settings");
        else snprintf(err, err_cap, "Talk to Me could not start (error %d)", rc);
    }
    return rc;
}

/* Copy the oldest queued core event JSON into out. Returns bytes written, 0 when empty. */
uint64_t btm_poll_event(char *out, size_t out_cap) {
    BtmEvent *e = NULL;
    pthread_mutex_lock(&g_mu);
    if (g_head) {
        e = g_head;
        g_head = e->next;
        if (!g_head) g_tail = NULL;
        g_count--;
    }
    pthread_mutex_unlock(&g_mu);
    if (!e) return 0;
    size_t n = strlen(e->json);
    size_t w = n < out_cap ? n : out_cap;
    if (out && out_cap) {
        if (w) memcpy(out, e->json, w);
        if (w < out_cap) out[w] = '\0';
    }
    free(e->json);
    free(e);
    return (uint64_t)w;
}

/*
 * In-process API call.
 * Returns packed `(status << 32) | response_length`. The response bytes are copied
 * into `out` (truncated to out_cap); a length larger than out_cap signals truncation.
 */
uint64_t btm_call(const char *method, size_t method_len,
                  const char *path, size_t path_len,
                  const char *body, size_t body_len,
                  char *out, size_t out_cap) {
    char *m = btm_zdup(method, method_len);
    char *p = btm_zdup(path, path_len);
    char *b = (body && body_len) ? btm_zdup(body, body_len) : NULL;
    if (!m || !p || ((body && body_len) && !b)) {
        free(m);
        free(p);
        free(b);
        return ((uint64_t)500u << 32);
    }
    int32_t status = 500;
    char *resp = talk_call(m, p, b, &status);
    free(m);
    free(p);
    free(b);
    size_t n = resp ? strlen(resp) : 0;
    if (resp && out && out_cap) {
        size_t w = n < out_cap ? n : out_cap;
        if (w) memcpy(out, resp, w);
        if (w < out_cap) out[w] = '\0';
    }
    if (resp) talk_free(resp);
    return ((uint64_t)(uint32_t)status << 32) | (uint64_t)(uint32_t)n;
}

void btm_exit(void) {
    talk_prepare_exit();
    fflush(NULL);
    _exit(0);
}
