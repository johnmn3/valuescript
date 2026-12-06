/*
 * vsbridge.h — the TeaVM sister's side of the vs.host bridge on wasi (valuescript src/engine/sister-c; the wire is
 * src/vs/host.vs's). A frame leaves on fd 1 in one write, so the host cuts it whole (aot/vs-bridge.h serves it inside
 * the fd_write); answers come back on fd 0 as JSON lines. vs_bridge_poll waits on fd 0 with the queue's next timer as
 * its timeout — poll() is wasi's poll_oneoff, the call the native host runs its socket loop in (vs-bridge-net.h).
 */
#ifndef VS_BRIDGE_H
#define VS_BRIDGE_H
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static inline int32_t vs_bridge_send(void *buf, int32_t len) {
  fflush(stdout);
  const char *p = (const char *) buf;
  while (len > 0) {
    ssize_t n = write(1, p, (size_t) len);
    if (n <= 0) return -1;
    p += n;
    len -= (int32_t) n;
  }
  return 0;
}

/* 1 when fd 0 has bytes (or is at its end), 0 when timeout_ms passed first; timeout_ms < 0: no timeout */
static inline int32_t vs_bridge_poll(int64_t timeout_ms) {
  struct pollfd p = {0, POLLIN, 0};
  int t = timeout_ms < 0 ? -1 : timeout_ms > 2000000000 ? 2000000000 : (int) timeout_ms;
  int r = poll(&p, 1, t);
  return r > 0 && (p.revents & (POLLIN | POLLHUP | POLLERR)) ? 1 : 0;
}

/* the bytes fd 0 has, up to max: their count, 0 at its end, -1 on an error */
static inline int32_t vs_bridge_read(void *buf, int32_t max) {
  ssize_t n = read(0, buf, (size_t) max);
  return n < 0 ? -1 : (int32_t) n;
}
/* System.getenv on the sister (TSystem): the value of name into buf (up to max), its full length; -1 when unset */
static inline int32_t vs_env_get(void *name, void *buf, int32_t max) {
  const char *v = getenv((const char *) name);
  if (!v) return -1;
  size_t n = strlen(v);
  memcpy(buf, v, n < (size_t) max ? n : (size_t) max);
  return (int32_t) n;
}

/* System.getenv(): environ[i] ("K=V") into buf (up to max), its full length; -1 past the end */
extern char **environ;
static inline int32_t vs_env_at(int32_t i, void *buf, int32_t max) {
  for (int32_t k = 0; k < i; k++) if (!environ || !environ[k]) return -1;
  if (!environ || !environ[i]) return -1;
  size_t n = strlen(environ[i]);
  memcpy(buf, environ[i], n < (size_t) max ? n : (size_t) max);
  return (int32_t) n;
}

/* System.exit / Runtime.exit on the sister: flush, then end the process with status */
static inline void vs_exit(int32_t status) {
  fflush(stdout);
  fflush(stderr);
  exit(status);
}
#endif
