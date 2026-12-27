/*
 * vs-unit — `vs -e '(defn f …) … (f 1)'` answered by compiling the DEFINITIONS alone, each once.
 *
 *   vs-unit pack <root> <out dir> [<library stream>]          the evaluator as units, for the engine pack
 *   vs-unit check <unit.wasm>…                                what `pack` holds each of its units to
 *   vs-unit image <root> <pack dir> <state dir> <vs-aot>      the standing image, on this machine
 *   vs-unit line <root> <state dir> <vs-aot> <def>…           a line's definitions, then VS_E_REST in the evaluator
 *   vs-unit compiler <image> <builder.so> [--dir h::g]… -- <arg>…   the builder's own command line, from the image
 *
 * THE COST THIS REMOVES (MEASURED 2026-12-25, linux-x86_64, 4 cores, a fresh cache, `(defn fib …) (fib 25)`): 296 s. A
 * line's definitions were compiled as a program — the core, the evaluator's libraries and the definition linked into one
 * 20 MB module, all of it through ModC and 1,090 C files, and clang fetched and compiled twice before the first of them.
 *
 * THE BUILDER IS ALREADY HERE. The pack holds valuescript.wasm, the whole language, as a native object. So nothing of it is
 * linked again: a definition is a UNIT, one small module that calls the builder's functions where they stand.
 *   1. compile   `compile pair` over the definition (and the earlier definitions of its line that it names, for their
 *                shapes; only its own forms are emitted): the records the front's own compile writes, by the same compiler.
 *   2. link      `pairlink … program delta <base>`: the kernel's own link of new records against the standing builder. The
 *                delta holds absolute numbers (interned names, table slots); linked twice, at two bases, the constants that
 *                moved are exactly the relocations. Each becomes an imported global, so the unit loads at any address.
 *   3. object    `vs-aot --build`: the module compiler and one C file through clang.wasm, under a second.
 * A unit is keyed by the definition's own text, the units it was compiled against, and the engine (CLAUDE.md, "Compiled code
 * is keyed by definition, never by expression"): what the rest of the line says is in no key, and another line with the same
 * definition compiles nothing.
 *
 * THE EVALUATOR IS A UNIT TOO: vs.repl.session and what it requires, compiled once when the pack is made. `image` boots the
 * builder as a program does, runs that unit's top level, and writes the memory and globals to <state dir>/eval.img; a run maps
 * it copy-on-write (vs-load --image's way), loads the line's units, runs them in the line's order, and has the evaluator read
 * the rest. A run therefore starts from the same state every time and shares nothing with another.
 *
 * THE USER WAITS FOR THAT COMPILE AND NOTHING ELSE, in the foreground, and what runs is native (operator, 2026-12-10: "I no longer
 * want to see a temporary period where things are interpreted and slow"). The C compiler is clang.wasm, precompiled where the
 * pack was made and fetched by the install (cc-wasm-boot.c THE KIT). A machine that has no usable copy yet waits
 * for one once, here, told so in one line.
 *
 * NOT HANDLED HERE is an exit of 75 with why (not_here): the launcher takes its older route, a program of the whole line. A
 * definition this compiler refuses is such a case: the older route reports it. What the evaluator itself says of the rest — a name,
 * a class or a method it has not got, a refusal, the line's own end — it says as the packed evaluator does (src/vs/repl/line.vs
 * mark!), and the launcher judges it by the same rule (vs.c line_verdict): another route only while nothing had left this process.
 */
#define _GNU_SOURCE
#define VSRT_NO_MAIN
static void line_fault(void);
#define VS_FAULT() line_fault()
#include "vs-load.c"
__attribute__((visibility("default"), noreturn)) void vs_trap(vs_inst *I, const char *what);
#include "sha256.h"
#include <limits.h>
#include <spawn.h>
#include <sys/file.h>
#include <sys/wait.h>
#ifdef __APPLE__
  #include <mach-o/dyld.h>
#endif
extern char **environ;

enum { NOT_HERE = 75 };   /* not taken */
/* the engine's own refusal, nothing of a line having run. A line's launcher is told why, behind the byte 1 (vs.c unit_answer), for
 * what it says when the line goes to a compile of minutes */
static int OF_A_LINE;
__attribute__((noreturn, format(printf, 1, 2))) static void not_here(const char *f, ...) {
  if (OF_A_LINE || getenv("VS_UNIT_SAY")) {
    char b[400];
    va_list a;
    va_start(a, f);
    vsnprintf(b, sizeof b, f, a);
    va_end(a);
    fprintf(stderr, OF_A_LINE ? "\001vs-another %s\n" : "vs-unit: %s\n", b);
  }
  _exit(NOT_HERE);
}
static double t_zero;
static void tick(const char *what) { if (getenv("VS_UNIT_TIMES")) fprintf(stderr, "vs-unit: %8.1f ms  %s\n", now_ms() - t_zero, what); }

/* ---- bytes ---- */
typedef struct { uint8_t *b; size_t n, cap; } buf;
typedef struct { const uint8_t *b; size_t n; } span_t;
static void *need(void *p) { if (!p) not_here("out of memory"); return p; }
static void put(buf *o, const void *p, size_t n) {
  if (o->n + n > o->cap) {
    while (o->cap < o->n + n) o->cap = o->cap ? o->cap * 2 : 4096;
    o->b = need(realloc(o->b, o->cap));
  }
  if (n) memcpy(o->b + o->n, p, n);
  o->n += n;
}
static void put1(buf *o, uint8_t c) { put(o, &c, 1); }
static void putu(buf *o, uint32_t v) { do { put1(o, (uint8_t) ((v & 127) | (v > 127 ? 128 : 0))); v >>= 7; } while (v); }
static void puts32(buf *o, int32_t v) {
  for (;;) {
    uint8_t x = (uint8_t) (v & 127);
    v >>= 7;
    if ((v == 0 && !(x & 64)) || (v == -1 && (x & 64))) { put1(o, x); return; }
    put1(o, x | 128);
  }
}
static void putn(buf *o, const void *p, size_t n) { putu(o, (uint32_t) n); put(o, p, n); }
static void putstr(buf *o, const char *s) { putn(o, s, strlen(s)); }
static uint32_t getu(const uint8_t *b, size_t n, size_t *p) {
  uint32_t r = 0;
  for (int s = 0;; s += 7) {
    if (*p >= n || s > 28) not_here("a malformed module or record");
    uint8_t x = b[(*p)++];
    r |= (uint32_t) (x & 127) << s;
    if (!(x & 128)) return r;
  }
}
static int32_t gets32(const uint8_t *b, size_t n, size_t *p) {
  uint32_t r = 0;
  int s = 0;
  for (;;) {
    if (*p >= n || s > 28) not_here("a malformed module or record");
    uint8_t x = b[(*p)++];
    r |= (uint32_t) (x & 127) << s;
    s += 7;
    if (!(x & 128)) { if ((x & 64) && s < 32) r |= ~0u << s; return (int32_t) r; }
  }
}
static span_t get_span(const uint8_t *b, size_t n, size_t *p) {
  uint32_t l = getu(b, n, p);
  if (l > n - *p) not_here("a malformed module or record");
  span_t s = {b + *p, l};
  *p += l;
  return s;
}
static span_t read_whole(const char *path) {
  FILE *f = fopen(path, "rb");
  buf o = {0};
  char k[65536];
  size_t n;
  if (!f) return (span_t) {0, 0};
  while ((n = fread(k, 1, sizeof k, f)) > 0) put(&o, k, n);
  fclose(f);
  put1(&o, 0);
  return (span_t) {o.b, o.n - 1};
}
static int write_whole(const char *path, const void *b, size_t n) {   /* whole or not at all: a reader never sees half */
  char tmp[PATH_MAX + 40];
  snprintf(tmp, sizeof tmp, "%s.%ld.part", path, (long) getpid());
  FILE *f = fopen(tmp, "wb");
  if (!f) return 0;
  int ok = fwrite(b, 1, n, f) == n;
  ok = fclose(f) == 0 && ok;
  if (!ok || rename(tmp, path) != 0) { unlink(tmp); return 0; }
  return 1;
}
static void make_dirs(const char *d) {
  char p[PATH_MAX];
  snprintf(p, sizeof p, "%s", d);
  for (char *q = p + 1; *q; q++) if (*q == '/') { *q = 0; mkdir(p, 0777); *q = '/'; }
  mkdir(p, 0777);
}
static int is_there(const char *p) { struct stat st; return stat(p, &st) == 0; }
static void remove_tree(const char *d) {
  DIR *dir = opendir(d);
  struct dirent *e;
  if (dir) {
    while ((e = readdir(dir))) {
      char p[PATH_MAX];
      struct stat st;
      if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
      snprintf(p, sizeof p, "%s/%s", d, e->d_name);
      if (lstat(p, &st) == 0 && S_ISDIR(st.st_mode)) remove_tree(p); else unlink(p);
    }
    closedir(dir);
  }
  rmdir(d);
}

/* ---- the wasm this reads: MVP code with exceptions, bulk memory and atomics (what ModC takes) ---- */
static size_t past_leb(const uint8_t *b, size_t n, size_t p) {
  while (p < n && (b[p] & 128)) p++;
  if (p >= n) not_here("a malformed module");
  return p + 1;
}
static size_t past_op(const uint8_t *b, size_t n, size_t p) {
  uint8_t op = b[p];
  size_t q = p + 1;
  uint32_t k, f;
  if (op == 0x02 || op == 0x03 || op == 0x04 || op == 0x06) return past_leb(b, n, q);
  if (op == 0x1f) {   /* try_table: the block type, then its catches */
    q = past_leb(b, n, q);
    for (k = getu(b, n, &q); k; k--) {
      if (q >= n) not_here("a malformed module");
      uint8_t c = b[q++];
      if (c <= 1) q = past_leb(b, n, q);
      q = past_leb(b, n, q);
    }
    return q;
  }
  if (op == 0x0c || op == 0x0d || op == 0x10 || op == 0x12 || op == 0x14 || op == 0x15 || (op >= 0x20 && op <= 0x26) || op == 0x41 ||
      op == 0x42 || op == 0xd0 || op == 0xd2 || op == 0x08 || op == 0x09 || op == 0x18 || op == 0x3f || op == 0x40)
    return past_leb(b, n, q);
  if (op == 0x11 || op == 0x13) return past_leb(b, n, past_leb(b, n, q));
  if (op >= 0x28 && op <= 0x3e) {
    f = getu(b, n, &q);
    if (f & 64) q = past_leb(b, n, q);
    return past_leb(b, n, q);
  }
  if (op == 0x43) return q + 4;
  if (op == 0x44) return q + 8;
  if (op == 0x0e) { for (k = getu(b, n, &q) + 1; k; k--) q = past_leb(b, n, q); return q; }
  if (op == 0x1c) { for (k = getu(b, n, &q); k; k--) q = past_leb(b, n, q); return q; }
  if (op == 0xfc) {
    k = getu(b, n, &q);
    if (k <= 7) return q;
    if (k == 8 || k == 10 || k == 12 || k == 14) return past_leb(b, n, past_leb(b, n, q));
    return past_leb(b, n, q);
  }
  if (op == 0xfe) {
    k = getu(b, n, &q);
    return k == 3 ? q + 1 : past_leb(b, n, past_leb(b, n, q));
  }
  if (op == 0xfb || op == 0xfd) not_here("an instruction this does not read (0x%02x)", op);
  return q;
}
enum { MAXSEC = 16 };
typedef struct { int n; int id[MAXSEC]; span_t s[MAXSEC]; } wmod;
static wmod sections(span_t w) {
  wmod m = {0};
  size_t p = 8;
  if (w.n < 8 || memcmp(w.b, "\0asm\1\0\0\0", 8)) not_here("not a wasm module");
  while (p < w.n) {
    if (m.n == MAXSEC) not_here("a module of more than %d sections", MAXSEC);
    m.id[m.n] = w.b[p++];
    m.s[m.n++] = get_span(w.b, w.n, &p);
  }
  return m;
}
static span_t section(const wmod *m, int id) {
  for (int k = 0; k < m->n; k++) if (m->id[k] == id) return m->s[k];
  return (span_t) {0, 0};
}
/* the code section with each i32.const `f` answers for replaced: f(ctx, value, out) writes the instruction and answers 1, or 0 */
typedef int (*const_fn)(void *ctx, int32_t v, buf *out);
static void rewrite_code(span_t c, const_fn f, void *ctx, buf *out) {
  size_t o = 0;
  buf nb = {0};
  uint32_t n = getu(c.b, c.n, &o);
  if (out) putu(out, n);
  while (n--) {
    span_t b = get_span(c.b, c.n, &o);
    size_t p = 0, cut = 0;
    nb.n = 0;
    for (uint32_t k = getu(b.b, b.n, &p); k; k--) p = past_leb(b.b, b.n, p) + 1;
    while (p < b.n) {
      size_t q = past_op(b.b, b.n, p);
      if (b.b[p] == 0x41) {
        size_t at = p + 1, was = nb.n;
        int32_t v = gets32(b.b, b.n, &at);
        put(&nb, b.b + cut, p - cut);
        if (f(ctx, v, &nb)) cut = q; else nb.n = was;
      }
      p = q;
    }
    put(&nb, b.b + cut, b.n - cut);
    if (out) putn(out, nb.b, nb.n);
  }
  free(nb.b);
}

/* ---- names: a byte string to a number, open addressing ---- */
typedef struct { span_t k; int32_t v; } ent;
typedef struct { ent *e; uint32_t cap, n; } map;
static uint32_t hash_of(span_t k) { uint32_t h = 2166136261u; for (size_t i = 0; i < k.n; i++) h = (h ^ k.b[i]) * 16777619u; return h; }
static ent *map_at(map *m, span_t k) {
  if (!m->cap) return 0;
  for (uint32_t h = hash_of(k) & (m->cap - 1);; h = (h + 1) & (m->cap - 1)) {
    ent *e = &m->e[h];
    if (!e->k.b || (e->k.n == k.n && !memcmp(e->k.b, k.b, k.n))) return e;
  }
}
static ent *map_get(map *m, span_t k) { ent *e = map_at(m, k); return e && e->k.b ? e : 0; }
static ent *map_put(map *m, span_t k, int32_t v) {   /* the entry, new with v or as it was */
  if (2 * (m->n + 1) > m->cap) {
    map o = *m;
    m->cap = o.cap ? o.cap * 2 : 1024;
    m->n = 0;
    m->e = need(calloc(m->cap, sizeof *m->e));
    for (uint32_t i = 0; i < o.cap; i++) if (o.e[i].k.b) { *map_at(m, o.e[i].k) = o.e[i]; m->n++; }
    free(o.e);
  }
  ent *e = map_at(m, k);
  if (!e->k.b) {
    uint8_t *c = need(malloc(k.n + 1));
    memcpy(c, k.b, k.n);
    c[k.n] = 0;
    *e = (ent) {{c, k.n}, v};
    m->n++;
  }
  return e;
}
static span_t sp(const char *s) { return (span_t) {(const uint8_t *) s, strlen(s)}; }

