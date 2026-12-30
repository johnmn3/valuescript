/* vs-embed — the C embedder of the dynamic-link ABI (vs/docs/dynamic-link-abi.md), the dev-loop host.
 *
 *   vs-embed [--winch] [--cwasm <file>] --dir <host>::<guest> <image.wasm> <argv…>   run an image, serve the loader
 *   vs-embed bench [--winch]                                                         the engine microbench (ABI §8)
 *   vs-embed mesh <module.threads.wasm> [--workers N] [-- args…]                     the worker mesh (mesh.c)
 *   vs-embed --repl --exec-load abi --dir <h>::/ <dev image> session exec lazy print session.vs
 *                    the plain REPL over THE SESSION (repl_loop below; model-migration U2.4)
 *   vs-embed --cli [--cwasm <file>] --dir <h>::<g> [--dir …] [--env N=V …] [-W <flag> …] <image.wasm> <argv…>
 *                    the stock `wasmtime run` argument shape (model-migration U2.4: the CLI verbs on the C embedder,
 *                    vs/scripts/vs-wasm-leg VS_CLI_HOST=embed): every --dir preopened in order (the first is also the
 *                    loader's), the guest's environment exactly the --env pairs, -W accepted (make_engine sets threads,
 *                    shared memory, exceptions and the 64 MB wasm stack, the flags the leg passes)
 *   vs-embed [--symtab <file>] --manifest <file> [--root <dir>] --exec-load abi --dir <h>::/ <image.wasm> <argv…>
 *                    THE BOOT FROM RECORDS: every module of a vs-boot manifest loaded at the image's first read point,
 *                    each fn line with an arm column named first (manifest_boot below; image-runner REPORT §2m)
 *
 * C over the PREBUILT libwasmtime of wasmtime 45.0.1 (the c-api release tarball; no Rust build). Host glue only: it
 * supplies imports, instantiates, spawns threads, fills tables and moves bytes. It decides nothing a program means:
 * every name it resolves is resolved by the exact-name rule of the ABI (§3), every value it passes is a word it was
 * handed, and the only thing it reads out of a program's memory are the bytes and words a request names.
 *
 * The image runs on its own OS thread (the session thread) under WASI preview 1 with threads, shared memory and
 * exceptions on — the flags `vs/scripts/vs-wasm-leg session` passes the stock CLI. Its fd 0 is this embedder's: a
 * request on our stdin is `<op> <id> <n>\n` + n bytes (the session's own seam, boot.vs THE SEAM); the ops the image
 * serves (eval, load, inst, stat, dump, quit) are moved to the image's fd 0 unchanged and its rows to our stdout
 * unchanged. The loader's ops are this embedder's (ABI §6):
 *
 *   ecall <id> <n>   n bytes: `<argc> <a1> … <aN>\n<source>` — eval the source in THE SESSION, load every module the
 *                    request emitted, run each zero-parameter $entry at load (a def's publication), and call the LAST
 *                    module whose $entry takes argc parameters with the words a1…aN. One request.
 *   call  <id> <n>   `<k> <a1> …` — call loaded record k's $entry on the session thread
 *   spawn <id> 0     a new thread: its own store over the one shared memory; instantiates every loaded record at start
 *   xcall <id> <n>   `<t> <k> <a1> …` — call record k on thread t (t ≥ 1)
 *
 * THE SESSION under `exec` (`session exec <name>`: THE INLINER off) answers a compiled request with ONE vs.host frame
 * on its fd 1, `[<rid>,"session","delta",<stream>,<base>,<first>]`: this embedder serves it at the image's next read
 * of fd 0 — THE LINK's delta flavor run by the builder (--template, else the image) in a one-shot store, the delta
 * installed and run in the session's store, the answer on fd 0 (serve_frame; vs/hosts/jvm serves the same op). A
 * request ends when the image next waits for input with every byte of it consumed. `--exec-load abi` answers the same
 * frame with no link: the request's own modules loaded record by record by the ABI (§3/§4: rows from vr-row-alloc,
 * a def published by its form record), the answer the last form record's word; `--exec-load link` (the default) is the
 * pairlink child.
 *
 * Loads and calls on the session thread run INSIDE the image's own store at its read point: fd_read(0) is this
 * embedder's (it is where the image waits for its next request), so a load instantiates the record in the caller's
 * store with the caller's exports — the only store whose legs a record may import (wasm instances link only within a
 * store). Rows: L (a record loaded on a thread), R (a call's result), X (a trap or a refused load), D (the request
 * done) — boot.vs's row shape `<tag> <id> <f> <a> <b> <c> <d> <text>`.
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <wasi.h>
#include <wasm.h>
#include <wasmtime.h>
#include "../../../engine/aot/vs-caps.h"   /* THE LOADER RULE (release gate G9): rec_instantiate refuses an ungranted leaf */

#define WASM_STACK (64u << 20)            /* the CLI's -W max-wasm-stack=67108864 */
#define THREAD_STACK (512u << 20)         /* wasm runs on the host thread's stack: it must hold WASM_STACK */
#define MAXREC 16384   /* a session's records: eve's vendored closure installed (6,180) and a program's own (EVE-IN-LANDING-PLAN E4); the session's inclusion bitset (boot.vs ses_exec, 2,048 B) holds 16,384 */
#define MAXTHR 16
#define MAXARG 16

static wasm_engine_t *engine;
static wasmtime_sharedmemory_t *shm;      /* THE SESSION's memory: the image's exported shared memory */
static char host_dir[4096];               /* the preopen the image writes m<k>.wasm into */
#define MAXDIR 32
#define MAXENV 64
static const char *xdirs[MAXDIR];         /* every --dir after the first: further preopens, in order (the CLI's shape) */
static int nxdirs;
static const char *envs[MAXENV];          /* --env NAME=VALUE pairs */
static int nenvs;
static int cli_env;                       /* --cli: the guest's environment is exactly the --env pairs */

/* ── rows ───────────────────────────────────────────────────────────────────────────────────────────────────── */
static pthread_mutex_t out_mu = PTHREAD_MUTEX_INITIALIZER;
static int repl_mode;                     /* --repl: a request's rows are kept for the front end, not printed */
static char *capbuf;
static size_t caplen, capcap;
static void row(const char *fmt, ...) {
  va_list ap;
  pthread_mutex_lock(&out_mu);
  if (repl_mode) {
    char tmp[4096];
    va_start(ap, fmt);
    int k = vsnprintf(tmp, sizeof tmp, fmt, ap);
    va_end(ap);
    if (k < 0) k = 0;
    if ((size_t)k >= sizeof tmp) k = sizeof tmp - 1;
    if (caplen + k + 2 > capcap) { capcap = (caplen + k + 2) * 2; capbuf = realloc(capbuf, capcap); }
    memcpy(capbuf + caplen, tmp, k);
    caplen += k;
    capbuf[caplen++] = '\n';
    capbuf[caplen] = 0;
    pthread_mutex_unlock(&out_mu);
    return;
  }
  va_start(ap, fmt);
  vfprintf(stdout, fmt, ap);
  va_end(ap);
  fputc('\n', stdout);
  fflush(stdout);
  pthread_mutex_unlock(&out_mu);
}
static long long now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (long long)t.tv_sec * 1000000000LL + t.tv_nsec;
}
static void die(const char *what, wasmtime_error_t *err, wasm_trap_t *trap) {
  wasm_byte_vec_t m = {0};
  if (err) wasmtime_error_message(err, &m);
  else if (trap) wasm_trap_message(trap, &m);
  fprintf(stderr, "vs-embed: %s: %.*s\n", what, (int)m.size, m.data ? m.data : "");
  exit(1);
}
static char *msg_of(wasmtime_error_t *err, wasm_trap_t *trap) {
  wasm_byte_vec_t m = {0};
  if (err) wasmtime_error_message(err, &m);
  else if (trap) wasm_trap_message(trap, &m);
  char *s = strndup(m.data ? m.data : "", m.size);
  /* a row is one line: a stub's name when the message carries one (wasmtime puts it under "Caused by:"), else the
   * message's last non-empty line */
  char *leg = strstr(s, "LEG!"), *pick = s;
  if (leg) pick = leg;
  else for (char *p = s; *p; p++) if (*p == '\n' && p[1] && p[1] != '\n') pick = p + 1;
  while (*pick == ' ') pick++;
  memmove(s, pick, strlen(pick) + 1);
  for (char *p = s; *p; p++) if (*p == '\n') { *p = 0; break; }
  if (m.data) wasm_byte_vec_delete(&m);
  return s;
}

/* ── the engine ─────────────────────────────────────────────────────────────────────────────────────────────── */
/* Winch in 45.0.1 refuses the exceptions proposal (engine.rs: "the wasm_exceptions feature is not supported on this
 * compiler configuration", measured 2026-10-30), and the image needs it: under --winch only the bench runs, with
 * exceptions off (its fixtures use none). */
/* VS_EMBED_NO_SIGNALS=1 (a diagnostic, the macro lane U4, 2026-11-17): the engine compiles explicit bounds and stack
 * checks instead of trapping on signals, so an out-of-bounds access is an ordinary trap the trap trace names
 * (VS_EMBED_TRAP_TRACE) — MEASURED before: eve.flat.chunk's whole-prelude session ended in wasmtime's own assertion
 * `fault.is_none()` (trap::from_runtime_box), which names no wasm frame. Slower; the cached .cwasm is compiled under the
 * other configuration, so it is neither read nor written then. */
static int no_signals(void) {
  const char *e = getenv("VS_EMBED_NO_SIGNALS");
  return e && *e && strcmp(e, "0");
}
static void make_engine(int winch, int exceptions) {
  wasm_config_t *c = wasm_config_new();
  wasmtime_config_wasm_threads_set(c, true);
  wasmtime_config_shared_memory_set(c, true);
  wasmtime_config_wasm_exceptions_set(c, exceptions);
  wasmtime_config_max_wasm_stack_set(c, WASM_STACK);
  wasmtime_config_async_stack_size_set(c, 2 * (size_t)WASM_STACK);
  if (no_signals()) wasmtime_config_signals_based_traps_set(c, false);
  if (winch) wasmtime_config_strategy_set(c, WASMTIME_STRATEGY_WINCH);
  /* VS_MESH_PROFILER=perfmap (as vs/term/hosts/wasmtime/vs-mesh): /tmp/perf-<pid>.map names the JIT frames for perf */
  if (getenv("VS_MESH_PROFILER") && !strcmp(getenv("VS_MESH_PROFILER"), "perfmap"))
    wasmtime_config_profiler_set(c, WASMTIME_PROFILING_STRATEGY_PERFMAP);
  engine = wasm_engine_new_with_config(c);
}
static uint8_t *read_file(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  long sz = ftell(f);
  fseek(f, 0, SEEK_SET);
  uint8_t *b = malloc(sz > 0 ? sz : 1);
  *n = fread(b, 1, sz, f);
  fclose(f);
  return b;
}

/* ── the loaded records (ABI §2): compiled once per engine, instantiated once per thread ──────────────────────── */
typedef struct {
  int k;                       /* the image's module index: m<k>.wasm */
  wasmtime_module_t *mod;
  int nparams;                 /* its $entry's parameter count; 0 = run at load */
  long long compile_ns;
  int row;                     /* its row R (U2.1: from the shared row word, vr-row-alloc), -1 until one is assigned */
  int recorded;                /* vr-row-record(k, R) called (producer 8 (a)): once, on the loading thread */
  int kernel;                  /* THE KERNEL ROW (U4.4b item 4): a one-defn kernel module, held, called at its own type */
  int kind;                    /* the session stream's kind for it (stream_records): 1 a fn definition, -1 not named */
} rec_t;
static rec_t recs[MAXREC];
static int nrecs;
static pthread_mutex_t rec_mu = PTHREAD_MUTEX_INITIALIZER;

static int entry_params(wasmtime_module_t *m) {
  wasm_exporttype_vec_t ex;
  wasmtime_module_exports(m, &ex);
  int np = -1;
  for (size_t i = 0; i < ex.size; i++) {
    const wasm_name_t *nm = wasm_exporttype_name(ex.data[i]);
    if (nm->size == 6 && !memcmp(nm->data, "$entry", 6)) {
      const wasm_externtype_t *t = wasm_exporttype_type(ex.data[i]);
      if (wasm_externtype_kind(t) == WASM_EXTERN_FUNC)
        np = (int)wasm_functype_params(wasm_externtype_as_functype_const(t))->size;
    }
  }
  wasm_exporttype_vec_delete(&ex);
  return np;
}
/* compile record k from the bytes the image wrote (moved, never read for meaning); -> its slot or -1 */
static int rec_compile_path(const char *path, int k, char **why);
static int rec_compile(int k, char **why) {
  char path[4200];
  snprintf(path, sizeof path, "%s/m%d.wasm", host_dir, k);
  return rec_compile_path(path, k, why);
}
/* … record k from the module at path (a manifest line's, --manifest) */
static int rec_compile_path(const char *path, int k, char **why) {
  pthread_mutex_lock(&rec_mu);
  for (int i = 0; i < nrecs; i++) if (recs[i].k == k) { pthread_mutex_unlock(&rec_mu); return i; }
  pthread_mutex_unlock(&rec_mu);
  size_t n = 0;
  uint8_t *b = read_file(path, &n);
  if (!b) { *why = strdup("no-module-file"); return -1; }
  long long t0 = now_ns();
  wasmtime_module_t *m = NULL;
  wasmtime_error_t *err = wasmtime_module_new(engine, b, n, &m);
  long long t1 = now_ns();
  free(b);
  if (err) { *why = msg_of(err, NULL); wasmtime_error_delete(err); return -1; }
  pthread_mutex_lock(&rec_mu);
  if (nrecs == MAXREC) { pthread_mutex_unlock(&rec_mu); wasmtime_module_delete(m); *why = strdup("too-many-records"); return -1; }
  int i = nrecs++;
  recs[i] = (rec_t){k, m, entry_params(m), t1 - t0, -1, 0, 0, -1};
  pthread_mutex_unlock(&rec_mu);
  return i;
}
/* THE KERNEL RECORD (model-migration U4.4b item 4): the one-defn module THE SESSION's kernel arm wrote into the preopen
 * (toolchain/kernel-onedefn.vs `emit!`: one kernel defn, everything it reaches imported) at <file>, loaded as record k —
 * k is the request's (the session arm names the same k for the publication: a space disjoint from the session's own
 * module indices, chosen by whoever sends the edit). The module's one exported function is the defn, at its OWN type
 * (raw i32 / i64 / f32 / f64 words — not the invoke.d0-d3 ABI); it is held, never run at load. A k already loaded is
 * refused: a redefinition is a new record at a new k, its own row. -> its slot or -1 */
static int kern_compile(const char *file, int k, char **why) {
  pthread_mutex_lock(&rec_mu);
  for (int i = 0; i < nrecs; i++) if (recs[i].k == k) { pthread_mutex_unlock(&rec_mu); *why = strdup("k-in-use"); return -1; }
  pthread_mutex_unlock(&rec_mu);
  char path[8300];
  snprintf(path, sizeof path, "%s/%s", host_dir, file);
  size_t n = 0;
  uint8_t *b = read_file(path, &n);
  if (!b) { *why = strdup("no-module-file"); return -1; }
  long long t0 = now_ns();
  wasmtime_module_t *m = NULL;
  wasmtime_error_t *err = wasmtime_module_new(engine, b, n, &m);
  long long t1 = now_ns();
  free(b);
  if (err) { *why = msg_of(err, NULL); wasmtime_error_delete(err); return -1; }
  /* its one exported function and that function's arity */
  wasm_exporttype_vec_t ex;
  wasmtime_module_exports(m, &ex);
  int np = -1, nf = 0;
  for (size_t i = 0; i < ex.size; i++) {
    const wasm_externtype_t *t = wasm_exporttype_type(ex.data[i]);
    if (wasm_externtype_kind(t) != WASM_EXTERN_FUNC) continue;
    nf++;
    np = (int)wasm_functype_params(wasm_externtype_as_functype_const(t))->size;
  }
  wasm_exporttype_vec_delete(&ex);
  if (nf != 1) { wasmtime_module_delete(m); *why = strdup("not-one-function-export"); return -1; }
  pthread_mutex_lock(&rec_mu);
  if (nrecs == MAXREC) { pthread_mutex_unlock(&rec_mu); wasmtime_module_delete(m); *why = strdup("too-many-records"); return -1; }
  int i = nrecs++;
  recs[i] = (rec_t){k, m, np, t1 - t0, -1, 0, 1, -1};
  pthread_mutex_unlock(&rec_mu);
  return i;
}

