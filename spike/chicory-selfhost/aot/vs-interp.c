/*
 * vs-interp — the interpreter tier for native modules (docs/chicory-selfhost/STATUS.md, "Interpreter tier (M6)").
 *
 *   vs-interp [options] [--dir <host>[::<guest>]]... <module.vsi|module.so> <argv0> [args...]
 *
 *   --so <m.so>          the module's compiled build (emit-c + cc, ABI 3): its functions may run compiled
 *   --compiled <spec>    which functions start compiled (needs --so): none (default), all, odd, even, k%n=r, or a
 *                        list of function indices and ranges a-b, comma-separated
 *   --promote <N>        promote a function past N calls + loop back-edges: its vs_ref is swapped to the compiled
 *                        build — at once when --so was given, else after a background build (--wasm); a module
 *                        with neither stays interpreted
 *   --wasm <m.wasm>      the module's .wasm, for the background build (vs-aot --build, cached by content)
 *   --engine <path>      the native build, `<path> --build <m.wasm>` printing the object (default: vs-aot beside
 *                        this executable)
 *   --link <name>=<m>    instantiate module m (.vsi interpreted, .so compiled) first and let later modules import
 *                        it as <name> (wasmtime's --preload); a linked .vsi promotes into <m>.so when that exists,
 *                        else into a background build of <m>.wasm when that exists
 *   --stats              counts and times on stderr at exit
 *
 * An exception no handler catches ends the run with 1, as wasmtime 45 ends it (vs-load's own default is 134); a
 * trap ends it with 134.
 *
 * A module runs at once from its IR (emit-c/spike/modc/ModI.java: Endive's parser + a register-machine bytecode),
 * under the runtime of vs-load.c (memories, tables, exceptions, wait/notify, WASI, instantiation — included with
 * VSRT_NO_MAIN). Every function is reached through a vs_ref (vsmod.h, ABI 3), interpreted or compiled alike: an
 * interpreted function's ref is {sig, the ENTRY adapter of its signature, its context}, and its context begins with
 * a copy of the instance, so compiled code handed that context as its vs_inst runs exactly as with the instance.
 * That is what lets a module be part-interpreted, part-compiled, and what makes promotion one word: a hot function's
 * ref keeps its context and has only its code pointer swapped (its frefs entry, which every table entry holding it
 * points at, and every import slot in another instance bound to it), so a caller reading the ref mid-swap sees old
 * code or new, both correct.
 *
 * The bytecode: 32-bit words, an opcode then its operands, the destination first; a slot is a 64-bit cell of the
 * frame (locals, then one per operand-stack depth, then a scratch slot), an i32 or f32 zero-extended. Dispatch is
 * computed goto. Memory accesses rely on the loader's guard window (VS_GUARD's rule: an access past the committed
 * size faults inside the window and is reported as Wasm's trap); bulk and atomic accesses check explicitly.
 *
 * VS_INTERP_LIB: another host that has already included vs-load.c (the native embedder, vs-embed-native.c, which runs
 * a newly emitted session record on this tier) includes this file for the interpreter, the IR reader and promotion,
 * and brings its own main; it declares vs_trap first. An IR this host cannot read is then an error returned
 * (ir_parse: 0, ir_error), never the end of the process, and the background build may be the host's own (imod.native).
 */
#ifndef VS_INTERP_LIB
#define VSRT_NO_MAIN
#include "vs-load.c"
#endif
#include <math.h>
#include <spawn.h>
#include <sys/wait.h>

extern char **environ;

typedef union val { uint64_t u; int64_t l; uint32_t ui; int32_t i; float f; double d; void *r; } val;
typedef struct ifn ifn;
typedef struct imod imod;
typedef uint64_t (*callout_fn)(const vs_ref *, const val *, const uint32_t *);
/* a signature with more than one result: its CALLOUT writes them to consecutive slots (vsmod.h: the callee returns
 * them as a struct) */
typedef void (*calloutn_fn)(const vs_ref *, const val *, const uint32_t *, val *);
typedef struct { const char *sig; void *entry; callout_fn out; calloutn_fn outn; } vs_adapter;
static void interp_entry(ifn *F, const val *A, val *ret);
#include "vs-interp-adapters.h"

/* ---- the ISA: ModI.ISA's order exactly (the loader compares the IR's list with this one, named) ---- */
#define ISA_OTHER(X) X(UNREACHABLE) X(BR) X(BRIF) X(BRIFNOT) X(BRTABLE) X(BROUT) X(RET) X(RET0) X(LOOP) X(TRY) \
  X(THROW) X(THROWREF) X(CALL) X(CALLI) X(MOV) X(CONST32) X(CONST64) X(SELECT) X(GGET) X(GSET) X(REFFUNC) \
  X(LD32) X(LD64) X(LD8S32) X(LD8U) X(LD16S32) X(LD16U) X(LD8S64) X(LD16S64) X(LD32S64) X(LD32U) X(ST8) X(ST16) \
  X(ST32) X(ST64) X(MSIZE) X(MGROW) X(MFILL) X(MCOPY) X(MINIT) X(DDROP) \
  X(ALD8) X(ALD16) X(ALD32) X(ALD64) X(AST8) X(AST16) X(AST32) X(AST64) \
  X(AADD8) X(AADD16) X(AADD32) X(AADD64) X(ASUB8) X(ASUB16) X(ASUB32) X(ASUB64) X(AAND8) X(AAND16) X(AAND32) \
  X(AAND64) X(AOR8) X(AOR16) X(AOR32) X(AOR64) X(AXOR8) X(AXOR16) X(AXOR32) X(AXOR64) X(AXCHG8) X(AXCHG16) \
  X(AXCHG32) X(AXCHG64) X(ACMPXCHG8) X(ACMPXCHG16) X(ACMPXCHG32) X(ACMPXCHG64) X(AWAIT32) X(AWAIT64) X(ANOTIFY) \
  X(AFENCE) X(TGET) X(TSET) X(TSIZE) X(TGROW) X(TFILL) X(TCOPY) X(TINIT) X(EDROP) X(CALLN) X(CALLIN) X(RETN)
#define ISA_NUM(X) X(I32_EQZ) X(I32_EQ) X(I32_NE) X(I32_LT_S) X(I32_LT_U) X(I32_GT_S) X(I32_GT_U) X(I32_LE_S) \
  X(I32_LE_U) X(I32_GE_S) X(I32_GE_U) X(I32_CLZ) X(I32_CTZ) X(I32_POPCNT) X(I32_ADD) X(I32_SUB) X(I32_MUL) \
  X(I32_DIV_S) X(I32_DIV_U) X(I32_REM_S) X(I32_REM_U) X(I32_AND) X(I32_OR) X(I32_XOR) X(I32_SHL) X(I32_SHR_S) \
  X(I32_SHR_U) X(I32_ROTL) X(I32_ROTR) \
  X(I64_EQZ) X(I64_EQ) X(I64_NE) X(I64_LT_S) X(I64_LT_U) X(I64_GT_S) X(I64_GT_U) X(I64_LE_S) X(I64_LE_U) \
  X(I64_GE_S) X(I64_GE_U) X(I64_CLZ) X(I64_CTZ) X(I64_POPCNT) X(I64_ADD) X(I64_SUB) X(I64_MUL) X(I64_DIV_S) \
  X(I64_DIV_U) X(I64_REM_S) X(I64_REM_U) X(I64_AND) X(I64_OR) X(I64_XOR) X(I64_SHL) X(I64_SHR_S) X(I64_SHR_U) \
  X(I64_ROTL) X(I64_ROTR) \
  X(F32_EQ) X(F32_NE) X(F32_LT) X(F32_GT) X(F32_LE) X(F32_GE) X(F64_EQ) X(F64_NE) X(F64_LT) X(F64_GT) X(F64_LE) \
  X(F64_GE) X(F32_ABS) X(F32_NEG) X(F32_CEIL) X(F32_FLOOR) X(F32_TRUNC) X(F32_NEAREST) X(F32_SQRT) X(F32_ADD) \
  X(F32_SUB) X(F32_MUL) X(F32_DIV) X(F32_MIN) X(F32_MAX) X(F32_COPYSIGN) X(F64_ABS) X(F64_NEG) X(F64_CEIL) \
  X(F64_FLOOR) X(F64_TRUNC) X(F64_NEAREST) X(F64_SQRT) X(F64_ADD) X(F64_SUB) X(F64_MUL) X(F64_DIV) X(F64_MIN) \
  X(F64_MAX) X(F64_COPYSIGN) \
  X(I32_WRAP_I64) X(I32_TRUNC_F32_S) X(I32_TRUNC_F32_U) X(I32_TRUNC_F64_S) X(I32_TRUNC_F64_U) X(I64_EXTEND_I32_S) \
  X(I64_EXTEND_I32_U) X(I64_TRUNC_F32_S) X(I64_TRUNC_F32_U) X(I64_TRUNC_F64_S) X(I64_TRUNC_F64_U) \
  X(F32_CONVERT_I32_S) X(F32_CONVERT_I32_U) X(F32_CONVERT_I64_S) X(F32_CONVERT_I64_U) X(F32_DEMOTE_F64) \
  X(F64_CONVERT_I32_S) X(F64_CONVERT_I32_U) X(F64_CONVERT_I64_S) X(F64_CONVERT_I64_U) X(F64_PROMOTE_F32) \
  X(I32_EXTEND_8_S) X(I32_EXTEND_16_S) X(I64_EXTEND_8_S) X(I64_EXTEND_16_S) X(I64_EXTEND_32_S) \
  X(I32_TRUNC_SAT_F32_S) X(I32_TRUNC_SAT_F32_U) X(I32_TRUNC_SAT_F64_S) X(I32_TRUNC_SAT_F64_U) \
  X(I64_TRUNC_SAT_F32_S) X(I64_TRUNC_SAT_F32_U) X(I64_TRUNC_SAT_F64_S) X(I64_TRUNC_SAT_F64_U)
#define ISA_IMM(X) X(I32_ADD_I) X(I32_MUL_I) X(I32_AND_I) X(I32_OR_I) X(I32_XOR_I) X(I32_SHL_I) X(I32_SHR_S_I) \
  X(I32_SHR_U_I) X(I32_EQ_I) X(I32_NE_I) X(I32_LT_S_I) X(I32_LT_U_I) X(I32_GT_S_I) X(I32_GT_U_I) X(I32_LE_S_I) \
  X(I32_LE_U_I) X(I32_GE_S_I) X(I32_GE_U_I) \
  X(I64_ADD_I) X(I64_MUL_I) X(I64_AND_I) X(I64_OR_I) X(I64_XOR_I) X(I64_SHL_I) X(I64_SHR_S_I) X(I64_SHR_U_I) \
  X(I64_EQ_I) X(I64_NE_I) X(I64_LT_S_I) X(I64_LT_U_I) X(I64_GT_S_I) X(I64_GT_U_I) X(I64_LE_S_I) X(I64_LE_U_I) \
  X(I64_GE_S_I) X(I64_GE_U_I) X(I32_ROTL_I) X(I32_ROTR_I) X(I64_ROTL_I) X(I64_ROTR_I)
#define ISA_FUSED(X) X(BR_EQ) X(BR_NE) X(BR_LT_S) X(BR_LT_U) X(BR_GT_S) X(BR_GT_U) X(BR_LE_S) X(BR_LE_U) X(BR_GE_S) \
  X(BR_GE_U) X(BR_EQ_I) X(BR_NE_I) X(BR_LT_S_I) X(BR_LT_U_I) X(BR_GT_S_I) X(BR_GT_U_I) X(BR_LE_S_I) X(BR_LE_U_I) \
  X(BR_GE_S_I) X(BR_GE_U_I) X(BRG) X(BRGNOT)
