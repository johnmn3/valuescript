/*
 * vsmod.h — the C interface between a native module and the loader (docs/chicory-selfhost/MODULES-SCOPE.md, M1-M3).
 *
 * A Wasm module compiled by the module compiler (emit-c: Endive's parser + a C emitter) is C built by the host's C
 * compiler into one shared object. It exports exactly one symbol, `vsmod_describe`, returning a vsmod_desc: every
 * import and export of every kind, its function, global, table, tag and data counts, its memory, an init function
 * (globals, element segments, active data segments) and its start function. The loader (vs-load.c) creates instances
 * of it — one per thread that runs it — resolves every import, owns memories, tables, tags and per-instance state,
 * and calls in; it decides nothing a program means (dynamic-link ABI §3, the embedder rule).
 *
 * ABI 3 (M3, modules that link to modules): a function is reached through a vs_ref — its signature code, its code and
 * the instance it runs in — so an import, a table entry and a ref.func value each carry their callee's instance, and
 * a call into another module runs there. One memory is shared by every instance that imports it, at a base that never
 * moves (the loader reserves its whole address window up front), and per-thread state (the try_table chain, the
 * exception in flight) lives in a vs_thread every instance on that thread shares, so a throw in one module reaches a
 * catch in another.
 *
 * Signatures are strings of value letters, params ':' results: i = i32, l = i64, f = f32, d = f64, r = reference.
 * Every compiled function takes its instance as its first C argument; one result is returned, none is void, and more
 * than one are returned by value as a struct of them in order, `typedef struct { T0 r0; T1 r1; ... } vs_r_<result
 * letters>;` (each file defines the ones it uses, guarded by VS_R_<result letters>; ModC.resultStruct). Little-endian
 * hosts only (x86_64, aarch64): Wasm memory is little-endian, loads memcpy.
 */
#ifndef VSMOD_H
#define VSMOD_H
#include <setjmp.h>
#include <stdint.h>
#include <string.h>

#define VSMOD_ABI 6u /* 4: gsigs; 5: element dropped flags; 6: multi-memory (memories[], mem_initials/maxes/shareds) */
#define VSMOD_PAGE 65536u
/* The address window reserved for every memory on 64-bit hosts: any i32 address plus any u32 offset plus the widest
 * access lands inside it, so a module built with VS_GUARD needs no explicit bounds check on a load or store — an
 * access past the committed size faults on a page the loader keeps inaccessible and is reported as Wasm's trap. */
#define VSMOD_WINDOW (((uint64_t) 1 << 33) + 65536)

typedef struct vs_inst vs_inst;

/* a function: its signature code (vs_sigcode), its code, and the instance it runs in */
typedef struct vs_ref { uint64_t sig; void *fn; vs_inst *inst; } vs_ref;
/* a funcref table: entries are pointers to refs (0 = null); e is reallocated by a grow, so it is read each access */
typedef struct vs_table { const vs_ref **e; uint32_t size, max; } vs_table;
typedef struct vs_memory {
  uint8_t *base;                   /* byte 0; never moves */
  uint64_t size;                   /* committed bytes = pages * 64 KiB */
  uint32_t pages, max;
  int shared;
} vs_memory;
/* A tag's identity is its address. An exception is a heap vs_exn: its tag and its payload, each value as 64 bits
 * (i32 and f32 zero-extended bit patterns, references as pointers). */
typedef struct vs_tag { uint32_t nvals; } vs_tag;
typedef struct vs_exn { const vs_tag *tag; uint32_t n; uint64_t v[]; } vs_exn;
typedef struct vs_handler { jmp_buf jb; struct vs_handler *prev; } vs_handler;
/* per OS thread, shared by every instance running on it */
typedef struct vs_thread {
  vs_handler *handlers;            /* innermost try_table first */
  vs_exn *exn;                     /* the exception being delivered to a handler */
  void *host;                      /* the loader's */
} vs_thread;