/* A store holds one instance per loaded record (THE SESSION's `inst` of eve's bundle, the ABI loads): wasmtime's default
 * store limits (10,000 instances, tables and memories) refused the 10,001st load. MEASURED (2026-11-27, CP31's pair, the
 * 146-source eve stream): a `vs.thread` program's session compile answered `X 6 0 12730 … instance count too high at
 * 10001` for every later install row, so the facade's macros never loaded (`the macro vs.thread/future is not loaded`).
 * The limits are raised for every store this embedder makes; memory and table growth stay unlimited (the default). */
static wasmtime_store_t *store_new(wasm_engine_t *engine) {
  wasmtime_store_t *s = wasmtime_store_new(engine, NULL, NULL);
  wasmtime_store_limiter(s, -1, -1, 1000000, 1000000, 1000000);
  return s;
}

/* ── a thread's instances (ABI §5) ──────────────────────────────────────────────────────────────────────────── */
typedef struct {
  int tid;
  wasmtime_store_t *store;     /* NULL on the session thread: its context is the caller's */
  wasmtime_instance_t image;   /* a worker's own image instance (when the image imports its memory: U2.1's copy) */
  int has_image;
  wasmtime_instance_t inst[MAXREC];
  char have[MAXREC];
} thr_t;

/* a named trap stub (ABI §7): an import nothing in the caller's store exports, trapping with its name when called */
static wasm_trap_t *stub_cb(void *env, wasmtime_caller_t *c, const wasmtime_val_t *a, size_t na, wasmtime_val_t *r,
                            size_t nr) {
  (void)c; (void)a; (void)na; (void)r; (void)nr;
  char m[300];
  int n = snprintf(m, sizeof m, "LEG!%s", (const char *)env);
  return wasmtime_trap_new(m, n);
}

/* ── the image's leg rows (ABI §3): its sealed symbol table (vs/docs/abi.md; `VSYMSEAL` + 44 bytes + the image `VSYM`:
 * nrows @16, rows @20, the pool @32; a row is 24 bytes — key offset u32, key length u16, kind u8 (5 = leg), n u8,
 * function index i32). A leg import `<mod>.<name>` whose row names a function resolves to the image's export
 * `f<index>`. Read, never interpreted: the binding is the table's, the embedder only moves the index. ── */
typedef struct { char key[32]; int fi; } leg_t;
static leg_t legs[512];
static int nlegs;
/* THE THREAD IDS (Act 5 BUILD 3b, X3a / D5-57 U10 (1)): the four setters the mesh hosts call on every worker, located
 * the way a leg is — by their rows in the image's table (the link writes an override row for each, bake.vs
 * host-kernel-exports), the index an export `f<i>` of the session image. -1: the table names none. */
static const char *const SETTERS[4] = {"vec_set_current_thread_id", "vec_transient_set_current_thread_id",
                                       "sarr_set_current_thread_id", "alloc_set_current_thread_id"};
static int setter_fi[4] = {-1, -1, -1, -1};
/* the image's defined-function rows (kind 3): a member the cut exports only by index (`vr-row-alloc` -> f<i>) is
 * reached by its row's function index, the same exact-name rule as a leg's */
typedef struct { char *key; int fi; } fnrow_t;
static fnrow_t *fnrows;
static int nfnrows;
static void read_symtab(const char *path) {
  size_t n = 0;
  uint8_t *d = read_file(path, &n);
  if (!d) return;
  size_t o = (n >= 8 && !memcmp(d, "VSYMSEAL", 8)) ? 52 : 0;
  uint8_t *img = d + o;
  if (n < o + 36 || memcmp(img, "VSYM", 4)) { free(d); return; }
  uint32_t nrows, roff, poff;
  memcpy(&nrows, img + 16, 4);
  memcpy(&roff, img + 20, 4);
  memcpy(&poff, img + 32, 4);
  for (uint32_t i = 0; i < nrows && nlegs < 512; i++) {
    const uint8_t *r = img + roff + 24 * i;
    if ((size_t)(r - d) + 24 > n) continue;
    uint32_t ko;
    uint16_t kl;
    int32_t fi;
    memcpy(&ko, r, 4);
    memcpy(&kl, r + 4, 2);
    memcpy(&fi, r + 8, 4);
    /* the thread-id setters (X3a), matched by name on any row before the kind filters below */
    if (fi >= 0)
      for (int s = 0; s < 4; s++)
        if (kl == strlen(SETTERS[s]) && !memcmp(img + poff + ko, SETTERS[s], kl)) setter_fi[s] = fi;
    if (r[6] == 3) {
      if (fi >= 0) {
        fnrows = realloc(fnrows, sizeof *fnrows * (nfnrows + 1));
        fnrows[nfnrows].key = strndup((const char *)img + poff + ko, kl);
        fnrows[nfnrows++].fi = fi;
      }
      continue;
    }
    if (r[6] != 5) continue;
    if (fi < 0 || kl >= sizeof legs[0].key) continue;
    memcpy(legs[nlegs].key, img + poff + ko, kl);
    legs[nlegs].key[kl] = 0;
    legs[nlegs++].fi = fi;
  }
  free(d);
}
static int leg_index(const char *full) {
  for (int i = 0; i < nlegs; i++) if (!strcmp(legs[i].key, full)) return legs[i].fi;
  return -1;
}
/* an export of this thread's image instance: the caller's on the session thread, a worker's own image otherwise */
static int img_export1(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, const char *name,
                       wasmtime_extern_t *out) {
  if (caller) return wasmtime_caller_export_get(caller, name, strlen(name), out);
  if (th->has_image) return wasmtime_instance_export_get(cx, &th->image, name, strlen(name), out);
  return 0;
}
static int img_export(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, const char *name,
                      wasmtime_extern_t *out) {
  if (img_export1(th, cx, caller, name, out)) return 1;
  for (int i = 0; i < nfnrows; i++)
    if (!strcmp(fnrows[i].key, name)) {
      char f[24];
      snprintf(f, sizeof f, "f%d", fnrows[i].fi);
      return img_export1(th, cx, caller, f, out);
    }
  return 0;
}
/* ── THE IMAGE LOADER'S ROWS (program_runtime.vs, appended for image-runner unit 1 and blocker 4; ABI §3 "a leaf global"
 * and §4.5) — vs-embed-native.c's load_leaf / load_name over the C API. The host moves bytes and calls; every decision
 * is the image's. Each answers 1 done, 0 the image carries no such rows (an image linked before them), -1 a call
 * failed (*why). ── */
/* the image's function `name` called with na i32 words -> 1 (its i32 answer in *out), 0 no such function, -1 failed */
static int img_call_i32(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, const char *name,
                        const int32_t *a, size_t na, int32_t *out, char **why) {
  wasmtime_extern_t f;
  if (!img_export(th, cx, caller, name, &f) || f.kind != WASMTIME_EXTERN_FUNC) return 0;
  wasmtime_val_t av[4], rv[1];
  for (size_t i = 0; i < na && i < 4; i++) { av[i].kind = WASMTIME_I32; av[i].of.i32 = a[i]; }
  wasm_trap_t *trap = NULL;
  wasmtime_error_t *err = wasmtime_func_call(cx, &f.of.func, av, na, rv, 1, &trap);
  if (err || trap) {
    *why = msg_of(err, trap);
    if (err) wasmtime_error_delete(err);
    if (trap) wasm_trap_delete(trap);
    return -1;
  }
  if (out) *out = rv[0].of.i32;
  return 1;
}
/* text interned by the image: ThreadUnsafeLoadScratch(n) -> a block of this thread's, the text written whole, then
 * vs.load.intern(block, n) -> the leaf (the block freed by the image) */
static int load_leaf(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, const char *text, size_t len,
                     int32_t *leaf, char **why) {
  wasmtime_extern_t probe;
  if (!img_export(th, cx, caller, "vs.load.intern", &probe)) return 0;
  int32_t n = (int32_t)len, at = 0;
  int got = img_call_i32(th, cx, caller, "ThreadUnsafeLoadScratch", &n, 1, &at, why);
  if (got <= 0) return got;
  if ((uint32_t)at < 65536 || (uint64_t)(uint32_t)at + len > wasmtime_sharedmemory_data_size(shm)) {
    char m[120];
    snprintf(m, sizeof m, "ThreadUnsafeLoadScratch(%zu) answered %u: out of bounds", len, (uint32_t)at);
    *why = strdup(m);
    return -1;
  }
  memcpy(wasmtime_sharedmemory_data(shm) + (uint32_t)at, text, len);
  int32_t b[2] = {at, (int32_t)len};
  return img_call_i32(th, cx, caller, "vs.load.intern", b, 2, leaf, why);
}
/* THE NAMING and THE ARMS of a loaded fn record, before its load (blocker 4, fixes 1 and 2): record k (raw, the k its
 * vr-row-record will carry) is the fn definition `name`, with the arm count `arm` the record names (arity + 64,
 * | 65536 a rest def) — what THE SESSION's $rec_add and $rowarity do when they compile it */
static int load_name(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, int k, const char *name, int32_t arm,
                     char **why) {
  wasmtime_extern_t probe;
  if (!img_export(th, cx, caller, "vs.load.rowname", &probe) || !img_export(th, cx, caller, "vs.load.rowarity", &probe))
    return 0;
  int32_t leaf = 0;
  int got = load_leaf(th, cx, caller, name, strlen(name), &leaf, why);
  if (got <= 0) return got;
  int32_t a[2] = {k, leaf}, b[2] = {k, arm};
  got = img_call_i32(th, cx, caller, "vs.load.rowname", a, 2, NULL, why);
  if (got <= 0) return got;
  return img_call_i32(th, cx, caller, "vs.load.rowarity", b, 2, NULL, why);
}
/* instantiate record slot ri in a store: each import by its exact name (ABI §3) — env.memory the session's memory;
 * `c.<name>` the image's export `<name>` (U2.1's by-index members f<i> g<i> t<i> and tbl); any other `<mod>.<name>`
 * the image's export of that whole name; a function nothing exports a trap stub named LEG!<mod>.<name>; anything else
 * nothing exports refuses the load. */
static int rec_instantiate(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, int ri,
                           wasmtime_instance_t *out, int *nstub, char **why) {
  wasm_importtype_vec_t im;
  wasmtime_module_imports(recs[ri].mod, &im);
  wasmtime_extern_t *ex = calloc(im.size ? im.size : 1, sizeof *ex);
  int ok = 1;
  *nstub = 0;
  for (size_t i = 0; i < im.size && ok; i++) {
    const wasm_name_t *mn = wasm_importtype_module(im.data[i]), *nn = wasm_importtype_name(im.data[i]);
    const wasm_externtype_t *t = wasm_importtype_type(im.data[i]);
    char full[300];
    snprintf(full, sizeof full, "%.*s.%.*s", (int)mn->size, mn->data, (int)nn->size, nn->data);
    wasm_externkind_t kind = wasm_externtype_kind(t);
    if (kind == WASM_EXTERN_MEMORY && !strcmp(full, "env.memory")) {
      ex[i].kind = WASMTIME_EXTERN_SHAREDMEMORY;
      ex[i].of.sharedmemory = shm;
      continue;
    }
    /* THE LOADER RULE (vs-caps.h; release gate G9): a leaf naming a host-bound name binds only under a grant that holds
     * its capabilities — checked before any binding, so no image export of the same name passes it */
    if (mn->size == 1 && mn->data[0] == 'l' && vs_caps_refuse(nn->data, nn->size, why)) { ok = 0; continue; }
    const char *look = (mn->size == 1 && mn->data[0] == 'c') ? full + 2 : full;
    wasmtime_extern_t got;
    if (img_export(th, cx, caller, look, &got)) {
      ex[i] = got;
      continue;
    }
    /* a KERNEL record's imports (kernel-onedefn's names; U4.4b item 4): a global `g.<port-ns>/<g>` is the image's export
     * `g:<port-ns>/<g>`, a tag `t.<port-ns>/<t>` its `t:<port-ns>/<t>` (U2.3's A-LINK (i) exports them in `:redef` links), a
     * table `env.<name>` its export `<name>`; a function `<mod>.<f>` — a ks shim `kernel.<f>`, a port callee
     * `k.<port-ns>/<f>`, a callee the port imports `<its module>.<f>` — the image's function row (kind 3) keyed by the
     * FIELD <f>: the link's own binding of a kernel name (bake.vs host-kernel-exports today; A-LINK (i)'s kernel member
     * rows), the exact-name rule, never an index guessed. Nothing found: a function is a named stub (§7), a global, tag or
     * table refuses the load. */
    if (recs[ri].kernel) {
      char fld[300];
      snprintf(fld, sizeof fld, "%.*s", (int)nn->size, nn->data);
      char alt[310];
      const char *pick = NULL;
      if (kind == WASM_EXTERN_GLOBAL && mn->size == 1 && mn->data[0] == 'g') { snprintf(alt, sizeof alt, "g:%s", fld); pick = alt; }
      else if (kind == WASM_EXTERN_TAG && mn->size == 1 && mn->data[0] == 't') { snprintf(alt, sizeof alt, "t:%s", fld); pick = alt; }
      else if (kind == WASM_EXTERN_TABLE || kind == WASM_EXTERN_FUNC) pick = fld;
      if (pick && img_export(th, cx, caller, pick, &got)) {
        ex[i] = got;
        continue;
      }
    }
    int fi = leg_index(full);
    char fn[24];
    snprintf(fn, sizeof fn, "f%d", fi);
    if (fi >= 0 && img_export(th, cx, caller, fn, &got)) {
      ex[i] = got;
      continue;
    }
    /* a leaf global `l.<leaf>` (THE LEAF RELOCATION, ABI §3): its text, the import's field name, interned by the image;
     * the import an immutable i32 global holding the leaf. An image without the rows refuses it, as before */
    if (kind == WASM_EXTERN_GLOBAL && mn->size == 1 && mn->data[0] == 'l') {
      int32_t leaf = 0;
      int lg = load_leaf(th, cx, caller, nn->data, nn->size, &leaf, why);
      if (lg < 0) { ok = 0; continue; }
      if (lg) {
        wasmtime_val_t v = {.kind = WASMTIME_I32, .of.i32 = leaf};
        wasm_globaltype_t *gt = wasm_globaltype_new(wasm_valtype_new_i32(), WASM_CONST);
        wasmtime_error_t *ge = wasmtime_global_new(cx, gt, &v, &ex[i].of.global);
        wasm_globaltype_delete(gt);
        if (ge) { *why = msg_of(ge, NULL); wasmtime_error_delete(ge); ok = 0; continue; }
        ex[i].kind = WASMTIME_EXTERN_GLOBAL;
        continue;
      }
    }
    if (kind == WASM_EXTERN_FUNC) {
      wasmtime_func_new(cx, wasm_externtype_as_functype_const(t), stub_cb, strdup(full), free, &ex[i].of.func);
      ex[i].kind = WASMTIME_EXTERN_FUNC;
      (*nstub)++;
      continue;
    }
    char m[340];
    snprintf(m, sizeof m, "UNRESOLVED!%s", full);
    *why = strdup(m);
    ok = 0;
  }
  if (ok) {
    wasm_trap_t *trap = NULL;
    wasmtime_error_t *err = wasmtime_instance_new(cx, recs[ri].mod, ex, im.size, out, &trap);
    if (err || trap) {
      *why = msg_of(err, trap);
      ok = 0;
      if (err) wasmtime_error_delete(err);
      if (trap) wasm_trap_delete(trap);
    }
  }
  free(ex);
  wasm_importtype_vec_delete(&im);
  return ok;
}
static int32_t last_exn_word;             /* the word the last VS throw carried (with_exn), 0 when none */
/* a VS throw out of a record (the image's tag t0, one i32): the word it carries, appended to the row — the embedder
 * names it, the image's own report (program/tripstr) renders it */
