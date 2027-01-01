/*
 * aot/test/run.c — the conformance cases of the native tiers (docs/chicory-selfhost/STATUS.md, "Interpreter tier
 * (M6)"), in C (operator, 2026-11-23: no bash or Python in the pipeline; it replaces the M6 agent's bash aot/test/run,
 * the same cases, checks and output). Every case runs under wasmtime and under each tier; stdout is compared byte for
 * byte and the exit code with =:
 *   interp    vs-interp, every function interpreted
 *   native    vs-load + the module's native build (vs-aot --build: the translator + cc, cached by content)
 *   mixed     vs-interp with the odd-indexed functions compiled, calls crossing both ways through vs_refs
 *   promoted  vs-interp promoting every function past 2 calls + back-edges into the native build
 * The two-module case (link-lib + link-app) runs every interpreted/compiled pairing, and lib promoted while app,
 * compiled, holds an import slot bound to the promoted function.
 *
 *   cc -o <aot>/out/test-run <aot>/test/run.c && <aot>/out/test-run [case...]
 *   cases: ops ctl exn atomics flag traps args-exit hot-loop tablecopy multi link pwrite straight (default: all)
 *   env: WASMTIME (default wasmtime), WASM_TOOLS (default wasm-tools), LIMIT (seconds per run, default 60; a run past it fails with 124, timeout's code), VS_AOT_CACHE (vs-aot's own), VS_TEST_NAMED (1: every
 *        module built named — a names file beside it, and vs-aot's object cache)
 * The executable finds the tools beside itself (aot/out, made by aot/build.c) and the cases in ../test.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
static char OUT[PATH_MAX], CASES[PATH_MAX], WORK[PATH_MAX];
static const char *WASMTIME, *WASM_TOOLS;
static int LIMIT = 60, PASS, FAIL, NAMED;
static char FAILED[8192];
static char REFUSED[512];

static const char *env_or(const char *k, const char *d) { const char *v = getenv(k); return v && *v ? v : d; }
static void die(const char *a, const char *b) { fprintf(stderr, "run: %s%s\n", a, b); exit(2); }

/* spawn argv with stdout -> out_path, stderr -> err_path (either 0: inherited); the exit code, 124 past LIMIT seconds
 * (the child killed, as timeout(1) does), 127 when it cannot start, 128 + signal when one ended it */
