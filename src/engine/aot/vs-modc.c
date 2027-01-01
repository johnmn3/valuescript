/*
 * vs-modc.c — vs-modc.h: the host of the translator's own C (vs-modc-seed.c). That C is a module as vsmod.h describes one;
 * this file is the little of a loader it needs, under names of its own, so a program that is itself a loader (vs-load.c,
 * vs-embed-native.c) can carry it: its memory, an exception, a trap.
 *
 * Its memory is reserved whole (VSMOD_WINDOW: every address it can form lies inside), so its loads and stores are not
 * checked; one past its end would stop the process at the access. It never holds the module twice, and of the output one
 * stretch at a time.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

#define vs_trap modc_trap
#define vs_memory_grow modc_memory_grow
#define vs_memory_grow_idx modc_memory_grow_idx
#define vs_table_grow modc_table_grow
#define vs_exn_new modc_exn_new
#define vs_throw modc_throw
#define vs_atomic_wait32 modc_atomic_wait32
#define vs_atomic_wait64 modc_atomic_wait64
#define vs_atomic_notify modc_atomic_notify
#define vsmod_describe modc_describe
#if UINTPTR_MAX > 0xffffffffu
  #define VS_GUARD
  #define RESERVE VSMOD_WINDOW
#else
  #define RESERVE ((uint64_t) 1 << 30)
#endif
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-function"
#pragma GCC diagnostic ignored "-Wunused-variable"
#pragma GCC diagnostic ignored "-Wunused-label"
#pragma GCC diagnostic ignored "-Wunused-but-set-variable"
#include "vs-modc-seed.c"
#pragma GCC diagnostic pop
#include "vs-modc.h"

const char *vs_modc_id(void) { return VS_MODC_ID; }

typedef struct {
  vs_inst I;
  vs_memory mem, *mems[1];
  vs_thread thr;
  vs_tag tag;
  const vs_tag *tags[1];
  jmp_buf trap;
  const char *trapped;
  int full, denied;                      /* why its memory stopped growing: at its end, or the machine gave no more */
  union { vs_exn e; uint64_t room[4]; } exn;   /* last: a vs_exn ends in an array of no size */
} run_of;

void modc_trap(vs_inst *I, const char *what) {
  run_of *r = I->host;
  r->trapped = what;
  longjmp(r->trap, 1);
}
int32_t modc_memory_grow(vs_inst *I, uint32_t delta) {
  run_of *r = I->host;
  vs_memory *m = I->memory;
  uint64_t size = ((uint64_t) m->pages + delta) * VSMOD_PAGE;
  uint32_t prev = m->pages;
  if (size > (uint64_t) m->max * VSMOD_PAGE || size > RESERVE) { r->full = 1; return -1; }
  if (delta && mprotect(m->base + m->size, (size_t) (size - m->size), PROT_READ | PROT_WRITE) != 0) { r->denied = 1; return -1; }
  m->pages += delta;
  m->size = size;
  return (int32_t) prev;
}
/* The one size it cannot do: the module, its .names and what its largest function needs stand in 4 GB, the most a wasm memory has. */
#define LARGEST 0xfff00000u
static void too_large(char *why, size_t whyn, double n) {
  snprintf(why, whyn, "this program is too large for VS: it compiles to a module of %.0f MB, and with what its translation needs "
                      "that must fit in %.0f MB", n / 1e6, (double) LARGEST / 1e6);
}
/* the one exception it throws carries nothing */
vs_exn *modc_exn_new(vs_inst *I, const vs_tag *tag, uint32_t n) {
  run_of *r = I->host;
  r->exn.e.tag = tag;
  r->exn.e.n = n;
  return &r->exn.e;
}
void modc_throw(vs_inst *I, vs_exn *e) {
  if (!I->thr->handlers) modc_trap(I, "an exception nothing catches");
  I->thr->exn = e;
  longjmp(I->thr->handlers->jb, 1);
}

