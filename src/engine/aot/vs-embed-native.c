/*
 * vs-embed-native — the dynamic-link ABI's dev protocol (docs/dynamic-link-abi.md §6) served by NATIVE modules:
 * the C embedder vs/term/hosts/c/vs-embed.c with wasmtime replaced by the ABI-3 module runtime (vsmod.h, vs-load.c).
 *
 *   vs-embed-native [--so <image.so>] [--symtab <file>] [--exec-load abi] --dir <host>::<guest> [--dir …]
 *                   <image.wasm> <argv…>
 *   vs-embed-native --save-start --dir <host>::<guest> <image.wasm> session   keeps the image as its init leaves it, for the
 *                   sessions after to start from (THE SESSION'S SAVED START, below; the install's step, vs.c THE PREPARE)
 *   vs-embed-native mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- args…]   the worker mesh
 *                   (vs-embed-native-mesh.c: vs-embed mesh's protocol, src/term/hosts/c/mesh.c, over native modules)
 *
 * vs-embed's argv is taken as it stands: its `-W <flag>` and `--cwasm <file>` are read and unused (natively every
 * proposal is on, and the image's native object is vs-aot's, found by its cache law), so a caller written for vs-embed
 * (scripts/vs-wasm-leg compile_session, toolchain/fast-loop, test/hosts/session/rest_flavor.vs) runs this unchanged.
 *
 * The image is the native shared object of <image.wasm> — `vs-aot --build <image.wasm>`'s, found (or built) by the
 * launcher's cache law (--so names one instead). It runs on its own OS thread (the session thread) under vs-load's
 * WASI, its fd 0 this embedder's: the READ POINT (ABI §1). A request on our stdin is `<op> <id> <n>\n` + n bytes;
 * `eval load inst stat dump quit` are moved to the image's fd 0 unchanged and its rows to our stdout unchanged; the
 * loader's ops are this embedder's (ABI §6): ecall, call, spawn, xcall, kload, kcall, kecall — rows L, R, X, D, the
 * same text as vs-embed's (timing fields aside).
 *
 * A record (a session module m<k>.wasm, or a kernel record): the bytes' sha256 and the toolchain id give vs-aot's cache
 * key, and a record whose native object is there is dlopen'd. One that is not — a record THE SESSION just emitted —
 * runs at once on the interpreter tier (VS_RECORD_TIER=interp, the default): its IR is ModI's translation by the
 * resident emitter (a child process of this binary, `--emitd`, hosting Endive's parser, ModI and ModC in one JVM
 * through JNI — no JVM start per record), read and run by vs-interp.c; a function of it that gets hot (VS_PROMOTE calls
 * + back-edges, default 1000) starts its native build in the background, and is swapped to native code when the
 * object is loaded (rec_add_interp, below). The native build — at the load under VS_RECORD_TIER=native, or for a
 * record not interpretable — is the resident emitter's C, compiled by cc with vs-aot's flags into
 * <cache>/<key>/<host>.<recipe8>/module.so, then dlopen'd. Each import resolves by ABI §3's rule, in order:
 * env.memory the image's memory; `c.<name>` the image's export <name>; any other `<mod>.<name>` the image's export of
 * that whole name, else its leg row in the sealed symtab → the image's `f<index>`; a leaf global `l.<leaf>` through the
 * image's ThreadUnsafeLoadScratch and vs.load.intern when it has them; a function nothing supplies a named trap stub
 * (LEG!<mod>.<name>); anything else refuses the load. A fn record's row comes from the image's vr-row-alloc(base) and
 * fills tbl 4R…4R+3 with its invoke.d0–d3 (§4); a form record runs once at load.
 *
 * It decides nothing a program means: every name is resolved by the exact-name rule, every word it passes it was
 * handed, and the only things it reads from a program's memory are the bytes and words a request names. Traps and
 * uncaught exceptions in a load or a call are rows (X, L … ran-trapped), never the end of the session: each call
 * into the image's or a record's code at the read point runs under its own trap frame and a base exception handler.
 *
 * Native runtime: `#define VSRT_NO_MAIN` + `#include "vs-load.c"` (its WASI, memories, tables, exceptions, wait/notify,
 * module_open). Its vs_trap is renamed here and replaced by one that records the cause for a row before it unwinds.
 */
#define _GNU_SOURCE
#define VSRT_NO_MAIN
#define vs_trap vsrt_trap_base
#include "vs-load.c"
#include "vs-caps.h"                      /* THE LOADER RULE (release gate G9): rec_bind refuses an ungranted leaf */
#ifndef VS_PATH_LIST_SEP
#define VS_PATH_LIST_SEP ':'            /* PATH's separator (win32/vs_platform.h: ';') */
#endif
#if !defined(VS_LIBJVM) && defined(__APPLE__)
#define VS_LIBJVM "lib/server/libjvm.dylib" /* a macOS JDK */
#endif
#ifndef VS_LIBJVM
#define VS_LIBJVM "lib/server/libjvm.so" /* the JVM under its home (win32/vs_platform.h: bin/server/jvm.dll) */
#endif
#ifndef VS_CP_SEP
#define VS_CP_SEP ":"
#endif
#ifndef VS_DEFAULT_CC
#define VS_DEFAULT_CC "cc"
#endif
#undef vs_trap
#include <jni.h>
#include <poll.h>
#include <spawn.h>
#include <stdarg.h>
#include <sys/resource.h>
#include <sys/wait.h>

#ifndef VSEN_AOT_DIR
#define VSEN_AOT_DIR ""   /* none compiled in (bazel/rules_vs/engine): this executable's directory's parent (toolchain_init) */
#endif
/* the records a session may load: a `vs.thread` program's session over the 146-source eve stream loads 13,221 (MEASURED
 * 2026-11-27, CP31's pair), so 16,384 left a quarter of headroom; the per-thread arrays are calloc'd or static (bss) */
#define MAXREC 65536
#define MAXTHR 16
#define MAXARG 16
extern char **environ;

/* ── per-thread state: the loader's thost first (vs-load's thread_exit casts I->thr->host to it), then the cause of
 * the last trap, written by vs_trap or the fault handler before they unwind to the thread's current exit frame ── */
typedef struct {
  thost t;
  char trap[600];
  int trapped;
  volatile int armed;          /* the thread is inside guest code under a live exit frame */
  void *bt[64];                /* the native frames at the trap (vs_trap, on_fault): THE TRAP'S FRAMES, the mesh's wasm backtrace */
  int nbt;
} ehost;
typedef struct thr {
  int tid;
  vs_thread vt;
  ehost host;
  int has_image;               /* the session thread: the image instance runs here */
  vs_inst *inst[MAXREC];
  char have[MAXREC];
  struct imod *im[MAXREC];     /* a record on the interpreter tier: this thread's module (its contexts copy the instance) */
} thr_t;
static __thread thr_t *cur_thr;

__attribute__((visibility("default"), noreturn)) void vs_trap(vs_inst *I, const char *what);
__attribute__((visibility("default"))) void vs_trap(vs_inst *I, const char *what) {
  ehost *h = (ehost *) I->thr->host;
  snprintf(h->trap, sizeof h->trap, "%s", what);
  h->trapped = 1;
#ifndef _WIN32
  h->nbt = backtrace(h->bt, 64);
#endif
  thread_exit(I, 134);
}

/* the interpreter tier (vs-interp.c: its interpreter, IR reader and promotion, on this runtime): a record compiled
 * for the first time runs at once from its IR, and its native object is built in the background when it gets hot */
#define VS_INTERP_LIB
#include "vs-interp.c"
#include "vs-lift.h"                      /* a record's module with its leaf addresses open: what its native code is keyed by */

/* ── rows ──────────────────────────────────────────────────────────────────────────────────────────────────── */
static pthread_mutex_t out_mu = PTHREAD_MUTEX_INITIALIZER;
static void row(const char *fmt, ...) {
  va_list ap;
  pthread_mutex_lock(&out_mu);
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
  return (long long) t.tv_sec * 1000000000LL + t.tv_nsec;
}
static void die(const char *what) {
  fprintf(stderr, "vs-embed-native: %s\n", what);
  exit(1);
}
static uint8_t *read_file(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  long sz = ftell(f);
  fseek(f, 0, SEEK_SET);
  uint8_t *b = malloc(sz > 0 ? sz : 1);
  *n = fread(b, 1, sz > 0 ? sz : 0, f);
  fclose(f);
  return b;
}

/* ── SHA-256 (FIPS 180-4), for vs-aot's cache key of a record's bytes ─────────────────────────────────────── */
typedef struct { uint32_t h[8]; uint64_t len; uint8_t buf[64]; size_t n; } sha256_t;
static const uint32_t SHA_K[64] = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01,
  0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
  0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08,
  0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
static void sha_block(sha256_t *s, const uint8_t *p) {
  uint32_t w[64], a, b, c, d, e, f, g, h;
  for (int i = 0; i < 16; i++) w[i] = (uint32_t) p[4 * i] << 24 | (uint32_t) p[4 * i + 1] << 16 | (uint32_t) p[4 * i + 2] << 8 | p[4 * i + 3];
  for (int i = 16; i < 64; i++) {
    uint32_t s0 = ROR(w[i - 15], 7) ^ ROR(w[i - 15], 18) ^ (w[i - 15] >> 3), s1 = ROR(w[i - 2], 17) ^ ROR(w[i - 2], 19) ^ (w[i - 2] >> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }
  a = s->h[0]; b = s->h[1]; c = s->h[2]; d = s->h[3]; e = s->h[4]; f = s->h[5]; g = s->h[6]; h = s->h[7];
  for (int i = 0; i < 64; i++) {
    uint32_t t1 = h + (ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25)) + ((e & f) ^ (~e & g)) + SHA_K[i] + w[i];
    uint32_t t2 = (ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
    h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
  }
  s->h[0] += a; s->h[1] += b; s->h[2] += c; s->h[3] += d; s->h[4] += e; s->h[5] += f; s->h[6] += g; s->h[7] += h;
}
static void sha_init(sha256_t *s) {
  static const uint32_t H0[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
  memcpy(s->h, H0, sizeof H0);
  s->len = 0;
  s->n = 0;
}
static void sha_add(sha256_t *s, const void *data, size_t n) {
  const uint8_t *p = data;
  s->len += n;
  while (n) {
    size_t k = 64 - s->n < n ? 64 - s->n : n;
    memcpy(s->buf + s->n, p, k);
    s->n += k; p += k; n -= k;
    if (s->n == 64) { sha_block(s, s->buf); s->n = 0; }
  }
}
static void sha_hex(sha256_t *s, char out[65]) {
  uint64_t bits = s->len * 8;
  uint8_t pad = 0x80, z = 0, l[8];
  sha_add(s, &pad, 1);
  while (s->n != 56) sha_add(s, &z, 1);
  for (int i = 0; i < 8; i++) l[i] = (uint8_t) (bits >> (56 - 8 * i));
  sha_add(s, l, 8);
  for (int i = 0; i < 8; i++) sprintf(out + 8 * i, "%08x", s->h[i]);
  out[64] = 0;
}

/* ── the toolchain: vs-aot's cache law (`vs-aot --law`) and the module compiler, kept resident ─────────────────── */
static char engine_path[4096];            /* vs-aot (default: beside this executable; aot/build.c makes both) */
static char self_dir[4096];               /* this executable's directory: vs-aot, modc/, jar.path (aot/build.c) */
static char aot_dir[4096];                /* the sources: vsmod.h, for cc -I (VSEN_AOT_DIR) */
static char cache_dir[4096];              /* vs-aot's cache */
static char hostrecipe[160];              /* <host>.<recipe8>: where an object lives under its key */
static char tid[80];                      /* the toolchain id */
static const char *cc_bin;
static pid_t emitd_pid;
static FILE *emitd_in, *emitd_out;
static int rec_tier_interp;   /* defined below; toolchain_init sets it 0 when there is no resident emitter */
static pthread_mutex_t emit_mu = PTHREAD_MUTEX_INITIALIZER;
static long build_seq;

/* run argv (no shell), its stdout into out (trailing newlines and spaces trimmed); its exit status, -1 when it
 * cannot start; stderr is inherited (vs-aot reports a build's progress there) */
static int run_capture(char *const argv[], char *out, size_t cap) {
  int pfd[2];
  pid_t pid;
  if (pipe(pfd)) return -1;
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, pfd[1], 1);
  posix_spawn_file_actions_addclose(&fa, pfd[0]);
  int rc = posix_spawnp(&pid, argv[0], &fa, NULL, argv, environ);
  posix_spawn_file_actions_destroy(&fa);
  close(pfd[1]);
  if (rc) { close(pfd[0]); return -1; }
  size_t n = 0;
  ssize_t r;
  while (n < cap - 1 && (r = read(pfd[0], out + n, cap - 1 - n)) > 0) n += (size_t) r;
  close(pfd[0]);
  out[n] = 0;
  while (n && (out[n - 1] == '\n' || out[n - 1] == ' ')) out[--n] = 0;
  int st = -1;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}
static int find_on_path(const char *name, char *out, size_t cap) {
  const char *p = getenv("PATH");
  if (!p) return 0;
  char dir[4096];
  while (*p) {
    const char *e = strchr(p, VS_PATH_LIST_SEP);
    size_t l = e ? (size_t) (e - p) : strlen(p);
    snprintf(dir, sizeof dir, "%.*s/%s", (int) l, p, name);
    if (access(dir, X_OK) == 0) { snprintf(out, cap, "%s", dir); return 1; }
    p += l + (e ? 1 : 0);
  }
  return 0;
}
static int libjvm_path(char *out, size_t cap) {
  char j[4096], *rp;
  const char *jh = getenv("JAVA_HOME");
  if (jh) { snprintf(out, cap, "%s/" VS_LIBJVM, jh); if (access(out, R_OK) == 0) return 1; }
  if (!find_on_path("java", j, sizeof j) || !(rp = realpath(j, NULL))) return 0;
  char *s = strrchr(rp, '/');
  if (s) *s = 0;                          /* …/bin */
  s = strrchr(rp, '/');
  if (s) *s = 0;                          /* the JDK home */
  snprintf(out, cap, "%s/" VS_LIBJVM, rp);
  free(rp);
  return access(out, R_OK) == 0;
}
static void layer_open(void);
static int st_saving;   /* --save-start (below) */
static void toolchain_init(const char *self) {
  {
    ssize_t k = vs_self_exe(self_dir, sizeof self_dir);
    if (k <= 0) die("cannot find this executable's directory");
    self_dir[k] = 0;
    char *sl = strrchr(self_dir, '/');
    if (sl) *sl = 0;
  }
  if (!engine_path[0]) snprintf(engine_path, sizeof engine_path, "%s/vs-aot", self_dir);
  if (*VSEN_AOT_DIR) snprintf(aot_dir, sizeof aot_dir, "%s", VSEN_AOT_DIR);
  else {   /* <aot>/out/vs-embed-native -> <aot>: the outputs carry no checkout path, so they are cached by content */
    snprintf(aot_dir, sizeof aot_dir, "%s", self_dir);
    char *up = strrchr(aot_dir, '/');
    if (up) *up = 0; else snprintf(aot_dir, sizeof aot_dir, ".");
  }
  cc_bin = getenv("CC") && *getenv("CC") ? getenv("CC") : VS_DEFAULT_CC;
  /* A SAVED START loads no record, so it asks for no cache law and starts no emitter. The law holds the C compiler's
   * version: on a fresh install asking for it made the C compiler first, every core for 28 s, while the launch waited
   * for a start that takes 1.5 s (MEASURED 2027-01-01, usermanager's first launch on an empty home) */
  if (st_saving) return;
  /* the cache law, vs-aot's own: so a record this embedder builds is the object vs-aot would find, and back */
  char law[8400], *a1, *a2;
  char *lav[] = {engine_path, "--law", NULL};
  if (run_capture(lav, law, sizeof law) != 0 || !(a1 = strchr(law, '\n')) || !(a2 = strchr(a1 + 1, '\n')))
    die("vs-aot --law failed (the record toolchain)");
  *a1 = 0;
  *a2 = 0;
  snprintf(tid, sizeof tid, "%s", law);
  snprintf(cache_dir, sizeof cache_dir, "%s", a1 + 1);
  snprintf(hostrecipe, sizeof hostrecipe, "%s", a2 + 1);
  if (strlen(tid) != 64) die("vs-aot --law gave no toolchain id");
  /* the resident emitter: this binary again, `--emitd <classpath> <libjvm>`, a JVM hosting ModC through JNI; the
   * module compiler's classes and the pinned jar are aot/build.c's, beside this executable */
  /* NO RESIDENT EMITTER (an engine pack: toolchain/engine-prebuilt ships this executable without aot/build.c's jar.path
   * and modc/ classes, and a user's machine may have no JVM): every record is built natively by vs-aot itself,
   * `vs-aot --build <m.wasm>`, under the same cache law (rb_begin), so a record is built once per its bytes and found by
   * every later session. MEASURED before (2026-12-08, the linux-x86_64 pack of ac7c97f02af): THE SESSION on the pack's
   * embedder died at start, `no jar.path beside this executable`, so no `vs run` could take it. */
  char cp[16384], jvm[4096], jarp[4200], jar[4096] = "", modcd[4300];
  snprintf(jarp, sizeof jarp, "%s/jar.path", self_dir);
  snprintf(modcd, sizeof modcd, "%s/modc", self_dir);
  FILE *jf = fopen(jarp, "r");
  int have = jf && fgets(jar, sizeof jar, jf) && access(modcd, R_OK) == 0 && libjvm_path(jvm, sizeof jvm);
  if (jf) fclose(jf);
  if (!have) { rec_tier_interp = 0; layer_open(); return; }
  jar[strcspn(jar, "\r\n")] = 0;
  snprintf(cp, sizeof cp, "%s/modc" VS_CP_SEP "%s", self_dir, jar);
  int pin[2], pout[2];
  if (pipe(pin) || pipe(pout)) die("pipe");
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, pin[0], 0);
  posix_spawn_file_actions_adddup2(&fa, pout[1], 1);
  posix_spawn_file_actions_addclose(&fa, pin[1]);
  posix_spawn_file_actions_addclose(&fa, pout[0]);
  char *av[] = {(char *) self, "--emitd", cp, jvm, NULL};
  char selfexe[PATH_MAX];
  if (vs_self_exe(selfexe, sizeof selfexe) <= 0) die("cannot find this executable (the resident emitter)");
  if (posix_spawn(&emitd_pid, selfexe, &fa, NULL, av, environ)) die("cannot start the resident emitter");
  posix_spawn_file_actions_destroy(&fa);
  close(pin[0]);
  close(pout[1]);
  emitd_in = fdopen(pin[1], "w");
  emitd_out = fdopen(pout[0], "r");
  layer_open();
}