static char *with_exn(wasmtime_context_t *cx, char *m) {
  wasmtime_exnref_t ex;
  if (!wasmtime_context_take_exception(cx, &ex)) return m;
  wasmtime_val_t v = {0};
  char *o = malloc(strlen(m) + 48 + 420);
  if (wasmtime_exnref_field_count(cx, &ex) > 0 && !wasmtime_exnref_field(cx, &ex, 0, &v) && v.kind == WASMTIME_I32) {
    /* a diagnostic only: when the word's bytes read as a string leaf (length @16, bytes @24, printable), its text */
    char tx[412] = "";
    uint32_t w = (uint32_t)v.of.i32, len;
    const uint8_t *mem = shm ? wasmtime_sharedmemory_data(shm) : NULL;
    size_t msz = shm ? wasmtime_sharedmemory_data_size(shm) : 0;
    if (mem && w > 65535 && (size_t)w + 24 <= msz) {
      memcpy(&len, mem + w + 16, 4);
      int ok = len > 0 && len <= 400 && (size_t)w + 24 + len <= msz;
      for (uint32_t i = 0; ok && i < len; i++) ok = mem[w + 24 + i] >= 32 && mem[w + 24 + i] < 127;
      if (ok) { memcpy(tx, " text=", 6); memcpy(tx + 6, mem + w + 24, len); tx[6 + len] = 0; }
    }
    sprintf(o, "%s word=%d%s", m, v.of.i32, tx);
    last_exn_word = v.of.i32;
  } else
    sprintf(o, "%s", m);
  wasmtime_exnref_unroot(&ex);
  free(m);
  return o;
}
static int get_entry(wasmtime_context_t *cx, wasmtime_instance_t *in, wasmtime_func_t *f) {
  wasmtime_extern_t e;
  if (!wasmtime_instance_export_get(cx, in, "$entry", 6, &e) || e.kind != WASMTIME_EXTERN_FUNC) return 0;
  *f = e.of.func;
  return 1;
}
/* U2.1's table rows (ABI §4): a record exporting invoke.d0…d3, on a thread whose image exports `tbl` — its row R
 * comes once from the image's `vr-row-alloc(base)` (the shared row word, slab cell 664; base = tbl's minimum / 4, the
 * image's own rows), then this thread's tbl grows to ≥ 4R+4 and 4R…4R+3 take the record's entries. -> 1 if filled.
 * Not exercised against builder 84f500c18547ac32: it exports no tbl, no vr-row-alloc, and no record exports invoke.d*. */
static int table_fill(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, int id, int ri) {
  wasmtime_extern_t tbl, d0;
  if (!wasmtime_instance_export_get(cx, &th->inst[ri], "invoke.d0", 9, &d0)) return 0;
  if (!img_export(th, cx, caller, "tbl", &tbl) || tbl.kind != WASMTIME_EXTERN_TABLE) {
    row("X %d %d %d 0 0 0 load no-tbl", id, th->tid, recs[ri].k);
    return 0;
  }
  pthread_mutex_lock(&rec_mu);
  if (recs[ri].row < 0) {
    wasmtime_extern_t alloc;
    if (img_export(th, cx, caller, "vr-row-alloc", &alloc) && alloc.kind == WASMTIME_EXTERN_FUNC) {
      wasm_tabletype_t *tt = wasmtime_table_type(cx, &tbl.of.table);
      wasmtime_val_t a = {.kind = WASMTIME_I32, .of.i32 = (int32_t)(wasm_tabletype_limits(tt)->min / 4)}, r;
      wasm_tabletype_delete(tt);
      wasm_trap_t *trap = NULL;
      wasmtime_error_t *err = wasmtime_func_call(cx, &alloc.of.func, &a, 1, &r, 1, &trap);
      if (!err && !trap) recs[ri].row = r.of.i32;
      if (err) wasmtime_error_delete(err);
      if (trap) wasm_trap_delete(trap);
    }
  }
  int R = recs[ri].row;
  pthread_mutex_unlock(&rec_mu);
  if (R < 0) { row("X %d %d %d 0 0 0 load no-row", id, th->tid, recs[ri].k); return 0; }
  uint64_t need = 4 * (uint64_t)R + 4, have = wasmtime_table_size(cx, &tbl.of.table), prev;
  if (have < need) {
    wasmtime_val_t null = {.kind = WASMTIME_FUNCREF};
    wasmtime_funcref_set_null(&null.of.funcref);
    wasmtime_error_t *err = wasmtime_table_grow(cx, &tbl.of.table, need - have, &null, &prev);
    if (err) { char *m = msg_of(err, NULL); row("X %d %d %d 0 0 0 load grow %s", id, th->tid, recs[ri].k, m); free(m); return 0; }
  }
  for (int j = 0; j < 4; j++) {
    char nm[16];
    snprintf(nm, sizeof nm, "invoke.d%d", j);
    wasmtime_extern_t e;
    if (!wasmtime_instance_export_get(cx, &th->inst[ri], nm, strlen(nm), &e) || e.kind != WASMTIME_EXTERN_FUNC) continue;
    wasmtime_val_t v = {.kind = WASMTIME_FUNCREF, .of.funcref = e.of.func};
    wasmtime_error_t *err = wasmtime_table_set(cx, &tbl.of.table, 4 * (uint64_t)R + j, &v);
    if (err) { char *m = msg_of(err, NULL); row("X %d %d %d 0 0 0 load set %s", id, th->tid, recs[ri].k, m); free(m); return 0; }
  }
  /* THE LOADED-RECORD REGISTRY's entry (ABI §4.4; U2.3 producer 8 (a)): k -> R, recorded once by the image's
   * `vr-row-record(k, R) -> i32` (R recorded — the contract agreed with U2.3, program_runtime.vs `prog:vr-row-record`; any
   * other answer refused: an X row, the load kept), on the loading thread, after this
   * thread's tbl holds the row and before any later module of the request runs — so a def's form record (which
   * publishes by k) finds it. An image without the export: skipped, said once on stderr. */
  if (!recs[ri].recorded) {
    static int said_absent;
    wasmtime_extern_t rr;
    recs[ri].recorded = 1;
    if (img_export(th, cx, caller, "vr-row-record", &rr) && rr.kind == WASMTIME_EXTERN_FUNC) {
      wasmtime_val_t a2[2] = {{.kind = WASMTIME_I32, .of.i32 = recs[ri].k}, {.kind = WASMTIME_I32, .of.i32 = R}}, r1;
      wasm_trap_t *trap = NULL;
      wasmtime_error_t *err = wasmtime_func_call(cx, &rr.of.func, a2, 2, &r1, 1, &trap);
      if (err || trap) {
        char *m = with_exn(cx, msg_of(err, trap));
        row("X %d %d %d 0 0 0 load row-record %s", id, th->tid, recs[ri].k, m);
        free(m);
        if (err) wasmtime_error_delete(err);
        if (trap) wasm_trap_delete(trap);
      } else if (r1.of.i32 != R) row("X %d %d %d 0 0 0 load row-record %d", id, th->tid, recs[ri].k, r1.of.i32);
    } else if (!said_absent) {
      said_absent = 1;
      fprintf(stderr, "vs-embed: image exports no vr-row-record — loaded rows unrecorded (producer 8 (a) off)\n");
    }
  }
  return 1;
}
/* the one exported function of instance in (a kernel record's defn) */
static int kern_func(wasmtime_context_t *cx, wasmtime_instance_t *in, wasmtime_func_t *f) {
  char *nm;
  size_t nl;
  wasmtime_extern_t e;
  for (size_t i = 0; wasmtime_instance_export_nth(cx, in, i, &nm, &nl, &e); i++)
    if (e.kind == WASMTIME_EXTERN_FUNC) { *f = e.of.func; return 1; }
  return 0;
}
/* THE KERNEL ROW (U4.4b item 4; STATUS 2026-10-31 5:30 PM change list (4)): kernel record ri's row R — once, from the
 * image's `vr-row-alloc(base)` (the shared row word, as a corpus record's: one row space, so a cid names one row) — then
 * this thread's tbl grown to ≥ 4R+4 and entry 4R+0 set to the defn AT ITS OWN TYPE (4R+1..3 stay null: a kernel Var's
 * value is called only by THE KERNEL CELL's prologue, call_indirect 4R+0 at the function's type — A-LINK (i)). Then, on
 * the loading thread, once: `vr-row-record(k, R)` — the loaded-record registry's entry (ABI §4.4: "\x01rr:"<k> -> R) and
 * THE PUBLICATION when THE SESSION named record k (program-runtime lr_publish: `vr-set(name, clo0(R))`, then redef_arm's
 * cell 0 -> Var CAS; the name comes from the session's kernel arm, `__vs-kernel-rowname`, never from this embedder).
 * -> 1 if filled. */
static int kern_fill(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, int id, int ri) {
  wasmtime_extern_t tbl;
  wasmtime_func_t fn;
  if (!kern_func(cx, &th->inst[ri], &fn)) { row("X %d %d %d 0 0 0 load no-function-export", id, th->tid, recs[ri].k); return 0; }
  if (!img_export(th, cx, caller, "tbl", &tbl) || tbl.kind != WASMTIME_EXTERN_TABLE) {
    row("X %d %d %d 0 0 0 load no-tbl", id, th->tid, recs[ri].k);
    return 0;
  }
  pthread_mutex_lock(&rec_mu);
  if (recs[ri].row < 0) {
    wasmtime_extern_t alloc;
    if (img_export(th, cx, caller, "vr-row-alloc", &alloc) && alloc.kind == WASMTIME_EXTERN_FUNC) {
      wasm_tabletype_t *tt = wasmtime_table_type(cx, &tbl.of.table);
      wasmtime_val_t a = {.kind = WASMTIME_I32, .of.i32 = (int32_t)(wasm_tabletype_limits(tt)->min / 4)}, r;
      wasm_tabletype_delete(tt);
      wasm_trap_t *trap = NULL;
      wasmtime_error_t *err = wasmtime_func_call(cx, &alloc.of.func, &a, 1, &r, 1, &trap);
      if (!err && !trap) recs[ri].row = r.of.i32;
      if (err) wasmtime_error_delete(err);
      if (trap) wasm_trap_delete(trap);
    }
  }
  int R = recs[ri].row;
  pthread_mutex_unlock(&rec_mu);
  if (R < 0) { row("X %d %d %d 0 0 0 load no-row", id, th->tid, recs[ri].k); return 0; }
  uint64_t need = 4 * (uint64_t)R + 4, have = wasmtime_table_size(cx, &tbl.of.table), prev;
  if (have < need) {
    wasmtime_val_t null = {.kind = WASMTIME_FUNCREF};
    wasmtime_funcref_set_null(&null.of.funcref);
    wasmtime_error_t *err = wasmtime_table_grow(cx, &tbl.of.table, need - have, &null, &prev);
    if (err) { char *m = msg_of(err, NULL); row("X %d %d %d 0 0 0 load grow %s", id, th->tid, recs[ri].k, m); free(m); return 0; }
  }
  wasmtime_val_t v = {.kind = WASMTIME_FUNCREF, .of.funcref = fn};
  wasmtime_error_t *err = wasmtime_table_set(cx, &tbl.of.table, 4 * (uint64_t)R, &v);
  if (err) { char *m = msg_of(err, NULL); row("X %d %d %d 0 0 0 load set %s", id, th->tid, recs[ri].k, m); free(m); return 0; }
  if (!recs[ri].recorded && th->tid == 0) {
    wasmtime_extern_t rr;
    recs[ri].recorded = 1;
    if (img_export(th, cx, caller, "vr-row-record", &rr) && rr.kind == WASMTIME_EXTERN_FUNC) {
      wasmtime_val_t a2[2] = {{.kind = WASMTIME_I32, .of.i32 = recs[ri].k}, {.kind = WASMTIME_I32, .of.i32 = R}}, r1;
      wasm_trap_t *trap = NULL;
      err = wasmtime_func_call(cx, &rr.of.func, a2, 2, &r1, 1, &trap);
      if (err || trap) {
        char *m = with_exn(cx, msg_of(err, trap));
        row("X %d %d %d 0 0 0 load row-record %s", id, th->tid, recs[ri].k, m);
        free(m);
        if (err) wasmtime_error_delete(err);
        if (trap) wasm_trap_delete(trap);
      } else if (r1.of.i32 != R) row("X %d %d %d 0 0 0 load row-record %d", id, th->tid, recs[ri].k, r1.of.i32);
    }
  }
  return 1;
}
/* a call of kernel record ri THROUGH ITS ROW: tbl entry 4R+0 of this thread's table (the entry THE KERNEL CELL's prologue
 * reaches), its own type's params from the words (an i64 param takes the word sign-extended), -> R row (the first result
 * as a word: an i64 truncated, an f32/f64 as its integer part — a diagnostic; the gate's defns answer i32) */
static void kcall_on(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, int id, int ri, int argc, const int32_t *argv) {
  if (!th->have[ri] || recs[ri].row < 0) { row("X %d %d %d 0 0 0 kcall not-loaded-on-thread", id, th->tid, recs[ri].k); return; }
  wasmtime_extern_t tbl;
  if (!img_export(th, cx, caller, "tbl", &tbl) || tbl.kind != WASMTIME_EXTERN_TABLE) { row("X %d %d %d 0 0 0 kcall no-tbl", id, th->tid, recs[ri].k); return; }
  wasmtime_val_t e;
  if (!wasmtime_table_get(cx, &tbl.of.table, 4 * (uint64_t)recs[ri].row, &e) || e.kind != WASMTIME_FUNCREF || wasmtime_funcref_is_null(&e.of.funcref)) {
    row("X %d %d %d 0 0 0 kcall empty-row %d", id, th->tid, recs[ri].k, recs[ri].row);
    return;
  }
  wasm_functype_t *ft = wasmtime_func_type(cx, &e.of.funcref);
  const wasm_valtype_vec_t *ps = wasm_functype_params(ft), *rs = wasm_functype_results(ft);
  size_t np = ps->size, nr = rs->size;
  wasmtime_val_t a[MAXARG], r[4];
  if ((int)np != argc || np > MAXARG || nr > 4) { wasm_functype_delete(ft); row("X %d %d %d 0 0 0 kcall arity %zu", id, th->tid, recs[ri].k, np); return; }
  for (size_t i = 0; i < np; i++) {
    wasm_valkind_t k = wasm_valtype_kind(ps->data[i]);
    if (k == WASM_I64) { a[i].kind = WASMTIME_I64; a[i].of.i64 = argv[i]; }
    else if (k == WASM_F64) { a[i].kind = WASMTIME_F64; a[i].of.f64 = argv[i]; }
    else if (k == WASM_F32) { a[i].kind = WASMTIME_F32; a[i].of.f32 = (float)argv[i]; }
    else { a[i].kind = WASMTIME_I32; a[i].of.i32 = argv[i]; }
  }
  wasm_functype_delete(ft);
  wasm_trap_t *trap = NULL;
  long long t0 = now_ns();
  wasmtime_error_t *err = wasmtime_func_call(cx, &e.of.funcref, a, np, r, nr, &trap);
  long long t1 = now_ns();
  if (err || trap) {
    char *m = with_exn(cx, msg_of(err, trap));
    row("X %d %d %d %lld 0 0 kcall %s", id, th->tid, recs[ri].k, (t1 - t0), m);
    free(m);
    if (err) wasmtime_error_delete(err);
    if (trap) wasm_trap_delete(trap);
    return;
  }
  long long w = 0;
  if (nr) w = r[0].kind == WASMTIME_I32 ? r[0].of.i32 : r[0].kind == WASMTIME_I64 ? r[0].of.i64
            : r[0].kind == WASMTIME_F64 ? (long long)r[0].of.f64 : r[0].kind == WASMTIME_F32 ? (long long)r[0].of.f32 : 0;
  /* R <id> <thread> <k> <result word> <call ns> <row> kernel */
  row("R %d %d %d %lld %lld %d kernel", id, th->tid, recs[ri].k, w, (t1 - t0), recs[ri].row);
}
static int32_t last_form_value;          /* the last form record's $entry answer on the session thread */
static int last_form_ran;
/* the request's FIRST trapped form record: the answer, so a throw early in a stream is not hidden by later forms that
 * ran (MEASURED 2026-11-23: eve's install ran 547 trapped statements and answered E only when the LAST module trapped —
 * java/lang/Math.vs at the closure's end, its register-class! the stream's final form) */
