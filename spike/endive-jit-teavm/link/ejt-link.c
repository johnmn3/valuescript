/*
 * ejt-link — Track B's bundle-time static link (DESIGN §7.10): a VS program's hot functions, compiled per method
 * by the slice (TeaVM in wasm), linked back INTO the program as plain wasm, so ANY wasm runner runs them, including
 * hosts that cannot compile or instantiate wasm at run time (the Cloudflare model) and VS's own vs-aot.
 *
 *   ejt-link <program.wasm> <out.wasm> [--no-inline] [--no-intrinsics] <N>=<func_N.wasm>[@<E>]...   (@E: a negative control, func_E's unit as func_N)
 *   ejt-link --imports <module.wasm>     (the import set, a line each)
 *
 * Each slice unit (MethodSlice's output for endive's generated func_N) is a module that imports env.memory (the
 * program's memory), env.global_get/global_set (the raw-long global cells endive reads), env.interrupt,
 * env.atomic.<name> (endive's Memory.atomic*) and f.func_M (the program's other functions), and exports func_N.
 * The link resolves each import inside the program, by one rule per class:
 *   env.memory                      the program's memory 0 (it must be shared, as the unit's import is)
 *   f.func_M                        a direct call of the program's function M (types must match exactly)
 *   i32.const k; call global_get    global.get k, widened to endive's raw long (i32 zero-extended, f32/f64 by bits)
 *   i32.const k; call global_set    narrowed from the raw long, then global.set k (k must be mutable)
 *   env.interrupt                   a function that returns (endive polls Thread.interrupted(); a wasm program has
 *                                   no other thread to interrupt it, so the poll can never fire)
 *   env.atomic.<name>               a function doing the wasm atomic op on memory 0 (read/write/add/cmpxchg)
 * The unit's own functions are appended to the program; the program's func_N keeps its type and index and its
 * body becomes a call of the unit's func_N. Anything else in a unit (its own globals, tables, data, a global index
 * that is not a constant, an unknown import or opcode) refuses THAT unit: the program's own body stays, so the
 * function runs as it was (the tier below). Every other byte of the program is copied as it is.
 * Prints one line per unit (linked | refused: why) and a summary; exit 0 when the output was written.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint8_t *p; size_t n, cap; } buf;
static void put(buf *b, const void *d, size_t n) {
  if (b->n + n > b->cap) { b->cap = (b->n + n) * 2 + 64; b->p = realloc(b->p, b->cap); }
  memcpy(b->p + b->n, d, n); b->n += n;
}
static void put1(buf *b, uint8_t c) { put(b, &c, 1); }
static void putu(buf *b, uint64_t v) { do { uint8_t c = v & 0x7f; v >>= 7; if (v) c |= 0x80; put1(b, c); } while (v); }
static void puts32(buf *b, int64_t v) {
  for (;;) { uint8_t c = v & 0x7f; v >>= 7;
    if ((v == 0 && !(c & 0x40)) || (v == -1 && (c & 0x40))) { put1(b, c); return; } put1(b, c | 0x80); }
}
static void putvec(buf *b, buf *payload, uint32_t count) { putu(b, count); put(b, payload->p, payload->n); }

typedef struct { const uint8_t *p, *end; } rd;
static const char *fail_why;
#define FAIL(why) do { fail_why = (why); return -1; } while (0)
static int getu(rd *r, uint64_t *v) {
  uint64_t x = 0; int s = 0;
  for (;;) { if (r->p >= r->end || s > 63) FAIL("truncated LEB"); uint8_t c = *r->p++; x |= (uint64_t) (c & 0x7f) << s; s += 7; if (!(c & 0x80)) break; }
  *v = x; return 0;
}
static int gets(rd *r, int64_t *v) {
  int64_t x = 0; int s = 0; uint8_t c;
  do { if (r->p >= r->end || s > 63) FAIL("truncated LEB"); c = *r->p++; x |= (int64_t) (c & 0x7f) << s; s += 7; } while (c & 0x80);
  if (s < 64 && (c & 0x40)) x |= -((int64_t) 1 << s);
  *v = x; return 0;
}
#define U(r, v) do { uint64_t _t; if (getu(r, &_t)) return -1; (v) = _t; } while (0)
#define S(r, v) do { int64_t _t; if (gets(r, &_t)) return -1; (v) = _t; } while (0)

static uint8_t *slurp(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb"); if (!f) return 0;
  fseek(f, 0, SEEK_END); long l = ftell(f); fseek(f, 0, SEEK_SET);
  uint8_t *p = malloc(l > 0 ? l : 1); if (fread(p, 1, l, f) != (size_t) l) { fclose(f); free(p); return 0; }
  fclose(f); *n = l; return p;
}

/* ---- a module, as sections ---- */
typedef struct { uint8_t id; const uint8_t *p; size_t n; } section;
typedef struct { const uint8_t *p; size_t n; } span;
typedef struct {
  section sec[64]; int nsec;
  span *types; uint32_t ntypes;            /* each functype's encoding (0x60 …) */
  uint32_t nfimports, nmimports, ngimports, ntimports;
  struct imp { char mod[64], name[96]; uint8_t kind; uint32_t type; int shared; } *imps; uint32_t nimps;
  uint32_t *ftype; uint32_t nfuncs;        /* defined functions' type indices */
  struct glob { uint8_t vt, mut; } *globs; uint32_t nglobs;
  span *bodies; uint32_t nbodies;
  int memshared;
  int has_other;                           /* a section a unit may not have */
  int64_t export_func;                     /* the unit's export "func_N" */
  char **fname;                            /* the name section's function names (units: TeaVM writes them) */
} module;

static int skip_init(rd *r) { /* a constant expression up to its end */
  for (;;) {
    if (r->p >= r->end) FAIL("init expr");
    uint8_t op = *r->p++;
    if (op == 0x0b) return 0;
    if (op == 0x41 || op == 0x42) { int64_t v; S(r, v); (void) v; }
    else if (op == 0x43) r->p += 4;
    else if (op == 0x44) r->p += 8;
    else if (op == 0x23 || op == 0xd2) { uint64_t v; U(r, v); (void) v; }
    else if (op == 0xd0) r->p++;
    else if (op == 0x6a || op == 0x6b || op == 0x6c || op == 0x7c || op == 0x7d || op == 0x7e) {}
    else FAIL("init expr opcode");
  }
}

