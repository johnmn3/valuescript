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
#endif