/* ---- PROCESSES: this program again as the compiler, and vs-aot ---- */
static char SELF[PATH_MAX];
static void find_self(void) {
#ifdef __APPLE__
  char q[PATH_MAX];
  uint32_t n = sizeof q;
  if (_NSGetExecutablePath(q, &n) != 0 || !realpath(q, SELF)) not_here("where this program is");
#else
  ssize_t r = readlink("/proc/self/exe", SELF, sizeof SELF - 1);
  if (r <= 0) not_here("where this program is");
  SELF[r] = 0;
#endif
}
/* argv started with its stdout in `out` and its stderr in `err` (0: /dev/null) */
static pid_t start(char *const argv[], const char *out, const char *err) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 1, out ? out : "/dev/null", O_WRONLY | O_CREAT | O_TRUNC, 0644);
  posix_spawn_file_actions_addopen(&fa, 2, err ? err : "/dev/null", O_WRONLY | O_CREAT | O_TRUNC, 0644);
  int r = posix_spawn(&pid, argv[0], &fa, 0, argv, environ);
  posix_spawn_file_actions_destroy(&fa);
  if (r != 0) not_here("%s: %s", argv[0], strerror(r));
  return pid;
}
static int finish(pid_t pid) {
  int st;
  while (waitpid(pid, &st, 0) < 0) if (errno != EINTR) return 127;
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}
/* vs-aot <verb> <wasm>: the path it prints, or 0 */
static int aot_path(const char *aot, const char *verb, const char *wasm, const char *log, char *out, size_t n) {
  char f[PATH_MAX + 48];
  snprintf(f, sizeof f, "%s.%ld.%s", wasm, (long) getpid(), verb + 2);
  char *av[] = {(char *) aot, (char *) verb, (char *) wasm, 0};
  int rc = finish(start(av, f, log));
  span_t s = read_whole(f);
  unlink(f);
  size_t e = s.n;
  while (e && s.b[e - 1] == '\n') e--;
  size_t b = e;
  while (b && s.b[b - 1] != '\n') b--;
  if (rc != 0 || e == b || e - b >= n) return 0;
  memcpy(out, s.b + b, e - b);
  out[e - b] = 0;
  return is_there(out);
}

/* ---- RECORDS TO A UNIT ----
 * The numbers a link leaves in a delta that are this process's and not the unit's: an interned name's address (LEAF + 8k, k
 * its place in the unit's own list), an earlier definition's table slot (INST + j), the delta's own table slots (from its
 * base) and a value row's slot (the base / 4). Between the two links the first moves by LEAF_D, the second by INST_D, the
 * third by the bases' difference D, the fourth by D/4: four different steps, so a constant's step says what it is. */
enum { LEAF = 0x40000000, INST = 0x58000000, LEAF_D = 0x08000000, INST_D = 0x01000000, BASE = 32000 };
typedef struct { const char *dir; uint32_t from, to; } records;   /* a `compile pair`'s directory, its forms [from, to) */
typedef struct { span_t name; uint32_t arity; } installed;
typedef struct { uint32_t at; int32_t v; } amap;
typedef struct { const amap *a; size_t n; int32_t d; } actx;
static int const_leaf(void *c, int32_t v, buf *out) {
  const actx *x = c;
  for (size_t k = 0; k < x->n; k++)
    if (x->a[k].at == (uint32_t) v) { put1(out, 0x41); puts32(out, x->a[k].v + x->d); return 1; }
  return 0;
}
typedef struct {
  map leaves;            /* a name's bytes -> its number */
  span_t *leaf;          /* number -> bytes */
  uint32_t nleaf;
  span_t *def;           /* the definitions with a slot, in the stream's order */
  uint32_t ndef;
  installed *inst;
  uint32_t ninst;
} unit_plan;

/* the stream and its modules in <out>/a and <out>/b, for the two links; `known` answers which of the names a record holds
 * are definitions that stand already (each of their arities is installed) */
static void write_streams(const char *out, const records *rs, int nrs, map *known, unit_plan *u) {
  buf rec = {0}, clos = {0}, sec = {0}, w = {0};
  typedef struct { size_t at; int32_t v, d; } fix;   /* a varint of the stream that differs between the links */
  fix *fx = 0;
  size_t nfx = 0, cfx = 0;
  uint32_t mk = 0, nclos = 0;
  map own = {0};
  char p[PATH_MAX];
  for (int v = 0; v < 2; v++) { snprintf(p, sizeof p, "%s/%c", out, 'a' + v); make_dirs(p); }
#define FIX(val, dd) do { if (nfx == cfx) { cfx = cfx ? cfx * 2 : 256; fx = need(realloc(fx, cfx * sizeof *fx)); } \
    fx[nfx++] = (fix) {rec.n, (val), (dd)}; } while (0)
  for (int pass = 0; pass < 2; pass++)   /* the names a unit defines first: a closure row is kept only for them */
    for (int r = 0; r < nrs; r++) {
      snprintf(p, sizeof p, "%s/p.rec", rs[r].dir);
      span_t s = read_whole(p);
      if (!s.b) not_here("no %s", p);
      size_t o = 0;
      uint32_t k = 0;
      while (o < s.n) {
        uint32_t tag = getu(s.b, s.n, &o);
        if (tag == 0) continue;
        if (tag == 2) {   /* closures: name, arity, captures */
          for (uint32_t c = getu(s.b, s.n, &o); c; c--) {
            span_t nm = get_span(s.b, s.n, &o);
            uint32_t ar = getu(s.b, s.n, &o), cap = getu(s.b, s.n, &o);
            if (pass && map_get(&own, nm)) { putn(&clos, nm.b, nm.n); putu(&clos, ar); putu(&clos, cap); nclos++; }
          }
          continue;
        }
        if (tag != 1) not_here("a record stream entry of kind %u", tag);
        uint32_t form = getu(s.b, s.n, &o), kind = getu(s.b, s.n, &o);
        span_t nm = get_span(s.b, s.n, &o);
        uint32_t nl = getu(s.b, s.n, &o);
        amap *am = need(calloc(nl + 1, sizeof *am));
        size_t lo = o;
        int names_self = nm.n == 0;   /* the record's list of names holds the definition's own */
        for (uint32_t i = 0; i < nl; i++) {
          getu(s.b, s.n, &o);
          span_t t = get_span(s.b, s.n, &o);
          names_self |= t.n == nm.n && !memcmp(t.b, nm.b, nm.n);
        }
        uint32_t ml = getu(s.b, s.n, &o), m = k++;
        if (form < rs[r].from || form >= rs[r].to) { free(am); continue; }
        if (!pass) { map_put(&own, nm, 0); free(am); continue; }
        putu(&rec, 5); putu(&rec, mk); putu(&rec, 1); putu(&rec, form); putu(&rec, kind); putn(&rec, nm.b, nm.n);
        /* THE DEFINITION'S OWN NAME IS ON ITS LIST. A value definition's store is `name, value, leg:def.set` at the top level,
         * and the link writes a name that is on no list as an address of the linking process: no other process holds it there.
         * MEASURED (2026-12-25): java.nio.file's constants, which nothing names, 145 such addresses in the evaluator's top
         * level, the image step "out of bounds memory access" */
        putu(&rec, nl + !names_self);
        for (uint32_t i = 0; i < nl + !names_self; i++) {
          span_t t = nm;
          if (i < nl) { am[i].at = getu(s.b, s.n, &lo); t = get_span(s.b, s.n, &lo); }
          ent *e = map_put(&u->leaves, t, (int32_t) u->nleaf);
          if (e->v == (int32_t) u->nleaf) {
            u->leaf = need(realloc(u->leaf, (u->nleaf + 1) * sizeof *u->leaf));
            u->leaf[u->nleaf++] = e->k;
          }
          am[i].v = LEAF + 8 * e->v;
          FIX(am[i].v, LEAF_D);
          putn(&rec, t.b, t.n);
        }
        snprintf(p, sizeof p, "%s/m%u.wasm", rs[r].dir, m);
        span_t wm = read_whole(p);
        if (!wm.b || wm.n != ml) not_here("%s is not the record's module", p);
        wmod sm = sections(wm);
        for (int v = 0; v < 2; v++) {
          actx x = {am, nl, v ? LEAF_D : 0};
          w.n = 0;
          put(&w, "\0asm\1\0\0\0", 8);
          for (int i = 0; i < sm.n; i++) {
            put1(&w, (uint8_t) sm.id[i]);
            if (sm.id[i] == 10) { sec.n = 0; rewrite_code(sm.s[i], const_leaf, &x, &sec); putn(&w, sec.b, sec.n); }
            else putn(&w, sm.s[i].b, sm.s[i].n);
          }
          snprintf(p, sizeof p, "%s/%c/m%u.wasm", out, 'a' + v, mk);
          if (!write_whole(p, w.b, w.n)) not_here("cannot write %s", p);
        }
        putu(&rec, (uint32_t) w.n);   /* the same length in both: LEAF and LEAF + LEAF_D are five bytes each */
        mk++;
        if (kind == 1 || kind == 3 || kind == 4 || kind == 5) {
          u->def = need(realloc(u->def, (u->ndef + 1) * sizeof *u->def));
          u->def[u->ndef++] = map_get(&own, nm)->k;
        }
        free((void *) wm.b);
        free(am);
      }
      free((void *) s.b);
    }
  putu(&rec, 2);
  putu(&rec, nclos);
  put(&rec, clos.b, clos.n);
  /* THE NAMES THAT STAND ALREADY: `d.<hex of the name>/<arity>` in `known` */
  for (uint32_t i = 0; known && i < u->nleaf; i++) {
    if (u->leaf[i].n == 0 || u->leaf[i].n > 400 || map_get(&own, u->leaf[i])) continue;
    char q[1024];
    size_t a = (size_t) sprintf(q, "d.");
    for (size_t c = 0; c < u->leaf[i].n; c++) a += (size_t) sprintf(q + a, "%02x", u->leaf[i].b[c]);
    for (uint32_t ar = 0; ar < 32; ar++) {
      sprintf(q + a, "/%u", ar);
      if (!map_get(known, sp(q))) continue;
      u->inst = need(realloc(u->inst, (u->ninst + 1) * sizeof *u->inst));
      u->inst[u->ninst++] = (installed) {u->leaf[i], ar};
    }
  }
  if (u->ninst) {
    putu(&rec, 3);
    putu(&rec, u->ninst);
    for (uint32_t j = 0; j < u->ninst; j++) {
      putn(&rec, u->inst[j].name.b, u->inst[j].name.n);
      putu(&rec, u->inst[j].arity);
      FIX(INST + (int32_t) j, INST_D);
    }
  }
  putu(&rec, 0);
  for (int v = 0; v < 2; v++) {
    size_t at = 0;
    w.n = 0;
    for (size_t i = 0; i < nfx; i++) {
      put(&w, rec.b + at, fx[i].at - at);
      putu(&w, (uint32_t) (fx[i].v + (v ? fx[i].d : 0)));
      at = fx[i].at;
    }
    put(&w, rec.b + at, rec.n - at);
    snprintf(p, sizeof p, "%s/%c/u.rec", out, 'a' + v);
    if (!write_whole(p, w.b, w.n)) not_here("cannot write %s", p);
  }
#undef FIX
  free(rec.b); free(clos.b); free(sec.b); free(w.b); free(fx);
}