static void *export_of(const vsmod_desc *d, const char *name) {
  for (uint32_t i = 0; i < d->nexports; i++)
    if (d->exports[i].kind == VSMOD_FUNC && !strcmp(d->exports[i].name, name)) return d->funcs[d->exports[i].index];
  return 0;
}
#define CALL0(name) (((uint32_t (*)(vs_inst *)) export_of(d, name))(I))
#define CALL1(name, a) (((uint32_t (*)(vs_inst *, uint32_t)) export_of(d, name))(I, (a)))
#define CALL2(name, a, b) (((uint32_t (*)(vs_inst *, uint32_t, uint32_t)) export_of(d, name))(I, (a), (b)))

static uint32_t word_at(const uint8_t *mem, uint32_t p) { uint32_t v; memcpy(&v, mem + p, 4); return v; }
static void text_at(const uint8_t *mem, uint32_t p, char *out, size_t n) {
  uint32_t L = p ? word_at(mem, p) : 0;
  if (!n) return;
  if (L >= n) L = (uint32_t) n - 1;
  memcpy(out, mem + p + 4, L);
  out[L] = 0;
}
static int give(const vsmod_desc *d, vs_inst *I, const char *where, const void *from, size_t n) {
  uint32_t p = n < LARGEST ? CALL1(where, (uint32_t) n) : 0;
  if (!p) return 0;
  memcpy(I->memory->base + p, from, n);
  return 1;
}