/* A record's native build, in two halves so a request's records compile side by side: the begin hashes the bytes
 * (the cache key: sha256("toolchain:<id>\nmodule:<sha256>\n"), vs-aot's), and on a miss emits the C through the
 * resident emitter and starts cc; the end waits for cc and publishes <cache>/<key>/<host>.<recipe8>/module.so — the
 * object vs-aot would build and find — by one rename. (The C is one file here, split 8 in vs-aot: the object's
 * behaviour is the same; the universal C directory <key>/c is vs-aot's alone.) Times in ns. */
typedef struct { long long emit_ns, cc_ns; int hit; char sha[65]; const vsmod_desc *lib; } build_t;   /* lib: found in the pack's library */
typedef struct {
  build_t bt;
  char so[4500], tmp[4400], dir[4400], tso[4500];
  pid_t pid;                   /* cc, while it runs */
  long long t_cc;
  char *why;
} bjob_t;
/* THE PACK'S LIBRARY FOR THIS SESSION: the native code of VS's own layer (valuescript-run.stream), one shared object,
 * <aot>/prebuilt/session/<HOST>/<the stream's key>.so, a descriptor a module, vsmod_describe_<its sha's first 16> — the module
 * with its leaf addresses open (vs-lift.h), so any session's copy of it is found. A pack whose stream has no library here is the
 * pack's defect, and is said so: what it lacks would be compiled at the user's launch. */
static void *layer_so;
static char layer_path[8400];
static void layer_open(void) {
  char p[4400], key[64] = "", host[160];
  snprintf(p, sizeof p, "%s/../../vs/kernel/wasm/valuescript-run.stream/key", aot_dir);
  FILE *f = fopen(p, "r");
  if (!f) return;
  if (!fgets(key, sizeof key, f)) key[0] = 0;
  fclose(f);
  key[strcspn(key, "\r\n")] = 0;
  snprintf(host, sizeof host, "%s", hostrecipe);
  char *dot = strrchr(host, '.');
  if (dot) *dot = 0;
  snprintf(layer_path, sizeof layer_path, "%s/prebuilt/session/%s/%s.so", aot_dir, host, key);
  layer_so = dlopen(layer_path, RTLD_LAZY | RTLD_LOCAL);
  if (!layer_so && !emitd_in)
    fprintf(stderr, "vs-embed-native: a defect of this engine pack: it has no native code of VS's own Java layer (%s), which is compiled now\n",
            layer_path);
}
static const vsmod_desc *layer_find(const char *sha) {
  char sym[48];
  if (!layer_so) return NULL;
  snprintf(sym, sizeof sym, "vsmod_describe_%.16s", sha);
  vsmod_describe_fn f = (vsmod_describe_fn) dlsym(layer_so, sym);
  return f ? f() : NULL;
}
/* the key alone: the bytes' sha, the object's place, whether it is there */
static void rb_key(const uint8_t *b, size_t n, bjob_t *j, char key[65]) {
  sha256_t s;
  char key_in[256];
  memset(j, 0, sizeof *j);
  sha_init(&s);
  sha_add(&s, b, n);
  sha_hex(&s, j->bt.sha);
  snprintf(key_in, sizeof key_in, "toolchain:%s\nmodule:%s\n", tid, j->bt.sha);
  sha_init(&s);
  sha_add(&s, key_in, strlen(key_in));
  sha_hex(&s, key);
  snprintf(j->dir, sizeof j->dir, "%s/%s/%s", cache_dir, key, hostrecipe);
  snprintf(j->so, sizeof j->so, "%s/module.so", j->dir);
  j->bt.lib = layer_find(j->bt.sha);
  if (j->bt.lib) snprintf(j->so, sizeof j->so, "%s", layer_path);
  j->bt.hit = j->bt.lib || access(j->so, R_OK) == 0;
}
static long n_built;            /* modules vs-aot built for this session, and how long it took */
static long long ns_built;
static void rb_begin(const uint8_t *b, size_t n, bjob_t *j) {
  char key[65], in[4500], cfile[4500];
  rb_key(b, n, j, key);
  if (j->bt.hit) return;
  if (!emitd_in) {   /* no resident emitter (toolchain_init): vs-aot builds the record and publishes it where rb_key looks */
    char tmpd[4400], in[4500], got[4600];
    pthread_mutex_lock(&emit_mu);
    snprintf(tmpd, sizeof tmpd, "%s/%s.tmp.%d.%ld", cache_dir, key, (int) getpid(), ++build_seq);
    pthread_mutex_unlock(&emit_mu);
    mkdir(cache_dir, 0777);
    if (mkdir(tmpd, 0777) && errno != EEXIST) { j->why = strdup("build: cannot make its directory"); return; }
    snprintf(in, sizeof in, "%s/m.wasm", tmpd);
    FILE *f = fopen(in, "wb");
    if (!f || fwrite(b, 1, n, f) != n) { if (f) fclose(f); j->why = strdup("build: cannot write the module"); return; }
    fclose(f);
    long long t0 = now_ns();
    char *bav[] = {engine_path, "--build", in, NULL};
    int rc = run_capture(bav, got, sizeof got);
    j->bt.cc_ns = now_ns() - t0;
    n_built++;
    ns_built += j->bt.cc_ns;
    unlink(in);
    rmdir(tmpd);
    if (rc != 0 || access(got, R_OK)) { j->why = strdup("build: vs-aot --build failed"); return; }
    snprintf(j->so, sizeof j->so, "%s", got);
    j->bt.hit = 1;   /* rb_end has nothing to wait for */
    return;
  }
  pthread_mutex_lock(&emit_mu);
  snprintf(j->tmp, sizeof j->tmp, "%s/%s.tmp.%d.%ld", cache_dir, key, (int) getpid(), ++build_seq);
  pthread_mutex_unlock(&emit_mu);
  mkdir(cache_dir, 0777);
  if (mkdir(j->tmp, 0777) && errno != EEXIST) { j->why = strdup("build: cannot make its directory"); return; }
  snprintf(in, sizeof in, "%s/m.wasm", j->tmp);
  snprintf(cfile, sizeof cfile, "%s/m.c", j->tmp);
  snprintf(j->tso, sizeof j->tso, "%s/module.so", j->tmp);
  FILE *f = fopen(in, "wb");
  if (!f || fwrite(b, 1, n, f) != n) { if (f) fclose(f); j->why = strdup("build: cannot write the module"); return; }
  fclose(f);
  /* the emitter: one line out, one line back (`ok …` / `refused <why>` / `failed <why>`) */
  char ans[2048];
  long long t0 = now_ns();
  pthread_mutex_lock(&emit_mu);
  int okw = fprintf(emitd_in, "%s %s\n", in, cfile) > 0 && fflush(emitd_in) == 0;
  char *got = okw ? fgets(ans, sizeof ans, emitd_out) : NULL;
  pthread_mutex_unlock(&emit_mu);
  j->t_cc = now_ns();
  j->bt.emit_ns = j->t_cc - t0;
  if (!got) { j->why = strdup("build: the resident emitter is gone"); return; }
  for (char *p = ans; *p; p++) if (*p == '\n') *p = 0;
  if (strncmp(ans, "ok", 2)) { if (asprintf(&j->why, "emit: %s", ans) < 0) j->why = strdup("emit"); return; }
  unlink(in);
  /* cc, vs-aot's recipe (its compile flags, -shared, -lm) in one invocation: compile and link */
  char inc[4200];
  snprintf(inc, sizeof inc, "-I%s", aot_dir);
#ifdef _WIN32
  char shim[4300];   /* a PE DLL forwards vs_* to this executable (win32/vsmod_win32_shim.c; vs-aot's Windows recipe) */
  snprintf(shim, sizeof shim, "%s/win32/vsmod_win32_shim.c", aot_dir);
  char def[4300];    /* its exports: vsmod_describe and the shim's binder (win32/vsmod.def) */
  snprintf(def, sizeof def, "%s/win32/vsmod.def", aot_dir);
  char *av[] = {(char *) cc_bin, "-O2", "-fPIC", "-fvisibility=hidden", "-w", "-DVS_GUARD", inc, "-shared", "-Wl,--exclude-all-symbols", "-o", j->tso, cfile, shim, def, "-lm", NULL};
#elif defined(__APPLE__)   /* a Mach-O dylib leaves vs_* to the loader, as vs-aot's LINK_FLAGS */
  char *av[] = {(char *) cc_bin, "-O2", "-fPIC", "-fvisibility=hidden", "-w", "-DVS_GUARD", inc, "-shared", "-undefined", "dynamic_lookup", "-o", j->tso, cfile, "-lm", NULL};
#else
  char *av[] = {(char *) cc_bin, "-O2", "-fPIC", "-fvisibility=hidden", "-w", "-DVS_GUARD", inc, "-shared", "-o", j->tso, cfile, "-lm", NULL};
#endif
  if (posix_spawnp(&j->pid, cc_bin, NULL, NULL, av, environ)) { j->pid = 0; j->why = strdup("build: cannot run cc"); }
}
static char *rb_end(bjob_t *j) {
  if (j->why) { char *w = j->why; j->why = NULL; return w; }
  if (j->bt.hit) return NULL;
  int st = -1;
  while (waitpid(j->pid, &st, 0) < 0 && errno == EINTR) {}
  j->pid = 0;
  j->bt.cc_ns = now_ns() - j->t_cc;
  if (!WIFEXITED(st) || WEXITSTATUS(st)) return strdup("build: cc failed");
  char cfile[4500];
  snprintf(cfile, sizeof cfile, "%s/m.c", j->tmp);
  unlink(cfile);
  {
    char kd[4500];
    snprintf(kd, sizeof kd, "%s", j->dir);
    char *sl = strrchr(kd, '/');
    if (sl) { *sl = 0; mkdir(kd, 0777); }   /* <cache>/<key> */
  }
  if (rename(j->tmp, j->dir)) { unlink(j->tso); rmdir(j->tmp); }   /* another build published first: the same .so */
  return access(j->so, R_OK) == 0 ? NULL : strdup("build: no shared object");
}
/* the builds a request started ahead of its loads (prebuild), by the bytes' sha: their own costs for the L rows */
typedef struct { char sha[65]; build_t bt; } done_t;
static done_t prebuilt[256];
static int nprebuilt;
static char *rec_build(const uint8_t *b, size_t n, char *so, size_t socap, build_t *bt) {
  bjob_t j;
  rb_begin(b, n, &j);
  char *w = rb_end(&j);
  snprintf(so, socap, "%s", j.so);
  *bt = j.bt;
  for (int i = 0; i < nprebuilt; i++)
    if (!strcmp(prebuilt[i].sha, bt->sha)) { *bt = prebuilt[i].bt; prebuilt[i].sha[0] = 0; break; }
  return w;
}
/* A record's IR (the interpreter tier's, ModI's — exactly vs-aot --ir's translation) from the resident emitter:
 * `ir <in.wasm>` out, `ok <parse us> <translate us> <n>` + n bytes back (`refused <why>` / `failed <why>`). The bytes
 * are the caller's (malloc'd); 0 and the reason in *why when there are none. */
static uint8_t *ir_emit(const char *in, size_t *n, long long *ns, char **why) {
  char ans[2048];
  uint8_t *b = NULL;
  long long t0 = now_ns();
  pthread_mutex_lock(&emit_mu);
  int okw = fprintf(emitd_in, "ir %s\n", in) > 0 && fflush(emitd_in) == 0;
  char *got = okw ? fgets(ans, sizeof ans, emitd_out) : NULL;
  long long pu, tu;
  size_t len = 0;
  if (got && sscanf(ans, "ok %lld %lld %zu", &pu, &tu, &len) == 3) {
    b = malloc(len ? len : 1);
    if (fread(b, 1, len, emitd_out) != len) { free(b); b = NULL; got = NULL; }
  }
  pthread_mutex_unlock(&emit_mu);
  *ns = now_ns() - t0;
  *n = len;
  if (b) return b;
  if (!got) *why = strdup("ir: the resident emitter is gone");
  else {
    for (char *p = ans; *p; p++) if (*p == '\n') *p = 0;
    if (asprintf(why, "ir: %s", ans) < 0) *why = strdup("ir");
  }
  return NULL;
}

/* ── the resident emitter (`--emitd <classpath> <libjvm>`): Endive's parser + ModC in one JVM, driven through JNI.
 * Each request `<in.wasm> <out.c>` is exactly ModC.main's work — parse, a fresh ModC (split 1), emit(), write() — so a
 * record's C is byte-identical to `ModC <in> <out>`'s. Its own process: the JVM's signal handlers never meet the
 * embedder's guard-page handler. ── */
typedef jint (JNICALL *create_vm_fn)(JavaVM **, void **, void *);
typedef struct { const char *cp, *jvm; int rc; } emitd_args;
/* The warm-up module, shaped like a session record so the emitter's paths a record takes are compiled before the first
 * one arrives: imports of a shared env.memory, c.tbl, the tag c.t0, a mutable global c.g0 and functions of four
 * signatures (i32 and i64); $entry with a loop, loads and stores at offsets, i64 arithmetic, try_table catching the
 * imported tag around call and call_indirect, an atomic rmw, global get/set, select; invoke.d0/d1 with br_table, if and
 * throw (test/embed's warm.wat, assembled by wasm-tools 1.263.0 and validated with --features all). */
static const uint8_t WARM[] = {
  0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00, 0x01, 0x1e, 0x05, 0x60, 0x01, 0x7f, 0x01, 0x7f, 0x60, 0x01, 0x7f,
  0x00, 0x60, 0x02, 0x7f, 0x7f, 0x01, 0x7f, 0x60, 0x04, 0x7f, 0x7f, 0x7f, 0x7f, 0x01, 0x7f, 0x60, 0x02, 0x7e, 0x7f,
  0x01, 0x7e, 0x02, 0x48, 0x08, 0x03, 0x65, 0x6e, 0x76, 0x06, 0x6d, 0x65, 0x6d, 0x6f, 0x72, 0x79, 0x02, 0x03, 0x01,
  0x80, 0x80, 0x02, 0x01, 0x63, 0x03, 0x74, 0x62, 0x6c, 0x01, 0x70, 0x00, 0x01, 0x01, 0x63, 0x02, 0x74, 0x30, 0x04,
  0x00, 0x01, 0x01, 0x63, 0x02, 0x67, 0x30, 0x03, 0x7f, 0x01, 0x01, 0x72, 0x02, 0x62, 0x69, 0x00, 0x02, 0x01, 0x75,
  0x02, 0x64, 0x31, 0x00, 0x02, 0x01, 0x75, 0x02, 0x64, 0x33, 0x00, 0x03, 0x01, 0x6b, 0x02, 0x76, 0x6a, 0x00, 0x04,
  0x03, 0x04, 0x03, 0x02, 0x02, 0x00, 0x07, 0x22, 0x03, 0x06, 0x24, 0x65, 0x6e, 0x74, 0x72, 0x79, 0x00, 0x04, 0x09,
  0x69, 0x6e, 0x76, 0x6f, 0x6b, 0x65, 0x2e, 0x64, 0x30, 0x00, 0x05, 0x09, 0x69, 0x6e, 0x76, 0x6f, 0x6b, 0x65, 0x2e,
  0x64, 0x31, 0x00, 0x06, 0x0a, 0xb0, 0x01, 0x03, 0x7d, 0x02, 0x01, 0x7f, 0x01, 0x7e, 0x41, 0x00, 0x21, 0x02, 0x02,
  0x40, 0x03, 0x40, 0x20, 0x02, 0x20, 0x01, 0x4f, 0x0d, 0x01, 0x20, 0x00, 0x20, 0x00, 0x28, 0x02, 0x04, 0x20, 0x02,
  0x6a, 0x36, 0x02, 0x08, 0x20, 0x00, 0x20, 0x00, 0x29, 0x03, 0x00, 0x42, 0x03, 0x7e, 0x37, 0x03, 0x00, 0x20, 0x02,
  0x41, 0x01, 0x6a, 0x21, 0x02, 0x0c, 0x00, 0x0b, 0x0b, 0x02, 0x7f, 0x1f, 0x7f, 0x01, 0x00, 0x00, 0x00, 0x20, 0x00,
  0x20, 0x01, 0x41, 0x00, 0x11, 0x00, 0x00, 0x10, 0x01, 0x0b, 0x0f, 0x0b, 0x1a, 0x41, 0x98, 0x05, 0x41, 0x01, 0xfe,
  0x1e, 0x02, 0x00, 0x1a, 0x20, 0x00, 0xad, 0x23, 0x00, 0x10, 0x03, 0x21, 0x03, 0x20, 0x03, 0xa7, 0x24, 0x00, 0x20,
  0x00, 0x20, 0x01, 0x10, 0x00, 0x20, 0x00, 0x20, 0x01, 0x41, 0x01, 0x41, 0x02, 0x10, 0x02, 0x20, 0x00, 0x45, 0x1b,
  0x0b, 0x08, 0x00, 0x20, 0x00, 0x20, 0x01, 0x10, 0x04, 0x0b, 0x27, 0x00, 0x02, 0x40, 0x02, 0x40, 0x02, 0x40, 0x20,
  0x00, 0x0e, 0x02, 0x00, 0x01, 0x02, 0x0b, 0x41, 0x0a, 0x0f, 0x0b, 0x41, 0x14, 0x0f, 0x0b, 0x20, 0x00, 0x41, 0x00,
  0x48, 0x04, 0x7f, 0x20, 0x00, 0x08, 0x00, 0x05, 0x41, 0x1e, 0x0b, 0x0b, 0x00, 0x62, 0x04, 0x6e, 0x61, 0x6d, 0x65,
  0x01, 0x18, 0x05, 0x00, 0x02, 0x62, 0x69, 0x01, 0x02, 0x64, 0x31, 0x02, 0x02, 0x64, 0x33, 0x03, 0x02, 0x76, 0x6a,
  0x04, 0x05, 0x65, 0x6e, 0x74, 0x72, 0x79, 0x02, 0x0f, 0x01, 0x04, 0x04, 0x00, 0x01, 0x61, 0x01, 0x01, 0x62, 0x02,
  0x01, 0x69, 0x03, 0x01, 0x78, 0x03, 0x1c, 0x02, 0x04, 0x03, 0x00, 0x03, 0x6f, 0x75, 0x74, 0x01, 0x01, 0x6c, 0x02,
  0x01, 0x68, 0x06, 0x03, 0x00, 0x02, 0x62, 0x32, 0x01, 0x02, 0x62, 0x31, 0x02, 0x02, 0x62, 0x30, 0x04, 0x05, 0x01,
  0x00, 0x02, 0x74, 0x31, 0x07, 0x04, 0x01, 0x00, 0x01, 0x67, 0x0b, 0x05, 0x01, 0x00, 0x02, 0x74, 0x30};
