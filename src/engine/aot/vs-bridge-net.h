/*
 * vs-bridge-net.h — the bridge's net, fetch and timer families on the native host (included by vs-bridge.h), the ones
 * the Python host served (vs/term/hosts/wasmtime/vs-term --bridge; its drivers vs/test-hosts/wasmtime/). Each op is one
 * platform call and its answer the call's result; what a request MEANS — a protocol on a socket, an HTTP request a
 * server took — is the program's (vs.host, vs.http.*).
 *
 *   [rid "net" "listen" host port]       a listening TCP socket: {"h" handle, "port" p} (port 0: any)
 *   [rid "net" "accept" h]               the next connection listener h takes: its handle
 *   [rid "net" "connect" host port]      a connection (resolved and made on a worker thread, 30 s): its handle
 *   [rid "net" "read" h max enc]         up to max bytes, when some arrive: {"data" s, "eof" false} — s base64 text
 *                                        ("b64") or UTF-8 text (invalid bytes as U+FFFD) — or {"data" "", "eof" true}
 *   [rid "net" "write" h data enc]       data (base64 text for "b64", else text) written in full: the byte count
 *   [rid "net" "close" h]                closes it; what waited on it is answered "closed"; true
 *   [rid "fetch" "get" url method headers body enc cf benc]
 *                                        one HTTP request on a worker thread: {"status" n, "headers" {name value} (names
 *                                        lower case; a repeated name its last value), "body" s} (base64 for enc "b64");
 *                                        a 4xx or 5xx is an answer, no response an error; cf (Cloudflare's option) is
 *                                        ignored; benc "b64": body is base64 text of the bytes to send. BYTES (vs.host
 *                                        THE WIRE): enc "bytes" answers "body" null with the body's bytes as the
 *                                        answer's tail ("bytes": n, the n raw bytes after its line); benc "bytes": the
 *                                        body is the frame's tail (`#n` frame, its op's last argument — tail below)
 *   [rid "timer" "wait" ms]              true after ms milliseconds
 *   [rid "timer" "count"]                how many waits this host has answered
 * THE MECHANISM of fetch: libcurl (libcurl.so.4, opened with dlopen on the first fetch — HTTP and HTTPS, redirects
 * followed, the proxy variables libcurl reads), the platform's HTTP client as urllib was the Python host's. A host
 * without it answers each fetch with an error naming it.
 *
 * The ops never block the guest: an op is queued when its frame is cut, and the guest's next wait on fd 0 (fd_read, or
 * poll_oneoff on fd 0) runs the loop below — every socket with work in one poll, the timers' deadlines, a wake pipe
 * the worker threads post to — until an answer is queued. With no op outstanding fd 0 is the real stdin, as for proc.
 */
#include <netdb.h>
#include <poll.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <strings.h>

static double mono_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }

/* ---- answers by request id (-1: fire and forget) ---- */
static void ans_rid(long rid, const char *value_json) {
  if (rid < 0) return;
  sb_s(&ANS, "{\"t\":\"ans\",\"r\":");
  sb_num(&ANS, rid);
  sb_s(&ANS, ",\"v\":");
  sb_s(&ANS, value_json);
  sb_s(&ANS, "}\n");
}
static void ans_rid_error(long rid, const char *why) {
  if (rid < 0) { fprintf(stderr, "vs-load: host op failed: %s\n", why); return; }
  sb_s(&ANS, "{\"t\":\"ans\",\"r\":");
  sb_num(&ANS, rid);
  sb_s(&ANS, ",\"error\":");
  sb_jstr(&ANS, why, strlen(why));
  sb_s(&ANS, "}\n");
}
/* an answer with a TAIL (vs.host THE WIRE, BYTES CROSS AS BYTES): its line says "bytes": n, the n raw bytes follow it */
static void ans_rid_tail(long rid, const char *value_json, const char *tail, size_t n) {
  if (rid < 0) return;
  sb_s(&ANS, "{\"t\":\"ans\",\"r\":");
  sb_num(&ANS, rid);
  sb_s(&ANS, ",\"v\":");
  sb_s(&ANS, value_json);
  sb_s(&ANS, ",\"bytes\":");
  sb_num(&ANS, (long long) n);
  sb_s(&ANS, "}\n");
  sb_put(&ANS, tail ? tail : "", n);
}
static long rid_of(jv *rid) { return rid && rid->t == J_NUM ? (long) rid->num : -1; }