typedef struct { int32_t *v; size_t n, cap; } ints;
static int const_note(void *c, int32_t v, buf *out) {
  ints *x = c;
  (void) out;
  if (x->n == x->cap) { x->cap = x->cap ? x->cap * 2 : 4096; x->v = need(realloc(x->v, x->cap * sizeof *x->v)); }
  x->v[x->n++] = v;
  return 0;
}
typedef struct {
  const unit_plan *u;
  const ints *a, *b;
  size_t at;
  int32_t d;             /* the two bases' difference */
  uint32_t rows, first;  /* the delta's value rows; the first new global's index */
  map globals;           /* an import's name -> its place among the new */
  buf imports;
} relo;
static uint32_t new_global(relo *r, const char *name) {
  uint32_t before = r->globals.n;
  ent *e = map_put(&r->globals, sp(name), (int32_t) before);
  if (r->globals.n != before) {   /* x.<name>, an i32 constant */
    put1(&r->imports, 1); put1(&r->imports, 'x'); putstr(&r->imports, name);
    put1(&r->imports, 3); put1(&r->imports, 0x7f); put1(&r->imports, 0);
  }
  return r->first + (uint32_t) e->v;
}
static void hex_name(char *q, char c, span_t t) {
  size_t a = (size_t) sprintf(q, "%c.", c);
  for (size_t i = 0; i < t.n; i++) a += (size_t) sprintf(q + a, "%02x", t.b[i]);
}
static uint32_t *DEF_ARITY;   /* per definition, from the function its slot holds */
static uint32_t slot_global(relo *r, uint32_t slot) {
  char small[64], *q = small;
  uint32_t k = slot - 4 * r->rows, g;
  if (slot >= 4 * r->rows && k < r->u->ndef) {
    q = need(malloc(2 * r->u->def[k].n + 24));
    hex_name(q, 'd', r->u->def[k]);
    sprintf(q + strlen(q), "/%u", DEF_ARITY[k]);
  } else sprintf(small, "s.%u", slot);
  g = new_global(r, q);
  if (q != small) free(q);
  return g;
}
static int const_relo(void *c, int32_t v, buf *out) {
  relo *r = c;
  int32_t a = r->a->v[r->at], b = r->b->v[r->at];
  char *q;
  r->at++;
  if (a != v) not_here("the two links differ in shape");
  if (a == b) return 0;
  uint32_t g;
  if (b - a == LEAF_D && a >= LEAF && (uint32_t) (a - LEAF) / 8 < r->u->nleaf && (a - LEAF) % 8 == 0) {
    span_t t = r->u->leaf[(a - LEAF) / 8];
    q = need(malloc(2 * t.n + 4));
    hex_name(q, 'l', t);
    g = new_global(r, q);
    free(q);
  } else if (b - a == INST_D && a >= INST && (uint32_t) (a - INST) < r->u->ninst) {
    installed *t = &r->u->inst[a - INST];
    q = need(malloc(2 * t->name.n + 24));
    hex_name(q, 'd', t->name);
    sprintf(q + strlen(q), "/%u", t->arity);
    g = new_global(r, q);
    free(q);
  } else if (b - a == r->d && a >= BASE) g = slot_global(r, (uint32_t) (a - BASE));
  else if (b - a == r->d / 4 && a >= BASE / 4) {
    char s[32];
    sprintf(s, "r.%d", a - BASE / 4);
    g = new_global(r, s);
  } else not_here("a number the links moved that this cannot name (%d to %d)", a, b);
  put1(out, 0x23);
  putu(out, g);
  return 1;
}
typedef struct { int32_t at; uint32_t n, fns; } seg;   /* fns: where its function indices start in `pool` */
static uint32_t elements(span_t s, seg **sg, uint32_t **pool) {
  size_t o = 0;
  uint32_t n = s.n ? getu(s.b, s.n, &o) : 0, np = 0;
  *sg = need(calloc(n + 1, sizeof **sg));
  *pool = 0;
  for (uint32_t i = 0; i < n; i++) {
    if (getu(s.b, s.n, &o) != 0 || s.b[o++] != 0x41) not_here("an element segment this does not read");
    (*sg)[i].at = gets32(s.b, s.n, &o);
    if (s.b[o++] != 0x0b) not_here("an element segment this does not read");
    uint32_t c = getu(s.b, s.n, &o);
    (*sg)[i].n = c;
    (*sg)[i].fns = np;
    *pool = need(realloc(*pool, (np + c + 1) * sizeof **pool));
    while (c--) (*pool)[np++] = getu(s.b, s.n, &o);
  }
  return n;
}
/* the two deltas <out>/{a,b}/u.wasm -> the unit, relocatable, written to `to` */
static void write_unit(const char *out, const unit_plan *u, int32_t base_b, uint32_t rows, const char *to) {
  char p[PATH_MAX];
  span_t wa, wb;
  snprintf(p, sizeof p, "%s/a/u.wasm", out);
  wa = read_whole(p);
  snprintf(p, sizeof p, "%s/b/u.wasm", out);
  wb = read_whole(p);
  if (!wa.b || !wb.b) not_here("the link wrote no module");
  wmod A = sections(wa), B = sections(wb);
  if (section(&A, 6).b || section(&A, 11).b) not_here("a delta with globals or data of its own");
  /* the imports, their globals and functions counted */
  span_t is = section(&A, 2), ts = section(&A, 1), fs = section(&A, 3), es = section(&A, 9), ex = section(&A, 7);
  size_t o = 0;
  uint32_t nimp = getu(is.b, is.n, &o), ng = 0, nf = 0;
  size_t imp0 = o;
  for (uint32_t i = 0; i < nimp; i++) {
    get_span(is.b, is.n, &o);
    get_span(is.b, is.n, &o);
    uint8_t k = is.b[o++];
    if (k == 0) { nf++; o = past_leb(is.b, is.n, o); }
    else if (k == 1 || k == 2) {
      if (k == 1) o++;
      uint8_t fl = is.b[o];
      o = past_leb(is.b, is.n, o + 1);
      if (fl & 1) o = past_leb(is.b, is.n, o);
    } else if (k == 3) { ng++; o += 2; }
    else if (k == 4) o = past_leb(is.b, is.n, o + 1);
    else not_here("an import this does not read");
  }
  /* each defined function's parameter count */
  uint32_t nt, *tp, ndf, *ft;
  o = 0;
  nt = getu(ts.b, ts.n, &o);
  tp = need(calloc(nt + 1, sizeof *tp));
  for (uint32_t i = 0; i < nt; i++) {
    if (ts.b[o++] != 0x60) not_here("a type this does not read");
    tp[i] = getu(ts.b, ts.n, &o);
    o += tp[i];
    uint32_t r = getu(ts.b, ts.n, &o);
    o += r;
  }
  o = 0;
  ndf = getu(fs.b, fs.n, &o);
  ft = need(calloc(ndf + 1, sizeof *ft));
  for (uint32_t i = 0; i < ndf; i++) { ft[i] = getu(fs.b, fs.n, &o); if (ft[i] >= nt) not_here("a malformed module"); }
  /* the slots: 4 to a value row, then a slot a definition */
  seg *sa, *sb;
  uint32_t *pa, *pb, na = elements(es, &sa, &pa), nb = elements(section(&B, 9), &sb, &pb);
  if (na != nb) not_here("the two links differ in shape");
  DEF_ARITY = need(calloc(u->ndef + 1, sizeof *DEF_ARITY));
  uint32_t *deffn = need(calloc(u->ndef + 1, sizeof *deffn));
  for (uint32_t i = 0; i < u->ndef; i++) deffn[i] = UINT32_MAX;
  for (uint32_t i = 0; i < na; i++) {
    if (sa[i].n != sb[i].n || memcmp(pa + sa[i].fns, pb + sb[i].fns, sa[i].n * sizeof *pa) || sb[i].at - sa[i].at != base_b - BASE)
      not_here("the two links differ in shape");
    for (uint32_t k = 0; k < sa[i].n; k++) {
      uint32_t slot = (uint32_t) (sa[i].at - BASE) + k, fn = pa[sa[i].fns + k];
      if (slot < 4 * rows || slot - 4 * rows >= u->ndef) continue;
      if (fn < nf || fn - nf >= ndf) not_here("a definition's slot holds no function of the unit");
      deffn[slot - 4 * rows] = fn;
      DEF_ARITY[slot - 4 * rows] = tp[ft[fn - nf]];
    }
  }
  for (uint32_t i = 0; i < u->ndef; i++) if (deffn[i] == UINT32_MAX) not_here("a definition has no slot");
  ints ca = {0}, cb = {0};
  rewrite_code(section(&A, 10), const_note, &ca, 0);
  rewrite_code(section(&B, 10), const_note, &cb, 0);
  if (ca.n != cb.n) not_here("the two links differ in shape");
  relo r = {.u = u, .a = &ca, .b = &cb, .d = base_b - BASE, .rows = rows, .first = ng};
  buf code = {0}, el = {0}, xs = {0}, im = {0}, w = {0};
  rewrite_code(section(&A, 10), const_relo, &r, &code);
  putu(&el, na);
  for (uint32_t i = 0; i < na; i++) {
    char s[32];
    sprintf(s, "s.%d", sa[i].at - BASE);   /* a segment's place is a slot's, a definition's included */
    put1(&el, 0); put1(&el, 0x23); putu(&el, new_global(&r, s)); put1(&el, 0x0b);
    putu(&el, sa[i].n);
    for (uint32_t k = 0; k < sa[i].n; k++) putu(&el, pa[sa[i].fns + k]);
  }
  /* exports: the delta's own (`run`), and `d.<name>/<arity>` a definition */
  o = 0;
  uint32_t nx = getu(ex.b, ex.n, &o);
  putu(&xs, nx + u->ndef);
  put(&xs, ex.b + o, ex.n - o);
  for (uint32_t i = 0; i < u->ndef; i++) {
    char *q = need(malloc(2 * u->def[i].n + 24));
    hex_name(q, 'd', u->def[i]);
    sprintf(q + strlen(q), "/%u", DEF_ARITY[i]);
    putstr(&xs, q);
    put1(&xs, 0);
    putu(&xs, deffn[i]);
    free(q);
  }
  putu(&im, nimp + r.globals.n);
  put(&im, is.b + imp0, is.n - imp0);
  put(&im, r.imports.b, r.imports.n);
  put(&w, "\0asm\1\0\0\0", 8);
  for (int i = 0; i < A.n; i++) {
    buf *s = A.id[i] == 2 ? &im : A.id[i] == 10 ? &code : A.id[i] == 9 ? &el : A.id[i] == 7 ? &xs : 0;
    put1(&w, (uint8_t) A.id[i]);
    if (s) putn(&w, s->b, s->n); else putn(&w, A.s[i].b, A.s[i].n);
  }
  if (!write_whole(to, w.b, w.n)) not_here("cannot write %s", to);
  free(code.b); free(el.b); free(xs.b); free(im.b); free(w.b); free(ca.v); free(cb.v);
}

/* ---- THE STANDING BUILDER ---- */
static const module *BM;
static vs_inst *BI;
#define FN(i) func_ref(BM, BI, (uint32_t) (i))
static vs_table *btab(void) { return BI->tables[0]; }
/* the builder's functions this calls, found when the image is made: by the names its link gave them (valuescript.names), and
 * the four that its `_start` calls by reading `_start` (start_facts) */
enum { F_THREAD, F_BOOT, F_INIT, F_START, F_BEGIN, F_BUF, F_INTERN, F_TRIP, F_PRINTLN, F_VAR, F_FNFI, F_ARITY, F_REST, F_CONJ, F_LOOKUP,
       F_LOOKUP_L, F_APPLY0, F_APPLY1, F_APPLY2, F_APPLY3, F_COUNT };
static const char *const F_NAME[F_COUNT] = {
  0, 0, 0, 0, "vs.core/prog--vs--run-begin--0", "program/leg!buf", "program/leg!intern",
  "program/leg!trip", "vs.core/prog--println--1", "program/leg:redef-vax", "program/leg:fn-fi", "program/prog:vs.core/rt-arity-throw",
  "program/rest:new", "program/rest:conj", "program/prog:lookup-value", "program/prog:lookup-value/L",
  "program/leg:utility.apply-value-0", "program/leg:utility.apply-value-1", "program/leg:utility.apply-value-2",
  "program/leg:utility.apply-value-3"};
typedef struct {
  char magic[8];
  uint64_t mem;          /* the image's memory, from file offset HEAD */
  uint32_t nglobals, nnames, nstand, form;   /* form: the form number of a line's first definition, less one */
  int32_t symtab, root, next;   /* the symbol table's place in the memory, the root cell a session keeps it in; the first free slot */
  int32_t f[F_COUNT];
  uint64_t names_at, stand_at;
} head;
enum { HEAD = 65536 };
static head HD;
static map DEFS;   /* d.<hex>/<arity> -> its table slot */

/* THE SYMBOL TABLE IS LENT, NOT INSTALLED. A name looked up at run time (`(map inc xs)`: inc as a value) is found through the
 * builder's own symbol table. With the table installed for good, as a session has it, Vars are built from its rows and the
 * core's own (clojure.core/first, conj, assoc …) read as the wrong values; a program has no table at all. So the cell is set
 * for the length of a lookup and put back. */
static int32_t lookup(int32_t name) {
  int32_t *cell = (int32_t *) (BI->mem + HD.root), old = *cell;
  const vs_ref *r = FN(HD.f[F_LOOKUP_L]);
  *cell = HD.symtab;
  int32_t v = ((int32_t (*)(vs_inst *, int32_t)) r->fn)(r->inst, name);
  *cell = old;
  return v;
}
static int32_t lookup_import(vs_inst *I, int32_t name) { (void) I; return lookup(name); }
/* CALLING A NAME READ AS A VALUE: table entries 0..3 are the chains a closure of k arguments is called through (closures.vs
 * clo-invoke<k>). A function value of code 0 is a core function by name: its Var when something redefined it, else the builder's
 * function (fn-fi: its index, and in the high byte how it takes its arguments — 64 and over, the rest in a list). */
static vs_ref CHAIN[4], SERVED[4];
/* a Var may hold the core function of its own name (the evaluator gives a line such Vars: `uuid`'s value is the name uuid). Then
 * the Var's value is called through these chains again, and by its name found the Var again, without end (2026-12-26: a line
 * with a definition and `#uuid "…"` ended in "call stack exhausted"). VIA is the name whose Var is being called: met at once,
 * as the very next call of a chain, it is that case, and the builder's function is meant. */
static __thread int32_t VIA;
/* THE NAME `byte` READ AS A VALUE IS THE RUNTIME'S BYTE STRING, whatever its Var holds: a line's own `byte` is Clojure's number
 * function, under a name of its own (analyzer.vs num-arith-name), and only a library of ours says it plain, for the pieces of
 * `(apply bytes (map byte x))` (java.nio.charset.Charset), whose `bytes` the core's apply joins without asking a Var. MEASURED
 * before (2026-12-26): the evaluator's Var made them numbers, and `(defn f [] 1) (String. (byte-array [97 98]))` threw */