static int parse(module *m, const uint8_t *p, size_t n, const char *exportname) {
  memset(m, 0, sizeof *m); m->export_func = -1;
  if (n < 8 || memcmp(p, "\0asm\1\0\0\0", 8)) FAIL("not a wasm module");
  rd r = { p + 8, p + n };
  while (r.p < r.end) {
    uint8_t id = *r.p++; uint64_t len; if (getu(&r, &len)) return -1;
    if ((size_t) (r.end - r.p) < len) FAIL("section length");
    if (m->nsec == 64) FAIL("too many sections");
    m->sec[m->nsec++] = (section) { id, r.p, len };
    rd s = { r.p, r.p + len };
    uint64_t cnt = 0;
    if (id != 0 && id != 8 && id != 12) U(&s, cnt);
    switch (id) {
      case 1: /* type */
        m->types = calloc(cnt + 1, sizeof(span)); m->ntypes = cnt;
        for (uint64_t i = 0; i < cnt; i++) {
          const uint8_t *st = s.p; if (*s.p++ != 0x60) FAIL("non-func type");
          uint64_t np, nr; U(&s, np); s.p += np; U(&s, nr); s.p += nr;
          m->types[i] = (span) { st, (size_t) (s.p - st) };
        }
        break;
      case 2: /* import */
        m->imps = calloc(cnt + 1, sizeof *m->imps); m->nimps = cnt;
        for (uint64_t i = 0; i < cnt; i++) {
          struct imp *im = &m->imps[i]; uint64_t l;
          U(&s, l); if (l >= sizeof im->mod) FAIL("import name"); memcpy(im->mod, s.p, l); s.p += l;
          U(&s, l); if (l >= sizeof im->name) FAIL("import name"); memcpy(im->name, s.p, l); s.p += l;
          im->kind = *s.p++;
          if (im->kind == 0) { U(&s, im->type); m->nfimports++; }
          else if (im->kind == 2) { uint8_t fl = *s.p++; uint64_t v; U(&s, v); if (fl & 1) U(&s, v); im->shared = (fl & 2) != 0; m->nmimports++; }
          else if (im->kind == 3) { s.p += 2; m->ngimports++; }
          else if (im->kind == 1) { s.p++; uint8_t fl = *s.p++; uint64_t v; U(&s, v); if (fl & 1) U(&s, v); m->ntimports++; }
          else FAIL("import kind");
        }
        break;
      case 3:
        m->ftype = calloc(cnt + 1, 4); m->nfuncs = cnt;
        for (uint64_t i = 0; i < cnt; i++) U(&s, m->ftype[i]);
        break;
      case 5: { /* memory */
        if (cnt) { uint8_t fl = *s.p; m->memshared = (fl & 2) != 0; }
        m->has_other |= 1; break;
      }
      case 6:
        m->globs = calloc(cnt + 1, sizeof *m->globs); m->nglobs = cnt;
        for (uint64_t i = 0; i < cnt; i++) { m->globs[i].vt = *s.p++; m->globs[i].mut = *s.p++; if (skip_init(&s)) return -1; }
        m->has_other |= 2; break;
      case 7: /* export */
        for (uint64_t i = 0; i < cnt; i++) {
          uint64_t l; U(&s, l); const uint8_t *nm = s.p; s.p += l; uint8_t k = *s.p++; uint64_t idx; U(&s, idx);
          if (exportname && k == 0 && l == strlen(exportname) && !memcmp(nm, exportname, l)) m->export_func = idx;
        }
        break;
      case 10:
        m->bodies = calloc(cnt + 1, sizeof(span)); m->nbodies = cnt;
        for (uint64_t i = 0; i < cnt; i++) { uint64_t l; U(&s, l); m->bodies[i] = (span) { s.p, l }; s.p += l; }
        break;
      case 0: { /* custom: "name" → function names */
        rd c = { r.p, r.p + len }; uint64_t l; U(&c, l);
        if (l == 4 && !memcmp(c.p, "name", 4)) {
          c.p += 4;
          while (c.p < c.end) {
            uint8_t sid = *c.p++; uint64_t sl; U(&c, sl); rd ss = { c.p, c.p + sl }; c.p += sl;
            if (sid != 1) continue;
            uint64_t k; U(&ss, k); m->fname = calloc(m->nfimports + m->nfuncs + 1, sizeof(char *));
            for (uint64_t j = 0; j < k; j++) { uint64_t idx, nl; U(&ss, idx); U(&ss, nl);
              if (idx < m->nfimports + m->nfuncs) { m->fname[idx] = calloc(nl + 1, 1); memcpy(m->fname[idx], ss.p, nl); } ss.p += nl; }
          }
        }
        break;
      }
      case 12: break;
      default: m->has_other |= 4; break; /* table, start, elem, data, tag */
    }
    r.p += len;
  }
  return 0;
}

static int span_eq(span a, span b) { return a.n == b.n && !memcmp(a.p, b.p, a.n); }

/* ---- the program, being extended ---- */
static module P;
static span *T; static uint32_t nT, capT;           /* all types: the program's, then appended */
static uint32_t *newftype; static uint32_t nnew, capnew; /* appended functions' types */
static buf *newbody;                                /* appended functions' bodies (locals + code) */
static buf *replaced;
static int64_t *fwd;                                /* replaced func_N -> the appended unit func_N it forwards to */

static uint32_t type_index(span t) {
  for (uint32_t i = 0; i < nT; i++) if (span_eq(T[i], t)) return i;
  if (nT == capT) { capT = capT * 2 + 16; T = realloc(T, capT * sizeof(span)); }
  uint8_t *c = malloc(t.n); memcpy(c, t.p, t.n); T[nT] = (span) { c, t.n }; return nT++;
}
static uint32_t add_function(span type, buf *body) {
  if (nnew == capnew) { capnew = capnew * 2 + 16; newftype = realloc(newftype, capnew * 4); newbody = realloc(newbody, capnew * sizeof(buf)); }
  newftype[nnew] = type_index(type); newbody[nnew] = *body;
  return P.nfimports + P.nfuncs + nnew++;
}
static span mktype(const char *params, const char *results) { /* "i" "l" "f" "d" */
  buf b = {0}; put1(&b, 0x60);
  const char *ps[2] = { params, results };
  for (int k = 0; k < 2; k++) { putu(&b, strlen(ps[k]));
    for (const char *c = ps[k]; *c; c++) put1(&b, *c == 'i' ? 0x7f : *c == 'l' ? 0x7e : *c == 'f' ? 0x7d : 0x7c); }
  return (span) { b.p, b.n };
}

