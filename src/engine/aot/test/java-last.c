/*
 * aot/test/java-last.c: the test that A TRANSLATION STARTS NOTHING (vs-aot emit_c, ir_object). Operator, 2026-12-25: "this is
 * VS. It's not Java." The translator is a function in vs-aot (vs-modc.h). Before that day a JVM ran it wherever one was found;
 * for a few hours after, a native program ran it and a JVM stood in for what that one could not do. Neither is left, so
 * what this test held then is now simpler to say: no child process, whatever the module and whatever PATH holds.
 *
 *   cc -Wno-format-truncation -o <aot>/out/java-last-test <aot>/test/java-last.c <aot>/out/vs-modc.o && <aot>/out/java-last-test
 *
 * It plays `java`, `javac`, `modc` and `modi` itself, first on PATH and named by JAVA, JAVAC, JAVA_HOME, VS_AOT_MODC and
 * VS_AOT_MODI: each appends a line to a file when it starts. For a module's C (emit_c) and its register code (ir_object) both:
 *   1. a module: translated, and nothing is started or named;
 *   2. one the translator refuses: exit 72 with its word for why, kept as refused (<key>.failed, the C's), nothing started;
 *   3. a file that is not there and a cache that cannot be written: exit 72, not kept as refused, nothing started;
 *   4. the translation with Java on the machine is the one without it, byte for byte.
 * It prints PASS or FAIL for each check and exits 0 only when none fails.
 */
#define main vs_aot_main
#include "../vs-aot.c"
#undef main

static int FAILS;
static char T[PATH_MAX], SELF[PATH_MAX], LOGF[PATH_MAX * 2], ERRF[PATH_MAX * 2], OUTF[PATH_MAX * 3], KEYD[PATH_MAX * 3];

static void check(int ok, const char *who, const char *how, const char *what) {
  printf("%s %s, %s: %s\n", ok ? "PASS" : "FAIL", who, how, what);
  fflush(stdout);
  if (!ok) FAILS++;
}
static void put(const char *path, const void *b, size_t n, const char *mode) {
  FILE *f = fopen(path, mode);
  if (!f || fwrite(b, 1, n, f) != n || fclose(f) != 0) { perror(path); exit(2); }
}
static int same(const char *a, const char *b) {
  char x[65], y[65];
  return sha_file(a, x) && sha_file(b, y) && !strcmp(x, y);
}
/* one memory and an empty _start; `cut` bytes short of its end */
static void put_module(const char *path, size_t cut) {
  static const unsigned char mod[] = {0, 'a', 's', 'm', 1, 0, 0, 0, 1, 4, 1, 0x60, 0, 0, 3, 2, 1, 0, 5, 3, 1, 0, 1,
                                      7, 0x13, 2, 6, '_', 's', 't', 'a', 'r', 't', 0, 0, 6, 'm', 'e', 'm', 'o', 'r', 'y',
                                      2, 0, 0x0a, 4, 1, 2, 0, 0x0b};
  put(path, mod, sizeof mod - cut, "wb");
}

/* one translation in a child, in a cache of its own; its exit status. how: ok, refuse, gone (no module file) or unwritable
 * (the cache is a file); java: the tools are on the machine */