static int32_t first_trap_value;
static int first_trapped;
/* a load on one thread: instantiate, then run a zero-parameter $entry (THE LINK's _start order: a def's publication
 * runs at load; a fn's module is held, never run) */
static void load_on(thr_t *th, wasmtime_context_t *cx, wasmtime_caller_t *caller, int id, int ri) {
  if (th->have[ri]) return;
  int nstub = 0;
  char *why = NULL;
  long long t0 = now_ns();
  if (!rec_instantiate(th, cx, caller, ri, &th->inst[ri], &nstub, &why)) {
    row("X %d %d %d 0 0 0 load %s", id, th->tid, recs[ri].k, why);
    free(why);
    return;
  }
  long long t1 = now_ns();
  th->have[ri] = 1;
  int filled = recs[ri].kernel ? kern_fill(th, cx, caller, id, ri) : table_fill(th, cx, caller, id, ri);
  const char *st = "held";
  char *tw = NULL;
  long long t2 = t1;
  /* a form record runs once, on the loading thread (the session's); every other thread holds its instance. A record the
   * session's stream names a fn definition (kind 1) is held whatever its $entry's parameter count — a zero-arity defn
   * and a lifted zero-arity closure (a `try` body's thunk) are fns, never run at load (ABI §2's named exception, §10).
   * MEASURED before (Act 3 Lane E, probe a63ab7aa, m7 request 21): `(try (throw (ex-info "b" {})) (catch :default e
   * 2))` ran its thunk record clo-22052bd8662c72e2 at load — `L 21 0 23 … 0:ran-trapped thrown Wasm exception … text=P`
   * (the ex-info map's bytes read as a string) — where d21.rec names record 23 kind 1. Only the parameter count is read
   * when no stream names the record (the window: kind -1). A kernel record is held, never run (U4.4b item 4). */
  if (recs[ri].nparams == 0 && recs[ri].kind != 1 && recs[ri].kind != 5 && th->tid == 0 && !recs[ri].kernel) {
    wasmtime_func_t f;
    get_entry(cx, &th->inst[ri], &f);
    wasmtime_val_t res[1];
    wasm_trap_t *trap = NULL;
    wasmtime_error_t *err = wasmtime_func_call(cx, &f, NULL, 0, res, 1, &trap);
    t2 = now_ns();
    if (err || trap) {
      last_exn_word = 0;
      tw = with_exn(cx, msg_of(err, trap));
      st = "ran-trapped";
      /* VS_EMBED_TRAP_TRACE=1: a loaded record's trap's frames too, as the image's (below): `T <depth> <func index>
         <module offset> <module name> <func name>` on stderr — a diagnostic, nothing is decided from them. MEASURED
         before: a session record's `unreachable` (rest_flavor.vs `linked` row 7) reported no frame at all */
      if (trap && getenv("VS_EMBED_TRAP_TRACE") && getenv("VS_EMBED_TRAP_TRACE")[0] == '1') {
        wasm_frame_vec_t fr;
        wasm_trap_trace(trap, &fr);
        for (size_t i = 0; i < fr.size && i < 64; i++) {
          const wasm_name_t *mn = wasmtime_frame_module_name(fr.data[i]), *fn = wasmtime_frame_func_name(fr.data[i]);
          fprintf(stderr, "vs-embed: T %zu %u %zu %.*s %.*s\n", i, wasm_frame_func_index(fr.data[i]),
                  wasm_frame_module_offset(fr.data[i]),
                  mn && mn->size ? (int)mn->size : 1, mn && mn->size ? mn->data : "-",
                  fn && fn->size ? (int)fn->size : 1, fn && fn->size ? fn->data : "-");
        }
        wasm_frame_vec_delete(&fr);
      }
      /* a VS throw (model-migration U2.4 K2, R8): the answer is its word with the high bit set — the delta's `run` answers
       * a caught throw so (serve_frame's link flavor), and THE SESSION writes it as an E row of stage 5 with the image's
       * own report of it (boot.vs ses_exec, program/tripstr). A trap that carries no word (unreachable, a stack
       * overflow) answers as before. */
      if (last_exn_word > 65535) {
        last_form_value = (int32_t)((uint32_t)last_exn_word | 0x80000000u); last_form_ran = 1;
        if (!first_trapped) { first_trapped = 1; first_trap_value = last_form_value; }
      }
    }
    else { st = "ran"; last_form_value = res[0].of.i32; last_form_ran = 1; }
    if (err) wasmtime_error_delete(err);
    if (trap) wasm_trap_delete(trap);
  }
  /* L <id> <thread> <k> <compile us> <instantiate us> <stubs> <arity>:<status>[ <trap>] [row=<R>][ kernel] */
  char rw[40] = "";
  if (filled) snprintf(rw, sizeof rw, " row=%d%s", recs[ri].row, recs[ri].kernel ? " kernel" : "");
  row("L %d %d %d %lld %lld %d %d:%s%s%s%s", id, th->tid, recs[ri].k, recs[ri].compile_ns / 1000, (t1 - t0) / 1000,
      nstub, recs[ri].nparams, st, tw ? " " : "", tw ? tw : "", rw);
  (void)t2;
  free(tw);
}
static void call_on(thr_t *th, wasmtime_context_t *cx, int id, int ri, int argc, const int32_t *argv) {
  if (!th->have[ri]) { row("X %d %d %d 0 0 0 call not-loaded-on-thread", id, th->tid, recs[ri].k); return; }
  wasmtime_func_t f;
  if (!get_entry(cx, &th->inst[ri], &f)) { row("X %d %d %d 0 0 0 call no-$entry", id, th->tid, recs[ri].k); return; }
  wasmtime_val_t a[MAXARG], r[1];
  for (int i = 0; i < argc; i++) { a[i].kind = WASMTIME_I32; a[i].of.i32 = argv[i]; }
  wasm_trap_t *trap = NULL;
  long long t0 = now_ns();
  wasmtime_error_t *err = wasmtime_func_call(cx, &f, a, argc, r, 1, &trap);
  long long t1 = now_ns();
  if (err || trap) {
    char *m = with_exn(cx, msg_of(err, trap));
    row("X %d %d %d %lld 0 0 call %s", id, th->tid, recs[ri].k, (t1 - t0), m);
    free(m);
    if (err) wasmtime_error_delete(err);
    if (trap) wasm_trap_delete(trap);
    return;
  }
  /* R <id> <thread> <k> <result word> <call ns> 0 - */
  row("R %d %d %d %d %lld 0 -", id, th->tid, recs[ri].k, r[0].of.i32, (t1 - t0));
}

/* ── jobs: work a thread runs in its own store (the session thread: at its read point) ─────────────────────────── */
typedef struct job {
  int op;                      /* 1 load · 2 call · 3 quit · 4 publish the thread's ids · 5 kcall (a kernel record's row) */
  int id, ri, argc;
  int32_t argv[MAXARG];
  int done;
  struct job *next;
} job_t;
typedef struct {
  pthread_mutex_t mu;
  pthread_cond_t cv, done_cv;
  job_t *head, *tail;
} jq_t;
static void jq_init(jq_t *q) {
  pthread_mutex_init(&q->mu, NULL);
  pthread_cond_init(&q->cv, NULL);
  pthread_cond_init(&q->done_cv, NULL);
  q->head = q->tail = NULL;
}
static void jq_push_wait(jq_t *q, job_t *j, pthread_cond_t *extra_wake) {
  pthread_mutex_lock(&q->mu);
  j->next = NULL;
  if (q->tail) q->tail->next = j; else q->head = j;
  q->tail = j;
  pthread_cond_broadcast(&q->cv);
  if (extra_wake) pthread_cond_broadcast(extra_wake);
  while (!j->done) pthread_cond_wait(&q->done_cv, &q->mu);
  pthread_mutex_unlock(&q->mu);
}
static job_t *jq_take_locked(jq_t *q) {
  job_t *j = q->head;
  if (j) { q->head = j->next; if (!q->head) q->tail = NULL; }
  return j;
}

/* ── the session thread: the image, its fd 0, its stdout ──────────────────────────────────────────────────────── */
static thr_t session_thr;
static jq_t sjq;                              /* session jobs; its mutex also guards the input buffer */
static uint8_t *inbuf;
static size_t in_len, in_cap, in_off;
static int in_closed;
static wasmtime_extern_t orig_fd_read;
static int image_exit = -1;

/* the image's rows: through to our stdout, and watched for the request's terminal row */
static pthread_mutex_t rows_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t rows_cv = PTHREAD_COND_INITIALIZER;
/* THE ROW'S LINE: grown to the row (vs-embed-native.c's twin, where the measured cut is written down). It was
 * `char linebuf[1 << 16]`, and a byte past 65,535 was dropped with no word. A row is now passed on whole at any length;
 * with no memory for it the run ends by name, it is never cut. (`--repl`'s capture in row() still holds a row to its
 * 4,096-byte tmp: that is the REPL's reply, not a build's rows.) */
static char *linebuf;
static size_t linelen, linecap;
static int want_id = -1, got_term;
static char want_tags[4];
static int last_nrec, cur_first_k = -1;
static void line_byte(unsigned char c) {
  if (linelen + 1 >= linecap) {               /* room for this byte and the terminator */
    size_t nc = linecap ? linecap * 2 : (size_t)1 << 16;
    char *nb = realloc(linebuf, nc);
    if (!nb) die("row-too-long: no memory for a session row's line (the row is not cut: the run ends here)", NULL, NULL);
    linebuf = nb;
    linecap = nc;
  }
  if (c != '\n') { linebuf[linelen++] = c; return; }
  linebuf[linelen] = 0;
  row("%s", linebuf);
  pthread_mutex_lock(&rows_mu);
  int f[7] = {0};
  char tag = linebuf[0];
  if (linelen > 2) sscanf(linebuf + 2, "%d %d %d %d %d %d", &f[0], &f[1], &f[2], &f[3], &f[4], &f[5]);
  /* V <id> <root> <len> <first module index> … : the request's first module; D/I … <records>: the count after.
   * Neither ends the request: the session's next wait at its read point does (fd_read_cb) — under `session exec` a
   * request's D row comes BEFORE its delta frame and the R/E row of the answer (boot.vs ses_exec). */
  if (tag == 'V' && f[0] == want_id && cur_first_k < 0) cur_first_k = f[3];
  if (f[0] == want_id && (tag == 'D' || tag == 'I') && strchr(want_tags, tag)) last_nrec = f[5];
  pthread_mutex_unlock(&rows_mu);
  linelen = 0;
}
/* THE BRIDGE FRAME (vs.host, boot.vs ses_exec): `ESC _ vshost SP <json> ESC \` on fd 1 is lifted out of the rows and
 * held until the session reads fd 0 for its answer (fd_read_cb serves it there, in the session's store); any other
 * ESC sequence passes through as row bytes. Session thread only. */
static unsigned char framebuf[1 << 16];
static size_t framelen;
static int in_frame;
static char *pending_frame;
static ptrdiff_t stdout_cb(void *env, const unsigned char *b, size_t n) {
  (void)env;
  for (size_t i = 0; i < n; i++) {
    if (!in_frame && b[i] != 0x1b) {
      if (cli_env) {   /* --cli: the program's own output, byte for byte (no row parsing: a line may be any length) */
        size_t j = i;
        while (j < n && b[j] != 0x1b) j++;
        pthread_mutex_lock(&out_mu);
        fwrite(b + i, 1, j - i, stdout);
        fflush(stdout);
        pthread_mutex_unlock(&out_mu);
        i = j - 1;
        continue;
      }
      line_byte(b[i]);
      continue;
    }
    if (!in_frame) { in_frame = 1; framelen = 0; }
    if (framelen < sizeof framebuf) framebuf[framelen++] = b[i];
    int full = framelen == sizeof framebuf;
    if (!full && !(framelen >= 2 && framebuf[framelen - 2] == 0x1b && framebuf[framelen - 1] == '\\')) continue;
    in_frame = 0;
    if (!full && framelen > 11 && !memcmp(framebuf, "\x1b_vshost ", 9)) {
      free(pending_frame);
      pending_frame = strndup((const char *)framebuf + 9, framelen - 11);
    } else if (cli_env) {
      pthread_mutex_lock(&out_mu);
      fwrite(framebuf, 1, framelen, stdout);
      fflush(stdout);
      pthread_mutex_unlock(&out_mu);
    } else for (size_t k = 0; k < framelen; k++) line_byte(framebuf[k]);
  }
  return (ptrdiff_t)n;
}

/* ── the delta op (THE SESSION under `exec`, boot.vs ses_exec; vs/hosts/jvm run-delta is the same op): the frame
 * [<rid>,"session","delta",<stream>,<base>,<first>] runs THE LINK's delta flavor as a one-shot child — the builder
 * (--template, else the image when it defines its own memory) in a fresh store, `pairlink <builder> program delta
 * <base> <first> <stream>`, the image's preopen first and the builder's directory at /t — then installs the delta it
 * wrote (<stream stem>.wasm) in the SESSION's store: its table import grows `tbl`, every import is the session's export
 * of the import's own field name (env.memory: the one shared memory when the image imports it), its `run` called. The
 * answer `{"t":"ans","r":<rid>,"v":[<run's i32>,<tbl's size>]}` (or one carrying "error", every '"' blanked) goes to
 * the session's fd 0 ahead of any request bytes. Row: `Q <rid> <link us> <compile us> <instantiate us> <run us>
 * <value> delta child-instantiate <us>` (the link column includes the child's instantiate; or `Q <rid> 0 0 0 0 0 delta-error <why>`). ── */
static wasmtime_module_t *img_mod;        /* (tentative: defined with the image below) */
static int img_imports_memory;
static char img_path[4096];               /* the image's path: the delta link's builder when no --template is given */
static int req_fed;                       /* a request's bytes are fed and not yet all consumed (sjq.mu) */
static int exec_load_abi;                 /* --exec-load abi: answer the delta frame by the ABI per-record load */
static int req_nrec0;                     /* the record count when the current request began (its D row's after) */
static const char *tmpl_path;
static wasmtime_module_t *tmpl_mod;
static char tmpl_guest_dir[4096], host_guest[512];
static void blank_quotes(char *s) { for (; *s; s++) if (*s == '"' || *s == '\\' || *s == '\n') *s = ' '; }
static char *delta_error(const char *rid, const char *why) {
  char *w = strdup(why);
  blank_quotes(w);
  row("Q %s 0 0 0 0 0 delta-error %s", rid, w);
  char *a = NULL;
  if (asprintf(&a, "{\"t\":\"ans\",\"r\":%s,\"error\":\"%s\"}\n", rid, w) < 0) a = NULL;
  free(w);
  return a;
}
/* the module indices of the records a session stream names (boot.vs ses_wrec, THE PAIR's format with THE DELTA's entries):
 * per record `5 · i · 1 · form · kind · namelen · name · nleaves · (address · len · bytes)* · modlen`, ended by tag 2 ->
 * how many indices went into ks, each record's kind (1 a fn definition, 2 a value def's store, 0 a form) into kinds (-1:
 * unreadable or malformed). Read, never interpreted: the session chose which records
 * the request includes (a lazy session defers a definition until something reaches it); the loader loads exactly those. */
