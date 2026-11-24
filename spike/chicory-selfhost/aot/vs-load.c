/*
 * vs-load — the loader for native modules (docs/chicory-selfhost/MODULES-SCOPE.md, M1; the C interface: vsmod.h).
 *
 *   vs-load <module.so> <argv0> [args...]
 *
 * dlopen the module, read its vsmod_desc, own its memory and globals, bind each import by exact (module, name) and
 * signature, run its init, its start function and its `_start` export, and exit with the guest's code. It moves bytes
 * and indices and decides nothing a program means (dynamic-link ABI §3, the embedder rule).
 *
 * WASI (wasi_snapshot_preview1): args, environ (empty), fd_write/fd_read on 0-2, proc_exit, random_get,
 * clock_time_get, fd_close, fd_fdstat_get, fd_prestat_get (no preopens) are implemented. Any other WASI function whose
 * signature has a generic stub returns WASI's ENOSYS (52): the call exists, the capability does not. An import with no
 * binding refuses the load, named. A trap prints its cause and exits 134.
 */
#define _GNU_SOURCE
#include "vsmod.h"
#include <dlfcn.h>
#include <errno.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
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

static int32_t w_fd_write(vs_inst *I, int32_t fd, int32_t iovs, int32_t n, int32_t nwritten_p) {
  if (fd != 1 && fd != 2) return E_BADF;
  uint32_t total = 0;
  for (int32_t k = 0; k < n; k++) {
    uint32_t iov = (uint32_t) iovs + 8u * (uint32_t) k;
    if (!span(I, iov, 8)) return E_INVAL;
    uint32_t ptr = get32(I, iov), len = get32(I, iov + 4);
    if (!span(I, ptr, len)) return E_INVAL;
    uint32_t off = 0;
    while (off < len) {
      ssize_t w = write(fd, I->mem + ptr + off, len - off);
      if (w < 0) { if (errno == EINTR) continue; return E_IO; }
      off += (uint32_t) w;
    }
    total += len;
  }
  if (!span(I, (uint32_t) nwritten_p, 4)) return E_INVAL;
  put32(I, (uint32_t) nwritten_p, total);
  return E_SUCCESS;
}

static int32_t w_fd_read(vs_inst *I, int32_t fd, int32_t iovs, int32_t n, int32_t nread_p) {
  if (fd != 0) return E_BADF;
  uint32_t total = 0;
  for (int32_t k = 0; k < n; k++) {
    uint32_t iov = (uint32_t) iovs + 8u * (uint32_t) k;
    if (!span(I, iov, 8)) return E_INVAL;
    uint32_t ptr = get32(I, iov), len = get32(I, iov + 4);
    if (!span(I, ptr, len)) return E_INVAL;
    ssize_t r = read(0, I->mem + ptr, len);
    if (r < 0) return E_IO;
    total += (uint32_t) r;
    if ((uint32_t) r < len) break;
  }
  if (!span(I, (uint32_t) nread_p, 4)) return E_INVAL;
  put32(I, (uint32_t) nread_p, total);
  return E_SUCCESS;
}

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

static int32_t w_fd_close(vs_inst *I, int32_t fd) { (void) I; return fd <= 2 ? E_SUCCESS : E_BADF; }

static int32_t w_fd_fdstat_get(vs_inst *I, int32_t fd, int32_t out) {
  if (fd > 2) return E_BADF;
  if (!span(I, (uint32_t) out, 24)) return E_INVAL;
  memset(I->mem + (uint32_t) out, 0, 24);
  I->mem[(uint32_t) out] = 2; /* filetype: character device */
  return E_SUCCESS;
}

static int32_t w_fd_prestat_get(vs_inst *I, int32_t fd, int32_t out) { (void) I; (void) fd; (void) out; return E_BADF; }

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

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: vs-load <module.so> <argv0> [args...]\n");
    return 64;
  }
  void *so = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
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

  if (setjmp(H.exit_frame) == 0) {
    if (d->init) d->init(&I);
    if (d->start) d->start(&I);
    if (start) start(&I);
    H.exit_code = 0;
  }
  fflush(stdout);
  return H.exit_code;
}
