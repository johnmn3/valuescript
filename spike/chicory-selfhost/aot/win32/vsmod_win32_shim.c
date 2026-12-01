/*
 * win32/vsmod_win32_shim.c — linked into every native module DLL on Windows (vs-aot's link, _WIN32 only).
 *
 * On Linux and macOS a module leaves vsmod.h's vs_* undefined and the dynamic linker binds them to the loader's
 * executable (-rdynamic; -undefined dynamic_lookup). A PE DLL cannot leave a symbol undefined, so here each vs_* is a
 * forwarder through a pointer the loader fills: dlopen (win32/vs_platform_win32.c) calls vsmod_win32_bind with a lookup
 * over the host executable's exports before vsmod_describe runs. The emitter's C, vsmod.h and the cache key's toolchain
 * id are unchanged; only the Windows link recipe names this file.
 */
#include "../vsmod.h"
#include <stddef.h>
#define VS_HOSTFNS(X) \
  X(vs_trap) X(vs_memory_grow) X(vs_memory_grow_idx) X(vs_table_grow) X(vs_exn_new) X(vs_throw) \
  X(vs_atomic_wait32) X(vs_atomic_wait64) X(vs_atomic_notify)
#define VS_PTR(n) static __typeof__(&n) p_##n;
VS_HOSTFNS(VS_PTR)
__declspec(dllexport) int vsmod_win32_bind(void *(*lookup)(const char *)) {
  int missing = 0;
#define VS_GET(n) if (!(p_##n = (__typeof__(&n)) lookup(#n))) missing++;
  VS_HOSTFNS(VS_GET)
  return missing;
}
void vs_trap(vs_inst *I, const char *what) { p_vs_trap(I, what); __builtin_unreachable(); }
int32_t vs_memory_grow(vs_inst *I, uint32_t delta) { return p_vs_memory_grow(I, delta); }
int32_t vs_memory_grow_idx(vs_inst *I, uint32_t midx, uint32_t delta) { return p_vs_memory_grow_idx(I, midx, delta); }
int32_t vs_table_grow(vs_inst *I, vs_table *t, uint32_t delta, const vs_ref *init) { return p_vs_table_grow(I, t, delta, init); }
vs_exn *vs_exn_new(vs_inst *I, const vs_tag *tag, uint32_t n) { return p_vs_exn_new(I, tag, n); }
void vs_throw(vs_inst *I, vs_exn *e) { p_vs_throw(I, e); __builtin_unreachable(); }
int32_t vs_atomic_wait32(vs_inst *I, void *p, uint32_t e, int64_t t) { return p_vs_atomic_wait32(I, p, e, t); }
int32_t vs_atomic_wait64(vs_inst *I, void *p, uint64_t e, int64_t t) { return p_vs_atomic_wait64(I, p, e, t); }
int32_t vs_atomic_notify(vs_inst *I, void *p, uint32_t c) { return p_vs_atomic_notify(I, p, c); }