static int rec_uleb(const uint8_t *b, size_t n, size_t *o, uint32_t *v) {
  uint32_t r = 0;
  int sh = 0;
  while (*o < n && sh < 35) {
    uint8_t x = b[(*o)++];
    r |= (uint32_t)(x & 0x7f) << sh;
    sh += 7;
    if (!(x & 0x80)) { *v = r; return 1; }
  }
  return 0;
}
static int stream_records(const char *stream, int *ks, int *kinds, int max) {
  char path[8192];
  snprintf(path, sizeof path, "%s/%s", host_dir, stream);
  size_t n;
  uint8_t *b = read_file(path, &n);
  if (!b) return -1;
  size_t o = 0;
  int cnt = 0;
  uint32_t tag, v, l;
  while (rec_uleb(b, n, &o, &tag) && tag == 5) {
    uint32_t i, kind;
    if (!rec_uleb(b, n, &o, &i) || !rec_uleb(b, n, &o, &tag) || tag != 1 || !rec_uleb(b, n, &o, &v) || !rec_uleb(b, n, &o, &kind) ||
        !rec_uleb(b, n, &o, &l) || (o += l) > n || !rec_uleb(b, n, &o, &v)) { free(b); return -1; }
    for (uint32_t j = 0, nl = v; j < nl; j++)
      if (!rec_uleb(b, n, &o, &v) || !rec_uleb(b, n, &o, &l) || (o += l) > n) { free(b); return -1; }
    if (!rec_uleb(b, n, &o, &v)) { free(b); return -1; }
    if (cnt < max) { kinds[cnt] = (int)kind; ks[cnt++] = (int)i; }
  }
  free(b);
  return tag == 2 ? cnt : -1;
}
static char *serve_frame(wasmtime_context_t *cx, wasmtime_caller_t *caller, char *json) {
  char *tok[8] = {0};
  int nt = 0;
  char *s = json;
  if (*s == '[') s++;
  char *e = strrchr(s, ']');
  if (e) *e = 0;
  for (char *t = strtok(s, ","); t && nt < 8; t = strtok(NULL, ",")) {
    while (*t == ' ') t++;
    size_t l = strlen(t);
    if (l >= 2 && t[0] == '"' && t[l - 1] == '"') { t[l - 1] = 0; t++; }
    tok[nt++] = t;
  }
  const char *rid = nt > 0 ? tok[0] : "0";
  if (nt < 6 || strcmp(tok[1], "session") || strcmp(tok[2], "delta")) {
    char w[160];
    snprintf(w, sizeof w, "no host serves op %s/%s", nt > 1 ? tok[1] : "", nt > 2 ? tok[2] : "");
    return delta_error(rid, w);
  }
  const char *stream = tok[3], *base = tok[4], *first = tok[5];
  long long t0 = now_ns();
  /* --exec-load abi (U2.2-LOADER, the integrator's ruling 2026-10-31): no link — the request's own modules, the window
   * its V row and D row name (the same window `ecall` loads), each loaded by ABI §3/§4 in this store (a fn record held,
   * its row from vr-row-alloc and its invoke.d0-d3 in tbl; a form record run once: a def's publication), in order; the
   * answer the last form record's $entry word */
  if (exec_load_abi) {
    /* the records the session's stream names (exactly what the pairlink child would link), else the request's V/D window */
    static int ks[MAXREC], kinds[MAXREC];
    int id = atoi(rid), cnt = stream_records(stream, ks, kinds, MAXREC), from = cnt >= 0;
    if (cnt < 0) {
      int k0 = cur_first_k;
      cnt = k0 >= 0 ? last_nrec - req_nrec0 : 0;
      for (int j = 0; j < cnt && j < MAXREC; j++) { ks[j] = k0 + j; kinds[j] = -1; }
    }
    /* THE LINK's order, by two passes: every fn definition's record first (held: its row filled and recorded, so its
     * Var publishes), then the rest in the stream's order (a form record runs) — a lazy session's stream can name a form
     * before the deferred definition it reaches (d3.rec: the call form m1, then user/te's m2). The window (no stream)
     * keeps the request's own order. */
    last_form_ran = 0;
    first_trapped = 0;
    for (int pass = 0; pass < 2; pass++)
      for (int j = 0; j < cnt; j++) {
        /* kind 5 (EVE-IN-LANDING-PLAN E4): a fn definition whose last param is a packed rest — a fn definition here */
        if ((kinds[j] == 1 || kinds[j] == 5) != (pass == 0) && kinds[j] >= 0) continue;
        if (kinds[j] < 0 && pass == 0) continue;
        char *w = NULL;
        int ri = rec_compile(ks[j], &w);
        if (ri < 0) { char *a = delta_error(rid, w ? w : "compile"); free(w); return a; }
        if (kinds[j] >= 0) recs[ri].kind = kinds[j];   /* the stream's word for the record, before its load decides run or hold */
        load_on(&session_thr, cx, caller, id, ri);
      }
    int k0 = from;   /* the Q row's source flag below: 1 the stream, 0 the window */
    long long t1 = now_ns();
    wasmtime_extern_t tbl;
    uint64_t tsz = img_export(&session_thr, cx, caller, "tbl", &tbl) && tbl.kind == WASMTIME_EXTERN_TABLE ? wasmtime_table_size(cx, &tbl.of.table) : 0;
    uint32_t v = first_trapped ? (uint32_t)first_trap_value : last_form_ran ? (uint32_t)last_form_value : 0;
    row("Q %s 0 %lld 0 0 %u abi modules %d %s", rid, (t1 - t0) / 1000, v, cnt, k0 ? "stream" : "window");
    char *a = NULL;
    if (asprintf(&a, "{\"t\":\"ans\",\"r\":%s,\"v\":[%u,%llu]}\n", rid, v, (unsigned long long)tsz) < 0) a = NULL;
    (void)base; (void)first; (void)stream;
    return a;
  }
  /* the template: compiled once (the image's own module when it defines its memory and no --template is given) */
  if (!tmpl_mod) {
    if (!tmpl_path) {
      if (img_imports_memory) return delta_error(rid, "the image imports its memory: --template <builder.wasm> names the link's builder");
      tmpl_mod = img_mod;
      tmpl_path = img_path;
    } else {
      size_t n;
      uint8_t *b = read_file(tmpl_path, &n);
      if (!b) return delta_error(rid, "cannot read the template");
      wasmtime_error_t *err = wasmtime_module_new(engine, b, n, &tmpl_mod);
      free(b);
      if (err) { char *m = msg_of(err, NULL); char *a = delta_error(rid, m); free(m); return a; }
    }
  }
  const char *tfile = strrchr(tmpl_path, '/') ? strrchr(tmpl_path, '/') + 1 : tmpl_path;
  if (!tmpl_guest_dir[0]) {
    char *rp = realpath(tmpl_path, NULL);
    if (!rp) return delta_error(rid, "the template's directory");
    char *sl = strrchr(rp, '/');
    if (sl) *sl = 0;
    snprintf(tmpl_guest_dir, sizeof tmpl_guest_dir, "%s", rp);
    free(rp);
  }
  /* the child: a fresh store, THE LINK's delta flavor, its stdout to <stem>.link.txt in the preopen */
  char stem[512], path[8192];
  snprintf(stem, sizeof stem, "%s", stream);
  char *dot = strrchr(stem, '.');
  if (dot) *dot = 0;
  wasmtime_store_t *cs = store_new(engine);
  wasmtime_context_t *ccx = wasmtime_store_context(cs);
  wasi_config_t *wc = wasi_config_new();
  const char *av[8] = {tmpl_path, "pairlink", tfile, "program", "delta", base, first, stream};
  wasi_config_set_argv(wc, 8, av);
  wasi_config_inherit_env(wc);
  wasi_config_inherit_stderr(wc);
  snprintf(path, sizeof path, "%s/%s.link.txt", host_dir, stem);
  wasi_config_set_stdout_file(wc, path);
  int okp = wasi_config_preopen_dir(wc, host_dir, host_guest, WASMTIME_WASI_DIR_PERMS_READ | WASMTIME_WASI_DIR_PERMS_WRITE,
                                    WASMTIME_WASI_FILE_PERMS_READ | WASMTIME_WASI_FILE_PERMS_WRITE) &&
            wasi_config_preopen_dir(wc, tmpl_guest_dir, "/t", WASMTIME_WASI_DIR_PERMS_READ, WASMTIME_WASI_FILE_PERMS_READ);
  wasmtime_error_t *err = okp ? wasmtime_context_set_wasi(ccx, wc) : NULL;
  char *why = NULL;
  int rc = -1;
  long long tci = 0;   /* the child's instantiate, inside the link column */
  if (!okp) why = strdup("the child's preopens");
  else if (err) why = msg_of(err, NULL);
  else {
    wasmtime_linker_t *clk = wasmtime_linker_new(engine);
    wasmtime_instance_t ci;
    wasm_trap_t *trap = NULL;
    if ((err = wasmtime_linker_define_wasi(clk)) || (err = wasmtime_linker_instantiate(clk, ccx, tmpl_mod, &ci, &trap)) || trap)
      why = msg_of(err, trap);
    else {
      tci = now_ns();
      wasmtime_extern_t st;
      if (!wasmtime_instance_export_get(ccx, &ci, "_start", 6, &st)) why = strdup("the template has no _start");
      else {
        err = wasmtime_func_call(ccx, &st.of.func, NULL, 0, NULL, 0, &trap);
        if (err && wasmtime_error_exit_status(err, &rc)) { wasmtime_error_delete(err); err = NULL; }
        else if (err || trap) why = msg_of(err, trap);
        else rc = 0;
      }
    }
    if (trap) wasm_trap_delete(trap);
    wasmtime_linker_delete(clk);
  }
  wasmtime_store_delete(cs);
  if (why) { char *a = delta_error(rid, why); free(why); return a; }
  if (rc != 0) { char w[64]; snprintf(w, sizeof w, "the delta link exited %d", rc); return delta_error(rid, w); }
  long long t1 = now_ns();
  /* the delta, installed in the session's store */
  snprintf(path, sizeof path, "%s/%s.wasm", host_dir, stem);
  size_t dn;
  uint8_t *db = read_file(path, &dn);
  if (!db) return delta_error(rid, "the delta link wrote no module");
  wasmtime_module_t *dm = NULL;
  err = wasmtime_module_new(engine, db, dn, &dm);
  free(db);
  if (err) { char *m = msg_of(err, NULL); char *a = delta_error(rid, m); free(m); return a; }
  long long t2 = now_ns();
  wasmtime_extern_t tbl;
  int have_tbl = img_export(&session_thr, cx, caller, "tbl", &tbl) && tbl.kind == WASMTIME_EXTERN_TABLE;
  wasm_importtype_vec_t im;
  wasmtime_module_imports(dm, &im);
  wasmtime_extern_t *xs = calloc(im.size ? im.size : 1, sizeof *xs);
  for (size_t i = 0; i < im.size && !why; i++) {
    const wasm_name_t *nn = wasm_importtype_name(im.data[i]);
    const wasm_externtype_t *t = wasm_importtype_type(im.data[i]);
    char nm[512];
    snprintf(nm, sizeof nm, "%.*s", (int)nn->size, nn->data);
    if (wasm_externtype_kind(t) == WASM_EXTERN_TABLE && have_tbl) {
      uint64_t mn = wasm_tabletype_limits(wasm_externtype_as_tabletype_const(t))->min, sz = wasmtime_table_size(cx, &tbl.of.table), prev;
      if (mn > sz) {
        wasmtime_val_t null = {.kind = WASMTIME_FUNCREF};
        wasmtime_funcref_set_null(&null.of.funcref);
        if ((err = wasmtime_table_grow(cx, &tbl.of.table, mn - sz, &null, &prev))) why = msg_of(err, NULL);
      }
    }
    if (why) break;
    if (wasm_externtype_kind(t) == WASM_EXTERN_MEMORY && img_imports_memory) {
      xs[i].kind = WASMTIME_EXTERN_SHAREDMEMORY;
      xs[i].of.sharedmemory = shm;
    } else if (!img_export(&session_thr, cx, caller, nm, &xs[i])) {
      if (asprintf(&why, "the session exports no %s", nm) < 0) why = strdup("the session exports no import");
    }
  }
  wasmtime_instance_t di;
  wasm_trap_t *trap = NULL;
  if (!why && ((err = wasmtime_instance_new(cx, dm, xs, im.size, &di, &trap)) || trap)) why = with_exn(cx, msg_of(err, trap));
  free(xs);
  wasm_importtype_vec_delete(&im);
  wasmtime_module_delete(dm);
  if (trap) { wasm_trap_delete(trap); trap = NULL; }
  if (why) { char *a = delta_error(rid, why); free(why); return a; }
  long long t3 = now_ns();
  wasmtime_extern_t rx;
  wasmtime_val_t res[1];
  if (!wasmtime_instance_export_get(cx, &di, "run", 3, &rx) || rx.kind != WASMTIME_EXTERN_FUNC) return delta_error(rid, "the delta exports no run");
  if ((err = wasmtime_func_call(cx, &rx.of.func, NULL, 0, res, 1, &trap)) || trap) {
    char *m = with_exn(cx, msg_of(err, trap));
    if (trap) wasm_trap_delete(trap);
    char w[600];
    snprintf(w, sizeof w, "run: %s", m);
    free(m);
    return delta_error(rid, w);
  }
  long long t4 = now_ns();
  uint32_t v = (uint32_t)res[0].of.i32;
  uint64_t tsz = have_tbl ? wasmtime_table_size(cx, &tbl.of.table) : 0;
  row("Q %s %lld %lld %lld %lld %u delta child-instantiate %lld", rid, (t1 - t0) / 1000, (t2 - t1) / 1000, (t3 - t2) / 1000,
      (t4 - t3) / 1000, v, tci ? (tci - t0) / 1000 : 0);
  char *a = NULL;
  if (asprintf(&a, "{\"t\":\"ans\",\"r\":%s,\"v\":[%u,%llu]}\n", rid, v, (unsigned long long)tsz) < 0) a = NULL;
  return a;
}
/* THE FILE READ (every fd but 0): WASI's fd_read reads its CALLER's `memory` export, and called straight from this host
 * callback it has no caller instance — MEASURED 2026-10-31 on the dev image d5b8d09f: every `slurp` in THE SESSION under
 * vs-embed trapped `fd_read: missing required memory export`. A trampoline in the image's store is that caller: it
 * imports the one shared memory (at its own maximum) and the original fd_read, exports the memory, and its fd_read calls
 * through. Made once, at the first such read. Moves the four words it was handed; decides nothing. */