static int run(char *const argv[], const char *out_path, const char *err_path) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  int st;
  posix_spawn_file_actions_init(&fa);
  if (out_path) posix_spawn_file_actions_addopen(&fa, 1, out_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (err_path) posix_spawn_file_actions_addopen(&fa, 2, err_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (posix_spawnp(&pid, argv[0], &fa, 0, argv, environ) != 0) { posix_spawn_file_actions_destroy(&fa); return 127; }
  posix_spawn_file_actions_destroy(&fa);
  struct timespec t0, now, nap = {0, 5000000};
  clock_gettime(CLOCK_MONOTONIC, &t0);
  for (;;) {
    pid_t r = waitpid(pid, &st, WNOHANG);
    if (r == pid) break;
    if (r < 0 && errno != EINTR) return 127;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (now.tv_sec - t0.tv_sec >= LIMIT) {
      kill(pid, SIGKILL);
      waitpid(pid, &st, 0);
      return 124;
    }
    nanosleep(&nap, 0);
  }
  if (WIFEXITED(st)) return WEXITSTATUS(st);
  return 128 + WTERMSIG(st);
}

static char *slurp(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  char *b;
  long L;
  *n = 0;
  if (!f) return 0;
  fseek(f, 0, SEEK_END);
  L = ftell(f);
  fseek(f, 0, SEEK_SET);
  b = malloc((size_t) L + 1);
  if (b && fread(b, 1, (size_t) L, f) == (size_t) L) { b[L] = 0; *n = (size_t) L; }
  fclose(f);
  return b;
}
static int same_file(const char *a, const char *b) {
  size_t na, nb;
  char *x = slurp(a, &na), *y = slurp(b, &nb);
  int same = x && y && na == nb && !memcmp(x, y, na);
  free(x);
  free(y);
  return same;
}
static void put_int(const char *path, int v) { FILE *f = fopen(path, "w"); if (f) { fprintf(f, "%d\n", v); fclose(f); } }
static int get_int(const char *path) { int v = -1; FILE *f = fopen(path, "r"); if (f) { if (fscanf(f, "%d", &v) != 1) v = -1; fclose(f); } return v; }
static int copy_file(const char *from, const char *to) {
  size_t n;
  char *b = slurp(from, &n);
  FILE *f;
  if (!b) return 0;
  f = fopen(to, "wb");
  if (!f) { free(b); return 0; }
  fwrite(b, 1, n, f);
  free(b);
  return fclose(f) == 0;
}
static char *tool(const char *name) {
  char *p = malloc(PATH_MAX);
  snprintf(p, PATH_MAX, "%s/%s", OUT, name);
  return p;
}

/* the module's three forms: <m>.wasm (wasm-tools parse), <m>.so (vs-aot --build; none, REFUSED set, when the
 * translator refuses it), <m>.vsi (vs-aot --ir, the interpreter's code) */
static void prep(const char *m) {
  char wat[PATH_MAX + 32], wasm[PATH_MAX], so[PATH_MAX], vsi[PATH_MAX];
  snprintf(wat, sizeof wat, "%s/%s.wat", strcmp(m, "straight") ? CASES : WORK, m);   /* straight: written by straight_wat */
  snprintf(wasm, sizeof wasm, "%s.wasm", m);
  snprintf(so, sizeof so, "%s.so", m);
  snprintf(vsi, sizeof vsi, "%s.vsi", m);
  { char *a[] = {(char *) WASM_TOOLS, "parse", wat, "-o", wasm, 0}; if (run(a, 0, 0) != 0) die(wat, " does not assemble"); }
  /* VS_TEST_NAMED=1: a names file beside the module, so vs-aot builds it named (the object cache): three
   * namespaces, each label twice (an ordinal), every fifth index unnamed */
  {
    char names[PATH_MAX + 8];
    snprintf(names, sizeof names, "%s.names", m);
    remove(names);
    if (NAMED) {
      FILE *f = fopen(names, "w");
      if (!f) die("cannot write ", names);
      for (int i = 0; i < 1024; i++) if (i % 5 != 4) fprintf(f, "%d\tns%d/g%d\n", i, (i / 2) % 3, i / 2);
      fclose(f);
    }
  }
  /* native: vs-aot --build prints the object's path; a refusal is read from its log */
  REFUSED[0] = 0;
  remove(so);
  {
    char *a[] = {tool("vs-aot"), "--build", wasm, 0};
    int rc = run(a, "native.path", "native.err");
    size_t n;
    if (rc == 0) {
      char *p = slurp("native.path", &n);
      if (!p) die("vs-aot --build printed no path for ", wasm);
      p[strcspn(p, "\r\n")] = 0;
      if (!copy_file(p, so)) die("cannot copy ", p);
      free(p);
    } else {
      /* vs-aot names the log as "…; log <path>" on a fresh failure and "(log <path>)" on a refusal of a failed build */
      char *e = slurp("native.err", &n), *lp = e ? strstr(e, "; log ") : 0, *ref = 0;
      if (lp) lp += 6;
      else if (e && (lp = strstr(e, "(log ")) != 0) lp += 5;
      if (lp) {
        char logp[PATH_MAX];
        snprintf(logp, sizeof logp, "%.*s", (int) strcspn(lp, ")\r\n"), lp);
        char *L = slurp(logp, &n);
        if (L && (ref = strstr(L, "emit-c: not compiled"))) snprintf(REFUSED, sizeof REFUSED, "%.*s", (int) strcspn(ref, "\r\n"), ref);
        free(L);
      }
      if (!REFUSED[0]) { fprintf(stderr, "%s", e ? e : ""); die("vs-aot --build failed on ", wasm); }
      free(e);
    }
  }
  { char *a[] = {tool("vs-aot"), "--ir", wasm, 0};
    char log[PATH_MAX];
    size_t n;
    snprintf(log, sizeof log, "%s.ir.log", m);
    if (run(a, "ir.path", log) != 0) die("vs-aot --ir failed on ", wasm);
    char *p = slurp("ir.path", &n);
    if (!p) die("vs-aot --ir printed no path for ", wasm);
    p[strcspn(p, "\r\n")] = 0;
    if (!copy_file(p, vsi)) die("cannot copy ", p);
    free(p); }
}

static void expect(const char *p, char *const argv[]) { /* wasmtime's stdout and exit code */
  char o[PATH_MAX], e[PATH_MAX], r[PATH_MAX];
  snprintf(o, sizeof o, "%s.out", p);
  snprintf(e, sizeof e, "%s.err", p);
  snprintf(r, sizeof r, "%s.rc", p);
  put_int(r, run(argv, o, e));
}
static void check(const char *label, const char *exp, char *const argv[]) {
  char o[PATH_MAX], r[PATH_MAX];
  int rc = run(argv, "got.out", "got.err"), want;
  snprintf(o, sizeof o, "%s.out", exp);
  snprintf(r, sizeof r, "%s.rc", exp);
  want = get_int(r);
  int same = same_file("got.out", o);
  if (same && rc == want) {
    PASS++;
    printf("  pass  %-28s exit %d\n", label, rc);
  } else {
    size_t n;
    char *e = slurp("got.err", &n), head[201];
    snprintf(head, sizeof head, "%s", e ? e : "");
    for (char *c = head; *c; c++) if (*c == '\n') *c = ' ';
    FAIL++;
    if (strlen(FAILED) + strlen(label) + 2 < sizeof FAILED) { strcat(FAILED, " "); strcat(FAILED, label); }
    printf("  FAIL  %-28s exit %d (wasmtime %d), stdout %s; stderr: %s\n", label, rc, want, same ? "same" : "DIFFERS", head);
    free(e);
  }
}

static char *WTF[] = {"-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W", "max-wasm-stack=67108864"};

static void tiers(const char *m, const char *l, char *const args[], int nargs) {
  char wasm[PATH_MAX], so[PATH_MAX], vsi[PATH_MAX], lab[256];
  char *a[32];
  int k;
  snprintf(wasm, sizeof wasm, "%s.wasm", m);
  snprintf(so, sizeof so, "./%s.so", m);
  snprintf(vsi, sizeof vsi, "%s.vsi", m);
#define ARGS(...) do { char *pre_[] = {__VA_ARGS__}; k = 0; \
                       for (size_t i_ = 0; i_ < sizeof pre_ / sizeof *pre_; i_++) { a[k++] = pre_[i_]; } \
                       for (int j_ = 0; j_ < nargs; j_++) { a[k++] = args[j_]; } \
                       a[k] = 0; } while (0)
  ARGS((char *) WASMTIME, "run", WTF[0], WTF[1], WTF[2], WTF[3], WTF[4], WTF[5], WTF[6], WTF[7], wasm);
  expect(l, a);
  ARGS(tool("vs-interp"), vsi, wasm);
  snprintf(lab, sizeof lab, "%s interp", l); check(lab, l, a);
  if (REFUSED[0]) {
    snprintf(lab, sizeof lab, "%s native/mixed/promoted", l);
    printf("  skip  %-28s no compiled tier: %s\n", lab, REFUSED);
    return;
  }
  ARGS(tool("vs-load"), so, wasm);
  snprintf(lab, sizeof lab, "%s native", l); check(lab, l, a);
  ARGS(tool("vs-interp"), "--so", so, "--compiled", "odd", vsi, wasm);
  snprintf(lab, sizeof lab, "%s mixed", l); check(lab, l, a);
  ARGS(tool("vs-interp"), "--so", so, "--promote", "2", vsi, wasm);
  snprintf(lab, sizeof lab, "%s promoted", l); check(lab, l, a);
#undef ARGS
}