/* ---- bytes as the wire carries them ---- */
static const char B64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static void sb_b64(sbuf *b, const unsigned char *s, size_t n) {
  sb_c(b, '"');
  for (size_t i = 0; i < n; i += 3) {
    unsigned v = (unsigned) s[i] << 16 | (i + 1 < n ? (unsigned) s[i + 1] << 8 : 0) | (i + 2 < n ? s[i + 2] : 0);
    char q[4] = {B64[v >> 18 & 63], B64[v >> 12 & 63], i + 1 < n ? B64[v >> 6 & 63] : '=', i + 2 < n ? B64[v & 63] : '='};
    sb_put(b, q, 4);
  }
  sb_c(b, '"');
}
static int b64_val(int c) {
  return c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52
       : c == '+' || c == '-' ? 62 : c == '/' || c == '_' ? 63 : -1;
}
/* base64 text -> bytes (padding and whitespace skipped); 0 on a byte that is not base64 */
static int b64_decode(const char *s, size_t n, sbuf *out) {
  unsigned v = 0;
  int bits = 0;
  for (size_t i = 0; i < n; i++) {
    int c = (unsigned char) s[i];
    if (c == '=' || c == '\n' || c == '\r' || c == ' ' || c == '\t') continue;
    int d = b64_val(c);
    if (d < 0) return 0;
    v = v << 6 | (unsigned) d;
    bits += 6;
    if (bits >= 8) { bits -= 8; sb_c(out, (char) (v >> bits & 0xff)); }
  }
  if (!out->p) sb_put(out, "", 0);
  return 1;
}
/* a JSON string of bytes read as UTF-8, each maximal invalid subpart one U+FFFD (Python's "replace") */
static void sb_jstr_utf8(sbuf *b, const unsigned char *s, size_t n) {
  sbuf t = {0};
  for (size_t i = 0; i < n;) {
    unsigned c = s[i];
    if (c < 0x80) { sb_c(&t, (char) c); i++; continue; }
    int need;
    unsigned lo = 0x80, hi = 0xbf;
    if (c >= 0xc2 && c <= 0xdf) need = 1;
    else if (c == 0xe0) { need = 2; lo = 0xa0; }
    else if ((c >= 0xe1 && c <= 0xec) || c == 0xee || c == 0xef) need = 2;
    else if (c == 0xed) { need = 2; hi = 0x9f; }
    else if (c == 0xf0) { need = 3; lo = 0x90; }
    else if (c >= 0xf1 && c <= 0xf3) need = 3;
    else if (c == 0xf4) { need = 3; hi = 0x8f; }
    else { sb_s(&t, "\xef\xbf\xbd"); i++; continue; }
    size_t j = i + 1;
    int ok = 1;
    for (int k = 0; k < need; k++, j++) {
      unsigned l = k ? 0x80 : lo, h = k ? 0xbf : hi;
      if (j >= n || s[j] < l || s[j] > h) { ok = 0; break; }
    }
    if (ok) { sb_put(&t, s + i, j - i); i = j; }
    else { sb_s(&t, "\xef\xbf\xbd"); i = j; }
  }
  sb_jstr(b, t.p ? t.p : "", t.n);
  free(t.p);
}

/* ---- the worker threads' answers: posted under a lock, the loop woken through a pipe ---- */
typedef struct posted { long rid; int fd, event; char *value, *error; sbuf tail; int has_tail; struct posted *next; } posted;
static pthread_mutex_t POST_MU = PTHREAD_MUTEX_INITIALIZER;
static posted *POST_HEAD, *POST_TAIL;
static int WAKE[2] = {-1, -1};
static int INFLIGHT;                /* connects and fetches posted to worker threads, not yet answered */
static volatile int TTY_LIVE;        /* --host --term on a terminal: the pump thread posts the terminal's bytes as events */

static void wake_init(void) {
  if (WAKE[0] >= 0) return;
  if (pipe(WAKE) != 0) { fprintf(stderr, "vs-load: the bridge's wake pipe: %s\n", strerror(errno)); exit(70); }
  for (int k = 0; k < 2; k++) {
    fcntl(WAKE[k], F_SETFD, FD_CLOEXEC);
    fcntl(WAKE[k], F_SETFL, fcntl(WAKE[k], F_GETFL) | O_NONBLOCK);
  }
}
/* from a worker thread: value (JSON text, taken), error (taken) or fd (a connection) */
static void post_with(long rid, char *value, char *error, int fd, sbuf *tail) {
  posted *p = calloc(1, sizeof *p);
  p->rid = rid;
  p->value = value;
  p->error = error;
  p->fd = fd;
  if (tail) { p->tail = *tail; p->has_tail = 1; *tail = (sbuf) {0}; }   /* the tail's buffer is the posted answer's now */
  pthread_mutex_lock(&POST_MU);
  if (POST_TAIL) POST_TAIL->next = p; else POST_HEAD = p;
  POST_TAIL = p;
  pthread_mutex_unlock(&POST_MU);
  if (write(WAKE[1], "x", 1) < 0) {}
}
static void post(long rid, char *value, char *error, int fd) { post_with(rid, value, error, fd, 0); }
/* from a host thread: an event line (JSON text, taken) for fd 0, after the answers queued before it */
static void post_event(char *line) {
  posted *p = calloc(1, sizeof *p);
  p->rid = -1;
  p->event = 1;
  p->value = line;
  p->fd = -1;
  pthread_mutex_lock(&POST_MU);
  if (POST_TAIL) POST_TAIL->next = p; else POST_HEAD = p;
  POST_TAIL = p;
  pthread_mutex_unlock(&POST_MU);
  if (write(WAKE[1], "x", 1) < 0) {}
}

