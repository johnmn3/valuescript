/*
 * vs-load — the loader for native modules (docs/chicory-selfhost/MODULES-SCOPE.md, M1; the C interface: vsmod.h).
 *
 *   vs-load [--dir <host>[::<guest>] | --env K=V | --inherit-env | --host | --term | --plain | --names <file>]...
 *           <module.so> <argv0> [args...]
 *
 * dlopen the module, read its vsmod_desc, own its memory and globals, bind each import by exact (module, name) and
 * signature, run its init, its start function and its `_start` export, and exit with the guest's code. It moves bytes
 * and indices and decides nothing a program means (dynamic-link ABI §3, the embedder rule).
 *
 * --host serves the vs.host bridge (vs-bridge.h: the proc family; vs-bridge-net.h: net, fetch, timer). --term is the
 * terminal host (raw mode, the byte pump, in-band events, the terminal restored on every exit), --plain keeps it cooked,
 * --names <file> turns a trap into THE TRAP REPORT (vs-term.h). WASI (wasi_snapshot_preview1): args, environ (--env,
 * --inherit-env; else empty), proc_exit, random_get, clock_time_get, poll_oneoff (clocks; fd subscriptions a real
 * poll(2)), and the file calls over an fd table — stdio, the --dir preopens, files and directories opened
 * under them (fd_read/write/pread/seek/close/fdstat_get/filestat_get/readdir/prestat_get/prestat_dir_name, path_open/
 * filestat_get/create_directory/unlink_file/remove_directory/rename). A path is resolved under its directory fd and
 * refused (ENOTCAPABLE) when absolute or holding a ".." component, so a guest reaches only its preopens. Any other WASI function whose
 * signature has a generic stub returns WASI's ENOSYS (52): the call exists, the capability does not. An import with no
 * binding refuses the load, named. A trap prints its cause and exits 134.
 */
#define _GNU_SOURCE
#include "vsmod.h"
#include <dlfcn.h>
#include <pthread.h>
#include <errno.h>
#include <setjmp.h>
#include <stdarg.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/mman.h>
#if defined(__linux__) || defined(__APPLE__)
#include <sys/random.h>
#if defined(__APPLE__)   /* R8 darwin: struct stat names its times st_*timespec there */
  #define st_mtim st_mtimespec
  #define st_atim st_atimespec
  #define st_ctim st_ctimespec
#endif
#endif

#define WASI "wasi_snapshot_preview1"
enum { E_SUCCESS = 0, E_BADF = 8, E_INVAL = 28, E_IO = 29, E_NOSYS = 52 };

typedef struct {
  int argc;
  char **argv;
} host;
static host H;

/* per guest thread: where a trap or proc_exit unwinds to, and the code it leaves */
typedef struct { jmp_buf exit_frame; int exit_code; char trap[256]; } thost;
/* A RUN THAT MAY STILL BE TAKEN BACK. The evaluator behind `vs -e` can find, with the line half run, that it needs what it has
 * not got (src/vs/repl/line.vs hand-on!); the line may be given to another route only while nothing of it has left the process.
 * So every host call is of one of two kinds (WASI_FNS): it reads or asks the time and changes nothing, or it says VS_EFFECT()
 * where it changes something out there or takes the user's input. test/vs/e_line_answers_test.vs names a call that
 * is of neither. A write to stdout or stderr is none: the line's caller has captured both (vs.c line_verdict). VS_FAULT() is at
 * a trap (vs-unit.c). */
static volatile int EFFECT;
#define VS_EFFECT() ((void) (EFFECT = 1))
#ifndef VS_FAULT
  #define VS_FAULT() ((void) 0)
#endif
/* a host that reports traps and refusals itself (the native embedder: X and L rows) turns the loader's stderr lines off */
static int QUIET_TRAPS;
/* --line: the guest runs a user's `vs -e` line. A name typed without a leading `/` is the working directory's (here_name), and
 * the exit says on stderr, behind the byte 1, whether the run had an effect */
static int LINE;
static int QUIET_REFUSALS;   /* --or-exec: a refusal is handled (another engine runs the call), not an error to print */
static void thread_exit(vs_inst *I, int code) __attribute__((noreturn));
static void thread_exit(vs_inst *I, int code) {
  thost *t = (thost *) I->thr->host;
  t->exit_code = code;
  longjmp(t->exit_frame, 1);
}

/* vs-term.h (included after the instances below): the terminal host (--term) and THE TRAP REPORT (--names) */
static const char *NAMES;
static void term_restore(void);
static int term_trap_here(const char *what);
static int term_trap(const char *what, void **bt, int nbt);
static void t_stderr(const uint8_t *p, size_t n);

/* ---- the loader's exports to modules (vsmod.h) ---- */
__attribute__((visibility("default"))) void vs_trap(vs_inst *I, const char *what) {
  thost *t = (thost *) I->thr->host;
  snprintf(t->trap, sizeof t->trap, "%s", what);
  VS_FAULT();
  if (!QUIET_TRAPS) {
    fflush(stdout);
    if (!(NAMES && term_trap_here(what))) fprintf(stderr, "vs-load: trap: %s\n", what);
  }
  thread_exit(I, 134);
}

/* Memories: each one an address window of VSMOD_WINDOW bytes reserved up front (PROT_NONE, no backing), its
 * committed prefix made readable and writable by a grow. The base never moves, so every instance that imports the
 * memory - and every thread - holds the same pointer for the memory's life; fresh anonymous pages are zero, as
 * memory.grow promises; an access past the committed size faults inside the window and is reported as Wasm's trap. */
typedef struct { uint8_t *lo, *hi; } window;
static window WIN[64];
static int NWIN;
static pthread_mutex_t MEM_MU = PTHREAD_MUTEX_INITIALIZER;