/* helpers, made once */
static int64_t h_interrupt = -1;
static struct { const char *name, *params, *results; uint8_t op, align; int64_t idx; } ATOM[] = {
  { "atomic.atomicReadInt", "i", "i", 0x10, 2, -1 },  { "atomic.atomicReadLong", "i", "l", 0x11, 3, -1 },
  { "atomic.atomicWriteInt", "ii", "", 0x17, 2, -1 }, { "atomic.atomicWriteLong", "il", "", 0x18, 3, -1 },
  { "atomic.atomicAddInt", "ii", "i", 0x1e, 2, -1 },  { "atomic.atomicAddLong", "il", "l", 0x1f, 3, -1 },
  { "atomic.atomicCmpxchgInt", "iii", "i", 0x48, 2, -1 }, { "atomic.atomicCmpxchgLong", "ill", "l", 0x49, 3, -1 },
};
static int64_t helper(const char *name, span want, const char **why) {
  if (!strcmp(name, "interrupt")) {
    if (!span_eq(want, mktype("", ""))) { *why = "env.interrupt type"; return -1; }
    if (h_interrupt < 0) { buf b = {0}; put1(&b, 0); put1(&b, 0x0b); h_interrupt = add_function(want, &b); }
    return h_interrupt;
  }
  for (size_t i = 0; i < sizeof ATOM / sizeof *ATOM; i++) if (!strcmp(name, ATOM[i].name)) {
    if (!span_eq(want, mktype(ATOM[i].params, ATOM[i].results))) { *why = "env.atomic type"; return -1; }
    if (ATOM[i].idx < 0) {
      buf b = {0}; put1(&b, 0);
      for (size_t k = 0; k < strlen(ATOM[i].params); k++) { put1(&b, 0x20); putu(&b, k); }
      put1(&b, 0xfe); putu(&b, ATOM[i].op); putu(&b, ATOM[i].align); putu(&b, 0); put1(&b, 0x0b);
      ATOM[i].idx = add_function(want, &b);
    }
    return ATOM[i].idx;
  }
  *why = "unknown env import"; return -1;
}

/* raw-long global access, inline */
static int global_get(buf *o, uint32_t k, const char **why) {
  if (k >= P.nglobs) { *why = "global index"; return -1; }
  put1(o, 0x23); putu(o, k);
  switch (P.globs[k].vt) {
    case 0x7f: put1(o, 0xad); return 0;                 /* i64.extend_i32_u */
    case 0x7e: return 0;
    case 0x7d: put1(o, 0xbc); put1(o, 0xad); return 0;  /* i32.reinterpret_f32, extend_u */
    case 0x7c: put1(o, 0xbd); return 0;                 /* i64.reinterpret_f64 */
  }
  *why = "global type"; return -1;
}
static int global_set(buf *o, uint32_t k, const char **why) {
  if (k >= P.nglobs || !P.globs[k].mut) { *why = "global_set on an immutable or absent global"; return -1; }
  switch (P.globs[k].vt) {
    case 0x7f: put1(o, 0xa7); break;                    /* i32.wrap_i64 */
    case 0x7e: break;
    case 0x7d: put1(o, 0xa7); put1(o, 0xbe); break;     /* wrap, f32.reinterpret_i32 */
    case 0x7c: put1(o, 0xbf); break;                    /* f64.reinterpret_i64 */
    default: *why = "global type"; return -1;
  }
  put1(o, 0x24); putu(o, k); return 0;
}

/* ---- one unit's code, re-encoded into the program's index spaces ---- */
enum { R_CALL, R_GGET, R_GSET, R_OP };
/* endive's OpcodeImpl.X is, by its definition, wasm's opcode X (DESIGN §7.11 lists each body as the slice compiles
   it and the opcode it equals; a trapping case — DIV_U/REM_U by zero — traps in both). A unit function by one of these
   names (and its exact descriptor) is called as the opcode itself. */
static const struct { const char *name; uint8_t op; } INTRINSIC[] = {
  { "run.endive.runtime.OpcodeImpl.I32_EQZ(I)I", 0x45 },  { "run.endive.runtime.OpcodeImpl.I32_EQ(II)I", 0x46 },
  { "run.endive.runtime.OpcodeImpl.I32_NE(II)I", 0x47 },  { "run.endive.runtime.OpcodeImpl.I32_LT_S(II)I", 0x48 },
  { "run.endive.runtime.OpcodeImpl.I32_LT_U(II)I", 0x49 }, { "run.endive.runtime.OpcodeImpl.I32_GT_S(II)I", 0x4a },
  { "run.endive.runtime.OpcodeImpl.I32_GT_U(II)I", 0x4b }, { "run.endive.runtime.OpcodeImpl.I32_LE_S(II)I", 0x4c },
  { "run.endive.runtime.OpcodeImpl.I32_LE_U(II)I", 0x4d }, { "run.endive.runtime.OpcodeImpl.I32_GE_S(II)I", 0x4e },
  { "run.endive.runtime.OpcodeImpl.I32_GE_U(II)I", 0x4f }, { "run.endive.runtime.OpcodeImpl.I64_EQ(JJ)I", 0x51 },
  { "run.endive.runtime.OpcodeImpl.I32_DIV_U(II)I", 0x6e }, { "run.endive.runtime.OpcodeImpl.I32_REM_U(II)I", 0x70 },
  { "run.endive.runtime.OpcodeImpl.I32_ROTR(II)I", 0x78 }, { "run.endive.runtime.OpcodeImpl.I64_EXTEND_I32_U(I)J", 0xad },
  { "run.endive.$gen.CompiledMachineShaded.i32_ge_u(II)I", 0x4f }, { "run.endive.$gen.CompiledMachineShaded.i32_lt_u(II)I", 0x49 },
};
static int intrinsics_on = 1, intrinsic_calls;
typedef struct { int kind; int64_t idx; } fmap;
static const char *why_unit;
static int uses_memory;
#define REFUSE(w) do { why_unit = (w); return -1; } while (0)