/* ---- sockets: a handle table (handles from 3, never reused, as the Python host's) ---- */
typedef struct waitq { long rid; size_t max; int b64; char *buf; size_t n, at; struct waitq *next; } waitq;
typedef struct { long h; int fd, listening, sock; waitq *accepts, *reads, *writes; } nsock;   /* sock 0: a pipe (proc's) */
static nsock *SK;
static int NSK, CSK;
static long SK_NEXT = 3;
static nsock *sk_get(long h) { for (int i = 0; i < NSK; i++) if (SK[i].h == h) return &SK[i]; return 0; }
static long sk_new_kind(int fd, int listening, int sock) {
  if (NSK == CSK) {
    CSK = CSK ? 2 * CSK : 16;
    SK = realloc(SK, (size_t) CSK * sizeof *SK);
    if (!SK) { fprintf(stderr, "vs-load: out of memory\n"); exit(70); }
  }
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  SK[NSK] = (nsock) {SK_NEXT++, fd, listening, sock, 0, 0, 0};
  return SK[NSK++].h;
}
static long sk_new(int fd, int listening) { return sk_new_kind(fd, listening, 1); }
static void q_push(waitq **q, waitq *w) { while (*q) q = &(*q)->next; *q = w; }
static waitq *q_new(long rid) { waitq *w = calloc(1, sizeof *w); w->rid = rid; return w; }

/* ---- timers: a binary heap by deadline, then by order of the wait ---- */
typedef struct { double at; long seq, rid; } tmr;
static tmr *TM;
static int NTM, CTM;
static long TM_SEQ, TIMER_WAITS;
static int tm_less(int a, int b) { return TM[a].at < TM[b].at || (TM[a].at == TM[b].at && TM[a].seq < TM[b].seq); }
static void tm_swap(int a, int b) { tmr t = TM[a]; TM[a] = TM[b]; TM[b] = t; }
static void tm_push(double at, long rid) {
  if (NTM == CTM) { CTM = CTM ? 2 * CTM : 16; TM = realloc(TM, (size_t) CTM * sizeof *TM); }
  TM[NTM] = (tmr) {at, ++TM_SEQ, rid};
  for (int i = NTM++; i && tm_less(i, (i - 1) / 2); i = (i - 1) / 2) tm_swap(i, (i - 1) / 2);
}
static tmr tm_pop(void) {
  tmr top = TM[0];
  TM[0] = TM[--NTM];
  for (int i = 0;;) {
    int l = 2 * i + 1, r = l + 1, m = i;
    if (l < NTM && tm_less(l, m)) m = l;
    if (r < NTM && tm_less(r, m)) m = r;
    if (m == i) break;
    tm_swap(i, m);
    i = m;
  }
  return top;
}

static int bridge_busy(void) {
  if (INFLIGHT || NTM || TTY_LIVE) return 1;
  for (int i = 0; i < NSK; i++) if (SK[i].accepts || SK[i].reads || SK[i].writes) return 1;
  return 0;
}

static void why_errno(char *why, size_t n, const char *op, int e) { snprintf(why, n, "%s: %s", op, strerror(e)); }

/* ---- net ---- */
static int port_of(jv *p, long *out) {
  if (p && p->t == J_NUM) { *out = (long) p->num; return 1; }
  if (p && p->t == J_STR) { char *e; *out = strtol(p->s, &e, 10); return *e == 0 && p->len; }
  return 0;
}
static void net_listen(long rid, jv *host, jv *port) {
  char why[512];
  long pn;
  if (!host || host->t != J_STR || !port_of(port, &pn)) { ans_rid_error(rid, "net listen: host is a string, port a number"); return; }
  struct addrinfo hints, *ai = 0;
  memset(&hints, 0, sizeof hints);
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  int g = getaddrinfo(host->s, 0, &hints, &ai);
  if (g) { snprintf(why, sizeof why, "net listen: %s: %s", host->s, gai_strerror(g)); ans_rid_error(rid, why); return; }
  struct sockaddr_in a;
  memcpy(&a, ai->ai_addr, sizeof a);
  freeaddrinfo(ai);
  a.sin_port = htons((uint16_t) pn);
  int fd = socket(AF_INET, SOCK_STREAM, 0), one = 1;
  if (fd < 0) { why_errno(why, sizeof why, "net listen", errno); ans_rid_error(rid, why); return; }
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  if (bind(fd, (struct sockaddr *) &a, sizeof a) != 0 || listen(fd, 128) != 0) {
    why_errno(why, sizeof why, "net listen", errno);
    close(fd);
    ans_rid_error(rid, why);
    return;
  }
  socklen_t al = sizeof a;
  getsockname(fd, (struct sockaddr *) &a, &al);
  long h = sk_new(fd, 1);
  sbuf v = {0};
  sb_s(&v, "{\"h\":");
  sb_num(&v, h);
  sb_s(&v, ",\"port\":");
  sb_num(&v, ntohs(a.sin_port));
  sb_c(&v, '}');
  ans_rid(rid, v.p);
  free(v.p);
}

