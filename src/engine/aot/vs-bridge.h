/*
 * vs-bridge.h — the native host's side of the vs.host bridge (src/vs/host.vs, vs/docs/architecture.md §Host
 * capabilities), included by vs-load.c. Off unless the loader is started with --host.
 *
 * THE WIRE, as every host serves it: a program's op leaves on fd 1 as one frame `ESC _ vshost SP <json> ESC \`, the
 * json [rid-or-null, family, verb, arg …]; the host cuts frames out of fd 1 and passes every other byte through; an
 * answer returns on fd 0 as one JSON line {"t":"ans","r":<rid>,"v":<value>} (or "error":"<why>"). Here the guest's
 * fd_write to fd 1 is the host's own code, so a frame is served inside that call and its answer queued; the guest's
 * next fd_read of fd 0 takes queued answers before any byte of the real stdin.
 *
 * THE ANNOUNCEMENT: VS_HOST=native, VS_HOST_OPS=proc,net,fetch,timer,sql,java (vs.host's `served`; java is
 * vs-bridge-java.h's: the TeaVM sister's seat inside this process; with --term on a terminal,
 * tty too: vs-term.h). net, fetch and timer are vs-bridge-net.h's: their answers come later, from the loop the guest's
 * next wait on fd 0 runs.
 *
 * THE proc FAMILY — a genuine host capability (running another program), so an op of the bridge, never computation:
 *   [rid "proc" "run"   argv opts]  runs argv (a vector of strings; argv[0] searched on PATH), waits for it:
 *                                   {"exit" n, "out" s|null, "err" s|null[, "signal" n]}
 *   [rid "proc" "spawn" argv opts]  starts it: {"id" n} — with "in"/"out"/"err" handles for the streams opts pipes
 *   [rid "proc" "wait"  id|null]    waits for that child (null: any spawned child): {"id" n, "exit" …, "out" …, "err" …}
 *   [rid "proc" "kill"  id sig]     sends the signal (a number; null: SIGKILL) to that child: true
 *   opts (an object, every key optional): "cwd" a directory; "env" an object of overrides over this process's
 *   environment (a null value unsets); "in" "inherit" (default) | "null" | "text" with "in-text" the bytes | "pipe";
 *   "out" / "err" "inherit" (default) | "capture" | "null" | "file" with "out-file" / "err-file" a path (truncated) |
 *   "pipe". "session" true: the child is a new process group (POSIX_SPAWN_SETPGROUP 0; launch.py's start_new_session);
 *   proc-kill and a SIGTERM/SIGHUP/SIGINT of this host are delivered to that group. A pipe (spawn only) is the stream
 *   as a handle of the net family's table: the child's stdin written with [net write h …], its stdout or stderr read
 *   with [net read h …] as it comes, each closed with [net close h]. An exit by signal reads 128 + the signal, as a
 *   shell reports it.
 * A wrapper decides nothing: the op is one platform call, its answer the call's result.
 */
#include <spawn.h>
#include <sys/wait.h>

extern char **environ;

/* ---- the environment the guest sees (environ_get): --env K=V, --inherit-env, and the bridge's announcement ---- */
static char **GENV;
static int GENVC, GENVCAP;
static void genv_set(const char *kv) {
  const char *eq = strchr(kv, '=');
  size_t kl = eq ? (size_t) (eq - kv) : strlen(kv);
  for (int i = 0; i < GENVC; i++)
    if (!strncmp(GENV[i], kv, kl) && GENV[i][kl] == '=') { GENV[i] = (char *) kv; return; }
  if (GENVC == GENVCAP) {
    GENVCAP = GENVCAP ? 2 * GENVCAP : 32;
    GENV = realloc(GENV, (size_t) GENVCAP * sizeof *GENV);
    if (!GENV) { fprintf(stderr, "vs-load: out of memory\n"); exit(70); }
  }
  GENV[GENVC++] = (char *) kv;
}

/* ---- a growable byte buffer ---- */
typedef struct { char *p; size_t n, cap; } sbuf;
static void sb_put(sbuf *b, const void *s, size_t n) {
  if (b->n + n + 1 > b->cap) {
    size_t c = b->cap ? b->cap : 256;
    while (c < b->n + n + 1) c *= 2;
    b->p = realloc(b->p, c);
    if (!b->p) { fprintf(stderr, "vs-load: out of memory\n"); exit(70); }
    b->cap = c;
  }
  memcpy(b->p + b->n, s, n);
  b->n += n;
  b->p[b->n] = 0;
}
static void sb_s(sbuf *b, const char *s) { sb_put(b, s, strlen(s)); }
static void sb_c(sbuf *b, char c) { sb_put(b, &c, 1); }
static void sb_num(sbuf *b, long long v) { char t[32]; snprintf(t, sizeof t, "%lld", v); sb_s(b, t); }
/* a JSON string: the bytes as they are, with ", \ and the control bytes escaped (the bytes are UTF-8 or the guest's
 * own; nothing is re-encoded) */