#define ISA_ALL(X) ISA_OTHER(X) ISA_NUM(X) ISA_IMM(X) ISA_FUSED(X)
#define ISA_STR(n) #n,
static const char *const ISA_NAMES[] = { ISA_ALL(ISA_STR) };
#define NISA (sizeof ISA_NAMES / sizeof *ISA_NAMES)

/* ---- the module and its functions ---- */
typedef struct {
  uint64_t code;                   /* vs_sigcode */
  const vs_adapter *ad;            /* its adapter pair, or 0: no function of this signature is interpretable */
  void *entry;                     /* ad->entry, or a value no ref holds */
  callout_fn out;
  calloutn_fn outn;                /* ad->outn: more than one result */
} isig;

struct ifn {
  vs_inst inst;                    /* a copy of the instance, made once it is complete: what compiled code gets */
  imod *M;
  const uint32_t *code;            /* 0: not interpretable */
  uint32_t nparams, nlocals, nslots, fidx;
  uint32_t count;                  /* calls + loop back-edges, for promotion */
  int state;                       /* 0 interpreted, 1 promotion requested, 2 compiled */
  double t_hot;                    /* when it crossed the threshold */
  vs_ref **slots;                  /* import slots in other instances bound to this function (promotion swaps them) */
  uint32_t nslotrefs;
  const char *why;                 /* not interpretable: the reason */
};

typedef struct { uint32_t kind; uint64_t v; } cexpr;   /* 0 bits, 1 global.get, 2 ref.null, 3 ref.func */
typedef struct { int active; uint32_t mem; cexpr off; const uint8_t *bytes; uint32_t len; } idata;
typedef struct { uint32_t kind, table; cexpr off; uint32_t n; const int32_t *items; } ielem;

struct imod {
  const char *path;
  uint32_t nsigs;
  isig *sig;
  uint32_t nfi, nf;
  uint32_t *fsig;                  /* every function's signature index */
  uint32_t ngi, ng;
  uint32_t *gletter;
  cexpr *ginit;
  uint32_t ntagi, ntag;
  char **tagl;                     /* every tag's parameter letters */
  uint32_t ndata, nelem;
  idata *data;
  ielem *elem;
  vsmod_desc desc;
  module mod;
  vs_inst *I;
  ifn *F;                          /* defined functions' contexts: F[i] is function nfi + i */
  uint64_t **gp;                   /* every global's slot */
  /* the compiled tier */
  const vsmod_desc *sod;           /* the compiled build's descriptor, once loaded */
  uint32_t threshold;              /* promotion: 0 off */
  const char *wasm, *engine;
  /* the host's own native build (VS_INTERP_LIB): the module's compiled build's path into so; 1 when it has one. Absent,
   * the background build is `<engine> --build <wasm>`. */
  int (*native)(imod *M, char *so, size_t cap);
  void *native_arg;
  pthread_mutex_t mu;
  int ready, build_started, build_failed;
  uint32_t *wanted, nwanted, capwanted;
  double t_request, t_ready, t_swapped_last, t_build;
  uint32_t nswapped, ninterp, ncompiled;
  struct { uint32_t fidx, count, nslotrefs; double t_hot, t; } swaps[8]; /* the first swaps, for --stats */
  /* counts */
  uint64_t n_direct, n_out, n_entry;
};

static double T_MAIN;
#define RUN_RET 0xffffffffu

/* An IR this tier cannot read: the end of the run (70); under VS_INTERP_LIB, while a host reads one through ir_parse,
 * an error returned to it (ir_error), never the end of the host's process. */
static __thread jmp_buf *ir_jb;
static __thread char ir_error[320];
static __attribute__((noreturn)) void ir_die(const char *fmt, const char *a, const char *b) {
  if (ir_jb) {
    snprintf(ir_error, sizeof ir_error, fmt, a, b);
    longjmp(*ir_jb, 1);
  }
  fprintf(stderr, "vs-interp: ");
  fprintf(stderr, fmt, a, b);
  fputc('\n', stderr);
  exit(70);
}

/* ---- arithmetic with Wasm's traps (the C emitter's prelude, the same rules) ---- */
static inline int32_t i32_div_s(vs_inst *I, int32_t a, int32_t b) {
  if (!b) vs_trap(I, "integer divide by zero");
  if (a == INT32_MIN && b == -1) vs_trap(I, "integer overflow");
  return a / b;
}
static inline uint32_t i32_div_u(vs_inst *I, uint32_t a, uint32_t b) { if (!b) vs_trap(I, "integer divide by zero"); return a / b; }
static inline int32_t i32_rem_s(vs_inst *I, int32_t a, int32_t b) { if (!b) vs_trap(I, "integer divide by zero"); return b == -1 ? 0 : a % b; }
static inline uint32_t i32_rem_u(vs_inst *I, uint32_t a, uint32_t b) { if (!b) vs_trap(I, "integer divide by zero"); return a % b; }
static inline int64_t i64_div_s(vs_inst *I, int64_t a, int64_t b) {
  if (!b) vs_trap(I, "integer divide by zero");
  if (a == INT64_MIN && b == -1) vs_trap(I, "integer overflow");
  return a / b;
}
static inline uint64_t i64_div_u(vs_inst *I, uint64_t a, uint64_t b) { if (!b) vs_trap(I, "integer divide by zero"); return a / b; }
static inline int64_t i64_rem_s(vs_inst *I, int64_t a, int64_t b) { if (!b) vs_trap(I, "integer divide by zero"); return b == -1 ? 0 : a % b; }
static inline uint64_t i64_rem_u(vs_inst *I, uint64_t a, uint64_t b) { if (!b) vs_trap(I, "integer divide by zero"); return a % b; }
static inline uint32_t rotl32(uint32_t x, uint32_t n) { n &= 31; return (x << n) | (x >> ((32 - n) & 31)); }
static inline uint32_t rotr32(uint32_t x, uint32_t n) { n &= 31; return (x >> n) | (x << ((32 - n) & 31)); }
static inline uint64_t rotl64(uint64_t x, uint64_t n) { n &= 63; return (x << n) | (x >> ((64 - n) & 63)); }
static inline uint64_t rotr64(uint64_t x, uint64_t n) { n &= 63; return (x >> n) | (x << ((64 - n) & 63)); }
static inline float f32_min(float a, float b) { if (a != a || b != b) return a + b; if (a == b) return signbit(a) ? a : b; return a < b ? a : b; }
static inline float f32_max(float a, float b) { if (a != a || b != b) return a + b; if (a == b) return signbit(a) ? b : a; return a > b ? a : b; }
static inline double f64_min(double a, double b) { if (a != a || b != b) return a + b; if (a == b) return signbit(a) ? a : b; return a < b ? a : b; }
static inline double f64_max(double a, double b) { if (a != a || b != b) return a + b; if (a == b) return signbit(a) ? b : a; return a > b ? a : b; }
#define TRUNC(name, R, F, LO_OK, HI) static inline R name(vs_inst *I, F x) { \
  if (x != x) vs_trap(I, "invalid conversion to integer"); \
  if (!(LO_OK) || !(x < HI)) vs_trap(I, "integer overflow"); \
  return (R) x; }
TRUNC(i32_trunc_f32_s, int32_t, float, x >= -2147483648.0f, 2147483648.0f)
TRUNC(i32_trunc_f32_u, uint32_t, float, x > -1.0f, 4294967296.0f)
TRUNC(i32_trunc_f64_s, int32_t, double, x > -2147483649.0, 2147483648.0)
TRUNC(i32_trunc_f64_u, uint32_t, double, x > -1.0, 4294967296.0)
TRUNC(i64_trunc_f32_s, int64_t, float, x >= -9223372036854775808.0f, 9223372036854775808.0f)
TRUNC(i64_trunc_f32_u, uint64_t, float, x > -1.0f, 18446744073709551616.0f)
TRUNC(i64_trunc_f64_s, int64_t, double, x >= -9223372036854775808.0, 9223372036854775808.0)
TRUNC(i64_trunc_f64_u, uint64_t, double, x > -1.0, 18446744073709551616.0)
#define TSAT(name, R, U, F, LO, HI, RMIN, RMAX) static inline R name(F x) { \
  if (x != x) return 0; \
  if (x <= LO) return (R) RMIN; \
  if (x >= HI) return (R) RMAX; \
  return (R) (U) x; }
TSAT(i32_trunc_sat_f32_s, int32_t, int32_t, float, -2147483648.0f, 2147483648.0f, INT32_MIN, INT32_MAX)
TSAT(i32_trunc_sat_f32_u, uint32_t, uint32_t, float, -1.0f, 4294967296.0f, 0, UINT32_MAX)
TSAT(i32_trunc_sat_f64_s, int32_t, int32_t, double, -2147483649.0, 2147483648.0, INT32_MIN, INT32_MAX)
TSAT(i32_trunc_sat_f64_u, uint32_t, uint32_t, double, -1.0, 4294967296.0, 0, UINT32_MAX)
TSAT(i64_trunc_sat_f32_s, int64_t, int64_t, float, -9223372036854775808.0f, 9223372036854775808.0f, INT64_MIN, INT64_MAX)
TSAT(i64_trunc_sat_f32_u, uint64_t, uint64_t, float, -1.0f, 18446744073709551616.0f, 0, UINT64_MAX)
TSAT(i64_trunc_sat_f64_s, int64_t, int64_t, double, -9223372036854775808.0, 9223372036854775808.0, INT64_MIN, INT64_MAX)
TSAT(i64_trunc_sat_f64_u, uint64_t, uint64_t, double, -1.0, 18446744073709551616.0, 0, UINT64_MAX)

static inline uint8_t *aea(vs_inst *I, uint32_t a, uint32_t off, uint32_t w) {
  uint64_t e = (uint64_t) a + off;
  VS_BCHECK(I, e, w);
  if (e & (w - 1)) vs_trap(I, "unaligned atomic");
  return I->mem + e;
}

/* ---- promotion ---- */
/* one word per ref: the function's frefs entry (which every table entry holding the function points at) and every
 * import slot bound to it keep their instance (the context) and get the compiled code; a reader sees either */
static void swap_in(imod *M, uint32_t i) {
  ifn *F = &M->F[i];
  void *cfn = M->sod->funcs[i];
  __atomic_store_n(&M->I->frefs[i].fn, cfn, __ATOMIC_RELEASE);
  for (uint32_t k = 0; k < F->nslotrefs; k++) __atomic_store_n(&F->slots[k]->fn, cfn, __ATOMIC_RELEASE);
  F->state = 2;
  double t = now_ms();
  pthread_mutex_lock(&M->mu);
  if (M->nswapped < 8) {
    M->swaps[M->nswapped].fidx = F->fidx;
    M->swaps[M->nswapped].count = F->count;
    M->swaps[M->nswapped].nslotrefs = F->nslotrefs;
    M->swaps[M->nswapped].t_hot = F->t_hot;
    M->swaps[M->nswapped].t = t;
  }
  M->nswapped++;
  M->t_swapped_last = t;
  pthread_mutex_unlock(&M->mu);
}

/* an import slot of some instance bound to an interpreted function: remembered, so promotion swaps it too */
static void note_import_slots(vs_inst *I, uint32_t nfi) {
  for (uint32_t k = 0; k < nfi; k++) {
    vs_ref *r = &I->fimp[k];
    const vs_adapter *ad = 0;
    for (uint32_t a = 0; a < NADAPTERS; a++) if (ADAPTERS[a].entry == r->fn) { ad = &ADAPTERS[a]; break; }
    if (!ad) continue;
    ifn *F = (ifn *) r->inst;
    F->slots = realloc(F->slots, (F->nslotrefs + 1) * sizeof *F->slots);
    F->slots[F->nslotrefs++] = r;
  }
}

/* dlopen reads a name without a slash as a library to search for: a file path is made one */
static const char *dl_path(const char *p) {
  if (strchr(p, '/')) return p;
  char *q = malloc(strlen(p) + 3);
  strcpy(q, "./");
  strcat(q, p);
  return q;
}