static char *jexc(JNIEnv *e, jclass unsupported, int *refused) {
  jthrowable x = (*e)->ExceptionOccurred(e);
  (*e)->ExceptionClear(e);
  *refused = unsupported && (*e)->IsInstanceOf(e, x, unsupported);
  jclass tc = (*e)->FindClass(e, "java/lang/Throwable");
  jmethodID ts = (*e)->GetMethodID(e, tc, "toString", "()Ljava/lang/String;");
  jstring s = (jstring) (*e)->CallObjectMethod(e, x, ts);
  char *out = NULL;
  if (s) {
    const char *u = (*e)->GetStringUTFChars(e, s, NULL);
    out = strdup(u);
    (*e)->ReleaseStringUTFChars(e, s, u);
  } else out = strdup("exception");
  (*e)->ExceptionClear(e);
  for (char *p = out; *p; p++) if (*p == '\n') *p = ' ';
  return out;
}
static void *emitd_thread(void *arg) {
  emitd_args *A = arg;
  void *h = dlopen(A->jvm, RTLD_NOW | RTLD_GLOBAL);
  if (!h) { fprintf(stderr, "vs-embed-native emitd: %s\n", dlerror()); A->rc = 70; return NULL; }
  create_vm_fn create = (create_vm_fn) dlsym(h, "JNI_CreateJavaVM");
  char cpo[16500];
  snprintf(cpo, sizeof cpo, "-Djava.class.path=%s", A->cp);
  /* the VM's own messages to stderr: stdout is the reply pipe */
  JavaVMOption o[4] = {{.optionString = cpo}, {.optionString = "-Xmx2g"}, {.optionString = "-XX:+UseSerialGC"},
                       {.optionString = "-XX:+DisplayVMOutputToStderr"}};
  JavaVMInitArgs va = {.version = JNI_VERSION_1_8, .nOptions = 4, .options = o, .ignoreUnrecognized = JNI_FALSE};
  JavaVM *vm;
  JNIEnv *e;
  long long tj0 = now_ns();
  if (!create || create(&vm, (void **) &e, &va) != JNI_OK) { fprintf(stderr, "vs-embed-native emitd: no JVM\n"); A->rc = 70; return NULL; }
  long long tj1 = now_ns();
  jclass parser = (*e)->FindClass(e, "run/endive/wasm/Parser");
  jclass modc = (*e)->FindClass(e, "spike/modc/ModC");
  jclass uns = (*e)->FindClass(e, "spike/modc/ModC$Unsupported");
  jclass paths = (*e)->FindClass(e, "java/nio/file/Paths");
  jclass str = (*e)->FindClass(e, "java/lang/String");
  if (!parser || !modc || !uns || !paths || !str) { fprintf(stderr, "vs-embed-native emitd: classes missing (%s)\n", A->cp); A->rc = 70; return NULL; }
  parser = (*e)->NewGlobalRef(e, parser); modc = (*e)->NewGlobalRef(e, modc); uns = (*e)->NewGlobalRef(e, uns);
  paths = (*e)->NewGlobalRef(e, paths); str = (*e)->NewGlobalRef(e, str);
  jmethodID parse = (*e)->GetStaticMethodID(e, parser, "parse", "([B)Lrun/endive/wasm/WasmModule;");
  jmethodID ctor = (*e)->GetMethodID(e, modc, "<init>", "(Lrun/endive/wasm/WasmModule;)V");
  jfieldID split = (*e)->GetFieldID(e, modc, "split", "I");
  jmethodID emit = (*e)->GetMethodID(e, modc, "emit", "()Ljava/lang/String;");
  jmethodID write = (*e)->GetMethodID(e, modc, "write", "(Ljava/nio/file/Path;)J");
  jmethodID get = (*e)->GetStaticMethodID(e, paths, "get", "(Ljava/lang/String;[Ljava/lang/String;)Ljava/nio/file/Path;");
  if (!parse || !ctor || !split || !emit || !write || !get) { fprintf(stderr, "vs-embed-native emitd: methods missing\n"); A->rc = 70; return NULL; }
  /* the interpreter tier's translator, ModI (the same classes vs-aot --ir compiles: every .java of the module compiler) */
  jclass modi = (*e)->FindClass(e, "spike/modc/ModI");
  jclass unsi = modi ? (*e)->FindClass(e, "spike/modc/ModI$Unsupported") : NULL;
  if (!modi || !unsi) { fprintf(stderr, "vs-embed-native emitd: classes missing (%s)\n", A->cp); A->rc = 70; return NULL; }
  modi = (*e)->NewGlobalRef(e, modi);
  unsi = (*e)->NewGlobalRef(e, unsi);
  jmethodID ictor = (*e)->GetMethodID(e, modi, "<init>", "(Lrun/endive/wasm/WasmModule;)V");
  jmethodID iemit = (*e)->GetMethodID(e, modi, "emit", "()[B");
  if (!ictor || !iemit) { fprintf(stderr, "vs-embed-native emitd: ModI's methods missing\n"); A->rc = 70; return NULL; }
  /* warm-up: the parser's and the translators' first runs pay class loading and the JIT's first tiers. The tier's
   * own translator first, before the first request (the interpreter tier's ModI; ModC under VS_RECORD_TIER=native);
   * the other one between requests, one module at a time while no request waits (a promotion's C is not on the
   * session's path) */
  const char *wn = getenv("VS_EMBED_NATIVE_WARM"), *tier = getenv("VS_RECORD_TIER");
  int nwarm = wn ? atoi(wn) : 20, ir_first = !(tier && !strcmp(tier, "native"));
  jclass wc[2] = {ir_first ? modi : modc, ir_first ? modc : modi};
  jmethodID wctor[2] = {ir_first ? ictor : ctor, ir_first ? ctor : ictor}, wemit[2] = {ir_first ? iemit : emit, ir_first ? emit : iemit};
#define WARM_ONE(t) do { \
    (*e)->PushLocalFrame(e, 16); \
    jbyteArray a_ = (*e)->NewByteArray(e, sizeof WARM); \
    (*e)->SetByteArrayRegion(e, a_, 0, sizeof WARM, (const jbyte *) WARM); \
    jobject wm_ = (*e)->CallStaticObjectMethod(e, parser, parse, a_); \
    jobject m_ = wm_ ? (*e)->NewObject(e, wc[t], wctor[t], wm_) : NULL; \
    if (m_) (*e)->CallObjectMethod(e, m_, wemit[t]); \
    if ((*e)->ExceptionCheck(e)) (*e)->ExceptionClear(e); \
    (*e)->PopLocalFrame(e, NULL); \
  } while (0)
  for (int w = 0; w < nwarm; w++) WARM_ONE(0);
  fprintf(stderr, "vs-embed-native: emitter ready: JVM %lld ms, warm-up %d × %zu B %lld ms (%s)\n", (tj1 - tj0) / 1000000,
          nwarm, sizeof WARM, (now_ns() - tj1) / 1000000, ir_first ? "ModI" : "ModC");
  int idle_warm = nwarm;
  char line[9000], in[4500], outc[4500];
  for (;;) {
    while (idle_warm > 0) {
      struct pollfd pf = {.fd = 0, .events = POLLIN};
      if (poll(&pf, 1, 0) != 0) break;
      WARM_ONE(1);
      idle_warm--;
    }
    if (!fgets(line, sizeof line, stdin)) break;
    if (!strncmp(line, "ir ", 3)) {   /* the interpreter tier: ModI's IR, the bytes back on the reply pipe */
      if (sscanf(line + 3, "%4499s", in) != 1) { printf("failed bad-request\n"); fflush(stdout); continue; }
      size_t n;
      uint8_t *b = read_file(in, &n);
      if (!b) { printf("failed cannot-read %s\n", in); fflush(stdout); continue; }
      (*e)->PushLocalFrame(e, 32);
      long long t0 = now_ns(), t1 = 0;
      jbyteArray a = (*e)->NewByteArray(e, (jsize) n);
      (*e)->SetByteArrayRegion(e, a, 0, (jsize) n, (const jbyte *) b);
      free(b);
      int refused = 0;
      char *why = NULL;
      jbyteArray ir = NULL;
      jobject wm = (*e)->CallStaticObjectMethod(e, parser, parse, a);
      if ((*e)->ExceptionCheck(e)) why = jexc(e, unsi, &refused);
      else {
        t1 = now_ns();
        jobject mi = (*e)->NewObject(e, modi, ictor, wm);
        if (!(*e)->ExceptionCheck(e)) ir = (jbyteArray) (*e)->CallObjectMethod(e, mi, iemit);
        if ((*e)->ExceptionCheck(e)) why = jexc(e, unsi, &refused);
      }
      long long t2 = now_ns();
      if (why) printf("%s %s\n", refused ? "refused" : "failed", why);
      else {
        jsize L = (*e)->GetArrayLength(e, ir);
        jbyte *p = (*e)->GetByteArrayElements(e, ir, NULL);
        printf("ok %lld %lld %ld\n", (t1 - t0) / 1000, (t2 - t1) / 1000, (long) L);
        fwrite(p, 1, (size_t) L, stdout);
        (*e)->ReleaseByteArrayElements(e, ir, p, JNI_ABORT);
      }
      (*e)->PopLocalFrame(e, NULL);
      fflush(stdout);
      free(why);
      continue;
    }
    if (sscanf(line, "%4499s %4499s", in, outc) != 2) { printf("failed bad-request\n"); fflush(stdout); continue; }
    size_t n;
    uint8_t *b = read_file(in, &n);
    if (!b) { printf("failed cannot-read %s\n", in); fflush(stdout); continue; }
    (*e)->PushLocalFrame(e, 32);
    long long t0 = now_ns();
    jbyteArray a = (*e)->NewByteArray(e, (jsize) n);
    (*e)->SetByteArrayRegion(e, a, 0, (jsize) n, (const jbyte *) b);
    free(b);
    int refused = 0;
    char *why = NULL;
    long long t1 = 0, t2 = 0, t3 = 0;
    jobject wm = (*e)->CallStaticObjectMethod(e, parser, parse, a);
    if ((*e)->ExceptionCheck(e)) why = jexc(e, uns, &refused);
    else {
      t1 = now_ns();
      jobject mc = (*e)->NewObject(e, modc, ctor, wm);
      if ((*e)->ExceptionCheck(e)) why = jexc(e, uns, &refused);
      else {
        (*e)->SetIntField(e, mc, split, 1);
        (*e)->CallObjectMethod(e, mc, emit);
        if ((*e)->ExceptionCheck(e)) why = jexc(e, uns, &refused);
        else {
          t2 = now_ns();
          jstring ps = (*e)->NewStringUTF(e, outc);
          jobjectArray none = (*e)->NewObjectArray(e, 0, str, NULL);
          jobject p = (*e)->CallStaticObjectMethod(e, paths, get, ps, none);
          if (!(*e)->ExceptionCheck(e)) (*e)->CallLongMethod(e, mc, write, p);
          if ((*e)->ExceptionCheck(e)) why = jexc(e, uns, &refused);
          t3 = now_ns();
        }
      }
    }
    (*e)->PopLocalFrame(e, NULL);
    if (why) printf("%s %s\n", refused ? "refused" : "failed", why);
    else printf("ok %lld %lld %lld\n", (t1 - t0) / 1000, (t2 - t1) / 1000, (t3 - t2) / 1000);
    fflush(stdout);
    free(why);
  }
#undef WARM_ONE
  (*vm)->DestroyJavaVM(vm);
  A->rc = 0;
  return NULL;
}
static int emitd_main(const char *cp, const char *jvm) {
  /* the session's JVM options are the session's (proxy settings, diagnostics): ModC is run as vs-aot runs it */
  unsetenv("JAVA_TOOL_OPTIONS");
  unsetenv("_JAVA_OPTIONS");
  unsetenv("JDK_JAVA_OPTIONS");
  /* below the session's priority (nice 10, inherited by the JVM's threads): its warm-up must not slow the session's
   * own first requests; a record's emit runs while the session waits at its read point */
  if (setpriority(PRIO_PROCESS, 0, 10)) {}
  emitd_args A = {cp, jvm, 70};
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, 64u << 20);
  pthread_t t;
  if (pthread_create(&t, &at, emitd_thread, &A)) return 70;
  pthread_join(t, NULL);
  return A.rc;
}

/* ── signatures: a vs_sigcode of up to 20 letters is exact (3 bits each after a leading 1) and decodes back ────── */
static int sig_decode(uint64_t c, char *out, size_t cap) {
  if (!c || (c >> 63)) return 0;
  int top = 63 - __builtin_clzll(c);
  if (top % 3 || (size_t) (top / 3) + 1 > cap) return 0;
  int n = top / 3;
  for (int i = 0; i < n; i++) out[i] = "?ilfdr:?"[(c >> (3 * (n - 1 - i))) & 7];
  out[n] = 0;
  return 1;
}
/* A call of a function whose parameters are all integers (i32, i64) with any result but a float: the words passed as
 * 64-bit integers to a function pointer typed with sixteen of them. Exact on the two hosts vsmod.h supports (x86-64
 * SysV, AArch64 AAPCS64): integer parameters travel in integer registers and then 8-byte stack slots in order, an i32
 * parameter reads the low half of its slot, extra arguments are the caller's to drop, and an i32 result is the low half
 * of the result register. */
typedef uint64_t (*gen16)(vs_inst *, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t,
                          int64_t, int64_t, int64_t, int64_t, int64_t, int64_t, int64_t);
static uint64_t gcall(const vs_ref *r, const int64_t *a) {
  return ((gen16) r->fn)(r->inst, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9], a[10], a[11], a[12],
                         a[13], a[14], a[15]);
}
/* -> the number of parameters of an integer-only signature (results: none, i or l), else -1 */
static int sig_ints(uint64_t code, char *res) {
  char s[32];
  if (!sig_decode(code, s, sizeof s)) return -1;
  char *c = strchr(s, ':');
  if (!c) return -1;
  for (char *p = s; p < c; p++) if (*p != 'i' && *p != 'l') return -1;
  if (strlen(c + 1) > 1 || (c[1] && c[1] != 'i' && c[1] != 'l')) return -1;
  *res = c[1];
  return (int) (c - s);
}