typedef struct { long rid; char *host, *port; } connect_job;
static void *connect_work(void *arg) {
  connect_job *j = arg;
  struct addrinfo hints, *ai = 0, *p;
  char why[512];
  int fd = -1, err = 0;
  memset(&hints, 0, sizeof hints);
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  int g = getaddrinfo(j->host, j->port, &hints, &ai);
  if (g) {
    snprintf(why, sizeof why, "net connect: %s: %s", j->host, gai_strerror(g));
    post(j->rid, 0, strdup(why), -1);
  } else {
    for (p = ai; p && fd < 0; p = p->ai_next) {
#if defined(SOCK_CLOEXEC)
      int s = socket(p->ai_family, p->ai_socktype | SOCK_CLOEXEC, p->ai_protocol);
#else   /* R8 darwin: no SOCK_CLOEXEC; the flag set right after */
      int s = socket(p->ai_family, p->ai_socktype, p->ai_protocol);
      if (s >= 0) fcntl(s, F_SETFD, FD_CLOEXEC);
#endif
      if (s < 0) { err = errno; continue; }
      fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK);
      if (connect(s, p->ai_addr, p->ai_addrlen) == 0) { fd = s; break; }
      if (errno == EINPROGRESS) {
        struct pollfd pf = {s, POLLOUT, 0};
        int r;
        while ((r = poll(&pf, 1, 30000)) < 0 && errno == EINTR) {}
        int e = 0;
        socklen_t el = sizeof e;
        if (r == 1 && getsockopt(s, SOL_SOCKET, SO_ERROR, &e, &el) == 0 && e == 0) { fd = s; break; }
        err = r == 0 ? ETIMEDOUT : e ? e : errno;
      } else err = errno;
      close(s);
    }
    freeaddrinfo(ai);
    if (fd >= 0) post(j->rid, 0, 0, fd);
    else { why_errno(why, sizeof why, "net connect", err); post(j->rid, 0, strdup(why), -1); }
  }
  free(j->host);
  free(j->port);
  free(j);
  return 0;
}
static void spawn_detached(void *(*fn)(void *), void *arg) {
  pthread_t th;
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
  if (pthread_create(&th, &at, fn, arg) != 0) { fprintf(stderr, "vs-load: cannot start a worker thread\n"); exit(70); }
  pthread_attr_destroy(&at);
}
static void net_connect(long rid, jv *host, jv *port) {
  long pn;
  if (!host || host->t != J_STR || !port_of(port, &pn)) { ans_rid_error(rid, "net connect: host is a string, port a number"); return; }
  connect_job *j = calloc(1, sizeof *j);
  char ps[32];
  snprintf(ps, sizeof ps, "%ld", pn);
  j->rid = rid;
  j->host = strdup(host->s);
  j->port = strdup(ps);
  wake_init();
  INFLIGHT++;
  spawn_detached(connect_work, j);
}

static void sk_close(long rid, long h) {
  nsock *s = sk_get(h);
  if (!s) {
    char why[64];
    snprintf(why, sizeof why, "not open: %ld", h);
    if (rid >= 0) ans_rid_error(rid, why);
    return;
  }
  close(s->fd);
  for (waitq **qs[] = {&s->accepts, &s->reads, &s->writes}, ***q = qs; q < qs + 3; q++)
    for (waitq *w = **q, *nx; w; w = nx) { nx = w->next; ans_rid_error(w->rid, "closed"); free(w->buf); free(w); }
  *s = SK[--NSK];
  if (rid >= 0) ans_rid(rid, "true");
}