static int32_t BYTE, BYTE_NAME;   /* that Var, once there is one, and the name (0 while the evaluator is made) */
static int32_t call_name(int k, int32_t name, const int32_t *x, int32_t via) {
  int32_t a[5] = {0};
  int n = 0;
  const vs_ref *r = FN(HD.f[F_VAR]);
  int32_t var = name == via ? 0 : ((int32_t (*)(vs_inst *, int32_t)) r->fn)(r->inst, name);
  if (var && !BYTE && BYTE_NAME) BYTE = ((int32_t (*)(vs_inst *, int32_t)) r->fn)(r->inst, BYTE_NAME);
  if (var && var != BYTE) {
    r = FN(HD.f[F_APPLY0 + k]);
    a[n++] = var;
    for (int i = 0; i < k; i++) a[n++] = x[i];
    VIA = name;
  } else {
    int32_t *cell = (int32_t *) (BI->mem + HD.root), old = *cell;
    r = FN(HD.f[F_FNFI]);
    *cell = HD.symtab;
    int32_t fi = ((int32_t (*)(vs_inst *, int32_t, int32_t)) r->fn)(r->inst, name, k);
    *cell = old;
    if (fi < 0) { r = FN(HD.f[F_ARITY]); return ((int32_t (*)(vs_inst *, int32_t)) r->fn)(r->inst, k); }
    int fixed = (fi >> 24) - 64 - 1;
    if (fixed < -1) for (int i = 0; i < k; i++) a[n++] = x[i];
    else {
      const vs_ref *mk = FN(HD.f[F_REST]), *cj = FN(HD.f[F_CONJ]);
      for (int i = 0; i < fixed; i++) a[n++] = x[i];
      int32_t l = ((int32_t (*)(vs_inst *)) mk->fn)(mk->inst);
      for (int i = fixed < 0 ? 0 : fixed; i < k; i++) l = ((int32_t (*)(vs_inst *, int32_t, int32_t)) cj->fn)(cj->inst, l, x[i]);
      a[n++] = l;
    }
    r = FN(fi & 0xffffff);
  }
  int32_t v;
  switch (n) {
    case 0: v = ((int32_t (*)(vs_inst *)) r->fn)(r->inst); break;
    case 1: v = ((int32_t (*)(vs_inst *, int32_t)) r->fn)(r->inst, a[0]); break;
    case 2: v = ((int32_t (*)(vs_inst *, int32_t, int32_t)) r->fn)(r->inst, a[0], a[1]); break;
    case 3: v = ((int32_t (*)(vs_inst *, int32_t, int32_t, int32_t)) r->fn)(r->inst, a[0], a[1], a[2]); break;
    default: v = ((int32_t (*)(vs_inst *, int32_t, int32_t, int32_t, int32_t)) r->fn)(r->inst, a[0], a[1], a[2], a[3]);
  }
  if (var) VIA = 0;   /* its value was no function: nobody has taken it */
  return v;
}
static int32_t via(void) { int32_t v = VIA; VIA = 0; return v; }
static int32_t serve0(vs_inst *I, int32_t c, int32_t b) {
  int32_t w = via();
  (void) I;
  return c ? ((int32_t (*)(vs_inst *, int32_t, int32_t)) CHAIN[0].fn)(CHAIN[0].inst, c, b) : call_name(0, b, 0, w);
}
static int32_t serve1(vs_inst *I, int32_t c, int32_t b, int32_t x) {
  int32_t w = via();
  (void) I;
  return c ? ((int32_t (*)(vs_inst *, int32_t, int32_t, int32_t)) CHAIN[1].fn)(CHAIN[1].inst, c, b, x) : call_name(1, b, &x, w);
}
static int32_t serve2(vs_inst *I, int32_t c, int32_t b, int32_t x, int32_t y) {
  int32_t a[] = {x, y}, w = via();
  (void) I;
  return c ? ((int32_t (*)(vs_inst *, int32_t, int32_t, int32_t, int32_t)) CHAIN[2].fn)(CHAIN[2].inst, c, b, x, y) : call_name(2, b, a, w);
}
static int32_t serve3(vs_inst *I, int32_t c, int32_t b, int32_t x, int32_t y, int32_t z) {
  int32_t a[] = {x, y, z}, w = via();
  (void) I;
  return c ? ((int32_t (*)(vs_inst *, int32_t, int32_t, int32_t, int32_t, int32_t)) CHAIN[3].fn)(CHAIN[3].inst, c, b, x, y, z)
           : call_name(3, b, a, w);
}
static void serve_names(void) {
  void *f[4] = {(void *) serve0, (void *) serve1, (void *) serve2, (void *) serve3};
  for (int k = 0; k < 4; k++) {
    CHAIN[k] = *btab()->e[k];
    SERVED[k] = CHAIN[k];
    SERVED[k].fn = f[k];
    btab()->e[k] = &SERVED[k];
  }
}
static void builder_open(const char *so) {
  if (!(BM = module_open(so)) || !(BI = instantiate(BM, &MAIN_THR))) not_here("the builder's object %s does not load", so);
  BM->d->init(BI);
}
static void unit_image_map(const char *img) {   /* the header, then the memory and globals over the builder's own */
  int fd = open(img, O_RDONLY | O_CLOEXEC);
  uint32_t ng = BM->d->nglobals - BM->d->nglobals_imported;
  if (fd < 0 || pread(fd, &HD, sizeof HD, 0) != (ssize_t) sizeof HD || memcmp(HD.magic, "vsunit2", 8) || HD.nglobals != ng)
    not_here("%s is not this builder's image", img);
  if (HD.mem > BI->memory->size && vs_memory_grow(BI, (uint32_t) ((HD.mem - BI->memory->size) / 65536)) < 0)
    not_here("the image's memory does not fit");
  if (mmap(BI->mem, HD.mem, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, HEAD) != (void *) BI->mem)
    not_here("cannot map %s: %s", img, strerror(errno));
  if (pread(fd, BI->globals, ng * 8, (off_t) (HEAD + HD.mem)) != (ssize_t) (ng * 8)) not_here("%s is short", img);
  close(fd);
}

/* ---- a unit loaded beside the builder ---- */
typedef struct {
  const char *path;
  const module *m;
  vs_inst *I;
  int32_t base, slots;
  int32_t *x;            /* the values of its `x` imports, in their order */
  uint32_t nx;
  int have;              /* x is known (a standing unit's, from the image) */
} unit;
static int32_t NEXT;      /* the table's first free slot */
static int32_t intern_hex(const char *hex) {
  size_t n = strlen(hex) / 2;
  const vs_ref *b = FN(HD.f[F_BUF]), *in = FN(HD.f[F_INTERN]);
  int32_t at = ((int32_t (*)(vs_inst *, int32_t)) b->fn)(b->inst, (int32_t) n);
  for (size_t i = 0; i < n; i++) {
    int h = hex[2 * i], l = hex[2 * i + 1];
    BI->mem[(uint32_t) at + i] = (uint8_t) (((h <= '9' ? h - '0' : h - 'a' + 10) << 4) | (l <= '9' ? l - '0' : l - 'a' + 10));
  }
  return ((int32_t (*)(vs_inst *, int32_t, int32_t)) in->fn)(in->inst, at, (int32_t) n);
}
static int bind_unit(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t k, char **why) {
  unit *u = ctx;
  const char *n = im->name;
  (void) m;
  if (!strcmp(im->module, "c")) {
    uint32_t i = (uint32_t) strtoul(n + 1, 0, 10);
    if (im->kind == VSMOD_MEMORY) { I->memories[k] = BI->memory; if (k == 0) I->memory = BI->memory; return 1; }
    if (im->kind == VSMOD_TABLE) { I->tables[k] = btab(); return 1; }
    if (im->kind == VSMOD_TAG && n[0] == 't') { I->tags[k] = BI->tags[i]; return 1; }
    if (im->kind == VSMOD_FUNC && n[0] == 'f' && i < BM->d->nfuncs) {
      const vs_ref *r = FN(i);
      if (r->sig == vs_sigcode(im->sig)) {
        I->fimp[k] = *r;
        if ((int32_t) i == HD.f[F_LOOKUP] || (int32_t) i == HD.f[F_LOOKUP_L]) I->fimp[k].fn = (void *) lookup_import;
        return 1;
      }
    }
    if (im->kind == VSMOD_GLOBAL && n[0] == 'g' && i < BM->d->nglobals) {
      I->gimp[k] = i < BM->d->nglobals_imported ? BI->gimp[i] : BI->globals + (i - BM->d->nglobals_imported);
      return 1;
    }
  } else if (!strcmp(im->module, "x") && im->kind == VSMOD_GLOBAL) {
    int32_t v = 0;
    ent *e;
    if (u->have) v = u->x[u->nx];
    else {
      if (n[0] == 'l') v = intern_hex(n + 2);
      else if (n[0] == 's') v = u->base + atoi(n + 2);
      else if (n[0] == 'r') v = u->base / 4 + atoi(n + 2);
      else if ((e = map_get(&DEFS, sp(n)))) v = e->v;
      else { if (asprintf(why, "no definition %s", n) < 0) *why = 0; return 0; }
      u->x = need(realloc(u->x, (u->nx + 1) * sizeof *u->x));
      u->x[u->nx] = v;
    }
    u->nx++;
    uint64_t *cell = zalloc(1, sizeof *cell);
    memcpy(cell, &v, sizeof v);
    I->gimp[k] = cell;
    return 1;
  }
  if (asprintf(why, "no import %s.%s (%s)", im->module, n, im->sig) < 0) *why = 0;
  return 0;
}
/* opened: its slots and its definitions' slots taken, nothing of it run. A standing unit's come from the image. */
static void unit_open(unit *u) {
  if (!(u->m = module_open(u->path))) not_here("%s does not load", u->path);
  const vsmod_desc *d = u->m->d;
  if (!u->have) {
    uint32_t top = 0, base;
    for (uint32_t i = 0; i < d->nimports; i++) {   /* the slots its segments and its code name */
      if (!strcmp(d->imports[i].module, "c") && d->imports[i].kind == VSMOD_TABLE && d->table_min[0] > BASE) top = d->table_min[0] - BASE;
      if (!strcmp(d->imports[i].module, "x") && d->imports[i].name[0] == 's') {
        uint32_t s = (uint32_t) atoi(d->imports[i].name + 2) + 1;
        if (s > top) top = s;
      }
    }
    base = ((uint32_t) NEXT + 3) & ~3u;
    u->base = (int32_t) base;
    NEXT = (int32_t) (base + top + 4);
    for (uint32_t i = 0; i < d->nexports; i++)
      if (!strncmp(d->exports[i].name, "d.", 2) && map_put(&DEFS, sp(d->exports[i].name), NEXT)->v == NEXT) NEXT++;
  }
  if ((uint32_t) NEXT > btab()->size && vs_table_grow(BI, btab(), (uint32_t) NEXT + 8 - btab()->size, 0) < 0) not_here("the table does not grow");
  char *why = 0;
  u->I = instantiate_with(u->m, &MAIN_THR, bind_unit, u, &why);
  if (!u->I) not_here("%s: %s", u->path, why ? why : "refused");
  if (d->init) d->init(u->I);
  for (uint32_t i = 0; i < d->nexports; i++)
    if (!strncmp(d->exports[i].name, "d.", 2)) btab()->e[map_get(&DEFS, sp(d->exports[i].name))->v] = func_ref(u->m, u->I, d->exports[i].index);
}
/* its top level run: the last form's value; a throw nothing caught is reported as a program's is, and ends the run */
static int32_t unit_run(unit *u, int32_t form) {
  const vsmod_export *x = export_find(u->m, "run");
  if (!x) not_here("%s has no top level", u->path);
  const vs_ref *r = func_ref(u->m, u->I, x->index);
  uint32_t v = (uint32_t) ((int32_t (*)(vs_inst *)) r->fn)(r->inst);
  if (v & 0x80000000u) {
    r = FN(HD.f[F_TRIP]);
    ((void (*)(vs_inst *, int32_t, int32_t)) r->fn)(r->inst, (int32_t) (v & 0x7fffffffu), form);
    fflush(stdout);
    MAIN_TH.exit_code = 1;
    longjmp(MAIN_TH.exit_frame, 1);
  }
  return (int32_t) v;
}

