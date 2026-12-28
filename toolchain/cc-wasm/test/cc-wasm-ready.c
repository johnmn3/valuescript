/*
 * toolchain/cc-wasm/test/cc-wasm-ready.c: an install's step (cc-wasm-boot --prepare) lays the module precompiled at the factory, and
 * the compile after it compiles no module. MEASURED before (2026-12-27, a pack's first `vs run`, 4 cores): wasmtime compiled it
 * inside the launch, 27.7 s of 212.7 s. This binary is cc-wasm-boot.c with stand-ins for curl, gzip, tar and wasmtime (this file under
 * those names), as in cc-wasm-prepare-once.c.
 *
 *   cc -O2 -o <out>/ready toolchain/cc-wasm/test/cc-wasm-ready.c && <out>/ready
 *
 * PASS/FAIL a check; exit 0 only when all pass. SKIP where pin.h has no precompiled module for the host.
 */
#include <string.h>
#include <time.h>
static int digest(const char *s);
static int cmp_(const char *a, const char *b) { return digest(b) ? digest(b) == 2 : strcmp(a, b); }
#define strcmp(a, b) cmp_(a, b)
#include "../cc-wasm-boot.c"
#undef strcmp
static int digest(const char *s) {
  if (strlen(s) != 64 || strspn(s, "0123456789abcdef") != 64) return 0;
#ifdef CC_WASM_PIN_READY
  if (getenv("READY_BAD") && !memcmp(s, CC_WASM_PIN_READY_SHA256, 64)) return 2;
#endif
  return 1;
}