/* straight: $long, 6,000 statements and no branch, which the translator writes in parts (modc-vs/emit.vs put-parts): an i32
 * and an i64 local carried through all of them, a store and a load of what an earlier part stored in each, and halfway a store
 * at the parameter's address — past memory when the program is given an argument, so the trap comes out of a middle part. It
 * prints the two locals and the last word, raw.
 * $door is 1,000 such statements that also read the keystream's flag, word 480 and its mirror, and function 4, which the names
 * file leaves unnamed: with VS_TEST_NAMED=1 its two versions (flag.wat) are each written in parts. Called with the flag off and
 * on. The Java translator (ModC) is wrong here: it looks for the function's name to write the version's in its place, finds it
 * first inside the name of a part, and its C defines the function twice and does not compile */
static void straight_body(FILE *f, int n, int at, int flag) {
  for (int i = 0; i < n; i++) {
    fprintf(f, "  (local.set $x (i32.add (i32.mul (local.get $x) (i32.const 31)) (i32.const %d)))\n", i);
    fprintf(f, "  (local.set $y (i64.xor (i64.rotl (local.get $y) (i64.const 7)) (i64.extend_i32_u (local.get $x))))\n");
    fprintf(f, "  (i32.store (i32.const %d) (i32.add (local.get $x) (i32.load (i32.const %d))))\n", at + 4 * i, at + 4 * (i > 900 ? i - 900 : i));
    if (i == n / 2) fputs("  (i32.store (local.get $p) (local.get $x))\n", f);
    if (flag && i % 100 == 0) fprintf(f, "  (local.set $x (i32.add (local.get $x) (%s)))\n", i % 200 ? "global.get $mirror" : "i32.load (i32.const 480)");
  }
  fprintf(f, "  (i32.store (i32.const 100) (local.get $x)) (i64.store (i32.const 104) (local.get $y))\n"
             "  (i32.store (i32.const 112) (i32.load (i32.const %d))) (i32.load (local.get $p)))\n", at + 4 * (n - 1));
}
static void straight_wat(void) {
  FILE *f = fopen("straight.wat", "w");
  const char *print = "  (i32.store (i32.const 8) (i32.const 100)) (i32.store (i32.const 12) (i32.const 20))\n"
                      "  (drop (call $w (i32.const 1) (i32.const 8) (i32.const 1) (i32.const 16)))\n";
  if (!f) die("cannot write ", "straight.wat");
  fputs("(module\n (import \"wasi_snapshot_preview1\" \"fd_write\" (func $w (param i32 i32 i32 i32) (result i32)))\n"
        " (import \"wasi_snapshot_preview1\" \"args_sizes_get\" (func $a (param i32 i32) (result i32)))\n"
        " (memory (export \"memory\") 1)\n (global $mirror (mut i32) (i32.const 0))\n"
        " (func $long (param $p i32) (result i32) (local $x i32) (local $y i64)\n", f);
  straight_body(f, 6000, 1024, 0);
  fputs(" (func $sync (global.set $mirror (i32.atomic.load (i32.const 480))))\n"
        " (func $door (param $p i32) (result i32) (local $x i32) (local $y i64)\n", f);
  straight_body(f, 1000, 32768, 1);
  fputs(" (func (export \"_start\") (drop (call $a (i32.const 0) (i32.const 4)))\n"
        "  (i32.store (i32.const 116) (call $long (select (i32.const -64) (i32.const 60000) (i32.gt_u (i32.load (i32.const 0)) (i32.const 1)))))\n", f);
  fputs(print, f);
  fputs("  (i32.store (i32.const 116) (call $door (i32.const 60000)))\n", f);
  fputs(print, f);
  fputs("  (i32.atomic.store (i32.const 480) (i32.const 1)) (call $sync) (i32.store (i32.const 116) (call $door (i32.const 60000)))\n", f);
  fputs(print, f);
  fputs(" ))\n", f);
  fclose(f);
}

