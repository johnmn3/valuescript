/*
 * aot/test/run.c — the conformance cases of the native tiers (docs/chicory-selfhost/STATUS.md, "Interpreter tier
 * (M6)"), in C (operator, 2026-11-23: no bash or Python in the pipeline; it replaces the M6 agent's bash aot/test/run,
 * the same cases, checks and output). Every case runs under wasmtime and under each tier; stdout is compared byte for
 * byte and the exit code with =:
 *   interp    vs-interp, every function interpreted
 *   native    vs-load + the module's native build (vs-aot --build: Endive + the C emitter + cc, cached by content)
 *   mixed     vs-interp with the odd-indexed functions compiled, calls crossing both ways through vs_refs
 *   promoted  vs-interp promoting every function past 2 calls + back-edges into the native build
 * The two-module case (link-lib + link-app) runs every interpreted/compiled pairing, and lib promoted while app,
 * compiled, holds an import slot bound to the promoted function.
 *
 *   cc -o <aot>/out/test-run <aot>/test/run.c && <aot>/out/test-run [case...]
 *   cases: ops ctl exn atomics flag traps args-exit hot-loop tablecopy multi link pwrite killed (default: all)
 *   env: WASMTIME (default wasmtime), WASM_TOOLS (default wasm-tools), JAVA (default java), LIMIT (seconds per run,
 *        default 60; a run past it fails with 124, timeout's code), VS_AOT_CACHE (vs-aot's own), VS_TEST_NAMED (1: every
 *        module built named — a names file beside it: ModC --names and vs-aot's object cache)
 * The executable finds the tools beside itself (aot/out, made by aot/build.c) and the cases in ../test.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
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
static char OUT[PATH_MAX], CASES[PATH_MAX], WORK[PATH_MAX], JAR[PATH_MAX];
static const char *WASMTIME, *WASM_TOOLS, *JAVA;
static int LIMIT = 60, PASS, FAIL, NAMED;
static char FAILED[8192];
static char REFUSED[512];

static const char *env_or(const char *k, const char *d) { const char *v = getenv(k); return v && *v ? v : d; }
static void die(const char *a, const char *b) { fprintf(stderr, "run: %s%s\n", a, b); exit(2); }

/* spawn argv with stdout -> out_path, stderr -> err_path (either 0: inherited); the exit code, 124 past LIMIT seconds
 * (the child killed, as timeout(1) does), 127 when it cannot start, 128 + signal when one ended it */