static int memarg(rd *r, buf *o) {
  uint64_t a, off; U(r, a); if (a & 0x40) REFUSE("multi-memory"); U(r, off); putu(o, a); putu(o, off); return 0;
}
static int blocktype(rd *r, buf *o, module *u) {
  int64_t bt; const uint8_t *st = r->p; S(r, bt);
  if (bt < 0) { put(o, st, r->p - st); return 0; }
  if ((uint64_t) bt >= u->ntypes) REFUSE("block type index");
  puts32(o, type_index(u->types[bt])); return 0;
}
static int recode(module *u, span body, fmap *fm, buf *o) {
  rd r = { body.p, body.p + body.n };
  uint64_t nl; U(&r, nl); putu(o, nl);
  for (uint64_t i = 0; i < nl; i++) { uint64_t c; U(&r, c); putu(o, c); put1(o, *r.p++); }
  size_t last = (size_t) -1; int64_t lastconst = 0; int lastwasconst = 0;
  while (r.p < r.end) {
    size_t here = o->n; uint8_t op = *r.p++; int isconst = 0;
    switch (op) {
      case 0x00: case 0x01: case 0x05: case 0x0b: case 0x0f: case 0x1a: case 0x1b: case 0xd1: put1(o, op); break;
      case 0x02: case 0x03: case 0x04: put1(o, op); if (blocktype(&r, o, u)) return -1; break;
      case 0x0c: case 0x0d: case 0x20: case 0x21: case 0x22: { uint64_t v; U(&r, v); put1(o, op); putu(o, v); break; }
      case 0x0e: { uint64_t n, v; U(&r, n); put1(o, op); putu(o, n); for (uint64_t k = 0; k <= n; k++) { U(&r, v); putu(o, v); } break; }
      case 0x10: {
        uint64_t f; U(&r, f);
        if (f >= u->nfimports + u->nfuncs) REFUSE("call index");
        if (fm[f].kind == R_CALL && (int64_t) fm[f].idx == h_interrupt) break; /* the never-firing poll: no call at all */
        if (fm[f].kind == R_OP) { put1(o, (uint8_t) fm[f].idx); intrinsic_calls++; break; }
        if (fm[f].kind == R_CALL) { put1(o, 0x10); putu(o, fm[f].idx); break; }
        if (!lastwasconst) REFUSE("a global index that is not a constant");
        o->n = last;                      /* drop the i32.const k */
        const char *w = 0;
        if ((fm[f].kind == R_GGET ? global_get : global_set)(o, (uint32_t) lastconst, &w)) REFUSE(w);
        break;
      }
      case 0x1c: { uint64_t n; U(&r, n); put1(o, op); putu(o, n); put(o, r.p, n); r.p += n; break; }
      case 0x41: { const uint8_t *st = r.p; int64_t v; S(&r, v); put1(o, op); put(o, st, r.p - st); isconst = 1; lastconst = (int32_t) v; break; }
      case 0x42: { const uint8_t *st = r.p; int64_t v; S(&r, v); (void) v; put1(o, op); put(o, st, r.p - st); break; }
      case 0x43: put1(o, op); put(o, r.p, 4); r.p += 4; break;
      case 0x44: put1(o, op); put(o, r.p, 8); r.p += 8; break;
      case 0x3f: case 0x40: uses_memory = 1; if (*r.p++ != 0) REFUSE("memory index");
        /* FALLBACK for units from a slice before MethodSlice.pagesAsMemorySize (the producer now renders pages() as
           memory.size itself): `i32.const 0; memory.grow` (a grow takes the runner's lock on a shared memory) becomes
           `memory.size`, the same result. A current unit has none, so this rewrites nothing. */
        if (op == 0x40 && lastwasconst && lastconst == 0) { o->n = last; op = 0x3f; }
        put1(o, op); put1(o, 0); break;
      case 0xfc: {
        uint64_t sub; U(&r, sub); put1(o, op); putu(o, sub);
        if (sub <= 7) break;
        uses_memory = 1;
        if (sub == 10) { if (r.p[0] || r.p[1]) REFUSE("memory index"); r.p += 2; put1(o, 0); put1(o, 0); break; }
        if (sub == 11) { if (*r.p++) REFUSE("memory index"); put1(o, 0); break; }
        REFUSE("0xfc op (data/table)");
      }
      default:
        if (op >= 0x28 && op <= 0x3e) { uses_memory = 1; put1(o, op); if (memarg(&r, o)) return -1; break; }
        if (op >= 0x45 && op <= 0xc4) { put1(o, op); break; }
        REFUSE("opcode outside the link's subset");
    }
    if (r.p > r.end) REFUSE("truncated body");
    last = here; lastwasconst = isconst;
  }
  return 0;
}


/* ---- endive's alignment check before an atomic access (DESIGN §7.11) ----
 * CompiledMachineShaded.memoryAtomic* compiles (through the slice) as
 *   ptr = getAddr(base, offset); if (ptr % W != 0) throw → unreachable; else env.atomic.<op>(ptr, …)
 * with W the access width. A wasm atomic access of width W traps on any ptr not a multiple of W, so the check is the
 * op's own: it is dropped when the unit's code is exactly that shape —
 *   local.get P; local.set A; i32.const W; local.set B; local.get B; i32.const -1; i32.eq;
 *   if i32 (i32.const 0) else (local.get A; local.get B; i32.rem_s) end; i32.eqz; if … end
 * and W is the width of the env.atomic import the if's body calls (Int 4, Long 8). The if's body stays as code.
 * WHY HERE AND NOT IN THE SLICE (the producer): the unit's contract is env.atomic.* with endive's semantics, and only
 * the binder knows whether its atomics trap on a misaligned address. ejt-link binds them to wasm atomics, which do, so
 * the check is redundant here; another binder (SliceEquiv binds them to endive's Memory.atomic*, a JVM VarHandle) may
 * not trap the same way, so the slice keeps the check and the link drops it. */