/* ── the image ─────────────────────────────────────────────────────────────────────────────────────────────── */
static module *img_mod;
static vs_inst *img_I;
static vs_memory *img_mem;                /* THE SESSION's memory: the image's own (today's builder defines it) */
static char host_dir[4096];               /* the first preopen: where the image writes m<k>.wasm */
typedef struct { char key[32]; int fi; } leg_t;
static leg_t legs[512];
static int nlegs;
typedef struct { char *key; int fi; } fnrow_t;
static fnrow_t *fnrows;
static int nfnrows;
/* the image's sealed symbol table (ABI §3; vs-embed.c read_symtab, the same reading): leg rows (kind 5) and the
 * defined-function rows (kind 3) of members the cut exports only by index */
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
  for (uint32_t i = 0; i < nrows; i++) {
    const uint8_t *r = img + roff + 24 * i;
    if ((size_t) (r - d) + 24 > n) continue;
    uint32_t ko;
    uint16_t kl;
    int32_t fi;
    memcpy(&ko, r, 4);
    memcpy(&kl, r + 4, 2);
    memcpy(&fi, r + 8, 4);
    if (r[6] == 3) {
      if (fi >= 0) {
        fnrows = realloc(fnrows, sizeof *fnrows * (nfnrows + 1));
        fnrows[nfnrows].key = strndup((const char *) img + poff + ko, kl);
        fnrows[nfnrows++].fi = fi;
      }
      continue;
    }
    if (r[6] != 5 || fi < 0 || kl >= sizeof legs[0].key || nlegs == 512) continue;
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
/* an export of the image: the exact name, else the defined-function row keyed by it → its export f<index> */
static const vsmod_export *img_find(const char *name) {
  const vsmod_export *x = export_find(img_mod, name);
  if (x) return x;
  for (int i = 0; i < nfnrows; i++)
    if (!strcmp(fnrows[i].key, name)) {
      char f[24];
      snprintf(f, sizeof f, "f%d", fnrows[i].fi);
      return export_find(img_mod, f);
    }
  return NULL;
}
static const vs_ref *img_func(const char *name) {
  const vsmod_export *x = img_find(name);
  return x && x->kind == VSMOD_FUNC ? func_ref(img_mod, img_I, x->index) : NULL;
}
static int32_t slot_i32(const uint64_t *p) { int32_t v; memcpy(&v, p, 4); return v; }
static void slot_set_i32(uint64_t *p, int32_t v) { memcpy(p, &v, 4); }
static uint64_t *global_slot(const module *m, vs_inst *I, uint32_t g) {
  return g < m->d->nglobals_imported ? I->gimp[g] : I->globals + (g - m->d->nglobals_imported);
}

/* ── instances: vs-load's instantiate_with, each import bound by a binder (the image's WASI, a record's ABI §3) ── */
#define inst_new instantiate_with

/* ── protected calls: every entry into guest code at the read point or on a worker runs under its own exit frame
 * (a trap: vs_trap, the fault handler, proc_exit) and a base handler (an exception nothing caught), restoring the
 * thread's handler chain after either — a trap or a throw is a row, never the end of the session ── */
static int32_t last_exn_word;
static char *exn_text(vs_exn *x) {
  /* the word a VS throw carries (the image's tag t0, one i32); when its bytes read as a string leaf (length @16, bytes
   * @24, printable), its text — vs-embed's with_exn diagnostic, the same reading */
  char tx[420] = "", *o = NULL;
  if (x && x->n > 0) {
    uint32_t w = (uint32_t) x->v[0], len;
    const uint8_t *mem = img_mem ? img_mem->base : NULL;
    size_t msz = img_mem ? img_mem->size : 0;
    if (mem && w > 65535 && (size_t) w + 24 <= msz) {
      memcpy(&len, mem + w + 16, 4);
      int ok = len > 0 && len <= 400 && (size_t) w + 24 + len <= msz;
      for (uint32_t i = 0; ok && i < len; i++) ok = mem[w + 24 + i] >= 32 && mem[w + 24 + i] < 127;
      if (ok) { memcpy(tx, " text=", 6); memcpy(tx + 6, mem + w + 24, len); tx[6 + len] = 0; }
    }
    last_exn_word = (int32_t) w;
    if (asprintf(&o, "thrown Wasm exception word=%d%s", (int32_t) w, tx) < 0) o = NULL;
  }
  return o ? o : strdup("thrown Wasm exception");
}
/* the trap's text as a wasmtime trap names it (its message's last line), so rows read the same on both engines */
static char *trap_text(const char *t) {
  static const char *const MAP[][2] = {
    {"unreachable", "wasm trap: wasm `unreachable` instruction executed"},
    {"undefined element", "wasm trap: undefined element: out of bounds table access"},
    {"out of bounds table access", "wasm trap: undefined element: out of bounds table access"},
    {"unaligned atomic", "wasm trap: unaligned atomic"},
  };
  if (!strncmp(t, "LEG!", 4)) return strdup(t);
  for (size_t i = 0; i < sizeof MAP / sizeof *MAP; i++) if (!strcmp(t, MAP[i][0])) return strdup(MAP[i][1]);
  char *o;
  if (asprintf(&o, "wasm trap: %s", t) < 0) o = strdup(t);
  return o;
}
static int pcall(thr_t *th, const vs_ref *r, const int64_t *a, uint64_t *out, char **why) {
  vs_thread *T = &th->vt;
  ehost *h = &th->host;
  vs_handler *volatile hsave = T->handlers;
  jmp_buf esave;
  memcpy(esave, h->t.exit_frame, sizeof esave);
  int was_armed = h->armed;
  vs_handler base;
  base.prev = hsave;
  volatile int ok = 1;
  h->trapped = 0;
  if (setjmp(h->t.exit_frame)) {
    ok = 0;
    if (h->trapped) *why = trap_text(h->trap);
    else if (asprintf(why, "Exited with i32 exit status %d", h->t.exit_code) < 0) *why = strdup("exit");
  } else if (setjmp(base.jb)) {
    ok = 0;
    *why = exn_text(T->exn);
  } else {
    T->handlers = &base;
    h->armed = 1;
    uint64_t v = gcall(r, a);
    if (out) *out = v;
  }
  h->armed = was_armed;
  T->handlers = hsave;
  memcpy(h->t.exit_frame, esave, sizeof esave);
  return ok;
}
/* ── THE IMAGE LOADER'S ROWS (program_runtime.vs, appended for image-runner unit 1 and blocker 4; ABI §3 "a leaf global"
 * and §4.5). The host moves bytes and calls; every decision is the image's. Each answers 1 done, 0 the image carries no
 * such rows (an image linked before them: the caller goes on as it did without), -1 a call failed (*why). ── */
/* text interned by the image: ThreadUnsafeLoadScratch(n) -> a block of this thread's, the text written whole, then
 * vs.load.intern(block, n) -> the leaf (the block freed by the image) */
/* a NUL of a text (a qualified symbol's, before its namespace's length) stands in a module's C as the bytes C0 80, which no UTF-8
 * text holds: a C string ends at a NUL (ModC.java cstr, ModI.java str). -> the text itself (the caller frees), or NULL: it has none */
static char *text_plain(const char *text, size_t *len) {
  if (!memmem(text, *len, "\xc0\x80", 2)) return NULL;
  char *p = malloc(*len);
  size_t o = 0;
  for (size_t i = 0; i < *len; i++) if (i + 1 < *len && !memcmp(text + i, "\xc0\x80", 2)) { p[o++] = 0; i++; } else p[o++] = text[i];
  *len = o;
  return p;
}
static int load_leaf(thr_t *th, const char *text, size_t len, int32_t *leaf, char **why) {
  const vs_ref *scr = img_func("ThreadUnsafeLoadScratch"), *intern = img_func("vs.load.intern");
  if (!scr || !intern) return 0;
  char *plain = text_plain(text, &len);
  if (plain) text = plain;
  int64_t a[MAXARG] = {(int64_t) len};
  uint64_t v = 0;
  if (!pcall(th, scr, a, &v, why)) return -1;
  uint32_t at = (uint32_t) v;
  if (at < 65536 || (uint64_t) at + len > img_mem->size) {
    if (asprintf(why, "ThreadUnsafeLoadScratch(%zu) answered %u: out of bounds", len, at) < 0) *why = strdup("scratch out of bounds");
    return -1;
  }
  memcpy(img_mem->base + at, text, len);
  free(plain);
  int64_t b[MAXARG] = {(int64_t) at, (int64_t) len};
  if (!pcall(th, intern, b, &v, why)) return -1;
  *leaf = (int32_t) v;
  return 1;
}
/* THE NAMING and THE ARMS of a loaded fn record, before its load (blocker 4, fixes 1 and 2): record k (raw, the k its
 * vr-row-record will carry) is the fn definition `name` (its text interned as a leaf), with the arm count `arm` the
 * record names (arity + 64, | 65536 a rest def) — what THE SESSION's $rec_add and $rowarity do when they compile it, so
 * the load's vr-row-record(k, R) publishes the new body through the name's Var */
static int load_name(thr_t *th, int k, const char *name, int32_t arm, char **why) {
  const vs_ref *rn = img_func("vs.load.rowname"), *ra = img_func("vs.load.rowarity");
  if (!rn || !ra) return 0;
  int32_t leaf = 0;
  int got = load_leaf(th, name, strlen(name), &leaf, why);
  if (got <= 0) return got;
  int64_t a[MAXARG] = {k, leaf};
  if (!pcall(th, rn, a, NULL, why)) return -1;
  int64_t b[MAXARG] = {k, arm};
  if (!pcall(th, ra, b, NULL, why)) return -1;
  return 1;
}
/* a guest fault: inside a memory's window it is Wasm's out-of-bounds trap, else the guest stack overflowing onto its
 * guard (or a native fault) — on a thread with a live exit frame, a trap of that thread; elsewhere the end, named */
static void on_fault(int sig, siginfo_t *si, void *uc) {
  (void) sig;
  (void) uc;
  thr_t *th = cur_thr;
  const uint8_t *a = (const uint8_t *) si->si_addr;
  int oob = 0;
  for (int k = 0; k < NWIN; k++) if (a >= WIN[k].lo && a < WIN[k].hi) oob = 1;
  if (th && th->host.armed) {
    snprintf(th->host.trap, sizeof th->host.trap, "%s", oob ? "out of bounds memory access" : "call stack exhausted");
    th->host.trapped = 1;
    th->host.t.exit_code = 134;
#ifndef _WIN32
    th->host.nbt = backtrace(th->host.bt, 64);
#endif
    longjmp(th->host.t.exit_frame, 1);
  }
  static const char m1[] = "vs-embed-native: fault outside guest code\n";
  if (write(2, m1, sizeof m1 - 1)) {}
  _exit(134);
}
static void thread_enter(thr_t *th) {
  cur_thr = th;
  th->vt.host = &th->host;
  stack_t ss = {.ss_sp = malloc(1 << 16), .ss_size = 1 << 16, .ss_flags = 0};
  sigaltstack(&ss, 0);
}

/* ── the loaded records (ABI §2): built once, instantiated once per thread ──────────────────────────────────────── */
typedef struct {
  int k;                       /* the image's module index: m<k>.wasm (or a kernel record's k) */
  module *mod;
  int nparams;                 /* its $entry's parameter count; 0 = run at load */
  long long compile_ns;        /* emit + cc + dlopen (a cache hit: dlopen only; the interpreter tier: the IR's emit + read)
                                * — the L row's compile column */
  build_t bt;
  long long dl_ns;
  int row, recorded, kernel, kind;
  /* the interpreter tier (VS_RECORD_TIER, default interp): a record whose native object is not in the cache runs from
   * its IR, each thread on its own module (im0 the first instance's); its bytes stay for the background build */
  int interp, im0_used;
  imod *im0;
  uint8_t *ir, *wasm;
  size_t irn, wasmn;
  uint64_t *open;              /* the leaf addresses its module had as constants (vs-lift.h), its imports k.<n>; never written again */
  int nopen;
  int later;                   /* placed, its native code not made yet (BUILT AT THE FIRST CALL); its bytes are wasm/wasmn */
} rec_t;
static rec_t recs[MAXREC];
static int nrecs;
static pthread_mutex_t rec_mu = PTHREAD_MUTEX_INITIALIZER;

static int entry_params(const module *m) {
  const vsmod_export *x = export_find(m, "$entry");
  if (!x || x->kind != VSMOD_FUNC) return -1;
  char s[32];
  if (!sig_decode(m->d->fsigs[x->index], s, sizeof s)) return -1;
  return (int) (strchr(s, ':') - s);
}
static void build_note(int k, size_t n, const rec_t *r) {
  fprintf(stderr, "vs-embed-native: record %d %zu B %.12s %s emit %lld us cc %lld us dlopen %lld us\n", k, n, r->bt.sha,
          r->bt.hit ? "cache-hit" : "built", r->bt.emit_ns / 1000, r->bt.cc_ns / 1000, r->dl_ns / 1000);
}
/* the parameter count a load reads: a session record's $entry's (-1: none); a kernel record's one function export's */
static int rec_params(const module *m, int kernel, int *np, char **why) {
  *np = -1;
  if (!kernel) { *np = entry_params(m); return 1; }
  int nf = 0;
  for (uint32_t i = 0; i < m->d->nexports; i++)
    if (m->d->exports[i].kind == VSMOD_FUNC) {
      char s[32];
      nf++;
      *np = sig_decode(m->d->fsigs[m->d->exports[i].index], s, sizeof s) ? (int) (strchr(s, ':') - s) : -1;
    }
  if (nf != 1) { *why = strdup("not-one-function-export"); return 0; }
  return 1;
}

/* ── the interpreter tier for records (VS_RECORD_TIER=interp, the default; =native compiles every new record at its
 * load, as before). A record whose native object is in the cache loads it (dlopen, microseconds). One that is not —
 * a record THE SESSION just emitted — runs from its IR at once: ModI's translation by the resident emitter (the
 * same JVM as the C emitter's), read by vs-interp.c's reader, instantiated over this embedder's ABI §3 binder. Its
 * calls and loop back-edges are counted (vs-interp's promotion, VS_PROMOTE, default 1000 as `vs`'s run engine): a
 * function that crosses the threshold starts the record's native build in the background — this embedder's own build,
 * the resident emitter + cc into vs-aot's cache — and is swapped to native code when the object is loaded, one word per
 * ref (its frefs entry, which the table row holds), never a restart. A record not interpretable (a signature with no
 * adapter, a function ModI refuses) is built at its load, named on stderr. ── */
static int rec_tier_interp = 1;
static uint32_t rec_promote = 1000;
static pthread_mutex_t bg_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t bg_cv = PTHREAD_COND_INITIALIZER;   /* a background build ended (the session's end waits) */
/* imod.native: a hot record's native object, built in the background (on vs-interp's builder thread) */
static int rec_native(imod *M, char *so, size_t cap) {
  rec_t *r = M->native_arg;
  bjob_t j;
  long long t0 = now_ns();
  rb_begin(r->wasm, r->wasmn, &j);
  char *w = rb_end(&j);
  if (w) fprintf(stderr, "vs-embed-native: record %d: its background build failed (%s); it stays interpreted\n", r->k, w);
  else {
    snprintf(so, cap, "%s", j.so);
    fprintf(stderr, "vs-embed-native: record %d promoted: native object %s in %lld us (emit %lld us cc %lld us)\n", r->k,
            j.bt.hit ? "found" : "built", (now_ns() - t0) / 1000, j.bt.emit_ns / 1000, j.bt.cc_ns / 1000);
  }
  int ok = !w;
  free(w);
  pthread_mutex_lock(&bg_mu);
  pthread_cond_broadcast(&bg_cv);
  pthread_mutex_unlock(&bg_mu);
  return ok;
}
/* the record's IR read again: the module a thread instantiates (the first instance takes im0) */
static imod *rec_imod(int ri, char **why) {
  rec_t *r = &recs[ri];
  pthread_mutex_lock(&rec_mu);
  int fresh = !r->im0_used;
  r->im0_used = 1;
  pthread_mutex_unlock(&rec_mu);
  if (fresh) return r->im0;
  imod *M = ir_parse(r->ir, r->irn, r->im0->path);
  if (!M) { *why = strdup(ir_error); return NULL; }
  M->threshold = rec_promote;
  M->native = rec_native;
  M->native_arg = r;
  return M;
}
/* -> the record's slot, -1 refused (why), -2 not interpretable: the caller builds it natively */
/* THE IR CACHE: a record's IR beside its native object's place, <cache>/<key>/ir (the key is the toolchain's id and
 * the module's sha, rb_key's), so a record is translated by the resident emitter once per box, not once per session.
 * MEASURED before (CP30/CP31): a session installing eve's stream on this tier loaded 4-5 records a second, each one
 * an `ir` request to the emitter's JVM; the stream's records are the same every compile. Written whole and renamed in. */
static uint8_t *ir_cache_read(const char *key, size_t *n) {
  char p[4500];
  snprintf(p, sizeof p, "%s/%s/ir", cache_dir, key);
  FILE *f = fopen(p, "rb");
  if (!f) return NULL;
  uint8_t *b = NULL;
  if (!fseek(f, 0, SEEK_END)) {
    long len = ftell(f);
    if (len > 0 && !fseek(f, 0, SEEK_SET) && (b = malloc((size_t) len)) && fread(b, 1, (size_t) len, f) != (size_t) len) {
      free(b);
      b = NULL;
    }
    if (b) *n = (size_t) len;
  }
  fclose(f);
  return b;
}
static void ir_cache_write(const char *key, const uint8_t *b, size_t n) {
  char d[4500], t[4600], p[4600];
  snprintf(d, sizeof d, "%s/%s", cache_dir, key);
  mkdir(cache_dir, 0777);
  mkdir(d, 0777);
  pthread_mutex_lock(&emit_mu);
  snprintf(t, sizeof t, "%s/ir.tmp.%d.%ld", d, (int) getpid(), ++build_seq);
  pthread_mutex_unlock(&emit_mu);
  snprintf(p, sizeof p, "%s/ir", d);
  FILE *f = fopen(t, "wb");
  if (!f) return;
  int ok = fwrite(b, 1, n, f) == n;
  if (fclose(f) || !ok || rename(t, p)) unlink(t);
}
static int rec_add_interp(int k, const char *path, const uint8_t *b, size_t n, int kernel, const build_t *key,
                          long long t0, char **why, const char *ckey) {
  size_t irn = 0;
  long long ens = 0;
  char *w = NULL;
  uint8_t *ir = ir_cache_read(ckey, &irn);
  if (!ir) {
    ir = ir_emit(path, &irn, &ens, &w);
    if (ir) ir_cache_write(ckey, ir, irn);
  }
  if (!ir) {
    fprintf(stderr, "vs-embed-native: record %d: no IR (%s); built natively\n", k, w);
    free(w);
    return -2;
  }
  long long t1 = now_ns();
  char *nm = NULL;
  if (asprintf(&nm, "record %d", k) < 0) nm = strdup("record");
  imod *M = ir_parse(ir, irn, nm);
  const char *uw = NULL;
  int64_t uf = M ? ir_uninterpretable(M, &uw) : -1;
  if (!M || uf >= 0) {
    if (!M) fprintf(stderr, "vs-embed-native: record %d: its IR is unreadable (%s); built natively\n", k, ir_error);
    else fprintf(stderr, "vs-embed-native: record %d: function %lld is not interpretable (%s); built natively\n", k,
                 (long long) uf, uw);
    free(ir);
    return -2;
  }
  module *m = ir_module(M, NULL);
  long long t2 = now_ns();
  int np;
  if (!rec_params(m, kernel, &np, why)) return -1;
  M->threshold = rec_promote;
  M->native = rec_native;
  uint8_t *wb = malloc(n ? n : 1);
  memcpy(wb, b, n);
  pthread_mutex_lock(&rec_mu);
  if (nrecs == MAXREC) { pthread_mutex_unlock(&rec_mu); *why = strdup("too-many-records"); return -1; }
  int i = nrecs++;
  build_t bt = *key;
  bt.emit_ns = ens;
  recs[i] = (rec_t) {k, m, np, t2 - t0, bt, t2 - t1, -1, 0, kernel, -1, 1, 0, M, ir, wb, irn, n};
  M->native_arg = &recs[i];
  pthread_mutex_unlock(&rec_mu);
  fprintf(stderr, "vs-embed-native: record %d %zu B %.12s interp ir %lld us read %lld us (%zu B IR)\n", k, n, bt.sha,
          ens / 1000, (t2 - t1) / 1000, irn);
  return i;
}
static int rec_add_at(int at, int k, const char *path, const uint8_t *b, size_t n, int kernel, char **why);
static int rec_add(int k, const char *path, const uint8_t *b, size_t n, int kernel, char **why) {
  return rec_add_at(-1, k, path, b, n, kernel, why);
}
/* at: the slot of a record placed without its native code, which gets it now; -1 a new one */
static int rec_add_at(int at, int k, const char *path, const uint8_t *b, size_t n, int kernel, char **why) {
  char so[4500];
  build_t bt;
  long long t0 = now_ns();
  int32_t *vals = NULL;
  int nv = 0;
  size_t ln = 0;
  uint8_t *lb = kernel ? NULL : vs_lift(b, n, &ln, &vals, &nv);
  if (!lb) { nv = 0; ln = n; }
  const uint8_t *cb = lb ? lb : b;   /* what is built, and looked for */
  if (rec_tier_interp) {
    bjob_t j;
    char key[65];
    rb_key(cb, ln, &j, key);
    if (!j.bt.hit) {
      if (lb) rb_key(b, n, &j, key);   /* its IR is the file's own: the constants stand in it */
      int i = rec_add_interp(k, path, b, n, kernel, &j.bt, t0, why, key);
      if (i != -2) { free(lb); free(vals); return i; }
    }
  }
  char *w = rec_build(cb, ln, so, sizeof so, &bt);
  free(lb);
  uint64_t *open = nv ? zalloc((size_t) nv, sizeof *open) : NULL;
  for (int i = 0; i < nv; i++) slot_set_i32(&open[i], vals[i]);
  free(vals);
  if (w) { *why = w; return -1; }
  long long t1 = now_ns();
  module *m = bt.lib ? module_of(layer_path, layer_so, bt.lib) : module_open(strdup(so));
  long long t2 = now_ns();
  if (!m) { *why = strdup("dlopen"); return -1; }
  int np;
  if (!rec_params(m, kernel, &np, why)) return -1;
  pthread_mutex_lock(&rec_mu);
  if (at < 0 && nrecs == MAXREC) { pthread_mutex_unlock(&rec_mu); *why = strdup("too-many-records"); return -1; }
  int i = at < 0 ? nrecs++ : at;
  if (at < 0) recs[i] = (rec_t) {k, m, np, t2 - t0, bt, t2 - t1, -1, 0, kernel, -1};
  else { recs[i].compile_ns = t2 - t0; recs[i].bt = bt; recs[i].dl_ns = t2 - t1; recs[i].mod = m; }
  recs[i].open = open;
  recs[i].nopen = nv;
  pthread_mutex_unlock(&rec_mu);
  build_note(k, n, &recs[i]);
  return i;
}
/* ── A DEFINITION'S NATIVE CODE IS BUILT AT ITS FIRST CALL. A compile runs the program's macros, what they call and its
 * top-level statements; the other definitions it only stores. Each was built when it was placed all the same. MEASURED
 * before (2026-12-27, an engine pack's first `vs run`, usermanager's libraries, 4 cores): 1,373 modules built in the
 * session, which was at instaparse after 2,015 s.
 * So a definition whose native code is not there yet is placed without it: its row is allocated and entered as any other's, and
 * holds stubs with its signatures. The first call through one builds and instantiates the module on the calling thread, sets the
 * row to the module's own functions, and calls the one it was for; a copy of the stub's ref taken before goes on forwarding.
 * It is for a module whose placing does nothing but that (rec_plain): no start, no data, no element, no global of its own or
 * imported, so when it is instantiated nobody can tell. A build that fails at the call is a trap that names the record: the
 * same end a failed load had. ── */
/* a session record of the one shape the image writes for a function: its exports $entry and invoke.d0-d3, all i32 -> i32,
 * d<j> of j + 2; -> $entry's parameter count, or -1 */
static int rec_plain(const uint8_t *b, size_t n) {
  lift_in r = {b + 8, b + n, 0};
  int types[256], funcs[1024], nt = 0, nf = 0, entry = -1, ds = 0;
  if (n < 8 || memcmp(b, "\0asm\1\0\0\0", 8)) return -1;
  while (r.p < r.e && !r.bad) {
    int id = *r.p++;
    uint64_t len = li_leb(&r);
    if (r.bad || len > (uint64_t) (r.e - r.p)) return -1;
    lift_in s = {r.p, r.p + len, 0};
    r.p += len;
    if (id == 10 || id == 0) continue;
    uint64_t c = li_leb(&s);
    if (id == 1) {
      for (; c-- && !s.bad; nt++) {   /* the i32 count of (i32 …) -> i32, else -1 */
        if (nt == 256 || s.p >= s.e || *s.p++ != 0x60) return -1;
        uint64_t k = li_leb(&s);
        types[nt] = (int) k;
        while (k-- && !s.bad) if (li_leb(&s) != 0x7f) types[nt] = -1;
        k = li_leb(&s);
        if (k != 1) types[nt] = -1;
        while (k-- && !s.bad) if (li_leb(&s) != 0x7f) types[nt] = -1;
      }
    } else if (id == 2) {
      for (; c-- && !s.bad;) {
        li_skip(&s, li_leb(&s));
        li_skip(&s, li_leb(&s));
        int kd = !s.bad && s.p < s.e ? *s.p++ : 9;
        uint64_t f = li_leb(&s);
        if (kd == 0) { if (nf == 1024 || f >= (uint64_t) nt) return -1; funcs[nf++] = types[f]; }
        else if (kd == 2) { li_leb(&s); if (f & 1) li_leb(&s); }
        else return -1;
      }
    } else if (id == 3) {
      for (; c-- && !s.bad;) { uint64_t f = li_leb(&s); if (nf == 1024 || f >= (uint64_t) nt) return -1; funcs[nf++] = types[f]; }
    } else if (id == 7) {
      for (; c-- && !s.bad;) {
        uint64_t l = li_leb(&s);
        const char *nm = (const char *) s.p;
        li_skip(&s, l);
        int kd = !s.bad && s.p < s.e ? *s.p++ : 9;
        uint64_t f = li_leb(&s);
        if (s.bad || kd != 0 || f >= (uint64_t) nf) return -1;
        if (l == 6 && !memcmp(nm, "$entry", 6)) entry = funcs[f];
        else if (l == 9 && !memcmp(nm, "invoke.d", 8) && nm[8] >= '0' && nm[8] <= '3' && funcs[f] == nm[8] - '0' + 2) ds |= 1 << (nm[8] - '0');
        else return -1;
      }
    } else return -1;
    if (s.bad) return -1;
  }
  return r.bad || ds != 15 ? -1 : entry;
}
/* is its native code there already, in the pack or the cache? */
static int rec_there(const uint8_t *b, size_t n) {
  bjob_t j;
  char key[65];
  int32_t *vals;
  int nv;
  size_t ln;
  uint8_t *lb = vs_lift(b, n, &ln, &vals, &nv);
  rb_key(lb ? lb : b, lb ? ln : n, &j, key);
  free(lb);
  free(vals);
  return j.bt.hit;
}
static int n_later, n_first_call;
static int rec_later(int k, const uint8_t *b, size_t n, int np, char **why) {
  uint8_t *wb = malloc(n);
  memcpy(wb, b, n);
  pthread_mutex_lock(&rec_mu);
  if (nrecs == MAXREC) { pthread_mutex_unlock(&rec_mu); free(wb); *why = strdup("too-many-records"); return -1; }
  int i = nrecs++;
  recs[i] = (rec_t) {.k = k, .nparams = np, .row = -1, .kind = -1, .wasm = wb, .wasmn = n, .later = 1};
  n_later++;
  pthread_mutex_unlock(&rec_mu);
  return i;
}
/* record k from the bytes the image wrote (moved, never read for meaning); fn: its request says it is a function, which a load
 * does not run; -> its slot or -1 */
static int rec_compile(int k, int fn, char **why) {
  pthread_mutex_lock(&rec_mu);
  for (int i = 0; i < nrecs; i++) if (recs[i].k == k) { pthread_mutex_unlock(&rec_mu); return i; }
  pthread_mutex_unlock(&rec_mu);
  char path[4200];
  snprintf(path, sizeof path, "%s/m%d.wasm", host_dir, k);
  size_t n = 0;
  uint8_t *b = read_file(path, &n);
  if (!b) { *why = strdup("no-module-file"); return -1; }
  int np = fn && !rec_tier_interp ? rec_plain(b, n) : -1;
  int i = np >= 0 && !rec_there(b, n) ? rec_later(k, b, n, np, why) : rec_add(k, path, b, n, 0, why);
  free(b);
  return i;
}
/* a request's records built ahead of their loads: emitted one after another (one emitter), compiled side by side;
 * the loads that follow find them in the cache, in the request's order, and report each build's own costs. On the
 * interpreter tier nothing is built ahead: a new record runs from its IR, its build waits for it to get hot. */
static void prebuild(const int *ks, int cnt) {
  static bjob_t jobs[256];
  int nj = 0;
  nprebuilt = 0;
  if (rec_tier_interp) return;
  for (int i = 0; i < cnt && nj < 256; i++) {
    int have = 0;
    pthread_mutex_lock(&rec_mu);
    for (int r = 0; r < nrecs && !have; r++) have = recs[r].k == ks[i];
    pthread_mutex_unlock(&rec_mu);
    if (have) continue;
    char path[4200];
    snprintf(path, sizeof path, "%s/m%d.wasm", host_dir, ks[i]);
    size_t n = 0;
    uint8_t *b = read_file(path, &n);
    if (!b) continue;                          /* the load names it */
    int32_t *vals;
    int nv;
    size_t ln;
    uint8_t *lb = vs_lift(b, n, &ln, &vals, &nv);
    rb_begin(lb ? lb : b, lb ? ln : n, &jobs[nj]);
    free(lb);
    free(vals);
    free(b);
    if (!jobs[nj].bt.hit) nj++;
  }
  for (int i = 0; i < nj; i++) {
    char *w = rb_end(&jobs[i]);
    if (w) { free(w); continue; }              /* its load builds again and names the failure */
    snprintf(prebuilt[nprebuilt].sha, sizeof prebuilt[nprebuilt].sha, "%s", jobs[i].bt.sha);
    prebuilt[nprebuilt++].bt = jobs[i].bt;
  }
}
/* THE KERNEL RECORD (U4.4b item 4; vs-embed.c kern_compile): the one-defn module at <file> as record k, held */
static int kern_compile(const char *file, int k, char **why) {
  pthread_mutex_lock(&rec_mu);
  for (int i = 0; i < nrecs; i++) if (recs[i].k == k) { pthread_mutex_unlock(&rec_mu); *why = strdup("k-in-use"); return -1; }
  pthread_mutex_unlock(&rec_mu);
  char path[8300];
  snprintf(path, sizeof path, "%s/%s", host_dir, file);
  size_t n = 0;
  uint8_t *b = read_file(path, &n);
  if (!b) { *why = strdup("no-module-file"); return -1; }
  int i = rec_add(k, path, b, n, 1, why);
  free(b);
  return i;
}

/* ── a record's imports (ABI §3), in order: env.memory; the image's export (c.<name>: the field; else the whole
 * name); a kernel record's names (g:/t:/the field); the leg row → f<index>; a leaf global by intern; a function nothing
 * supplies a named trap stub; anything else refuses the load. A worker has no image instance: only env.memory. ── */
typedef struct { thr_t *th; rec_t *rc; int nstub; } rbind_ctx;
static void stub_fn(vs_inst *I) {
  char m[320];
  snprintf(m, sizeof m, "LEG!%s", (const char *) I->host);
  vs_trap(I, m);
}
static const char *kind_name(int k) {
  return k == VSMOD_FUNC ? "func" : k == VSMOD_GLOBAL ? "global" : k == VSMOD_TABLE ? "table" : k == VSMOD_MEMORY ? "memory" : "tag";
}
static int bind_from_image(vs_inst *I, const vsmod_import *im, uint32_t kidx, const vsmod_export *x, char **why) {
  if (x->kind != im->kind) {
    if (asprintf(why, "incompatible import type for `%s::%s`: expected %s, found %s", im->module, im->name, kind_name(im->kind),
                 kind_name(x->kind)) < 0) *why = strdup("incompatible import type");
    return 0;
  }
  switch (im->kind) {
    case VSMOD_FUNC: {
      const vs_ref *r = func_ref(img_mod, img_I, x->index);
      if (r->sig != vs_sigcode(im->sig)) {
        if (asprintf(why, "incompatible import type for `%s::%s`: function types incompatible", im->module, im->name) < 0)
          *why = strdup("incompatible import type");
        return 0;
      }
      I->fimp[kidx] = *r;
      return 1;
    }
    case VSMOD_GLOBAL:
      if (strcmp(img_mod->d->gsigs[x->index], im->sig) != 0) {   /* ABI 4: type and mutability, as wasmtime checks */
        if (asprintf(why, "incompatible import type for `%s::%s`: global types incompatible", im->module, im->name) < 0)
          *why = strdup("incompatible import type");
        return 0;
      }
      I->gimp[kidx] = global_slot(img_mod, img_I, x->index);
      return 1;
    case VSMOD_TABLE: I->tables[kidx] = img_I->tables[x->index]; return 1;
    case VSMOD_TAG: I->tags[kidx] = img_I->tags[x->index]; return 1;
    case VSMOD_MEMORY: I->memories[kidx] = img_I->memories[x->index]; if (kidx == 0) I->memory = I->memories[0]; return 1;
  }
  return 0;
}
static int rec_bind(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why) {
  (void) m;
  rbind_ctx *c = ctx;
  char full[600];
  snprintf(full, sizeof full, "%s.%s", im->module, im->name);
  if (im->kind == VSMOD_MEMORY && !strcmp(full, "env.memory")) { I->memories[kidx] = img_mem; if (kidx == 0) I->memory = img_mem; return 1; }
  if (im->kind == VSMOD_GLOBAL && c->rc->open && !strcmp(im->module, "k")) {   /* a leaf's address, from the module's own file */
    int at = atoi(im->name);
    if (at < 0 || at >= c->rc->nopen) { *why = strdup("a leaf address its module does not hold"); return 0; }
    I->gimp[kidx] = &c->rc->open[at];
    return 1;
  }
  /* THE LOADER RULE (vs-caps.h; release gate G9): a leaf naming a host-bound name binds only under a grant that holds its
   * capabilities — checked before any binding, so no image export of the same name and no worker thread passes it */
  if (!strcmp(im->module, "l") && vs_caps_refuse(im->name, strlen(im->name), why)) return 0;
  if (c->th->has_image) {
    const char *look = !strcmp(im->module, "c") ? im->name : full;
    const vsmod_export *x = img_find(look);
    if (x) return bind_from_image(I, im, kidx, x, why);
    if (c->rc->kernel) {
      char alt[610];
      const char *pick = NULL;
      if (im->kind == VSMOD_GLOBAL && !strcmp(im->module, "g")) { snprintf(alt, sizeof alt, "g:%s", im->name); pick = alt; }
      else if (im->kind == VSMOD_TAG && !strcmp(im->module, "t")) { snprintf(alt, sizeof alt, "t:%s", im->name); pick = alt; }
      else if (im->kind == VSMOD_TABLE || im->kind == VSMOD_FUNC) pick = im->name;
      if (pick && (x = img_find(pick))) return bind_from_image(I, im, kidx, x, why);
    }
    int fi = leg_index(full);
    char fn[24];
    snprintf(fn, sizeof fn, "f%d", fi);
    if (fi >= 0 && (x = export_find(img_mod, fn))) return bind_from_image(I, im, kidx, x, why);
    /* a leaf global (THE LEAF RELOCATION, ABI §3): its text, the import's field name, interned by the image itself —
     * the image's ThreadUnsafeLoadScratch(n) hands this thread a block of n bytes, the text is written into it whole,
     * and vs.load.intern(block, n) answers the leaf and frees the block (program_runtime.vs, THE IMAGE LOADER'S ROWS) */
    if (im->kind == VSMOD_GLOBAL && !strcmp(im->module, "l")) {
      int32_t leaf;
      int got = load_leaf(c->th, im->name, strlen(im->name), &leaf, why);
      if (got < 0) return 0;
      if (got) {
        uint64_t *slot = zalloc(1, sizeof *slot);
        slot_set_i32(slot, leaf);
        I->gimp[kidx] = slot;
        return 1;
      }
    }
  }
  if (im->kind == VSMOD_FUNC) {
    vs_inst *s = zalloc(1, sizeof *s);
    s->thr = I->thr;
    s->memory = img_mem;
    s->mem = img_mem ? img_mem->base : NULL;
    s->host = strdup(full);
    I->fimp[kidx] = (vs_ref) {vs_sigcode(im->sig), (void *) stub_fn, s};
    c->nstub++;
    return 1;
  }
  if (asprintf(why, "UNRESOLVED!%s", full) < 0) *why = strdup("UNRESOLVED");
  return 0;
}
/* instantiate record ri on thread th and run its init (globals, element and data segments) and start, as wasmtime's
 * instantiation does; -> 1 */
static int rec_instantiate(thr_t *th, int ri, int *nstub, char **why) {
  rbind_ctx c = {th, &recs[ri], 0};
  imod *M = NULL;
  vs_inst *I;
  if (recs[ri].interp) {   /* the interpreter tier: this thread's module, instantiated over the same binder */
    if (!(M = rec_imod(ri, why))) return 0;
    I = ir_instantiate_with(M, &th->vt, NULL, rec_bind, &c, why);
  } else I = inst_new(recs[ri].mod, &th->vt, rec_bind, &c, why);
  *nstub = c.nstub;
  if (!I) return 0;
  const vsmod_desc *d = M ? &M->desc : recs[ri].mod->d;
  if (M || d->init || d->start >= 0) {
    /* the init runs under the same frame as a call: a trap in a segment's bounds is the load's, named */
    jmp_buf esave;
    memcpy(esave, th->host.t.exit_frame, sizeof esave);
    int was = th->host.armed;
    volatile int ok = 1;
    th->host.trapped = 0;
    if (setjmp(th->host.t.exit_frame)) { ok = 0; *why = trap_text(th->host.trapped ? th->host.trap : "init"); }
    else {
      th->host.armed = 1;
      if (M) ir_init(M);
      else if (d->init) d->init(I);
    }
    th->host.armed = was;
    memcpy(th->host.t.exit_frame, esave, sizeof esave);
    if (!ok) return 0;
    if (d->start >= 0) {
      int64_t a[MAXARG] = {0};
      if (!pcall(th, func_ref(recs[ri].mod, I, (uint32_t) d->start), a, NULL, why)) return 0;
    }
  }
  th->inst[ri] = I;
  th->im[ri] = M;
  return 1;
}

/* ── a def's publication (ABI §4) ────────────────────────────────────────────────────────────────────────────── */
static const vsmod_export *tbl_export(thr_t *th) {
  if (!th->has_image) return NULL;
  const vsmod_export *x = img_find("tbl");
  return x && x->kind == VSMOD_TABLE ? x : NULL;
}
/* its row R, once (on the loading thread): the image's vr-row-alloc(base), base = tbl's declared minimum / 4 */
static int row_alloc(thr_t *th, int ri, const vsmod_export *tx) {
  pthread_mutex_lock(&rec_mu);
  if (recs[ri].row < 0) {
    const vs_ref *alloc = img_func("vr-row-alloc");
    if (alloc) {
      int64_t a[MAXARG] = {(int32_t) (img_mod->d->table_min[tx->index] / 4)};
      uint64_t v = 0;
      char *w = NULL;
      if (pcall(th, alloc, a, &v, &w)) recs[ri].row = (int32_t) v;
      free(w);
    }
  }
  int R = recs[ri].row;
  pthread_mutex_unlock(&rec_mu);
  return R;
}
static int tbl_reach(thr_t *th, int id, int ri, vs_table *t, int R) {
  uint64_t need = 4 * (uint64_t) R + 4;
  if (t->size < need && vs_table_grow(img_I, t, (uint32_t) (need - t->size), NULL) < 0) {
    row("X %d %d %d 0 0 0 load grow failed to grow table by `%llu`", id, th->tid, recs[ri].k, (unsigned long long) (need - t->size));
    return 0;
  }
  return 1;
}
/* THE LOADED-RECORD REGISTRY's entry: vr-row-record(k, R) once, on the loading thread (vs-embed.c table_fill) */
static void row_record(thr_t *th, int id, int ri, int R, int quiet_absent) {
  if (recs[ri].recorded) return;
  recs[ri].recorded = 1;
  const vs_ref *rr = img_func("vr-row-record");
  if (!rr) {
    static int said;
    if (!said && !quiet_absent) { said = 1; fprintf(stderr, "vs-embed-native: image exports no vr-row-record — loaded rows unrecorded (producer 8 (a) off)\n"); }
    return;
  }
  int64_t a[MAXARG] = {recs[ri].k, R};
  uint64_t v = 0;
  char *w = NULL;
  if (!pcall(th, rr, a, &v, &w)) { row("X %d %d %d 0 0 0 load row-record %s", id, th->tid, recs[ri].k, w); free(w); }
  else if ((int32_t) v != R) row("X %d %d %d 0 0 0 load row-record %d", id, th->tid, recs[ri].k, (int32_t) v);
}
static int table_fill(thr_t *th, int id, int ri) {
  const vsmod_export *d0 = export_find(recs[ri].mod, "invoke.d0");
  if (!d0 || d0->kind != VSMOD_FUNC) return 0;
  const vsmod_export *tx = tbl_export(th);
  if (!tx) { row("X %d %d %d 0 0 0 load no-tbl", id, th->tid, recs[ri].k); return 0; }
  int R = row_alloc(th, ri, tx);
  if (R < 0) { row("X %d %d %d 0 0 0 load no-row", id, th->tid, recs[ri].k); return 0; }
  vs_table *t = img_I->tables[tx->index];
  if (!tbl_reach(th, id, ri, t, R)) return 0;
  for (int j = 0; j < 4; j++) {
    char nm[16];
    snprintf(nm, sizeof nm, "invoke.d%d", j);
    const vsmod_export *x = export_find(recs[ri].mod, nm);
    if (!x || x->kind != VSMOD_FUNC) continue;
    t->e[4 * (uint64_t) R + j] = func_ref(recs[ri].mod, th->inst[ri], x->index);
  }
  row_record(th, id, ri, R, 0);
  return 1;
}
/* THE KERNEL ROW (vs-embed.c kern_fill): 4R+0 the defn at its own type; 4R+1..3 stay null */
static int kern_fill(thr_t *th, int id, int ri) {
  const vsmod_export *fx = NULL;
  for (uint32_t i = 0; i < recs[ri].mod->d->nexports && !fx; i++)
    if (recs[ri].mod->d->exports[i].kind == VSMOD_FUNC) fx = &recs[ri].mod->d->exports[i];
  if (!fx) { row("X %d %d %d 0 0 0 load no-function-export", id, th->tid, recs[ri].k); return 0; }
  const vsmod_export *tx = tbl_export(th);
  if (!tx) { row("X %d %d %d 0 0 0 load no-tbl", id, th->tid, recs[ri].k); return 0; }
  int R = row_alloc(th, ri, tx);
  if (R < 0) { row("X %d %d %d 0 0 0 load no-row", id, th->tid, recs[ri].k); return 0; }
  vs_table *t = img_I->tables[tx->index];
  if (!tbl_reach(th, id, ri, t, R)) return 0;
  t->e[4 * (uint64_t) R] = func_ref(recs[ri].mod, th->inst[ri], fx->index);
  if (th->tid == 0) row_record(th, id, ri, R, 1);
  return 1;
}
/* the stubs of a record placed without its native code (BUILT AT THE FIRST CALL), one ref for each invoke.d<j> */
typedef struct {
  vs_ref r[4];                 /* what the row holds until the first call: the record's signatures, a stub, own below */
  const vs_ref *own[4];        /* the module's own functions, set once (release), read by every stub (acquire) */
  vs_inst self;                /* the stubs' instance: host is this */
  thr_t *th;
  int ri;
} later_t;
static pthread_mutex_t later_mu = PTHREAD_MUTEX_INITIALIZER;
/* -> NULL, or why not */
static char *later_build(later_t *L) {
  rec_t *r = &recs[L->ri];
  char *why = NULL, path[4200];
  int nstub = 0;
  snprintf(path, sizeof path, "%s/m%d.wasm", host_dir, r->k);
  pthread_mutex_lock(&later_mu);
  int ok = r->mod || rec_add_at(L->ri, r->k, path, r->wasm, r->wasmn, 0, &why) >= 0;
  if (ok && !L->th->inst[L->ri]) ok = rec_instantiate(L->th, L->ri, &nstub, &why);
  if (ok && !L->own[0]) {
    vs_table *t = img_I->tables[tbl_export(L->th)->index];
    for (int j = 3; j >= 0; j--) {
      char nm[16];
      snprintf(nm, sizeof nm, "invoke.d%d", j);
      const vs_ref *f = func_ref(r->mod, L->th->inst[L->ri], export_find(r->mod, nm)->index);
      const vs_ref **e = &t->e[4 * (uint64_t) r->row + j];
      if (*e == &L->r[j]) __atomic_store_n(e, f, __ATOMIC_RELEASE);
      __atomic_store_n(&L->own[j], f, __ATOMIC_RELEASE);
    }
    r->later = 0;
    n_first_call++;
  }
  pthread_mutex_unlock(&later_mu);
  return ok ? NULL : why ? why : strdup("?");
}
static const vs_ref *later_own(vs_inst *I, int j) {
  later_t *L = I->host;
  const vs_ref *f = __atomic_load_n(&L->own[j], __ATOMIC_ACQUIRE);
  if (!f) {
    int was = L->th->host.armed;   /* the build is the embedder's own code: a fault in it is no guest trap (img_fd_read) */
    L->th->host.armed = 0;
    char *why = later_build(L);
    L->th->host.armed = was;
    if (why) {
      char m[400];
      snprintf(m, sizeof m, "record %d: its native code could not be made at its first call: %s", recs[L->ri].k, why);
      fprintf(stderr, "vs-embed-native: %s\n", m);
      free(why);
      vs_trap(I, m);
    }
    f = L->own[j];
  }
  return f;
}
static int32_t later_d0(vs_inst *I, int32_t a, int32_t b) {
  const vs_ref *f = later_own(I, 0);
  return ((int32_t (*)(vs_inst *, int32_t, int32_t)) f->fn)(f->inst, a, b);
}
static int32_t later_d1(vs_inst *I, int32_t a, int32_t b, int32_t c) {
  const vs_ref *f = later_own(I, 1);
  return ((int32_t (*)(vs_inst *, int32_t, int32_t, int32_t)) f->fn)(f->inst, a, b, c);
}
static int32_t later_d2(vs_inst *I, int32_t a, int32_t b, int32_t c, int32_t d) {
  const vs_ref *f = later_own(I, 2);
  return ((int32_t (*)(vs_inst *, int32_t, int32_t, int32_t, int32_t)) f->fn)(f->inst, a, b, c, d);
}
static int32_t later_d3(vs_inst *I, int32_t a, int32_t b, int32_t c, int32_t d, int32_t e) {
  const vs_ref *f = later_own(I, 3);
  return ((int32_t (*)(vs_inst *, int32_t, int32_t, int32_t, int32_t, int32_t)) f->fn)(f->inst, a, b, c, d, e);
}
static later_t *laters[MAXREC];
/* the row of a record placed without its native code; -> 1 as table_fill */
static int later_fill(thr_t *th, int id, int ri) {
  static void *const stubs[4] = {(void *) later_d0, (void *) later_d1, (void *) later_d2, (void *) later_d3};
  static const char *const sigs[4] = {"ii:i", "iii:i", "iiii:i", "iiiii:i"};
  const vsmod_export *tx = tbl_export(th);
  if (!tx) { row("X %d %d %d 0 0 0 load no-tbl", id, th->tid, recs[ri].k); return 0; }
  int R = row_alloc(th, ri, tx);
  if (R < 0) { row("X %d %d %d 0 0 0 load no-row", id, th->tid, recs[ri].k); return 0; }
  vs_table *t = img_I->tables[tx->index];
  if (!tbl_reach(th, id, ri, t, R)) return 0;
  later_t *L = zalloc(1, sizeof *L);
  L->th = th;
  L->ri = ri;
  L->self.thr = &th->vt;
  L->self.memory = img_mem;
  L->self.mem = img_mem->base;
  L->self.host = L;
  for (int j = 0; j < 4; j++) {
    L->r[j] = (vs_ref) {vs_sigcode(sigs[j]), stubs[j], &L->self};
    t->e[4 * (uint64_t) R + j] = &L->r[j];
  }
  laters[ri] = L;
  row_record(th, id, ri, R, 0);
  return 1;
}
static int32_t last_form_value;
static int last_form_ran;
/* a load on one thread (vs-embed.c load_on): instantiate, fill the row, run a form record once on the loading thread */
static void load_on(thr_t *th, int id, int ri) {
  if (th->have[ri]) return;
  int nstub = 0;
  char *why = NULL;
  long long t0 = now_ns();
  int later = recs[ri].later && th->tid == 0;
  if (recs[ri].later && !later && laters[ri]) why = later_build(laters[ri]);   /* a worker's own instance needs the module */
  if (why || !later && !rec_instantiate(th, ri, &nstub, &why)) {
    row("X %d %d %d 0 0 0 load %s", id, th->tid, recs[ri].k, why);
    free(why);
    return;
  }
  long long t1 = now_ns();
  th->have[ri] = 1;
  int filled = later ? later_fill(th, id, ri) : recs[ri].kernel ? kern_fill(th, id, ri) : table_fill(th, id, ri);
  long long t2 = now_ns();
  const char *st = "held";
  char *tw = NULL;
  if (recs[ri].nparams == 0 && recs[ri].kind != 1 && recs[ri].kind != 5 && th->tid == 0 && !recs[ri].kernel) {
    const vsmod_export *x = export_find(recs[ri].mod, "$entry");
    int64_t a[MAXARG] = {0};
    uint64_t v = 0;
    last_exn_word = 0;
    if (pcall(th, func_ref(recs[ri].mod, th->inst[ri], x->index), a, &v, &tw)) {
      st = "ran";
      last_form_value = (int32_t) v;
      last_form_ran = 1;
    } else {
      st = "ran-trapped";
      if ((uint32_t) last_exn_word > 65535) { last_form_value = (int32_t) ((uint32_t) last_exn_word | 0x80000000u); last_form_ran = 1; }
    }
  }
  /* VS_EMBED_NATIVE_TIMES=1: each load's phases on stderr — instantiate (+ init), fill (row, table, registry), run */
  static int times = -1;
  if (times < 0) times = getenv("VS_EMBED_NATIVE_TIMES") && !strcmp(getenv("VS_EMBED_NATIVE_TIMES"), "1");
  if (times)
    fprintf(stderr, "vs-embed-native: load %d thread %d k %d instantiate %lld us fill %lld us run %lld us\n", id, th->tid,
            recs[ri].k, (t1 - t0) / 1000, (t2 - t1) / 1000, (now_ns() - t2) / 1000);
  char rw[40] = "";
  if (filled) snprintf(rw, sizeof rw, " row=%d%s", recs[ri].row, recs[ri].kernel ? " kernel" : "");
  row("L %d %d %d %lld %lld %d %d:%s%s%s%s", id, th->tid, recs[ri].k, recs[ri].compile_ns / 1000, (t1 - t0) / 1000, nstub,
      recs[ri].nparams, st, tw ? " " : "", tw ? tw : "", rw);
  free(tw);
}
static void call_on(thr_t *th, int id, int ri, int argc, const int32_t *argv) {
  if (!th->have[ri]) { row("X %d %d %d 0 0 0 call not-loaded-on-thread", id, th->tid, recs[ri].k); return; }
  if (recs[ri].later && laters[ri]) {
    char *why = later_build(laters[ri]);
    if (why) { row("X %d %d %d 0 0 0 call %s", id, th->tid, recs[ri].k, why); free(why); return; }
  }
  const vsmod_export *x = export_find(recs[ri].mod, "$entry");
  if (!x || x->kind != VSMOD_FUNC) { row("X %d %d %d 0 0 0 call no-$entry", id, th->tid, recs[ri].k); return; }
  const vs_ref *r = func_ref(recs[ri].mod, th->inst[ri], x->index);
  char res = 0;
  int np = sig_ints(r->sig, &res);
  if (np != argc) {
    /* wasmtime refuses a call with the wrong number of arguments before it runs */
    row("X %d %d %d 0 0 0 call expected %d arguments, got %d", id, th->tid, recs[ri].k, np, argc);
    return;
  }
  int64_t a[MAXARG] = {0};
  for (int i = 0; i < argc; i++) a[i] = argv[i];
  uint64_t v = 0;
  char *w = NULL;
  long long t0 = now_ns();
  int ok = pcall(th, r, a, &v, &w);
  long long t1 = now_ns();
  if (!ok) { row("X %d %d %d %lld 0 0 call %s", id, th->tid, recs[ri].k, t1 - t0, w); free(w); return; }
  row("R %d %d %d %d %lld 0 -", id, th->tid, recs[ri].k, (int32_t) v, t1 - t0);
}
/* a call of kernel record ri THROUGH ITS ROW: tbl[4R+0] at its own type (an i64 parameter takes the word sign-extended) */
static void kcall_on(thr_t *th, int id, int ri, int argc, const int32_t *argv) {
  if (!th->have[ri] || recs[ri].row < 0) { row("X %d %d %d 0 0 0 kcall not-loaded-on-thread", id, th->tid, recs[ri].k); return; }
  const vsmod_export *tx = tbl_export(th);
  if (!tx) { row("X %d %d %d 0 0 0 kcall no-tbl", id, th->tid, recs[ri].k); return; }
  vs_table *t = img_I->tables[tx->index];
  uint64_t e = 4 * (uint64_t) recs[ri].row;
  const vs_ref *r = e < t->size ? t->e[e] : NULL;
  if (!r) { row("X %d %d %d 0 0 0 kcall empty-row %d", id, th->tid, recs[ri].k, recs[ri].row); return; }
  char res = 0;
  int np = sig_ints(r->sig, &res);
  if (np < 0) { row("X %d %d %d 0 0 0 kcall unsupported-type", id, th->tid, recs[ri].k); return; }
  if (np != argc || np > MAXARG) { row("X %d %d %d 0 0 0 kcall arity %d", id, th->tid, recs[ri].k, np); return; }
  int64_t a[MAXARG] = {0};
  for (int i = 0; i < np; i++) a[i] = argv[i];
  uint64_t v = 0;
  char *w = NULL;
  long long t0 = now_ns();
  int ok = pcall(th, r, a, &v, &w);
  long long t1 = now_ns();
  if (!ok) { row("X %d %d %d %lld 0 0 kcall %s", id, th->tid, recs[ri].k, t1 - t0, w); free(w); return; }
  long long word = res == 'i' ? (long long) (int32_t) v : res == 'l' ? (long long) (int64_t) v : 0;
  row("R %d %d %d %lld %lld %d kernel", id, th->tid, recs[ri].k, word, t1 - t0, recs[ri].row);
}

/* ── jobs: work a thread runs on itself (the session thread: at its read point) ──────────────────────────────── */
typedef struct job {
  int op;                      /* 1 load · 2 call · 3 quit · 5 kcall */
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
static void jq_push_wait(jq_t *q, job_t *j) {
  pthread_mutex_lock(&q->mu);
  j->next = NULL;
  if (q->tail) q->tail->next = j; else q->head = j;
  q->tail = j;
  pthread_cond_broadcast(&q->cv);
  while (!j->done) pthread_cond_wait(&q->done_cv, &q->mu);
  pthread_mutex_unlock(&q->mu);
}
static job_t *jq_take_locked(jq_t *q) {
  job_t *j = q->head;
  if (j) { q->head = j->next; if (!q->head) q->tail = NULL; }
  return j;
}

/* ── the session thread: the image, its fd 0, its fd 1 ──────────────────────────────────────────────────────── */
static thr_t session_thr;
static jq_t sjq;                              /* session jobs; its mutex also guards the input buffer */
static uint8_t *inbuf;
static size_t in_len, in_cap, in_off;
static int in_closed;
static int image_exit = -1;
static pthread_mutex_t rows_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t rows_cv = PTHREAD_COND_INITIALIZER;
static char linebuf[1 << 16];
static size_t linelen;
static int want_id = -1, got_term;
static char want_tags[4];
static int last_nrec, cur_first_k = -1;
static int req_fed, exec_load_abi, req_nrec0;
static void line_byte(unsigned char c) {
  if (c != '\n') { if (linelen < sizeof linebuf - 1) linebuf[linelen++] = c; return; }
  linebuf[linelen] = 0;
  row("%s", linebuf);
  pthread_mutex_lock(&rows_mu);
  int f[7] = {0};
  char tag = linebuf[0];
  if (linelen > 2) sscanf(linebuf + 2, "%d %d %d %d %d %d", &f[0], &f[1], &f[2], &f[3], &f[4], &f[5]);
  if (tag == 'V' && f[0] == want_id && cur_first_k < 0) cur_first_k = f[3];
  if (f[0] == want_id && (tag == 'D' || tag == 'I') && strchr(want_tags, tag)) last_nrec = f[5];
  pthread_mutex_unlock(&rows_mu);
  linelen = 0;
}
/* THE BRIDGE FRAME (vs.host, boot.vs ses_exec): `ESC _ vshost SP <json> ESC \` on fd 1, held for the next read of fd 0 */
static unsigned char framebuf[1 << 16];
static size_t framelen;
static int in_frame;
static char *pending_frame;
static void stdout_bytes(const unsigned char *b, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (!in_frame && b[i] != 0x1b) { line_byte(b[i]); continue; }
    if (!in_frame) { in_frame = 1; framelen = 0; }
    if (framelen < sizeof framebuf) framebuf[framelen++] = b[i];
    int full = framelen == sizeof framebuf;
    if (!full && !(framelen >= 2 && framebuf[framelen - 2] == 0x1b && framebuf[framelen - 1] == '\\')) continue;
    in_frame = 0;
    if (!full && framelen > 11 && !memcmp(framebuf, "\x1b_vshost ", 9)) {
      free(pending_frame);
      pending_frame = strndup((const char *) framebuf + 9, framelen - 11);
    } else for (size_t k = 0; k < framelen; k++) line_byte(framebuf[k]);
  }
}
/* the image's fd_write: fd 1 is the rows (above), every other fd WASI's own (vs-load's) */
static int32_t img_fd_write(vs_inst *I, int32_t fd, int32_t iov, int32_t n, int32_t done_p) {
  if (fd != 1) return w_fd_write(I, fd, iov, n, done_p);
  uint32_t total = 0;
  for (int32_t k = 0; k < n; k++) {
    uint32_t v = (uint32_t) iov + 8u * (uint32_t) k;
    if (!span(I, v, 8)) return E_INVAL;
    uint32_t p = get32(I, v), l = get32(I, v + 4);
    if (!span(I, p, l)) return E_INVAL;
    stdout_bytes(I->mem + p, l);
    total += l;
  }
  if (!span(I, (uint32_t) done_p, 4)) return E_INVAL;
  put32(I, (uint32_t) done_p, total);
  return E_SUCCESS;
}
/* the image's environment: the embedder's own (vs-embed inherits it: wasi_config_inherit_env) */
static int32_t img_environ_sizes_get(vs_inst *I, int32_t count_p, int32_t size_p) {
  uint32_t c = 0, s = 0;
  for (char **e = environ; *e; e++) { c++; s += (uint32_t) strlen(*e) + 1; }
  if (!span(I, (uint32_t) count_p, 4) || !span(I, (uint32_t) size_p, 4)) return E_INVAL;
  put32(I, (uint32_t) count_p, c);
  put32(I, (uint32_t) size_p, s);
  return E_SUCCESS;
}
static int32_t img_environ_get(vs_inst *I, int32_t ptrs, int32_t buf) {
  uint32_t p = (uint32_t) ptrs, b = (uint32_t) buf;
  for (char **e = environ; *e; e++) {
    uint32_t n = (uint32_t) strlen(*e) + 1;
    if (!span(I, p, 4) || !span(I, b, n)) return E_INVAL;
    put32(I, p, b);
    memcpy(I->mem + b, *e, n);
    p += 4;
    b += n;
  }
  return E_SUCCESS;
}

/* ── the delta frame under --exec-load abi (vs-embed.c serve_frame, the abi flavor): the request's records loaded by
 * the ABI, record by record, in THE LINK's order; the answer the last form record's word ── */
static char *delta_error(const char *rid, const char *why) {
  char *w = strdup(why);
  for (char *s = w; *s; s++) if (*s == '"' || *s == '\\' || *s == '\n') *s = ' ';
  row("Q %s 0 0 0 0 0 delta-error %s", rid, w);
  char *a = NULL;
  if (asprintf(&a, "{\"t\":\"ans\",\"r\":%s,\"error\":\"%s\"}\n", rid, w) < 0) a = NULL;
  free(w);
  return a;
}
static int rec_uleb(const uint8_t *b, size_t n, size_t *o, uint32_t *v) {
  uint32_t r = 0;
  int sh = 0;
  while (*o < n && sh < 35) {
    uint8_t x = b[(*o)++];
    r |= (uint32_t) (x & 0x7f) << sh;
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
  uint32_t tag = 0, v, l;
  while (rec_uleb(b, n, &o, &tag) && tag == 5) {
    uint32_t i, kind;
    if (!rec_uleb(b, n, &o, &i) || !rec_uleb(b, n, &o, &tag) || tag != 1 || !rec_uleb(b, n, &o, &v) || !rec_uleb(b, n, &o, &kind) ||
        !rec_uleb(b, n, &o, &l) || (o += l) > n || !rec_uleb(b, n, &o, &v)) { free(b); return -1; }
    for (uint32_t j = 0, nl = v; j < nl; j++)
      if (!rec_uleb(b, n, &o, &v) || !rec_uleb(b, n, &o, &l) || (o += l) > n) { free(b); return -1; }
    if (!rec_uleb(b, n, &o, &v)) { free(b); return -1; }
    if (cnt < max) { kinds[cnt] = (int) kind; ks[cnt++] = (int) i; }
  }
  free(b);
  return tag == 2 ? cnt : -1;
}
static char *serve_frame(char *json) {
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
  if (!exec_load_abi) return delta_error(rid, "the native embedder serves the delta by the ABI only (--exec-load abi)");
  const char *stream = tok[3];
  long long t0 = now_ns();
  static int ks[MAXREC], kinds[MAXREC];
  int id = atoi(rid), cnt = stream_records(stream, ks, kinds, MAXREC), from = cnt >= 0;
  if (cnt < 0) {
    int k0 = cur_first_k;
    cnt = k0 >= 0 ? last_nrec - req_nrec0 : 0;
    for (int j = 0; j < cnt && j < MAXREC; j++) { ks[j] = k0 + j; kinds[j] = -1; }
  }
  last_form_ran = 0;
  {   /* ahead of the loads: what they run. A function's code waits for its first call */
    static int run[256];
    int nr = 0;
    for (int j = 0; j < cnt && nr < 256; j++) if (rec_tier_interp || (kinds[j] != 1 && kinds[j] != 5)) run[nr++] = ks[j];
    prebuild(run, nr);
  }
  for (int pass = 0; pass < 2; pass++)
    for (int j = 0; j < cnt; j++) {
      if ((kinds[j] == 1 || kinds[j] == 5) != (pass == 0) && kinds[j] >= 0) continue;
      if (kinds[j] < 0 && pass == 0) continue;
      char *w = NULL;
      int ri = rec_compile(ks[j], kinds[j] == 1 || kinds[j] == 5, &w);
      if (ri < 0) { char *a = delta_error(rid, w ? w : "compile"); free(w); return a; }
      if (kinds[j] >= 0) recs[ri].kind = kinds[j];
      load_on(&session_thr, id, ri);
    }
  long long t1 = now_ns();
  const vsmod_export *tx = tbl_export(&session_thr);
  uint64_t tsz = tx ? img_I->tables[tx->index]->size : 0;
  uint32_t v = last_form_ran ? (uint32_t) last_form_value : 0;
  row("Q %s 0 %lld 0 0 %u abi modules %d %s", rid, (t1 - t0) / 1000, v, cnt, from ? "stream" : "window");
  char *a = NULL;
  if (asprintf(&a, "{\"t\":\"ans\",\"r\":%s,\"v\":[%u,%llu]}\n", rid, v, (unsigned long long) tsz) < 0) a = NULL;
  return a;
}

/* THE READ POINT: the image's fd_read. fd 0 is this embedder's — the session waits here for its next request, and
 * loads and calls run here, on the image's thread, between two requests; every other fd is WASI's own (vs-load's) */
static int32_t img_fd_read0(vs_inst *I, int32_t iovs_p, int32_t niov, int32_t pn);
static int32_t img_fd_read(vs_inst *I, int32_t fd, int32_t iovs_p, int32_t niov, int32_t pn) {
  if (fd != 0) return w_fd_read(I, fd, iovs_p, niov, pn);
  /* the read point is the embedder's own code: a fault here is the embedder's, never a guest trap (each guest call
   * from here re-arms under pcall) */
  int was = session_thr.host.armed;
  session_thr.host.armed = 0;
  int32_t r = img_fd_read0(I, iovs_p, niov, pn);
  session_thr.host.armed = was;
  return r;
}
static int32_t img_fd_read0(vs_inst *I, int32_t iovs_p, int32_t niov, int32_t pn) {
  if (pending_frame) {
    char *fr = pending_frame;
    pending_frame = NULL;
    char *ans = serve_frame(fr);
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
    while ((j = jq_take_locked(&sjq))) {
      pthread_mutex_unlock(&sjq.mu);
      if (j->op == 1) load_on(&session_thr, j->id, j->ri);
      else if (j->op == 2) call_on(&session_thr, j->id, j->ri, j->argc, j->argv);
      else if (j->op == 5) kcall_on(&session_thr, j->id, j->ri, j->argc, j->argv);
      pthread_mutex_lock(&sjq.mu);
      j->done = 1;
      pthread_cond_broadcast(&sjq.done_cv);
    }
    if (in_off < in_len || in_closed) break;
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
  for (int32_t i = 0; i < niov && in_off < in_len; i++) {
    uint32_t v = (uint32_t) iovs_p + 8u * (uint32_t) i;
    if (!span(I, v, 8)) break;
    uint32_t p = get32(I, v), l = get32(I, v + 4);
    if (!span(I, p, l)) break;
    size_t take = in_len - in_off < l ? in_len - in_off : l;
    memcpy(I->mem + p, inbuf + in_off, take);
    in_off += take;
    total += (uint32_t) take;
  }
  pthread_mutex_unlock(&sjq.mu);
  if (!span(I, (uint32_t) pn, 4)) return E_INVAL;
  put32(I, (uint32_t) pn, total);
  return E_SUCCESS;
}
static void feed(const void *b, size_t n, int close_after) {
  pthread_mutex_lock(&sjq.mu);
  if (in_len + n > in_cap) { in_cap = (in_len + n) * 2 + 4096; inbuf = realloc(inbuf, in_cap); }
  if (n) memcpy(inbuf + in_len, b, n);
  in_len += n;
  if (close_after) in_closed = 1;
  pthread_cond_broadcast(&sjq.cv);
  pthread_mutex_unlock(&sjq.mu);
}
/* ── THE SESSION'S SAVED START: the image as its init leaves it (every var of the language interned and given its value),
 * saved once per install beside the image's native object as <module.so>.start and mapped copy-on-write by every session
 * after, as the -e evaluator and the REPL start (toolchain/eval-snap.vs). MEASURED before (2026-12-31, linux-x86_64, a
 * usermanager launch after one edit): a session ran that init again, 1,163 to 1,470 ms before its first answer; from the
 * saved start 170 to 206 ms, the launch's compiled records byte for byte the same.
 *   --save-start: made by THE PREPARE (vs.c), never by a launch. The image runs with NO environment, so the file can hold no
 * value of one; it is cut where the boot main first asks for the arguments. What the init asked for by name is kept in
 * the file: a process that has one of those variables set runs the init itself. Anything else asked of the host before the
 * cut (a file, the clock, every variable) is an answer another launch may not have: no start is saved.
 * The file: st_head · the names, a line each · the mutable globals in index order · at ST_MEM the memory. */
#define ST_MAGIC 0x3154535353565356ull
#define ST_MEM ((off_t) 1 << 20)
typedef struct { uint64_t magic, mem; uint32_t nfuncs, nglobals, main, trip, names, pad; } st_head;
static char st_path[4600], st_names[4096];
static st_head st_h;
static void st_no(const char *why) { fprintf(stderr, "vs-embed-native: no saved start: %s\n", why); _exit(1); }
static int32_t st_other(void) { st_no("the image's init asks the host for more than a variable"); return 0; }
static uint32_t st_mutable(uint64_t *at, int in) {
  const vsmod_desc *d = img_mod->d;
  uint32_t n = 0;
  for (uint32_t g = d->nglobals_imported; g < d->nglobals; g++) {
    if (d->gsigs[g][1] != 'm') continue;
    uint64_t *x = img_I->globals + (g - d->nglobals_imported);
    if (at && in) *x = at[n]; else if (at) at[n] = *x;
    n++;
  }
  return n;
}
/* one empty string for an environment: with none at all the image asks for no name (program_runtime.vs getenv) */
static int32_t st_environ_sizes(vs_inst *I, int32_t count_p, int32_t size_p) {
  if (!span(I, (uint32_t) count_p, 4) || !span(I, (uint32_t) size_p, 4)) return E_INVAL;
  put32(I, (uint32_t) count_p, 1);
  put32(I, (uint32_t) size_p, 1024);
  return E_SUCCESS;
}
/* the boot's own walk for its switches (boot.vs enc-policy!) gives no name: these are its names. It stages them in the 2 KB before
 * the strings it asks for, so one this list lacks is seen here and no start is saved */
static int st_switches(const uint8_t *m, uint32_t buf) {
  static const char *const sw[] = {"VS_SLAB_ENCRYPT", "VS_EVE_DOORBELL", "VS_CACHE_PATH", "VS_TALLY_FLUSH", "VS_TALLY_FLUSH_T", "VS_EEK",
                                   "VS_TALLY_STATS", "VS_U1_OFF", 0};
  int seen = 0;
  for (uint32_t p = buf < 2064 ? 0 : buf - 2064; p + 3 <= buf; p++) {
    if (memcmp(m + p, "VS_", 3)) continue;
    int k = 0;
    while (sw[k] && (p + strlen(sw[k]) > buf || memcmp(m + p, sw[k], strlen(sw[k])))) k++;
    if (!sw[k]) return 0;
    seen++;
  }
  for (int k = 0; seen && sw[k]; k++) sprintf(st_names + strlen(st_names), "%s\n", sw[k]);
  return seen;
}
static int32_t st_environ(vs_inst *I, int32_t ptrs, int32_t buf) {
  if (!span(I, (uint32_t) ptrs, 4) || !span(I, (uint32_t) buf, 1024)) return E_INVAL;
  const char *b = (const char *) I->mem + (uint32_t) buf;
  size_t n = memcmp(b, "\1getenv=", 8) ? 0 : strnlen(b + 8, 1016), k = strlen(st_names);
  if (!n && !k && st_switches(I->mem, (uint32_t) buf)) n = 0;
  else if (!n || n == 1016 || memchr(b + 8, '\n', n)) st_no("the image's init asks for the whole environment");
  else if (k + n + 2 > sizeof st_names) st_no("the image's init asks for too many variables");
  else { memcpy(st_names + k, b + 8, n); memcpy(st_names + k + n, "\n", 2); }
  put32(I, (uint32_t) ptrs, (uint32_t) buf);
  memset(I->mem + (uint32_t) buf, 0, 1024);
  return E_SUCCESS;
}
static int32_t st_save(vs_inst *I, int32_t a, int32_t b) {
  (void) I; (void) a; (void) b;
  static const uint8_t zero[4096];
  char tmp[4700];
  st_h.magic = ST_MAGIC;
  st_h.mem = img_mem->size;
  st_h.nfuncs = img_mod->d->nfuncs;
  st_h.nglobals = st_mutable(NULL, 0);
  st_h.names = (uint32_t) strlen(st_names);
  size_t gn = st_h.nglobals * sizeof(uint64_t);
  if (sizeof st_h + st_h.names + gn > (size_t) ST_MEM) st_no("more globals than its head holds");
  uint64_t *g = malloc(gn + 8);
  st_mutable(g, 0);
  snprintf(tmp, sizeof tmp, "%s.%d.tmp", st_path, (int) getpid());
  int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
  if (fd < 0) st_no(strerror(errno));
  int ok = pwrite(fd, &st_h, sizeof st_h, 0) == (ssize_t) sizeof st_h
           && pwrite(fd, st_names, st_h.names, sizeof st_h) == (ssize_t) st_h.names
           && pwrite(fd, g, gn, (off_t) (sizeof st_h + st_h.names)) == (ssize_t) gn;
  for (uint64_t o = 0; ok && o < st_h.mem; o += 4096)   /* a page of zeros is a hole */
    if (memcmp(img_mem->base + o, zero, 4096)) ok = pwrite(fd, img_mem->base + o, 4096, ST_MEM + (off_t) o) == 4096;
  ok = ok && !ftruncate(fd, ST_MEM + (off_t) st_h.mem) && !close(fd) && !rename(tmp, st_path);
  if (!ok) { int e = errno; unlink(tmp); st_no(strerror(e)); }
  _exit(0);   /* not exit: it waits for stdin's lock, which the main thread holds while it reads (the row loop) */
}
/* the boot main and the driver's catch by the image's name table: `_start` names both the boot main and, after it, the driver */
static void st_functions(const char *image) {
  char p[4600];
  size_t n = 0, l = strlen(image);
  snprintf(p, sizeof p, "%.*s.names", (int) (l > 5 && !strcmp(image + l - 5, ".wasm") ? l - 5 : l), image);
  char *d = (char *) read_file(p, &n);
  long m = -1, t = -1;
  for (char *x = d, *e; d && (e = memchr(x, '\n', (size_t) (d + n - x))); x = e + 1) {
    char *tab = memchr(x, '\t', (size_t) (e - x));
    if (!tab) continue;
    if (m < 0 && e - tab == 7 && !memcmp(tab, "\t_start", 7)) m = atol(x);
    if (t < 0 && e - tab == 17 && !memcmp(tab, "\tprogram/leg!trip", 17)) t = atol(x);
  }
  free(d);
  if (m < 0 || t < 0) st_no("the image's name table names no boot main and no catch");
  st_h.main = (uint32_t) m;
  st_h.trip = (uint32_t) t;
}
/* 1: the session ran from its saved start. 0: none for this process, its `_start` runs; nothing was changed */
static int st_run(thr_t *th) {
#ifdef _WIN32   /* a file cannot be mapped over the reserved window (vs-embed-native-mesh.c msnap_map_packed): its own init */
  return 0;
#endif
  st_head h;
  int fd = open(st_path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return 0;
  struct stat st;
  if (pread(fd, &h, sizeof h, 0) != (ssize_t) sizeof h || h.magic != ST_MAGIC || h.nfuncs != img_mod->d->nfuncs
      || h.main >= h.nfuncs || h.trip >= h.nfuncs || h.names >= sizeof st_names || h.nglobals != st_mutable(NULL, 0)
      || fstat(fd, &st) || (uint64_t) st.st_size != (uint64_t) ST_MEM + h.mem) { close(fd); return 0; }
  size_t gn = h.nglobals * sizeof(uint64_t);
  uint64_t *g = malloc(gn + 8);
  int ok = pread(fd, st_names, h.names, sizeof h) == (ssize_t) h.names
           && pread(fd, g, gn, (off_t) (sizeof h + h.names)) == (ssize_t) gn;
  st_names[ok ? h.names : 0] = 0;
  for (char *x = st_names, *e; ok && (e = strchr(x, '\n')); x = e + 1) { *e = 0; ok = !getenv(x); }
  if (ok && h.mem > img_mem->size) ok = vs_memory_grow(img_I, (uint32_t) ((h.mem - img_mem->size) >> 16)) >= 0;
  if (ok && mmap(img_mem->base, h.mem, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, ST_MEM) == MAP_FAILED)
    die("the saved start cannot be mapped");
  close(fd);
  if (ok) st_mutable(g, 1);
  free(g);
  if (!ok) return 0;
  if (salt_fresh(img_mem->base)) die("no random bytes");
  fprintf(stderr, "vs-embed-native: the image goes on from the saved start\n");
  int64_t a[MAXARG] = {0};
  char *why = NULL;
  int r = pcall(th, func_ref(img_mod, img_I, h.main), a, NULL, &why);
  if (!r && !th->host.trapped && why && !strncmp(why, "thrown Wasm exception", 21)) {   /* the driver's catch: it reports the throw and exits */
    int64_t t[MAXARG] = {last_exn_word};
    free(why);
    why = NULL;
    r = pcall(th, func_ref(img_mod, img_I, h.trip), t, NULL, &why);
  }
  if (r) th->host.t.exit_code = 0;
  if (!r && th->host.trapped) fprintf(stderr, "vs-embed-native: image trapped: %s\n", why);
  free(why);
  return 1;
}
/* the image's imports: WASI (vs-load's), with fd_read, fd_write and the environment shadowed (above) */
static int img_bind(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why) {
  (void) ctx;
  (void) m;
  if (im->kind == VSMOD_FUNC && !strcmp(im->module, WASI)) {
    void *fn = NULL;
    if (st_saving) fn = !strcmp(im->name, "args_sizes_get") ? (void *) st_save : !strcmp(im->name, "environ_sizes_get") ? (void *) st_environ_sizes
                        : !strcmp(im->name, "environ_get") ? (void *) st_environ : !strcmp(im->name, "random_get") ? wasi_fn(im) : (void *) st_other;
    else if (!strcmp(im->name, "fd_read") && !strcmp(im->sig, "iiii:i")) fn = (void *) img_fd_read;
    else if (!strcmp(im->name, "fd_write") && !strcmp(im->sig, "iiii:i")) fn = (void *) img_fd_write;
    else if (!strcmp(im->name, "environ_sizes_get") && !strcmp(im->sig, "ii:i")) fn = (void *) img_environ_sizes_get;
    else if (!strcmp(im->name, "environ_get") && !strcmp(im->sig, "ii:i")) fn = (void *) img_environ_get;
    else fn = wasi_fn(im);
    if (fn) { I->fimp[kidx] = (vs_ref) {vs_sigcode(im->sig), fn, I}; return 1; }
  }
  if (asprintf(why, "the image's import %s.%s (%s) has no binding", im->module, im->name, im->sig) < 0) *why = strdup("unbound import");
  return 0;
}
static void *session_main(void *arg) {
  (void) arg;
  thr_t *th = &session_thr;
  thread_enter(th);
  int code = 0;
  if (setjmp(th->host.t.exit_frame) == 0) {
    th->host.armed = 1;
    if (img_mod->d->init) img_mod->d->init(img_I);
    if (img_mod->d->start >= 0) {
      const vs_ref *r = func_ref(img_mod, img_I, (uint32_t) img_mod->d->start);
      ((void (*)(vs_inst *)) r->fn)(r->inst);
    }
    if (st_saving || !st_run(th)) {
      const vs_ref *st = img_func("_start");
      if (st) ((void (*)(vs_inst *)) st->fn)(st->inst);
      if (st_saving) st_no("the image's init never asks for the arguments");
      th->host.t.exit_code = 0;
    }
  } else if (th->host.trapped) {
    char *t = trap_text(th->host.trap);
    fprintf(stderr, "vs-embed-native: image trapped: %s\n", t);
    free(t);
  }
  th->host.armed = 0;
  code = th->host.t.exit_code;
  pthread_mutex_lock(&rows_mu);
  image_exit = code;
  got_term = 1;
  pthread_cond_broadcast(&rows_cv);
  pthread_mutex_unlock(&rows_mu);
  return NULL;
}
static size_t guest_stack(void) {
  const char *mb = getenv("VS_LOAD_STACK_MB");
  return (size_t) (mb ? strtoul(mb, 0, 10) : 1024) << 20;
}
static pthread_t spawn_big(void *(*fn)(void *), void *arg) {
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, guest_stack());
  pthread_t t;
  if (pthread_create(&t, &at, fn, arg)) die("pthread_create");
  pthread_attr_destroy(&at);
  return t;
}

/* ── worker threads (ABI §5): today's builder defines its memory, so a worker has no image instance — it instantiates
 * the loaded records over the one memory (their legs stubs), as vs-embed's workers do ── */
typedef struct { thr_t th; jq_t q; pthread_t pt; } worker_t;
static worker_t *workers[MAXTHR];
static int nworkers;
static void *worker_main(void *arg) {
  worker_t *w = arg;
  thread_enter(&w->th);
  pthread_mutex_lock(&w->q.mu);
  for (;;) {
    job_t *j;
    while (!(j = jq_take_locked(&w->q))) pthread_cond_wait(&w->q.cv, &w->q.mu);
    pthread_mutex_unlock(&w->q.mu);
    int quit = j->op == 3;
    if (j->op == 1) load_on(&w->th, j->id, j->ri);
    else if (j->op == 2) call_on(&w->th, j->id, j->ri, j->argc, j->argv);
    else if (j->op == 5) kcall_on(&w->th, j->id, j->ri, j->argc, j->argv);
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
  jq_push_wait(t == 0 ? &sjq : &workers[t - 1]->q, j);
}

/* ── the request loop (vs-embed.c serve) ─────────────────────────────────────────────────────────────────────── */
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
    w[n++] = (int32_t) v;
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
    if (sscanf(line, "%15s %d %zu", op, &id, &n) != 3) { fprintf(stderr, "vs-embed-native: bad request line\n"); continue; }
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
      if (argc > MAXARG - 1) argc = MAXARG - 1;
      const char *src = nl + 1;
      int k0 = session_request("eval", id, src, n - (src - p), "DE");
      long long t1 = now_ns();
      int cnt = last_nrec - k0, last = -1;
      k0 = cur_first_k >= 0 ? cur_first_k : k0;
      int k1 = k0 + (cnt > 0 ? cnt : 0);
      {
        int ks[256], nk = 0;
        for (int k = k0; k < k1 && nk < 256; k++) ks[nk++] = k;
        prebuild(ks, nk);
      }
      for (int k = k0; k < k1; k++) {
        char *why = NULL;
        int ri = rec_compile(k, 0, &why);
        if (ri < 0) { row("X %d 0 %d 0 0 0 load %s", id, k, why); free(why); continue; }
        load_everywhere(id, ri);
        if (recs[ri].nparams == argc) last = ri;
      }
      long long t2 = now_ns();
      if (last >= 0) { job_t j = {.op = 2, .id = id, .ri = last, .argc = argc}; memcpy(j.argv, a + 1, argc * 4); run_job(0, &j); }
      long long t3 = now_ns();
      row("D %d %d %lld %lld %lld %lld ecall", id, k1 - k0, (t1 - t0) / 1000, (t2 - t1) / 1000, (t3 - t2) / 1000, (t3 - t0) / 1000);
    } else if (!strcmp(op, "kload") || !strcmp(op, "kecall")) {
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
      jq_init(&w->q);
      workers[nworkers++] = w;
      w->pt = spawn_big(worker_main, w);
      for (int i = 0; i < nrecs; i++) { job_t j = {.op = 1, .id = id, .ri = i}; run_job(w->th.tid, &j); }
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

/* `vs-embed-native mesh`: the worker mesh (vs-embed mesh's protocol) over native modules */
#include <math.h>
#include "vs-embed-native-mesh.c"

int main(int argc, char **argv) {
#ifdef _WIN32
  vs_default_tmpdir();   /* TMPDIR set for this process and its children (win32/vs_platform.h) */
#endif
  if (argc > 1 && !strcmp(argv[1], "mesh")) return mesh_main(argc - 1, argv + 1);   /* its own argument shape */
  QUIET_TRAPS = 1; /* traps and refusals are this host's rows, never the loader's stderr lines */
  if (argc == 4 && !strcmp(argv[1], "--emitd")) return emitd_main(argv[2], argv[3]);
  {
    const char *t = getenv("VS_RECORD_TIER"), *p = getenv("VS_PROMOTE");
    if (t && *t) {
      if (!strcmp(t, "native")) rec_tier_interp = 0;
      else if (strcmp(t, "interp")) { fprintf(stderr, "vs-embed-native: VS_RECORD_TIER=%s: interp or native\n", t); return 2; }
    }
    if (p && *p) rec_promote = (uint32_t) strtoul(p, NULL, 10);
  }
  const char *so = getenv("VS_EMBED_NATIVE_SO"), *symtab = NULL;
  const char *dirs[64];
  int ndirs = 0, i = 1;
  for (; i < argc; i++) {
    if (!strcmp(argv[i], "--so") && i + 1 < argc) so = argv[++i];
    else if (!strcmp(argv[i], "--symtab") && i + 1 < argc) symtab = argv[++i];
    else if (!strcmp(argv[i], "--engine") && i + 1 < argc) snprintf(engine_path, sizeof engine_path, "%s", argv[++i]);
    else if (!strcmp(argv[i], "--save-start")) st_saving = 1;
    else if (!strcmp(argv[i], "--exec-load") && i + 1 < argc) exec_load_abi = !strcmp(argv[++i], "abi");
    else if (!strcmp(argv[i], "--dir") && i + 1 < argc) { if (ndirs < 64) dirs[ndirs++] = argv[++i]; else ++i; }
    else if (!strcmp(argv[i], "-W") && i + 1 < argc) ++i;   /* wasmtime's engine flags: natively always on */
    else if (!strcmp(argv[i], "--cwasm") && i + 1 < argc) ++i; /* vs-embed's precompiled image: the native object is
                                                                 * the image (vs-aot's cache law), so the name is unused */
    else break;
  }
  if (i >= argc || !ndirs) {
    fprintf(stderr, "usage: vs-embed-native [--so <image.so>] [--symtab <file>] [--engine <vs-aot>] [--exec-load abi]"
                    " --dir <host>::<guest> [--dir …] <image.wasm> <argv…>\n");
    return 2;
  }
  const char *image = argv[i];
  long long t0 = now_ns();
  toolchain_init(argv[0]);
  /* the image's native build: --so, else vs-aot --build <image.wasm> (found, or built: the builder's is 204 s) */
  char sop[4500];
  if (!so) {
    char *bav[] = {engine_path, "--build", (char *) image, NULL};
    if (run_capture(bav, sop, sizeof sop) != 0 || access(sop, R_OK)) {
      fprintf(stderr, "vs-embed-native: no native build of %s (vs-aot --build failed; or name one with --so)\n", image);
      return 1;
    }
    so = sop;
  }
  char st[4200];
  if (!symtab) {
    size_t l = strlen(image);
    snprintf(st, sizeof st, "%.*s.symtab", (int) (l > 5 && !strcmp(image + l - 5, ".wasm") ? l - 5 : l), image);
    symtab = st;
  }
  read_symtab(symtab);
  snprintf(st_path, sizeof st_path, "%s.start", so);
  if (st_saving) st_functions(image);
  fprintf(stderr, "vs-embed-native: %d leg rows, %d function rows from %s\n", nlegs, nfnrows, symtab);
  /* WASI: stdio, then every --dir preopened in order (vs-load's fd table); the first is the loader's */
  for (int k = 0; k < 3; k++) FD[k] = (wfd) {1, k, 0, 0};
  for (int k = 0; k < ndirs; k++) {
    char *spec = strdup(dirs[k]), *sep = strstr(spec, "::");
    const char *guest = sep ? sep + 2 : spec;
    if (sep) *sep = 0;
    if (k == 0) snprintf(host_dir, sizeof host_dir, "%s", spec);
    int h = open(spec, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (h < 0) { fprintf(stderr, "vs-embed-native: --dir %s: %s\n", spec, strerror(errno)); return 66; }
    FD[fdnew(h, 1)].pre = guest;
  }
  int iargc = argc - i;
  char **iav = malloc(sizeof(char *) * (iargc + 1));
  iav[0] = "valuescript.wasm";
  for (int k = 1; k < iargc; k++) iav[k] = argv[i + k];
  iav[iargc] = NULL;
  H.argc = iargc;
  H.argv = iav;
  long long t1 = now_ns();
  img_mod = module_open(so);
  if (!img_mod) return 70;
  long long t2 = now_ns();
  session_thr.tid = 0;
  session_thr.has_image = 1;
  session_thr.vt.host = &session_thr.host;
  char *why = NULL;
  img_I = inst_new(img_mod, &session_thr.vt, img_bind, NULL, &why);
  if (!img_I) { fprintf(stderr, "vs-embed-native: instantiate image: %s\n", why); return 71; }
  if (!img_I->memory || !img_I->memory->shared) die("the image defines no shared memory");
  img_mem = img_I->memory;
  long long t3 = now_ns();
  fprintf(stderr, "vs-embed-native: image ready: toolchain %lld us, dlopen %lld us, instantiate %lld us (%u functions)\n",
          (t1 - t0) / 1000, (t2 - t1) / 1000, (t3 - t2) / 1000, img_mod->d->nfuncs);
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_fault;
  sa.sa_flags = SA_ONSTACK | SA_SIGINFO | SA_NODEFER;
  sigaction(SIGSEGV, &sa, 0);
  sigaction(SIGBUS, &sa, 0);
  jq_init(&sjq);
  pthread_t sth = spawn_big(session_main, NULL);
  serve();
  feed("", 0, 1);
  pthread_join(sth, NULL);
  for (int t = 0; t < nworkers; t++) { job_t q = {.op = 3}; run_job(t + 1, &q); pthread_join(workers[t]->pt, NULL); }
  /* a background build under way finishes and publishes its object (the next session loads it), then the counts: a
   * module whose build was started (vs-interp's hot) and is neither loaded nor failed is still building */
  for (;;) {
    int pending = 0;
    for (int r = 0; r < nrecs && !pending; r++) {
      if (!recs[r].interp) continue;
      imod *ms[MAXTHR + 1];
      int nm = 0;
      ms[nm++] = recs[r].im0;
      if (session_thr.im[r] && session_thr.im[r] != recs[r].im0) ms[nm++] = session_thr.im[r];
      for (int t = 0; t < nworkers && nm < MAXTHR + 1; t++) if (workers[t]->th.im[r]) ms[nm++] = workers[t]->th.im[r];
      for (int q = 0; q < nm && !pending; q++) {
        pthread_mutex_lock(&ms[q]->mu);
        pending = ms[q]->build_started && !ms[q]->ready && !ms[q]->build_failed;
        pthread_mutex_unlock(&ms[q]->mu);
      }
    }
    if (!pending) break;
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    ts.tv_nsec += 20000000;
    if (ts.tv_nsec >= 1000000000) { ts.tv_sec++; ts.tv_nsec -= 1000000000; }
    pthread_mutex_lock(&bg_mu);
    pthread_cond_timedwait(&bg_cv, &bg_mu, &ts);
    pthread_mutex_unlock(&bg_mu);
  }
  {
    int hit = 0, built = 0, interp = 0, promoted = 0;
    unsigned swapped = 0;
    for (int r = 0; r < nrecs; r++) {
      if (!recs[r].interp) { if (recs[r].bt.hit) hit++; else built++; continue; }
      interp++;
      if (recs[r].im0->ready) promoted++;
      swapped += recs[r].im0->nswapped;
    }
    fprintf(stderr, "vs-embed-native: native code: %ld modules built in %lld ms; %d functions placed without it, %d of them called\n",
            n_built, ns_built / 1000000, n_later, n_first_call);
    fprintf(stderr, "vs-embed-native: records %d: %d from the cache, %d built at load, %d interpreted (%d promoted, %u "
                    "functions swapped; tier %s, promote at %u)\n", nrecs, hit, built, interp, promoted, swapped,
            rec_tier_interp ? "interp" : "native", rec_promote);
  }
  if (emitd_in) fclose(emitd_in);
  if (emitd_pid > 0) waitpid(emitd_pid, NULL, 0);
  return image_exit < 0 ? 0 : image_exit;
}