int vs_modc(int mode, const void *module, size_t n, const void *names, size_t nnames, const char *base, uint32_t split,
            const vs_modc_sink *sink, char *why, size_t whyn) {
  const vsmod_desc *d = modc_describe();
  run_of *r = calloc(1, sizeof *r);
  uint64_t *globals = calloc(d->nglobals + 1, sizeof *globals);
  uint8_t *dropped = calloc(d->ndata + 1, 1);
  volatile int rc = VS_MODC_IO;
  if (why && whyn) why[0] = 0;
  if (!r || !globals || !dropped) { snprintf(why, whyn, "out of memory"); goto out; }
  void *m = mmap(0, RESERVE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
  if (m == MAP_FAILED) { snprintf(why, whyn, "no address space for the translator: %s", strerror(errno)); goto out; }
  vs_inst *I = &r->I;
  r->mem.base = m;
  r->mem.max = d->mem_max;
  r->mems[0] = &r->mem;
  r->tag.nvals = 0;
  r->tags[0] = &r->tag;
  I->mem = m;
  I->memory = &r->mem;
  I->memories = r->mems;
  I->nmemories = 1;
  I->globals = globals;
  I->tags = r->tags;
  I->dropped = dropped;
  I->thr = &r->thr;
  I->host = r;
  if (setjmp(r->trap)) snprintf(why, whyn, "the translator failed: %s", r->trapped);
  else if (modc_memory_grow(I, d->mem_initial) < 0) snprintf(why, whyn, "out of memory");
  else {
    d->init(I);
    if (!give(d, I, "input", module, n) || (names && !give(d, I, "names", names, nnames)) || !give(d, I, "base", base, strlen(base))) {
      if (r->denied) snprintf(why, whyn, "out of memory");   /* the machine's, today: no word on the module */
      else { rc = VS_MODC_UNSUPPORTED; too_large(why, whyn, (double) n); }
    } else {
      uint32_t s = CALL2("run", (uint32_t) mode, split);
      while (!s) {
        uint32_t k = CALL0("next");
        if (k == 0) { rc = VS_MODC_OK; break; }
        if (k == 2) { s = CALL0("status"); break; }
        uint32_t f = CALL0("file-now"), at = CALL0("pieces"), np = CALL0("npieces");
        int ok = 1;
        if (f) {
          char name[4096];
          text_at(r->mem.base, f, name, sizeof name);
          ok = sink->open(sink->to, name);
        }
        for (uint32_t i = 0; ok && i < np; i++, at += 8) {
          uint32_t b = word_at(r->mem.base, at), e = word_at(r->mem.base, at + 4);
          if (e > b) ok = sink->write(sink->to, r->mem.base + b, e - b);
        }
        if (!ok) { snprintf(why, whyn, "cannot write the output: %s", strerror(errno)); break; }
      }
      if (s && r->denied) snprintf(why, whyn, "out of memory");
      else if (s && r->full) { rc = VS_MODC_UNSUPPORTED; too_large(why, whyn, (double) n); }
      else if (s) {
        rc = s == 1 ? VS_MODC_INVALID : VS_MODC_UNSUPPORTED;
        text_at(r->mem.base, CALL0("message"), why, whyn);
        uint32_t at = CALL0("offset");
        size_t L = strlen(why);
        if (at) snprintf(why + L, whyn - L, ", at byte %u of the module", at);
      }
    }
  }
  munmap(m, RESERVE);
out:
  free(dropped);
  free(globals);
  free(r);
  return rc;
}

/* ---- from a file to files ---- */
typedef struct { const char *dir; size_t dirn; char (*made)[4400]; int n, cap; FILE *f; } files_of;
static int file_close(files_of *t) {
  int ok = !t->f || (fflush(t->f) == 0 && !ferror(t->f));
  if (t->f && fclose(t->f) != 0) ok = 0;
  t->f = 0;
  return ok;
}
static int file_open(void *to, const char *name) {
  files_of *t = to;
  if (!file_close(t)) return 0;
  if (t->n == t->cap) {
    int cap = t->cap ? 2 * t->cap : 16;
    void *m = realloc(t->made, (size_t) cap * sizeof *t->made);
    if (!m) return 0;
    t->made = m;
    t->cap = cap;
  }
  if ((size_t) snprintf(t->made[t->n], sizeof *t->made, "%.*s%s", (int) t->dirn, t->dir, name) >= sizeof *t->made) { errno = ENAMETOOLONG; return 0; }
  t->f = fopen(t->made[t->n], "wb");
  if (!t->f) return 0;
  setvbuf(t->f, 0, _IOFBF, 1 << 18);
  t->n++;
  return 1;
}
static int file_write(void *to, const void *b, size_t n) { files_of *t = to; return t->f && fwrite(b, 1, n, t->f) == n; }

/* a file's bytes, or 0 with errno: EFBIG for one larger than any that is translated, its size then in *n */
static void *read_whole(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  long L = -1;
  char *b = 0;
  if (!f) return 0;
  if (fseek(f, 0, SEEK_END) == 0) L = ftell(f);
  if (L >= 0 && (unsigned long) L >= LARGEST) {
    fclose(f);
    *n = (size_t) L;
    errno = EFBIG;
    return 0;
  }
  if (L >= 0 && fseek(f, 0, SEEK_SET) == 0 && (b = malloc((size_t) L + 1)) != 0) {
    *n = fread(b, 1, (size_t) L, f);
    if (*n != (size_t) L) { free(b); b = 0; if (!errno) errno = EIO; }
  }
  fclose(f);
  return b;
}
int vs_modc_file(int mode, const char *module, const char *names, const char *out, uint32_t split, char *why, size_t whyn) {
  size_t n = 0, nn = 0;
  const char *s = strrchr(out, '/'), *b = s ? s + 1 : out;
#ifdef _WIN32
  const char *w = strrchr(b, '\\');
  if (w) b = w + 1;
#endif
  char base[1024];
  snprintf(base, sizeof base, "%s", b);
  if (mode == VS_MODC_C && strlen(base) > 2 && !strcmp(base + strlen(base) - 2, ".c")) base[strlen(base) - 2] = 0;
  files_of t = {out, (size_t) (b - out), 0, 0, 0, 0};
  vs_modc_sink k = {file_open, file_write, &t};
  int rc = VS_MODC_IO;
  void *m = read_whole(module, &n), *nm = 0;
  if (!m && errno == EFBIG) { rc = VS_MODC_UNSUPPORTED; too_large(why, whyn, (double) n); }
  else if (!m) snprintf(why, whyn, "cannot read %s: %s", module, strerror(errno));
  else if (names && !(nm = read_whole(names, &nn))) snprintf(why, whyn, "cannot read %s: %s", names, strerror(errno));
  else {
    rc = vs_modc(mode, m, n, nm, nn, base, split, &k, why, whyn);
    if (!file_close(&t) && rc == VS_MODC_OK) { rc = VS_MODC_IO; snprintf(why, whyn, "cannot write the output: %s", strerror(errno)); }
    if (rc != VS_MODC_OK) for (int i = 0; i < t.n; i++) remove(t.made[i]);
  }
  free(t.made);
  free(nm);
  free(m);
  return rc;
}