/* POPCNT: the objects are built for the oldest x86-64, whose popcount is a dozen instructions; every x86-64 made since 2008
 * has the one instruction. The module asks its CPU once, in vsmod_describe (each object is described when it is opened,
 * before any of its code runs), and the count takes the instruction where it is there. Other CPUs: the compiler's own */
#if defined(__x86_64__)
__attribute__((weak, visibility("hidden"))) uint8_t vs_hw_popcnt;
static inline void vs_hw_init(void) {
  uint32_t a = 1, b, c = 0, d;
  __asm__("cpuid" : "+a"(a), "=b"(b), "+c"(c), "=d"(d));
  vs_hw_popcnt = c >> 23 & 1;
}
static inline uint32_t vs_popcnt32(uint32_t v) {
  uint32_t r;
  if (__builtin_expect(!vs_hw_popcnt, 0)) return (uint32_t) __builtin_popcount(v);
  __asm__("popcntl %1, %0" : "=r"(r) : "r"(v) : "cc");
  return r;
}
static inline uint64_t vs_popcnt64(uint64_t v) {
  uint64_t r;
  if (__builtin_expect(!vs_hw_popcnt, 0)) return (uint64_t) __builtin_popcountll(v);
  __asm__("popcntq %1, %0" : "=r"(r) : "r"(v) : "cc");
  return r;
}
#else
static inline void vs_hw_init(void) { }
static inline uint32_t vs_popcnt32(uint32_t v) { return (uint32_t) __builtin_popcount(v); }
static inline uint64_t vs_popcnt64(uint64_t v) { return (uint64_t) __builtin_popcountll(v); }
#endif

struct vs_inst {
  uint8_t *mem;                    /* memory 0's base (== memory->base, cached: it never moves) */
  vs_memory *memory;               /* memory 0 */
  vs_memory **memories;            /* every memory, imported then defined */
  uint32_t nmemories;
  vs_ref *fimp;                    /* function imports, bound: fimp[k] for function index k < nfuncs_imported */
  vs_ref *frefs;                   /* this instance's own functions as refs: frefs[i - nfuncs_imported] */
  uint64_t *globals;               /* defined globals' 64-bit slots: globals[g - nglobals_imported] */
  uint64_t **gimp;                 /* imported globals: the exporter's slot */
  vs_table **tables;               /* every table, imported then defined */
  const vs_tag **tags;             /* every tag, imported then defined */
  uint8_t *dropped;                /* per data segment: dropped (data.drop, or an active segment once applied) */
  vs_thread *thr;
  void *host;                      /* the loader's */
  uint8_t *edropped;               /* per element segment: dropped (elem.drop, or an active or declarative segment
                                    * once the instance is initialized) */
};

enum { VSMOD_FUNC = 0, VSMOD_TABLE = 1, VSMOD_MEMORY = 2, VSMOD_GLOBAL = 3, VSMOD_TAG = 4 };

/* an import: a function's signature; a global's letter, then 'm' when mutable; a tag's parameter letters; a table's
 * or memory's limits are in the descriptor's fields for them */
typedef struct { const char *module; const char *name; uint8_t kind; const char *sig; } vsmod_import;
typedef struct { const char *name; uint8_t kind; uint32_t index; } vsmod_export;