static wasmtime_func_t rd_tramp;
static int rd_tramp_ok;
static char *rd_tramp_make(wasmtime_context_t *cx) {
  wasm_memorytype_t *mt = wasmtime_sharedmemory_type(shm);
  uint64_t mx = 0;
  int hm = wasmtime_memorytype_maximum(mt, &mx);
  wasm_memorytype_delete(mt);
  if (!hm) return strdup("the shared memory has no maximum");
  char wat[700];
  snprintf(wat, sizeof wat,
           "(module (import \"env\" \"memory\" (memory 1 %llu shared))"
           " (import \"w\" \"fd_read\" (func $r (param i32 i32 i32 i32) (result i32)))"
           " (export \"memory\" (memory 0))"
           " (func (export \"fd_read\") (param i32 i32 i32 i32) (result i32)"
           " local.get 0 local.get 1 local.get 2 local.get 3 call $r))", (unsigned long long)mx);
  wasm_byte_vec_t bin;
  wasmtime_error_t *err = wasmtime_wat2wasm(wat, strlen(wat), &bin);
  if (err) { char *m = msg_of(err, NULL); wasmtime_error_delete(err); return m; }
  wasmtime_module_t *m = NULL;
  err = wasmtime_module_new(engine, (const uint8_t *)bin.data, bin.size, &m);
  wasm_byte_vec_delete(&bin);
  if (err) { char *w = msg_of(err, NULL); wasmtime_error_delete(err); return w; }
  wasmtime_extern_t im[2];
  im[0].kind = WASMTIME_EXTERN_SHAREDMEMORY;
  im[0].of.sharedmemory = shm;
  im[1] = orig_fd_read;
  wasmtime_instance_t in;
  wasm_trap_t *trap = NULL;
  err = wasmtime_instance_new(cx, m, im, 2, &in, &trap);
  wasmtime_module_delete(m);
  if (err || trap) {
    char *w = msg_of(err, trap);
    if (err) wasmtime_error_delete(err);
    if (trap) wasm_trap_delete(trap);
    return w;
  }
  wasmtime_extern_t f;
  if (!wasmtime_instance_export_get(cx, &in, "fd_read", 7, &f) || f.kind != WASMTIME_EXTERN_FUNC)
    return strdup("the trampoline exports no fd_read");
  rd_tramp = f.of.func;
  rd_tramp_ok = 1;
  return NULL;
}

/* THE STDIO SHIM (model-migration U2.4; the JVM host's shape, vs/hosts/jvm/src/vs/host/stdio_shim.wat): WASI's fd_read
 * reads and writes the CALLER's memory export, so called from this host callback (no wasm caller) it fails — MEASURED: a
 * THE SESSION `load` op, whose file is read through fd 3+, and a `--cli` compile both died `vs-embed: image: fd_read`.
 * Every fd but 0 is therefore forwarded through this module, instantiated in the image's store over the image's own
 * shared memory, which it re-exports: WASI then sees a wasm caller whose memory IS the image's. Moves bytes; decides
 * nothing. Built at start from its text (wasmtime_wat2wasm), its memory import typed with the image memory's maximum. */
static wasmtime_func_t shim_fd_read;
static int have_shim;
static void make_stdio_shim(wasmtime_context_t *cx) {
  wasm_memorytype_t *mt = wasmtime_sharedmemory_type(shm);
  uint64_t mx = 65536;
  if (!wasmtime_memorytype_maximum(mt, &mx)) mx = 65536;
  wasm_memorytype_delete(mt);
  char wat[1024];
  snprintf(wat, sizeof wat,
           "(module (import \"env\" \"memory\" (memory 1 %llu shared))"
           " (import \"wasi_snapshot_preview1\" \"fd_read\" (func $r (param i32 i32 i32 i32) (result i32)))"
           " (export \"memory\" (memory 0))"
           " (func (export \"fd_read\") (param i32 i32 i32 i32) (result i32)"
           "   (call $r (local.get 0) (local.get 1) (local.get 2) (local.get 3))))",
           (unsigned long long)mx);
  wasm_byte_vec_t bin;
  wasmtime_error_t *err = wasmtime_wat2wasm(wat, strlen(wat), &bin);
  if (err) die("stdio shim text", err, NULL);
  wasmtime_module_t *m = NULL;
  err = wasmtime_module_new(engine, (const uint8_t *)bin.data, bin.size, &m);
  wasm_byte_vec_delete(&bin);
  if (err) die("stdio shim module", err, NULL);
  wasmtime_extern_t im[2];
  im[0].kind = WASMTIME_EXTERN_SHAREDMEMORY;
  im[0].of.sharedmemory = shm;
  im[1] = orig_fd_read;
  wasmtime_instance_t si;
  wasm_trap_t *trap = NULL;
  if ((err = wasmtime_instance_new(cx, m, im, 2, &si, &trap)) || trap) die("stdio shim instance", err, trap);
  wasmtime_extern_t fx;
  if (!wasmtime_instance_export_get(cx, &si, "fd_read", 7, &fx) || fx.kind != WASMTIME_EXTERN_FUNC) die("stdio shim export", NULL, NULL);
  shim_fd_read = fx.of.func;
  have_shim = 1;
  wasmtime_module_delete(m);
}
/* ── --manifest <file> [--root <dir>]: THE BOOT FROM RECORDS (vs-boot's manifest, docs/image-runner-REPORT.md §2m) ──
 * At the image's first read of fd 0 (where THE SESSION waits for its first request) every manifest line
 * `<module.wasm path> <fn|form> <name> [<arm> [<fname>]]` (vs-boot.c's header; a relative path under --root) is loaded as
 * record k = MKBASE + its line, in order, on the session thread: a fn line with an <arm> NAMED first (load_name: the
 * name is <fname>, the records tool's %xx escape, else <name>), a fn record held, a form record run once. Rows as vs-boot
 * writes them: X for a record not built, not named or not loaded, then `B 0 <lines> <loaded> <µs> 0 0 manifest-loaded`
 * and `M named <n> · not named <n>`. */
#define MKBASE 1000000                     /* a manifest record's k: never a session module's m<k> */
static const char *boot_manifest, *boot_root;
static int boot_done;
static char *unesc(const char *s) {        /* the records tool's unesc: every %xx its byte */
  size_t n = strlen(s), o = 0;
  char *r = malloc(n + 1);
  for (size_t i = 0; i < n; i++) {
    unsigned v;
    if (s[i] == '%' && i + 2 < n && isxdigit((unsigned char)s[i + 1]) && isxdigit((unsigned char)s[i + 2]) &&
        sscanf(s + i + 1, "%2x", &v) == 1) { r[o++] = (char)v; i += 2; }
    else r[o++] = s[i];
  }
  r[o] = 0;
  return r;
}
static void manifest_boot(wasmtime_context_t *cx, wasmtime_caller_t *caller) {
  long long t0 = now_ns();
  size_t n = 0;
  char *txt = (char *)read_file(boot_manifest, &n);
  if (!txt) { row("X 0 0 0 0 0 0 manifest unreadable %s", boot_manifest); return; }
  txt = realloc(txt, n + 1);
  txt[n] = 0;
  int line = 0, nman = 0, loaded = 0, named = 0, unnamed = 0;
  for (char *l = txt, *e; l && *l; l = e ? e + 1 : NULL, line++) {
    e = strchr(l, '\n');
    if (e) *e = 0;
    char pth[4200], kd[16], nm[3000] = "", fn[3000] = "";
    int arm = 0;
    if (sscanf(l, "%4199s %15s %2999s %d %2999s", pth, kd, nm, &arm, fn) < 2) continue;
    nman++;
    int k = MKBASE + line, form = !strcmp(kd, "form");
    char full[8400];
    if (pth[0] == '/' || !boot_root) snprintf(full, sizeof full, "%s", pth);
    else snprintf(full, sizeof full, "%s/%s", boot_root, pth);
    char *why = NULL;
    int ri = rec_compile_path(full, k, &why);
    if (ri < 0) { row("X 0 0 %d 0 0 0 load not-built %s %s", k, why ? why : "-", nm); free(why); continue; }
    recs[ri].kind = form ? -1 : 1;           /* a fn line is held whatever its $entry's parameter count (ABI §2, §10) */
    if (!form && arm > 0) {
      char *pub = fn[0] ? unesc(fn) : strdup(nm), *w = NULL;
      int got = load_name(&session_thr, cx, caller, k, pub, arm, &w);
      if (got > 0) named++;
      else { unnamed++; row("X 0 0 %d 0 0 0 name %s %s", k, got ? (w ? w : "failed") : "no-image-rows", nm); }
      free(w);
      free(pub);
    }
    load_on(&session_thr, cx, caller, 0, ri);
    loaded += session_thr.have[ri];
  }
  free(txt);
  row("B 0 %d %d %lld 0 0 manifest-loaded", nman, loaded, (now_ns() - t0) / 1000);
  row("M named %d · not named %d", named, unnamed);
}
static wasm_trap_t *fd_read_cb(void *env, wasmtime_caller_t *caller, const wasmtime_val_t *a, size_t na,
                               wasmtime_val_t *r, size_t nr) {
  (void)env; (void)na; (void)nr;
  wasmtime_context_t *cx = wasmtime_caller_context(caller);
  if (a[0].of.i32 != 0) {                      /* every fd but 0 is WASI's own — through the stdio shim (above) when it
                                                  * is built, else the trampoline, made at the first such read */
    wasm_trap_t *trap = NULL;
    if (!have_shim && !rd_tramp_ok) {
      char *w = rd_tramp_make(cx);
      if (w) {
        char t[600];
        int n = snprintf(t, sizeof t, "fd_read: the trampoline: %s", w);
        free(w);
        return wasmtime_trap_new(t, n < (int)sizeof t ? n : (int)sizeof t - 1);
      }
    }
    wasmtime_error_t *err = wasmtime_func_call(cx, have_shim ? &shim_fd_read : &rd_tramp, a, 4, r, 1, &trap);
    if (err) {
      char *m = msg_of(err, NULL), w[600];
      int n = snprintf(w, sizeof w, "fd_read: %s", m);
      free(m);
      wasmtime_error_delete(err);
      return wasmtime_trap_new(w, n < (int)sizeof w ? n : (int)sizeof w - 1);
    }
    return trap;
  }
  if (boot_manifest && !boot_done) { boot_done = 1; manifest_boot(cx, caller); }
  uint8_t *mem = wasmtime_sharedmemory_data(shm);
  size_t msz = wasmtime_sharedmemory_data_size(shm);
  uint32_t iovs = (uint32_t)a[1].of.i32, niov = (uint32_t)a[2].of.i32, pn = (uint32_t)a[3].of.i32;
  /* a bridge frame the session wrote before this read: served here, in its store; the answer ahead of the requests */
  if (pending_frame) {
    char *fr = pending_frame;
    pending_frame = NULL;
    char *ans = serve_frame(cx, caller, fr);
    free(fr);
    if (!ans) ans = strdup("{\"t\":\"ans\",\"r\":0,\"error\":\"the host ran out of memory\"}\n");
    size_t an = strlen(ans);
    pthread_mutex_lock(&sjq.mu);
    size_t rest = in_len - in_off;
    uint8_t *nb = malloc(an + rest + 4096);
    memcpy(nb, ans, an);
    if (rest) memcpy(nb + an, inbuf + in_off, rest);
    free(inbuf);
    inbuf = nb;
    in_off = 0;
    in_len = an + rest;
    in_cap = an + rest + 4096;
    pthread_mutex_unlock(&sjq.mu);
    free(ans);
  }
  pthread_mutex_lock(&sjq.mu);
  for (;;) {
    job_t *j;
    while ((j = jq_take_locked(&sjq))) {       /* the read point: loads and calls run here, in the image's store */
      pthread_mutex_unlock(&sjq.mu);
      if (j->op == 1) load_on(&session_thr, cx, caller, j->id, j->ri);
      else if (j->op == 2) call_on(&session_thr, cx, j->id, j->ri, j->argc, j->argv);
      else if (j->op == 5) kcall_on(&session_thr, cx, caller, j->id, j->ri, j->argc, j->argv);
      pthread_mutex_lock(&sjq.mu);
      j->done = 1;
      pthread_cond_broadcast(&sjq.done_cv);
    }
    if (in_off < in_len || in_closed) break;
    /* the session waits for input with every byte of the request consumed: the request is done (its rows written) */
    if (req_fed) {
      req_fed = 0;
      pthread_mutex_lock(&rows_mu);
      got_term = 1;
      pthread_cond_broadcast(&rows_cv);
      pthread_mutex_unlock(&rows_mu);
    }
    pthread_cond_wait(&sjq.cv, &sjq.mu);
  }
  uint32_t total = 0;
  for (uint32_t i = 0; i < niov && in_off < in_len; i++) {
    if ((size_t)iovs + 8 * i + 8 > msz) break;
    uint32_t p, l;
    memcpy(&p, mem + iovs + 8 * i, 4);
    memcpy(&l, mem + iovs + 8 * i + 4, 4);
    if ((size_t)p + l > msz) break;
    size_t take = in_len - in_off < l ? in_len - in_off : l;
    memcpy(mem + p, inbuf + in_off, take);
    in_off += take;
    total += take;
  }
  pthread_mutex_unlock(&sjq.mu);
  if ((size_t)pn + 4 <= msz) memcpy(mem + pn, &total, 4);
  r[0].kind = WASMTIME_I32;
  r[0].of.i32 = 0;
  return NULL;
}
static void feed(const void *b, size_t n, int close_after) {
  pthread_mutex_lock(&sjq.mu);
  if (in_len + n > in_cap) { in_cap = (in_len + n) * 2 + 4096; inbuf = realloc(inbuf, in_cap); }
  memcpy(inbuf + in_len, b, n);
  in_len += n;
  if (close_after) in_closed = 1;
  pthread_cond_broadcast(&sjq.cv);
  pthread_mutex_unlock(&sjq.mu);
}

typedef struct { wasmtime_store_t *store; wasmtime_instance_t inst; } image_t;
static image_t img;
static wasmtime_module_t *img_mod;        /* the image, compiled once: a worker instantiates it again (U2.1's copy) */
static int img_imports_memory;            /* U2.1's session copy imports env.memory: every instance over our one */
static int img_argc;
static const char **img_argv;
static void *session_main(void *arg) {
  (void)arg;
  wasmtime_context_t *cx = wasmtime_store_context(img.store);
  wasmtime_extern_t st;
  if (!wasmtime_instance_export_get(cx, &img.inst, "_start", 6, &st)) die("image has no _start", NULL, NULL);
  wasm_trap_t *trap = NULL;
  wasmtime_error_t *err = wasmtime_func_call(cx, &st.of.func, NULL, 0, NULL, 0, &trap);
  int code = 0;
  if (err) {
    if (!wasmtime_error_exit_status(err, &code)) { char *m = msg_of(err, NULL); fprintf(stderr, "vs-embed: image: %s\n", m); code = 1; }
  } else if (trap) {
    char *m = msg_of(NULL, trap);
    fprintf(stderr, "vs-embed: image trapped: %s\n", m);
    /* VS_EMBED_TRAP_TRACE=1: the trap's frames, innermost first — `T <depth> <func index> <module offset>` — read
       against the image's .names (a diagnostic: the frames are wasmtime's, the embedder decides nothing from them) */
    const char *tt = getenv("VS_EMBED_TRAP_TRACE");
    if (tt && tt[0] == '1') {
      wasm_frame_vec_t fr;
      wasm_trap_trace(trap, &fr);
      /* … each with the names wasmtime holds for it, `<module name> <func name>` (`-` for none): a session's frames
         are in the record modules it loaded, whose own name sections name them where the image's .names cannot
         (EVE-IN-LANDING-PLAN E1: a session fault was located only by its last V row before) */
      for (size_t i = 0; i < fr.size && i < 64; i++) {
        const wasm_name_t *mn = wasmtime_frame_module_name(fr.data[i]), *fn = wasmtime_frame_func_name(fr.data[i]);
        fprintf(stderr, "vs-embed: T %zu %u %zu %.*s %.*s\n", i, wasm_frame_func_index(fr.data[i]),
                wasm_frame_module_offset(fr.data[i]),
                mn && mn->size ? (int)mn->size : 1, mn && mn->size ? mn->data : "-",
                fn && fn->size ? (int)fn->size : 1, fn && fn->size ? fn->data : "-");
      }
      wasm_frame_vec_delete(&fr);
      /* … and the memory's state at the trap: `M <pages> <region counter>` — the size in 64 KiB pages and the
         allocator's region counter (alloc.vs REGION_CTR_OFF, the word at 0: regions claimed, 1 MB each, refused past
         LAST_SOUND_REGION_SLOT 2046). A counter far past pages / 16 names a claim that reserved without growing. */
      if (shm) {
        const uint8_t *mem = wasmtime_sharedmemory_data(shm);
        size_t msz = wasmtime_sharedmemory_data_size(shm);
        uint32_t rc = 0;
        if (mem && msz >= 4) memcpy(&rc, mem, 4);
        fprintf(stderr, "vs-embed: M %zu %u\n", msz >> 16, rc);
      }
    }
    code = 134;
  }
  pthread_mutex_lock(&rows_mu);
  image_exit = code;
  got_term = 1;
  pthread_cond_broadcast(&rows_cv);
  pthread_mutex_unlock(&rows_mu);
  return NULL;
}
static pthread_t spawn_big(void *(*fn)(void *), void *arg) {
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, THREAD_STACK);
  pthread_t t;
  if (pthread_create(&t, &at, fn, arg)) die("pthread_create", NULL, NULL);
  pthread_attr_destroy(&at);
  return t;
}