static const vsmod_desc *so_open(imod *M, const char *path) {
  void *so = dlopen(dl_path(path), RTLD_NOW | RTLD_LOCAL);
  if (!so) { fprintf(stderr, "vs-interp: dlopen: %s\n", dlerror()); return 0; }
  vsmod_describe_fn describe = (vsmod_describe_fn) dlsym(so, "vsmod_describe");
  if (!describe) { fprintf(stderr, "vs-interp: %s exports no vsmod_describe\n", path); return 0; }
  const vsmod_desc *d = describe();
  if (d->abi != VSMOD_ABI || d->nfuncs != M->nf || d->nfuncs_imported != M->nfi) {
    fprintf(stderr, "vs-interp: %s is not this module's build (ABI %u, %u functions)\n", path, d->abi, d->nfuncs);
    return 0;
  }
  for (uint32_t f = 0; f < M->nf; f++)
    if (d->fsigs[f] != M->sig[M->fsig[f]].code) {
      fprintf(stderr, "vs-interp: %s: function %u's signature differs from the IR's\n", path, f);
      return 0;
    }
  return d;
}

/* the background build: vs-aot --build <module.wasm> (Endive + the C emitter + cc, cached by content; it prints the
 * native object's path), then dlopen, then every function waiting for it is swapped in. Its stderr (vs-aot's progress
 * lines) goes to a log of its own, $TMPDIR/vs-interp-build.<module's file name>.log — one per module name, overwritten by
 * the next build of it (a build outlives a short program, so its log cannot always be removed) and named by a failed
 * one: the program's own stderr carries only the program (2026-11-24: the build's lines on it broke `vs run`'s stderr
 * parity with the bash, so the front kept `vs run` on the native engine). A host with its own build (imod.native: the
 * native embedder's resident emitter + cc into its cache) gives the object's path instead. */
/* copy file `from` to `to`; 1 when every byte arrived */
static int copy_file(const char *from, const char *to) {
  FILE *i = fopen(from, "rb");
  if (!i) return 0;
  FILE *o = fopen(to, "wb");
  if (!o) { fclose(i); return 0; }
  char buf[65536];
  size_t n;
  int ok = 1;
  while ((n = fread(buf, 1, sizeof buf, i)) > 0) if (fwrite(buf, 1, n, o) != n) { ok = 0; break; }
  if (ferror(i)) ok = 0;
  fclose(i);
  if (fclose(o) != 0) ok = 0;
  return ok;
}

static int engine_build(imod *M, char *so, size_t cap) {
  int pfd[2];
  char blog[4200];
  const char *td = getenv("TMPDIR");
  {
    const char *b = strrchr(M->wasm, '/');
    snprintf(blog, sizeof blog, "%s/vs-interp-build.%s.log", td && *td ? td : "/tmp", b ? b + 1 : M->wasm);
  }
  /* the build's own copy of the module and its <stem>.names (vs-aot keys and names the object by them): the program
   * may end, and its runner remove the module's directory, while the build still reads them. MEASURED before
   * (2026-11-26): `vs -e` on the interpreter tier — the run's scratch directory /tmp/vs-run.<…>/ was removed under the
   * build, ModC threw NoSuchFileException on e.names, and vs-aot kept the module's key as failed, so every later run of
   * the same program said "failed earlier" */
  char dir[4200], cw[4400], cn[4400], wn[4400];
  snprintf(dir, sizeof dir, "%s/vs-interp-build.XXXXXX", td && *td ? td : "/tmp");
  if (!mkdtemp(dir)) return 0;
  const char *base = strrchr(M->wasm, '/');
  base = base ? base + 1 : M->wasm;
  snprintf(cw, sizeof cw, "%s/%s", dir, base);
  snprintf(wn, sizeof wn, "%s", M->wasm);
  size_t wl = strlen(wn);
  if (wl > 5 && !strcmp(wn + wl - 5, ".wasm")) snprintf(wn + wl - 5, sizeof wn - (wl - 5), ".names");
  snprintf(cn, sizeof cn, "%s", cw);
  size_t cl = strlen(cn);
  if (cl > 5 && !strcmp(cn + cl - 5, ".wasm")) snprintf(cn + cl - 5, sizeof cn - (cl - 5), ".names");
  if (!copy_file(M->wasm, cw)) { rmdir(dir); return 0; }
  int has_names = access(wn, R_OK) == 0 && copy_file(wn, cn);
  if (pipe(pfd) != 0) { unlink(cw); if (has_names) unlink(cn); rmdir(dir); return 0; }
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, pfd[1], 1);
  posix_spawn_file_actions_addclose(&fa, pfd[0]);
  posix_spawn_file_actions_addopen(&fa, 2, blog, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  /* the build removes its own copy when it ends: it outlives a program that ends first (the builder thread's cleanup
   * below then never runs) */
  char *argv[] = { "/bin/sh", "-c", "\"$1\" --build \"$2\"; s=$?; rm -rf \"$3\"; exit $s", "vs-interp-build",
                   (char *) M->engine, cw, dir, 0 };
  pid_t pid;
  if (posix_spawn(&pid, "/bin/sh", &fa, 0, argv, environ) != 0) {
    fprintf(stderr, "vs-interp: cannot run %s\n", M->engine);
    unlink(cw); if (has_names) unlink(cn); rmdir(dir);
    return 0;
  }
  close(pfd[1]);
  size_t n = 0;
  ssize_t r;
  while (n < cap - 1 && (r = read(pfd[0], so + n, cap - 1 - n)) > 0) n += (size_t) r;
  close(pfd[0]);
  so[n] = 0;
  while (n && (so[n - 1] == '\n' || so[n - 1] == '\r')) so[--n] = 0;
  int st = 0;
  waitpid(pid, &st, 0);
  unlink(cw);
  if (has_names) unlink(cn);
  rmdir(dir);
  if (!WIFEXITED(st) || WEXITSTATUS(st) != 0 || !n) {
    fprintf(stderr, "vs-interp: background build of %s failed (status %d; log %s); the module stays interpreted\n",
            M->wasm, st, blog);
    return 0;
  }
  remove(blog);
  return 1;
}

static void *builder(void *arg) {
  imod *M = arg;
  char so[4600];
  double t0 = now_ms();
  int ok = M->native ? M->native(M, so, sizeof so) : engine_build(M, so, sizeof so);
  M->t_build = now_ms() - t0;
  const vsmod_desc *d = ok ? so_open(M, so) : 0;
  if (!d) { M->build_failed = 1; return 0; }
  pthread_mutex_lock(&M->mu);
  M->sod = d;
  M->ready = 1;
  M->t_ready = now_ms();
  uint32_t nw = M->nwanted;
  uint32_t *w = M->wanted;
  M->wanted = 0;
  M->nwanted = M->capwanted = 0;
  pthread_mutex_unlock(&M->mu);
  for (uint32_t k = 0; k < nw; k++) swap_in(M, w[k]);
  free(w);
  return 0;
}

static void hot(ifn *F) {
  imod *M = F->M;
  if (!M->threshold || F->state || M->build_failed) return;
  uint32_t i = F->fidx - M->nfi;
  F->t_hot = now_ms();
  pthread_mutex_lock(&M->mu);
  if (M->ready) {
    pthread_mutex_unlock(&M->mu);
    if (!M->t_request) M->t_request = now_ms();
    swap_in(M, i);
    return;
  }
  F->state = 1;
  if (M->nwanted == M->capwanted) {
    M->capwanted = M->capwanted ? 2 * M->capwanted : 64;
    M->wanted = realloc(M->wanted, M->capwanted * sizeof *M->wanted);
  }
  M->wanted[M->nwanted++] = i;
  if (!M->build_started) {
    M->build_started = 1;
    M->t_request = now_ms();
    pthread_t th;
    pthread_attr_t at;
    pthread_attr_init(&at);
    pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
    if (pthread_create(&th, &at, builder, M) != 0) M->build_failed = 1;
  }
  pthread_mutex_unlock(&M->mu);
}

/* ---- the interpreter ---- */
static uint32_t run(ifn *F, val *R, const uint32_t *pc, int depth, int *odepth, val *ret);

static __attribute__((noinline)) void interp_call(ifn *G, const val *R, const uint32_t *s, val *dst) {
  if (__builtin_expect(++G->count == G->M->threshold, 0)) hot(G);
  uint32_t np = G->nparams;
  val L[G->nslots];
  for (uint32_t k = 0; k < np; k++) L[k] = R[s[k]];
  memset(L + np, 0, (size_t) (G->nlocals - np) * sizeof(val));
#ifdef VS_INTERP_FILL /* a debugging aid: stack slots start as this byte, so a read before a write shows */
  memset(L + G->nlocals, VS_INTERP_FILL, (size_t) (G->nslots - G->nlocals) * sizeof(val));
#endif
  int od;
  run(G, L, G->code, 0, &od, dst);
}

static void interp_entry(ifn *G, const val *A, val *ret) {
  G->M->n_entry++;
  if (__builtin_expect(++G->count == G->M->threshold, 0)) hot(G);
  uint32_t np = G->nparams;
  val L[G->nslots];
  memcpy(L, A, (size_t) np * sizeof(val));
  memset(L + np, 0, (size_t) (G->nlocals - np) * sizeof(val));
#ifdef VS_INTERP_FILL /* a debugging aid: stack slots start as this byte, so a read before a write shows */
  memset(L + G->nlocals, VS_INTERP_FILL, (size_t) (G->nslots - G->nlocals) * sizeof(val));
#endif
  int od;
  run(G, L, G->code, 0, &od, ret);
}

/* a try_table: its body runs in a nested loop under a handler on the thread's chain; a throw (from this module,
 * compiled code or another instance) lands at the setjmp, the catches are matched in order, and the matching one's
 * payload is written to its target's slots. Returns the target (and its try depth) for the enclosing loop. */
static __attribute__((noinline)) uint32_t do_try(ifn *F, val *R, const uint32_t *pc, int depth, int *odepth, val *ret) {
  vs_thread *const thr = F->inst.thr;
  const uint32_t nc = pc[1];
  vs_handler h;
  h.prev = thr->handlers;
  thr->handlers = &h;
  if (setjmp(h.jb) == 0) {
    uint32_t t = run(F, R, pc + 2 + 5 * nc, depth + 1, odepth, ret);
    thr->handlers = h.prev;
    return t;
  }
  thr->handlers = h.prev;
  vs_exn *ex = thr->exn;
  for (uint32_t k = 0; k < nc; k++) {
    const uint32_t *c = pc + 2 + 5 * k;
    uint32_t kind = c[0];
    if (kind >= 2 || ex->tag == F->inst.tags[c[1]]) {
      val *base = R + c[4];
      uint32_t n = 0;
      if (kind < 2) for (; n < ex->n; n++) base[n].u = ex->v[n];
      if (kind & 1) base[n].r = ex;
      *odepth = (int) c[3];
      return c[2];
    }
  }
  vs_throw(&F->inst, ex);
}

#define OP(n) op_##n:
#ifdef VS_INTERP_PROFILE /* a measuring aid: count each opcode executed, printed at exit (--stats) */
static uint64_t PROF[512];
#define NEXT do { PROF[*pc]++; goto *DT[*pc]; } while (0)
#else
#define NEXT goto *DT[*pc]
#endif
#define S(k) R[pc[k]]
#define WI(k, x) (S(k).u = (uint32_t) (x))
#define WL(k, x) (S(k).u = (uint64_t) (x))
#define WF(k, x) do { val v_; v_.u = 0; v_.f = (x); S(k) = v_; } while (0)
#define WD(k, x) (S(k).d = (x))
#define EA(a, off) (mem + (uint64_t) R[a].ui + (off))
/* binary and unary forms: operands pc[2], pc[3]; destination pc[1] */
#define BI(n, e) OP(n) { const int32_t a = S(2).i, b = S(3).i; const uint32_t ua = (uint32_t) a, ub = (uint32_t) b; \
  (void) a; (void) b; (void) ua; (void) ub; WI(1, e); pc += 4; NEXT; }