typedef struct {
  uint32_t abi;                    /* VSMOD_ABI */
  uint32_t nimports;
  const vsmod_import *imports;     /* every import, in the module's order (the kind's index space follows it) */
  uint32_t nexports;
  const vsmod_export *exports;
  uint32_t nfuncs_imported, nfuncs;                  /* the function index space, imports first */
  void *const *funcs;                                /* defined functions: funcs[i - nfuncs_imported] */
  const uint64_t *fsigs;                             /* every function's signature code, by index */
  uint32_t nglobals_imported, nglobals;
  const char *const *gsigs;                          /* every global by index: its letter, then 'm' when mutable */
  uint32_t ntables_imported, ntables;
  const uint32_t *table_min, *table_max;             /* every table, by index */
  uint32_t ntags_imported, ntags;
  const uint32_t *tag_nvals;                         /* every tag, by index */
  int has_memory, memory_imported;
  uint32_t mem_initial, mem_max;   /* pages; mem_max 65536 when the module declares none */
  int mem_shared;
  uint32_t ndata;
  void (*init)(vs_inst *);         /* globals' initial values, element segments, then active data segments */
  int32_t start;                   /* the Wasm start function's index, or -1 */
  uint32_t nelem;                  /* element segments (I->edropped's size) */
  uint32_t nmemories_imported, nmemories;
  const uint32_t *mem_initials, *mem_maxes;
  const int *mem_shareds;
} vsmod_desc;

/* Provided by the loader (exported from its executable; modules link against them at dlopen). */
void vs_trap(vs_inst *I, const char *what) __attribute__((noreturn));
int32_t vs_memory_grow(vs_inst *I, uint32_t delta);
int32_t vs_memory_grow_idx(vs_inst *I, uint32_t midx, uint32_t delta);
int32_t vs_table_grow(vs_inst *I, vs_table *t, uint32_t delta, const vs_ref *init);
vs_exn *vs_exn_new(vs_inst *I, const vs_tag *tag, uint32_t n);
void vs_throw(vs_inst *I, vs_exn *e) __attribute__((noreturn));
/* memory.atomic.wait32/64 and notify on an already bounds- and alignment-checked address: 0 woken, 1 not-equal,
 * 2 timed out (timeout < 0: forever); notify returns the number of waiters woken. */
int32_t vs_atomic_wait32(vs_inst *I, void *p, uint32_t expected, int64_t timeout_ns);
int32_t vs_atomic_wait64(vs_inst *I, void *p, uint64_t expected, int64_t timeout_ns);
int32_t vs_atomic_notify(vs_inst *I, void *p, uint32_t count);

typedef const vsmod_desc *(*vsmod_describe_fn)(void);

/* A signature's code: exact for up to 20 letters (3 bits each, ':' included, after a leading 1), FNV-1a with the top
 * bit set beyond that. The emitter computes the same codes (ModC.sigcode), so call_indirect compares one word. */
static inline uint64_t vs_sigcode(const char *s) {
  size_t n = strlen(s);
  if (n <= 20) {
    uint64_t c = 1;
    for (size_t k = 0; k < n; k++) {
      const char *p = strchr("ilfdr:", s[k]);
      c = (c << 3) | (uint64_t) (p ? p - "ilfdr:" + 1 : 7);
    }
    return c;
  }
  uint64_t h = 1469598103934665603ull;
  for (size_t k = 0; k < n; k++) { h ^= (uint8_t) s[k]; h *= 1099511628211ull; }
  return h | (1ull << 63);
}

/* Bounds. VS_GUARD (64-bit hosts; the loader reserves VSMOD_WINDOW): loads and stores are unchecked, the guard pages
 * trap. Otherwise every access checks addr + width against the memory's committed size. Bulk operations and atomic
 * stores and updates always check explicitly (their trap must come before any byte moves); an atomic load is a load
 * whose alignment is checked (ModC's ael). */
#define VS_BCHECK_M(I, m, a, w) do { if ((uint64_t) (a) + (w) > (m)->size) vs_trap((I), "out of bounds memory access"); } while (0)
#define VS_BCHECK(I, a, w) VS_BCHECK_M((I), (I)->memory, (a), (w))
#ifdef VS_GUARD
#define VS_CHECK_M(I, m, a, w) do { (void) (I); (void) (m); } while (0)
#define VS_CHECK(I, a, w) do { (void) (I); } while (0)
#else
#define VS_CHECK_M(I, m, a, w) VS_BCHECK_M((I), (m), (a), (w))
#define VS_CHECK(I, a, w) VS_BCHECK(I, a, w)
#endif

#endif