static void serve_net(jv *rid, const char *verb, jv *args, size_t nargs) {
  long r = rid_of(rid), h = nargs > 0 && args[0].t == J_NUM ? (long) args[0].num : -1;
  char why[512];
  if (!strcmp(verb, "listen")) { net_listen(r, nargs > 0 ? &args[0] : 0, nargs > 1 ? &args[1] : 0); return; }
  if (!strcmp(verb, "connect")) { net_connect(r, nargs > 0 ? &args[0] : 0, nargs > 1 ? &args[1] : 0); return; }
  if (!strcmp(verb, "close")) { sk_close(r, h); return; }
  nsock *s = sk_get(h);
  if (!strcmp(verb, "accept")) {
    if (!s || !s->listening) { snprintf(why, sizeof why, "not a listener: %ld", h); ans_rid_error(r, why); return; }
    q_push(&s->accepts, q_new(r));
    return;
  }
  if (!strcmp(verb, "read") || !strcmp(verb, "write")) {
    if (!s || s->listening) { snprintf(why, sizeof why, "not a connection: %ld", h); ans_rid_error(r, why); return; }
    jv *enc = nargs > 2 ? &args[2] : 0;
    int b64 = enc && enc->t == J_STR && !strcmp(enc->s, "b64");
    waitq *w = q_new(r);
    w->b64 = b64;
    if (verb[0] == 'r') {
      w->max = nargs > 1 && args[1].t == J_NUM && args[1].num > 0 ? (size_t) args[1].num : 65536;
      q_push(&s->reads, w);
    } else {
      sbuf d = {0};
      jv *data = nargs > 1 ? &args[1] : 0;
      if (!data || data->t != J_STR || (b64 ? !b64_decode(data->s, data->len, &d) : (sb_put(&d, data->s, data->len), 0))) {
        free(d.p);
        free(w);
        ans_rid_error(r, "net write: data is base64 text (\"b64\") or text");
        return;
      }
      w->buf = d.p;
      w->n = d.n;
      q_push(&s->writes, w);
    }
    return;
  }
  snprintf(why, sizeof why, "no op net/%s", verb);
  ans_rid_error(r, why);
}

/* a socket poll says is ready: accepts, a read, writes */
static void sk_ready(long h, short re) {
  nsock *s = sk_get(h);
  if (!s) return;
  if (re & (POLLIN | POLLHUP | POLLERR)) {
    if (s->listening) {
      while (s->accepts) {
        int c = accept(s->fd, 0, 0);
        if (c < 0) break;   /* EAGAIN: no connection yet */
        waitq *w = s->accepts;
        s->accepts = w->next;
        char num[32];
        long ch = sk_new(c, 0);
        s = sk_get(h);       /* the table may have moved */
        snprintf(num, sizeof num, "%ld", ch);
        ans_rid(w->rid, num);
        free(w);
      }
    } else if (s->reads) {
      waitq *w = s->reads;
      char *buf = malloc(w->max ? w->max : 1);
      ssize_t got = s->sock ? recv(s->fd, buf, w->max, 0) : read(s->fd, buf, w->max);
      if (got < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)) { free(buf); }
      else {
        s->reads = w->next;
        if (got < 0) { char why[256]; why_errno(why, sizeof why, "net read", errno); ans_rid_error(w->rid, why); }
        else if (got == 0) ans_rid(w->rid, "{\"data\":\"\",\"eof\":true}");
        else {
          sbuf v = {0};
          sb_s(&v, "{\"data\":");
          if (w->b64) sb_b64(&v, (unsigned char *) buf, (size_t) got);
          else sb_jstr_utf8(&v, (unsigned char *) buf, (size_t) got);
          sb_s(&v, ",\"eof\":false}");
          ans_rid(w->rid, v.p);
          free(v.p);
        }
        free(buf);
        free(w);
      }
    }
  }
  s = sk_get(h);
  if (s && (re & (POLLOUT | POLLHUP | POLLERR)) && !s->listening) {
    while (s->writes) {
      waitq *w = s->writes;
      if (w->at < w->n) {
#ifdef MSG_NOSIGNAL
        ssize_t put = s->sock ? send(s->fd, w->buf + w->at, w->n - w->at, MSG_NOSIGNAL) : write(s->fd, w->buf + w->at, w->n - w->at);
#else
        ssize_t put = s->sock ? send(s->fd, w->buf + w->at, w->n - w->at, 0) : write(s->fd, w->buf + w->at, w->n - w->at);
#endif
        if (put < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)) break;
        if (put < 0) {
          char why[256];
          why_errno(why, sizeof why, "net write", errno);
          s->writes = w->next;
          ans_rid_error(w->rid, why);
          free(w->buf);
          free(w);
          continue;
        }
        w->at += (size_t) put;
        if (w->at < w->n) break;
      }
      s->writes = w->next;
      char num[32];
      snprintf(num, sizeof num, "%zu", w->n);
      ans_rid(w->rid, num);
      free(w->buf);
      free(w);
    }
  }
}