#define BL(n, W, e) OP(n) { const int64_t a = S(2).l, b = S(3).l; const uint64_t ua = (uint64_t) a, ub = (uint64_t) b; \
  (void) a; (void) b; (void) ua; (void) ub; W(1, e); pc += 4; NEXT; }
#define IMMI(n, e) OP(n) { const int32_t a = S(2).i, b = (int32_t) pc[3]; const uint32_t ua = (uint32_t) a, ub = pc[3]; \
  (void) a; (void) b; (void) ua; (void) ub; WI(1, e); pc += 4; NEXT; }
#define IMML(n, W, e) OP(n) { const int64_t a = S(2).l, b = (int64_t) (int32_t) pc[3]; const uint64_t ua = (uint64_t) a, \
  ub = (uint64_t) b; (void) a; (void) b; (void) ua; (void) ub; W(1, e); pc += 4; NEXT; }
#define BF(n, W, T, F_, e) OP(n) { const T a = S(2).F_, b = S(3).F_; W(1, e); pc += 4; NEXT; }
#define UN(n, W, T, F_, e) OP(n) { const T a = S(2).F_; W(1, e); pc += 3; NEXT; }
#define LD(n, T, CAST) OP(n) { T x; memcpy(&x, EA(pc[2], pc[3]), sizeof x); S(1).u = (CAST) x; pc += 4; NEXT; }
#define ST(n, T) OP(n) { T x = (T) S(2).u; memcpy(EA(pc[1], pc[3]), &x, sizeof x); pc += 4; NEXT; }
#define ALD(n, T, W) OP(n) { S(1).u = __atomic_load_n((T *) aea(I, S(2).ui, pc[3], W), __ATOMIC_SEQ_CST); pc += 4; NEXT; }
#define AST(n, T, W) OP(n) { __atomic_store_n((T *) aea(I, S(1).ui, pc[3], W), (T) S(2).u, __ATOMIC_SEQ_CST); pc += 4; NEXT; }
#define ARMW(n, T, W, FN) OP(n) { S(1).u = FN((T *) aea(I, S(2).ui, pc[4], W), (T) S(3).u, __ATOMIC_SEQ_CST); pc += 5; NEXT; }
#define ACX(n, T, W) OP(n) { T ex_ = (T) S(3).u; __atomic_compare_exchange_n((T *) aea(I, S(2).ui, pc[5], W), &ex_, \
  (T) S(4).u, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST); S(1).u = ex_; pc += 6; NEXT; }