static int copy_insn(rd *r, buf *o, uint8_t *op);
typedef struct { const uint8_t *st, *en; uint8_t op; int64_t v; } tok;
static int tokenize(span code, tok **out, int *n) {
  int cap = 64, k = 0; tok *t = malloc(cap * sizeof *t); rd r = { code.p, code.p + code.n }; buf sink = {0};
  while (r.p < r.end) {
    if (k == cap) { cap *= 2; t = realloc(t, cap * sizeof *t); }
    const uint8_t *st = r.p; int64_t v = 0;
    if (*r.p == 0x41) { rd q = { r.p + 1, r.end }; gets(&q, &v); }
    else if (*r.p == 0x20 || *r.p == 0x21 || *r.p == 0x22 || *r.p == 0x10) { rd q = { r.p + 1, r.end }; uint64_t u = 0; getu(&q, &u); v = (int64_t) u; }
    else if (*r.p == 0x04) v = r.p[1];
    uint8_t op; sink.n = 0; if (copy_insn(&r, &sink, &op)) return -1;
    t[k++] = (tok) { st, r.p, op, v };
  }
  *out = t; *n = k; return 0;
}
static int aligned_dropped;
/* code of a unit function with the check dropped, or 0 when it is not that shape */
static int drop_align_check(module *u, span body, buf *o) {
  rd r = { body.p, body.p + body.n }; uint64_t nl; U(&r, nl);
  for (uint64_t i = 0; i < nl; i++) { uint64_t c; U(&r, c); r.p++; }
  span hdr = { body.p, (size_t) (r.p - body.p) }, code = { r.p, (size_t) (body.p + body.n - r.p) };
  tok *t; int n; if (tokenize(code, &t, &n)) return 0;
  for (int i = 1; i + 16 < n; i++) {
    if (t[i - 1].op != 0x21) continue;
    int64_t P = t[i - 1].v;
    tok *x = &t[i];
    if (!(x[0].op == 0x20 && x[0].v == P && x[1].op == 0x21 && x[2].op == 0x41 && (x[2].v == 4 || x[2].v == 8) &&
          x[3].op == 0x21 && x[4].op == 0x20 && x[4].v == x[3].v && x[5].op == 0x41 && x[5].v == -1 && x[6].op == 0x46 &&
          x[7].op == 0x04 && x[7].v == 0x7f && x[8].op == 0x41 && x[8].v == 0 && x[9].op == 0x05 &&
          x[10].op == 0x20 && x[10].v == x[1].v && x[11].op == 0x20 && x[11].v == x[3].v && x[12].op == 0x6f &&
          x[13].op == 0x0b && x[14].op == 0x45 && x[15].op == 0x04 && x[15].v == 0x40)) continue;
    /* the if's body, to its end; it must call an env.atomic import of width W */
    int depth = 0, e = -1, width = 0;
    for (int j = i + 16; j < n; j++) {
      uint8_t op = t[j].op;
      if (op == 0x10 && t[j].v < u->nfimports) {
        const char *nm = 0; uint32_t fi = 0;
        for (uint32_t m = 0; m < u->nimps; m++) if (u->imps[m].kind == 0 && fi++ == t[j].v) { nm = u->imps[m].name; break; }
        if (nm && !strncmp(nm, "atomic.", 7)) width = strstr(nm, "Long") ? 8 : strstr(nm, "Int") ? 4 : -1;
      }
      if (op == 0x02 || op == 0x03 || op == 0x04) depth++;
      else if (op == 0x0b) { if (depth == 0) { e = j; break; } depth--; }
    }
    if (e < 0 || width != x[2].v) continue;
    put(o, hdr.p, hdr.n);
    put(o, code.p, t[i].st - code.p);                       /* up to the local.set P */
    put(o, t[i + 16].st, t[e].st - t[i + 16].st);           /* the if's body */
    put(o, t[e].en, code.p + code.n - t[e].en);             /* what followed the if */
    aligned_dropped++; return 1;
  }
  return 0;
}