/* ── worker threads (ABI §5): a store each over the one memory; every loaded record instantiated at start ────── */
typedef struct { thr_t th; jq_t q; pthread_t pt; } worker_t;
/* a worker's own image instance, over the one memory, its _start never run (ABI §5: it materializes the loaded
 * records, then would enter wasi_thread_start). Only when the image imports its memory — instantiating an image that
 * defines its memory would make a second memory, not a second instance over this one. */
static void worker_image(worker_t *w) {
  wasmtime_context_t *cx = wasmtime_store_context(w->th.store);
  wasi_config_t *wc = wasi_config_new();
  wasi_config_set_argv(wc, img_argc, img_argv);
  wasi_config_inherit_env(wc);
  wasi_config_inherit_stdout(wc);
  wasi_config_inherit_stderr(wc);
  wasmtime_error_t *err;
  if ((err = wasmtime_context_set_wasi(cx, wc))) die("worker wasi", err, NULL);
  wasmtime_linker_t *lk = wasmtime_linker_new(engine);
  if ((err = wasmtime_linker_define_wasi(lk))) die("worker define wasi", err, NULL);
  wasmtime_extern_t me = {.kind = WASMTIME_EXTERN_SHAREDMEMORY, .of.sharedmemory = shm};
  if ((err = wasmtime_linker_define(lk, cx, "env", 3, "memory", 6, &me))) die("worker memory", err, NULL);
  wasm_trap_t *trap = NULL;
  if ((err = wasmtime_linker_instantiate(lk, cx, img_mod, &w->th.image, &trap)) || trap) die("worker image", err, trap);
  w->th.has_image = 1;
  wasmtime_linker_delete(lk);
}
static worker_t *workers[MAXTHR];
static int nworkers;
/* a spawned thread's ids, on its own image instance, before any record (ABI §5's thread start; D5-57 U10 (1)): the
 * mesh hosts' rule — thread t's allocator id t + 1 (main is 1, set by _start), every other id t. An image instance
 * never started reads 0 for all four, main's own unset value, so neither the allocator's owner nor a transient guard
 * could tell this thread from another spawned one. A setter the table does not name, or the image does not export, is
 * reported, not called. */
static void publish_ids(thr_t *th, wasmtime_context_t *cx) {
  char got[160] = "";
  for (int s = 0; s < 4; s++) {
    wasmtime_extern_t f;
    char fn[24];
    snprintf(fn, sizeof fn, "f%d", setter_fi[s]);
    if (setter_fi[s] < 0 || !img_export(th, cx, NULL, fn, &f) || f.kind != WASMTIME_EXTERN_FUNC) {
      fprintf(stderr, "vs-embed: thread %d: no %s in the image's table: not published\n", th->tid, SETTERS[s]);
      continue;
    }
    int is_alloc = s == 3;
    wasmtime_val_t a = {.kind = WASMTIME_I32, .of.i32 = is_alloc ? th->tid + 1 : th->tid}, r;
    wasm_trap_t *trap = NULL;
    wasmtime_error_t *err = wasmtime_func_call(cx, &f.of.func, &a, 1, &r, 1, &trap);
    if (err || trap) {
      char *m = msg_of(err, trap);
      fprintf(stderr, "vs-embed: thread %d: %s trapped: %s\n", th->tid, SETTERS[s], m);
      free(m);
      if (err) wasmtime_error_delete(err);
      if (trap) wasm_trap_delete(trap);
      continue;
    }
    snprintf(got + strlen(got), sizeof got - strlen(got), " %s=%d", SETTERS[s], r.of.i32);
  }
  fprintf(stderr, "vs-embed: thread %d ids:%s\n", th->tid, got);
}
static void *worker_main(void *arg) {
  worker_t *w = arg;
  wasmtime_context_t *cx = wasmtime_store_context(w->th.store);
  pthread_mutex_lock(&w->q.mu);
  for (;;) {
    job_t *j;
    while (!(j = jq_take_locked(&w->q))) pthread_cond_wait(&w->q.cv, &w->q.mu);
    pthread_mutex_unlock(&w->q.mu);
    int quit = j->op == 3;
    if (j->op == 1) load_on(&w->th, cx, NULL, j->id, j->ri);
    else if (j->op == 2) call_on(&w->th, cx, j->id, j->ri, j->argc, j->argv);
    else if (j->op == 5) kcall_on(&w->th, cx, NULL, j->id, j->ri, j->argc, j->argv);
    else if (j->op == 4) publish_ids(&w->th, cx);
    pthread_mutex_lock(&w->q.mu);
    j->done = 1;
    pthread_cond_broadcast(&w->q.done_cv);
    if (quit) break;
  }
  pthread_mutex_unlock(&w->q.mu);
  return NULL;
}
static void run_job(int t, job_t *j) {
  j->done = 0;
  if (t == 0) jq_push_wait(&sjq, j, NULL);
  else jq_push_wait(&workers[t - 1]->q, j, NULL);
}

/* ── the request loop ──────────────────────────────────────────────────────────────────────────────────────── */
static int read_full(FILE *f, void *b, size_t n) { return fread(b, 1, n, f) == n; }
static int session_request(const char *op, int id, const char *payload, size_t n, const char *term) {
  char hdr[128];
  int hn = snprintf(hdr, sizeof hdr, "%s %d %zu\n", op, id, n);
  pthread_mutex_lock(&rows_mu);
  want_id = id;
  got_term = 0;
  cur_first_k = -1;
  snprintf(want_tags, sizeof want_tags, "%s", term);
  pthread_mutex_unlock(&rows_mu);
  int nrec0 = last_nrec;
  req_nrec0 = nrec0;
  /* the header and payload in ONE feed: the request ends when the session next waits with every byte consumed */
  pthread_mutex_lock(&sjq.mu);
  if (in_len + hn + n > in_cap) { in_cap = (in_len + hn + n) * 2 + 4096; inbuf = realloc(inbuf, in_cap); }
  memcpy(inbuf + in_len, hdr, hn);
  if (n) memcpy(inbuf + in_len + hn, payload, n);
  in_len += hn + n;
  if (!strcmp(op, "quit")) in_closed = 1;
  req_fed = 1;
  pthread_cond_broadcast(&sjq.cv);
  pthread_mutex_unlock(&sjq.mu);
  pthread_mutex_lock(&rows_mu);
  while (!got_term) pthread_cond_wait(&rows_cv, &rows_mu);
  pthread_mutex_unlock(&rows_mu);
  return nrec0;
}
static int parse_words(const char *s, int32_t *w, int max) {
  int n = 0;
  char *e;
  while (n < max) {
    long v = strtol(s, &e, 10);
    if (e == s) break;
    w[n++] = (int32_t)v;
    s = e;
  }
  return n;
}
static void load_everywhere(int id, int ri) {
  job_t j = {.op = 1, .id = id, .ri = ri};
  run_job(0, &j);
  for (int t = 0; t < nworkers; t++) { job_t w = {.op = 1, .id = id, .ri = ri}; run_job(t + 1, &w); }
}
static void serve(void) {
  char line[256];
  while (fgets(line, sizeof line, stdin)) {
    char op[16];
    int id = 0;
    size_t n = 0;
    if (sscanf(line, "%15s %d %zu", op, &id, &n) != 3) { fprintf(stderr, "vs-embed: bad request line\n"); continue; }
    char *p = malloc(n + 1);
    if (n && !read_full(stdin, p, n)) { free(p); break; }
    p[n] = 0;
    long long t0 = now_ns();
    if (!strcmp(op, "ecall")) {
      int32_t a[MAXARG];
      char *nl = strchr(p, '\n');
      if (!nl) { row("X %d 0 0 0 0 0 ecall no-source", id); free(p); continue; }
      *nl = 0;
      int got = parse_words(p, a, MAXARG);
      int argc = got > 0 ? a[0] : 0;
      const char *src = nl + 1;
      int k0 = session_request("eval", id, src, n - (src - p), "DE");
      long long t1 = now_ns();
      /* the request's modules: from its first V row's module index, as many as the record count grew by */
      int cnt = last_nrec - k0, last = -1;
      k0 = cur_first_k >= 0 ? cur_first_k : k0;
      int k1 = k0 + (cnt > 0 ? cnt : 0);
      for (int k = k0; k < k1; k++) {
        char *why = NULL;
        int ri = rec_compile(k, &why);
        if (ri < 0) { row("X %d 0 %d 0 0 0 load %s", id, k, why); free(why); continue; }
        load_everywhere(id, ri);
        if (recs[ri].nparams == argc) last = ri;
      }
      long long t2 = now_ns();
      if (last >= 0) { job_t j = {.op = 2, .id = id, .ri = last, .argc = argc}; memcpy(j.argv, a + 1, argc * 4); run_job(0, &j); }
      long long t3 = now_ns();
      /* D <id> <modules> <eval us> <load us> <call us> <total us> ecall */
      row("D %d %d %lld %lld %lld %lld ecall", id, k1 - k0, (t1 - t0) / 1000, (t2 - t1) / 1000, (t3 - t2) / 1000,
          (t3 - t0) / 1000);
    } else if (!strcmp(op, "kload") || !strcmp(op, "kecall")) {
      /* THE KERNEL ROW's ops (U4.4b items 3-5): `kload <id> <n>` `<file> <k>` — the one-defn module THE SESSION's kernel arm
       * wrote at <file> (preopen-relative) loaded as kernel record k on every live thread (kern_fill: its row, 4R+0 at
       * its own type, vr-row-record(k, R)); `kecall <id> <n>` `<file> <k> <argc> <a1> …\n<source>` — ONE edit: the
       * source evaluated in THE SESSION (the kernel arm's emit! writes <file>), the module loaded as record k, then a
       * call through its row with the words. D row: `D <id> 1 <eval us> <load us> <call us> <total us> kload|kecall`. */
      int ec = !strcmp(op, "kecall");
      char *nl = ec ? strchr(p, '\n') : NULL;
      if (ec && !nl) { row("X %d 0 0 0 0 0 kecall no-source", id); free(p); continue; }
      if (nl) *nl = 0;
      char file[4096];
      int off = 0;
      if (sscanf(p, "%4095s%n", file, &off) != 1) { row("X %d 0 0 0 0 0 %s no-file", id, op); free(p); continue; }
      int32_t a[MAXARG + 2];
      int got = parse_words(p + off, a, MAXARG + 2);
      int k = got > 0 ? a[0] : -1, argc = got > 1 ? a[1] : 0;
      long long t1 = t0;
      if (ec) { const char *src = nl + 1; session_request("eval", id, src, n - (src - p), "DE"); t1 = now_ns(); }
      char *why = NULL;
      int ri = got > 0 ? kern_compile(file, k, &why) : -1;
      if (ri < 0) { row("X %d 0 %d 0 0 0 load %s", id, k, why ? why : "no-k"); free(why); }
      else load_everywhere(id, ri);
      long long t2 = now_ns();
      if (ec && ri >= 0) {
        job_t j = {.op = 5, .id = id, .ri = ri, .argc = argc < MAXARG ? argc : MAXARG};
        memcpy(j.argv, a + 2, j.argc * 4);
        run_job(0, &j);
      }
      long long t3 = now_ns();
      row("D %d %d %lld %lld %lld %lld %s", id, ri >= 0, (t1 - t0) / 1000, (t2 - t1) / 1000, (t3 - t2) / 1000, (t3 - t0) / 1000, op);
    } else if (!strcmp(op, "kcall")) {
      int32_t a[MAXARG + 1];
      int got = parse_words(p, a, MAXARG + 1);
      int ri = -1;
      for (int i = 0; i < nrecs; i++) if (recs[i].k == (got > 0 ? a[0] : -1) && recs[i].kernel) ri = i;
      if (ri < 0) row("X %d 0 %d 0 0 0 kcall no-such-kernel-record", id, got > 0 ? a[0] : -1);
      else { job_t j = {.op = 5, .id = id, .ri = ri, .argc = got - 1}; memcpy(j.argv, a + 1, j.argc * 4); run_job(0, &j); }
      row("D %d 0 0 0 0 %lld kcall", id, (now_ns() - t0) / 1000);
    } else if (!strcmp(op, "call") || !strcmp(op, "xcall")) {
      int32_t a[MAXARG + 2];
      int got = parse_words(p, a, MAXARG + 2), x = !strcmp(op, "xcall");
      int t = x ? a[0] : 0, k = a[x];
      int ri = -1;
      for (int i = 0; i < nrecs; i++) if (recs[i].k == k) ri = i;
      if (ri < 0 || t < 0 || t > nworkers) row("X %d %d %d 0 0 0 %s no-such-record-or-thread", id, t, k, op);
      else { job_t j = {.op = 2, .id = id, .ri = ri, .argc = got - 1 - x}; memcpy(j.argv, a + 1 + x, j.argc * 4); run_job(t, &j); }
      row("D %d 0 0 0 0 %lld %s", id, (now_ns() - t0) / 1000, op);
    } else if (!strcmp(op, "spawn")) {
      if (nworkers == MAXTHR) { row("X %d 0 0 0 0 0 spawn too-many-threads", id); free(p); continue; }
      worker_t *w = calloc(1, sizeof *w);
      w->th.tid = nworkers + 1;
      w->th.store = store_new(engine);
      if (img_imports_memory) worker_image(w);
      jq_init(&w->q);
      workers[nworkers++] = w;
      w->pt = spawn_big(worker_main, w);
      if (w->th.has_image) { job_t j = {.op = 4, .id = id}; run_job(w->th.tid, &j); }   /* its ids, before any record */
      for (int i = 0; i < nrecs; i++) { job_t j = {.op = 1, .id = id, .ri = i}; run_job(w->th.tid, &j); }   /* at start */
      row("D %d %d 0 0 0 %lld spawn", id, w->th.tid, (now_ns() - t0) / 1000);
    } else {
      const char *term = !strcmp(op, "stat") ? "S" : !strcmp(op, "inst") ? "IE" : "D";
      session_request(op, id, p, n, term);
      if (!strcmp(op, "quit")) { free(p); break; }
    }
    free(p);
    if (image_exit >= 0) break;
  }
}

/* ── --repl: the plain REPL over THE SESSION (model-migration U2.4; plan U2.2 row: the C embedder serves the plain REPL)
 * Each input is ONE `eval` request to THE SESSION (`session exec lazy`, loads by --exec-load abi). What a form means is
 * the image's (under the `print` session word, boot.vs K2, every R row's text is the answer's pr-str): its reader answers `E … EOF while reading` for an incomplete form, and the front end then reads one more
 * line onto it (nothing is read here); the answer is the request's own rows, rendered — an R row's text (THE SESSION
 * prints a STRING answer, boot.vs ses_row), else a def's var from its V row (`#'ns/name`), an E row's text, a load that
 * trapped (`ran-trapped …`), each on its line. Program output passes through as it is. `:quit` or the end of input
 * ends it. */