static int translate(int ir, const char *how, int java) {
  static int nth;
  char cache[PATH_MAX * 2], wasm[PATH_MAX * 2], bin[PATH_MAX * 2];
  int st;
  nth++;
  snprintf(cache, sizeof cache, "%s/%d", T, nth);
  snprintf(LOGF, sizeof LOGF, "%s/%d.started", T, nth);
  snprintf(ERRF, sizeof ERRF, "%s/%d.err", T, nth);
  snprintf(wasm, sizeof wasm, "%s/%s.wasm", T, how);
  snprintf(bin, sizeof bin, "%s/%s", T, java ? "bin" : "nobin");
  if (strcmp(how, "gone")) put_module(wasm, !strcmp(how, "refuse") ? 2 : 0);
  if (!strcmp(how, "unwritable")) put(cache, "", 0, "w");
  put(LOGF, "", 0, "w");
  snprintf(KEYD, sizeof KEYD, "%s/0123456789abcdef", cache);
  snprintf(OUTF, sizeof OUTF, ir ? "%s/%d.vsi" : "%s/%d/0123456789abcdef/c/module.c", T, nth);
  fflush(stdout);
  pid_t c = fork();
  if (c == 0) {
    static const char *const var[][2] = {{"JAVA", "java"}, {"JAVAC", "javac"}, {"VS_AOT_MODC", "modc"}, {"VS_AOT_MODI", "modi"}};
    setenv("VS_AOT_PROGRESS", "0", 1);
    setenv("VS_AOT_CACHE", cache, 1);
    setenv("JL_LOG", LOGF, 1);
    setenv("PATH", bin, 1);
    for (int i = 0; i < 4; i++) {
      char p[PATH_MAX * 3];
      snprintf(p, sizeof p, "%s/%s", bin, var[i][1]);
      if (java) setenv(var[i][0], p, 1); else unsetenv(var[i][0]);
    }
    if (java) setenv("JAVA_HOME", T, 1); else unsetenv("JAVA_HOME");
    if (!freopen(ERRF, "w", stderr)) _exit(98);
    if (ir) {
      char out[4600];
      ir_object(wasm, out, sizeof out);
      _exit(copy_file(out, OUTF) ? 0 : 97);
    }
    emit_c(wasm, 0, cache, KEYD, "the-test-that-a-translation-starts-nothing");
    _exit(access(OUTF, F_OK) ? 97 : 0);
  }
  waitpid(c, &st, 0);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 256;
}
static int nothing_started(void) {
  struct stat st;
  return stat(LOGF, &st) == 0 && st.st_size == 0 && !log_has(ERRF, "Java");
}
static int kept_as(const char *how) {
  char p[PATH_MAX * 4];
  snprintf(p, sizeof p, "%s.%s/build.log", KEYD, how);
  return access(p, F_OK) == 0;
}

int main(int argc, char **argv) {
  static const char *const tool[] = {"java", "javac", "modc", "modi"};
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char p[PATH_MAX * 2], first[PATH_MAX * 3], dir[PATH_MAX];
  (void) argc;
  for (int i = 0; i < 4; i++) if (!strcmp(b, tool[i])) { put(getenv("JL_LOG"), "started\n", 8, "a"); return 1; }
  if (!realpath(argv[0], SELF)) { perror(argv[0]); return 2; }
  self_dir(dir, sizeof dir, argv[0]);   /* <aot>/out/java-last-test */
  *strrchr(dir, '/') = 0;
  setenv("VS_AOT_DIR", dir, 1);
  snprintf(T, sizeof T, "/tmp/java-last.XXXXXX");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  snprintf(p, sizeof p, "%s/nobin", T); mkdir(p, 0755);
  snprintf(p, sizeof p, "%s/bin", T); mkdir(p, 0755);
  for (int i = 0; i < 4; i++) {
    snprintf(p, sizeof p, "%s/bin/%s", T, tool[i]);
    if (symlink(SELF, p) != 0) { perror("symlink"); return 2; }
  }
  for (int ir = 0; ir < 2; ir++) {
    const char *who = ir ? "the register code" : "the C";
    int rc = translate(ir, "ok", 1);
    check(rc == 0, who, "java, javac, modc and modi on PATH", "the module is translated");
    check(nothing_started(), who, "java, javac, modc and modi on PATH", "none is started, and Java is not named");
    snprintf(first, sizeof first, "%s", OUTF);
    rc = translate(ir, "ok", 0);
    check(rc == 0 && same(first, OUTF), who, "none of them on PATH", "the same translation, byte for byte");
    rc = translate(ir, "refuse", 1);
    check(rc == 72 && nothing_started() && log_has(ERRF, "out of bounds"), who, "a module it refuses", "exit 72 and why, nothing started");
    if (!ir) check(kept_as("failed") && !kept_as("tools"), who, "a module it refuses", "kept as refused");
    rc = translate(ir, "gone", 1);
    check(rc != 0 && nothing_started(), who, "a module file that is not there", "it fails and starts nothing");
    if (!ir) check(kept_as("tools") && !kept_as("failed"), who, "a module file that is not there", "not kept as refused");
    rc = translate(ir, "unwritable", 1);
    check(rc != 0 && nothing_started(), who, "a cache that cannot be written", "it fails and starts nothing");
  }
  rm_rf(T);
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