static int link_unit(uint32_t N, const char *path, uint32_t E) {
  size_t n; uint8_t *bytes = slurp(path, &n); if (!bytes) REFUSE("cannot read");
  char exp[32]; snprintf(exp, sizeof exp, "func_%u", E);
  module u; if (parse(&u, bytes, n, exp)) REFUSE(fail_why);
  /* TeaVM gives a unit that never touches memory an unused memory of its own (0 pages): allowed while its code has
     no memory op (checked after recoding); globals, tables, data or a second memory refuse the unit */
  if ((u.has_other & ~1) || u.ngimports || u.ntimports || ((u.has_other & 1) && u.nmimports))
    REFUSE("the unit has its own globals, tables, data or a second memory");
  if (u.export_func < (int64_t) u.nfimports) REFUSE("no exported func_N");
  if (N < P.nfimports || N >= P.nfimports + P.nfuncs) REFUSE("N is not a defined function of the program");
  span ptype = P.types[P.ftype[N - P.nfimports]];
  if (!span_eq(u.types[u.ftype[u.export_func - u.nfimports]], ptype)) REFUSE("func_N type differs from the program's");
  /* resolve imports */
  uint32_t nfu = u.nfimports + u.nfuncs;
  fmap *fm = calloc(nfu, sizeof *fm);
  uint32_t fi = 0; int saw_memory = 0;
  uint32_t mark_nnew = nnew, mark_nT = nT;
  int64_t mark_int = h_interrupt; int64_t mark_atom[sizeof ATOM / sizeof *ATOM];
  for (size_t i = 0; i < sizeof ATOM / sizeof *ATOM; i++) mark_atom[i] = ATOM[i].idx;
  #define UNDO(w) do { nnew = mark_nnew; nT = mark_nT; h_interrupt = mark_int; \
    for (size_t _i = 0; _i < sizeof ATOM / sizeof *ATOM; _i++) { ATOM[_i].idx = mark_atom[_i]; } REFUSE(w); } while (0)
  for (uint32_t i = 0; i < u.nimps; i++) {
    struct imp *im = &u.imps[i];
    if (im->kind == 2) {
      if (strcmp(im->mod, "env") || strcmp(im->name, "memory")) UNDO("memory import name");
      if (!im->shared || !P.memshared) UNDO("memory sharedness differs");
      saw_memory = 1; continue;
    }
    span t = u.types[im->type];
    if (!strcmp(im->mod, "f") && !strncmp(im->name, "func_", 5)) {
      uint32_t M = (uint32_t) strtoul(im->name + 5, 0, 10);
      if (M < P.nfimports || M >= P.nfimports + P.nfuncs) UNDO("f.func_M is not a defined function");
      if (!span_eq(P.types[P.ftype[M - P.nfimports]], t)) UNDO("f.func_M type differs");
      fm[fi++] = (fmap) { R_CALL, M };
    } else if (!strcmp(im->mod, "env") && !strcmp(im->name, "global_get")) {
      if (!span_eq(t, mktype("i", "l"))) UNDO("global_get type");
      fm[fi++] = (fmap) { R_GGET, 0 };
    } else if (!strcmp(im->mod, "env") && !strcmp(im->name, "global_set")) {
      if (!span_eq(t, mktype("li", ""))) UNDO("global_set type");
      fm[fi++] = (fmap) { R_GSET, 0 };
    } else if (!strcmp(im->mod, "env")) {
      const char *w = 0; int64_t h = helper(im->name, t, &w); if (h < 0) UNDO(w);
      fm[fi++] = (fmap) { R_CALL, h };
    } else UNDO("unknown import module");
  }
  (void) saw_memory;
  /* the unit's functions get consecutive indices after what is appended so far */
  uint32_t base = P.nfimports + P.nfuncs + nnew;
  for (uint32_t i = 0; i < u.nfuncs; i++) {
    fm[u.nfimports + i] = (fmap) { R_CALL, base + i };
    const char *nm = u.fname ? u.fname[u.nfimports + i] : 0;
    if (nm && intrinsics_on && (int64_t) (u.nfimports + i) != u.export_func)
      for (size_t k = 0; k < sizeof INTRINSIC / sizeof *INTRINSIC; k++) if (!strcmp(nm, INTRINSIC[k].name)) fm[u.nfimports + i] = (fmap) { R_OP, INTRINSIC[k].op };
  }
  buf *bodies = calloc(u.nfuncs + 1, sizeof(buf));
  uses_memory = 0;
  for (uint32_t i = 0; i < u.nfuncs; i++) {
    span b = u.bodies[i]; buf nb = {0};
    const char *nm = u.fname ? u.fname[u.nfimports + i] : 0;
    if (intrinsics_on && nm && !strncmp(nm, "run.endive.$gen.CompiledMachineShaded.memoryAtomic", 50) && drop_align_check(&u, b, &nb))
      b = (span) { nb.p, nb.n };
    if (recode(&u, b, fm, &bodies[i])) { const char *w = why_unit; UNDO(w); }
  }
  if (uses_memory && !saw_memory) UNDO("memory ops on the unit's own memory");
  for (uint32_t i = 0; i < u.nfuncs; i++) add_function(u.types[u.ftype[i]], &bodies[i]);
  /* the program's func_N forwards to the unit's */
  rd tr = { ptype.p + 1, ptype.p + ptype.n }; uint64_t np; U(&tr, np);
  buf b = {0}; put1(&b, 0);
  for (uint64_t k = 0; k < np; k++) { put1(&b, 0x20); putu(&b, k); }
  put1(&b, 0x10); putu(&b, fm[u.export_func].idx); put1(&b, 0x0b);
  replaced[N - P.nfimports] = b; fwd[N - P.nfimports] = fm[u.export_func].idx;
  return 0;
}


/* ---- inlining the units' tiny helpers (DESIGN §7.11) ----
 * The slice keeps every OpcodeImpl helper (I32_EQZ, the bounds-checked address, the alignment check, the atomic
 * wrappers) as its own function, and no runner here inlines across functions, so each linked unit pays a call per
 * opcode. After every unit is linked, an appended function whose code is at most INLINE_MAX bytes, has at most one
 * result and only numeric locals is inlined at each call from an appended function or a replaced func_N:
 *   the arguments are popped into fresh caller locals (last first), the callee's own locals into fresh caller
 *   locals set to zero (as a call would start them), and the callee's code runs inside `block <result>`, with its
 *   local indices moved and each `return` turned into `br` to that block (the callee's `br` to its body label
 *   already lands there: same depth). The callee's final `end` closes the block.
 * INLINE_ROUNDS rounds, each over the previous round's bodies, so helpers that call helpers flatten. A callee is
 * never inlined into itself. The program's func_N then takes the unit's func_N body itself (same type), not a call. */
