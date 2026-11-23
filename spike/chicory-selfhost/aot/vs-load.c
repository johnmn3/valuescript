/*
 * vs-load — the loader for native modules (docs/chicory-selfhost/MODULES-SCOPE.md, M1; the C interface: vsmod.h).
 *
 *   vs-load [--dir <host>[::<guest>]]... <module.so> <argv0> [args...]
 *
 * dlopen the module, read its vsmod_desc, own its memory and globals, bind each import by exact (module, name) and
 * signature, run its init, its start function and its `_start` export, and exit with the guest's code. It moves bytes
 * and indices and decides nothing a program means (dynamic-link ABI §3, the embedder rule).
 *
 * WASI (wasi_snapshot_preview1): args, environ (empty), proc_exit, random_get, clock_time_get, poll_oneoff (clocks;
 * fds report ready), and the file calls over an fd table — stdio, the --dir preopens, files and directories opened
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
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#if defined(__linux__) || defined(__APPLE__)
#include <sys/random.h>
#endif

#define WASI "wasi_snapshot_preview1"
enum { E_SUCCESS = 0, E_BADF = 8, E_INVAL = 28, E_IO = 29, E_NOSYS = 52 };

typedef struct {
  int argc;
  char **argv;
  jmp_buf exit_frame;
  int exit_code;
} host;

static host H;

/* ---- the loader's exports to modules (vsmod.h) ---- */
__attribute__((visibility("default"))) void vs_trap(vs_inst *I, const char *what) {
  (void) I;
  fflush(stdout);
  fprintf(stderr, "vs-load: trap: %s\n", what);
  H.exit_code = 134;
  longjmp(H.exit_frame, 1);
}

__attribute__((visibility("default"))) int32_t vs_memory_grow(vs_inst *I, uint32_t delta) {
  uint32_t prev = I->mem_pages;
  if (delta == 0) return (int32_t) prev;
  if ((uint64_t) prev + delta > I->mem_max) return -1;
  uint64_t size = ((uint64_t) prev + delta) * VSMOD_PAGE;
  uint8_t *m = realloc(I->mem, size ? size : 1);
  if (!m) return -1;
  memset(m + I->mem_size, 0, size - I->mem_size); /* Wasm's memory.grow promises zero pages; realloc does not */
  I->mem = m;
  I->mem_size = size;
  I->mem_pages = prev + delta;
  return (int32_t) prev;
}

/* Exceptions: an exception is allocated per throw and never freed (an exnref may outlive its catch; M2 keeps the
 * simplest owner). A throw with no handler is a trap, as an uncaught Wasm exception ends the program. */
__attribute__((visibility("default"))) vs_exn *vs_exn_new(vs_inst *I, const vs_tag *tag, uint32_t n) {
  vs_exn *e = malloc(sizeof(vs_exn) + (size_t) n * sizeof(uint64_t));
  if (!e) vs_trap(I, "out of memory allocating an exception");
  e->tag = tag;
  e->n = n;
  return e;
}

__attribute__((visibility("default"))) void vs_throw(vs_inst *I, vs_exn *e) {
  vs_handler *h = I->handlers;
  if (!h) {
    fflush(stdout);
    fprintf(stderr, "vs-load: uncaught exception (tag %s)\n", e->tag && e->tag->name ? e->tag->name : "?");
    H.exit_code = 134;
    longjmp(H.exit_frame, 1);
  }
  I->exn = e;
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
static int span(vs_inst *I, uint32_t a, uint64_t n) { return (uint64_t) a + n <= I->mem_size; }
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

static int32_t w_environ_sizes_get(vs_inst *I, int32_t count_p, int32_t size_p) {
  if (!span(I, (uint32_t) count_p, 4) || !span(I, (uint32_t) size_p, 4)) return E_INVAL;
  put32(I, (uint32_t) count_p, 0);
  put32(I, (uint32_t) size_p, 0);
  return E_SUCCESS;
}

static int32_t w_environ_get(vs_inst *I, int32_t a, int32_t b) { (void) I; (void) a; (void) b; return E_SUCCESS; }

static void w_proc_exit(vs_inst *I, int32_t code) {
  (void) I;
  H.exit_code = code;
  longjmp(H.exit_frame, 1);
}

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
       E_NOTDIR = 54, E_NOTEMPTY = 55, E_PERM = 63, E_NOTCAPABLE = 76 };