/* ---- a run on a thread of its own, with the loader's stack and its fault reports ---- */
static void *guarded(void *f) {
  static uint8_t gs[1 << 16];
  stack_t ss = {.ss_sp = gs, .ss_size = sizeof gs};
  sigaltstack(&ss, 0);
  if (setjmp(MAIN_TH.exit_frame) == 0) { ((void (*)(void)) f)(); MAIN_TH.exit_code = 0; }
  return 0;
}
static int run_guarded(void (*f)(void), int env) {   /* env: the guest has this process's environment, else none */
  static char *none[] = {(char *) "vs", 0};
  struct sigaction sa;
  pthread_attr_t at;
  pthread_t th;
  for (int k = 0; k < 3; k++) FD[k] = (wfd) {1, k, 0, 0};
  MAIN_THR.host = &MAIN_TH;
  if (!H.argv) { H.argc = 0; H.argv = none; }
  for (char **e = environ; env && *e; e++) if (strncmp(*e, "VS_UNIT_", 8)) genv_set(*e);
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_segv;
  sa.sa_flags = SA_ONSTACK | SA_SIGINFO;
  sigaction(SIGSEGV, &sa, 0);
  sigaction(SIGBUS, &sa, 0);
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, (size_t) 1024 << 20);   /* reserved, not committed: vs-load's own */
  if (pthread_create(&th, &at, guarded, (void *) f) != 0) not_here("cannot start the guest thread");
  pthread_join(th, 0);
  fflush(stdout);
  return MAIN_TH.exit_code;
}
static void preopen(const char *spec) {
  char *s = need(strdup(spec)), *g = strstr(s, "::");
  if (!g) not_here("--dir %s", spec);
  *g = 0;
  int h = open(s, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (h < 0) not_here("%s: %s", s, strerror(errno));
  FD[fdnew(h, 1)].pre = g + 2;
}

/* ---- `compiler`: the builder's own command line, its boot taken from the image ---- */
static const char *C_IMG, *C_SO;
static char **C_DIRS;
static int C_NDIRS;
static void compiler_guest(void) {
  builder_open(C_SO);
  unit_image_map(C_IMG);
  for (int k = 0; k < C_NDIRS; k++) preopen(C_DIRS[k]);
  *(int32_t *) (BI->mem + HD.root) = HD.symtab;   /* as `_start` leaves it for the builder's own main */
  const vs_ref *r = FN(HD.f[F_START]);
  ((void (*)(vs_inst *)) r->fn)(r->inst);
}
static int compiler_main(int argc, char **argv) {
  int a = 4;
  C_IMG = argv[2];
  C_SO = argv[3];
  C_DIRS = argv + a;
  while (a < argc && strcmp(argv[a], "--")) a++;
  C_NDIRS = a - 4;
  if (a >= argc) return 64;
  H.argc = argc - a - 1;
  H.argv = argv + a + 1;
  return run_guarded(compiler_guest, 1);
}
/* the compiler started over <dirs> with <args>, its two outputs beside `log` */
static pid_t compiler_start(const char *img, const char *so, const char *const *dirs, const char *const *args, const char *log) {
  char *av[48], o[PATH_MAX], e[PATH_MAX];
  int n = 0;
  av[n++] = SELF; av[n++] = "compiler"; av[n++] = (char *) img; av[n++] = (char *) so;
  while (*dirs) av[n++] = (char *) *dirs++;
  av[n++] = "--";
  while (*args) av[n++] = (char *) *args++;
  av[n] = 0;
  snprintf(o, sizeof o, "%s.out", log);
  snprintf(e, sizeof e, "%s.err", log);
  return start(av, o, e);
}
/* records -> <to>, the relocatable unit: the streams, the two links side by side, the relocations */
static void link_start(const char *out, const char *img, const char *so, const char *wasmdir, int32_t base_b, pid_t pid[2]) {
  for (int v = 0; v < 2; v++) {
    char d1[PATH_MAX + 8], d2[PATH_MAX + 8], b[16], log[PATH_MAX];
    snprintf(d1, sizeof d1, "%s/%c::/", out, 'a' + v);
    snprintf(d2, sizeof d2, "%s::/vs1", wasmdir);
    snprintf(b, sizeof b, "%d", v ? base_b : BASE);
    snprintf(log, sizeof log, "%s/link-%c", out, 'a' + v);
    const char *dirs[] = {d1, d2, 0}, *args[] = {"valuescript.wasm", "pairlink", "valuescript.wasm", "program", "delta", b, "0", "u.rec", 0};
    pid[v] = compiler_start(img, so, dirs, args, log);
  }
}
static void link_finish(const char *out, const unit_plan *u, int32_t base_b, const pid_t pid[2], const char *to) {
  int bad = 0;
  uint32_t rows = UINT32_MAX;
  for (int v = 0; v < 2; v++) bad |= finish(pid[v]);
  if (bad) not_here("the link refused the definition (%s/link-a.err)", out);
  for (int k = 0; k < 2 && rows == UINT32_MAX; k++) {   /* `D <functions> <…> <value rows> …` */
    char p[PATH_MAX];
    unsigned a, b, c;
    snprintf(p, sizeof p, "%s/link-a.%s", out, k ? "out" : "err");
    span_t s = read_whole(p);
    const char *t = s.b ? (const char *) s.b : "";
    if (strncmp(t, "D ", 2)) { t = strstr(t, "\nD "); if (t) t++; }
    if (t && sscanf(t, "D %u %u %u", &a, &b, &c) == 3) rows = c;
  }
  if (rows == UINT32_MAX) not_here("the link said nothing of its rows");
  write_unit(out, u, base_b, rows, to);
}

/* ---- `image` ---- */
static unit *STAND;
static int NSTAND;
static const char *I_OUT;
static span_t I_SYMTAB;
static int I_FORM;
/* AN IMAGE SERVES EVERY LAUNCH, so no value of the machine it was made on may be in it. The boot is given an empty environment
 * (it asks only for VS_ switches, and a launch that has one it does not know is not served here: vs.c), and the evaluator's
 * top level is refused the environment and the clock. The boot's random draws stay, as in the -e snapshot's image: a salt
 * for page digests and the slab's key ring, neither of which a program can read. */
static int32_t image_env(vs_inst *I, int32_t a, int32_t b) { (void) I; (void) a; (void) b; not_here("the evaluator's top level read the environment"); }
static int32_t image_time(vs_inst *I, int32_t a, int64_t b, int32_t c) { (void) I; (void) a; (void) b; (void) c; not_here("the evaluator's top level read the clock"); }
static void image_guest(void) {
  const char *so = C_SO;
  static uint8_t zero[4096];
  builder_open(so);
  serve_names();
  NEXT = (int32_t) btab()->size;
  const vs_ref *r = FN(HD.f[F_THREAD]);
  ((int32_t (*)(vs_inst *, int32_t)) r->fn)(r->inst, 1);
  r = FN(HD.f[F_BOOT]);
  ((int32_t (*)(vs_inst *)) r->fn)(r->inst);
  r = FN(HD.f[F_INIT]);
  ((void (*)(vs_inst *)) r->fn)(r->inst);
  r = FN(HD.f[F_BEGIN]);
  ((int32_t (*)(vs_inst *)) r->fn)(r->inst);
  r = FN(HD.f[F_BUF]);
  HD.symtab = ((int32_t (*)(vs_inst *, int32_t)) r->fn)(r->inst, (int32_t) I_SYMTAB.n);
  memcpy(BI->mem + (uint32_t) HD.symtab, I_SYMTAB.b, I_SYMTAB.n);
  uint32_t z = btab()->size;
  const vs_ref **was = need(malloc(z * sizeof *was));
  memcpy(was, btab()->e, z * sizeof *was);
  for (uint32_t f = 0; f < BM->d->nfuncs_imported; f++) {
    vs_ref *h = &BI->fimp[f];
    if (h->fn == (void *) w_environ_get || h->fn == (void *) w_environ_sizes_get) h->fn = (void *) image_env;
    else if (h->fn == (void *) w_clock_time_get) h->fn = (void *) image_time;
  }
  for (int k = 0; k < NSTAND; k++) unit_open(&STAND[k]);
  if (NSTAND) unit_run(&STAND[0], 0);   /* the evaluator's top level; the rest wait for a line */
  for (uint32_t i = 0; i < z; i++) if (btab()->e[i] != was[i]) not_here("the evaluator's top level changed the builder's table");
  /* the file: the header, the memory's pages that hold anything, the globals, the definitions' slots, the standing units */
  buf tail = {0};
  uint32_t ng = BM->d->nglobals - BM->d->nglobals_imported;
  memcpy(HD.magic, "vsunit2", 8);
  HD.mem = BI->memory->size;
  HD.nglobals = ng;
  HD.next = NEXT;
  HD.form = (uint32_t) I_FORM;
  HD.nnames = DEFS.n;
  HD.nstand = (uint32_t) NSTAND;
  put(&tail, BI->globals, ng * 8);
  HD.names_at = HEAD + HD.mem + tail.n;
  for (uint32_t i = 0; i < DEFS.cap; i++)
    if (DEFS.e[i].k.b) { putu(&tail, (uint32_t) DEFS.e[i].v); putn(&tail, DEFS.e[i].k.b, DEFS.e[i].k.n); }
  HD.stand_at = HEAD + HD.mem + tail.n;
  for (int k = 0; k < NSTAND; k++) {
    putu(&tail, (uint32_t) STAND[k].base);
    putu(&tail, STAND[k].nx);
    for (uint32_t i = 0; i < STAND[k].nx; i++) putu(&tail, (uint32_t) STAND[k].x[i]);
  }
  char tmp[PATH_MAX + 32];
  snprintf(tmp, sizeof tmp, "%s.%ld.part", I_OUT, (long) getpid());
  int fd = open(tmp, O_RDWR | O_CREAT | O_TRUNC, 0644), ok = fd >= 0;
  ok = ok && ftruncate(fd, (off_t) (HEAD + HD.mem + tail.n)) == 0 && pwrite(fd, &HD, sizeof HD, 0) == (ssize_t) sizeof HD;
  for (uint64_t o = 0; ok && o < HD.mem; o += 4096)
    if (memcmp(BI->mem + o, zero, 4096)) ok = pwrite(fd, BI->mem + o, 4096, (off_t) (HEAD + o)) == 4096;
  ok = ok && pwrite(fd, tail.b, tail.n, (off_t) (HEAD + HD.mem)) == (ssize_t) tail.n;
  if (fd >= 0) close(fd);
  if (!ok || rename(tmp, I_OUT) != 0) { unlink(tmp); not_here("cannot write %s", I_OUT); }
}
/* the calls and constants a function's body starts with */
typedef struct { uint8_t op; int32_t v; } step_t;
static int body_steps(const wmod *m, uint32_t imported, uint32_t fn, step_t *st, int max) {
  span_t c = section(m, 10), b = {0, 0};
  size_t o = 0, p = 0;
  int n = 0;
  uint32_t nf = getu(c.b, c.n, &o);
  if (fn < imported || fn - imported >= nf) not_here("no function %u in the builder", fn);
  for (uint32_t k = 0; k <= fn - imported; k++) b = get_span(c.b, c.n, &o);
  for (uint32_t k = getu(b.b, b.n, &p); k; k--) p = past_leb(b.b, b.n, p) + 1;
  while (p < b.n && n < max) {
    size_t q = p + 1, e = past_op(b.b, b.n, p);
    if (b.b[p] == 0x10) st[n++] = (step_t) {0x10, (int32_t) getu(b.b, b.n, &q)};
    else if (b.b[p] == 0x41) st[n++] = (step_t) {0x41, gets32(b.b, b.n, &q)};
    p = e;
  }
  return n;
}
/* WHAT `_start` DOES (boot.vs): boot-init; the symbol table copied from its passive segment into a buffer; its address stored in
 * the root cell; pl:init; then the builder's main, which first takes a thread id. Read from the module, not assumed: */
static void start_facts(const wmod *m, uint32_t table_len) {
  span_t x = section(m, 7), is = section(m, 2);
  size_t o = 0;
  uint32_t start = UINT32_MAX, imported = 0;
  for (uint32_t n = getu(x.b, x.n, &o); n; n--) {
    span_t nm = get_span(x.b, x.n, &o);
    uint8_t k = x.b[o++];
    uint32_t i = getu(x.b, x.n, &o);
    if (k == 0 && nm.n == 6 && !memcmp(nm.b, "_start", 6)) start = i;
  }
  o = 0;
  for (uint32_t n = getu(is.b, is.n, &o); n; n--) {   /* the builder imports functions only (WASI) */
    get_span(is.b, is.n, &o);
    get_span(is.b, is.n, &o);
    if (is.b[o++] != 0) not_here("the builder imports more than functions");
    getu(is.b, is.n, &o);
    imported++;
  }
  step_t s[10], t[2];
  int n = body_steps(m, imported, start, s, 10);
  /* call boot-init · const len · call buf · const 0 · const len · const root · call pl:init · call main */
  if (n < 8 || s[0].op != 0x10 || s[1].op != 0x41 || s[1].v != (int32_t) table_len || s[2].op != 0x10 || s[2].v != HD.f[F_BUF] ||
      s[3].op != 0x41 || s[4].op != 0x41 || s[5].op != 0x41 || s[6].op != 0x10 || s[7].op != 0x10) not_here("the builder's _start is not the one this knows");
  HD.f[F_BOOT] = s[0].v;
  HD.root = s[5].v;
  HD.f[F_INIT] = s[6].v;
  HD.f[F_START] = s[7].v;
  if (body_steps(m, imported, (uint32_t) s[7].v, t, 2) != 2 || t[0].op != 0x41 || t[0].v != 1 || t[1].op != 0x10)
    not_here("the builder's main is not the one this knows");
  HD.f[F_THREAD] = t[1].v;
}
/* the builder's function indices, and its symbol table: the passive data segment that starts "VSYM" */
static void builder_facts(const char *wasmdir) {
  char p[PATH_MAX];
  snprintf(p, sizeof p, "%s/valuescript.names", wasmdir);
  span_t s = read_whole(p);
  if (!s.b) not_here("no %s", p);
  for (int k = 0; k < F_COUNT; k++) HD.f[k] = -1;
  for (const char *l = (const char *) s.b, *e; *l; l = e + 1) {
    const char *t = strchr(l, '\t');
    e = strchr(l, '\n');
    if (!e || !t || t > e) break;
    for (int k = F_BEGIN; k < F_COUNT; k++)
      if (HD.f[k] < 0 && strlen(F_NAME[k]) == (size_t) (e - t - 1) && !memcmp(F_NAME[k], t + 1, (size_t) (e - t - 1))) HD.f[k] = atoi(l);
  }
  for (int k = F_BEGIN; k < F_COUNT; k++) if (HD.f[k] < 0) not_here("the builder has no function %s", F_NAME[k]);
  free((void *) s.b);
  snprintf(p, sizeof p, "%s/valuescript.wasm", wasmdir);
  s = read_whole(p);
  if (!s.b) not_here("no %s", p);
  wmod m = sections(s);
  span_t d = section(&m, 11);
  size_t o = 0;
  for (uint32_t n = d.n ? getu(d.b, d.n, &o) : 0; n; n--) {
    uint32_t fl = getu(d.b, d.n, &o);
    if (fl == 2) getu(d.b, d.n, &o);
    if (fl != 1) while (d.b[o] != 0x0b) o = past_op(d.b, d.n, o);
    if (fl != 1) o++;
    span_t g = get_span(d.b, d.n, &o);
    if (fl == 1 && g.n > 4 && !memcmp(g.b, "VSYM", 4)) I_SYMTAB = g;
  }
  if (!I_SYMTAB.n) not_here("the builder carries no symbol table");
  start_facts(&m, (uint32_t) I_SYMTAB.n);
}
#ifdef __APPLE__
  #define MTIME(st) (st).st_mtimespec
#else
  #define MTIME(st) (st).st_mtim
#endif
static void file_sig(const char *path, buf *o) {   /* `<dev:ino:size:mtime-ns> <path>` a line */
  struct stat st;
  char l[PATH_MAX + 128];
  int n = stat(path, &st) != 0 ? snprintf(l, sizeof l, "- %s\n", path)
                               : snprintf(l, sizeof l, "%llu:%llu:%lld:%lld.%09ld %s\n", (unsigned long long) st.st_dev,
                                          (unsigned long long) st.st_ino, (long long) st.st_size, (long long) MTIME(st).tv_sec,
                                          (long) MTIME(st).tv_nsec, path);
  put(o, l, (size_t) n);
}
static char *line_of(const char **t) {   /* the next line, or 0 */
  const char *e = strchr(*t, '\n');
  if (!e) return 0;
  char *l = need(strndup(*t, (size_t) (e - *t)));
  *t = e + 1;
  return l;
}
/* THE STAMP, written last: what the image is of, a file's signature a line — the three objects, the image, the pack's shapes,
 * then the builder and the evaluator's sources. It holds while every one of them is as it was: a stat each. The first five
 * lines' paths in path[] */
static int stamp_holds(const char *state, span_t *st, char *path[5]) {
  char p[PATH_MAX];
  buf now = {0};
  int k = 0;
  snprintf(p, sizeof p, "%s/stamp", state);
  *st = read_whole(p);
  if (!st->b) return 0;
  for (const char *t = (const char *) st->b, *l; (l = line_of(&t)); k++) {
    const char *f = strchr(l, ' ');
    if (!f) return 0;
    file_sig(f + 1, &now);
    if (k < 5) path[k] = (char *) f + 1;
  }
  return k >= 5 && now.n == st->n && !memcmp(now.b, st->b, st->n);
}
/* THE PACK'S EVALUATOR IS THIS TREE'S: <pack dir>/of holds `<sha256> <path from the root>` a file — the builder and the
 * evaluator's sources it was compiled from. A tree with another builder, or an edited evaluator, has none here. */
static int image_main(int argc, char **argv) {
  if (argc != 6) return 64;
  const char *root = argv[2], *pack = argv[3], *state = argv[4], *aot = argv[5];
  char p[PATH_MAX], wd[PATH_MAX], img[PATH_MAX], so[3][PATH_MAX], hex[65], log[PATH_MAX];
  buf st = {0};
  snprintf(wd, sizeof wd, "%s/src/vs/kernel/wasm", root);
  snprintf(p, sizeof p, "%s/of", pack);
  span_t of = read_whole(p);
  if (!of.b || !of.n) not_here("this engine pack holds no evaluator units");
  make_dirs(state);
  snprintf(p, sizeof p, "%s/lock", state);
  int lk = open(p, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
  if (lk >= 0) while (flock(lk, LOCK_EX) != 0 && errno == EINTR) {}
  {
    span_t was;
    char *path[5];
    if (stamp_holds(state, &was, path)) return 0;   /* made by the launch this one waited for */
    snprintf(p, sizeof p, "%s/stamp", state);
    unlink(p);
    snprintf(p, sizeof p, "%s/d", state);   /* the definitions compiled against the last one: no key names it again */
    remove_tree(p);
  }
  setenv("VS_AOT_NO_COMPILE", "1", 1);   /* the pack's objects or nothing: the evaluator is never compiled at a launch */
  snprintf(log, sizeof log, "%s/image.err", state);
  const char *mods[3];
  char ev[PATH_MAX], en[PATH_MAX], bw[PATH_MAX];
  snprintf(bw, sizeof bw, "%s/valuescript.wasm", wd);
  snprintf(ev, sizeof ev, "%s/evaluator.wasm", pack);
  snprintf(en, sizeof en, "%s/entry.wasm", pack);
  mods[0] = bw; mods[1] = ev; mods[2] = en;
  for (const char *t = (const char *) of.b, *l; (l = line_of(&t));) {
    if (strlen(l) < 67) not_here("%s/of is malformed", pack);
    snprintf(p, sizeof p, "%s/%s", root, l + 65);
    if (!sha_file(p, hex) || strncmp(hex, l, 64)) not_here("%s is not the file this pack's evaluator was built from", p);
  }
  for (int k = 0; k < 3; k++) if (!aot_path(aot, "--build", mods[k], log, so[k], sizeof so[k])) not_here("no object for %s (%s)", mods[k], log);
  snprintf(p, sizeof p, "%s/form", pack);
  span_t fm = read_whole(p);
  I_FORM = fm.b ? atoi((const char *) fm.b) : 0;
  builder_facts(wd);
  static unit two[2];
  two[0].path = so[1];
  two[1].path = so[2];
  STAND = two;
  NSTAND = 2;
  C_SO = so[0];
  snprintf(img, sizeof img, "%s/eval.img", state);
  I_OUT = img;
  int rc = run_guarded(image_guest, 0);
  if (rc != 0) not_here("the evaluator's top level ended with %d", rc);
  /* the stamp, last: the three objects and the image, then every file the image is of */
  for (int k = 0; k < 3; k++) file_sig(so[k], &st);
  file_sig(img, &st);
  snprintf(p, sizeof p, "%s/shapes.vs", pack);
  file_sig(p, &st);
  for (const char *t = (const char *) of.b, *l; (l = line_of(&t));) { snprintf(p, sizeof p, "%s/%s", root, l + 65); file_sig(p, &st); }
  snprintf(p, sizeof p, "%s/stamp", state);
  if (!write_whole(p, st.b, st.n)) not_here("cannot write %s", p);
  return 0;
}

/* ---- `pack`: the evaluator's two units, from the library stream a compile of toolchain/eval-unit.vs keeps ---- */
/* that compile, by the launcher beside this program: the stream's directory, which the compile names on stderr whether it
 * kept a new one or was served by one that stood (src/vs/main/build.vs lib-stream) */
static const char *stream_of(const char *root, const char *work) {
  char vs[PATH_MAX], src[PATH_MAX], to[PATH_MAX], err[PATH_MAX];
  static const char *const said[] = {"libraries kept for the next compile: ", "libraries served: ", 0};
  snprintf(vs, sizeof vs, "%.*s/vs", (int) (strrchr(SELF, '/') - SELF), SELF);
  snprintf(src, sizeof src, "%s/toolchain/eval-unit.vs", root);
  snprintf(to, sizeof to, "%s/eval-unit.wasm", work);
  snprintf(err, sizeof err, "%s/eval-unit.err", work);
  setenv("VSROOT", root, 1);
  char *av[] = {vs, "compile", src, "-o", to, 0};
  /* WHY THE CHECK IS OFF HERE, and only here: what this compile links is thrown away, its library stream is what is kept, and
   * the check is a native build of that whole program, 1,090 C files. What the pack ships are the two units linked below, and
   * those are checked, by the same translator (unit_check). */
  setenv("VS_COMPILE_VALIDATE", "0", 1);
  int rc = finish(start(av, 0, err));
  unsetenv("VS_COMPILE_VALIDATE");
  span_t s = read_whole(err);
  if (rc != 0 || !s.b) { if (s.b) fputs((const char *) s.b, stderr); not_here("toolchain/eval-unit.vs does not compile (exit %d)", rc); }
  for (int k = 0; said[k]; k++) {
    const char *t = strstr((const char *) s.b, said[k]), *e;
    if (!t) continue;
    t += strlen(said[k]);
    if ((e = strstr(t, " ("))) return need(strndup(t, (size_t) (e - t)));
  }
  not_here("the compile of toolchain/eval-unit.vs kept no library stream");
}
/* A UNIT IS A MODULE THE ENGINE TAKES: `vs-aot --plan` translates it, which validates every function of it, and compiles
 * nothing. One it refuses is named, with the translator's reason, and no pack is made of it (test/vs/unit_check_test.vs). */
static void unit_check(const char *unit) {
  char aot[PATH_MAX], err[PATH_MAX], log[PATH_MAX] = "";
  snprintf(aot, sizeof aot, "%.*s/vs-aot", (int) (strrchr(SELF, '/') - SELF), SELF);
  snprintf(err, sizeof err, "%s.%ld.check", unit, (long) getpid());
  setenv("VS_AOT_RETRY", "1", 1);   /* the translator's own word, never that it refused these bytes before */
  int rc = finish(start((char *[]) {aot, "--plan", (char *) unit, 0}, 0, err));
  unsetenv("VS_AOT_RETRY");
  span_t s = read_whole(err);
  unlink(err);
  if (rc == 0) return;
  const char *at = s.b ? strstr((const char *) s.b, "; log ") : 0;
  if (at) snprintf(log, sizeof log, "%.*s", (int) strcspn(at + 6, "\n"), at + 6);
  span_t why = *log ? read_whole(log) : s;
  not_here("the unit %s is refused: %.*s", unit, why.b ? (int) strcspn((const char *) why.b, "\n") : 0, why.b ? (const char *) why.b : "");
}
/* THE LINE'S VALUE IS PRINTED AS EVERY OTHER `vs -e` PRINTS IT, by scripts/eval-render.vs around the program's last form, as
 * vs.main.read eval-source puts it around a line's, and the run ends there, as toolchain/eval-any.vs ends its own: a nil is
 * printed like any value (the launcher drops a last line `nil`, vs.c line_print), and the program's driver adds none. MEASURED before (2026-12-26): the program's own driver printed it, so
 * `(defn f [] "a b") (f)` answered "a b" in quotes and {:a "b"} with them, where the release before wrote a b and {:a b} */
static span_t entry_source(const char *root) {
  static const char last[] = "\n(vs.repl.line/run!";
  char p[PATH_MAX];
  snprintf(p, sizeof p, "%s/toolchain/eval-unit.vs", root);
  span_t src = read_whole(p), rend;
  snprintf(p, sizeof p, "%s/scripts/eval-render.vs", root);
  rend = read_whole(p);
  char *at = src.b ? strstr((char *) src.b, last) : 0;
  if (!at || strstr(at + 1, last)) not_here("no toolchain/eval-unit.vs, or not one last (vs.repl.line/run! …) in it");
  if (!rend.b) not_here("no scripts/eval-render.vs");
  size_t head = (size_t) (++at - (char *) src.b), n = src.n + rend.n + 256;
  char *t = need(malloc(n));
  int k = snprintf(t, n, "%.*s(let [vs--eval-v %s\n] (println (\n%s\n vs--eval-v)) (System/exit 0))\n", (int) head, (const char *) src.b, at, (const char *) rend.b);
  if (k < 0 || (size_t) k >= n) not_here("the entry's source is longer than its room");
  return (span_t) {(const uint8_t *) t, (size_t) k};
}
static int pack_main(int argc, char **argv) {
  if (argc != 4 && argc != 5) return 64;
  const char *root = argv[2], *out = argv[3], *stream = argc == 5 ? argv[4] : 0;
  char p[PATH_MAX], wd[PATH_MAX], work[PATH_MAX], so[PATH_MAX], img[PATH_MAX], aot[PATH_MAX], d1[PATH_MAX + 8], d2[PATH_MAX + 8], d3[PATH_MAX + 16],
      hex[65];
  snprintf(wd, sizeof wd, "%s/src/vs/kernel/wasm", root);
  snprintf(work, sizeof work, "%s/work", out);
  make_dirs(work);
  setenv("VS_UNIT_SAY", "1", 0);   /* the pack's own step: why it did not do it is said */
  if (!stream) stream = stream_of(root, work);
  snprintf(aot, sizeof aot, "%.*s/vs-aot", (int) (strrchr(SELF, '/') - SELF), SELF);
  snprintf(p, sizeof p, "%s/valuescript.wasm", wd);
  if (!aot_path(aot, "--build", p, 0, so, sizeof so)) not_here("no object for %s", p);
  builder_facts(wd);
  C_SO = so;
  snprintf(img, sizeof img, "%s/boot.img", work);
  I_OUT = img;
  int rc = run_guarded(image_guest, 0);
  if (rc != 0) not_here("the builder's boot ended with %d", rc);
  /* the program every line shares: toolchain/eval-unit.vs over the stream's shapes */
  snprintf(p, sizeof p, "%s/shapes.vs", stream);
  span_t sh = read_whole(p);
  snprintf(p, sizeof p, "%s/lib", work);
  make_dirs(p);
  snprintf(p, sizeof p, "%s/lib/pre.vs", work);
  if (!sh.b || !write_whole(p, sh.b, sh.n)) not_here("no shapes in %s", stream);
  snprintf(p, sizeof p, "%s/shapes.vs", out);
  write_whole(p, sh.b, sh.n);
  span_t src = entry_source(root);
  snprintf(p, sizeof p, "%s/entry", work);
  make_dirs(p);
  snprintf(p, sizeof p, "%s/entry/e.vs", work);
  if (!write_whole(p, src.b, src.n)) not_here("cannot write %s", p);
  snprintf(d1, sizeof d1, "%s/entry::/", work);
  snprintf(d2, sizeof d2, "%s::/vs1", wd);
  snprintf(d3, sizeof d3, "%s/lib::/vs1-lib", work);
  snprintf(p, sizeof p, "%s/shapes.forms", stream);
  span_t sf = read_whole(p);
  snprintf(p, sizeof p, "%s/forms", stream);
  span_t lf = read_whole(p);
  snprintf(p, sizeof p, "%s/runs", stream);
  span_t rn = read_whole(p);
  if (!sf.b || !lf.b || !rn.b) not_here("%s is no library stream", stream);
  int shapes = atoi((const char *) sf.b), forms = atoi((const char *) lf.b), runs = atoi((const char *) rn.b);
  char win[32];
  snprintf(win, sizeof win, "w%d:1000000", shapes);
  const char *dirs[] = {d1, d2, d3, 0}, *args[] = {"valuescript.wasm", "compile", "pair", win, "test", "pre.vs", "e.vs", 0};
  snprintf(p, sizeof p, "%s/entry-compile", work);
  if ((rc = finish(compiler_start(img, so, dirs, args, p))) != 0) not_here("toolchain/eval-unit.vs does not compile (%s.err)", p);
  /* the evaluator: the stream's every form, then the program's `ns`; the entry: the program's two forms after it */
  records *rs = need(calloc((size_t) runs + 1, sizeof *rs));
  char *rd = need(malloc((size_t) (runs + 1) * PATH_MAX));
  for (int k = 0; k < runs; k++) {
    snprintf(rd + k * PATH_MAX, PATH_MAX, "%s/r%d", stream, k);
    rs[k] = (records) {rd + k * PATH_MAX, 0, UINT32_MAX};
  }
  snprintf(rd + runs * PATH_MAX, PATH_MAX, "%s/entry", work);
  rs[runs] = (records) {rd + runs * PATH_MAX, (uint32_t) shapes, (uint32_t) shapes + 1};
  enum { BASE_B = 44000 };   /* the evaluator's own slots are ~19,000: base and slots stay under the link's 65,536 */
  map known = {0};
  for (int v = 0; v < 2; v++) {
    unit_plan u = {0};
    pid_t pid[2];
    records er = {rd + runs * PATH_MAX, (uint32_t) shapes + 1, UINT32_MAX};
    snprintf(p, sizeof p, "%s/%s", work, v ? "e" : "v");
    write_streams(p, v ? &er : rs, v ? 1 : runs + 1, v ? &known : 0, &u);
    link_start(p, img, so, wd, BASE_B, pid);
    char to[PATH_MAX];
    snprintf(to, sizeof to, "%s/%s.wasm", out, v ? "entry" : "evaluator");
    link_finish(p, &u, BASE_B, pid, to);
    unit_check(to);
    for (uint32_t k = 0; k < u.ndef; k++) {
      char *q = need(malloc(2 * u.def[k].n + 24));
      hex_name(q, 'd', u.def[k]);
      sprintf(q + strlen(q), "/%u", DEF_ARITY[k]);
      map_put(&known, sp(q), 0);
      free(q);
    }
    printf("vs-unit: %s: %u definitions, %u names\n", to, u.ndef, u.nleaf);
  }
  /* what it is of: the builder, the program every line shares and its printer, the evaluator's sources (the stream's namespaces) */
  buf of = {0};
  char l[PATH_MAX + 80];
  snprintf(p, sizeof p, "%s/valuescript.wasm", wd);
  if (!sha_file(p, hex)) not_here("no %s", p);
  put(&of, l, (size_t) snprintf(l, sizeof l, "%s src/vs/kernel/wasm/valuescript.wasm\n", hex));
  for (int k = 0; k < 2; k++) {
    const char *rel = k ? "scripts/eval-render.vs" : "toolchain/eval-unit.vs";
    snprintf(p, sizeof p, "%s/%s", root, rel);
    if (!sha_file(p, hex)) not_here("no %s", p);
    put(&of, l, (size_t) snprintf(l, sizeof l, "%s %s\n", hex, rel));
  }
  snprintf(p, sizeof p, "%s/namespaces", stream);
  span_t ns = read_whole(p);
  buf nt = {0};
  if (ns.b) put(&nt, ns.b, ns.n);
  if (nt.n && nt.b[nt.n - 1] != '\n') put1(&nt, '\n');
  put1(&nt, 0);
  const char *t = (const char *) nt.b;
  for (char *n; (n = line_of(&t));) {
    char rel[PATH_MAX];
    if (!*n) continue;
    snprintf(rel, sizeof rel, "src/%s.vs", n);
    for (char *c = rel + 4; *c && c < rel + strlen(rel) - 3; c++) { if (*c == '.') *c = '/'; if (*c == '-') *c = '_'; }
    snprintf(p, sizeof p, "%s/%s", root, rel);
    if (!sha_file(p, hex)) not_here("no source %s for %s", p, n);
    put(&of, l, (size_t) snprintf(l, sizeof l, "%s %s\n", hex, rel));
  }
  snprintf(p, sizeof p, "%s/form", out);
  write_whole(p, l, (size_t) snprintf(l, sizeof l, "%d\n", forms + shapes));
  snprintf(p, sizeof p, "%s/of", out);
  if (!write_whole(p, of.b, of.n)) not_here("cannot write %s", p);
  remove_tree(work);
  return 0;
}

/* ---- `line` ---- */
typedef struct {
  const char *text;
  size_t n;
  char name[256];
  size_t after;          /* where the text goes on behind the name */
  int fn;                /* a defn or defn-: its fn is stored in its Var after it (line_main) */
  int group;             /* the unit it belongs to: the first definition's place */
} def;
static int name_char(int c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || (c && strchr("*+!?_<>=$&%'-|", c)) || c > 127; }
static int names_it(const def *d, const char *name) {   /* does the text spell the name, anywhere (a string or a comment too) */
  size_t l = strlen(name);
  for (size_t i = 0; i + l <= d->n; i++)
    if (!memcmp(d->text + i, name, l) && (i == 0 || !name_char((unsigned char) d->text[i - 1])) &&
        (i + l == d->n || !name_char((unsigned char) d->text[i + l]))) return 1;
  return 0;
}
/* the name a definition gives: after `(def`, `(defn` or `(defn-` and any metadata */
static int def_name(def *d) {
  const char *s = d->text;
  size_t i = 1, n = d->n;
#define GAP() while (i < n && strchr(" \t\r\n,", s[i])) i++
  GAP();
  d->fn = n > i + 4 && !memcmp(s + i, "defn", 4);
  while (i < n && !strchr(" \t\r\n,", s[i])) i++;
  for (;;) {
    GAP();
    if (i < n && s[i] == '^') {   /* ^:key ^Tag ^{…} */
      i++;
      if (i < n && s[i] == '{') {
        int dep = 0, str = 0;
        for (; i < n; i++) {
          if (str) { if (s[i] == '\\') i++; else if (s[i] == '"') str = 0; continue; }
          if (s[i] == '"') str = 1;
          else if (s[i] == '{') dep++;
          else if (s[i] == '}' && --dep == 0) { i++; break; }
        }
      } else while (i < n && !strchr(" \t\r\n,", s[i])) i++;
      continue;
    }
    break;
  }
  size_t b = i;
  while (i < n && (name_char((unsigned char) s[i]) || s[i] == '.')) i++;
#undef GAP
  if (i == b || i - b >= sizeof d->name || (i < n && !strchr(" \t\r\n,)([\"", s[i]))) return 0;
  memcpy(d->name, s + b, i - b);
  d->name[i - b] = 0;
  d->after = i;
  return 1;
}
/* a host class (src/java, ValueScript sources) a definition names, `a.b.C` or a short `C` (java.lang's): 1 when a program of it
 * gets nothing the evaluator lacks — the evaluator carries the class (its source is a line of the stamp: toolchain/eval-unit.vs
 * lists them), or the tree has none of that name. The classes that start threads and java.sql are there and not carried */
static const char *D_ROOT, *D_STAMP;
static int class_here(const char *c, size_t n) {
  char rel[PATH_MAX], p[PATH_MAX];
  int dot = memchr(c, '.', n) != 0;
  if (n > 400) return 0;
  size_t l = (size_t) snprintf(rel, sizeof rel, "/src/%s%.*s", dot ? "" : "java/lang/", (int) n, c);
  for (size_t i = 5; i < l; i++) if (rel[i] == '.') rel[i] = '/';
  snprintf(rel + l, sizeof rel - l, ".vs\n");
  if (strstr(D_STAMP, rel)) return 1;
  rel[l + 3] = 0;
  snprintf(p, sizeof p, "%s%s", D_ROOT, rel);
  return access(p, F_OK) != 0;
}
/* a file <dir>/<rel>.{vs,clj,cljc,cljs} */
static int lib_in(const char *dir, const char *rel) {
  static const char *const ext[] = {"vs", "clj", "cljc", "cljs", 0};
  char p[2 * PATH_MAX];
  for (int k = 0; ext[k]; k++) {
    snprintf(p, sizeof p, "%s/%s.%s", dir, rel, ext[k]);
    if (access(p, F_OK) == 0) return 1;
  }
  return 0;
}
static int lib_below(const char *dir, const char *sub, const char *rel) {   /* the same in each <dir>/<any><sub> */
  DIR *d = opendir(dir);
  int y = 0;
  char p[PATH_MAX];
  for (struct dirent *e; d && !y && (e = readdir(d));)
    if (e->d_name[0] != '.' && (size_t) snprintf(p, sizeof p, "%s/%s%s", dir, e->d_name, sub) < sizeof p) y = lib_in(p, rel);
  if (d) closedir(d);
  return y;
}
/* a name with dots in it that nobody has a source for: a symbol that is data, a class of the line's own, a library that is nowhere
 * (a require of it throws as it runs, in the compiled program too: analyzer.vs ns-op-unlocated). The roots are vs.main.compose
 * lib-roots*'s; where they cannot be told from here (a project's deps.edn, a namespace of ours) it is not taken. Asked at every
 * line, so a library that comes to be is seen. MEASURED before (2026-12-26): `(defn f [] (require '[no-such.lib :as n]))` and
 * `(defn f [] 'a.b)` were compiled as whole programs */
static int nobody_has(const char *c, size_t n) {
  static const char *const ours[] = {"eve.", "vs.", "clojure.", "cljs.", "cohost.", 0};
  char rel[512], p[PATH_MAX];
  const char *cwd = getenv("PWD");
  struct stat a, b;
  if (n >= sizeof rel || !cwd || !*cwd) return 0;
  for (int k = 0; ours[k]; k++) if (n >= strlen(ours[k]) && !memcmp(c, ours[k], strlen(ours[k]))) return 0;
  for (size_t i = 0; i < n; i++) rel[i] = c[i] == '.' ? '/' : c[i] == '-' ? '_' : c[i];
  rel[n] = 0;
  if (stat(cwd, &a) != 0) return 0;
  snprintf(p, sizeof p, "%s/deps.edn", cwd);
  if (access(p, F_OK) == 0 && !(stat(D_ROOT, &b) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino)) return 0;
  if (lib_in(cwd, rel)) return 0;
  snprintf(p, sizeof p, "%s/src", cwd);
  if (lib_in(p, rel)) return 0;
  snprintf(p, sizeof p, "%s/src", D_ROOT);
  if (lib_in(p, rel)) return 0;
  snprintf(p, sizeof p, "%s/vendor/cljs", D_ROOT);
  if (lib_below(p, "", rel)) return 0;
  snprintf(p, sizeof p, "%s", D_ROOT);
  char *up = strrchr(p, '/');
  if (!up || strlen(p) + 8 > sizeof p) return 0;
  strcpy(up, "/libs");
  return !lib_below(p, "/src", rel);
}
/* A DEFINITION THIS DOES NOT TAKE: one that starts threads (the program's own runtime carries the mesh, this one thread
 * does not), and one that names a library the front would compose into the program (a dotted namespace, `js/`, or a class
 * file the evaluator does not carry). REFUSED: which, for the line the user reads before the wait */
static char REFUSED[400];
static int refuse(const def *d, const char *how, const char *what, size_t n) {
  snprintf(REFUSED, sizeof REFUSED, "%.80s %s %.*s, which the ready program has not got", d->name, how, (int) (n < 200 ? n : 200), what);
  return 0;
}
static def *DS;
static int NDS;
/* is the name an argument of the whole definition: `(defn f "doc" {…} [a {:keys [name]}] …)`. Not told: more arities than one, and
 * an argument list with code in it (a default of :or) */
static int is_arg(const def *d, const char *name) {
  const char *p = d->text + d->after, *end = d->text + d->n;
  size_t l = strlen(name);
  if (!d->fn) return 0;
  for (; p < end && *p != '['; p++) {
    if (*p == '(') return 0;
    if (*p == '"') for (p++; p < end && *p != '"'; p++) if (*p == '\\') p++;
    if (*p == '{') { int n = 0; for (; p < end; p++) { if (*p == '"' || *p == '\\' || *p == ';' || *p == '(') return 0; n += (*p == '{') - (*p == '}'); if (!n) break; } }
    if (*p == ';') while (p < end && *p != '\n') p++;
  }
  int found = 0;
  for (int n = 0; p < end; p++) {
    if (*p == '(' || *p == '"' || *p == ';' || *p == '\\') return 0;
    n += (*p == '[') - (*p == ']');
    if (!n) return found;
    if (!name_char((unsigned char) *p)) continue;
    const char *e = p;
    while (e < end && name_char((unsigned char) *e)) e++;
    if ((size_t) (e - p) == l && !memcmp(p, name, l) && p[-1] != ':') found = 1;
    p = e - 1;
  }
  return 0;
}
/* does the code of the definition use the name: no string, comment, character or keyword, no argument of its own, and no name the
 * line has defined itself by then. MEASURED before (2026-12-26): a `(defn fold …)` of the line's own, a string "send it", a `:thread`
 * or an argument named `agent` sent the line to the compile of the whole program, minutes */
static int uses_it(const def *d, const char *name, int macro) {
  size_t l = strlen(name);
  int own = is_arg(d, name);
  for (int j = 0; j < NDS && &DS[j] <= d; j++) own |= !strcmp(DS[j].name, name);
  for (size_t i = 0; i < d->n; i++) {
    char c = d->text[i];
    if (c == '"') { for (i++; i < d->n && d->text[i] != '"'; i++) if (d->text[i] == '\\') i++; continue; }
    if (c == ';') { while (i < d->n && d->text[i] != '\n') i++; continue; }
    if (c == '\\') i++;
    else if (!name_char((unsigned char) c)) continue;
    size_t e = i;
    while (e < d->n && name_char((unsigned char) d->text[e])) e++;
    if (c != '\\' && e - i == l && !memcmp(d->text + i, name, l) && i && d->text[i - 1] != ':' &&
        !(own && d->text[i - 1] != '/' && !(macro && d->text[i - 1] == '('))) return 1;   /* the compiler's macro, whoever has the name */
    if (e > i) i = e - 1;
  }
  return 0;
}
static int takes(const def *d) {
  /* an agent's action, a promise and a lock need no second thread: the core runs them where they stand (core.vs) */
  static const char *const par[] = {"future", "pmap", "pmap-sync", "pvalues", "spawn", "future-call", "thread-pmap", "thread-future", "pcalls", "fold", 0};
  static const char *const own[] = {"clojure.core/", "clojure.string/", "clojure.set/", "clojure.walk/", "clojure.edn/", "vs.core/", 0};
  for (int k = 0; par[k]; k++) if (uses_it(d, par[k], k < 5)) return refuse(d, "needs threads for", par[k], strlen(par[k]));
  int str = 0;
  for (size_t i = 0; i < d->n; i++) {
    char c = d->text[i];
    if (str) { if (c == '\\') i++; else if (c == '"') str = 0; continue; }
    if (c == '"') { str = 1; continue; }
    if (c == '\\') { i++; continue; }
    if (c == ';') { while (i < d->n && d->text[i] != '\n') i++; continue; }
    if (!name_char((unsigned char) c) || (i && (name_char((unsigned char) d->text[i - 1]) || d->text[i - 1] == '.'))) continue;
    size_t e = i;
    int dot = 0;
    while (e < d->n && (name_char((unsigned char) d->text[e]) || strchr("./:#", d->text[e]))) {
      if (d->text[e] == '.' && e > i && e + 1 < d->n && name_char((unsigned char) d->text[e + 1])) dot = 1;
      if (d->text[e] == '/') break;
      e++;
    }
    int digit = c >= '0' && c <= '9', sign = (c == '-' || c == '+') && i + 1 < d->n && d->text[i + 1] >= '0' && d->text[i + 1] <= '9';
    if (digit || sign) { i = e; continue; }   /* 1.5 */
    int slash = e < d->n && d->text[e] == '/' && e > i;
    if (slash && e - i == 2 && !memcmp(d->text + i, "js", 2)) return refuse(d, "names", "js/", 3);
    size_t cn = e - i;   /* the class: `StringBuilder.`, `java.util.Date.`, `Math/sqrt`, `Long` */
    if (d->text[i + cn - 1] == '.') cn--;
    int java = cn > 5 && !memcmp(d->text + i, "java.", 5), shrt = !dot && c >= 'A' && c <= 'Z';
    if (shrt && slash && !memcmp(d->text + i, "Thread/sleep", 12) && !(e + 6 < d->n && name_char((unsigned char) d->text[e + 6]))) {
      i = e + 5;   /* the runtime's own row (analyzer_scope.vs JAVA-ARMS), no class file */
      continue;
    }
    if (dot || shrt) {
      int lang = cn > 13 && !memcmp(d->text + i, "clojure.lang.", 13);
      int ok = java || shrt || lang ? class_here(d->text + i, cn) : !slash && nobody_has(d->text + i, cn);
      for (int k = 0; own[k]; k++) if (slash && strlen(own[k]) == e - i + 1 && !memcmp(own[k], d->text + i, e - i + 1)) ok = 1;
      if (!ok) return refuse(d, "names", d->text + i, e - i);
    }
    i = e;
  }
  return 1;
}
typedef struct {
  int from, to;          /* the line's definitions it is of, from … to - 1 */
  char key[65], wasm[PATH_MAX], work[PATH_MAX], obj[PATH_MAX];
  int fresh, context;    /* compiled here now; how many forms stand before its own */
  unit_plan plan;
  pid_t pid[2];
  unit u;
} part;
static part *PT;
static int NPT;
static const char *L_IMG, *L_SO, *L_EVAL, *L_ENTRY;
static void names_read(void) {   /* the image's header, its definitions' slots and its standing units' values */
  int fd = open(L_IMG, O_RDONLY | O_CLOEXEC);
  struct stat st;
  if (fd < 0 || fstat(fd, &st) != 0 || pread(fd, &HD, sizeof HD, 0) != (ssize_t) sizeof HD || memcmp(HD.magic, "vsunit2", 8) ||
      HD.names_at >= (uint64_t) st.st_size) not_here("%s is no image", L_IMG);
  size_t n = (size_t) st.st_size - HD.names_at, o = 0;
  uint8_t *b = need(malloc(n));
  if (pread(fd, b, n, (off_t) HD.names_at) != (ssize_t) n) not_here("%s is short", L_IMG);
  close(fd);
  for (uint32_t k = 0; k < HD.nnames; k++) { int32_t v = (int32_t) getu(b, n, &o); span_t nm = get_span(b, n, &o); map_put(&DEFS, nm, v); }
  static unit two[2];
  STAND = two;
  NSTAND = (int) HD.nstand;
  if (NSTAND != 2) not_here("%s is no evaluator's image", L_IMG);
  for (int k = 0; k < NSTAND; k++) {
    unit *u = &STAND[k];
    u->base = (int32_t) getu(b, n, &o);
    uint32_t nx = getu(b, n, &o);
    u->x = need(calloc(nx + 1, sizeof *u->x));
    for (uint32_t i = 0; i < nx; i++) u->x[i] = (int32_t) getu(b, n, &o);
    u->have = 1;
  }
  free(b);
}
/* A TRAP IN A LINE THAT DEFINES SOMETHING may be the definition's own (a recursion that does not end), and a compile of the whole
 * line, minutes, would end in the same one: it is the line's end. In a line with none it is the evaluator's, and vs.c
 * line_verdict hands the line on. A signal's handler too, so nothing but the write */
static int RUNNING;
static void line_fault(void) {
  static const char ended[] = "\001vs-ended 134\n";
  if (RUNNING && write(2, ended, sizeof ended - 1) < 0) {}
}
static void line_guest(void) {
  int32_t v;
  builder_open(L_SO);
  serve_names();
  unit_image_map(L_IMG);
  NEXT = HD.next;
  preopen("/::/");   /* the disk as `/`, and a name without a slash the working directory's (vs-load.c LINE), as the packed evaluator has */
  LINE = 1;
  BYTE_NAME = intern_hex("62797465");
  tick("the builder, the image");
  STAND[0].path = L_EVAL;
  STAND[1].path = L_ENTRY;
  for (int k = 0; k < NSTAND; k++) unit_open(&STAND[k]);
  tick("the evaluator");
  for (int k = 0; k < NPT; k++) { PT[k].u.path = PT[k].obj; unit_open(&PT[k].u); }
  tick("the definitions loaded");
  RUNNING = NPT != 0;   /* everything resolved: from here the line's own code runs */
  int last = 0;
  for (int k = 0; k < NPT; k++) { unit_run(&PT[k].u, (int32_t) HD.form + PT[k].to); last = PT[k].to; }
  v = unit_run(&STAND[1], (int32_t) HD.form + last + 2);
  const vs_ref *r = FN(HD.f[F_PRINTLN]);
  ((int32_t (*)(vs_inst *, int32_t)) r->fn)(r->inst, v);
  tick("run");
}
static int line_main(int argc, char **argv) {
  if (argc < 5) return 64;   /* no definition at all: a line the packed evaluator had no class for (vs.c) */
  const char *root = argv[2], *state = argv[3], *aot = argv[4];
  int nd = argc - 5;
  char p[PATH_MAX], ddir[PATH_MAX];
  OF_A_LINE = 1;
  t_zero = now_ms();
  span_t st;
  char *path[5] = {0};
  int k;
  if (!stamp_holds(state, &st, path)) { fputs("\001vs-no-image\n", stderr); _exit(NOT_HERE); }
  L_SO = path[0]; L_EVAL = path[1]; L_ENTRY = path[2]; L_IMG = path[3];
  const char *shapes = path[4];
  D_ROOT = root;
  D_STAMP = (const char *) st.b;
  /* the definitions, their names, and the units: a name given twice, or used before it is given, joins what lies between */
  DS = need(calloc((size_t) nd + 1, sizeof *DS));
  for (int i = 0; i < nd; i++) {
    DS[i].text = argv[5 + i];
    DS[i].n = strlen(argv[5 + i]);
    DS[i].group = i;
    if (!def_name(&DS[i])) not_here("a definition whose name is not plain: %.60s", DS[i].text);
  }
  NDS = nd;
  for (int i = 0; i < nd; i++) if (!takes(&DS[i])) not_here("%s", REFUSED);
  for (int i = 0; i < nd; i++)
    for (int j = i + 1; j < nd; j++)
      if (!strcmp(DS[i].name, DS[j].name) || names_it(&DS[i], DS[j].name)) for (int x = i; x <= j; x++) if (DS[x].group > DS[i].group) DS[x].group = DS[i].group;
  for (int i = 1; i < nd; i++) if (DS[i].group > DS[i - 1].group && DS[i].group < i) DS[i].group = DS[i - 1].group;
  PT = need(calloc((size_t) nd + 1, sizeof *PT));
  for (int i = 0; i < nd; i++) {
    if (i == 0 || DS[i].group == i) PT[NPT++].from = i;
    PT[NPT - 1].to = i + 1;
  }
  snprintf(ddir, sizeof ddir, "%s/d", state);
  names_read();
  tick("the stamp");
  /* the keys: the image's own, the unit's texts, and the keys of the earlier units it names */
  char ik[65];
  sha_str((const char *) st.b, ik);
  span_t sh = {0, 0};
  int cores = (int) sysconf(_SC_NPROCESSORS_ONLN), fresh = 0;
  for (k = 0; k < NPT; k++) {
    part *P = &PT[k];
    sha256 s;
    sha_init(&s);
    sha_update(&s, "vs-unit-v1\n", 11);
    sha_update(&s, ik, 64);
    for (int i = P->from; i < P->to; i++) { char l[32]; sha_update(&s, l, (size_t) sprintf(l, "\n%zu ", DS[i].n)); sha_update(&s, DS[i].text, DS[i].n); }
    /* what it names, and what those name, in the line's order */
    char *in = need(calloc((size_t) NPT, 1));
    for (int j = k - 1; j >= 0; j--)
      for (int i = PT[j].from; i < PT[j].to && !in[j]; i++) {
        for (int x = P->from; x < P->to; x++) in[j] |= names_it(&DS[x], DS[i].name);
        for (int q = j + 1; q < k; q++) if (in[q]) for (int x = PT[q].from; x < PT[q].to; x++) in[j] |= names_it(&DS[x], DS[i].name);
      }
    for (int j = 0; j < k; j++) if (in[j]) { sha_update(&s, "\nof ", 4); sha_update(&s, PT[j].key, 64); }
    sha_hex(&s, P->key);
    snprintf(P->wasm, sizeof P->wasm, "%s/%s.wasm", ddir, P->key);
    if (!is_there(P->wasm)) {
      buf t = {0}, pre = {0};
      P->fresh = 1;
      if (!fresh++) { make_dirs(ddir); sh = read_whole(shapes); if (!sh.b) not_here("no %s", shapes); }
      snprintf(P->work, sizeof P->work, "%s/%s.%ld", ddir, P->key, (long) getpid());
      put(&t, "(ns user)\n", 10);
      for (int j = 0; j < k; j++)
        if (in[j]) for (int i = PT[j].from; i < PT[j].to; i++) { put(&t, DS[i].text, DS[i].n); put1(&t, '\n'); P->context++; }
      for (int i = P->from; i < P->to; i++) {
        put(&t, DS[i].text, DS[i].n);
        put1(&t, '\n');
        /* THE DEFN'S VAR STORE (analyzer.vs ses-defn-store): a compile calls a defn by name and leaves its Var unset; the
         * evaluator, which reads it through the Var, needs the fn in it */
        if (DS[i].fn) { char v[640]; put(&t, v, (size_t) snprintf(v, sizeof v, "(vs.core/rt-var-set! \"user/%s\" user/%s)\n", DS[i].name, DS[i].name)); }
      }
      snprintf(p, sizeof p, "%s/c", P->work);
      make_dirs(p);
      snprintf(p, sizeof p, "%s/c/e.vs", P->work);
      if (!write_whole(p, t.b, t.n)) not_here("cannot write %s", p);
      snprintf(p, sizeof p, "%s/lib", P->work);
      make_dirs(p);
      snprintf(p, sizeof p, "%s/lib/pre.vs", P->work);
      put(&pre, sh.b, sh.n);
      if (!write_whole(p, pre.b, pre.n)) not_here("cannot write %s", p);
      free(t.b);
      free(pre.b);
    }
    free(in);
  }
  if (fresh) {
    int nsh = 0, bad = 0, run = 0;
    char wd[PATH_MAX];
    for (const char *t = (const char *) sh.b, *l; (l = line_of(&t));) nsh += *l == '(';   /* a form a line (served.vs shapes) */
    snprintf(wd, sizeof wd, "%s/src/vs/kernel/wasm", root);
    if (cores < 2) cores = 2;
    for (k = 0; k < NPT; k++) {
      part *P = &PT[k];
      if (!P->fresh) continue;
      char d1[PATH_MAX + 16], d2[PATH_MAX + 16], d3[PATH_MAX + 16], win[32], log[PATH_MAX];
      snprintf(d1, sizeof d1, "%s/c::/", P->work);
      snprintf(d2, sizeof d2, "%s::/vs1", wd);
      snprintf(d3, sizeof d3, "%s/lib::/vs1-lib", P->work);
      snprintf(win, sizeof win, "w%d:1000000", nsh + 1 + P->context);
      snprintf(log, sizeof log, "%s/compile", P->work);
      const char *dirs[] = {d1, d2, d3, 0}, *args[] = {"valuescript.wasm", "compile", "pair", win, "test", "pre.vs", "e.vs", 0};
      if (run == cores) { for (int j = 0; j < k; j++) if (PT[j].pid[0]) { bad |= finish(PT[j].pid[0]); PT[j].pid[0] = 0; run--; break; } }
      P->pid[0] = compiler_start(L_IMG, L_SO, dirs, args, log);
      run++;
    }
    for (k = 0; k < NPT; k++) if (PT[k].pid[0]) { bad |= finish(PT[k].pid[0]); PT[k].pid[0] = 0; }
    tick("compiled");
    if (!bad) {
      map known = {0};
      for (uint32_t i = 0; i < DEFS.cap; i++) if (DEFS.e[i].k.b) map_put(&known, DEFS.e[i].k, 0);
      enum { BASE_B = 48000 };
      for (k = 0; k < NPT; k++) {   /* in order: a unit's installed names are the earlier units' definitions */
        part *P = &PT[k];
        if (P->fresh) {
          char c[PATH_MAX];
          snprintf(c, sizeof c, "%s/c", P->work);
          records r = {c, (uint32_t) (nsh + 1 + P->context), UINT32_MAX};
          write_streams(P->work, &r, 1, &known, &P->plan);
          link_start(P->work, L_IMG, L_SO, wd, BASE_B, P->pid);
          link_finish(P->work, &P->plan, BASE_B, P->pid, P->wasm);
        }
        span_t w = read_whole(P->wasm);
        wmod m = sections(w);
        span_t ex = section(&m, 7);
        size_t o = 0;
        for (uint32_t n = getu(ex.b, ex.n, &o); n; n--) {
          span_t nm = get_span(ex.b, ex.n, &o);
          o = past_leb(ex.b, ex.n, o + 1);
          if (nm.n > 2 && !memcmp(nm.b, "d.", 2)) map_put(&known, nm, 0);
        }
        free((void *) w.b);
      }
    }
    if (!getenv("VS_UNIT_KEEP")) for (k = 0; k < NPT; k++) if (PT[k].fresh) remove_tree(PT[k].work);
    if (bad) not_here("the compiler's word on a definition that did not compile alone");
    tick("linked");
  }
  /* the objects: the ones that stand, else built now, side by side */
  pid_t *bp = need(calloc((size_t) NPT + 1, sizeof *bp));
  int asked = 0;
  for (k = 0; k < NPT; k++) {
    part *P = &PT[k];
    snprintf(p, sizeof p, "%s.at", P->wasm);
    span_t a = read_whole(p);
    if (a.b && a.n < sizeof P->obj) { memcpy(P->obj, a.b, a.n); P->obj[a.n] = 0; if (is_there(P->obj)) continue; }
    P->obj[0] = 0;
    if (!asked++) {   /* the wait is the compiler's, not the definition's: say it before it starts */
      char *av[] = {(char *) aot, "--cc-ready", 0};
      if (finish(start(av, 0, 0)) != 0) {   /* VS_UNIT_FD: the user's stderr; this process's is kept to the end */
        const char *fd = getenv("VS_UNIT_FD");
        char boot[PATH_MAX + 16];
        snprintf(boot, sizeof boot, "%.*s/cc-wasm-boot", (int) (strrchr(aot, '/') - aot), aot);
        char *bv[] = {boot, "--ready", 0};
        int how = access(boot, X_OK) == 0 ? finish(start(bv, 0, 0)) : 1;   /* its exits: 1 a download, 3 clang compiled here, 4 neither */
        if (how == 4) not_here("the C compiler runs on wasmtime, and there is none on PATH");
        dprintf(fd && *fd ? atoi(fd) : 2, "vs: preparing the C compiler, once on this machine (%s); a new function then takes about a second\n",
                how == 3 ? "it is compiled here: a minute or more" : "one download");
      }
    }
    char *av[] = {(char *) aot, "--build", P->wasm, 0};
    snprintf(p, sizeof p, "%s.log", P->wasm);
    bp[k] = start(av, 0, p);
  }
  for (k = 0; k < NPT; k++) {
    part *P = &PT[k];
    if (P->obj[0]) continue;
    if (finish(bp[k]) != 0 || !aot_path(aot, "--built", P->wasm, 0, P->obj, sizeof P->obj)) not_here("%s has no native object (%s.log)", P->wasm, P->wasm);
    snprintf(p, sizeof p, "%s.log", P->wasm);
    unlink(p);
    snprintf(p, sizeof p, "%s.at", P->wasm);
    write_whole(p, P->obj, strlen(P->obj));
  }
  tick("the objects");
  int rc = run_guarded(line_guest, 1);
  fflush(stderr);
  line_says();
  return rc;
}

int main(int argc, char **argv) {
  find_self();
  QUIET_REFUSALS = !getenv("VS_UNIT_SAY");
  if (argc >= 5 && !strcmp(argv[1], "compiler")) return compiler_main(argc, argv);
  if (argc >= 2 && !strcmp(argv[1], "image")) return image_main(argc, argv);
  if (argc >= 2 && !strcmp(argv[1], "line")) return line_main(argc, argv);
  if (argc >= 2 && !strcmp(argv[1], "pack")) return pack_main(argc, argv);
  if (argc >= 3 && !strcmp(argv[1], "check")) {
    setenv("VS_UNIT_SAY", "1", 0);
    for (int i = 2; i < argc; i++) unit_check(argv[i]);
    return 0;
  }
  fprintf(stderr, "usage: vs-unit image <root> <pack dir> <state dir> <vs-aot> | line <root> <state dir> <vs-aot> <def>… | pack <root> <out dir> [<library stream>] | check <unit.wasm>…\n");
  return 64;
}
