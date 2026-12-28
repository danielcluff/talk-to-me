/*
 * Thin C bridge for the Blood UI app: the wake pipe used by the UI poll loop
 * and HostBridge, plus a hard exit that skips GPU static destructors.
 * All app/core state, API calls and events live in Blood.
 */
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

static pthread_once_t g_wake_once = PTHREAD_ONCE_INIT;
static int32_t g_wake_r = -1;
static int32_t g_wake_w = -1;

static void btm_wake_make(void) {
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

int32_t btm_wake_fd(void) {
    pthread_once(&g_wake_once, btm_wake_make);
    return g_wake_r;
}

void btm_wake_notify(void) {
    pthread_once(&g_wake_once, btm_wake_make);
    int fd = g_wake_w;
    if (fd >= 0) {
        char b = 1;
        ssize_t ignored = write(fd, &b, 1);
        (void)ignored;
    }
}

void btm_wake_drain(void) {
    pthread_once(&g_wake_once, btm_wake_make);
    int fd = g_wake_r;
    if (fd < 0) return;
    char buf[128];
    while (read(fd, buf, sizeof(buf)) > 0) {}
}

void btm_exit(void) {
    fflush(NULL);
    _exit(0);
}