static int put(const char *f, const char *t, const char *mode) { FILE *o = fopen(f, mode); if (!o) return 1; fputs(t, o); return fclose(o) != 0; }
static int stand_in(const char *me, int n, char **a) {
  const char *out = 0, *last = a[n - 1];
  char log[PATH_MAX];
  for (int i = 1; i + 1 < n; i++) if (!strcmp(a[i], "-o")) out = a[i + 1];
  snprintf(log, sizeof log, "%s/log", getenv("READY_DIR"));
  if (!strcmp(me, "curl")) {
    const char *b = strrchr(last, '/');
    if (strstr(last, ".gz.0") && getenv("READY_SLOW")) sleep((unsigned) atoi(getenv("READY_SLOW")));
    if (strstr(last, ".cwasm.gz.")) put(log, strstr(last, ".gz.0") ? "part0\n" : "part1\n", "a");
    return b && strstr(last, ".cwasm.gz.") && getenv("READY_NONE") ? 22 : put(out, strstr(last, ".gz.1") ? "two" : "one", "w");
  }
  if (!strcmp(me, "gzip")) {   /* what it was handed, so that both parts are seen in what comes out */
    char b[64] = "";
    FILE *f = fopen(last, "r");
    if (f) { size_t k = fread(b, 1, sizeof b - 1, f); b[k] = 0; fclose(f); }
    fputs(b, stdout);
    return 0;
  }
  if (strcmp(me, "wasmtime")) return 0;
  if (n == 2 && !strcmp(a[1], "--version")) { printf("wasmtime %s (0 2026)\n", getenv("READY_WASMTIME")); return 0; }
  put(log, !strcmp(a[1], "compile") ? "compile\n" : "run\n", "a");
  return !strcmp(a[1], "compile") ? put(out, "made here", "w") : 0;
}
static int FAILS;
static void check(const char *what, const char *want, const char *dir, const char *home, const char *cwasm) {
  char f[PATH_MAX], b[256] = "", c[64] = "";
  snprintf(f, sizeof f, "%s/log", dir);
  FILE *i = fopen(f, "r");
  if (i) { size_t k = fread(b, 1, sizeof b - 1, i); b[k] = 0; fclose(i); unlink(f); }
  snprintf(f, sizeof f, "cat %s/vs/cc-wasm/*.cwasm 2>/dev/null; ls %s/vs/cc-wasm | grep -c 'part[0-9]*'", home, home);
  char path[PATH_MAX]; snprintf(path, sizeof path, "%s", getenv("PATH")); setenv("PATH", "/usr/bin:/bin", 1);
  FILE *p = popen(f, "r");
  if (p) { size_t k = fread(c, 1, sizeof c - 1, p); c[k] = 0; pclose(p); }
  setenv("PATH", path, 1);
  char exp[64]; snprintf(exp, sizeof exp, "%s0\n", cwasm);
  int ok = !strcmp(b, want) && !strcmp(c, exp);
  for (char *q = b; *q; q++) if (*q == '\n') *q = ' ';
  for (char *q = c; *q; q++) if (*q == '\n') *q = ' ';
  printf("%s %s: asked for: %s; the module: %s\n", ok ? "PASS" : "FAIL", what, b, c);
  if (!ok) FAILS++;
}
static int roles(int n, char **a) {
  const char *me = strrchr(a[0], '/') ? strrchr(a[0], '/') + 1 : a[0];
  if (getenv("READY_DIR") && strcmp(me, "boot")) return stand_in(me, n, a);
#ifndef CC_WASM_PIN_READY
  printf("SKIP no precompiled module is pinned for this host\n");
  return 0;
#else
  char self[PATH_MAX], dir[] = "/tmp/cc-ready-XXXXXX", p[PATH_MAX], h[PATH_MAX];
  if (!realpath(a[0], self) || !mkdtemp(dir)) return 2;
  const char *names[] = {"boot", "curl", "gzip", "tar", "wasmtime"};
  for (int i = 0; i < 5; i++) { snprintf(p, sizeof p, "%s/%s", dir, names[i]); if (symlink(self, p) != 0) return 2; }
  setenv("READY_DIR", dir, 1); setenv("PATH", dir, 1); setenv("VS_CC_WASM_URL", "file:///none", 1);
  unsetenv("WASMTIME"); unsetenv("WASMTIME_BIN"); unsetenv("VS_CC_WASM"); unsetenv("VS_CC_WASM_PRECOMPILED");
  snprintf(p, sizeof p, "%s/boot", dir);
  char *prep[] = {p, "--prepare", 0}, *use[] = {p, "--version", 0};
  static const struct { const char *what, *wasmtime, *set, *want, *mod, *then, *thenmod; } T[] = {
    {"the install", CC_WASM_PIN_READY_WASMTIME, 0, "part0\npart1\n", "onetwo", "run\n", "onetwo"},
    {"with another wasmtime", "99.0.0", 0, "", "", "compile\nrun\n", "made here"},
    {"with a longer version of the same start", CC_WASM_PIN_READY_WASMTIME "1", 0, "", "", "compile\nrun\n", "made here"},
    {"with a file of another digest", CC_WASM_PIN_READY_WASMTIME, "READY_BAD", "part0\npart1\n", "", "compile\nrun\n", "made here"},
    {"where the file cannot be had", CC_WASM_PIN_READY_WASMTIME, "READY_NONE", "part0\n", "", "compile\nrun\n", "made here"}};
  for (int i = 0; i < 5; i++) {
    char w[200];
    snprintf(h, sizeof h, "%s/h%d", dir, i); setenv("XDG_CACHE_HOME", h, 1); setenv("READY_WASMTIME", T[i].wasmtime, 1);
    if (T[i].set) setenv(T[i].set, "1", 1);
    if (!spawn_quiet(prep)) { printf("FAIL %s: exit\n", T[i].what); FAILS++; }
    check(T[i].what, T[i].want, dir, h, T[i].mod);
    if (T[i].set) unsetenv(T[i].set);
    snprintf(w, sizeof w, "%s, then a compile", T[i].what);
    if (!spawn_quiet(use)) { printf("FAIL %s: exit\n", w); FAILS++; }
    check(w, T[i].then, dir, h, T[i].thenmod);
  }
  snprintf(h, sizeof h, "%s/h9", dir); setenv("XDG_CACHE_HOME", h, 1); setenv("READY_WASMTIME", CC_WASM_PIN_READY_WASMTIME, 1);
  if (!spawn_quiet(use)) { printf("FAIL no install before: exit\n"); FAILS++; }
  check("a compile with no install before", "compile\nrun\n", dir, h, "made here");
  /* beside a program's start: the command returns at once, a compile that comes meanwhile waits for it */
  char *behind[] = {p, "--prepare-behind", 0};
  struct timespec a0, b0;
  snprintf(h, sizeof h, "%s/h10", dir); setenv("XDG_CACHE_HOME", h, 1); setenv("READY_SLOW", "2", 1);
  clock_gettime(CLOCK_MONOTONIC, &a0);
  int st = spawn_quiet(behind);
  clock_gettime(CLOCK_MONOTONIC, &b0);
  int soon = b0.tv_sec - a0.tv_sec < 1 || (b0.tv_sec - a0.tv_sec == 1 && b0.tv_nsec < a0.tv_nsec);
  printf("%s behind: the command returns before the fetch ends\n", st && soon ? "PASS" : "FAIL");
  if (!st || !soon) FAILS++;
  if (!spawn_quiet(use)) { printf("FAIL a compile meanwhile: exit\n"); FAILS++; }
  check("behind, a compile meanwhile", "part0\npart1\nrun\n", dir, h, "onetwo");
  snprintf(h, sizeof h, "%s/h10/vs/cc-wasm/prepared", dir);
  printf("%s behind: the stamp stands\n", access(h, F_OK) == 0 ? "PASS" : "FAIL");
  if (access(h, F_OK) != 0) FAILS++;
  /* what fails is said on the launch's stderr, and nothing hangs: a file that cannot be had, a transfer that never ends */
  for (int i = 0; i < 2; i++) {
    char cmd[PATH_MAX * 2 + 200], said[600] = "", w[100];
    struct timespec t0, t1;
    snprintf(h, sizeof h, "%s/h%d", dir, 11 + i); setenv("XDG_CACHE_HOME", h, 1); setenv("READY_SLOW", i ? "100" : "0", 1);
    if (!i) setenv("READY_NONE", "1", 1); else { unsetenv("READY_NONE"); setenv("VS_CC_WASM_PREPARE_S", "3", 1); }
    snprintf(cmd, sizeof cmd, "%s --prepare-behind 2>&1; %s --version > /dev/null 2>&1", p, p);
    clock_gettime(CLOCK_MONOTONIC, &t0);
    char *a[] = {"/bin/sh", "-c", cmd, 0};
    char f[PATH_MAX]; snprintf(f, sizeof f, "%s/said", dir);
    spawn_to(a, f);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    FILE *s = fopen(f, "r"); if (s) { said[fread(said, 1, sizeof said - 1, s)] = 0; fclose(s); }
    int ok = strstr(said, i ? "took too long" : "could not be laid") && !strchr(strchr(said, '\n') + 1, '\n') && t1.tv_sec - t0.tv_sec < 20;
    snprintf(w, sizeof w, "behind, %s", i ? "a transfer that never ends" : "a file that cannot be had");
    printf("%s %s: said: %s", ok ? "PASS" : "FAIL", w, *said ? said : "nothing\n");
    if (!ok) FAILS++;
    snprintf(w + strlen(w), sizeof w - strlen(w), ", the compile");
    check(w, i ? "compile\nrun\n" : "part0\ncompile\nrun\n", dir, h, "made here");
  }
  return FAILS != 0;
#endif
}
/* before cc-wasm-boot's own main, which runs only under the name boot */
__attribute__((constructor)) static void first(int n, char **a) {
  size_t l = strlen(a[0]);
  if (l < 5 || strcmp(a[0] + l - 5, "/boot")) { int r = roles(n, a); fflush(stdout); _exit(r); }
}