#define NFD 1024
typedef struct { int used, host, is_dir; const char *pre; } wfd;
static wfd FD[NFD];

static int32_t werr(int e) {
  switch (e) {
    case ENOENT: return E_NOENT; case EEXIST: return E_EXIST; case EACCES: return E_ACCES; case ENOTDIR: return E_NOTDIR;
    case EISDIR: return E_ISDIR; case ENOTEMPTY: return E_NOTEMPTY; case EBADF: return E_BADF; case EINVAL: return E_INVAL;
    case ENOSPC: return E_NOSPC; case EPERM: return E_PERM; case ENAMETOOLONG: return E_NAMETOOLONG; case ELOOP: return E_LOOP;
    default: return E_IO;
  }
}
static wfd *fdget(int32_t fd) { return fd >= 0 && fd < NFD && FD[fd].used ? &FD[fd] : 0; }
static int32_t fdnew(int host, int is_dir) {
  for (int k = 3; k < NFD; k++)
    if (!FD[k].used) { FD[k] = (wfd) {1, host, is_dir, 0}; return k; }
  return -1;
}

/* A guest path, relative to a directory fd: copied out of guest memory and refused when it could leave the sandbox
 * (absolute, or any ".." component), as wasmtime refuses an escape (ENOTCAPABLE). "" is the directory itself. */