static int is_row(const char *l) {   /* `<TAG> <int> …`: a row of THE SESSION's or the loader's */
  if (!(l[0] >= 'A' && l[0] <= 'Z') || l[1] != ' ') return 0;
  const char *q = l + 2;
  if (*q == '-') q++;
  if (!(*q >= '0' && *q <= '9')) return 0;
  while (*q >= '0' && *q <= '9') q++;
  return *q == ' ' || *q == 0;
}
static const char *row_text(const char *l) {   /* the text field: after the tag and six words */
  const char *q = l;
  for (int w = 0; w < 7 && q; w++) { q = strchr(q, ' '); if (q) q++; }
  return q ? q : "";
}
static void repl_loop(void) {
  char line[65536];
  char *buf = NULL;
  size_t bl = 0;
  int id = 1, cont = 0;
  int tty = isatty(0);
  for (;;) {
    if (tty) { fputs(cont ? "  " : "=> ", stdout); fflush(stdout); }
    if (!fgets(line, sizeof line, stdin)) break;
    if (!cont && !strcmp(line, ":quit\n")) break;
    size_t ll = strlen(line);
    buf = realloc(buf, bl + ll + 1);
    memcpy(buf + bl, line, ll);
    bl += ll;
    buf[bl] = 0;
    { size_t k = 0; while (k < bl && (buf[k] == ' ' || buf[k] == '\n' || buf[k] == '\t' || buf[k] == '\r')) k++;
      if (k == bl) { bl = 0; cont = 0; continue; } }
    pthread_mutex_lock(&out_mu);
    caplen = 0;
    if (capbuf) capbuf[0] = 0;
    pthread_mutex_unlock(&out_mu);
    long long t0 = now_ns();
    session_request("eval", id, buf, bl, "D");
    long long t1 = now_ns();
    pthread_mutex_lock(&out_mu);
    char *rows = capbuf ? strdup(capbuf) : strdup("");
    caplen = 0;
    pthread_mutex_unlock(&out_mu);
    /* an incomplete form: the image's reader said so — read one more line onto it */
    if (strstr(rows, " EOF while reading")) { free(rows); cont = 1; id++; continue; }
    char *ans = NULL, *def = NULL;
    for (char *l = strtok(rows, "\n"); l; l = strtok(NULL, "\n")) {
      if (!is_row(l)) { fputs(l, stdout); fputc('\n', stdout); continue; }   /* the program's own output */
      const char *t = row_text(l);
      if (l[0] == 'R' && strcmp(t, "-")) { free(ans); ans = strdup(t); }
      else if (l[0] == 'V' && !strncmp(t, "#'", 2)) { free(def); def = strdup(t); }
      else if (l[0] == 'E' || l[0] == 'X') printf("; error: %s\n", t);
      else if (l[0] == 'L' && strstr(l, "ran-trapped")) printf("; trapped: %s\n", strstr(l, "ran-trapped") + 12);
    }
    if (ans) puts(ans);
    else if (def) puts(def);
    if (getenv("VS_EMBED_REPL_TIME")) fprintf(stderr, "; %lld ms\n", (t1 - t0) / 1000000);
    fflush(stdout);
    free(ans);
    free(def);
    free(rows);
    bl = 0;
    cont = 0;
    id++;
  }
  free(buf);
  session_request("quit", id, "", 0, "D");
}

/* ── the image ─────────────────────────────────────────────────────────────────────────────────────────────── */
static int run_image(int argc, char **argv, const char *dir, const char *cwasm) {
  const char *path = argv[0];
  char *sep = strstr(dir, "::");
  if (!sep) { fprintf(stderr, "vs-embed: --dir wants <host>::<guest>\n"); return 2; }
  snprintf(host_dir, sizeof host_dir, "%.*s", (int)(sep - dir), dir);
  const char *guest = sep + 2;
  snprintf(host_guest, sizeof host_guest, "%s", guest);
  snprintf(img_path, sizeof img_path, "%s", path);
  wasmtime_module_t *mod = NULL;
  wasmtime_error_t *err = NULL;
  long long t0 = now_ns();
  struct stat sb;
  if (cwasm && stat(cwasm, &sb) == 0) err = wasmtime_module_deserialize_file(engine, cwasm, &mod);
  if (!mod) {
    if (err) { char *m = msg_of(err, NULL); fprintf(stderr, "vs-embed: %s not usable (%s); compiling\n", cwasm, m); free(m); }
    size_t n;
    uint8_t *b = read_file(path, &n);
    if (!b) { fprintf(stderr, "vs-embed: cannot read %s\n", path); return 1; }
    err = wasmtime_module_new(engine, b, n, &mod);
    free(b);
    if (err) die("compile image", err, NULL);
    if (cwasm) {
      wasm_byte_vec_t ser;
      if (!wasmtime_module_serialize(mod, &ser)) {
        char tmp[4200];   /* written aside and renamed: parallel compile windows share one cache file */
        snprintf(tmp, sizeof tmp, "%s.%d.tmp", cwasm, (int)getpid());
        FILE *f = fopen(tmp, "wb");
        if (f) {
          int ok = fwrite(ser.data, 1, ser.size, f) == ser.size;
          if (fclose(f) || !ok || rename(tmp, cwasm)) unlink(tmp);
        }
        wasm_byte_vec_delete(&ser);
      }
    }
  }
  long long t1 = now_ns();
  img_mod = mod;
  /* U2.1's session copy imports env.memory: the embedder makes the one SharedMemory, with the import's own limits,
   * and every instance — the first included — is instantiated over it. Today's builder defines and exports it. */
  {
    wasm_importtype_vec_t im;
    wasmtime_module_imports(mod, &im);
    for (size_t i = 0; i < im.size; i++) {
      const wasm_name_t *mn = wasm_importtype_module(im.data[i]), *nn = wasm_importtype_name(im.data[i]);
      const wasm_externtype_t *t = wasm_importtype_type(im.data[i]);
      if (wasm_externtype_kind(t) == WASM_EXTERN_MEMORY && mn->size == 3 && !memcmp(mn->data, "env", 3) &&
          nn->size == 6 && !memcmp(nn->data, "memory", 6)) {
        if ((err = wasmtime_sharedmemory_new(engine, wasm_externtype_as_memorytype_const(t), &shm)))
          die("shared memory", err, NULL);
        img_imports_memory = 1;
      }
    }
    wasm_importtype_vec_delete(&im);
  }
  img.store = store_new(engine);
  wasmtime_context_t *cx = wasmtime_store_context(img.store);
  wasi_config_t *wc = wasi_config_new();
  const char **av = malloc(sizeof(char *) * (argc + 1));
  av[0] = "valuescript.wasm";
  for (int i = 1; i < argc; i++) av[i] = argv[i];
  wasi_config_set_argv(wc, argc, av);
  img_argc = argc;
  img_argv = av;
  if (cli_env) {   /* --cli: the guest's environment is exactly the --env pairs, as `wasmtime run` gives it */
    const char *en[MAXENV], *ev[MAXENV];
    char *keep[MAXENV];
    int ne = 0;
    for (int k = 0; k < nenvs; k++) {
      const char *eq = strchr(envs[k], '=');
      if (!eq) continue;
      keep[ne] = strndup(envs[k], (size_t)(eq - envs[k]));
      en[ne] = keep[ne];
      ev[ne++] = eq + 1;
    }
    if (ne && !wasi_config_set_env(wc, ne, en, ev)) die("env", NULL, NULL);
    wasi_config_inherit_stdin(wc);   /* the program's stdin is ours, read by WASI's own fd_read */
  } else
    wasi_config_inherit_env(wc);
  wasi_config_inherit_stderr(wc);
  wasi_config_set_stdout_custom(wc, stdout_cb, NULL, NULL);
  if (!wasi_config_preopen_dir(wc, host_dir, guest, WASMTIME_WASI_DIR_PERMS_READ | WASMTIME_WASI_DIR_PERMS_WRITE,
                               WASMTIME_WASI_FILE_PERMS_READ | WASMTIME_WASI_FILE_PERMS_WRITE))
    die("preopen", NULL, NULL);
  for (int k = 0; k < nxdirs; k++) {   /* every further --dir, in order, as the stock CLI preopens them */
    const char *xs = strstr(xdirs[k], "::");
    char hd[4096];
    if (!xs) { fprintf(stderr, "vs-embed: --dir wants <host>::<guest>\n"); return 2; }
    snprintf(hd, sizeof hd, "%.*s", (int)(xs - xdirs[k]), xdirs[k]);
    if (!wasi_config_preopen_dir(wc, hd, xs + 2, WASMTIME_WASI_DIR_PERMS_READ | WASMTIME_WASI_DIR_PERMS_WRITE,
                                 WASMTIME_WASI_FILE_PERMS_READ | WASMTIME_WASI_FILE_PERMS_WRITE))
      die("preopen", NULL, NULL);
  }
  if ((err = wasmtime_context_set_wasi(cx, wc))) die("wasi", err, NULL);
  wasmtime_linker_t *lk = wasmtime_linker_new(engine);
  if ((err = wasmtime_linker_define_wasi(lk))) die("define wasi", err, NULL);
  if (!wasmtime_linker_get(lk, cx, "wasi_snapshot_preview1", 22, "fd_read", 7, &orig_fd_read)) die("no fd_read", NULL, NULL);
  wasmtime_linker_allow_shadowing(lk, true);
  if (img_imports_memory) {
    wasmtime_extern_t me = {.kind = WASMTIME_EXTERN_SHAREDMEMORY, .of.sharedmemory = shm};
    if ((err = wasmtime_linker_define(lk, cx, "env", 3, "memory", 6, &me))) die("define memory", err, NULL);
  }
  if (!cli_env) {   /* --cli: WASI's own fd_read (a compile reads its files through it; the shadow forwards only fd 0) */
    wasm_valtype_vec_t ps, rs;
    wasm_valtype_t *p4[4] = {wasm_valtype_new_i32(), wasm_valtype_new_i32(), wasm_valtype_new_i32(), wasm_valtype_new_i32()};
    wasm_valtype_t *r1[1] = {wasm_valtype_new_i32()};
    wasm_valtype_vec_new(&ps, 4, p4);
    wasm_valtype_vec_new(&rs, 1, r1);
    wasm_functype_t *ft = wasm_functype_new(&ps, &rs);
    if ((err = wasmtime_linker_define_func(lk, "wasi_snapshot_preview1", 22, "fd_read", 7, ft, fd_read_cb, NULL, NULL)))
      die("define fd_read", err, NULL);
  }
  wasm_trap_t *trap = NULL;
  if ((err = wasmtime_linker_instantiate(lk, cx, mod, &img.inst, &trap)) || trap) die("instantiate image", err, trap);
  long long t2 = now_ns();
  wasmtime_extern_t me;
  if (!img_imports_memory) {
    if (!wasmtime_instance_export_get(cx, &img.inst, "memory", 6, &me) || me.kind != WASMTIME_EXTERN_SHAREDMEMORY)
      die("the image neither imports nor exports a shared memory", NULL, NULL);
    shm = me.of.sharedmemory;
  }
  if (!cli_env) make_stdio_shim(cx);   /* the shadowed fd_read's route to WASI for every fd but 0 */
  if (!cli_env)
    fprintf(stderr, "vs-embed: image ready: module %lld ms (%s), instantiate %lld ms\n", (t1 - t0) / 1000000,
            mod && cwasm && stat(cwasm, &sb) == 0 ? "cwasm" : "compiled", (t2 - t1) / 1000000);
  session_thr.tid = 0;
  jq_init(&sjq);
  pthread_t st = spawn_big(session_main, NULL);
  if (cli_env) {   /* --cli: the image's end is ours (its stdin is inherited, no request loop) */
    pthread_join(st, NULL);
    pthread_mutex_lock(&out_mu);
    fflush(stdout);
    pthread_mutex_unlock(&out_mu);
    return image_exit < 0 ? 0 : image_exit;
  }
  if (repl_mode) repl_loop(); else serve();
  feed("", 0, 1);
  pthread_join(st, NULL);
  for (int t = 0; t < nworkers; t++) { job_t q = {.op = 3}; run_job(t + 1, &q); pthread_join(workers[t]->pt, NULL); }
  return image_exit < 0 ? 0 : image_exit;
}

static const char *symtab_path;
int bench_main_with(wasm_engine_t *engine);   /* bench.c: the engine microbench */
int mesh_main_with(wasm_engine_t *engine, int argc, char **argv);   /* mesh.c: `vs-embed mesh`, the worker mesh */

int main(int argc, char **argv) {
  if (argc > 1 && !strcmp(argv[1], "mesh")) {   /* the worker mesh (mesh.c): its own argument shape after the verb */
    make_engine(0, 1);
    return mesh_main_with(engine, argc - 1, argv + 1);
  }
  int winch = 0, i = 1;
  const char *dir = NULL, *cwasm = NULL;
  int bench = argc > 1 && !strcmp(argv[1], "bench");
  if (bench) i = 2;
  for (; i < argc; i++) {
    if (!strcmp(argv[i], "--winch")) winch = 1;
    else if (!strcmp(argv[i], "--dir") && i + 1 < argc && !dir) dir = argv[++i];
    else if (!strcmp(argv[i], "--cwasm") && i + 1 < argc) cwasm = argv[++i];
    else if (!strcmp(argv[i], "--symtab") && i + 1 < argc) symtab_path = argv[++i];
    else if (!strcmp(argv[i], "--template") && i + 1 < argc) tmpl_path = argv[++i];
    else if (!strcmp(argv[i], "--exec-load") && i + 1 < argc) exec_load_abi = !strcmp(argv[++i], "abi");
    else if (!strcmp(argv[i], "--dir") && i + 1 < argc) { if (nxdirs < MAXDIR) xdirs[nxdirs++] = argv[++i]; else ++i; }
    else if (!strcmp(argv[i], "--env") && i + 1 < argc) { if (nenvs < MAXENV) envs[nenvs++] = argv[++i]; else ++i; }
    else if (!strcmp(argv[i], "-W") && i + 1 < argc) ++i;   /* the stock CLI's engine flags: make_engine sets them */
    else if (!strcmp(argv[i], "--cli")) cli_env = 1;
    else if (!strcmp(argv[i], "--repl")) repl_mode = 1;
    else if (!strcmp(argv[i], "--manifest") && i + 1 < argc) boot_manifest = argv[++i];
    else if (!strcmp(argv[i], "--root") && i + 1 < argc) boot_root = argv[++i];
    else break;
  }
  make_engine(winch, !(bench && winch));
  if (no_signals()) cwasm = NULL;   /* compiled under the other configuration: neither read nor rewritten */
  if (bench) return bench_main_with(engine);
  if (i >= argc || !dir) {
    fprintf(stderr, "usage: vs-embed [--winch] [--cwasm <file>] [--template <builder.wasm>] [--exec-load link|abi] [--cli] --dir <host>::<guest> [--dir …] [--env N=V …] [-W <flag> …] <image.wasm> <argv…>\n"
                    "       vs-embed bench [--winch]\n");
    return 2;
  }
  /* the symbol table sealed beside the image (<stem>.symtab), unless --symtab names one */
  char st[4200];
  if (!symtab_path) {
    const char *im = argv[i];
    size_t l = strlen(im);
    snprintf(st, sizeof st, "%.*s.symtab", (int)(l > 5 && !strcmp(im + l - 5, ".wasm") ? l - 5 : l), im);
    symtab_path = st;
  }
  read_symtab(symtab_path);
  if (!cli_env) fprintf(stderr, "vs-embed: %d leg rows from %s\n", nlegs, symtab_path);
  return run_image(argc - i, argv + i, dir, cwasm);
}
