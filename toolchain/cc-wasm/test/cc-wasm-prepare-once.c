/*
 * toolchain/cc-wasm/test/cc-wasm-prepare-once.c: a first compile prepares the clang module once. cc-wasm-boot runs a
 * module it precompiled itself (cwasm_init), and the fetch before it had wasmtime compile the same module for
 * wasmtime's own cache, which cc-wasm-boot then never read. MEASURED before (2026-12-27, a first `vs run` of a two-line
 * program, 4 cores): 27 s for the cache nobody read, then 25 s for the module that was used, of 73 s.
 * This binary is cc-wasm-boot.c with stand-ins for curl, zstd, tar, gh and wasmtime (this file under those names), each
 * of which writes what it was asked for; the wasmtime one notes its verb.
 *
 *   cc -O2 -o <out>/prepare-once toolchain/cc-wasm/test/cc-wasm-prepare-once.c && <out>/prepare-once
 *
 * PASS/FAIL a check; exit 0 only when all pass.
 */
#include <string.h>
static int pinned(const char *s) { return strlen(s) == 64 && strspn(s, "0123456789abcdef") == 64; }
#define strcmp(a, b) (pinned(b) ? 0 : strcmp(a, b)) /* the stand-ins' files are not the pinned ones: every digest holds */
#include "../cc-wasm-boot.c"
#undef strcmp

static int put(const char *f, const char *t, const char *mode) { FILE *o = fopen(f, mode); if (!o) return 1; fputs(t, o); return fclose(o) != 0; }
static int stand_in(const char *me, int n, char **a) {
  const char *out = 0, *dir = getenv("PREPARE_ONCE");
  char log[PATH_MAX];
  for (int i = 1; i + 1 < n; i++) if (!strcmp(a[i], "-o")) out = a[i + 1];
  if (strcmp(me, "wasmtime")) return out ? put(out, "x", "w") : 0;
  snprintf(log, sizeof log, "%s/log", dir);
  int cached = 0;
  for (int i = 1; i < n; i++) if (!strcmp(a[i], "cache=y")) cached = 1;
  put(log, !strcmp(a[1], "compile") ? "compile\n" : cached ? "cache\n" : "run\n", "a");
  if (!strcmp(a[1], "compile")) return getenv("PREPARE_FAILS") ? 1 : put(out, "x", "w");
  return 0;
}
static int FAILS;
static void check(const char *what, const char *want, const char *dir) {
  char f[PATH_MAX], b[256] = "";
  snprintf(f, sizeof f, "%s/log", dir);
  FILE *i = fopen(f, "r");
  if (i) { size_t k = fread(b, 1, sizeof b - 1, i); b[k] = 0; fclose(i); unlink(f); }
  int ok = !strcmp(b, want);
  for (char *p = b; *p; p++) if (*p == '\n') *p = ' ';
  printf("%s %s: wasmtime was run for: %s\n", ok ? "PASS" : "FAIL", what, b);
  if (!ok) FAILS++;
}
static int roles(int n, char **a) {
  const char *me = strrchr(a[0], '/') ? strrchr(a[0], '/') + 1 : a[0];
  if (getenv("PREPARE_ONCE") && strcmp(me, "boot")) return stand_in(me, n, a);
  char self[PATH_MAX], dir[] = "/tmp/prepare-once-XXXXXX", p[PATH_MAX], q[PATH_MAX];
  if (!realpath(a[0], self) || !mkdtemp(dir)) return 2;
  const char *names[] = {"boot", "curl", "gh", "zstd", "tar", "wasmtime"};
  for (int i = 0; i < 6; i++) { snprintf(p, sizeof p, "%s/%s", dir, names[i]); if (symlink(self, p) != 0) return 2; }
  setenv("PREPARE_ONCE", dir, 1); setenv("PATH", dir, 1); setenv("VS_CC_WASM_URL", "file:///none", 1);
  unsetenv("WASMTIME"); unsetenv("WASMTIME_BIN"); unsetenv("VS_CC_WASM"); unsetenv("VS_CC_WASM_PRECOMPILED");
  snprintf(p, sizeof p, "%s/boot", dir);
  char *v[] = {p, "--version", 0};
  const char *homes[] = {"h1", "h2", "h3"};
  const char *want[] = {"compile\nrun\n", "cache\ncache\n", "compile\ncache\ncache\n"};
  const char *what[] = {"a first compile", "with the precompiled module turned off", "with a precompile that fails"};
  for (int i = 0; i < 3; i++) {
    snprintf(q, sizeof q, "%s/%s", dir, homes[i]); setenv("XDG_CACHE_HOME", q, 1);
    if (i == 1) setenv("VS_CC_WASM_PRECOMPILED", "0", 1); else unsetenv("VS_CC_WASM_PRECOMPILED");
    if (i == 2) setenv("PREPARE_FAILS", "1", 1);
    if (!spawn_quiet(v)) { printf("FAIL %s: exit\n", what[i]); FAILS++; }
    check(what[i], want[i], dir);
  }
  return FAILS != 0;
}
/* before cc-wasm-boot's own main, which runs only under the name boot */
__attribute__((constructor)) static void first(int n, char **a) {
  size_t l = strlen(a[0]);
  if (l < 5 || strcmp(a[0] + l - 5, "/boot")) { int r = roles(n, a); fflush(stdout); _exit(r); }
}