static int32_t gpath(vs_inst *I, int32_t p, int32_t len, char *out, size_t cap) {
  if (!span(I, (uint32_t) p, (uint32_t) len)) return E_INVAL;
  if ((size_t) (uint32_t) len + 1 > cap) return E_NAMETOOLONG;
  memcpy(out, I->mem + (uint32_t) p, (uint32_t) len);
  out[(uint32_t) len] = 0;
  if (memchr(out, 0, (uint32_t) len)) return E_INVAL;
  if (out[0] == '/') return E_NOTCAPABLE;
  for (const char *c = out; *c;) {
    const char *e = strchr(c, '/');
    size_t n = e ? (size_t) (e - c) : strlen(c);
    if (n == 2 && c[0] == '.' && c[1] == '.') return E_NOTCAPABLE;
    c += n + (e ? 1 : 0);
  }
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

static int32_t w_fd_write(vs_inst *I, int32_t fd, int32_t iov, int32_t n, int32_t p) { return iovs(I, fd, iov, n, p, io_wr, 1, 0); }
static int32_t w_fd_read(vs_inst *I, int32_t fd, int32_t iov, int32_t n, int32_t p) { return iovs(I, fd, iov, n, p, io_rd, 0, 0); }
static int32_t w_fd_pread(vs_inst *I, int32_t fd, int32_t iov, int32_t n, int64_t off, int32_t p) {
  return iovs(I, fd, iov, n, p, io_prd, 1, off);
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
  if (!f) return E_BADF;
  if (fd > 2) close(f->host);
  f->used = 0;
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

#define DIRFD(fd) wfd *d_ = fdget(fd); if (!d_) return E_BADF; if (!d_->is_dir) return E_NOTDIR
#define GPATH(var, p, n) char var[4096]; { int32_t e_ = gpath(I, p, n, var, sizeof var); if (e_) return e_; }

static int32_t w_path_filestat_get(vs_inst *I, int32_t fd, int32_t flags, int32_t p, int32_t n, int32_t out) {
  DIRFD(fd);
  GPATH(path, p, n);
  struct stat st;
  if (fstatat(d_->host, path, &st, (flags & 1) ? 0 : AT_SYMLINK_NOFOLLOW) != 0) return werr(errno);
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
  int h;
  if (oflags & 2) h = openat(d_->host, path, fl | O_DIRECTORY | O_RDONLY);
  else {
    h = openat(d_->host, path, fl | (wr ? (rd ? O_RDWR : O_WRONLY) : O_RDONLY), 0666);
    if (h < 0 && errno == EISDIR) h = openat(d_->host, path, (fl & ~(O_CREAT | O_EXCL | O_TRUNC)) | O_RDONLY | O_DIRECTORY);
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
  return mkdirat(d_->host, path, 0777) ? werr(errno) : E_SUCCESS;
}
static int32_t w_path_unlink_file(vs_inst *I, int32_t fd, int32_t p, int32_t n) {
  DIRFD(fd);
  GPATH(path, p, n);
  return unlinkat(d_->host, path, 0) ? werr(errno) : E_SUCCESS;
}
static int32_t w_path_remove_directory(vs_inst *I, int32_t fd, int32_t p, int32_t n) {
  DIRFD(fd);
  GPATH(path, p, n);
  return unlinkat(d_->host, path, AT_REMOVEDIR) ? werr(errno) : E_SUCCESS;
}
static int32_t w_path_rename(vs_inst *I, int32_t fd, int32_t p, int32_t n, int32_t fd2, int32_t p2, int32_t n2) {
  DIRFD(fd);
  GPATH(from, p, n);
  wfd *t = fdget(fd2);
  if (!t) return E_BADF;
  if (!t->is_dir) return E_NOTDIR;
  GPATH(to, p2, n2);
  return renameat(d_->host, from, t->host, to) ? werr(errno) : E_SUCCESS;
}

/* fd_readdir: the cookie is the index of the next entry; each call re-reads the directory from its start (a fresh
 * handle on the same directory), writes whole 24-byte dirents and names until the buffer is full (the last one cut
 * short, as WASI allows: bufused == buf_len says there is more). */
static int32_t w_fd_readdir(vs_inst *I, int32_t fd, int32_t buf, int32_t len, int64_t cookie, int32_t used_p) {
  DIRFD(fd);
  if (!span(I, (uint32_t) buf, (uint32_t) len) || !span(I, (uint32_t) used_p, 4)) return E_INVAL;
  int h = openat(d_->host, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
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
    ent[20] = e->d_type == DT_DIR ? 3 : e->d_type == DT_REG ? 4 : e->d_type == DT_LNK ? 7 : e->d_type == DT_CHR ? 2
            : e->d_type == DT_BLK ? 1 : e->d_type == DT_SOCK ? 6 : 0;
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

/* poll_oneoff: clock subscriptions sleep until the earliest deadline and report it; fd subscriptions report ready at
 * once (reads and writes here block, so a ready answer is never wrong, only early). */
static int32_t w_poll_oneoff(vs_inst *I, int32_t in, int32_t out, int32_t nsubs, int32_t nev_p) {
  if (nsubs <= 0) return E_INVAL;
  if (!span(I, (uint32_t) in, 48u * (uint32_t) nsubs) || !span(I, (uint32_t) out, 32u * (uint32_t) nsubs)
      || !span(I, (uint32_t) nev_p, 4)) return E_INVAL;
  int any_fd = 0, best = -1;
  uint64_t best_ns = 0;
  for (int32_t k = 0; k < nsubs; k++) {
    uint32_t s = (uint32_t) in + 48u * (uint32_t) k;
    uint8_t tag = I->mem[s + 8];
    if (tag != 0) { any_fd = 1; continue; }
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
  uint32_t ne = 0;
  for (int32_t k = 0; k < nsubs; k++) {
    uint32_t s = (uint32_t) in + 48u * (uint32_t) k;
    uint8_t tag = I->mem[s + 8];
    if (tag == 0 && (any_fd || k != best)) continue;
    uint32_t e = (uint32_t) out + 32u * ne++;
    memset(I->mem + e, 0, 32);
    memcpy(I->mem + e, I->mem + s, 8);
    I->mem[e + 10] = tag;
    if (tag != 0) put64(I, e + 16, 1);
  }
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

typedef struct { const char *name, *sig; void *fn; } binding;
static const binding WASI_FNS[] = {
  {"args_sizes_get", "ii:i", (void *) w_args_sizes_get},
  {"args_get", "ii:i", (void *) w_args_get},
  {"environ_sizes_get", "ii:i", (void *) w_environ_sizes_get},
  {"environ_get", "ii:i", (void *) w_environ_get},
  {"fd_write", "iiii:i", (void *) w_fd_write},
  {"fd_read", "iiii:i", (void *) w_fd_read},
  {"proc_exit", "i:", (void *) w_proc_exit},
  {"random_get", "ii:i", (void *) w_random_get},
  {"clock_time_get", "ili:i", (void *) w_clock_time_get},
  {"fd_close", "i:i", (void *) w_fd_close},
  {"fd_fdstat_get", "ii:i", (void *) w_fd_fdstat_get},
  {"fd_prestat_get", "ii:i", (void *) w_fd_prestat_get},
  {"fd_prestat_dir_name", "iii:i", (void *) w_fd_prestat_dir_name},
  {"fd_filestat_get", "ii:i", (void *) w_fd_filestat_get},
  {"fd_pread", "iiili:i", (void *) w_fd_pread},
  {"fd_seek", "ilii:i", (void *) w_fd_seek},
  {"fd_readdir", "iiili:i", (void *) w_fd_readdir},
  {"path_open", "iiiiillii:i", (void *) w_path_open},
  {"path_filestat_get", "iiiii:i", (void *) w_path_filestat_get},
  {"path_create_directory", "iii:i", (void *) w_path_create_directory},
  {"path_unlink_file", "iii:i", (void *) w_path_unlink_file},
  {"path_remove_directory", "iii:i", (void *) w_path_remove_directory},
  {"path_rename", "iiiiii:i", (void *) w_path_rename},
  {"poll_oneoff", "iiii:i", (void *) w_poll_oneoff},
};
static const binding NOSYS[] = {
  {0, "i:i", (void *) nosys_i}, {0, "ii:i", (void *) nosys_ii}, {0, "iii:i", (void *) nosys_iii},
  {0, "iiii:i", (void *) nosys_iiii}, {0, "iiiii:i", (void *) nosys_iiiii}, {0, "iiiiii:i", (void *) nosys_iiiiii},
  {0, "iiili:i", (void *) nosys_iiili}, {0, "ilii:i", (void *) nosys_ilii},
  {0, "iiiiillii:i", (void *) nosys_iiiiillii},
};

static void *bind(const vsmod_import *im) {
  if (strcmp(im->module, WASI) != 0) return 0;
  for (size_t k = 0; k < sizeof WASI_FNS / sizeof *WASI_FNS; k++)
    if (!strcmp(WASI_FNS[k].name, im->name)) return strcmp(WASI_FNS[k].sig, im->sig) ? 0 : WASI_FNS[k].fn;
  for (size_t k = 0; k < sizeof NOSYS / sizeof *NOSYS; k++)
    if (!strcmp(NOSYS[k].sig, im->sig)) return NOSYS[k].fn;
  return 0;
}

typedef struct { const vsmod_desc *d; vs_inst *I; void (*start)(vs_inst *); } run_args;
static run_args RUN;

static double now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static double T0, T_DL, T_INIT, T_END;

static void *run_guest(void *unused) {
  (void) unused;
  /* the alternate signal stack is per thread: this one, where the guest's frames are */
  static uint8_t gstack[1 << 16];
  stack_t ss = { .ss_sp = gstack, .ss_size = sizeof gstack, .ss_flags = 0 };
  sigaltstack(&ss, 0);
  if (setjmp(H.exit_frame) == 0) {
    if (RUN.d->init) RUN.d->init(RUN.I);
    T_INIT = now_ms();
    if (RUN.d->start) RUN.d->start(RUN.I);
    if (RUN.start) RUN.start(RUN.I);
    H.exit_code = 0;
  }
  T_END = now_ms();
  return 0;
}

static void on_segv(int sig) {
  (void) sig;
  static const char m[] = "vs-load: trap: call stack exhausted (or a native fault)\n";
  fflush(stdout);
  if (write(2, m, sizeof m - 1) < 0) {}
  _exit(134);
}

int main(int argc, char **argv) {
  for (int k = 0; k < 3; k++) FD[k] = (wfd) {1, k, 0, 0};
  int a = 1;
  for (; a + 1 < argc && !strcmp(argv[a], "--dir"); a += 2) {
    /* --dir <host>[::<guest>]: a preopened directory, as wasmtime's flag of the same name */
    char *spec = argv[a + 1], *sep = strstr(spec, "::");
    const char *guest = sep ? sep + 2 : spec;
    if (sep) *sep = 0;
    int h = open(spec, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (h < 0) { fprintf(stderr, "vs-load: --dir %s: %s\n", spec, strerror(errno)); return 66; }
    int32_t g = fdnew(h, 1);
    FD[g].pre = guest;
  }
  if (argc - a < 2) {
    fprintf(stderr, "usage: vs-load [--dir <host>[::<guest>]]... <module.so> <argv0> [args...]\n");
    return 64;
  }
  argv += a - 1;
  argc -= a - 1;
  T0 = now_ms();
  void *so = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  T_DL = now_ms();
  if (!so) { fprintf(stderr, "vs-load: dlopen: %s\n", dlerror()); return 70; }
  vsmod_describe_fn describe = (vsmod_describe_fn) dlsym(so, "vsmod_describe");
  if (!describe) { fprintf(stderr, "vs-load: %s exports no vsmod_describe\n", argv[1]); return 70; }
  const vsmod_desc *d = describe();
  if (d->abi != VSMOD_ABI) { fprintf(stderr, "vs-load: module ABI %u, loader ABI %u\n", d->abi, VSMOD_ABI); return 70; }

  vs_inst I;
  memset(&I, 0, sizeof I);
  I.imports = calloc(d->nimports ? d->nimports : 1, sizeof(void *));
  for (uint32_t k = 0; k < d->nimports; k++) {
    I.imports[k] = bind(&d->imports[k]);
    if (!I.imports[k]) {
      fprintf(stderr, "vs-load: unresolved import %s.%s (%s)\n", d->imports[k].module, d->imports[k].name,
              d->imports[k].sig);
      return 71;
    }
  }
  if (d->has_memory) {
    I.mem_max = d->mem_max;
    I.mem_size = (uint64_t) d->mem_initial * VSMOD_PAGE;
    I.mem = calloc(I.mem_size ? I.mem_size : 1, 1);
    I.mem_pages = d->mem_initial;
    if (!I.mem) { fprintf(stderr, "vs-load: cannot allocate %u pages\n", d->mem_initial); return 70; }
  }
  I.globals = calloc(d->nglobals ? d->nglobals : 1, sizeof(uint64_t));
  I.host = &H;
  H.argc = argc - 2;
  H.argv = argv + 2;

  void (*start)(vs_inst *) = 0;
  for (uint32_t k = 0; k < d->nexports; k++)
    if (!strcmp(d->exports[k].name, "_start") && !strcmp(d->exports[k].sig, ":")) start = (void (*)(vs_inst *)) d->exports[k].fn;

  RUN = (run_args) {d, &I, start};
  /* The guest runs on a thread of its own with a large stack (VS_LOAD_STACK_MB, default 1024, reserved not committed):
   * wasmtime gives VS a 64 MiB Wasm stack (-W max-wasm-stack) and a native frame is larger than a Wasm one. An
   * overflow lands on the guard page; the SIGSEGV handler, on its own stack, reports it as the trap wasmtime names. */
  static uint8_t altstack[1 << 16];
  stack_t ss = { .ss_sp = altstack, .ss_size = sizeof altstack, .ss_flags = 0 };
  sigaltstack(&ss, 0);
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_segv;
  sa.sa_flags = SA_ONSTACK;
  sigaction(SIGSEGV, &sa, 0);
  sigaction(SIGBUS, &sa, 0);
  const char *mb = getenv("VS_LOAD_STACK_MB");
  size_t stack = (size_t) (mb ? strtoul(mb, 0, 10) : 1024) << 20;
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, stack);
  pthread_t th;
  if (pthread_create(&th, &at, run_guest, 0) != 0) { fprintf(stderr, "vs-load: cannot start the guest thread\n"); return 70; }
  pthread_join(th, 0);
  if (!T_END) T_END = now_ms(); /* exited through proc_exit: the guest thread's frame unwound by longjmp */
  fflush(stdout);
  if (getenv("VS_LOAD_TIMES"))
    fprintf(stderr, "vs-load: dlopen %.1f ms, init %.1f ms, run %.1f ms\n", T_DL - T0, T_INIT ? T_INIT - T_DL : 0,
            T_END - (T_INIT ? T_INIT : T_DL));
  return H.exit_code;
}