static void grep_print(const char *path, const char *a, const char *b) { /* the swap/promotion lines, indented */
  size_t n;
  char *s = slurp(path, &n), *line, *save = 0;
  if (!s) return;
  for (line = strtok_r(s, "\n", &save); line; line = strtok_r(0, "\n", &save))
    if (strstr(line, a) || strstr(line, b)) printf("        %s\n", line);
  free(s);
}

int main(int argc, char **argv) {
  char self[PATH_MAX];
  ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
  if (r <= 0) die("cannot find this executable", "");
  self[r] = 0;
  *strrchr(self, '/') = 0;
  snprintf(OUT, sizeof OUT, "%s", self);
  snprintf(CASES, sizeof CASES, "%s/../test", OUT);
  snprintf(WORK, sizeof WORK, "%s/test", OUT);
  WASMTIME = env_or("WASMTIME", "wasmtime");
  NAMED = !strcmp(env_or("VS_TEST_NAMED", "0"), "1");
  WASM_TOOLS = env_or("WASM_TOOLS", "wasm-tools");
  LIMIT = atoi(env_or("LIMIT", "60"));
  mkdir(WORK, 0755);
  if (chdir(WORK) != 0) die("cannot enter ", WORK);
  const char *all[] = {"ops", "ctl", "exn", "atomics", "flag", "traps", "args-exit", "hot-loop", "tablecopy", "multi", "link", "pwrite", "straight"};
  int nc = argc > 1 ? argc - 1 : (int) (sizeof all / sizeof *all);
  for (int c = 0; c < nc; c++) {
    const char *cs = argc > 1 ? argv[c + 1] : all[c];
    printf("== %s\n", cs);
    if (!strcmp(cs, "traps")) {
      prep("traps");
      for (char k = 'a'; k <= 'v'; k++) {
        char l[32], arg[2] = {k, 0};
        snprintf(l, sizeof l, "traps-%c", k);
        char *x[] = {arg};
        tiers("traps", l, x, 1);
      }
    } else if (!strcmp(cs, "tablecopy")) { /* the copies and inits, then each of its traps (a letter, its argv[1]) */
      prep("tablecopy");
      tiers("tablecopy", "tablecopy", 0, 0);
      for (char k = 'a'; k <= 'k'; k++) {
        char l[32], arg[2] = {k, 0};
        snprintf(l, sizeof l, "tablecopy-%c", k);
        char *x[] = {arg};
        tiers("tablecopy", l, x, 1);
      }
    } else if (!strcmp(cs, "pwrite")) { /* fd_pwrite over a preopen: each tier its own fresh directory */
      prep("pwrite");
      const char *d[] = {"pw-wasmtime", "pw-interp", "pw-native"};
      for (int i = 0; i < 3; i++) { char f[PATH_MAX]; snprintf(f, sizeof f, "%s/pw.bin", d[i]); remove(f); mkdir(d[i], 0755); }
      { char *a[] = {(char *) WASMTIME, "run", WTF[0], WTF[1], WTF[2], WTF[3], WTF[4], WTF[5], WTF[6], WTF[7], "--dir",
                     "pw-wasmtime::/", "pwrite.wasm", 0}; expect("pwrite", a); }
      { char *a[] = {tool("vs-interp"), "--dir", "pw-interp::/", "pwrite.vsi", "pwrite.wasm", 0}; check("pwrite interp", "pwrite", a); }
      if (REFUSED[0]) printf("  skip  %-28s no compiled tier: %s\n", "pwrite native", REFUSED);
      else { char *a[] = {tool("vs-load"), "--dir", "pw-native::/", "./pwrite.so", "pwrite.wasm", 0}; check("pwrite native", "pwrite", a); }
    } else if (!strcmp(cs, "straight")) {
      straight_wat();
      prep("straight");
      tiers("straight", "straight", 0, 0);
      char *x[] = {"t"};
      tiers("straight", "straight-trap", x, 1);
    } else if (!strcmp(cs, "args-exit")) {
      prep("args-exit");
      char *x[] = {"a", "b"};
      tiers("args-exit", "args-exit", x, 2);
    } else if (!strcmp(cs, "hot-loop")) {
      prep("hot-loop");
      char *x[] = {"3000"};
      tiers("hot-loop", "hot-loop", x, 1);
    } else if (!strcmp(cs, "link")) {
      prep("link-lib");
      prep("link-app");
      { char *a[] = {(char *) WASMTIME, "run", WTF[0], WTF[1], WTF[2], WTF[3], WTF[4], WTF[5], WTF[6], WTF[7], "--preload",
                     "lib=link-lib.wasm", "link-app.wasm", 0}; expect("link", a); }
      /* a linked .vsi promotes into its sibling .so: keep the interpreted-only pairings free of one */
      rename("link-lib.so", "link-lib.native.so");
      char *vi = tool("vs-interp");
      { char *a[] = {vi, "--link", "lib=link-lib.vsi", "link-app.vsi", "link-app.wasm", 0}; check("link interp+interp", "link", a); }
      { char *a[] = {vi, "--link", "lib=link-lib.vsi", "link-app.so", "link-app.wasm", 0}; check("link interp+native", "link", a); }
      { char *a[] = {vi, "--link", "lib=link-lib.native.so", "link-app.vsi", "link-app.wasm", 0}; check("link native+interp", "link", a); }
      { char *a[] = {vi, "--link", "lib=link-lib.native.so", "link-app.so", "link-app.wasm", 0}; check("link native+native", "link", a); }
      copy_file("link-lib.native.so", "link-lib.so");
      { char *a[] = {vi, "--stats", "--promote", "100", "--link", "lib=link-lib.vsi", "link-app.so", "link-app.wasm", 0};
        check("link promoted+native", "link", a); }
      grep_print("got.err", "swap", "promotion");
      { char *a[] = {vi, "--promote", "100", "--so", "link-app.so", "--link", "lib=link-lib.vsi", "link-app.vsi", "link-app.wasm", 0};
        check("link promoted+promoted", "link", a); }
      remove("link-lib.so");
    } else {
      prep(cs);
      tiers(cs, cs, 0, 0);
    }
  }
  printf("aot/test/run: %d passed, %d failed%s%s\n", PASS, FAIL, FAIL ? ":" : "", FAILED);
  return FAIL ? 1 : 0;
}
