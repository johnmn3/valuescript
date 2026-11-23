/*
 * vsmod.h — the C interface between a native module and the loader (docs/chicory-selfhost/MODULES-SCOPE.md, M1).
 *
 * A Wasm module compiled by the module compiler (emit-c: Endive's parser + a C emitter) is one C file, built by the
 * host's C compiler into one shared object. It exports exactly one symbol, `vsmod_describe`, returning a vsmod_desc:
 * its imports by (module, name, signature), its exports by name, its memory limits, an init function (active data
 * segments, globals) and the Wasm start function if any. The loader (vs-load.c) resolves every import by exact name,
 * owns the memory, and calls in; it decides nothing a program means (dynamic-link ABI §3, the embedder rule).
 *
 * Signatures are strings of value letters, params ':' results: i = i32, l = i64, f = f32, d = f64, r = reference.
 * Every compiled function, export and import takes the instance as its first C argument; a Wasm function with one
 * result returns it, with none returns void (more than one result: not in M1).
 * Little-endian hosts only (x86_64, aarch64), as Wasm memory is little-endian and loads are memcpy.
 */
#ifndef VSMOD_H
#define VSMOD_H
#include <setjmp.h>
#include <stdint.h>
#include <string.h>

#define VSMOD_ABI 2u /* 2: exceptions (vs_handler, vs_exn, vs_throw), atomics, tables (M2) */
#define VSMOD_PAGE 65536u

typedef struct vs_inst vs_inst;

typedef struct {
  const char *module;
  const char *name;
  const char *sig;
} vsmod_import;

typedef struct {
  const char *name;
  void *fn;
  const char *sig;
} vsmod_export;

typedef struct {
  uint32_t abi;                    /* VSMOD_ABI */
  uint32_t nimports;
  const vsmod_import *imports;     /* function imports, in the module's import order */
  uint32_t nexports;
  const vsmod_export *exports;     /* function exports */
  int has_memory;                  /* a defined memory (an imported one: not in M1) */
  uint32_t mem_initial, mem_max;   /* pages; mem_max 65536 when the module declares none */
  int mem_shared;
  uint32_t nglobals;               /* 64-bit slots the module's globals take in vs_inst.globals */
  void (*init)(vs_inst *);         /* globals' initial values, then active data segments */
  void (*start)(vs_inst *);        /* the Wasm start function, or 0 */
} vsmod_desc;

/* Exceptions (Wasm exnref, M2). A tag is the address of a vs_tag the defining module owns (identity, not index, so
 * a tag can cross modules). An exception is a heap vs_exn: its tag and its payload, each value as 64 bits (i32 and f32
 * zero-extended bit patterns, references as pointers). try_table pushes a vs_handler on its instance's chain;
 * vs_throw longjmps to the innermost one, or traps when there is none. */
typedef struct vs_tag { const char *name; uint32_t nvals; } vs_tag;
typedef struct vs_exn { const vs_tag *tag; uint32_t n; uint64_t v[]; } vs_exn;
typedef struct vs_handler { jmp_buf jb; struct vs_handler *prev; } vs_handler;

struct vs_inst {
  uint8_t *mem;                    /* the guest's byte 0 */
  uint64_t mem_size;               /* bytes */
  uint32_t mem_pages, mem_max;
  void **imports;                  /* resolved import functions, in vsmod_desc.imports order */
  uint64_t *globals;
  void *host;                      /* the loader's own state (WASI argv, the trap frame) */
  vs_handler *handlers;            /* innermost try_table first */
  vs_exn *exn;                     /* the exception being delivered to a handler */
};

/* Provided by the loader (exported from its executable; modules link against them at dlopen). */
void vs_trap(vs_inst *I, const char *what) __attribute__((noreturn));
int32_t vs_memory_grow(vs_inst *I, uint32_t delta);
vs_exn *vs_exn_new(vs_inst *I, const vs_tag *tag, uint32_t n);
void vs_throw(vs_inst *I, vs_exn *e) __attribute__((noreturn));
/* memory.atomic.wait32/64 and notify on an already bounds- and alignment-checked address: 0 woken, 1 not-equal,
 * 2 timed out (timeout < 0: forever); notify returns the number of waiters woken. */
int32_t vs_atomic_wait32(vs_inst *I, void *p, uint32_t expected, int64_t timeout_ns);
int32_t vs_atomic_wait64(vs_inst *I, void *p, uint64_t expected, int64_t timeout_ns);
int32_t vs_atomic_notify(vs_inst *I, void *p, uint32_t count);

typedef const vsmod_desc *(*vsmod_describe_fn)(void);

/* Bounds: every access checks addr + width <= mem_size (portable; guard pages are MODULES-SCOPE FM4's other arm). */
#define VS_CHECK(I, a, w) do { if ((uint64_t)(a) + (w) > (I)->mem_size) vs_trap((I), "out of bounds memory access"); } while (0)

#endif