/* ---- fetch: libcurl, opened on the first fetch ---- */
typedef void CURL;
struct curl_slist;
static struct {
  int tried, ok;
  char why[300];
  int (*global_init)(long);
  CURL *(*easy_init)(void);
  int (*setopt)(CURL *, int, ...);
  int (*perform)(CURL *);
  int (*getinfo)(CURL *, int, ...);
  void (*cleanup)(CURL *);
  const char *(*strerror)(int);
  struct curl_slist *(*slist_append)(struct curl_slist *, const char *);
  void (*slist_free_all)(struct curl_slist *);
} CU;
enum { CU_URL = 10002, CU_WRITEDATA = 10001, CU_WRITEFUNCTION = 20011, CU_HEADERDATA = 10029,
       CU_HEADERFUNCTION = 20079, CU_HTTPHEADER = 10023, CU_POSTFIELDS = 10015, CU_POSTFIELDSIZE_LARGE = 30120,
       CU_CUSTOMREQUEST = 10036, CU_FOLLOWLOCATION = 52, CU_TIMEOUT = 13, CU_NOSIGNAL = 99, CU_NOBODY = 44,
       CU_INFO_RESPONSE_CODE = 0x200002 };
static int curl_open(void) {
  if (CU.tried) return CU.ok;
  CU.tried = 1;
  const char *libs[] = {"libcurl.so.4", "libcurl.so", "libcurl.4.dylib", "libcurl.dylib", 0};
  void *h = 0;
  for (int k = 0; libs[k] && !h; k++) h = dlopen(libs[k], RTLD_NOW | RTLD_LOCAL);
  if (!h) { snprintf(CU.why, sizeof CU.why, "fetch: libcurl is not available on this host (%s)", dlerror()); return 0; }
#define CUSYM(f, n) if (!(*(void **) &CU.f = dlsym(h, n))) { snprintf(CU.why, sizeof CU.why, "fetch: libcurl lacks %s", n); return 0; }
  CUSYM(global_init, "curl_global_init") CUSYM(easy_init, "curl_easy_init") CUSYM(setopt, "curl_easy_setopt")
  CUSYM(perform, "curl_easy_perform") CUSYM(getinfo, "curl_easy_getinfo") CUSYM(cleanup, "curl_easy_cleanup")
  CUSYM(strerror, "curl_easy_strerror") CUSYM(slist_append, "curl_slist_append") CUSYM(slist_free_all, "curl_slist_free_all")
#undef CUSYM
  if (CU.global_init(3) != 0) { snprintf(CU.why, sizeof CU.why, "fetch: curl_global_init failed"); return 0; }
  CU.ok = 1;
  return 1;
}