static vs_memory *memory_new(uint32_t initial, uint32_t max, int shared) {
  vs_memory *m = calloc(1, sizeof *m);
  if (!m) return 0;
  void *p = mmap(0, VSMOD_WINDOW, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
  if (p == MAP_FAILED) { free(m); return 0; }
  uint64_t size = (uint64_t) initial * VSMOD_PAGE;
  if (size && mprotect(p, size, PROT_READ | PROT_WRITE) != 0) { munmap(p, VSMOD_WINDOW); free(m); return 0; }
  m->base = p;
  m->size = size;
  m->pages = initial;
  m->max = max > 65536 ? 65536 : max;
  m->shared = shared;
  pthread_mutex_lock(&MEM_MU);
  if (NWIN < 64) WIN[NWIN++] = (window) {(uint8_t *) p, (uint8_t *) p + VSMOD_WINDOW};
  pthread_mutex_unlock(&MEM_MU);
  return m;
}

__attribute__((visibility("default"))) int32_t vs_memory_grow_idx(vs_inst *I, uint32_t midx, uint32_t delta) {
  vs_memory *m = I->memories[midx];
  pthread_mutex_lock(&MEM_MU);
  uint32_t prev = m->pages;
  int32_t r = (int32_t) prev;
  if (delta) {
    uint64_t size = ((uint64_t) prev + delta) * VSMOD_PAGE;
    if ((uint64_t) prev + delta > m->max || mprotect(m->base + m->size, size - m->size, PROT_READ | PROT_WRITE) != 0) r = -1;
    else {
      m->pages = prev + delta;
      __atomic_store_n(&m->size, size, __ATOMIC_SEQ_CST);
    }
  }
  pthread_mutex_unlock(&MEM_MU);
  return r;
}

__attribute__((visibility("default"))) int32_t vs_memory_grow(vs_inst *I, uint32_t delta) {
  return vs_memory_grow_idx(I, 0u, delta);
}

__attribute__((visibility("default"))) int32_t vs_table_grow(vs_inst *I, vs_table *t, uint32_t delta, const vs_ref *init) {
  (void) I;
  uint32_t prev = t->size;
  if ((uint64_t) prev + delta > t->max) return -1;
  if (delta == 0) return (int32_t) prev;
  const vs_ref **e = realloc((void *) t->e, ((size_t) prev + delta) * sizeof *e);
  if (!e) return -1;
  for (uint32_t k = 0; k < delta; k++) e[prev + k] = init;
  t->e = e;
  t->size = prev + delta;
  return (int32_t) prev;
}

/* Exceptions: an exception is allocated per throw and never freed (an exnref may outlive its catch; the simplest
 * owner). The try_table chain is the thread's, so a throw reaches the innermost handler whatever module set it; a
 * throw with no handler is a trap, as an uncaught Wasm exception ends the program. */
__attribute__((visibility("default"))) vs_exn *vs_exn_new(vs_inst *I, const vs_tag *tag, uint32_t n) {
  vs_exn *e = malloc(sizeof(vs_exn) + (size_t) n * sizeof(uint64_t));
  if (!e) vs_trap(I, "out of memory allocating an exception");
  e->tag = tag;
  e->n = n;
  return e;
}

__attribute__((visibility("default"))) void vs_throw(vs_inst *I, vs_exn *e) {
  vs_handler *h = I->thr->handlers;
  if (!h) {
    fflush(stdout);
    if (!QUIET_TRAPS) fprintf(stderr, "vs-load: uncaught exception\n");
    thread_exit(I, 1);   /* wasmtime 45 ends a run whose exception nothing caught with 1 (a trap: 134) — MEASURED */
  }
  I->thr->exn = e;
  longjmp(h->jb, 1);
}

/* memory.atomic.wait/notify: waiters park on one of 64 buckets hashed by address (a mutex, a condition and a list of
 * the addresses waiting there); notify wakes up to `count` waiters on its address. The value check is made under the
 * bucket's lock, so a notify between the check and the park cannot be missed. */
typedef struct waiter { const void *p; int woken; struct waiter *next; } waiter;
typedef struct { pthread_mutex_t mu; pthread_cond_t cv; waiter *head; } wbucket;
static wbucket WB[64];
static pthread_once_t WB_once = PTHREAD_ONCE_INIT;
static void wb_init(void) {
  for (int i = 0; i < 64; i++) { pthread_mutex_init(&WB[i].mu, 0); pthread_cond_init(&WB[i].cv, 0); WB[i].head = 0; }
}
static wbucket *wb_of(const void *p) { pthread_once(&WB_once, wb_init); return &WB[((uintptr_t) p >> 2) & 63]; }

static int32_t wait_on(wbucket *b, const void *p, int64_t timeout_ns) {
  waiter me = { p, 0, b->head };
  b->head = &me;
  struct timespec dl;
  if (timeout_ns >= 0) {
    clock_gettime(CLOCK_REALTIME, &dl);
    int64_t ns = dl.tv_nsec + timeout_ns % 1000000000;
    dl.tv_sec += (time_t) (timeout_ns / 1000000000 + ns / 1000000000);
    dl.tv_nsec = (long) (ns % 1000000000);
  }
  int timed_out = 0;
  while (!me.woken && !timed_out)
    timed_out = timeout_ns >= 0 ? pthread_cond_timedwait(&b->cv, &b->mu, &dl) == ETIMEDOUT
                                : (pthread_cond_wait(&b->cv, &b->mu), 0);
  if (!me.woken)
    for (waiter **w = &b->head; *w; w = &(*w)->next)
      if (*w == &me) { *w = me.next; break; }
  pthread_mutex_unlock(&b->mu);
  return me.woken ? 0 : 2;
}

__attribute__((visibility("default"))) int32_t vs_atomic_wait32(vs_inst *I, void *p, uint32_t expected, int64_t timeout_ns) {
  (void) I;
  wbucket *b = wb_of(p);
  pthread_mutex_lock(&b->mu);
  if (__atomic_load_n((uint32_t *) p, __ATOMIC_SEQ_CST) != expected) { pthread_mutex_unlock(&b->mu); return 1; }
  return wait_on(b, p, timeout_ns);
}

__attribute__((visibility("default"))) int32_t vs_atomic_wait64(vs_inst *I, void *p, uint64_t expected, int64_t timeout_ns) {
  (void) I;
  wbucket *b = wb_of(p);
  pthread_mutex_lock(&b->mu);
  if (__atomic_load_n((uint64_t *) p, __ATOMIC_SEQ_CST) != expected) { pthread_mutex_unlock(&b->mu); return 1; }
  return wait_on(b, p, timeout_ns);
}

__attribute__((visibility("default"))) int32_t vs_atomic_notify(vs_inst *I, void *p, uint32_t count) {
  (void) I;
  wbucket *b = wb_of(p);
  int32_t n = 0;
  pthread_mutex_lock(&b->mu);
  for (waiter **w = &b->head; *w && (uint32_t) n < count;) {
    if ((*w)->p == p) { (*w)->woken = 1; *w = (*w)->next; n++; }
    else w = &(*w)->next;
  }
  if (n) pthread_cond_broadcast(&b->cv);
  pthread_mutex_unlock(&b->mu);
  return n;
}

/* ---- guest memory helpers for the WASI calls ---- */
static int span(vs_inst *I, uint32_t a, uint64_t n) { return I->memory && (uint64_t) a + n <= I->memory->size; }
static void put32(vs_inst *I, uint32_t a, uint32_t v) { memcpy(I->mem + a, &v, 4); }
static void put64(vs_inst *I, uint32_t a, uint64_t v) { memcpy(I->mem + a, &v, 8); }
static uint32_t get32(vs_inst *I, uint32_t a) { uint32_t v; memcpy(&v, I->mem + a, 4); return v; }

/* ---- WASI ---- */
static int32_t w_args_sizes_get(vs_inst *I, int32_t argc_p, int32_t size_p) {
  uint32_t size = 0;
  for (int i = 0; i < H.argc; i++) size += (uint32_t) strlen(H.argv[i]) + 1;
  if (!span(I, (uint32_t) argc_p, 4) || !span(I, (uint32_t) size_p, 4)) return E_INVAL;
  put32(I, (uint32_t) argc_p, (uint32_t) H.argc);
  put32(I, (uint32_t) size_p, size);
  return E_SUCCESS;
}

static int32_t w_args_get(vs_inst *I, int32_t argv_p, int32_t buf_p) {
  uint32_t p = (uint32_t) argv_p, b = (uint32_t) buf_p;
  for (int i = 0; i < H.argc; i++) {
    uint32_t n = (uint32_t) strlen(H.argv[i]) + 1;
    if (!span(I, p, 4) || !span(I, b, n)) return E_INVAL;
    put32(I, p, b);
    memcpy(I->mem + b, H.argv[i], n);
    p += 4;
    b += n;
  }
  return E_SUCCESS;
}

#include "vs-bridge.h"

/* environ: what --env / --inherit-env / --host gave the guest (vs-bridge.h's GENV), else nothing, as wasmtime */
static int32_t w_environ_sizes_get(vs_inst *I, int32_t count_p, int32_t size_p) {
  uint32_t size = 0;
  for (int i = 0; i < GENVC; i++) size += (uint32_t) strlen(GENV[i]) + 1;
  if (!span(I, (uint32_t) count_p, 4) || !span(I, (uint32_t) size_p, 4)) return E_INVAL;
  put32(I, (uint32_t) count_p, (uint32_t) GENVC);
  put32(I, (uint32_t) size_p, size);
  return E_SUCCESS;
}

static int32_t w_environ_get(vs_inst *I, int32_t env_p, int32_t buf_p) {
  uint32_t p = (uint32_t) env_p, b = (uint32_t) buf_p;
  for (int i = 0; i < GENVC; i++) {
    uint32_t n = (uint32_t) strlen(GENV[i]) + 1;
    if (!span(I, p, 4) || !span(I, b, n)) return E_INVAL;
    put32(I, p, b);
    memcpy(I->mem + b, GENV[i], n);
    p += 4;
    b += n;
  }
  return E_SUCCESS;
}

static void w_proc_exit(vs_inst *I, int32_t code) { thread_exit(I, code); }

static int32_t w_random_get(vs_inst *I, int32_t buf, int32_t len) {
  if (!span(I, (uint32_t) buf, (uint32_t) len)) return E_INVAL;
  uint8_t *p = I->mem + (uint32_t) buf;
  for (uint32_t got = 0; got < (uint32_t) len;) {
    size_t n = (uint32_t) len - got < 256 ? (uint32_t) len - got : 256;
    if (getentropy(p + got, n) != 0) return E_IO;
    got += (uint32_t) n;
  }
  return E_SUCCESS;
}

static int32_t w_clock_time_get(vs_inst *I, int32_t id, int64_t precision, int32_t out) {
  (void) precision;
  struct timespec ts;
  clockid_t c = id == 0 ? CLOCK_REALTIME : id == 1 ? CLOCK_MONOTONIC : (clockid_t) -1;
  if (c == (clockid_t) -1) return E_INVAL;
  if (clock_gettime(c, &ts) != 0) return E_IO;
  if (!span(I, (uint32_t) out, 8)) return E_INVAL;
  put64(I, (uint32_t) out, (uint64_t) ts.tv_sec * 1000000000u + (uint64_t) ts.tv_nsec);
  return E_SUCCESS;
}

/* ---- the fd table: 0-2 the host's stdio, then the preopened directories (--dir host::guest), then opened files ---- */
enum { E_ACCES = 2, E_EXIST = 20, E_ISDIR = 31, E_LOOP = 32, E_NAMETOOLONG = 37, E_NOENT = 44, E_NOSPC = 51,
       E_NOTDIR = 54, E_NOTEMPTY = 55, E_PERM = 63, E_XDEV = 75, E_NOTCAPABLE = 76 };
#define NFD 1024
/* the mesh's workers share it: `used` is 0 free, 1 open, 2 one thread's while it fills or closes the slot, taken by
 * compare-and-swap (before, two threads that opened at once took one slot, and one's bytes went to the other's file) */
typedef struct { int used, host, is_dir; const char *pre; } wfd;
static wfd FD[NFD];

static int32_t werr(int e) {
  switch (e) {
    case ENOENT: return E_NOENT; case EEXIST: return E_EXIST; case EACCES: return E_ACCES; case ENOTDIR: return E_NOTDIR;
    case EISDIR: return E_ISDIR; case ENOTEMPTY: return E_NOTEMPTY; case EBADF: return E_BADF; case EINVAL: return E_INVAL;
    case ENOSPC: return E_NOSPC; case EPERM: return E_PERM; case ENAMETOOLONG: return E_NAMETOOLONG; case ELOOP: return E_LOOP;
    /* a rename across file systems: WASI's xdev, so a caller can fall back to a copy (it read E_IO before) */
    case EXDEV: return E_XDEV;
    default: return E_IO;
  }
}
static wfd *fdget(int32_t fd) { return fd >= 0 && fd < NFD && __atomic_load_n(&FD[fd].used, __ATOMIC_ACQUIRE) == 1 ? &FD[fd] : 0; }
static int fdtake(wfd *f, int from) { return __atomic_compare_exchange_n(&f->used, &from, 2, 0, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED); }
static int32_t fdnew(int host, int is_dir) {
  for (int k = 3; k < NFD; k++)
    if (fdtake(&FD[k], 0)) {
      FD[k].host = host; FD[k].is_dir = is_dir; FD[k].pre = 0;
      __atomic_store_n(&FD[k].used, 1, __ATOMIC_RELEASE);
      return k;
    }
  return -1;
}

/* A guest path, relative to a directory fd: copied out of guest memory and resolved lexically — "." and empty
 * components dropped, ".." taking back the component before it — and refused when it would leave the sandbox
 * (absolute, or a ".." above the directory itself), as wasmtime refuses an escape (ENOTCAPABLE) and allows a ".." that
 * stays inside (`a/../b` is `b`). "" is the directory itself. (Before 2026-11-24 any ".." component was refused:
 * reported by stream 5's build tools under `--dir /::/`.) */
static int32_t gpath(vs_inst *I, int32_t p, int32_t len, char *out, size_t cap) {
  if (!span(I, (uint32_t) p, (uint32_t) len)) return E_INVAL;
  if ((size_t) (uint32_t) len + 1 > cap) return E_NAMETOOLONG;
  memcpy(out, I->mem + (uint32_t) p, (uint32_t) len);
  out[(uint32_t) len] = 0;
  if (memchr(out, 0, (uint32_t) len)) return E_INVAL;
  if (out[0] == '/') return E_NOTCAPABLE;
  size_t w = 0;   /* the resolved path is written over out[0..w) as the components are read; w never passes the read */
  for (size_t r = 0; out[r];) {
    size_t n = 0;
    while (out[r + n] && out[r + n] != '/') n++;
    if (n == 0 || (n == 1 && out[r] == '.')) { /* "" or ".": nothing */ }
    else if (n == 2 && out[r] == '.' && out[r + 1] == '.') {
      if (w == 0) return E_NOTCAPABLE;                  /* above the directory */
      while (w > 0 && out[w - 1] != '/') w--;           /* drop the last component … */
      if (w > 0) w--;                                   /* … and its separator */
    } else {
      if (w) out[w++] = '/';
      memmove(out + w, out + r, n);
      w += n;
    }
    r += n + (out[r + n] == '/' ? 1 : 0);
  }
  out[w] = 0;
  if (!out[0]) { out[0] = '.'; out[1] = 0; }
  return E_SUCCESS;
}

static uint8_t ftype(mode_t m) {
  return S_ISDIR(m) ? 3 : S_ISREG(m) ? 4 : S_ISCHR(m) ? 2 : S_ISBLK(m) ? 1 : S_ISLNK(m) ? 7 : S_ISSOCK(m) ? 6 : 0;
}
static uint64_t tsns(struct timespec t) { return (uint64_t) t.tv_sec * 1000000000u + (uint64_t) t.tv_nsec; }
static void put_filestat(vs_inst *I, uint32_t b, const struct stat *st) {
  memset(I->mem + b, 0, 64);
  put64(I, b, (uint64_t) st->st_dev);
  put64(I, b + 8, (uint64_t) st->st_ino);
  I->mem[b + 16] = ftype(st->st_mode);
  put64(I, b + 24, (uint64_t) st->st_nlink);
  put64(I, b + 32, (uint64_t) st->st_size);
#ifdef __APPLE__
  put64(I, b + 40, tsns(st->st_atimespec)); put64(I, b + 48, tsns(st->st_mtimespec)); put64(I, b + 56, tsns(st->st_ctimespec));
#else
  put64(I, b + 40, tsns(st->st_atim)); put64(I, b + 48, tsns(st->st_mtim)); put64(I, b + 56, tsns(st->st_ctim));
#endif
}

/* iovec walk shared by read, write, pread: op moves up to len bytes at guest ptr, returns bytes moved or -1 */
typedef ssize_t (*iofn)(int fd, uint8_t *p, size_t n, int64_t *off);
static ssize_t io_rd(int fd, uint8_t *p, size_t n, int64_t *off) { (void) off; return read(fd, p, n); }
static ssize_t io_wr(int fd, uint8_t *p, size_t n, int64_t *off) { (void) off; return write(fd, p, n); }
static ssize_t io_prd(int fd, uint8_t *p, size_t n, int64_t *off) {
  ssize_t r = pread(fd, p, n, (off_t) *off);
  if (r > 0) *off += r;
  return r;
}
static ssize_t io_pwr(int fd, uint8_t *p, size_t n, int64_t *off) {
  ssize_t r = pwrite(fd, p, n, (off_t) *off);
  if (r > 0) *off += r;
  return r;
}
static int32_t iovs(vs_inst *I, int32_t fd, int32_t iov0, int32_t n, int32_t done_p, iofn op, int write_all, int64_t off) {
  wfd *f = fdget(fd);
  if (!f || f->is_dir) return f ? E_ISDIR : E_BADF;
  uint32_t total = 0;
  for (int32_t k = 0; k < n; k++) {
    uint32_t iov = (uint32_t) iov0 + 8u * (uint32_t) k;
    if (!span(I, iov, 8)) return E_INVAL;
    uint32_t ptr = get32(I, iov), len = get32(I, iov + 4);
    if (!span(I, ptr, len)) return E_INVAL;
    uint32_t got = 0;
    while (got < len) {
      ssize_t r = op(f->host, I->mem + ptr + got, len - got, &off);
      if (r < 0) { if (errno == EINTR) continue; return total ? (put32(I, (uint32_t) done_p, total), E_SUCCESS) : werr(errno); }
      if (r == 0) break;
      got += (uint32_t) r;
      if (!write_all) break;
    }
    total += got;
    if (got < len) break;
  }
  if (!span(I, (uint32_t) done_p, 4)) return E_INVAL;
  put32(I, (uint32_t) done_p, total);
  return E_SUCCESS;
}

/* --host: fd 1 goes through the frame cutter (vs-bridge.h) and fd 0 gives queued answers before the real stdin */
static int32_t bridge_iovs(vs_inst *I, int32_t iov0, int32_t n, int32_t done_p, int rd) {
  uint32_t total = 0;
  for (int32_t k = 0; k < n; k++) {
    uint32_t iov = (uint32_t) iov0 + 8u * (uint32_t) k;
    if (!span(I, iov, 8)) return E_INVAL;
    uint32_t ptr = get32(I, iov), len = get32(I, iov + 4);
    if (!span(I, ptr, len)) return E_INVAL;
    if (rd) {
      size_t got = ans_take(I->mem + ptr, len);
      total += (uint32_t) got;
      if (got < len) break;
    } else {
      bridge_write(I->mem + ptr, len);
      total += len;
    }
  }
  if (!span(I, (uint32_t) done_p, 4)) return E_INVAL;
  put32(I, (uint32_t) done_p, total);
  return E_SUCCESS;
}
static int32_t w_fd_write(vs_inst *I, int32_t fd, int32_t iov, int32_t n, int32_t p) {
  if (BRIDGE && fd == 1) { VS_EFFECT(); return bridge_iovs(I, iov, n, p, 0); }
  if (NAMES && fd == 2)   /* the report's "last lines on stderr" (vs-term.h) */
    for (int32_t k = 0; k < n; k++) {
      uint32_t v = (uint32_t) iov + 8u * (uint32_t) k;
      if (!span(I, v, 8) || !span(I, get32(I, v), get32(I, v + 4))) break;
      t_stderr(I->mem + get32(I, v), get32(I, v + 4));
    }
  return iovs(I, fd, iov, n, p, io_wr, 1, 0);
}
static int32_t w_fd_read(vs_inst *I, int32_t fd, int32_t iov, int32_t n, int32_t p) {
  if (BRIDGE && fd == 0 && ANS.n == ANS_AT && bridge_busy()) bridge_pump(-1);   /* an op outstanding: its answer */
  if (BRIDGE && fd == 0 && ANS.n > ANS_AT) return bridge_iovs(I, iov, n, p, 1);
  if (fd == 0) VS_EFFECT();
  return iovs(I, fd, iov, n, p, io_rd, 0, 0);
}
static int32_t w_fd_pread(vs_inst *I, int32_t fd, int32_t iov, int32_t n, int64_t off, int32_t p) {
  return iovs(I, fd, iov, n, p, io_prd, 1, off);
}
/* fd_pwrite: the mesh link (boot.vs lk_mesh_patch) rewrites a 5-byte LEB in bytes it has already written. Without it the
 * call met the iiili:i ENOSYS stub and the link died 74: MEASURED (2026-11-27, pair e901396bcb's own and two probe pairs)
 * every native-front compile under VS_LINK_MESH=1 wrote no threads module, so `vs run --workers N` ran on one thread */
static int32_t w_fd_pwrite(vs_inst *I, int32_t fd, int32_t iov, int32_t n, int64_t off, int32_t p) {
  VS_EFFECT();
  return iovs(I, fd, iov, n, p, io_pwr, 1, off);
}

static int32_t w_fd_seek(vs_inst *I, int32_t fd, int64_t off, int32_t whence, int32_t out) {
  wfd *f = fdget(fd);
  if (!f) return E_BADF;
  int wh = whence == 0 ? SEEK_SET : whence == 1 ? SEEK_CUR : whence == 2 ? SEEK_END : -1;
  if (wh < 0) return E_INVAL;
  off_t r = lseek(f->host, (off_t) off, wh);
  if (r < 0) return werr(errno);
  if (!span(I, (uint32_t) out, 8)) return E_INVAL;
  put64(I, (uint32_t) out, (uint64_t) r);
  return E_SUCCESS;
}

static int32_t w_fd_close(vs_inst *I, int32_t fd) {
  (void) I;
  wfd *f = fdget(fd);
  if (!f || !fdtake(f, 1)) return E_BADF;
  if (fd > 2) close(f->host);
  __atomic_store_n(&f->used, 0, __ATOMIC_RELEASE);
  return E_SUCCESS;
}

static int32_t w_fd_fdstat_get(vs_inst *I, int32_t fd, int32_t out) {
  wfd *f = fdget(fd);
  if (!f) return E_BADF;
  struct stat st;
  if (fstat(f->host, &st) != 0) return werr(errno);
  if (!span(I, (uint32_t) out, 24)) return E_INVAL;
  memset(I->mem + (uint32_t) out, 0, 24);
  I->mem[(uint32_t) out] = ftype(st.st_mode);
  put64(I, (uint32_t) out + 8, ~(uint64_t) 0);
  put64(I, (uint32_t) out + 16, ~(uint64_t) 0);
  return E_SUCCESS;
}

static int32_t w_fd_prestat_get(vs_inst *I, int32_t fd, int32_t out) {
  wfd *f = fdget(fd);
  if (!f || !f->pre) return E_BADF;
  if (!span(I, (uint32_t) out, 8)) return E_INVAL;
  memset(I->mem + (uint32_t) out, 0, 8);
  put32(I, (uint32_t) out + 4, (uint32_t) strlen(f->pre));
  return E_SUCCESS;
}

static int32_t w_fd_prestat_dir_name(vs_inst *I, int32_t fd, int32_t p, int32_t len) {
  wfd *f = fdget(fd);
  if (!f || !f->pre) return E_BADF;
  size_t n = strlen(f->pre);
  if ((uint32_t) len < n) return E_INVAL;
  if (!span(I, (uint32_t) p, n)) return E_INVAL;
  memcpy(I->mem + (uint32_t) p, f->pre, n);
  return E_SUCCESS;
}

static int32_t w_fd_filestat_get(vs_inst *I, int32_t fd, int32_t out) {
  wfd *f = fdget(fd);
  if (!f) return E_BADF;
  struct stat st;
  if (fstat(f->host, &st) != 0) return werr(errno);
  if (!span(I, (uint32_t) out, 64)) return E_INVAL;
  put_filestat(I, (uint32_t) out, &st);
  return E_SUCCESS;
}

#define DIRFD(fd) wfd *d_ = fdget(fd); if (!d_) return E_BADF; if (!d_->is_dir) return E_NOTDIR; int at_ = d_->host
#define GPATH(var, p, n) char var[4096]; { int32_t e_ = here_name(I, d_, p, n, var, sizeof var, &at_); if (e_) return e_; }
/* THE WORKING DIRECTORY'S NAMES (2026-12-25). A line's evaluator has the disk as `/`, and the kernel's rows drop a name's
 * leading slashes before they ask (program_runtime.vs ppath, wopen_in, f900_in: a preview1 path is relative to a preopen), so
 * `notes.txt` and `/notes.txt` came here as one. MEASURED: `vs -e '(spit "a.txt" "x")'` wrote /a.txt, and `(slurp "a.txt")` in
 * a project answered "No such file". The rows keep the difference in the pointer: a name typed without a slash is at the start
 * of the block it was copied to, which is 16-aligned, one typed with k slashes k bytes on. Such a name is the system's to read,
 * as every program's is: `..`, a symlink, a directory that is gone. The bare `/` cannot be told from `.` (the rows write `.` for
 * both) and is read as `.`. */
static int32_t here_name(vs_inst *I, const wfd *d, int32_t p, int32_t n, char *out, size_t cap, int *at) {
  if (!LINE || !d->pre || strcmp(d->pre, "/") || ((uint32_t) p & 15)) return gpath(I, p, n, out, cap);
  if (!span(I, (uint32_t) p, (uint32_t) n)) return E_INVAL;
  if ((size_t) (uint32_t) n + 1 > cap) return E_NAMETOOLONG;
  memcpy(out, I->mem + (uint32_t) p, (uint32_t) n);
  out[(uint32_t) n] = 0;
  if (memchr(out, 0, (uint32_t) n)) return E_INVAL;
  *at = AT_FDCWD;
  return E_SUCCESS;
}

static int32_t w_path_filestat_get(vs_inst *I, int32_t fd, int32_t flags, int32_t p, int32_t n, int32_t out) {
  DIRFD(fd);
  GPATH(path, p, n);
  struct stat st;
  if (fstatat(at_, path, &st, (flags & 1) ? 0 : AT_SYMLINK_NOFOLLOW) != 0) return werr(errno);
  if (!span(I, (uint32_t) out, 64)) return E_INVAL;
  put_filestat(I, (uint32_t) out, &st);
  return E_SUCCESS;
}

static int32_t w_path_open(vs_inst *I, int32_t fd, int32_t dirflags, int32_t p, int32_t n, int32_t oflags,
                           int64_t rights, int64_t rights_inh, int32_t fdflags, int32_t out) {
  (void) rights_inh;
  DIRFD(fd);
  GPATH(path, p, n);
  /* read/write from the rights as wasmtime's preview1 reads them: FD_READ|FD_READDIR read, FD_DATASYNC|FD_WRITE|
   * FD_ALLOCATE|FD_FILESTAT_SET_SIZE write */
  uint64_t r = (uint64_t) rights;
  int rd = (r & ((1u << 1) | (1u << 14))) != 0, wr = (r & ((1u << 0) | (1u << 6) | (1u << 8) | (1u << 22))) != 0;
  int fl = O_CLOEXEC | ((dirflags & 1) ? 0 : O_NOFOLLOW);
  if (oflags & 1) fl |= O_CREAT;
  if (oflags & 4) fl |= O_EXCL;
  if (oflags & 8) fl |= O_TRUNC;
  if (fdflags & 1) fl |= O_APPEND;
  if (wr || (fl & (O_CREAT | O_TRUNC))) VS_EFFECT();
  int h;
  if (oflags & 2) h = openat(at_, path, fl | O_DIRECTORY | O_RDONLY);
  else {
    h = openat(at_, path, fl | (wr ? (rd ? O_RDWR : O_WRONLY) : O_RDONLY), 0666);
    if (h < 0 && errno == EISDIR) h = openat(at_, path, (fl & ~(O_CREAT | O_EXCL | O_TRUNC)) | O_RDONLY | O_DIRECTORY);
  }
  if (h < 0) return werr(errno);
  struct stat st;
  fstat(h, &st);
  int32_t g = fdnew(h, S_ISDIR(st.st_mode));
  if (g < 0) { close(h); return E_NOSPC; }
  if (!span(I, (uint32_t) out, 4)) return E_INVAL;
  put32(I, (uint32_t) out, (uint32_t) g);
  return E_SUCCESS;
}

static int32_t w_path_create_directory(vs_inst *I, int32_t fd, int32_t p, int32_t n) {
  DIRFD(fd);
  GPATH(path, p, n);
  VS_EFFECT();
  return mkdirat(at_, path, 0777) ? werr(errno) : E_SUCCESS;
}
static int32_t w_path_unlink_file(vs_inst *I, int32_t fd, int32_t p, int32_t n) {
  DIRFD(fd);
  GPATH(path, p, n);
  VS_EFFECT();
  return unlinkat(at_, path, 0) ? werr(errno) : E_SUCCESS;
}
static int32_t w_path_remove_directory(vs_inst *I, int32_t fd, int32_t p, int32_t n) {
  DIRFD(fd);
  GPATH(path, p, n);
  VS_EFFECT();
  return unlinkat(at_, path, AT_REMOVEDIR) ? werr(errno) : E_SUCCESS;
}
static int32_t w_path_rename(vs_inst *I, int32_t fd, int32_t p, int32_t n, int32_t fd2, int32_t p2, int32_t n2) {
  DIRFD(fd);
  GPATH(from, p, n);
  int from_at = at_;
  d_ = fdget(fd2);
  if (!d_) return E_BADF;
  if (!d_->is_dir) return E_NOTDIR;
  at_ = d_->host;
  GPATH(to, p2, n2);
  VS_EFFECT();
  return renameat(from_at, from, at_, to) ? werr(errno) : E_SUCCESS;
}

/* fd_readdir: the cookie is the index of the next entry; each call re-reads the directory from its start (a fresh
 * handle on the same directory), writes whole 24-byte dirents and names until the buffer is full (the last one cut
 * short, as WASI allows: bufused == buf_len says there is more). */
static int32_t w_fd_readdir(vs_inst *I, int32_t fd, int32_t buf, int32_t len, int64_t cookie, int32_t used_p) {
  DIRFD(fd);
  if (!span(I, (uint32_t) buf, (uint32_t) len) || !span(I, (uint32_t) used_p, 4)) return E_INVAL;
  int h = openat(at_, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (h < 0) return werr(errno);
  DIR *dir = fdopendir(h);
  if (!dir) { close(h); return werr(errno); }
  uint32_t at = 0, cap = (uint32_t) len;
  uint64_t idx = 0;
  struct dirent *e;
  while (at < cap && (e = readdir(dir))) {
    if (idx++ < (uint64_t) cookie) continue;
    uint8_t ent[24];
    uint64_t next = idx, ino = (uint64_t) e->d_ino;
    uint32_t nl = (uint32_t) strlen(e->d_name);
    memset(ent, 0, 24);
    memcpy(ent, &next, 8);
    memcpy(ent + 8, &ino, 8);
    memcpy(ent + 16, &nl, 4);
    /* a file system that leaves d_type DT_UNKNOWN (some XFS, overlay and network mounts) gives the type by stat, as
     * wasmtime's does. REPORTED (Toby, 2026-11-27, box J's data disk): toolchain/records.wasm under vs-aot --host read
     * the records tree as empty — every entry typed 0, neither a directory to walk nor a file to read */
    unsigned char dt = e->d_type;
    if (dt == DT_UNKNOWN) {
      struct stat est;
      if (fstatat(h, e->d_name, &est, AT_SYMLINK_NOFOLLOW) == 0)
        dt = S_ISDIR(est.st_mode) ? DT_DIR : S_ISREG(est.st_mode) ? DT_REG : S_ISLNK(est.st_mode) ? DT_LNK
           : S_ISCHR(est.st_mode) ? DT_CHR : S_ISBLK(est.st_mode) ? DT_BLK : S_ISSOCK(est.st_mode) ? DT_SOCK : DT_UNKNOWN;
    }
    ent[20] = dt == DT_DIR ? 3 : dt == DT_REG ? 4 : dt == DT_LNK ? 7 : dt == DT_CHR ? 2
            : dt == DT_BLK ? 1 : dt == DT_SOCK ? 6 : 0;
    uint32_t k = cap - at < 24 ? cap - at : 24;
    memcpy(I->mem + (uint32_t) buf + at, ent, k);
    at += k;
    k = cap - at < nl ? cap - at : nl;
    memcpy(I->mem + (uint32_t) buf + at, e->d_name, k);
    at += k;
  }
  closedir(dir);
  put32(I, (uint32_t) used_p, at);
  return E_SUCCESS;
}

/* poll_oneoff: clock subscriptions alone sleep until the earliest deadline and report it. With fd subscriptions it is
 * a real wait: poll(2) on the fds' host descriptors until one is ready (each reported, with HANGUP at end of input) or
 * the earliest clock passes (that clock reported). Under --host, fd 0's read is the bridge's: ready at once while an
 * answer is queued; while an op is outstanding the wait runs the bridge's loop (vs-bridge-net.h) until one is. */
static int32_t w_poll_oneoff(vs_inst *I, int32_t in, int32_t out, int32_t nsubs, int32_t nev_p) {
  if (nsubs <= 0) return E_INVAL;
  if (!span(I, (uint32_t) in, 48u * (uint32_t) nsubs) || !span(I, (uint32_t) out, 32u * (uint32_t) nsubs)
      || !span(I, (uint32_t) nev_p, 4)) return E_INVAL;
  int any_fd = 0, best = -1, bridge0 = 0;
  uint64_t best_ns = 0;
  for (int32_t k = 0; k < nsubs; k++) {
    uint32_t s = (uint32_t) in + 48u * (uint32_t) k;
    uint8_t tag = I->mem[s + 8];
    if (tag != 0) {
      any_fd = 1;
      if (BRIDGE && tag == 1 && get32(I, s + 16) == 0) bridge0 = 1;
      continue;
    }
    uint32_t id; uint64_t to; uint16_t fl;
    memcpy(&id, I->mem + s + 16, 4); memcpy(&to, I->mem + s + 24, 8); memcpy(&fl, I->mem + s + 40, 2);
    if (fl & 1) { /* absolute */
      struct timespec now;
      clock_gettime(id == 0 ? CLOCK_REALTIME : CLOCK_MONOTONIC, &now);
      uint64_t t = tsns(now);
      to = to > t ? to - t : 0;
    }
    if (best < 0 || to < best_ns) { best = k; best_ns = to; }
  }
  if (!any_fd && best >= 0 && best_ns) {
    struct timespec ts = { (time_t) (best_ns / 1000000000u), (long) (best_ns % 1000000000u) };
    while (nanosleep(&ts, &ts) != 0 && errno == EINTR) {}
  }
  /* the fd subscriptions' readiness: 0 not ready, else 1 + (1 at end of input / hang-up); a bad fd is ready with
   * its error */
  uint8_t *ready = any_fd ? calloc((size_t) nsubs, 1) : 0;
  uint16_t *err = any_fd ? calloc((size_t) nsubs, sizeof *err) : 0;
  int nready = 0;
  if (any_fd) {
    int64_t wait_ms = best < 0 ? -1 : (int64_t) ((best_ns + 999999) / 1000000);
    if (bridge0 && ANS.n == ANS_AT && bridge_busy()) { bridge_pump(wait_ms < 0 ? -1 : (double) best_ns / 1e6); wait_ms = 0; }
    struct pollfd *pf = calloc((size_t) nsubs, sizeof *pf);
    int *of = calloc((size_t) nsubs, sizeof *of), np = 0;
    for (int32_t k = 0; k < nsubs; k++) {
      uint32_t s = (uint32_t) in + 48u * (uint32_t) k;
      uint8_t tag = I->mem[s + 8];
      if (tag == 0) continue;
      int32_t fd = (int32_t) get32(I, s + 16);
      wfd *f = fdget(fd);
      if (bridge0 && fd == 0 && tag == 1 && ANS.n > ANS_AT) { ready[k] = 1; nready++; continue; }
      /* while an op is outstanding fd 0 is the bridge's (fd_read would wait for its answer): the real stdin's state —
       * at its end under a closed or /dev/null stdin — is not its readiness. MEASURED 2026-12-05 (the TeaVM sister's
       * probe, src/engine/sister-c): a timed wait on fd 0 came back ready from stdin's EOF, the guest's read then
       * blocked in the bridge's loop past its timer, and the fiber that timer woke never ran. */
      if (bridge0 && fd == 0 && tag == 1 && bridge_busy()) continue;
      if (!f) { ready[k] = 1; err[k] = E_BADF; nready++; continue; }
      pf[np] = (struct pollfd) {f->host, (short) (tag == 1 ? POLLIN : POLLOUT), 0};
      of[np++] = k;
    }
    if (np) {
      int r;
      while ((r = poll(pf, (nfds_t) np, nready ? 0 : wait_ms > INT32_MAX ? INT32_MAX : (int) wait_ms)) < 0 && errno == EINTR) {}
      for (int q = 0; r > 0 && q < np; q++)
        if (pf[q].revents) { ready[of[q]] = (pf[q].revents & (POLLHUP | POLLERR)) ? 2 : 1; nready++; }
    }
    free(pf);
    free(of);
  }
  uint32_t ne = 0;
  for (int32_t k = 0; k < nsubs; k++) {
    uint32_t s = (uint32_t) in + 48u * (uint32_t) k;
    uint8_t tag = I->mem[s + 8];
    if (tag == 0 ? (nready || k != best) : !ready[k]) continue;
    uint32_t e = (uint32_t) out + 32u * ne++;
    memset(I->mem + e, 0, 32);
    memcpy(I->mem + e, I->mem + s, 8);
    I->mem[e + 10] = tag;
    if (tag != 0) {
      uint16_t ev = err[k], hup = ready[k] == 2 ? 1 : 0;
      memcpy(I->mem + e + 8, &ev, 2);
      put64(I, e + 16, 1);
      memcpy(I->mem + e + 24, &hup, 2);
    }
  }
  free(ready);
  free(err);
  put32(I, (uint32_t) nev_p, ne);
  return E_SUCCESS;
}

/* generic ENOSYS stubs, one per signature shape */
static int32_t nosys_i(vs_inst *I, int32_t a) { (void) I; (void) a; return E_NOSYS; }
static int32_t nosys_ii(vs_inst *I, int32_t a, int32_t b) { (void) I; (void) a; (void) b; return E_NOSYS; }
static int32_t nosys_iii(vs_inst *I, int32_t a, int32_t b, int32_t c) { (void) I; (void) a; (void) b; (void) c; return E_NOSYS; }
static int32_t nosys_iiii(vs_inst *I, int32_t a, int32_t b, int32_t c, int32_t d) {
  (void) I; (void) a; (void) b; (void) c; (void) d; return E_NOSYS;
}
static int32_t nosys_iiiii(vs_inst *I, int32_t a, int32_t b, int32_t c, int32_t d, int32_t e) {
  (void) I; (void) a; (void) b; (void) c; (void) d; (void) e; return E_NOSYS;
}
static int32_t nosys_iiiiii(vs_inst *I, int32_t a, int32_t b, int32_t c, int32_t d, int32_t e, int32_t f) {
  (void) I; (void) a; (void) b; (void) c; (void) d; (void) e; (void) f; return E_NOSYS;
}
static int32_t nosys_iiili(vs_inst *I, int32_t a, int32_t b, int32_t c, int64_t d, int32_t e) {
  (void) I; (void) a; (void) b; (void) c; (void) d; (void) e; return E_NOSYS;
}
static int32_t nosys_ilii(vs_inst *I, int32_t a, int64_t b, int32_t c, int32_t d) {
  (void) I; (void) a; (void) b; (void) c; (void) d; return E_NOSYS;
}
static int32_t nosys_iiiiillii(vs_inst *I, int32_t a, int32_t b, int32_t c, int32_t d, int32_t e, int64_t f,
                               int64_t g, int32_t h, int32_t i) {
  (void) I; (void) a; (void) b; (void) c; (void) d; (void) e; (void) f; (void) g; (void) h; (void) i; return E_NOSYS;
}

/* kind: 'q' QUIET, a call that reads or asks the time and changes nothing out there; 'e' one that can, and its function says
 * VS_EFFECT() where it does (above). A row without a kind binds in no `--line` run */
typedef struct { const char *name, *sig; void *fn; char kind; } binding;
static const binding WASI_FNS[] = {
  {"args_sizes_get", "ii:i", (void *) w_args_sizes_get, 'q'},
  {"args_get", "ii:i", (void *) w_args_get, 'q'},
  {"environ_sizes_get", "ii:i", (void *) w_environ_sizes_get, 'q'},
  {"environ_get", "ii:i", (void *) w_environ_get, 'q'},
  {"fd_write", "iiii:i", (void *) w_fd_write, 'e'},
  {"fd_read", "iiii:i", (void *) w_fd_read, 'e'},
  {"proc_exit", "i:", (void *) w_proc_exit, 'q'},
  {"random_get", "ii:i", (void *) w_random_get, 'q'},
  {"clock_time_get", "ili:i", (void *) w_clock_time_get, 'q'},
  {"fd_close", "i:i", (void *) w_fd_close, 'q'},
  {"fd_fdstat_get", "ii:i", (void *) w_fd_fdstat_get, 'q'},
  {"fd_prestat_get", "ii:i", (void *) w_fd_prestat_get, 'q'},
  {"fd_prestat_dir_name", "iii:i", (void *) w_fd_prestat_dir_name, 'q'},
  {"fd_filestat_get", "ii:i", (void *) w_fd_filestat_get, 'q'},
  {"fd_pread", "iiili:i", (void *) w_fd_pread, 'q'},
  {"fd_pwrite", "iiili:i", (void *) w_fd_pwrite, 'e'},
  {"fd_seek", "ilii:i", (void *) w_fd_seek, 'q'},
  {"fd_readdir", "iiili:i", (void *) w_fd_readdir, 'q'},
  {"path_open", "iiiiillii:i", (void *) w_path_open, 'e'},
  {"path_filestat_get", "iiiii:i", (void *) w_path_filestat_get, 'q'},
  {"path_create_directory", "iii:i", (void *) w_path_create_directory, 'e'},
  {"path_unlink_file", "iii:i", (void *) w_path_unlink_file, 'e'},
  {"path_remove_directory", "iii:i", (void *) w_path_remove_directory, 'e'},
  {"path_rename", "iiiiii:i", (void *) w_path_rename, 'e'},
  {"poll_oneoff", "iiii:i", (void *) w_poll_oneoff, 'q'},
};
static const binding NOSYS[] = {
  {0, "i:i", (void *) nosys_i}, {0, "ii:i", (void *) nosys_ii}, {0, "iii:i", (void *) nosys_iii},
  {0, "iiii:i", (void *) nosys_iiii}, {0, "iiiii:i", (void *) nosys_iiiii}, {0, "iiiiii:i", (void *) nosys_iiiiii},
  {0, "iiili:i", (void *) nosys_iiili}, {0, "ilii:i", (void *) nosys_ilii},
  {0, "iiiiillii:i", (void *) nosys_iiiiillii},
};

/* A load refused before the guest's first instruction — the object will not open, its ABI is another, an import has
 * no binding, its memory cannot be reserved — is written to the file VS_LOAD_REFUSAL names (when set), so a launcher
 * can hand the call to another engine with nothing run (an exit code cannot say it: a program may exit 70 or 71). */
static void refused(const char *fmt, ...) {
  char b[512];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(b, sizeof b, fmt, ap);
  va_end(ap);
  if (!QUIET_TRAPS && !QUIET_REFUSALS) fprintf(stderr, "vs-load: %s\n", b);
  const char *f = getenv("VS_LOAD_REFUSAL");
  FILE *o = f && *f ? fopen(f, "a") : 0;
  if (o) { fprintf(o, "refused %s%s\n", b, QUIET_REFUSALS ? " -> --or-exec" : ""); fclose(o); }
}

/* ---- modules and instances (ABI 3) ---- */
typedef struct module {
  const char *path;
  void *so;
  const vsmod_desc *d;
  uint32_t *hx, hcap;              /* export names, open-addressed: index + 1 into d->exports, 0 empty */
} module;

static uint32_t strhash(const char *s) {
  uint32_t h = 2166136261u;
  for (; *s; s++) h = (h ^ (uint8_t) *s) * 16777619u;
  return h;
}

#ifdef VS_LOAD_LINKED
/* THE LINKED LOADER (docs/release/DISTRIBUTION.md, R4): this file compiled with -DVS_LOAD_LINKED and linked with one
 * module's objects (vs-aot --objects) is that program as one executable — no dlopen, the module's vsmod_describe
 * resolved at link time; `cc -static` makes it the static shape, a plain link the dynamic one */
const vsmod_desc *vsmod_describe(void);
#endif
static module *module_open(const char *path) {
#ifdef VS_LOAD_LINKED
  void *so = 0;
  vsmod_describe_fn describe = vsmod_describe;
#else
  void *so = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  if (!so) { refused("dlopen: %s", dlerror()); return 0; }
  vsmod_describe_fn describe = (vsmod_describe_fn) dlsym(so, "vsmod_describe");
  if (!describe) { refused("%s exports no vsmod_describe", path); return 0; }
#endif
  const vsmod_desc *d = describe();
  if (d->abi != VSMOD_ABI) { refused("%s: module ABI %u, loader ABI %u", path, d->abi, VSMOD_ABI); return 0; }
  module *m = calloc(1, sizeof *m);
  m->path = path;
  m->so = so;
  m->d = d;
  m->hcap = 16;
  while (m->hcap < 2 * d->nexports + 2) m->hcap <<= 1;
  m->hx = calloc(m->hcap, sizeof *m->hx);
  for (uint32_t k = 0; k < d->nexports; k++)
    for (uint32_t h = strhash(d->exports[k].name) & (m->hcap - 1);; h = (h + 1) & (m->hcap - 1))
      if (!m->hx[h]) { m->hx[h] = k + 1; break; }
  return m;
}

static const vsmod_export *export_find(const module *m, const char *name) {
  for (uint32_t h = strhash(name) & (m->hcap - 1); m->hx[h]; h = (h + 1) & (m->hcap - 1))
    if (!strcmp(m->d->exports[m->hx[h] - 1].name, name)) return &m->d->exports[m->hx[h] - 1];
  return 0;
}

/* a function of an instance, by index, as a ref */
static const vs_ref *func_ref(const module *m, const vs_inst *I, uint32_t f) {
  return f < m->d->nfuncs_imported ? &I->fimp[f] : &I->frefs[f - m->d->nfuncs_imported];
}

/* The instances imports may name: a module name -> (module, instance). Resolution by exact (module, name, kind,
 * signature); the dynamic-link ABI's further classes (§3: c.<name>, leg rows, leaf globals) are the resolver's. */
typedef struct { const char *name; module *m; vs_inst *I; } provider;
static provider PROV[64];
static int NPROV;

static const provider *provider_of(const char *name) {
  for (int k = 0; k < NPROV; k++) if (!strcmp(PROV[k].name, name)) return &PROV[k];
  return 0;
}

static void *wasi_fn(const vsmod_import *im) {
  if (strcmp(im->module, WASI) != 0) return 0;
  for (size_t k = 0; k < sizeof WASI_FNS / sizeof *WASI_FNS; k++)
    if (!strcmp(WASI_FNS[k].name, im->name)) return strcmp(WASI_FNS[k].sig, im->sig) || (LINE && !WASI_FNS[k].kind) ? 0 : WASI_FNS[k].fn;
  for (size_t k = 0; k < sizeof NOSYS / sizeof *NOSYS; k++)
    if (!strcmp(NOSYS[k].sig, im->sig)) return NOSYS[k].fn;
  return 0;
}

static void *vsmodule_fn(const vsmod_import *im);   /* vs-module.h: the vs.module imports (load, call, free) */
static int bind_import(const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx) {
  const provider *p = provider_of(im->module);
  const vsmod_export *ex = p ? export_find(p->m, im->name) : 0;
  if (ex && ex->kind != im->kind) ex = 0;
  switch (im->kind) {
    case VSMOD_FUNC: {
      uint64_t code = vs_sigcode(im->sig);
      if (ex) {
        const vs_ref *r = func_ref(p->m, p->I, ex->index);
        if (r->sig != code) { fprintf(stderr, "vs-load: %s.%s: signature mismatch\n", im->module, im->name); return 0; }
        I->fimp[kidx] = *r;
        return 1;
      }
      void *fn = wasi_fn(im);
      if (!fn && !LINE) fn = vsmodule_fn(im);   /* a module loaded and run is no call of a kind (WASI_FNS) */
      if (!fn) return 0;
      I->fimp[kidx] = (vs_ref) {code, fn, I};
      return 1;
    }
    case VSMOD_GLOBAL:
      if (!ex) return 0;
      /* a global binds only to its own type and mutability, as wasmtime refuses "global types incompatible" */
      if (strcmp(p->m->d->gsigs[ex->index], im->sig) != 0) return 0;
      I->gimp[kidx] = ex->index < p->m->d->nglobals_imported ? p->I->gimp[ex->index]
                                                            : p->I->globals + (ex->index - p->m->d->nglobals_imported);
      return 1;
    case VSMOD_TABLE:
      if (!ex) return 0;
      I->tables[kidx] = p->I->tables[ex->index];
      return 1;
    case VSMOD_TAG:
      if (!ex) return 0;
      I->tags[kidx] = p->I->tags[ex->index];
      return 1;
    case VSMOD_MEMORY:
      if (ex) {
        I->memories[kidx] = p->I->memories[ex->index];
        if (kidx == 0) I->memory = I->memories[0];
        return 1;
      }
      /* no provider: the embedder creates the memory with the import's own limits (the session copy's case,
       * dynamic-link ABI §5) */
      I->memories[kidx] = memory_new(m->d->mem_initials[kidx], m->d->mem_maxes[kidx], m->d->mem_shareds[kidx]);
      if (kidx == 0) I->memory = I->memories[0];
      return I->memories[kidx] != 0;
  }
  return 0;
}

static void *zalloc(size_t n, size_t sz) { return calloc(n ? n : 1, sz); }

/* the binder an instantiation resolves each import with: 1 bound, 0 refused, with the reason in *why when it has one
 * (the default: bind_import's exact-name rule; a host with more classes of import — the native embedder's §3
 * resolver — passes its own) */
typedef int (*binder_fn)(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why);
static int default_binder(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why) {
  (void) ctx;
  (void) why;
  return bind_import(m, I, im, kidx);
}

static vs_inst *instantiate_with(const module *m, vs_thread *thr, binder_fn bind, void *ctx, char **why) {
  const vsmod_desc *d = m->d;
  vs_inst *I = zalloc(1, sizeof *I);
  I->thr = thr;
  uint32_t nfi = d->nfuncs_imported, ngi = d->nglobals_imported;
  I->fimp = zalloc(nfi, sizeof *I->fimp);
  I->frefs = zalloc(d->nfuncs - nfi, sizeof *I->frefs);
  for (uint32_t i = 0; i < d->nfuncs - nfi; i++) I->frefs[i] = (vs_ref) {d->fsigs[nfi + i], d->funcs[i], I};
  I->globals = zalloc(d->nglobals - ngi, sizeof *I->globals);
  I->gimp = zalloc(ngi, sizeof *I->gimp);
  I->tables = zalloc(d->ntables, sizeof *I->tables);
  for (uint32_t t = d->ntables_imported; t < d->ntables; t++) {
    vs_table *tb = zalloc(1, sizeof *tb);
    tb->size = d->table_min[t];
    tb->max = d->table_max[t];
    tb->e = zalloc(tb->size, sizeof *tb->e);
    I->tables[t] = tb;
  }
  I->tags = zalloc(d->ntags, sizeof *I->tags);
  for (uint32_t t = d->ntags_imported; t < d->ntags; t++) {
    vs_tag *tg = zalloc(1, sizeof *tg);
    tg->nvals = d->tag_nvals[t];
    I->tags[t] = tg;
  }
  I->dropped = zalloc(d->ndata, 1);
  I->edropped = zalloc(d->nelem, 1);
  I->nmemories = d->nmemories;
  I->memories = zalloc(d->nmemories, sizeof *I->memories);
  for (uint32_t mm = d->nmemories_imported; mm < d->nmemories; mm++) {
    if (!(I->memories[mm] = memory_new(d->mem_initials[mm], d->mem_maxes[mm], d->mem_shareds[mm]))) {
      if (why) *why = strdup("cannot reserve its memory");
      refused("%s: cannot reserve its memory", m->path);
      return 0;
    }
  }
  uint32_t kix[5] = {0, 0, 0, 0, 0};
  for (uint32_t k = 0; k < d->nimports; k++) {
    const vsmod_import *im = &d->imports[k];
    char *w = 0;
    if (!bind(ctx, m, I, im, kix[im->kind]++, &w)) {
      if (w) refused("%s", w);
      else refused("unresolved import %s.%s (%s)", im->module, im->name, im->sig);
      if (why) *why = w ? w : strdup("unresolved import");
      else free(w);
      return 0;   /* (an instance refused is not freed: its host ends, or reports and goes on) */
    }
  }
  I->memory = d->nmemories ? I->memories[0] : 0;
  I->mem = I->memory ? I->memory->base : 0;
  I->host = &H;
  return I;
}

static vs_inst *instantiate(const module *m, vs_thread *thr) { return instantiate_with(m, thr, default_binder, 0, 0); }

/* --image <file>: THE NATIVE -e SNAPSHOT (r8-native-snap). The file is memory 0 as the snapshot left it
 * (eval-snap bake-image: the dump, [0, n) then the mutable globals block), mapped MAP_PRIVATE over the committed
 * memory after the module's init: copy-on-write, so a run pays only for the pages it touches. Holes in a sparse
 * file read as zero pages. macOS: the same mmap. Windows: snap_run keeps wasmtime for now. */
#ifndef _WIN32
static const char *IMAGE, *IMAGE_HOT;
static int image_map(vs_inst *I) {
  int fd = open(IMAGE, O_RDONLY | O_CLOEXEC);
  struct stat st;
  if (fd < 0 || fstat(fd, &st) != 0) { if (fd >= 0) close(fd); return 0; }
  uint64_t pg = (uint64_t) sysconf(_SC_PAGESIZE), len = ((uint64_t) st.st_size + pg - 1) / pg * pg;
  if (!I->memory || len > I->memory->size) { close(fd); errno = EFBIG; return 0; }
  void *r = len ? mmap(I->mem, (size_t) len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0) : I->mem;
  close(fd);
  if (r != (void *) I->mem) return 0;
  /* --image-hot: write-fault each listed page first so the kernel does not fault-around 15 neighbours (Linux). */
  FILE *h = IMAGE_HOT ? fopen(IMAGE_HOT, "r") : 0;
  char ln[64];
  while (h && fgets(ln, sizeof ln, h)) {
    uint64_t o = strtoull(ln, 0, 16);
    if (o < len) __atomic_fetch_or(I->mem + o, 0, __ATOMIC_RELAXED);
  }
  if (h) fclose(h);
  return 1;
}
#endif

typedef struct { const module *m; vs_inst *I; } run_args;
static run_args RUN;
static vs_thread MAIN_THR;
static thost MAIN_TH;
static pthread_t GUEST;   /* the thread the guest runs on */

#include "vs-term.h"
#include "vs-module.h"

static double now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static double T0, T_DL, T_INIT, T_END;

static void *run_guest(void *unused) {
  (void) unused;
  /* the alternate signal stack is per thread: this one, where the guest's frames are */
  static uint8_t gstack[1 << 16];
  stack_t ss = { .ss_sp = gstack, .ss_size = sizeof gstack, .ss_flags = 0 };
  sigaltstack(&ss, 0);
  const vsmod_desc *d = RUN.m->d;
  vs_inst *I = RUN.I;
  GUEST = pthread_self();
  if (setjmp(MAIN_TH.exit_frame) == 0) {
    if (d->init) d->init(I);
#ifndef _WIN32
    if (IMAGE && !image_map(I)) {
      fprintf(stderr, "vs-load: --image %s: %s\n", IMAGE, strerror(errno));
      MAIN_TH.exit_code = 70;
      return 0;
    }
#endif
    T_INIT = now_ms();
    if (d->start >= 0) {
      const vs_ref *r = func_ref(RUN.m, I, (uint32_t) d->start);
      ((void (*)(vs_inst *)) r->fn)(r->inst);
    }
    const vsmod_export *ex = export_find(RUN.m, "_start");
    if (ex && ex->kind == VSMOD_FUNC) {
      const vs_ref *r = func_ref(RUN.m, I, ex->index);
      if (r->sig == vs_sigcode(":")) ((void (*)(vs_inst *)) r->fn)(r->inst);
    }
    MAIN_TH.exit_code = 0;
  }
  T_END = now_ms();
  return 0;
}

/* --line's word on the way out: whether the run had an effect outside this process */
static void line_says(void) {
  static const char said[] = "\001vs-effect\n";
  if (LINE && EFFECT && write(2, said, sizeof said - 1) < 0) {}
}

/* A fault inside a memory's window is a guest access past its committed size: Wasm's out-of-bounds trap. Any other
 * is the guest's stack overflowing onto its guard page (or a native fault): reported as wasmtime names it. */
static void on_segv(int sig, siginfo_t *si, void *uc) {
  (void) sig;
  (void) uc;
  const uint8_t *a = (const uint8_t *) si->si_addr;
  int oob = 0;
  VS_FAULT();
  for (int k = 0; k < NWIN; k++) if (a >= WIN[k].lo && a < WIN[k].hi) oob = 1;
  static const char m1[] = "vs-load: trap: out of bounds memory access\n";
  static const char m2[] = "vs-load: trap: call stack exhausted (or a native fault)\n";
  fflush(stdout);
  if (NAMES) {   /* THE TRAP REPORT (vs-term.h), the frames read through the signal's own frame */
    void *bt[256];
    int n = backtrace(bt, 256);
    if (term_trap(oob ? "out of bounds memory access" : "call stack exhausted", bt, n)) _exit(134);
  }
  term_restore();
  if (oob ? write(2, m1, sizeof m1 - 1) : write(2, m2, sizeof m2 - 1)) {}
#ifdef VSRT_INPROC
  /* the launcher runs the line in its own process and still has another route for it (vs.c snap_inproc): the guest's thread
   * ends here, the launcher does not. MEASURED before (2026-12-25): a line whose recursion never ends exited 134 there with
   * nothing said, its message in the capture that died with it */
  if (LINE && pthread_equal(pthread_self(), GUEST)) {
    MAIN_TH.exit_code = 134;
    longjmp(MAIN_TH.exit_frame, 1);
  }
#endif
  line_says();
  _exit(134);
}

static void on_host_signal(int s) {
  proc_signal_kids(SIGINT, SIGKILL);
  proc_kill_tree();            /* and their descendants, a group of their own included: THE TREE (vs-bridge.h) */
  _exit(128 + s);
}

/* VSRT_NO_MAIN: another host (the native embedder, the interpreter tier) includes this file for its runtime —
 * memories, tables, exceptions, wait/notify, WASI, instantiation — and brings its own main */
#if !defined(VSRT_NO_MAIN) || defined(VSRT_INPROC)
/* VSRT_INPROC: the `vs` launcher (vs.c) includes this file and runs the loader IN ITS OWN PROCESS as vsload_main — the
 * -e snapshot without a second exec (John 2026-12-02: sub-1 ms -e from the raw C launcher, no resident server) */
#ifdef VSRT_INPROC
static int vsload_main(int argc, char **argv) {
#else
int main(int argc, char **argv) {
#endif
#ifdef _WIN32
  vs_default_tmpdir();   /* TMPDIR set for this process, its children and its guests (win32/vs_platform.h) */
#endif
  for (int k = 0; k < 3; k++) FD[k] = (wfd) {1, k, 0, 0};
  int a = 1;
#ifdef VS_LOAD_LINKED
  /* the linked program's command line is the guest's: the loader's options are fixed — this process's environment,
   * `/` preopened as `/` (as `vs run` grants a program), the vs.host bridge — then the module, argv0 and the args */
  {
    static char root[] = "/::/";   /* writable: the --dir parse splits it in place */
    static char *pre[] = {"--inherit-env", "--dir", root, "--host", "(linked)"};
    int np = (int) (sizeof pre / sizeof pre[0]);
    char **nv = calloc((size_t) (argc + np + 2), sizeof *nv);
    if (!nv) { fprintf(stderr, "vs-load: out of memory\n"); return 71; }
    nv[0] = argv[0];
    for (int k = 0; k < np; k++) nv[1 + k] = pre[k];
    for (int k = 0; k < argc; k++) nv[1 + np + k] = argv[k];
    argv = nv;   /* argv0, the fixed options, the module, then argv0 and its args again */
    argc += np + 1;
  }
#endif
  /* --or-exec <argv...> --: a refusal before the guest's first instruction execs that argv in this process's place
   * (a launcher passes the wasmtime call it was given), so a module the native tier cannot load still runs — one
   * process, its exit code and signals the caller's, nothing of the guest run twice */
  char **or_exec = 0;
  if (a < argc && !strcmp(argv[a], "--or-exec")) {
    or_exec = argv + a + 1;
    while (a < argc && strcmp(argv[a], "--")) a++;
    if (a >= argc) { fprintf(stderr, "vs-load: --or-exec needs a closing --\n"); return 64; }
    argv[a] = 0;   /* terminates the fallback argv */
    a++;
    QUIET_REFUSALS = 1;
  }
  for (;;) {
    /* --env K=V (wasmtime's flag), --inherit-env (this process's whole environment), --host (the vs.host bridge:
     * vs-bridge.h; announces VS_HOST=native VS_HOST_OPS=proc) */
#ifdef _WIN32   /* the guest's form of a drive path: /C:/… (win32/vs_platform.h, THE WASI PATH BOUNDARY) */
    if (a + 1 < argc && !strcmp(argv[a], "--env")) { genv_set(vs_guest_env(argv[a + 1])); a += 2; continue; }
    if (a < argc && !strcmp(argv[a], "--inherit-env")) { for (char **e = environ; *e; e++) genv_set(vs_guest_env(*e)); a++; continue; }
#else
    if (a + 1 < argc && !strcmp(argv[a], "--env")) { genv_set(argv[a + 1]); a += 2; continue; }
    /* an environment's names are distinct: the first --inherit-env appends them as they stand, no pairwise check
     * (MEASURED before, callgrind, `vs -e` in process: genv_set's dedupe over 180 variables, 1.3M instructions) */
    if (a < argc && !strcmp(argv[a], "--inherit-env")) {
      if (GENVC == 0) {
        size_t k = 0;
        while (environ[k]) k++;
        GENV = malloc((k + 32) * sizeof *GENV);
        if (!GENV) { fprintf(stderr, "vs-load: out of memory\n"); return 70; }
        GENVCAP = (int) (k + 32);
        for (size_t i = 0; i < k; i++) GENV[GENVC++] = environ[i];
      } else for (char **e = environ; *e; e++) genv_set(*e);
      a++;
      continue;
    }
#endif
    if (a < argc && !strcmp(argv[a], "--host")) {
      BRIDGE = 1;
      signal(SIGPIPE, SIG_IGN);   /* a write to a closed pipe or socket answers EPIPE, as under wasmtime */
      proc_tree_arm();            /* the subreaper of what the proc family starts: THE TREE (vs-bridge.h) */
      genv_set("VS_HOST=native");
      genv_set("VS_HOST_OPS=proc,net,fetch,timer,sql");
      a++;
      continue;
    }
    /* --term (the terminal host), --plain (never raw), --names <file> (THE TRAP REPORT): vs-term.h */
    if (a < argc && !strcmp(argv[a], "--term")) { TERM_ON = 1; a++; continue; }
    if (a < argc && !strcmp(argv[a], "--plain")) { TERM_PLAIN = 1; a++; continue; }
    if (a < argc && !strcmp(argv[a], "--line")) { LINE = 1; a++; continue; }   /* a user's -e line: LINE */
    if (a + 1 < argc && !strcmp(argv[a], "--names")) { NAMES = argv[a + 1]; a += 2; continue; }
#ifndef _WIN32
    if (a + 1 < argc && !strcmp(argv[a], "--image")) { IMAGE = argv[a + 1]; a += 2; continue; }
    if (a + 1 < argc && !strcmp(argv[a], "--image-hot")) { IMAGE_HOT = argv[a + 1]; a += 2; continue; }
#endif
    if (!(a + 1 < argc && !strcmp(argv[a], "--dir"))) break;
    /* --dir <host>[::<guest>]: a preopened directory, as wasmtime's flag of the same name */
    char *spec = argv[a + 1], *sep = strstr(spec, "::");
    const char *guest = sep ? sep + 2 : spec;
    if (sep) *sep = 0;
    int h = open(spec, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (h < 0) { fprintf(stderr, "vs-load: --dir %s: %s\n", spec, strerror(errno)); return 66; }
    int32_t g = fdnew(h, 1);
    FD[g].pre = guest;
    a += 2;
  }
  if (argc - a < 2) {
    fprintf(stderr, "usage: vs-load [--or-exec <argv...> --] [--dir <host>[::<guest>] | --env K=V | --inherit-env | --host"
                    " | --term | --plain | --line | --names <file> | --image <file> | --image-hot <file>]... <module.so> <argv0> [args...]\n");
    return 64;
  }
  argv += a - 1;
  argc -= a - 1;
  T0 = now_ms();
  module *m = module_open(argv[1]);
  T_DL = now_ms();
  if (!m) {
    if (or_exec) { execv(or_exec[0], or_exec); perror("vs-load: --or-exec"); }
    return 70;
  }
  H.argc = argc - 2;
  H.argv = argv + 2;
  MAIN_THR.host = &MAIN_TH;
  vs_inst *I = instantiate(m, &MAIN_THR);
  if (!I) {
    if (or_exec) { fflush(stderr); execv(or_exec[0], or_exec); perror("vs-load: --or-exec"); }
    return 71;
  }
  RUN = (run_args) {m, I};
  /* The guest runs on a thread of its own with a large stack (VS_LOAD_STACK_MB, default 1024, reserved not committed):
   * wasmtime gives VS a 64 MiB Wasm stack (-W max-wasm-stack) and a native frame is larger than a Wasm one. An
   * overflow lands on the guard page; the SIGSEGV handler, on its own stack, reports it as the trap wasmtime names. */
  static uint8_t altstack[1 << 16];
  stack_t ss = { .ss_sp = altstack, .ss_size = sizeof altstack, .ss_flags = 0 };
  sigaltstack(&ss, 0);
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_segv;
  sa.sa_flags = SA_ONSTACK | SA_SIGINFO;
  sigaction(SIGSEGV, &sa, 0);
  sigaction(SIGBUS, &sa, 0);
  /* --host without --term: the term pump is off, so SIGTERM used to take the default and leave the proc family's
   * children running (MEASURED: vs-aot SIGTERM left eve's bb net:local and its thread servers). */
  if (BRIDGE && !TERM_ON) {
    struct sigaction hs;
    memset(&hs, 0, sizeof hs);
    hs.sa_handler = on_host_signal;
    sigemptyset(&hs.sa_mask);
    sigaction(SIGTERM, &hs, 0);
    sigaction(SIGHUP, &hs, 0);
    sigaction(SIGINT, &hs, 0);
  }
  const char *mb = getenv("VS_LOAD_STACK_MB");
  size_t stack = (size_t) (mb ? strtoul(mb, 0, 10) : 1024) << 20;
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, stack);
  pthread_t th;
  if (NAMES) { void *warm[1]; backtrace(warm, 1); }   /* the unwinder loaded now, not first inside a fault's handler */
  term_start();                                        /* --term: raw mode and the pump, when the terminal is ours */
  if (pthread_create(&th, &at, run_guest, 0) != 0) { term_restore(); fprintf(stderr, "vs-load: cannot start the guest thread\n"); return 70; }
  pthread_join(th, 0);
  term_restore();
  if (BRIDGE) proc_signal_kids(SIGINT, SIGKILL);
  if (!T_END) T_END = now_ms();
  fflush(stdout);
  fflush(stderr);
  line_says();
  if (getenv("VS_LOAD_TIMES"))
    fprintf(stderr, "vs-load: dlopen %.1f ms, init %.1f ms, run %.1f ms\n", T_DL - T0, T_INIT ? T_INIT - T_DL : 0,
            T_END - (T_INIT ? T_INIT : T_DL));
  return MAIN_TH.exit_code;
}
#endif /* !VSRT_NO_MAIN || VSRT_INPROC */