static uint32_t run(ifn *F, val *R, const uint32_t *pc, int depth, int *odepth, val *ret) {
#define ISA_LBL(n) &&op_##n,
  static const void *const DT[] = { ISA_ALL(ISA_LBL) };
  vs_inst *const I = &F->inst;
  imod *const M = F->M;
  uint8_t *const mem = I->mem;
  const uint32_t *const code = F->code;
  NEXT;

  /* ---- control ---- */
  OP(UNREACHABLE) vs_trap(I, "unreachable");
  OP(BR) pc = code + pc[1]; NEXT;
  OP(BRIF) pc = S(1).i ? code + pc[2] : pc + 3; NEXT;
  OP(BRIFNOT) pc = S(1).i ? pc + 3 : code + pc[2]; NEXT;
  OP(BRTABLE) { uint32_t i = S(1).ui, n = pc[2]; pc = code + pc[3 + (i < n ? i : n)]; NEXT; }
  OP(BROUT) {
    int td = (int) pc[2];
    if (td < depth) { *odepth = td; return pc[1]; }
    pc = code + pc[1];
    NEXT;
  }
  OP(RET) *ret = S(1); return RUN_RET;
  OP(RET0) return RUN_RET;
  OP(RETN) { /* n values from consecutive slots, to the caller's n (its destination and the slots after it) */
    for (uint32_t k = 0; k < pc[2]; k++) ret[k] = R[pc[1] + k];
    return RUN_RET;
  }
  OP(LOOP)
    if (__builtin_expect(++F->count == M->threshold, 0)) hot(F);
    pc += 1;
    NEXT;
  OP(TRY) {
    int td = depth;
    uint32_t t = do_try(F, R, pc, depth, &td, ret);
    if (t == RUN_RET) return RUN_RET;
    if (td < depth) { *odepth = td; return t; }
    pc = code + t;
    NEXT;
  }
  OP(THROW) {
    uint32_t tag = pc[1], n = pc[2];
    const char *lt = M->tagl[tag];
    vs_exn *e = vs_exn_new(I, I->tags[tag], n);
    for (uint32_t v = 0; v < n; v++) e->v[v] = (lt[v] == 'i' || lt[v] == 'f') ? (uint64_t) S(3 + v).ui : S(3 + v).u;
    vs_throw(I, e);
  }
  OP(THROWREF) {
    if (!S(1).r) vs_trap(I, "null exception reference");
    vs_throw(I, (vs_exn *) S(1).r);
  }
  OP(CALL) {
    uint32_t f = pc[2], n = pc[3];
    const uint32_t *s = pc + 4;
    const vs_ref *r = f < M->nfi ? &I->fimp[f] : &I->frefs[f - M->nfi];
    const isig *g = &M->sig[M->fsig[f]];
    void *fn = __atomic_load_n(&r->fn, __ATOMIC_RELAXED);
    if (fn == g->entry) { M->n_direct++; interp_call((ifn *) r->inst, R, s, &S(1)); }
    else { M->n_out++; S(1).u = g->out(r, R, s); }
    pc = s + n;
    NEXT;
  }
  OP(CALLI) {
    uint32_t ix = S(4).ui, n = pc[5];
    const uint32_t *s = pc + 6;
    vs_table *t = I->tables[pc[2]];
    if (ix >= t->size) vs_trap(I, "undefined element");
    const vs_ref *r = t->e[ix];
    if (!r) vs_trap(I, "uninitialized element");
    const isig *g = &M->sig[pc[3]];
    if (r->sig != g->code) vs_trap(I, "indirect call type mismatch");
    void *fn = __atomic_load_n(&r->fn, __ATOMIC_RELAXED);
    if (fn == g->entry) { M->n_direct++; interp_call((ifn *) r->inst, R, s, &S(1)); }
    else { M->n_out++; S(1).u = g->out(r, R, s); }
    pc = s + n;
    NEXT;
  }

  /* more than one result: the callee writes them from the destination slot on, interpreted (RETN) or through the
   * signature's multi-result CALLOUT */
  OP(CALLN) {
    uint32_t f = pc[2], n = pc[3];
    const uint32_t *s = pc + 4;
    const vs_ref *r = f < M->nfi ? &I->fimp[f] : &I->frefs[f - M->nfi];
    const isig *g = &M->sig[M->fsig[f]];
    void *fn = __atomic_load_n(&r->fn, __ATOMIC_RELAXED);
    if (fn == g->entry) { M->n_direct++; interp_call((ifn *) r->inst, R, s, &S(1)); }
    else { M->n_out++; g->outn(r, R, s, &S(1)); }
    pc = s + n;
    NEXT;
  }
  OP(CALLIN) {
    uint32_t ix = S(4).ui, n = pc[5];
    const uint32_t *s = pc + 6;
    vs_table *t = I->tables[pc[2]];
    if (ix >= t->size) vs_trap(I, "undefined element");
    const vs_ref *r = t->e[ix];
    if (!r) vs_trap(I, "uninitialized element");
    const isig *g = &M->sig[pc[3]];
    if (r->sig != g->code) vs_trap(I, "indirect call type mismatch");
    void *fn = __atomic_load_n(&r->fn, __ATOMIC_RELAXED);
    if (fn == g->entry) { M->n_direct++; interp_call((ifn *) r->inst, R, s, &S(1)); }
    else { M->n_out++; g->outn(r, R, s, &S(1)); }
    pc = s + n;
    NEXT;
  }

  /* ---- data movement ---- */
  OP(MOV) S(1) = S(2); pc += 3; NEXT;
  OP(CONST32) S(1).u = pc[2]; pc += 3; NEXT;
  OP(CONST64) S(1).u = (uint64_t) pc[2] | (uint64_t) pc[3] << 32; pc += 4; NEXT;
  OP(SELECT) S(1) = S(4).i ? S(2) : S(3); pc += 5; NEXT;
  OP(GGET) S(1).u = *M->gp[pc[2]]; pc += 3; NEXT;
  OP(GSET) *M->gp[pc[1]] = S(2).u; pc += 3; NEXT;
  OP(REFFUNC) { uint32_t f = pc[2]; S(1).r = f < M->nfi ? &I->fimp[f] : &I->frefs[f - M->nfi]; pc += 3; NEXT; }

  /* ---- memory ---- */
  LD(LD32, uint32_t, uint32_t)
  LD(LD64, uint64_t, uint64_t)
  LD(LD8S32, int8_t, uint32_t)
  LD(LD8U, uint8_t, uint64_t)
  LD(LD16S32, int16_t, uint32_t)
  LD(LD16U, uint16_t, uint64_t)
  LD(LD8S64, int8_t, uint64_t)
  LD(LD16S64, int16_t, uint64_t)
  LD(LD32S64, int32_t, uint64_t)
  LD(LD32U, uint32_t, uint64_t)
  ST(ST8, uint8_t)
  ST(ST16, uint16_t)
  ST(ST32, uint32_t)
  ST(ST64, uint64_t)
  OP(MSIZE) S(1).u = I->memory->pages; pc += 2; NEXT;
  OP(MGROW) WI(1, vs_memory_grow(I, S(2).ui)); pc += 3; NEXT;
  OP(MFILL) {
    uint32_t d = S(1).ui, n = S(3).ui;
    VS_BCHECK(I, d, n);
    memset(mem + d, (int) S(2).i, n);
    pc += 4;
    NEXT;
  }
  OP(MCOPY) {
    uint32_t d = S(1).ui, s = S(2).ui, n = S(3).ui;
    VS_BCHECK(I, s, n);
    VS_BCHECK(I, d, n);
    memmove(mem + d, mem + s, n);
    pc += 4;
    NEXT;
  }
  OP(MINIT) {
    uint32_t seg = pc[1], d = S(2).ui, s = S(3).ui, n = S(4).ui;
    uint32_t sl = I->dropped[seg] ? 0 : M->data[seg].len;
    if ((uint64_t) s + n > sl) vs_trap(I, "out of bounds memory access");
    VS_BCHECK(I, d, n);
    memcpy(mem + d, M->data[seg].bytes + s, n);
    pc += 5;
    NEXT;
  }
  OP(DDROP) I->dropped[pc[1]] = 1; pc += 2; NEXT;

  /* ---- atomics ---- */
  ALD(ALD8, uint8_t, 1) ALD(ALD16, uint16_t, 2) ALD(ALD32, uint32_t, 4) ALD(ALD64, uint64_t, 8)
  AST(AST8, uint8_t, 1) AST(AST16, uint16_t, 2) AST(AST32, uint32_t, 4) AST(AST64, uint64_t, 8)
  ARMW(AADD8, uint8_t, 1, __atomic_fetch_add) ARMW(AADD16, uint16_t, 2, __atomic_fetch_add)
  ARMW(AADD32, uint32_t, 4, __atomic_fetch_add) ARMW(AADD64, uint64_t, 8, __atomic_fetch_add)
  ARMW(ASUB8, uint8_t, 1, __atomic_fetch_sub) ARMW(ASUB16, uint16_t, 2, __atomic_fetch_sub)
  ARMW(ASUB32, uint32_t, 4, __atomic_fetch_sub) ARMW(ASUB64, uint64_t, 8, __atomic_fetch_sub)
  ARMW(AAND8, uint8_t, 1, __atomic_fetch_and) ARMW(AAND16, uint16_t, 2, __atomic_fetch_and)
  ARMW(AAND32, uint32_t, 4, __atomic_fetch_and) ARMW(AAND64, uint64_t, 8, __atomic_fetch_and)
  ARMW(AOR8, uint8_t, 1, __atomic_fetch_or) ARMW(AOR16, uint16_t, 2, __atomic_fetch_or)
  ARMW(AOR32, uint32_t, 4, __atomic_fetch_or) ARMW(AOR64, uint64_t, 8, __atomic_fetch_or)
  ARMW(AXOR8, uint8_t, 1, __atomic_fetch_xor) ARMW(AXOR16, uint16_t, 2, __atomic_fetch_xor)
  ARMW(AXOR32, uint32_t, 4, __atomic_fetch_xor) ARMW(AXOR64, uint64_t, 8, __atomic_fetch_xor)
  ARMW(AXCHG8, uint8_t, 1, __atomic_exchange_n) ARMW(AXCHG16, uint16_t, 2, __atomic_exchange_n)
  ARMW(AXCHG32, uint32_t, 4, __atomic_exchange_n) ARMW(AXCHG64, uint64_t, 8, __atomic_exchange_n)
  ACX(ACMPXCHG8, uint8_t, 1) ACX(ACMPXCHG16, uint16_t, 2) ACX(ACMPXCHG32, uint32_t, 4) ACX(ACMPXCHG64, uint64_t, 8)
  OP(AWAIT32) WI(1, vs_atomic_wait32(I, aea(I, S(2).ui, pc[5], 4), S(3).ui, S(4).l)); pc += 6; NEXT;
  OP(AWAIT64) WI(1, vs_atomic_wait64(I, aea(I, S(2).ui, pc[5], 8), S(3).u, S(4).l)); pc += 6; NEXT;
  OP(ANOTIFY) WI(1, vs_atomic_notify(I, aea(I, S(2).ui, pc[4], 4), S(3).ui)); pc += 5; NEXT;
  OP(AFENCE) __atomic_thread_fence(__ATOMIC_SEQ_CST); pc += 1; NEXT;

  /* ---- tables ---- */
  OP(TGET) {
    vs_table *t = I->tables[pc[2]];
    uint32_t i = S(3).ui;
    if (i >= t->size) vs_trap(I, "out of bounds table access");
    S(1).r = (void *) t->e[i];
    pc += 4;
    NEXT;
  }
  OP(TSET) {
    vs_table *t = I->tables[pc[1]];
    uint32_t i = S(2).ui;
    if (i >= t->size) vs_trap(I, "out of bounds table access");
    t->e[i] = (const vs_ref *) S(3).r;
    pc += 4;
    NEXT;
  }
  OP(TSIZE) S(1).u = I->tables[pc[2]]->size; pc += 3; NEXT;
  OP(TGROW) WI(1, vs_table_grow(I, I->tables[pc[2]], S(4).ui, (const vs_ref *) S(3).r)); pc += 5; NEXT;
  OP(TFILL) {
    vs_table *t = I->tables[pc[1]];
    uint32_t d = S(2).ui, n = S(4).ui;
    if ((uint64_t) d + n > t->size) vs_trap(I, "out of bounds table access");
    for (uint32_t k = 0; k < n; k++) t->e[d + k] = (const vs_ref *) S(3).r;
    pc += 5;
    NEXT;
  }
  OP(TCOPY) {
    vs_table *td = I->tables[pc[1]], *ts = I->tables[pc[2]];
    uint32_t d = S(3).ui, s = S(4).ui, n = S(5).ui;
    if ((uint64_t) s + n > ts->size || (uint64_t) d + n > td->size) vs_trap(I, "out of bounds table access");
    memmove((void *) (td->e + d), ts->e + s, (size_t) n * sizeof *td->e);
    pc += 6;
    NEXT;
  }
  OP(TINIT) {
    vs_table *t = I->tables[pc[1]];
    const ielem *el = &M->elem[pc[2]];
    uint32_t d = S(3).ui, s = S(4).ui, n = S(5).ui, sl = I->edropped[pc[2]] ? 0 : el->n;
    if ((uint64_t) s + n > sl || (uint64_t) d + n > t->size) vs_trap(I, "out of bounds table access");
    for (uint32_t k = 0; k < n; k++) {
      int32_t f = el->items[s + k];
      t->e[d + k] = f < 0 ? 0 : (uint32_t) f < M->nfi ? &I->fimp[f] : &I->frefs[(uint32_t) f - M->nfi];
    }
    pc += 6;
    NEXT;
  }
  OP(EDROP) I->edropped[pc[1]] = 1; pc += 2; NEXT;

  /* ---- i32 ---- */
  OP(I32_EQZ) WI(1, S(2).i == 0); pc += 3; NEXT;
  BI(I32_EQ, a == b) BI(I32_NE, a != b) BI(I32_LT_S, a < b) BI(I32_LT_U, ua < ub) BI(I32_GT_S, a > b)
  BI(I32_GT_U, ua > ub) BI(I32_LE_S, a <= b) BI(I32_LE_U, ua <= ub) BI(I32_GE_S, a >= b) BI(I32_GE_U, ua >= ub)
  OP(I32_CLZ) WI(1, S(2).ui ? __builtin_clz(S(2).ui) : 32); pc += 3; NEXT;
  OP(I32_CTZ) WI(1, S(2).ui ? __builtin_ctz(S(2).ui) : 32); pc += 3; NEXT;
  OP(I32_POPCNT) WI(1, __builtin_popcount(S(2).ui)); pc += 3; NEXT;
  BI(I32_ADD, ua + ub) BI(I32_SUB, ua - ub) BI(I32_MUL, ua * ub) BI(I32_DIV_S, i32_div_s(I, a, b))
  BI(I32_DIV_U, i32_div_u(I, ua, ub)) BI(I32_REM_S, i32_rem_s(I, a, b)) BI(I32_REM_U, i32_rem_u(I, ua, ub))
  BI(I32_AND, ua & ub) BI(I32_OR, ua | ub) BI(I32_XOR, ua ^ ub) BI(I32_SHL, ua << (ub & 31))
  BI(I32_SHR_S, a >> (ub & 31)) BI(I32_SHR_U, ua >> (ub & 31)) BI(I32_ROTL, rotl32(ua, ub)) BI(I32_ROTR, rotr32(ua, ub))
  /* ---- i64 ---- */
  OP(I64_EQZ) WI(1, S(2).u == 0); pc += 3; NEXT;
  BL(I64_EQ, WI, a == b) BL(I64_NE, WI, a != b) BL(I64_LT_S, WI, a < b) BL(I64_LT_U, WI, ua < ub)
  BL(I64_GT_S, WI, a > b) BL(I64_GT_U, WI, ua > ub) BL(I64_LE_S, WI, a <= b) BL(I64_LE_U, WI, ua <= ub)
  BL(I64_GE_S, WI, a >= b) BL(I64_GE_U, WI, ua >= ub)
  OP(I64_CLZ) WL(1, S(2).u ? __builtin_clzll(S(2).u) : 64); pc += 3; NEXT;
  OP(I64_CTZ) WL(1, S(2).u ? __builtin_ctzll(S(2).u) : 64); pc += 3; NEXT;
  OP(I64_POPCNT) WL(1, __builtin_popcountll(S(2).u)); pc += 3; NEXT;
  BL(I64_ADD, WL, ua + ub) BL(I64_SUB, WL, ua - ub) BL(I64_MUL, WL, ua * ub) BL(I64_DIV_S, WL, i64_div_s(I, a, b))
  BL(I64_DIV_U, WL, i64_div_u(I, ua, ub)) BL(I64_REM_S, WL, i64_rem_s(I, a, b)) BL(I64_REM_U, WL, i64_rem_u(I, ua, ub))
  BL(I64_AND, WL, ua & ub) BL(I64_OR, WL, ua | ub) BL(I64_XOR, WL, ua ^ ub) BL(I64_SHL, WL, ua << (ub & 63))
  BL(I64_SHR_S, WL, a >> (ub & 63)) BL(I64_SHR_U, WL, ua >> (ub & 63)) BL(I64_ROTL, WL, rotl64(ua, ub))
  BL(I64_ROTR, WL, rotr64(ua, ub))
  /* ---- floats ---- */
  BF(F32_EQ, WI, float, f, a == b) BF(F32_NE, WI, float, f, a != b) BF(F32_LT, WI, float, f, a < b)
  BF(F32_GT, WI, float, f, a > b) BF(F32_LE, WI, float, f, a <= b) BF(F32_GE, WI, float, f, a >= b)
  BF(F64_EQ, WI, double, d, a == b) BF(F64_NE, WI, double, d, a != b) BF(F64_LT, WI, double, d, a < b)
  BF(F64_GT, WI, double, d, a > b) BF(F64_LE, WI, double, d, a <= b) BF(F64_GE, WI, double, d, a >= b)
  UN(F32_ABS, WF, float, f, fabsf(a)) UN(F32_NEG, WF, float, f, -a) UN(F32_CEIL, WF, float, f, ceilf(a))
  UN(F32_FLOOR, WF, float, f, floorf(a)) UN(F32_TRUNC, WF, float, f, truncf(a)) UN(F32_NEAREST, WF, float, f, nearbyintf(a))
  UN(F32_SQRT, WF, float, f, sqrtf(a))
  BF(F32_ADD, WF, float, f, a + b) BF(F32_SUB, WF, float, f, a - b) BF(F32_MUL, WF, float, f, a * b)
  BF(F32_DIV, WF, float, f, a / b) BF(F32_MIN, WF, float, f, f32_min(a, b)) BF(F32_MAX, WF, float, f, f32_max(a, b))
  BF(F32_COPYSIGN, WF, float, f, copysignf(a, b))
  UN(F64_ABS, WD, double, d, fabs(a)) UN(F64_NEG, WD, double, d, -a) UN(F64_CEIL, WD, double, d, ceil(a))
  UN(F64_FLOOR, WD, double, d, floor(a)) UN(F64_TRUNC, WD, double, d, trunc(a)) UN(F64_NEAREST, WD, double, d, nearbyint(a))
  UN(F64_SQRT, WD, double, d, sqrt(a))
  BF(F64_ADD, WD, double, d, a + b) BF(F64_SUB, WD, double, d, a - b) BF(F64_MUL, WD, double, d, a * b)
  BF(F64_DIV, WD, double, d, a / b) BF(F64_MIN, WD, double, d, f64_min(a, b)) BF(F64_MAX, WD, double, d, f64_max(a, b))
  BF(F64_COPYSIGN, WD, double, d, copysign(a, b))
  /* ---- conversions ---- */
  UN(I32_WRAP_I64, WI, uint64_t, u, (uint32_t) a)
  UN(I32_TRUNC_F32_S, WI, float, f, i32_trunc_f32_s(I, a)) UN(I32_TRUNC_F32_U, WI, float, f, i32_trunc_f32_u(I, a))
  UN(I32_TRUNC_F64_S, WI, double, d, i32_trunc_f64_s(I, a)) UN(I32_TRUNC_F64_U, WI, double, d, i32_trunc_f64_u(I, a))
  UN(I64_EXTEND_I32_S, WL, int32_t, i, (int64_t) a) UN(I64_EXTEND_I32_U, WL, uint32_t, ui, (uint64_t) a)
  UN(I64_TRUNC_F32_S, WL, float, f, i64_trunc_f32_s(I, a)) UN(I64_TRUNC_F32_U, WL, float, f, i64_trunc_f32_u(I, a))
  UN(I64_TRUNC_F64_S, WL, double, d, i64_trunc_f64_s(I, a)) UN(I64_TRUNC_F64_U, WL, double, d, i64_trunc_f64_u(I, a))
  UN(F32_CONVERT_I32_S, WF, int32_t, i, (float) a) UN(F32_CONVERT_I32_U, WF, uint32_t, ui, (float) a)
  UN(F32_CONVERT_I64_S, WF, int64_t, l, (float) a) UN(F32_CONVERT_I64_U, WF, uint64_t, u, (float) a)
  UN(F32_DEMOTE_F64, WF, double, d, (float) a)
  UN(F64_CONVERT_I32_S, WD, int32_t, i, (double) a) UN(F64_CONVERT_I32_U, WD, uint32_t, ui, (double) a)
  UN(F64_CONVERT_I64_S, WD, int64_t, l, (double) a) UN(F64_CONVERT_I64_U, WD, uint64_t, u, (double) a)
  UN(F64_PROMOTE_F32, WD, float, f, (double) a)
  UN(I32_EXTEND_8_S, WI, int32_t, i, (int32_t) (int8_t) a) UN(I32_EXTEND_16_S, WI, int32_t, i, (int32_t) (int16_t) a)
  UN(I64_EXTEND_8_S, WL, int64_t, l, (int64_t) (int8_t) a) UN(I64_EXTEND_16_S, WL, int64_t, l, (int64_t) (int16_t) a)
  UN(I64_EXTEND_32_S, WL, int64_t, l, (int64_t) (int32_t) a)
  UN(I32_TRUNC_SAT_F32_S, WI, float, f, i32_trunc_sat_f32_s(a)) UN(I32_TRUNC_SAT_F32_U, WI, float, f, i32_trunc_sat_f32_u(a))
  UN(I32_TRUNC_SAT_F64_S, WI, double, d, i32_trunc_sat_f64_s(a)) UN(I32_TRUNC_SAT_F64_U, WI, double, d, i32_trunc_sat_f64_u(a))
  UN(I64_TRUNC_SAT_F32_S, WL, float, f, i64_trunc_sat_f32_s(a)) UN(I64_TRUNC_SAT_F32_U, WL, float, f, i64_trunc_sat_f32_u(a))
  UN(I64_TRUNC_SAT_F64_S, WL, double, d, i64_trunc_sat_f64_s(a)) UN(I64_TRUNC_SAT_F64_U, WL, double, d, i64_trunc_sat_f64_u(a))
  /* ---- immediate forms ---- */
  IMMI(I32_ADD_I, ua + ub) IMMI(I32_MUL_I, ua * ub) IMMI(I32_AND_I, ua & ub) IMMI(I32_OR_I, ua | ub)
  IMMI(I32_XOR_I, ua ^ ub) IMMI(I32_SHL_I, ua << (ub & 31)) IMMI(I32_SHR_S_I, a >> (ub & 31))
  IMMI(I32_SHR_U_I, ua >> (ub & 31)) IMMI(I32_EQ_I, a == b) IMMI(I32_NE_I, a != b) IMMI(I32_LT_S_I, a < b)
  IMMI(I32_LT_U_I, ua < ub) IMMI(I32_GT_S_I, a > b) IMMI(I32_GT_U_I, ua > ub) IMMI(I32_LE_S_I, a <= b)
  IMMI(I32_LE_U_I, ua <= ub) IMMI(I32_GE_S_I, a >= b) IMMI(I32_GE_U_I, ua >= ub)
  IMML(I64_ADD_I, WL, ua + ub) IMML(I64_MUL_I, WL, ua * ub) IMML(I64_AND_I, WL, ua & ub) IMML(I64_OR_I, WL, ua | ub)
  IMML(I64_XOR_I, WL, ua ^ ub) IMML(I64_SHL_I, WL, ua << (ub & 63)) IMML(I64_SHR_S_I, WL, a >> (ub & 63))
  IMML(I64_SHR_U_I, WL, ua >> (ub & 63)) IMML(I64_EQ_I, WI, a == b) IMML(I64_NE_I, WI, a != b)
  IMML(I64_LT_S_I, WI, a < b) IMML(I64_LT_U_I, WI, ua < ub) IMML(I64_GT_S_I, WI, a > b) IMML(I64_GT_U_I, WI, ua > ub)
  IMML(I64_LE_S_I, WI, a <= b) IMML(I64_LE_U_I, WI, ua <= ub) IMML(I64_GE_S_I, WI, a >= b) IMML(I64_GE_U_I, WI, ua >= ub)
  IMMI(I32_ROTL_I, rotl32(ua, ub)) IMMI(I32_ROTR_I, rotr32(ua, ub))
  IMML(I64_ROTL_I, WL, rotl64(ua, ub)) IMML(I64_ROTR_I, WL, rotr64(ua, ub))
  /* ---- fused compare-and-branch: operands a b (or a imm), then the target ---- */
#define BRC(n, e) OP(n) { const int32_t a = S(1).i, b = S(2).i; const uint32_t ua = (uint32_t) a, ub = (uint32_t) b; \
  (void) ua; (void) ub; pc = (e) ? code + pc[3] : pc + 4; NEXT; }