static void sb_jstr(sbuf *b, const char *s, size_t n) {
  sb_c(b, '"');
  for (size_t i = 0; i < n; i++) {
    unsigned char c = (unsigned char) s[i];
    if (c == '"' || c == '\\') { sb_c(b, '\\'); sb_c(b, (char) c); }
    else if (c == '\n') sb_s(b, "\\n");
    else if (c == '\r') sb_s(b, "\\r");
    else if (c == '\t') sb_s(b, "\\t");
    else if (c < 0x20) { char t[8]; snprintf(t, sizeof t, "\\u%04x", c); sb_s(b, t); }
    else sb_c(b, (char) c);
  }
  sb_c(b, '"');
}

/* ---- a JSON value, as much of JSON as a frame carries ---- */
enum { J_NULL, J_BOOL, J_NUM, J_STR, J_ARR, J_OBJ };
typedef struct jv { int t; double num; char *s; size_t len; struct jv *a; char **k; size_t n; } jv;
static void jskip(const char **p, const char *e) { while (*p < e && (**p == ' ' || **p == '\t' || **p == '\n' || **p == '\r')) (*p)++; }
static void utf8_put(sbuf *b, unsigned cp) {
  if (cp < 0x80) sb_c(b, (char) cp);
  else if (cp < 0x800) { sb_c(b, (char) (0xc0 | (cp >> 6))); sb_c(b, (char) (0x80 | (cp & 0x3f))); }
  else if (cp < 0x10000) { sb_c(b, (char) (0xe0 | (cp >> 12))); sb_c(b, (char) (0x80 | ((cp >> 6) & 0x3f))); sb_c(b, (char) (0x80 | (cp & 0x3f))); }
  else { sb_c(b, (char) (0xf0 | (cp >> 18))); sb_c(b, (char) (0x80 | ((cp >> 12) & 0x3f))); sb_c(b, (char) (0x80 | ((cp >> 6) & 0x3f))); sb_c(b, (char) (0x80 | (cp & 0x3f))); }
}
static int hex4(const char *p, const char *e, unsigned *out) {
  if (e - p < 4) return 0;
  unsigned v = 0;
  for (int i = 0; i < 4; i++) {
    char c = p[i];
    v = (v << 4) | (unsigned) (c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : 99);
    if (v & ~0xffffu) return 0;
  }
  *out = v;
  return 1;
}
static int jstr(const char **p, const char *e, char **out, size_t *len) {
  sbuf b = {0};
  (*p)++;
  while (*p < e && **p != '"') {
    char c = *(*p)++;
    if (c != '\\') { sb_c(&b, c); continue; }
    if (*p >= e) { free(b.p); return 0; }
    c = *(*p)++;
    switch (c) {
      case '"': case '\\': case '/': sb_c(&b, c); break;
      case 'b': sb_c(&b, '\b'); break;
      case 'f': sb_c(&b, '\f'); break;
      case 'n': sb_c(&b, '\n'); break;
      case 'r': sb_c(&b, '\r'); break;
      case 't': sb_c(&b, '\t'); break;
      case 'u': {
        unsigned cp, lo;
        if (!hex4(*p, e, &cp)) { free(b.p); return 0; }
        *p += 4;
        if (cp >= 0xd800 && cp < 0xdc00 && e - *p >= 6 && (*p)[0] == '\\' && (*p)[1] == 'u' && hex4(*p + 2, e, &lo)
            && lo >= 0xdc00 && lo < 0xe000) {
          cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00);
          *p += 6;
        }
        utf8_put(&b, cp);
        break;
      }
      default: free(b.p); return 0;
    }
  }
  if (*p >= e) { free(b.p); return 0; }
  (*p)++;
  if (!b.p) sb_put(&b, "", 0);
  *out = b.p;
  *len = b.n;
  return 1;
}
static int jparse(const char **p, const char *e, jv *v) {
  memset(v, 0, sizeof *v);
  jskip(p, e);
  if (*p >= e) return 0;
  char c = **p;
  if (c == '"') { v->t = J_STR; return jstr(p, e, &v->s, &v->len); }
  if (c == '[' || c == '{') {
    int obj = c == '{';
    v->t = obj ? J_OBJ : J_ARR;
    (*p)++;
    size_t cap = 0;
    jskip(p, e);
    if (*p < e && **p == (obj ? '}' : ']')) { (*p)++; return 1; }
    for (;;) {
      if (v->n == cap) {
        cap = cap ? 2 * cap : 8;
        v->a = realloc(v->a, cap * sizeof *v->a);
        if (obj) v->k = realloc(v->k, cap * sizeof *v->k);
        if (!v->a || (obj && !v->k)) return 0;
      }
      if (obj) {
        size_t kl;
        jskip(p, e);
        if (*p >= e || **p != '"' || !jstr(p, e, &v->k[v->n], &kl)) return 0;
        jskip(p, e);
        if (*p >= e || **p != ':') return 0;
        (*p)++;
      }
      if (!jparse(p, e, &v->a[v->n])) return 0;
      v->n++;
      jskip(p, e);
      if (*p < e && **p == ',') { (*p)++; continue; }
      if (*p < e && **p == (obj ? '}' : ']')) { (*p)++; return 1; }
      return 0;
    }
  }
  if (e - *p >= 4 && !strncmp(*p, "null", 4)) { v->t = J_NULL; *p += 4; return 1; }
  if (e - *p >= 4 && !strncmp(*p, "true", 4)) { v->t = J_BOOL; v->num = 1; *p += 4; return 1; }
  if (e - *p >= 5 && !strncmp(*p, "false", 5)) { v->t = J_BOOL; *p += 5; return 1; }
  {
    char t[64];
    size_t k = 0;
    while (*p < e && k < sizeof t - 1 && strchr("+-0123456789.eE", **p)) t[k++] = *(*p)++;
    t[k] = 0;
    if (!k) return 0;
    char *end;
    v->t = J_NUM;
    v->num = strtod(t, &end);
    return *end == 0;
  }
}
static void jfree(jv *v) {
  for (size_t i = 0; i < v->n; i++) { jfree(&v->a[i]); if (v->k) free(v->k[i]); }
  free(v->a); free(v->k); free(v->s);
}
static jv *jget(jv *o, const char *key) {
  if (!o || o->t != J_OBJ) return 0;
  for (size_t i = 0; i < o->n; i++) if (!strcmp(o->k[i], key)) return &o->a[i];
  return 0;
}
static const char *jstrv(jv *o, const char *key) { jv *x = jget(o, key); return x && x->t == J_STR ? x->s : 0; }