typedef struct { long rid; char *url, *method; struct curl_slist *hs; sbuf body, out, hdr; int has_body, b64, bytes; } fetch_job;
static size_t fetch_write(char *p, size_t sz, size_t n, void *ud) { sb_put(&((fetch_job *) ud)->out, p, sz * n); return sz * n; }
/* each response's header lines; a status line starts a new response (a redirect's), so the last one's are kept */
static size_t fetch_header(char *p, size_t sz, size_t n, void *ud) {
  fetch_job *j = ud;
  size_t L = sz * n;
  if (L >= 5 && !memcmp(p, "HTTP/", 5)) { j->hdr.n = 0; return L; }
  sb_put(&j->hdr, p, L);
  return L;
}
static void *fetch_work(void *arg) {
  fetch_job *j = arg;
  CURL *c = CU.easy_init();
  if (!c) { post(j->rid, 0, strdup("fetch: curl_easy_init failed"), -1); goto done; }
  CU.setopt(c, CU_URL, j->url);
  CU.setopt(c, CU_NOSIGNAL, 1L);
  CU.setopt(c, CU_FOLLOWLOCATION, 1L);
  CU.setopt(c, CU_TIMEOUT, 30L);
  CU.setopt(c, CU_WRITEFUNCTION, fetch_write);
  CU.setopt(c, CU_WRITEDATA, j);
  CU.setopt(c, CU_HEADERFUNCTION, fetch_header);
  CU.setopt(c, CU_HEADERDATA, j);
  if (j->hs) CU.setopt(c, CU_HTTPHEADER, j->hs);
  if (j->has_body) {
    CU.setopt(c, CU_POSTFIELDSIZE_LARGE, (long long) j->body.n);
    CU.setopt(c, CU_POSTFIELDS, j->body.p ? j->body.p : "");
  }
  if (!strcmp(j->method, "HEAD")) CU.setopt(c, CU_NOBODY, 1L);
  else if (strcmp(j->method, j->has_body ? "POST" : "GET")) CU.setopt(c, CU_CUSTOMREQUEST, j->method);
  int rc = CU.perform(c);
  if (rc != 0) {
    char why[512];
    snprintf(why, sizeof why, "fetch: %s", CU.strerror(rc));
    post(j->rid, 0, strdup(why), -1);
  } else {
    long status = 0;
    CU.getinfo(c, CU_INFO_RESPONSE_CODE, &status);
    sbuf v = {0};
    sb_s(&v, "{\"status\":");
    sb_num(&v, status);
    sb_s(&v, ",\"headers\":{");
    /* name: value lines, names lower case; a repeated name keeps its last value (the Python host's dict) */
    char *names[512];
    size_t nn = 0;
    char *vals[512];
    for (char *ln = j->hdr.p; ln && *ln && nn < 512;) {
      char *e = strstr(ln, "\n");
      size_t L = e ? (size_t) (e - ln) : strlen(ln);
      while (L && (ln[L - 1] == '\r' || ln[L - 1] == ' ' || ln[L - 1] == '\t')) L--;
      char *colon = memchr(ln, ':', L);
      if (colon && colon > ln) {
        char *k = strndup(ln, (size_t) (colon - ln));
        for (char *q = k; *q; q++) if (*q >= 'A' && *q <= 'Z') *q = (char) (*q + 32);
        char *vv = colon + 1;
        while (vv < ln + L && (*vv == ' ' || *vv == '\t')) vv++;
        char *val = strndup(vv, (size_t) (ln + L - vv));
        size_t at = nn;
        for (size_t q = 0; q < nn; q++) if (!strcmp(names[q], k)) at = q;
        if (at < nn) { free(k); free(vals[at]); vals[at] = val; }
        else { names[nn] = k; vals[nn] = val; nn++; }
      }
      ln = e ? e + 1 : ln + L;
    }
    for (size_t q = 0; q < nn; q++) {
      if (q) sb_c(&v, ',');
      sb_jstr_utf8(&v, (unsigned char *) names[q], strlen(names[q]));
      sb_c(&v, ':');
      sb_jstr_utf8(&v, (unsigned char *) vals[q], strlen(vals[q]));
      free(names[q]);
      free(vals[q]);
    }
    sb_s(&v, "},\"body\":");
    if (j->bytes) sb_s(&v, "null");
    else if (j->b64) sb_b64(&v, (unsigned char *) (j->out.p ? j->out.p : ""), j->out.n);
    else sb_jstr_utf8(&v, (unsigned char *) (j->out.p ? j->out.p : ""), j->out.n);
    sb_c(&v, '}');
    if (!v.p) sb_put(&v, "", 0);
    if (j->bytes) { if (!j->out.p) sb_put(&j->out, "", 0); post_with(j->rid, v.p, 0, -1, &j->out); }   /* the body, raw */
    else post(j->rid, v.p, 0, -1);
  }
  CU.cleanup(c);
done:
  if (j->hs) CU.slist_free_all(j->hs);
  free(j->url); free(j->method); free(j->body.p); free(j->out.p); free(j->hdr.p); free(j);
  return 0;
}
static void serve_fetch(jv *rid, const char *verb, jv *args, size_t nargs, const char *tail, size_t tail_n) {
  long r = rid_of(rid);
  if (strcmp(verb, "get")) { char why[300]; snprintf(why, sizeof why, "no op fetch/%s", verb); ans_rid_error(r, why); return; }
  if (!curl_open()) { ans_rid_error(r, CU.why); return; }
  jv *url = nargs > 0 ? &args[0] : 0, *method = nargs > 1 ? &args[1] : 0, *hs = nargs > 2 ? &args[2] : 0,
     *body = nargs > 3 ? &args[3] : 0, *enc = nargs > 4 ? &args[4] : 0, *benc = nargs > 6 ? &args[6] : 0;
  if (!url || url->t != J_STR) { ans_rid_error(r, "fetch: url is a string"); return; }
  fetch_job *j = calloc(1, sizeof *j);
  j->rid = r;
  j->url = strdup(url->s);
  j->method = strdup(method && method->t == J_STR ? method->s : "GET");
  j->b64 = enc && enc->t == J_STR && !strcmp(enc->s, "b64");
  j->bytes = enc && enc->t == J_STR && !strcmp(enc->s, "bytes");
  int ua = 0;
  if (hs && hs->t == J_OBJ)
    for (size_t i = 0; i < hs->n; i++) {
      if (hs->a[i].t != J_STR) continue;
      if (!strcasecmp(hs->k[i], "user-agent")) ua = 1;
      sbuf line = {0};
      sb_s(&line, hs->k[i]);
      sb_s(&line, hs->a[i].len ? ": " : ";");   /* curl's spelling of a header with an empty value */
      sb_put(&line, hs->a[i].s, hs->a[i].len);
      j->hs = CU.slist_append(j->hs, line.p);
      free(line.p);
    }
  /* a User-Agent of this host's own when the program sends none (the Python host's rule: a zone with bot checks
   * refuses a library's default) */
  if (!ua) j->hs = CU.slist_append(j->hs, "User-Agent: vs-term");
  if (benc && benc->t == J_STR && !strcmp(benc->s, "bytes")) {   /* the body is the frame's tail */
    j->has_body = 1;
    sb_put(&j->body, tail ? tail : "", tail_n);
  } else if (body && body->t == J_STR) {
    j->has_body = 1;
    if (benc && benc->t == J_STR && !strcmp(benc->s, "b64")) {
      if (!b64_decode(body->s, body->len, &j->body)) { CU.slist_free_all(j->hs); free(j->url); free(j->method); free(j); ans_rid_error(r, "fetch: body is not base64"); return; }
    } else sb_put(&j->body, body->s, body->len);
  }
  wake_init();
  INFLIGHT++;
  spawn_detached(fetch_work, j);
}