#define BRCI(n, e) OP(n) { const int32_t a = S(1).i, b = (int32_t) pc[2]; const uint32_t ua = (uint32_t) a, ub = pc[2]; \
  (void) ua; (void) ub; (void) b; pc = (e) ? code + pc[3] : pc + 4; NEXT; }
  BRC(BR_EQ, a == b) BRC(BR_NE, a != b) BRC(BR_LT_S, a < b) BRC(BR_LT_U, ua < ub) BRC(BR_GT_S, a > b)
  BRC(BR_GT_U, ua > ub) BRC(BR_LE_S, a <= b) BRC(BR_LE_U, ua <= ub) BRC(BR_GE_S, a >= b) BRC(BR_GE_U, ua >= ub)
  BRCI(BR_EQ_I, a == b) BRCI(BR_NE_I, a != b) BRCI(BR_LT_S_I, a < b) BRCI(BR_LT_U_I, ua < ub) BRCI(BR_GT_S_I, a > b)
  BRCI(BR_GT_U_I, ua > ub) BRCI(BR_LE_S_I, a <= b) BRCI(BR_LE_U_I, ua <= ub) BRCI(BR_GE_S_I, a >= b)
  BRCI(BR_GE_U_I, ua >= ub)
  OP(BRG) pc = (uint32_t) *M->gp[pc[1]] ? code + pc[2] : pc + 3; NEXT;
  OP(BRGNOT) pc = (uint32_t) *M->gp[pc[1]] ? pc + 3 : code + pc[2]; NEXT;
}

/* the interpreter's one-letter macros end with it (a host including this file names its own) */
#undef OP
#undef NEXT
#undef S
#undef WI
#undef WL
#undef WF
#undef WD
#undef EA
#undef BI
#undef BL
#undef IMMI
#undef IMML
#undef BF
#undef UN
#undef LD
#undef ST
#undef ALD
#undef AST
#undef ARMW
#undef ACX
#undef BRC
#undef BRCI
#undef ISA_LBL
#undef TRUNC
#undef TSAT

/* ---- the IR file ---- */
typedef struct { const uint8_t *p, *end; const char *path; } rd;
static uint32_t r32(rd *r) {
  if (r->p + 4 > r->end) ir_die("%s: truncated IR%s", r->path, "");
  uint32_t v;
  memcpy(&v, r->p, 4);
  r->p += 4;
  return v;
}
static uint64_t r64(rd *r) { uint64_t lo = r32(r); return lo | (uint64_t) r32(r) << 32; }
static const uint8_t *rbytes(rd *r, uint32_t *n) {
  *n = r32(r);
  const uint8_t *b = r->p;
  if ((uint64_t) (r->end - r->p) < ((uint64_t) *n + 3) / 4 * 4) ir_die("%s: truncated IR%s", r->path, "");
  r->p += ((uint64_t) *n + 3) / 4 * 4;
  return b;
}
static char *rstr(rd *r) {
  uint32_t n;
  const uint8_t *b = rbytes(r, &n);
  char *s = malloc(n + 1);
  memcpy(s, b, n);
  s[n] = 0;
  return s;
}
static cexpr rcexpr(rd *r) { cexpr c; c.kind = r32(r); c.v = r64(r); return c; }

static const vs_adapter *adapter_of(uint64_t code) {
  for (uint32_t k = 0; k < NADAPTERS; k++) if (vs_sigcode(ADAPTERS[k].sig) == code) return &ADAPTERS[k];
  return 0;
}