/* ---- the answers queued for fd 0 ---- */
static int BRIDGE;
static vs_inst *BRIDGE_I;   /* the instance whose fd_write carries the frame being served (vs-load.c bridge_iovs): the
                             * java family's caller (vs-bridge-java.h) */
/* a thread that never serves the bridge: the mesh's workers (vs-embed-native-mesh.c) — the frame cutter and the answer
 * queue are the main thread's, so a worker's fd 1 and fd 0 are WASI's own */
static __thread int BRIDGE_MUTE;
static int UPSTREAM = -1;   /* THE UPSTREAM (bridge_frame): VS_HOST_UPSTREAM=1, read once */
static sbuf ANS;
static size_t ANS_AT;
static size_t ans_take(uint8_t *dst, size_t n) {
  size_t k = ANS.n - ANS_AT < n ? ANS.n - ANS_AT : n;
  memcpy(dst, ANS.p + ANS_AT, k);
  ANS_AT += k;
  if (ANS_AT == ANS.n) ANS.n = ANS_AT = 0;
  return k;
}
static void answer_value(jv *rid, const char *value_json) {
  if (!rid || rid->t != J_NUM) return; /* fire and forget */
  sb_s(&ANS, "{\"t\":\"ans\",\"r\":");
  sb_num(&ANS, (long long) rid->num);
  sb_s(&ANS, ",\"v\":");
  sb_s(&ANS, value_json);
  sb_s(&ANS, "}\n");
}
static void answer_error(jv *rid, const char *why) {
  if (!rid || rid->t != J_NUM) { fprintf(stderr, "vs-load: host op failed: %s\n", why); return; }
  sb_s(&ANS, "{\"t\":\"ans\",\"r\":");
  sb_num(&ANS, (long long) rid->num);
  sb_s(&ANS, ",\"error\":");
  sb_jstr(&ANS, why, strlen(why));
  sb_s(&ANS, "}\n");
}

#include "vs-bridge-net.h"   /* net, fetch, timer — and the handle table proc's pipes join */
#include "vs-bridge-sql.h"   /* sql: a SQLite database the program owns (VS_HOST_SQL) */

/* ---- proc ---- */
typedef struct { int id; pid_t pid; int pgrp; int out_fd, err_fd; long ph[3]; } kid;   /* pgrp: :session; ph: pipes, -1 none */
#define NKIDS 256
static kid KIDS[NKIDS];

/* SIGTERM/SIGHUP/SIGINT of this host, and a normal exit after the guest: stop every child the proc family started
 * (a :session child's whole process group — launch.py killed its group so eve's thread servers go with bb). first,
 * then last if it differs (SIGINT then SIGKILL). Async-signal-safe. */
static void proc_signal_kids(int first, int last) {
  for (int i = 0; i < NKIDS; i++) {
    pid_t p = KIDS[i].pid;
    if (!p) continue;
    if (KIDS[i].pgrp) killpg(p, first);
    else kill(p, first);
  }
  if (last && last != first)
    for (int i = 0; i < NKIDS; i++) {
      pid_t p = KIDS[i].pid;
      if (!p) continue;
      if (KIDS[i].pgrp) killpg(p, last);
      else kill(p, last);
    }
}
static int KID_NEXT = 1;