/* ---- timer ---- */
static void serve_timer(jv *rid, const char *verb, jv *args, size_t nargs) {
  long r = rid_of(rid);
  if (!strcmp(verb, "wait")) {
    double ms = nargs > 0 && args[0].t == J_NUM ? args[0].num : 0;
    tm_push(mono_ms() + (ms > 0 ? ms : 0), r);
    return;
  }
  if (!strcmp(verb, "count")) { char n[32]; snprintf(n, sizeof n, "%ld", TIMER_WAITS); ans_rid(r, n); return; }
  char why[300];
  snprintf(why, sizeof why, "no op timer/%s", verb);
  ans_rid_error(r, why);
}

/* ---- the loop: runs until an answer is queued, nothing outstanding could answer, or timeout_ms passes (< 0:
 * no limit) ---- */
static void bridge_take_posted(void) {
  char b[256];
  while (WAKE[0] >= 0 && read(WAKE[0], b, sizeof b) > 0) {}
  pthread_mutex_lock(&POST_MU);
  posted *p = POST_HEAD;
  POST_HEAD = POST_TAIL = 0;
  pthread_mutex_unlock(&POST_MU);
  while (p) {
    posted *nx = p->next;
    if (p->event) { sb_s(&ANS, p->value); sb_c(&ANS, '\n'); free(p->value); free(p); p = nx; continue; }
    INFLIGHT--;
    if (p->error) ans_rid_error(p->rid, p->error);
    else if (p->has_tail) ans_rid_tail(p->rid, p->value, p->tail.p, p->tail.n);
    else if (p->fd >= 0) { char num[32]; snprintf(num, sizeof num, "%ld", sk_new(p->fd, 0)); ans_rid(p->rid, num); }
    else ans_rid(p->rid, p->value);
    free(p->error);
    free(p->value);
    free(p->tail.p);
    free(p);
    p = nx;
  }
}
static void bridge_pump(double timeout_ms) {
  double end = timeout_ms < 0 ? -1 : mono_ms() + timeout_ms;
  struct pollfd *pf = 0;
  long *ph = 0;
  size_t cap = 0;
  for (;;) {
    bridge_take_posted();
    double now = mono_ms();
    while (NTM && TM[0].at <= now) { tmr t = tm_pop(); TIMER_WAITS++; ans_rid(t.rid, "true"); }
    if (ANS.n > ANS_AT || !bridge_busy() || (end >= 0 && now >= end)) break;
    if (cap < (size_t) NSK + 1) { cap = (size_t) NSK + 16; pf = realloc(pf, cap * sizeof *pf); ph = realloc(ph, cap * sizeof *ph); }
    size_t n = 0;
    if (WAKE[0] >= 0) { pf[n] = (struct pollfd) {WAKE[0], POLLIN, 0}; ph[n++] = -1; }
    for (int i = 0; i < NSK; i++) {
      short ev = (SK[i].accepts || SK[i].reads ? POLLIN : 0) | (SK[i].writes ? POLLOUT : 0);
      if (ev) { pf[n] = (struct pollfd) {SK[i].fd, ev, 0}; ph[n++] = SK[i].h; }
    }
    double wait = -1;
    if (NTM) wait = TM[0].at - now;
    if (end >= 0 && (wait < 0 || end - now < wait)) wait = end - now;
    int r = poll(pf, (nfds_t) n, wait < 0 ? -1 : (int) (wait + 0.999));
    if (r <= 0) continue;
    for (size_t k = 0; k < n; k++) if (ph[k] >= 0 && pf[k].revents) sk_ready(ph[k], pf[k].revents);
  }
  free(pf);
  free(ph);
}