static int run(char *const argv[], const char *out_path, const char *err_path, int without_java_opts) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  int st;
  char **env = environ;
  posix_spawn_file_actions_init(&fa);
  if (out_path) posix_spawn_file_actions_addopen(&fa, 1, out_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (err_path) posix_spawn_file_actions_addopen(&fa, 2, err_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (without_java_opts) {
    size_t n = 0, k = 0;
    while (environ[n]) n++;
    env = calloc(n + 1, sizeof *env);
    for (size_t i = 0; i < n; i++)
      if (strncmp(environ[i], "JAVA_TOOL_OPTIONS=", 18) && strncmp(environ[i], "_JAVA_OPTIONS=", 14)) env[k++] = environ[i];
  }
  fflush(stdout);
  if (posix_spawnp(&pid, argv[0], &fa, 0, argv, env) != 0) { posix_spawn_file_actions_destroy(&fa); return 127; }
  posix_spawn_file_actions_destroy(&fa);
  if (env != environ) free(env);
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

/* the module's three forms: <m>.wasm (wasm-tools parse), <m>.so (vs-aot --build; none, REFUSED set, when the C
 * emitter refuses it), <m>.vsi (ModI, the interpreter's IR) */
static void prep(const char *m) {
  char wat[PATH_MAX + 32], wasm[PATH_MAX], so[PATH_MAX], vsi[PATH_MAX], cp[2 * PATH_MAX + 8];
  snprintf(wat, sizeof wat, "%s/%s.wat", strcmp(m, "straight") ? CASES : WORK, m);   /* straight: written by straight_wat */
  snprintf(wasm, sizeof wasm, "%s.wasm", m);
  snprintf(so, sizeof so, "%s.so", m);
  snprintf(vsi, sizeof vsi, "%s.vsi", m);
  { char *a[] = {(char *) WASM_TOOLS, "parse", wat, "-o", wasm, 0}; if (run(a, 0, 0, 0) != 0) die(wat, " does not assemble"); }
  /* VS_TEST_NAMED=1: a names file beside the module, so vs-aot builds it named (ModC --names, the object cache): three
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
    int rc = run(a, "native.path", "native.err", 0);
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
  snprintf(cp, sizeof cp, "%s/modc:%s", OUT, JAR);
  { char *a[] = {(char *) JAVA, "-Xss64m", "-cp", cp, "spike.modc.ModI", wasm, vsi, 0};
    char log[PATH_MAX]; snprintf(log, sizeof log, "%s.modi.log", m);
    if (run(a, 0, log, 1) != 0) die("ModI failed on ", wasm); }
}

static void expect(const char *p, char *const argv[]) { /* wasmtime's stdout and exit code */
  char o[PATH_MAX], e[PATH_MAX], r[PATH_MAX];
  snprintf(o, sizeof o, "%s.out", p);
  snprintf(e, sizeof e, "%s.err", p);
  snprintf(r, sizeof r, "%s.rc", p);
  put_int(r, run(argv, o, e, 0));
}
static void check(const char *label, const char *exp, char *const argv[]) {
  char o[PATH_MAX], r[PATH_MAX];
  int rc = run(argv, "got.out", "got.err", 0), want;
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

static void verdict(const char *label, int ok, const char *why) {
  if (ok) { PASS++; printf("  pass  %s\n", label); return; }
  FAIL++;
  if (strlen(FAILED) + strlen(label) + 2 < sizeof FAILED) { strcat(FAILED, " "); strcat(FAILED, label); }
  printf("  FAIL  %s: %s\n", label, why);
}
static int rm_one(const char *p, const struct stat *sb, int f, struct FTW *w) { (void) sb; (void) f; (void) w; return remove(p); }
static void rm_tree(const char *p) { nftw(p, rm_one, 16, FTW_DEPTH | FTW_PHYS); }
static int entry_ending(const char *dir, const char *suffix) { /* does dir hold an entry whose name ends in suffix */
  DIR *d = opendir(dir);
  struct dirent *e;
  int hit = 0;
  size_t k = strlen(suffix);
  if (!d) return 0;
  while (!hit && (e = readdir(d)) != 0) { size_t L = strlen(e->d_name); hit = L > k && !strcmp(e->d_name + L - k, suffix); }
  closedir(d);
  return hit;
}

/* straight: one function of 6,000 statements and no branch, which ModC writes in parts (ModC.java parts): an i32 and an
 * i64 local carried through all of them, a store and a load of what an earlier part stored in each, and halfway a store at
 * the parameter's address — past memory when the program is given an argument, so the trap comes out of a middle part. It
 * prints the two locals and the last word, raw */
static void straight_wat(void) {
  FILE *f = fopen("straight.wat", "w");
  if (!f) die("cannot write ", "straight.wat");
  fputs("(module\n (import \"wasi_snapshot_preview1\" \"fd_write\" (func $w (param i32 i32 i32 i32) (result i32)))\n"
        " (import \"wasi_snapshot_preview1\" \"args_sizes_get\" (func $a (param i32 i32) (result i32)))\n"
        " (memory (export \"memory\") 1)\n (func $long (param $p i32) (result i32) (local $x i32) (local $y i64)\n", f);
  for (int i = 0; i < 6000; i++) {
    fprintf(f, "  (local.set $x (i32.add (i32.mul (local.get $x) (i32.const 31)) (i32.const %d)))\n", i);
    fprintf(f, "  (local.set $y (i64.xor (i64.rotl (local.get $y) (i64.const 7)) (i64.extend_i32_u (local.get $x))))\n");
    fprintf(f, "  (i32.store (i32.const %d) (i32.add (local.get $x) (i32.load (i32.const %d))))\n", 1024 + 4 * i, 1024 + 4 * (i > 900 ? i - 900 : i));
    if (i == 3000) fputs("  (i32.store (local.get $p) (local.get $x))\n", f);
  }
  fprintf(f, "  (i32.store (i32.const 100) (local.get $x)) (i64.store (i32.const 104) (local.get $y))\n"
             "  (i32.store (i32.const 112) (i32.load (i32.const %d))) (i32.load (local.get $p)))\n", 1024 + 4 * 5999);
  fputs(" (func (export \"_start\") (drop (call $a (i32.const 0) (i32.const 4)))\n"
        "  (i32.store (i32.const 116) (call $long (select (i32.const -64) (i32.const 60000) (i32.gt_u (i32.load (i32.const 0)) (i32.const 1)))))\n"
        "  (i32.store (i32.const 8) (i32.const 100)) (i32.store (i32.const 12) (i32.const 20))\n"
        "  (drop (call $w (i32.const 1) (i32.const 8) (i32.const 1) (i32.const 16)))))\n", f);
  fclose(f);
}

/* killed: vs-aot's emit step ended by a signal (JAVA is this executable under the name fake-java-killed, which
 * SIGKILLs itself, as the kernel's OOM killer does to a JVM on a memory-starved machine) names the signal, keeps its
 * log at <key>.killed, NOT at <key>.failed, so the next launch (the real java) builds the module without VS_AOT_RETRY */
static void killed_case(void) {
  /* the smallest module the build takes: one memory, an empty _start (written here: no wasm-tools needed) */
  static const unsigned char mod[] = {0, 'a', 's', 'm', 1, 0, 0, 0, 1, 4, 1, 0x60, 0, 0, 3, 2, 1, 0, 5, 3, 1, 0, 1,
                                      7, 0x13, 2, 6, '_', 's', 't', 'a', 'r', 't', 0, 0, 6, 'm', 'e', 'm', 'o', 'r', 'y',
                                      2, 0, 0x0a, 4, 1, 2, 0, 0x0b};
  char fake[PATH_MAX + 32], cache[PATH_MAX + 32], self[PATH_MAX + 32];
  { FILE *f = fopen("killed.wasm", "wb"); if (!f || fwrite(mod, 1, sizeof mod, f) != sizeof mod) die("cannot write ", "killed.wasm"); fclose(f); }
  snprintf(self, sizeof self, "%s/test-run", OUT);
  snprintf(fake, sizeof fake, "%s/fake-java-killed", WORK);
  remove(fake);
  if (symlink(self, fake) != 0) die("cannot link ", fake);
  snprintf(cache, sizeof cache, "%s/killed-cache", WORK);
  rm_tree(cache);
  mkdir(cache, 0755);
  setenv("VS_AOT_CACHE", cache, 1);
  setenv("VS_AOT_ENDIVE_JAR", JAR, 1);
  setenv("JAVA", fake, 1);
  int rc;
  { char *a[] = {tool("vs-aot"), "--build", "killed.wasm", 0}; rc = run(a, "killed.path", "killed.err", 0); }
  size_t n;
  char *e = slurp("killed.err", &n);
  verdict("killed: exit 72", rc == 72, e ? e : "");
  verdict("killed: names the signal", e && strstr(e, "killed by signal 9"), e ? e : "");
  verdict("killed: kept as .killed, not .failed", !entry_ending(cache, ".failed") && entry_ending(cache, ".killed"), cache);
  free(e);
  setenv("JAVA", JAVA, 1);
  { char *a[] = {tool("vs-aot"), "--build", "killed.wasm", 0}; rc = run(a, "killed.path", "killed.err", 0); }
  e = slurp("killed.err", &n);
  verdict("killed: next launch builds", rc == 0, e ? e : "");
  free(e);
  unsetenv("VS_AOT_CACHE");
  unsetenv("VS_AOT_ENDIVE_JAR");
  rm_tree(cache);
  remove(fake);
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
  { const char *b = strrchr(argv[0], '/'); if (!strcmp(b ? b + 1 : argv[0], "fake-java-killed")) raise(SIGKILL); }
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
  JAVA = env_or("JAVA", "java");
  LIMIT = atoi(env_or("LIMIT", "60"));
  {
    char jp[PATH_MAX + 16];
    size_t n;
    snprintf(jp, sizeof jp, "%s/jar.path", OUT);
    char *j = slurp(jp, &n);
    if (!j) die("no ", "jar.path (aot/build.c writes it)");
    j[strcspn(j, "\r\n")] = 0;
    snprintf(JAR, sizeof JAR, "%s", j);
    free(j);
  }
  mkdir(WORK, 0755);
  if (chdir(WORK) != 0) die("cannot enter ", WORK);
  const char *all[] = {"ops", "ctl", "exn", "atomics", "flag", "traps", "args-exit", "hot-loop", "tablecopy", "multi", "link", "pwrite", "straight", "killed"};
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
    } else if (!strcmp(cs, "killed")) {
      killed_case();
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