/* THE TREE (image-runner-REPORT §11 unit 10): a killed host takes every program it started with it, grandchildren
 * included. proc_signal_kids reaches a child and a :session child's group, but a child that starts its own group
 * escapes it — coreutils `timeout` does (setpgid(0,0)), and price-guard runs byform-link under one. MEASURED
 * 2026-12-05 (REPORT §7, run 2): vs-build killed by `timeout 720`, its byform-link's `timeout -k 30 702 bash
 * …/toolchain/byform-link` ran on 2 min to BYFORM-LINK DONE under no lock. So with --host this process is the child
 * subreaper of everything it starts (proc_tree_arm): an orphaned descendant is reparented HERE, not to init, and on a
 * SIGTERM/SIGHUP/SIGINT proc_kill_tree SIGKILLs every child — and the group a child leads — then the orphans each
 * death hands up, until no child is left (at most ~2 s). A normal exit keeps proc_signal_kids's reach: a descendant
 * the program meant to outlive it still goes to init. Linux only (PR_SET_CHILD_SUBREAPER, /proc); elsewhere a no-op.
 * Async-signal-safe: open/read/close/getdents64, kill, killpg, waitpid, nanosleep — no stdio, no malloc. */
#if defined(__linux__)
#include <sys/prctl.h>
#include <sys/syscall.h>
static void proc_tree_arm(void) { prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0); }
/* /proc/<pid>/stat's ppid and pgrp (fields 4 and 5, after the parenthesized comm); 0 when unreadable */
static int proc_stat_ids(const char *pid, pid_t *ppid, pid_t *pgrp) {
  char path[64] = "/proc/", buf[512];
  size_t n = 6;
  for (const char *c = pid; *c && n < sizeof path - 6; c++) path[n++] = *c;
  memcpy(path + n, "/stat", 6);
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return 0;
  ssize_t r = read(fd, buf, sizeof buf - 1);
  close(fd);
  if (r <= 0) return 0;
  buf[r] = 0;
  char *p = 0;
  for (char *q = buf; *q; q++) if (*q == ')') p = q;   /* the LAST ')': a comm may hold one */
  if (!p || !p[1] || !p[2] || !p[3]) return 0;
  p += 4;                                              /* past ") S " */
  long v[2] = {0, 0};
  for (int k = 0; k < 2; k++) {
    while (*p == ' ') p++;
    if (*p < '0' || *p > '9') return 0;
    while (*p >= '0' && *p <= '9') v[k] = v[k] * 10 + (*p++ - '0');
  }
  *ppid = (pid_t) v[0];
  *pgrp = (pid_t) v[1];
  return 1;
}
static void proc_kill_tree(void) {
  pid_t self = getpid(), own = getpgrp();
  for (int round = 0; round < 400; round++) {          /* 5 ms a round: ≤ 2 s */
    int st;
    pid_t w;
    while ((w = waitpid(-1, &st, WNOHANG)) > 0) {}
    if (w < 0 && errno == ECHILD) return;              /* no child left, live or dead */
    int fd = open("/proc", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return;
    char buf[8192];
    long n;
    while ((n = syscall(SYS_getdents64, fd, buf, sizeof buf)) > 0)
      for (long at = 0; at < n;) {
        unsigned short reclen;
        memcpy(&reclen, buf + at + 16, sizeof reclen);   /* linux_dirent64: d_ino 8, d_off 8, d_reclen 2, d_type 1, d_name */
        const char *nm = buf + at + 19;
        at += reclen;
        if (*nm < '1' || *nm > '9') continue;
        pid_t pid = 0, ppid, pgrp;
        for (const char *c = nm; *c >= '0' && *c <= '9'; c++) pid = pid * 10 + (*c - '0');
        if (!proc_stat_ids(nm, &ppid, &pgrp) || ppid != self) continue;
        if (pgrp == pid && pgrp != own) killpg(pgrp, SIGKILL);   /* a group the child leads: `timeout`'s, a :session's */
        kill(pid, SIGKILL);
      }
    close(fd);
    struct timespec ts = {0, 5000000};
    nanosleep(&ts, 0);
  }
}
#else
static void proc_tree_arm(void) {}
static void proc_kill_tree(void) {}
#endif

static int tmpfd(void) {
  const char *d = getenv("TMPDIR");
  char p[4200];
  snprintf(p, sizeof p, "%s/vs-load.XXXXXX", d && *d ? d : "/tmp");
  int fd = mkostemp(p, O_CLOEXEC);
  if (fd >= 0) unlink(p);
  return fd;
}
static void read_all(int fd, sbuf *b) {
  char buf[65536];
  ssize_t r;
  lseek(fd, 0, SEEK_SET);
  while ((r = read(fd, buf, sizeof buf)) > 0) sb_put(b, buf, (size_t) r);
  if (!b->p) sb_put(b, "", 0);
}
/* the stream `which` (0 in, 1 out, 2 err) as opts asks: -1 inherit, else the fd to give the child (*cap set for a
 * capture); 0 and a reason on a refusal */
static int stream_fd(jv *opts, int which, int *fd, int *cap, int *keep, int piped, char *why, size_t whyn) {
  static const char *key[] = {"in", "out", "err"}, *fkey[] = {"in-text", "out-file", "err-file"};
  const char *how = jstrv(opts, key[which]);
  *fd = -1;
  *cap = 0;
  *keep = -1;
  if (!how || !strcmp(how, "inherit")) return 1;
  if (!strcmp(how, "pipe")) {   /* the child's end as its stream, this end kept for the handle table */
    int p[2];
    if (!piped) { snprintf(why, whyn, "proc: \"%s\" \"pipe\" is spawn's (run waits for the child)", key[which]); return 0; }
    if (pipe(p) != 0) { snprintf(why, whyn, "proc: a pipe: %s", strerror(errno)); return 0; }
    fcntl(p[0], F_SETFD, FD_CLOEXEC);
    fcntl(p[1], F_SETFD, FD_CLOEXEC);
    *fd = which ? p[1] : p[0];
    *keep = which ? p[0] : p[1];
    return 1;
  }
  if (!strcmp(how, "null")) { *fd = open("/dev/null", (which ? O_WRONLY : O_RDONLY) | O_CLOEXEC); return *fd >= 0; }
  if (which == 0 && !strcmp(how, "text")) {
    jv *t = jget(opts, "in-text");
    if (!t || t->t != J_STR) { snprintf(why, whyn, "proc: \"in\" \"text\" needs \"in-text\""); return 0; }
    *fd = tmpfd();
    if (*fd < 0) { snprintf(why, whyn, "proc: a temporary file: %s", strerror(errno)); return 0; }
    for (size_t at = 0; at < t->len;) {
      ssize_t w = write(*fd, t->s + at, t->len - at);
      if (w <= 0) { snprintf(why, whyn, "proc: write the input: %s", strerror(errno)); return 0; }
      at += (size_t) w;
    }
    lseek(*fd, 0, SEEK_SET);
    return 1;
  }
  if (which && !strcmp(how, "capture")) {
    *fd = tmpfd();
    *cap = 1;
    if (*fd < 0) { snprintf(why, whyn, "proc: a temporary file: %s", strerror(errno)); return 0; }
    return 1;
  }
  if (which && !strcmp(how, "file")) {
    const char *f = jstrv(opts, fkey[which]);
    if (!f) { snprintf(why, whyn, "proc: \"%s\" \"file\" needs \"%s\"", key[which], fkey[which]); return 0; }
    *fd = open(f, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (*fd < 0) { snprintf(why, whyn, "proc: %s: %s", f, strerror(errno)); return 0; }
    return 1;
  }
  snprintf(why, whyn, "proc: \"%s\" is \"%s\" (inherit, null, %s)", key[which], how,
           which ? "capture, file or pipe" : "text or pipe");
  return 0;
}

static int proc_start(jv *argv, jv *opts, kid *k, int piped, char *why, size_t whyn) {
  if (!argv || argv->t != J_ARR || argv->n == 0) { snprintf(why, whyn, "proc: argv is a non-empty vector of strings"); return 0; }
  char **av = calloc(argv->n + 1, sizeof *av);
  for (size_t i = 0; i < argv->n; i++) {
    if (argv->a[i].t != J_STR || memchr(argv->a[i].s, 0, argv->a[i].len)) {
      free(av);
      snprintf(why, whyn, "proc: argv[%zu] is not a string", i);
      return 0;
    }
    av[i] = argv->a[i].s;
#ifdef _WIN32
    vs_host_paths(av[i]);   /* the guest's /C:/… as the host's C:/… (win32/vs_platform.h) */
#endif
  }
  /* the child's environment: this process's, with opts' "env" over it */
  int ne = 0;
  for (char **e = environ; *e; e++) ne++;
  jv *env = jget(opts, "env");
  char **ev = calloc((size_t) ne + (env && env->t == J_OBJ ? env->n : 0) + 1, sizeof *ev);
  int m = 0;
  for (char **e = environ; *e; e++) {
    int over = 0;
    if (env && env->t == J_OBJ)
      for (size_t i = 0; i < env->n; i++) {
        size_t kl = strlen(env->k[i]);
        if (!strncmp(*e, env->k[i], kl) && (*e)[kl] == '=') over = 1;
      }
    if (!over) ev[m++] = *e;
  }
  sbuf envtext = {0};
  size_t *offs = 0;
  if (env && env->t == J_OBJ) {
    offs = calloc(env->n, sizeof *offs);
    for (size_t i = 0; i < env->n; i++) {
      offs[i] = (size_t) -1;
      if (env->a[i].t != J_STR) continue; /* null: unset */
#ifdef _WIN32
      vs_host_paths(env->a[i].s);
      env->a[i].len = strlen(env->a[i].s);
#endif
      offs[i] = envtext.n;
      sb_s(&envtext, env->k[i]);
      sb_c(&envtext, '=');
      sb_put(&envtext, env->a[i].s, env->a[i].len);
      sb_c(&envtext, 0);
    }
    for (size_t i = 0; i < env->n; i++) if (offs[i] != (size_t) -1) ev[m++] = envtext.p + offs[i];
  }
  ev[m] = 0;
  int fds[3], caps[3], keeps[3], ok = 1;
  for (int s = 0; s < 3; s++) fds[s] = keeps[s] = -1;
  for (int s = 0; s < 3 && ok; s++) ok = stream_fd(opts, s, &fds[s], &caps[s], &keeps[s], piped, why, whyn);
  pid_t pid = -1;
  int session = 0;
  if (ok) {
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    for (int s = 0; s < 3; s++) if (fds[s] >= 0) posix_spawn_file_actions_adddup2(&fa, fds[s], s);
    const char *cwd = jstrv(opts, "cwd");
#if defined(_WIN32)   /* CreateProcess's lpCurrentDirectory (win32/vs_platform_win32.c); the guest's /C:/… as C:/… —
                      * MEASURED 2026-11-30 10:40 PM ET, Actions run 46563319876: the front's compile died "proc: \"cwd\" is
                      * not supported on this host" */
    char cwdh[4200];
    if (cwd) { snprintf(cwdh, sizeof cwdh, "%s", cwd); vs_host_paths(cwdh); posix_spawn_file_actions_addchdir_np(&fa, cwdh); }
#elif defined(__APPLE__) || defined(__FreeBSD__) \
   || (defined(__GLIBC__) && (__GLIBC__ > 2 || __GLIBC_MINOR__ >= 29))
    /* Darwin has posix_spawn_file_actions_addchdir_np (macOS 10.15+). The glibc-only guard left
     * macOS in the #else, so vs compile of eval-any / attach-sourcemap on macos-15 died with
     * cwd not supported (Actions run 46740935056) and those tools never packed. */
    if (cwd) posix_spawn_file_actions_addchdir_np(&fa, cwd);
#else
    if (cwd) { snprintf(why, whyn, "proc: \"cwd\" is not supported on this host"); ok = 0; }
#endif
    fflush(stdout);
    fflush(stderr);
    /* the child starts with no signal blocked and the loader's signals at their defaults (the loader's own mask and
     * dispositions — vs-term.h blocks the terminal's signals in every thread and ignores SIGPIPE — are not a program's) */
    posix_spawnattr_t sa;
    sigset_t none, all;
    posix_spawnattr_init(&sa);
    sigemptyset(&none);
    sigemptyset(&all);
    for (int k = 0; k < 8; k++)
      sigaddset(&all, ((int[]) {SIGPIPE, SIGINT, SIGQUIT, SIGTERM, SIGHUP, SIGTSTP, SIGCONT, SIGWINCH})[k]);   /* parenthesized: darwin's sigaddset is a macro */
    posix_spawnattr_setsigmask(&sa, &none);
    posix_spawnattr_setsigdefault(&sa, &all);
    short saflags = POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF;
    jv *ses = jget(opts, "session");
    if (ses && ((ses->t == J_BOOL && ses->num) || (ses->t == J_NUM && ses->num))) {
      session = 1;
      saflags |= POSIX_SPAWN_SETPGROUP;
      posix_spawnattr_setpgroup(&sa, 0);
    }
    posix_spawnattr_setflags(&sa, saflags);
    if (ok) {
      int r = posix_spawnp(&pid, av[0], &fa, &sa, av, ev);
      if (r != 0) { snprintf(why, whyn, "proc: %s: %s", av[0], strerror(r)); ok = 0; }
    }
    posix_spawnattr_destroy(&sa);
    posix_spawn_file_actions_destroy(&fa);
  }
  if (fds[0] >= 0) close(fds[0]);
  for (int s = 1; s < 3; s++) if (fds[s] >= 0 && (!ok || !caps[s])) { close(fds[s]); fds[s] = -1; }
  free(av); free(ev); free(offs); free(envtext.p);
  for (int s = 0; s < 3; s++) k->ph[s] = -1;
  if (!ok) { for (int s = 0; s < 3; s++) if (keeps[s] >= 0) close(keeps[s]); return 0; }
  for (int s = 0; s < 3; s++) if (keeps[s] >= 0) k->ph[s] = sk_new_kind(keeps[s], 0, 0);
  k->pid = pid;
  k->pgrp = session;
  k->out_fd = fds[1];
  k->err_fd = fds[2];
  return 1;
}

/* the child's end as an answer value: {"id" …, "exit" …, "out" …, "err" …[, "signal" …]} */
static void proc_end(kid *k, int st, sbuf *v) {
  sb_s(v, "{\"id\":");
  sb_num(v, k->id);
  sb_s(v, ",\"exit\":");
  if (WIFEXITED(st)) sb_num(v, WEXITSTATUS(st));
  else sb_num(v, 128 + WTERMSIG(st));
  if (WIFSIGNALED(st)) { sb_s(v, ",\"signal\":"); sb_num(v, WTERMSIG(st)); }
  for (int s = 1; s < 3; s++) {
    int fd = s == 1 ? k->out_fd : k->err_fd;
    sb_s(v, s == 1 ? ",\"out\":" : ",\"err\":");
    if (fd < 0) { sb_s(v, "null"); continue; }
    sbuf b = {0};
    read_all(fd, &b);
    close(fd);
    sb_jstr(v, b.p, b.n);
    free(b.p);
  }
  sb_c(v, '}');
  k->pid = 0;
}

static void serve_proc(jv *rid, const char *verb, jv *args, size_t nargs) {
  char why[512] = "";
  if (!strcmp(verb, "run") || !strcmp(verb, "spawn")) {
    int slot = -1;
    for (int i = 0; i < NKIDS; i++) if (!KIDS[i].pid) { slot = i; break; }
    if (slot < 0) { answer_error(rid, "proc: too many children"); return; }
    kid *k = &KIDS[slot];
    if (!proc_start(nargs > 0 ? &args[0] : 0, nargs > 1 ? &args[1] : 0, k, !strcmp(verb, "spawn"), why, sizeof why)) { answer_error(rid, why); return; }
    k->id = KID_NEXT++;
    sbuf v = {0};
    if (!strcmp(verb, "spawn")) {
      sb_s(&v, "{\"id\":");
      sb_num(&v, k->id);
      for (int s = 0; s < 3; s++)
        if (k->ph[s] >= 0) { sb_s(&v, s == 0 ? ",\"in\":" : s == 1 ? ",\"out\":" : ",\"err\":"); sb_num(&v, k->ph[s]); }
      sb_c(&v, '}');
    } else {
      int st;
      while (waitpid(k->pid, &st, 0) < 0 && errno == EINTR) {}
      proc_end(k, st, &v);
    }
    answer_value(rid, v.p);
    free(v.p);
    return;
  }
  if (!strcmp(verb, "kill")) {
    int want = nargs > 0 && args[0].t == J_NUM ? (int) args[0].num : -1;
    int sig = nargs > 1 && args[1].t == J_NUM ? (int) args[1].num : SIGKILL;
    for (int i = 0; i < NKIDS; i++)
      if (KIDS[i].pid && KIDS[i].id == want) {
        if ((KIDS[i].pgrp ? killpg(KIDS[i].pid, sig) : kill(KIDS[i].pid, sig)) != 0) {
          snprintf(why, sizeof why, "proc: kill: %s", strerror(errno)); answer_error(rid, why); return;
        }
        answer_value(rid, "true");
        return;
      }
    answer_error(rid, "proc: no such child");
    return;
  }
  if (!strcmp(verb, "wait")) {
    jv *w = nargs > 0 ? &args[0] : 0;
    int want = w && w->t == J_NUM ? (int) w->num : 0, live = 0;
    for (int i = 0; i < NKIDS; i++) if (KIDS[i].pid && (!want || KIDS[i].id == want)) live++;
    if (!live) { answer_error(rid, want ? "proc: no such child" : "proc: no child to wait for"); return; }
    for (;;) {
      int st;
      pid_t p = -1;
      if (want) {
        for (int i = 0; i < NKIDS; i++) if (KIDS[i].pid && KIDS[i].id == want) p = KIDS[i].pid;
        p = waitpid(p, &st, 0);
      } else p = waitpid(-1, &st, 0);
      if (p < 0) { if (errno == EINTR) continue; answer_error(rid, "proc: wait failed"); return; }
      for (int i = 0; i < NKIDS; i++)
        if (KIDS[i].pid == p) {
          sbuf v = {0};
          proc_end(&KIDS[i], st, &v);
          answer_value(rid, v.p);
          free(v.p);
          return;
        }
      /* a child this table did not start (a grandchild reparented here): keep waiting */
    }
  }
  snprintf(why, sizeof why, "proc: no verb %s (run, spawn, wait, kill)", verb);
  answer_error(rid, why);
}

static void serve_java(jv *rid, const char *verb, jv *args, size_t nargs);   /* vs-bridge-java.h, after vs-module.h */

/* one frame's json (and its TAIL — vs.host THE WIRE: the n raw bytes after a `#n` frame's end, its op's last argument;
 * fetch's the one op that reads it — 0 and 0 for a frame with none) */
static void bridge_frame(const char *s, size_t n, const char *tail, size_t tail_n) {
  if (UPSTREAM < 0) { const char *u = getenv("VS_HOST_UPSTREAM"); UPSTREAM = u && !strcmp(u, "1"); }
  const char *p = s, *e = s + n;
  jv v;
  if (!jparse(&p, e, &v) || v.t != J_ARR || v.n < 3 || v.a[1].t != J_STR || v.a[2].t != J_STR) {
    fprintf(stderr, "vs-load: a bridge frame that is not [rid family verb arg …]: %.*s\n", (int) (n > 200 ? 200 : n), s);
    if (v.t == J_ARR) jfree(&v);
    return;
  }
  if (!strcmp(v.a[1].s, "proc")) serve_proc(&v.a[0], v.a[2].s, v.a + 3, v.n - 3);
  else if (!strcmp(v.a[1].s, "net")) serve_net(&v.a[0], v.a[2].s, v.a + 3, v.n - 3);
  else if (!strcmp(v.a[1].s, "fetch")) serve_fetch(&v.a[0], v.a[2].s, v.a + 3, v.n - 3, tail, tail_n);
  else if (!strcmp(v.a[1].s, "timer") && !(UPSTREAM && !strcmp(v.a[2].s, "alarm"))) serve_timer(&v.a[0], v.a[2].s, v.a + 3, v.n - 3);
  else if (!strcmp(v.a[1].s, "sql")) serve_sql(&v.a[0], v.a[2].s, v.a + 3, v.n - 3);
  else if (!strcmp(v.a[1].s, "java")) serve_java(&v.a[0], v.a[2].s, v.a + 3, v.n - 3);
  else if (UPSTREAM) {
    /* THE UPSTREAM: a family this host does not serve goes up — the frame verbatim on this process's stdout, to the
     * parent that started it (the simulator: inspect's workerd in VS, INSPECT-SIMULATOR-PLAN U3), whose answers and
     * events come back on this process's stdin, where the guest's fd 0 reads them when no answer of ours is queued.
     * VS_HOST_UPSTREAM=1 in this process's environment turns it on; the parent announces the families it serves
     * (--env VS_HOST_OPS=… after --host). Off, the frame is refused, as before. `timer alarm` goes up too: a Durable
     * Object's own alarm (vs.cf.worker/set-alarm!) is the object's host's, which delivers POST /__vs/alarm when due. */
    static const char pre[] = "\x1b_vshost ", post[] = "\x1b\\";
    sbuf f = {0};
    sb_put(&f, pre, sizeof pre - 1);
    if (tail) { char num[32]; snprintf(num, sizeof num, "#%zu ", tail_n); sb_s(&f, num); }   /* a tail goes up as it came */
    sb_put(&f, s, n);
    sb_put(&f, post, sizeof post - 1);
    if (tail) sb_put(&f, tail, tail_n);
    for (size_t at = 0; at < f.n;) { ssize_t w = write(1, f.p + at, f.n - at); if (w <= 0) break; at += (size_t) w; }
    free(f.p);
  } else {
    char why[300];
    snprintf(why, sizeof why, "no host serves op family :%s", v.a[1].s);
    answer_error(&v.a[0], why);
  }
  jfree(&v);
}

/* ---- the frame cutter over fd 1 ---- */
static const char FPFX[] = "\x1b_vshost ";
static int FST, FPM;  /* 0 bytes pass; 1 FPM bytes of the prefix seen; 2 in a frame; 3 in a frame, ESC seen; 4 in a
                       * frame's tail, FWANT bytes still to come */
static sbuf FBUF, FTAIL;
static size_t FWANT, FJSON;   /* FJSON: where the json starts in FBUF (after a `#n ` tail count) */
static void bridge_write(const uint8_t *p, size_t n) {
  sbuf out = {0};
  for (size_t i = 0; i < n; i++) {
    char c = (char) p[i];
    if (FST == 4) {   /* a tail: taken by count, as many bytes of this write as it still wants, in one copy */
      size_t k = n - i < FWANT ? n - i : FWANT;
      sb_put(&FTAIL, p + i, k);
      FWANT -= k;
      i += k - 1;
      if (!FWANT) {
        bridge_frame(FBUF.p + FJSON, FBUF.n - FJSON, FTAIL.p ? FTAIL.p : "", FTAIL.n);
        FBUF.n = FTAIL.n = 0;
        FST = 0;
      }
      continue;
    }
    switch (FST) {
      case 0:
        if (c == 0x1b) { FST = 1; FPM = 1; } else sb_c(&out, c);
        break;
      case 1:
        if (c == FPFX[FPM]) {
          if (++FPM == (int) sizeof FPFX - 1) { FST = 2; FBUF.n = 0; }
        } else {
          sb_put(&out, FPFX, (size_t) FPM);
          FST = 0;
          i--; /* this byte again, outside the prefix */
        }
        break;
      case 2:
        if (c == 0x1b) FST = 3; else sb_c(&FBUF, c);
        break;
      default:
        if (c == '\\') {
          if (out.n) { for (size_t at = 0; at < out.n;) { ssize_t w = write(1, out.p + at, out.n - at); if (w <= 0) break; at += (size_t) w; } out.n = 0; }
          if (FBUF.n && FBUF.p[0] == '#') {   /* `#n <json>`: n bytes of tail follow the frame's end */
            size_t q = 1, want = 0;
            while (q < FBUF.n && FBUF.p[q] >= '0' && FBUF.p[q] <= '9') want = want * 10 + (size_t) (FBUF.p[q++] - '0');
            if (q < FBUF.n && FBUF.p[q] == ' ') q++;
            FJSON = q;
            FTAIL.n = 0;
            if (want) { FWANT = want; FST = 4; break; }
            bridge_frame(FBUF.p + q, FBUF.n - q, "", 0);
          } else bridge_frame(FBUF.p ? FBUF.p : "", FBUF.n, 0, 0);
          FBUF.n = 0;
          FST = 0;
        } else {
          sb_c(&FBUF, 0x1b);
          if (c != 0x1b) { sb_c(&FBUF, c); FST = 2; }
        }
    }
  }
  for (size_t at = 0; at < out.n;) { ssize_t w = write(1, out.p + at, out.n - at); if (w <= 0) break; at += (size_t) w; }
  free(out.p);
}