/* the module from its IR's bytes (kept: the code, data and element items are read in place); `path` names it */
static imod *ir_read(const uint8_t *map, size_t size, const char *path) {
  rd r = { map, map + size, path };
  if (size < 8 || memcmp(map, "VSI2", 4)) ir_die("%s: not an IR file (VSI2)%s", path, "");
  r.p += 4;
  uint32_t nisa = r32(&r);
  for (uint32_t k = 0; k < nisa; k++) {
    uint32_t n;
    const uint8_t *b = rbytes(&r, &n);
    if (k >= NISA || strlen(ISA_NAMES[k]) != n || memcmp(ISA_NAMES[k], b, n)) {
      char got[64];
      snprintf(got, sizeof got, "%.*s", (int) (n < 60 ? n : 60), (const char *) b);
      ir_die("IR ISA differs from the interpreter's at %s (the IR's op %s): rebuild one of them", k < NISA ? ISA_NAMES[k] : "(end)", got);
    }
  }
  if (nisa != NISA) ir_die("IR ISA is shorter than the interpreter's%s%s", "", "");
  imod *M = calloc(1, sizeof *M);
  M->path = path;
  pthread_mutex_init(&M->mu, 0);
  M->nsigs = r32(&r);
  M->sig = calloc(M->nsigs + 1, sizeof *M->sig);
  static const char no_entry;
  for (uint32_t k = 0; k < M->nsigs; k++) {
    char *s = rstr(&r);
    M->sig[k].code = vs_sigcode(s);
    M->sig[k].ad = adapter_of(M->sig[k].code);
    M->sig[k].entry = M->sig[k].ad ? M->sig[k].ad->entry : (void *) &no_entry;
    M->sig[k].out = M->sig[k].ad ? M->sig[k].ad->out : 0;
    M->sig[k].outn = M->sig[k].ad ? M->sig[k].ad->outn : 0;
    free(s);
  }
  vsmod_desc *d = &M->desc;
  d->abi = VSMOD_ABI;
  d->nimports = r32(&r);
  vsmod_import *im = calloc(d->nimports + 1, sizeof *im);
  for (uint32_t k = 0; k < d->nimports; k++) {
    im[k].module = rstr(&r);
    im[k].name = rstr(&r);
    im[k].kind = (uint8_t) r32(&r);
    im[k].sig = rstr(&r);
  }
  d->imports = im;
  d->nexports = r32(&r);
  vsmod_export *ex = calloc(d->nexports + 1, sizeof *ex);
  for (uint32_t k = 0; k < d->nexports; k++) {
    ex[k].name = rstr(&r);
    ex[k].kind = (uint8_t) r32(&r);
    ex[k].index = r32(&r);
  }
  d->exports = ex;
  M->nfi = d->nfuncs_imported = r32(&r);
  M->nf = d->nfuncs = r32(&r);
  M->fsig = malloc((M->nf + 1) * sizeof *M->fsig);
  uint64_t *fsigs = malloc((M->nf + 1) * sizeof *fsigs);
  for (uint32_t f = 0; f < M->nf; f++) {
    M->fsig[f] = r32(&r);
    if (M->fsig[f] >= M->nsigs) ir_die("%s: bad signature index%s", path, "");
    fsigs[f] = M->sig[M->fsig[f]].code;
  }
  d->fsigs = fsigs;
  M->ngi = d->nglobals_imported = r32(&r);
  M->ng = d->nglobals = r32(&r);
  M->gletter = calloc(M->ng + 1, sizeof *M->gletter);
  M->ginit = calloc(M->ng + 1, sizeof *M->ginit);
  /* ABI 4: every global's letter and mutability (an imported one's is its import's sig; a defined one's, the IR's
   * letter word with bit 8 for mutable) — vs-load's binder compares them when a module imports one of ours */
  const char **gsigs = calloc(M->ng + 1, sizeof *gsigs);
  for (uint32_t g = M->ngi; g < M->ng; g++) {
    uint32_t w = r32(&r);
    M->gletter[g] = (int) (w & 0xff);
    char *gs = malloc(3);
    gs[0] = (char) (w & 0xff);
    gs[1] = (w & 0x100) ? 'm' : 0;
    gs[2] = 0;
    gsigs[g] = gs;
    M->ginit[g] = rcexpr(&r);
  }
  for (uint32_t k = 0, gi = 0; k < d->nimports; k++)
    if (d->imports[k].kind == VSMOD_GLOBAL) gsigs[gi++] = d->imports[k].sig;
  d->gsigs = gsigs;
  d->ntables_imported = r32(&r);
  d->ntables = r32(&r);
  uint32_t *tmin = calloc(d->ntables + 1, 4), *tmax = calloc(d->ntables + 1, 4);
  for (uint32_t t = 0; t < d->ntables; t++) { tmin[t] = r32(&r); tmax[t] = r32(&r); }
  d->table_min = tmin;
  d->table_max = tmax;
  M->ntagi = d->ntags_imported = r32(&r);
  M->ntag = d->ntags = r32(&r);
  M->tagl = calloc(M->ntag + 1, sizeof *M->tagl);
  uint32_t *tagn = calloc(M->ntag + 1, 4);
  for (uint32_t t = 0; t < M->ntag; t++) { M->tagl[t] = rstr(&r); tagn[t] = (uint32_t) strlen(M->tagl[t]); }
  d->tag_nvals = tagn;
  d->nmemories_imported = r32(&r);
  d->nmemories = r32(&r);
  uint32_t *minit = calloc(d->nmemories + 1, 4), *mmax = calloc(d->nmemories + 1, 4);
  int *msh = calloc(d->nmemories + 1, sizeof *msh);
  for (uint32_t mm = 0; mm < d->nmemories; mm++) {
    minit[mm] = r32(&r);
    mmax[mm] = r32(&r);
    msh[mm] = (int) r32(&r);
  }
  d->mem_initials = minit;
  d->mem_maxes = mmax;
  d->mem_shareds = msh;
  d->has_memory = d->nmemories > 0;
  d->memory_imported = d->nmemories_imported > 0;
  d->mem_initial = d->nmemories ? minit[0] : 0;
  d->mem_max = d->nmemories ? mmax[0] : 65536;
  d->mem_shared = d->nmemories ? msh[0] : 0;
  M->ndata = d->ndata = r32(&r);
  M->data = calloc(M->ndata + 1, sizeof *M->data);
  for (uint32_t s = 0; s < M->ndata; s++) {
    M->data[s].active = (int) r32(&r);
    M->data[s].mem = r32(&r);
    M->data[s].off = rcexpr(&r);
    M->data[s].bytes = rbytes(&r, &M->data[s].len);
  }
  M->nelem = r32(&r);
  M->elem = calloc(M->nelem + 1, sizeof *M->elem);
  d->nelem = M->nelem;
  for (uint32_t e = 0; e < M->nelem; e++) {
    M->elem[e].kind = r32(&r);
    M->elem[e].table = r32(&r);
    M->elem[e].off = rcexpr(&r);
    M->elem[e].n = r32(&r);
    M->elem[e].items = (const int32_t *) r.p;
    r.p += 4 * (size_t) M->elem[e].n;
  }
  d->start = (int32_t) r32(&r);
  uint32_t nd = r32(&r);
  if (nd != M->nf - M->nfi) ir_die("%s: function count mismatch%s", path, "");
  M->F = calloc(nd + 1, sizeof *M->F);
  for (uint32_t i = 0; i < nd; i++) {
    ifn *F = &M->F[i];
    F->M = M;
    F->fidx = M->nfi + i;
    if (r32(&r) != 0) { F->why = rstr(&r); continue; }
    F->nparams = r32(&r);
    F->nlocals = r32(&r);
    F->nslots = r32(&r);
    uint32_t ncs = r32(&r);
    const isig *own = &M->sig[M->fsig[F->fidx]];
    if (!own->ad) F->why = "its signature has no adapter";
    for (uint32_t k = 0; k < ncs; k++) {
      uint32_t s = r32(&r);
      if (!F->why && (s >= M->nsigs || !M->sig[s].ad)) F->why = "it calls a signature that has no adapter";
    }
    uint32_t nc = r32(&r);
    if (!F->why) F->code = (const uint32_t *) r.p;
    r.p += 4 * (size_t) nc;
  }
  return M;
}

static imod *ir_open(const char *path) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) ir_die("%s: %s", path, strerror(errno));
  struct stat st;
  fstat(fd, &st);
  uint8_t *map = mmap(0, (size_t) st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
  close(fd);
  if (map == MAP_FAILED) ir_die("%s: cannot map it%s", path, "");
  return ir_read(map, (size_t) st.st_size, path);
}

/* a host's read of an IR (VS_INTERP_LIB): the module, or 0 with the reason in ir_error */
static imod *ir_parse(const uint8_t *b, size_t n, const char *path) {
  jmp_buf jb;
  imod *volatile M = 0;
  if (setjmp(jb) == 0) {
    ir_jb = &jb;
    M = ir_read(b, n, path);
  }
  ir_jb = 0;
  return M;
}

/* the first function that cannot run interpreted (its reason in *why), or -1: every one can */
static int64_t ir_uninterpretable(const imod *M, const char **why) {
  for (uint32_t i = 0; i < M->nf - M->nfi; i++)
    if (!M->F[i].code) { *why = M->F[i].why; return M->F[i].fidx; }
  return -1;
}

/* the instance: vs-load's instantiate() over a descriptor built from the IR, every defined function's code its
 * signature's ENTRY adapter (or the compiled build's function), then each ref's instance set to the function's
 * context, which holds a copy of the finished instance */
static int spec_has(const char *spec, uint32_t f) {
  if (!spec || !strcmp(spec, "none")) return 0;
  if (!strcmp(spec, "all")) return 1;
  if (!strcmp(spec, "odd")) return f & 1;
  if (!strcmp(spec, "even")) return !(f & 1);
  unsigned k, n, rr;
  if (sscanf(spec, "%u%%%u=%u", &k, &n, &rr) == 3) return n && f % n == rr;
  for (const char *p = spec; *p;) {
    char *e;
    unsigned long a = strtoul(p, &e, 10), b = a;
    if (e == p) return 0;
    if (*e == '-') { p = e + 1; b = strtoul(p, &e, 10); }
    if (f >= a && f <= b) return 1;
    p = *e == ',' ? e + 1 : e;
    if (*e && *e != ',') return 0;
  }
  return 0;
}

/* the module as vs-load's: a descriptor over the IR, every defined function's code its signature's ENTRY adapter (or
 * the compiled build's function), its exports hashed — made once, before the instance (a host reads its exports) */
static module *ir_module(imod *M, const char *compiled_spec) {
  module *mm = &M->mod;
  if (mm->d) return mm;
  vsmod_desc *d = &M->desc;
  if (d->nmemories > 1 && !M->sod) {
    char nm[32]; snprintf(nm, sizeof nm, "%u", d->nmemories);
    ir_die("module uses %s memories and there is no compiled build (--so)%s", nm, "");
  }
  uint32_t nd = M->nf - M->nfi;
  void **funcs = calloc(nd + 1, sizeof *funcs);
  for (uint32_t i = 0; i < nd; i++) {
    ifn *F = &M->F[i];
    int compiled = M->sod && (!F->code || spec_has(compiled_spec, F->fidx));
    if (compiled) { funcs[i] = M->sod->funcs[i]; F->state = 2; M->ncompiled++; }
    else if (F->code) { funcs[i] = M->sig[M->fsig[F->fidx]].entry; M->ninterp++; }
    else {
      char idx[32];
      snprintf(idx, sizeof idx, "%u", F->fidx);
      ir_die("function %s is not interpretable (%s) and there is no compiled build (--so)", idx, F->why);
    }
  }
  d->funcs = funcs;
  d->init = 0;
  mm->path = M->path;
  mm->hcap = 16;
  while (mm->hcap < 2 * d->nexports + 2) mm->hcap <<= 1;
  mm->hx = calloc(mm->hcap, sizeof *mm->hx);
  for (uint32_t k = 0; k < d->nexports; k++)
    for (uint32_t h = strhash(d->exports[k].name) & (mm->hcap - 1);; h = (h + 1) & (mm->hcap - 1))
      if (!mm->hx[h]) { mm->hx[h] = k + 1; break; }
  mm->d = d;
  return mm;
}

/* its one instance (each context holds a copy of it, so an imod is instantiated once), every import bound by `bind`
 * (0: vs-load's exact-name rule over the --link providers) */
static vs_inst *ir_instantiate_with(imod *M, vs_thread *thr, const char *compiled_spec, binder_fn bind, void *ctx,
                                    char **why) {
  uint32_t nd = M->nf - M->nfi;
  module *mm = ir_module(M, compiled_spec);
  vs_inst *I = instantiate_with(mm, thr, bind ? bind : default_binder, ctx, why);
  if (!I) return 0;
  M->I = I;
  M->gp = calloc(M->ng + 1, sizeof *M->gp);
  for (uint32_t g = 0; g < M->ng; g++) M->gp[g] = g < M->ngi ? I->gimp[g] : I->globals + (g - M->ngi);
  for (uint32_t i = 0; i < nd; i++) {
    M->F[i].inst = *I;
    I->frefs[i].inst = (vs_inst *) &M->F[i];
  }
  return I;
}
static vs_inst *ir_instantiate(imod *M, vs_thread *thr, const char *compiled_spec) {
  return ir_instantiate_with(M, thr, compiled_spec, 0, 0, 0);
}

/* the module's initialization, on the guest thread (a trap there unwinds to its exit frame): globals, element
 * segments, then data segments */
static uint64_t ceval(imod *M, cexpr c) {
  switch (c.kind) {
    case 0: return c.v;
    case 1: return *M->gp[(uint32_t) c.v];
    case 3: {
      uint32_t f = (uint32_t) c.v;
      return (uint64_t) (uintptr_t) (f < M->nfi ? &M->I->fimp[f] : &M->I->frefs[f - M->nfi]);
    }
    default: return 0;
  }
}

static void ir_init(imod *M) {
  vs_inst *I = M->I;
  for (uint32_t g = M->ngi; g < M->ng; g++) *M->gp[g] = ceval(M, M->ginit[g]);
  for (uint32_t e = 0; e < M->nelem; e++) {
    const ielem *el = &M->elem[e];
    if (el->kind == 2) { I->edropped[e] = 1; continue; }
    if (el->kind != 0) continue;
    uint32_t o = (uint32_t) ceval(M, el->off);
    vs_table *t = I->tables[el->table];
    if ((uint64_t) o + el->n > t->size) vs_trap(I, "out of bounds table access");
    for (uint32_t k = 0; k < el->n; k++) {
      int32_t f = el->items[k];
      t->e[o + k] = f < 0 ? 0 : (uint32_t) f < M->nfi ? &I->fimp[f] : &I->frefs[(uint32_t) f - M->nfi];
    }
    I->edropped[e] = 1;
  }
  for (uint32_t s = 0; s < M->ndata; s++) {
    if (!M->data[s].active) continue;
    uint64_t o = (uint32_t) ceval(M, M->data[s].off);
    vs_memory *dm = I->memories[M->data[s].mem];
    VS_BCHECK_M(I, dm, o, M->data[s].len);
    memcpy(dm->base + o, M->data[s].bytes, M->data[s].len);
    I->dropped[s] = 1;
  }
}

#ifndef VS_INTERP_LIB
/* ---- main ---- */
/* The modules of one run, in instantiation order: every --link module (registered under its name as a provider, so
 * a later module's imports of that name bind to it), then the main module. A module is interpreted (.vsi) or
 * compiled (.so, run as vs-load runs it). Their initializations and start functions run on the guest thread, in the
 * same order, then the main module's _start. */