#define INLINE_MAX 96
#define INLINE_ROUNDS 3
typedef struct { uint32_t np; uint8_t pt[32]; uint32_t nr; uint8_t rt; int ok; } fsig;
static fsig sig_of(span t) {
  fsig s = {0}; rd r = { t.p + 1, t.p + t.n }; uint64_t np, nr;
  if (getu(&r, &np) || np > 32) return s;
  s.np = np; for (uint64_t k = 0; k < np; k++) s.pt[k] = *r.p++;
  if (getu(&r, &nr) || nr > 1) return s;
  s.nr = nr; s.rt = nr ? *r.p : 0x40; s.ok = 1; return s;
}
static uint32_t nparams(span t) { rd r = { t.p + 1, t.p + t.n }; uint64_t np = 0; getu(&r, &np); return (uint32_t) np; }
typedef struct { uint32_t ng; uint32_t *cnt; uint8_t *ty; uint32_t nlocals; const uint8_t *code; size_t ncode; } fbody;
static int body_of(const buf *b, fbody *f) {
  rd r = { b->p, b->p + b->n }; uint64_t ng; U(&r, ng);
  f->ng = ng; f->cnt = calloc(ng + 1, 4); f->ty = calloc(ng + 1, 1); f->nlocals = 0;
  for (uint64_t i = 0; i < ng; i++) { uint64_t c; U(&r, c); f->cnt[i] = c; f->ty[i] = *r.p++; f->nlocals += c; }
  f->code = r.p; f->ncode = r.end - r.p; return 0;
}
static void copy_leb(rd *r, buf *o) { while (*r->p & 0x80) put1(o, *r->p++); put1(o, *r->p++); }
/* one instruction of the link's own output subset, copied as it is; its opcode in *op (0xfc/0xfe: the prefix) */
static int copy_insn(rd *r, buf *o, uint8_t *op) {
  uint8_t c = *r->p++; *op = c; put1(o, c);
  switch (c) {
    case 0x02: case 0x03: case 0x04: case 0x0c: case 0x0d: case 0x10: case 0x20: case 0x21: case 0x22: case 0x23:
    case 0x24: case 0x41: case 0x42: copy_leb(r, o); return 0;
    case 0x0e: { rd t = *r; uint64_t n; U(&t, n); copy_leb(r, o); for (uint64_t k = 0; k <= n; k++) copy_leb(r, o); return 0; }
    case 0x1c: { rd t = *r; uint64_t n; U(&t, n); copy_leb(r, o); put(o, r->p, n); r->p += n; return 0; }
    case 0x43: put(o, r->p, 4); r->p += 4; return 0;
    case 0x44: put(o, r->p, 8); r->p += 8; return 0;
    case 0x3f: case 0x40: put1(o, *r->p++); return 0;
    case 0xfc: { rd t = *r; uint64_t sub; U(&t, sub); copy_leb(r, o);
      if (sub <= 7) return 0;
      if (sub == 10) { put(o, r->p, 2); r->p += 2; return 0; }
      if (sub == 11) { put1(o, *r->p++); return 0; }
      FAIL("0xfc op"); }
    case 0xfe: copy_leb(r, o); copy_leb(r, o); copy_leb(r, o); return 0;
    default:
      if (c >= 0x28 && c <= 0x3e) { copy_leb(r, o); copy_leb(r, o); return 0; }
      if (c <= 0x01 || c == 0x05 || c == 0x0b || c == 0x0f || c == 0x1a || c == 0x1b || c == 0xd1 || (c >= 0x45 && c <= 0xc4)) return 0;
      FAIL("opcode outside the inliner's subset");
  }
}
typedef struct { int ok; fsig s; buf body; } inl_cand;
static inl_cand *cand;
static int inlinable(const buf *b, fsig s) {
  fbody f; if (!s.ok || body_of(b, &f) || f.ncode > INLINE_MAX) return 0;
  for (uint32_t i = 0; i < f.ng; i++) if (f.ty[i] < 0x7c || f.ty[i] > 0x7f) return 0;
  for (uint32_t i = 0; i < s.np; i++) if (s.pt[i] < 0x7c || s.pt[i] > 0x7f) return 0;
  return 1;
}
static void zero_of(buf *o, uint8_t t) {
  if (t == 0x7f) { put1(o, 0x41); put1(o, 0); } else if (t == 0x7e) { put1(o, 0x42); put1(o, 0); }
  else if (t == 0x7d) { put1(o, 0x43); put(o, "\0\0\0\0", 4); } else { put1(o, 0x44); put(o, "\0\0\0\0\0\0\0\0", 8); }
}
static int inlined_calls;
/* body `in` of function `self` (type cs) with its calls of candidates inlined, into `out` */
static int inline_into(const buf *in, fsig cs, int64_t self, buf *out) {
  fbody f; if (body_of(in, &f)) return -1;
  uint32_t next = cs.np + f.nlocals;
  buf extra = {0}; uint32_t nextra = 0; buf code = {0};
  rd r = { f.code, f.code + f.ncode };
  while (r.p < r.end) {
    if (*r.p == 0x10) {
      rd t = { r.p + 1, r.end }; uint64_t x; U(&t, x);
      int64_t a = (int64_t) x - (P.nfimports + P.nfuncs);
      if (a >= 0 && a < nnew && (int64_t) x != self && cand[a].ok) {
        r.p = t.p; inl_cand *c = &cand[a]; fbody g; body_of(&c->body, &g);
        uint32_t base = next;
        for (uint32_t k = 0; k < c->s.np; k++) { putu(&extra, 1); put1(&extra, c->s.pt[k]); nextra++; }
        for (uint32_t i = 0; i < g.ng; i++) for (uint32_t k = 0; k < g.cnt[i]; k++) { putu(&extra, 1); put1(&extra, g.ty[i]); nextra++; }
        next += c->s.np + g.nlocals;
        for (uint32_t k = c->s.np; k-- > 0;) { put1(&code, 0x21); putu(&code, base + k); }
        uint32_t li = base + c->s.np;
        for (uint32_t i = 0; i < g.ng; i++) for (uint32_t k = 0; k < g.cnt[i]; k++) { zero_of(&code, g.ty[i]); put1(&code, 0x21); putu(&code, li++); }
        put1(&code, 0x02); put1(&code, c->s.rt);
        rd cr = { g.code, g.code + g.ncode }; int depth = 0;
        while (cr.p < cr.end) {
          uint8_t op = *cr.p;
          if (op == 0x20 || op == 0x21 || op == 0x22) { cr.p++; uint64_t l; U(&cr, l); put1(&code, op); putu(&code, base + l); continue; }
          if (op == 0x0f) { cr.p++; put1(&code, 0x0c); putu(&code, depth); continue; }
          if (copy_insn(&cr, &code, &op)) return -1;
          if (op == 0x02 || op == 0x03 || op == 0x04) depth++;
          else if (op == 0x0b) depth--;
        }
        inlined_calls++;
        continue;
      }
    }
    uint8_t op; if (copy_insn(&r, &code, &op)) return -1;
  }
  putu(out, f.ng + nextra);
  for (uint32_t i = 0; i < f.ng; i++) { putu(out, f.cnt[i]); put1(out, f.ty[i]); }
  put(out, extra.p, extra.n); put(out, code.p, code.n);
  return 0;
}
static int inline_pass(void) {
  cand = calloc(nnew + 1, sizeof *cand);
  for (int round = 0; round < INLINE_ROUNDS; round++) {
    for (uint32_t i = 0; i < nnew; i++) { fsig s = sig_of(T[newftype[i]]); cand[i] = (inl_cand) { inlinable(&newbody[i], s), s, newbody[i] }; }
    buf *nb = calloc(nnew + 1, sizeof(buf));
    for (uint32_t i = 0; i < nnew; i++) {
      fsig s = { .np = nparams(T[newftype[i]]) };
      if (inline_into(&newbody[i], s, P.nfimports + P.nfuncs + i, &nb[i])) return -1;
    }
    for (uint32_t i = 0; i < nnew; i++) newbody[i] = nb[i];
  }
  return 0;
}