typedef struct { const char *name; imod *M; module *cm; vs_inst *I; } unit;
static unit UNITS[32];
static int NUNITS;
static double T_LOADED, T_INITED, T_RUN_END;

static void *guest(void *unused) {
  (void) unused;
  static uint8_t gstack[1 << 16];
  stack_t ss = { .ss_sp = gstack, .ss_size = sizeof gstack, .ss_flags = 0 };
  sigaltstack(&ss, 0);
  /* the outermost handler: an exception that reaches it was caught by nothing — wasmtime 45 ends that run with 1 */
  static vs_handler top;
  top.prev = 0;
  MAIN_THR.handlers = &top;
  if (setjmp(top.jb)) {
    fflush(stdout);
    fprintf(stderr, "vs-interp: uncaught exception\n");
    MAIN_TH.exit_code = 1;
    T_RUN_END = now_ms();
    return 0;
  }
  if (setjmp(MAIN_TH.exit_frame) == 0) {
    for (int u = 0; u < NUNITS; u++) {
      unit *U = &UNITS[u];
      const module *mm = U->M ? &U->M->mod : U->cm;
      if (U->M) ir_init(U->M);
      else if (U->cm->d->init) U->cm->d->init(U->I);
      if (u == NUNITS - 1) T_INITED = now_ms();
      if (mm->d->start >= 0) {
        const vs_ref *r = func_ref(mm, U->I, (uint32_t) mm->d->start);
        ((void (*)(vs_inst *)) r->fn)(r->inst);
      }
    }
    unit *U = &UNITS[NUNITS - 1];
    const module *mm = U->M ? &U->M->mod : U->cm;
    const vsmod_export *ex = export_find(mm, "_start");
    if (ex && ex->kind == VSMOD_FUNC) {
      const vs_ref *r = func_ref(mm, U->I, ex->index);
      if (r->sig == vs_sigcode(":")) ((void (*)(vs_inst *)) r->fn)(r->inst);
    }
    MAIN_TH.exit_code = 0;
  }
  T_RUN_END = now_ms();
  return 0;
}

#ifndef VS_INTERP_ENGINE_DEFAULT
#define VS_INTERP_ENGINE_DEFAULT 0 /* vs-aot beside this executable */
#endif

static int ends_with(const char *s, const char *x) {
  size_t n = strlen(s), k = strlen(x);
  return n >= k && !strcmp(s + n - k, x);
}

/* <base>.vsi's siblings: <base>.so (its compiled build) and <base>.wasm (what a background build compiles) */
static char *sibling(const char *vsi, const char *ext) {
  size_t n = strlen(vsi) - 4;
  char *p = malloc(n + strlen(ext) + 1);
  memcpy(p, vsi, n);
  strcpy(p + n, ext);
  if (access(p, R_OK) != 0) { free(p); return 0; }
  return p;
}

static void stats_of(const unit *U) {
  imod *M = U->M;
  fprintf(stderr, "vs-interp: %s: functions %u interpreted, %u compiled at load; calls interp->interp %llu, "
                  "interp->compiled/host %llu, compiled->interp %llu\n",
          U->name, M->ninterp, M->ncompiled, (unsigned long long) M->n_direct, (unsigned long long) M->n_out,
          (unsigned long long) M->n_entry);
  if (!M->threshold) return;
  fprintf(stderr, "vs-interp: %s: promotion at %u calls + back-edges: %u swapped; compiled build %s", U->name,
          M->threshold, M->nswapped, M->build_started ? "" : M->sod ? "preloaded (--so)\n" : "none\n");
  if (M->build_started)
    fprintf(stderr, "built in the background: requested at %.1f ms, %s %.1f ms, loaded at %.1f ms\n",
            M->t_request - T_MAIN, M->build_failed ? "failed after" : M->ready ? "the native build took" : "unfinished at exit after",
            M->ready || M->build_failed ? M->t_build : T_RUN_END - M->t_request, M->t_ready ? M->t_ready - T_MAIN : -1.0);
  for (uint32_t k = 0; k < M->nswapped && k < 8; k++)
    fprintf(stderr, "vs-interp:   swap f%u at %.3f ms: %u calls + back-edges interpreted, hot at %.3f ms (swap latency "
                    "%.3f ms), %u import slot(s) in other instances\n",
            M->swaps[k].fidx, M->swaps[k].t - T_MAIN, M->swaps[k].count, M->swaps[k].t_hot - T_MAIN,
            M->swaps[k].t - M->swaps[k].t_hot, M->swaps[k].nslotrefs);
}

int main(int argc, char **argv) {
  T_MAIN = now_ms();
  for (int k = 0; k < 3; k++) FD[k] = (wfd) {1, k, 0, 0};
  const char *so = 0, *spec = 0, *wasm = 0, *engine = VS_INTERP_ENGINE_DEFAULT;
  static char engine_beside[4200];
  if (!engine) {   /* vs-aot, the launcher and native build, beside this executable (aot/build makes both) */
    char self[4096];
    ssize_t k = readlink("/proc/self/exe", self, sizeof self - 1);
    if (k > 0) {
      self[k] = 0;
      char *slash = strrchr(self, '/');
      if (slash) *slash = 0;
      snprintf(engine_beside, sizeof engine_beside, "%s/vs-aot", self);
    } else snprintf(engine_beside, sizeof engine_beside, "vs-aot");
    engine = engine_beside;
  }
  const char *links[32];
  int nlinks = 0;
  uint32_t threshold = 0;
  int stats = 0, a = 1;
  for (; a < argc; a++) {
    if (!strcmp(argv[a], "--so") && a + 1 < argc) so = argv[++a];
    else if (!strcmp(argv[a], "--compiled") && a + 1 < argc) spec = argv[++a];
    else if (!strcmp(argv[a], "--promote") && a + 1 < argc) threshold = (uint32_t) strtoul(argv[++a], 0, 10);
    else if (!strcmp(argv[a], "--wasm") && a + 1 < argc) wasm = argv[++a];
    else if (!strcmp(argv[a], "--engine") && a + 1 < argc) engine = argv[++a];
    else if (!strcmp(argv[a], "--link") && a + 1 < argc && nlinks < 31) links[nlinks++] = argv[++a];
    else if (!strcmp(argv[a], "--stats")) stats = 1;
    else if (!strcmp(argv[a], "--dir") && a + 1 < argc) {
      char *sp = argv[++a], *sep = strstr(sp, "::");
      const char *guest_name = sep ? sep + 2 : sp;
      if (sep) *sep = 0;
      int h = open(sp, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
      if (h < 0) { fprintf(stderr, "vs-interp: --dir %s: %s\n", sp, strerror(errno)); return 66; }
      int32_t g = fdnew(h, 1);
      FD[g].pre = guest_name;
    } else break;
  }
  if (argc - a < 2) {
    fprintf(stderr, "usage: vs-interp [--so m.so] [--compiled spec] [--promote N] [--wasm m.wasm] [--engine path] "
                    "[--link name=<m.vsi|m.so>]... [--stats] [--dir <host>[::<guest>]]... <module.vsi> <argv0> [args...]\n");
    return 64;
  }
  if (spec && !so) { fprintf(stderr, "vs-interp: --compiled needs --so\n"); return 64; }
  H.argc = argc - a - 1;
  H.argv = argv + a + 1;
  MAIN_THR.host = &MAIN_TH;
  for (int k = 0; k <= nlinks; k++) {
    unit *U = &UNITS[NUNITS];
    const char *path;
    if (k < nlinks) {
      char *eq = strchr(links[k], '=');
      if (!eq) { fprintf(stderr, "vs-interp: --link %s: expected name=file\n", links[k]); return 64; }
      *eq = 0;
      U->name = links[k];
      path = eq + 1;
    } else {
      U->name = "main";
      path = argv[a];
    }
    if (ends_with(path, ".so")) { /* a compiled module, run as vs-load runs it (the main one too: an all-compiled link) */
      if (!(U->cm = module_open(dl_path(path)))) return 70;
      if (!(U->I = instantiate(U->cm, &MAIN_THR))) return 71;
      note_import_slots(U->I, U->cm->d->nfuncs_imported);
    } else {
      imod *M = U->M = ir_open(path);
      const char *mso = k < nlinks ? sibling(path, ".so") : so;
      if (mso && !(M->sod = so_open(M, mso))) return 70;
      M->threshold = threshold;
      M->wasm = k < nlinks ? sibling(path, ".wasm") : wasm;
      M->engine = engine;
      M->ready = M->sod != 0;
      if (threshold && !M->sod && !M->wasm) M->threshold = 0;
      if (!(U->I = ir_instantiate(M, &MAIN_THR, k < nlinks ? 0 : spec))) return 71;
      note_import_slots(U->I, M->nfi);
    }
    if (k < nlinks) {
      if (NPROV >= 64) { fprintf(stderr, "vs-interp: too many modules\n"); return 64; }
      PROV[NPROV++] = (provider) {U->name, U->M ? &U->M->mod : U->cm, U->I};
    }
    NUNITS++;
  }
  T_LOADED = now_ms();
  static uint8_t altstack[1 << 16];
  stack_t ss = { .ss_sp = altstack, .ss_size = sizeof altstack, .ss_flags = 0 };
  sigaltstack(&ss, 0);
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_segv;
  sa.sa_flags = SA_ONSTACK | SA_SIGINFO;
  sigaction(SIGSEGV, &sa, 0);
  sigaction(SIGBUS, &sa, 0);
  const char *mb = getenv("VS_LOAD_STACK_MB");
  size_t stack = (size_t) (mb ? strtoul(mb, 0, 10) : 1024) << 20;
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, stack);
  pthread_attr_setguardsize(&at, 1 << 20);
  pthread_t th;
  if (pthread_create(&th, &at, guest, 0) != 0) { fprintf(stderr, "vs-interp: cannot start the guest thread\n"); return 70; }
  pthread_join(th, 0);
  if (!T_RUN_END) T_RUN_END = now_ms();
  fflush(stdout);
  if (stats) {
    fprintf(stderr, "vs-interp: load %.1f ms (IR map + parse + instantiate), init %.1f ms, run %.1f ms; first instruction at %.1f ms\n",
            T_LOADED - T_MAIN, T_INITED ? T_INITED - T_LOADED : 0, T_RUN_END - (T_INITED ? T_INITED : T_LOADED),
            (T_INITED ? T_INITED : T_LOADED) - T_MAIN);
    for (int u = 0; u < NUNITS; u++) if (UNITS[u].M) stats_of(&UNITS[u]);
#ifdef VS_INTERP_PROFILE
    imod *M = UNITS[NUNITS - 1].M;
    uint64_t total = 0;
    for (uint32_t k = 0; k < NISA; k++) total += PROF[k];
    fprintf(stderr, "vs-interp: %llu instructions executed; the most frequent:\n", (unsigned long long) total);
    for (int top = 0; top < 30; top++) {
      uint32_t best = 0;
      for (uint32_t k = 1; k < NISA; k++) if (PROF[k] > PROF[best]) best = k;
      if (!PROF[best]) break;
      fprintf(stderr, "  %-14s %10llu  %5.2f%%\n", ISA_NAMES[best], (unsigned long long) PROF[best], 100.0 * PROF[best] / total);
      PROF[best] = 0;
    }
    fprintf(stderr, "vs-interp: the most called functions (calls + loop back-edges):\n");
    for (int top = 0; top < 12; top++) {
      uint32_t best = 0, nd = M->nf - M->nfi;
      for (uint32_t k = 1; k < nd; k++) if (M->F[k].count > M->F[best].count) best = k;
      if (!M->F[best].count) break;
      fprintf(stderr, "  f%-8u %10u\n", M->F[best].fidx, M->F[best].count);
      M->F[best].count = 0;
    }
#endif
  }
  return MAIN_TH.exit_code;
}
#endif /* VS_INTERP_LIB */