static void section_out(buf *o, uint8_t id, buf *payload) { put1(o, id); putu(o, payload->n); put(o, payload->p, payload->n); }

int main(int argc, char **argv) {
  if (argc == 3 && !strcmp(argv[1], "--imports")) { /* the import set, a line each: module.name kind (a test asserts the link keeps it) */
    size_t n; uint8_t *m = slurp(argv[2], &n); module x;
    if (!m || parse(&x, m, n, 0)) { fprintf(stderr, "ejt-link: cannot read %s\n", argv[2]); return 66; }
    for (uint32_t i = 0; i < x.nimps; i++) printf("%s.%s %u\n", x.imps[i].mod, x.imps[i].name, x.imps[i].kind);
    return 0;
  }
  if (argc < 3) { fprintf(stderr, "usage: ejt-link <program.wasm> <out.wasm> <N>=<func_N.wasm>... | ejt-link --imports <module.wasm>\n"); return 2; }
  size_t n; uint8_t *prog = slurp(argv[1], &n); if (!prog) { fprintf(stderr, "ejt-link: cannot read %s\n", argv[1]); return 66; }
  if (parse(&P, prog, n, 0)) { fprintf(stderr, "ejt-link: %s: %s\n", argv[1], fail_why); return 65; }
  if (P.nbodies != P.nfuncs) { fprintf(stderr, "ejt-link: function/code count mismatch\n"); return 65; }
  capT = P.ntypes + 64; T = malloc(capT * sizeof(span)); memcpy(T, P.types, P.ntypes * sizeof(span)); nT = P.ntypes;
  replaced = calloc(P.nfuncs, sizeof(buf)); fwd = calloc(P.nfuncs, sizeof *fwd);
  int do_inline = 1, a0 = 3;
  for (; a0 < argc && argv[a0][0] == '-'; a0++) {
    if (!strcmp(argv[a0], "--no-inline")) do_inline = 0;
    else if (!strcmp(argv[a0], "--no-intrinsics")) intrinsics_on = 0;
    else { fprintf(stderr, "ejt-link: unknown option %s\n", argv[a0]); return 2; }
  }
  int linked = 0, refused = 0;
  for (int i = a0; i < argc; i++) {
    char *eq = strchr(argv[i], '='); if (!eq) { fprintf(stderr, "ejt-link: bad unit %s\n", argv[i]); return 2; }
    *eq = 0; uint32_t N = (uint32_t) strtoul(argv[i], 0, 10);
    if (N >= P.nfimports && N < P.nfimports + P.nfuncs && replaced[N - P.nfimports].n) { printf("func_%u refused: listed twice\n", N); refused++; continue; }
    char *at = strchr(eq + 1, '@'); uint32_t E = N;
    if (at) { *at = 0; E = (uint32_t) strtoul(at + 1, 0, 10); } /* negative control: link func_E's unit as func_N */
    if (link_unit(N, eq + 1, E)) { printf("func_%u refused: %s\n", N, why_unit); refused++; }
    else { printf("func_%u linked\n", N); linked++; }
  }
  if (do_inline) {
    if (inline_pass()) { fprintf(stderr, "ejt-link: inline: %s\n", fail_why); return 70; }
    /* the program's func_N takes the unit's (inlined) func_N body itself: same type, one call fewer */
    for (uint32_t i = 0; i < P.nfuncs; i++) if (replaced[i].n) replaced[i] = newbody[fwd[i] - P.nfimports - P.nfuncs];
    printf("ejt-link: %d OpcodeImpl calls as their opcode, %d atomic alignment checks dropped\n", intrinsic_calls, aligned_dropped);
    printf("ejt-link: inlined %d calls of tiny helpers (%d rounds, callee code <= %d B)\n", inlined_calls, INLINE_ROUNDS, INLINE_MAX);
  }
  buf out = {0}; put(&out, "\0asm\1\0\0\0", 8);
  for (int s = 0; s < P.nsec; s++) {
    section *sec = &P.sec[s];
    if (sec->id == 1) {
      buf pl = {0}; for (uint32_t i = 0; i < nT; i++) put(&pl, T[i].p, T[i].n);
      buf v = {0}; putvec(&v, &pl, nT); section_out(&out, 1, &v);
    } else if (sec->id == 3) {
      buf pl = {0}; for (uint32_t i = 0; i < P.nfuncs; i++) putu(&pl, P.ftype[i]);
      for (uint32_t i = 0; i < nnew; i++) putu(&pl, newftype[i]);
      buf v = {0}; putvec(&v, &pl, P.nfuncs + nnew); section_out(&out, 3, &v);
    } else if (sec->id == 10) {
      buf pl = {0};
      for (uint32_t i = 0; i < P.nfuncs; i++) {
        if (replaced[i].n) { putu(&pl, replaced[i].n); put(&pl, replaced[i].p, replaced[i].n); }
        else { putu(&pl, P.bodies[i].n); put(&pl, P.bodies[i].p, P.bodies[i].n); }
      }
      for (uint32_t i = 0; i < nnew; i++) { putu(&pl, newbody[i].n); put(&pl, newbody[i].p, newbody[i].n); }
      buf v = {0}; putvec(&v, &pl, P.nfuncs + nnew); section_out(&out, 10, &v);
    } else { put1(&out, sec->id); putu(&out, sec->n); put(&out, sec->p, sec->n); }
  }
  FILE *f = fopen(argv[2], "wb");
  if (!f || fwrite(out.p, 1, out.n, f) != out.n || fclose(f)) { fprintf(stderr, "ejt-link: cannot write %s\n", argv[2]); return 73; }
  printf("ejt-link: %d linked, %d refused, %u functions appended, %u types (%u new), %zu -> %zu B\n",
         linked, refused, nnew, nT, nT - P.ntypes, n, out.n);
  return 0;
}
