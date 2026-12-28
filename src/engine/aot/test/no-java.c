/*
 * aot/test/no-java.c: the test that what a launch builds of the user's program starts no Java, though there is one on PATH: one small
 * module (a compile session's), one large one (the seat of its Java classes) and a list of definitions (`vs-aot --records`, the
 * program's own). On 2026-12-27 the third, and in another program the second, fetched the Endive jar and compiled ModC.java with the
 * user's javac inside a first launch (190,214-194,496 ms of its 212,704). A module the native translator has no room for still goes
 * to the Java there is.
 *
 *   cc -Wno-format-truncation -o <aot>/out/no-java-test <aot>/test/no-java.c -lm -lpthread && <aot>/out/no-java-test
 *
 * java, javac and curl are this program under their names, first on PATH: each writes its name down and fails. The native
 * translator is the pack's (<aot>/prebuilt/modc-native/<toolchain id>/<host>); SKIP when the pack has none of this toolchain id.
 * It prints PASS or FAIL for each check and exits 0 only when none fails.
 */
#define main vs_aot_main
#include "../vs-aot.c"
#undef main

static int FAILS;
static char T[PATH_MAX];
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); fflush(stdout); if (!ok) FAILS++; }

/* (module (func (export "f") (result i32) i32.const <n + 128 * more>)), n below 128, more below 64 */
static void module_of(const char *path, int n, int more) {
  unsigned char m[] = {0, 'a', 's', 'm', 1, 0, 0, 0, 1, 5, 1, 0x60, 0, 1, 0x7f, 3, 2, 1, 0, 7, 5, 1, 1, 'f', 0, 0, 10, 7, 1, 5, 0, 0x41, (unsigned char) (n | 0x80), (unsigned char) more, 0x0b};
  FILE *f = fopen(path, "wb");
  if (!f || fwrite(m, 1, sizeof m, f) != sizeof m || fclose(f)) { perror(path); exit(2); }
}
/* the same with `bytes` bytes in a custom section behind it: a module of that size and the same code */
static void large_module_of(const char *path, int n, unsigned bytes) {
  module_of(path, n, 0);
  FILE *f = fopen(path, "ab");
  unsigned len = bytes + 2;   /* the section: its name "p" and the bytes */
  if (!f) { perror(path); exit(2); }
  fputc(0, f);
  for (unsigned v = len; ; v >>= 7) { fputc((int) ((v & 0x7f) | (v > 0x7f ? 0x80 : 0)), f); if (v <= 0x7f) break; }
  fputc(1, f); fputc('p', f);
  for (unsigned i = 0; i < bytes; i++) fputc('x', f);
  if (fclose(f)) { perror(path); exit(2); }
}
static int ends(pid_t c) { int st; waitpid(c, &st, 0); return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st); }
static int started(const char *f) { /* how many of the three were started, each printed */
  char l[300];
  int n = 0;
  FILE *s = fopen(f, "r");
  if (!s) return 0;
  while (fgets(l, sizeof l, s)) { n++; printf("     started: %s", l); }
  fclose(s);
  remove(f);
  return n;
}

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char self[PATH_MAX], here[PATH_MAX], p[PATH_MAX * 2], f[PATH_MAX * 2], tid[65], rhex[65], cache[4096], obj[4600];
  if (!strcmp(b, "java") || !strcmp(b, "javac") || !strcmp(b, "curl")) {
    FILE *s = fopen(getenv("NO_JAVA_STARTED"), "a");
    if (s) { fprintf(s, "%s %s\n", b, argc > 1 ? argv[argc - 1] : ""); fclose(s); }
    return 1;
  }
  if (!strcmp(b, "modc")) { fprintf(stderr, "%s\n", NATIVE_OOM); return 1; }
  if (!getenv("VS_AOT_DIR") && realpath(__FILE__, here)) { /* <aot>/test/no-java.c -> <aot> */
    for (int k = 0; k < 2; k++) { char *s = strrchr(here, '/'); if (s) *s = 0; }
    setenv("VS_AOT_DIR", here, 1);
  }
  snprintf(T, sizeof T, "/tmp/no-java.XXXXXX");
  ssize_t k = readlink("/proc/self/exe", self, sizeof self - 1);
  if (!mkdtemp(T) || k <= 0) { perror("no-java"); return 2; }
  self[k] = 0;
  toolchain_id(tid);
  snprintf(p, sizeof p, "%s/prebuilt/modc-native/%s/" HOST "/modc" EXE_SUFFIX, aot_dir(), tid);
  if (access(p, X_OK)) { printf("SKIP the pack has no native module compiler of toolchain %.12s\n", tid); rm_rf(T); return 0; }
  snprintf(p, sizeof p, "%s/bin", T);
  mkdirs(p);
  const char *names[] = {"java", "javac", "curl"};
  for (int i = 0; i < 3; i++) { snprintf(p, sizeof p, "%s/bin/%s", T, names[i]); if (symlink(self, p)) { perror(p); return 2; } }
  snprintf(p, sizeof p, "%s/bin:%s", T, getenv("PATH"));
  setenv("PATH", p, 1);
  setenv("HOME", T, 1);
  setenv("VS_HOST_CC", "1", 1);
  snprintf(f, sizeof f, "%s/started", T);
  setenv("NO_JAVA_STARTED", f, 1);
  const char *drop[] = {"XDG_CACHE_HOME", "JAVA", "JAVAC", "VS_AOT_MODC", "VS_AOT_CACHE", "VS_AOT_ENDIVE_JAR"};
  for (int i = 0; i < 6; i++) unsetenv(drop[i]);
  cache_dir(cache, sizeof cache);

  char m[3][PATH_MAX * 2];
  for (int i = 0; i < 3; i++) { snprintf(m[i], sizeof m[i], "%s/m%d.wasm", T, i); module_of(m[i], 40 + i, 0); }

  fflush(stdout);
  pid_t c = fork();
  if (!c) { native_object(m[0], obj, sizeof obj, 1); _exit(access(obj, R_OK) ? 3 : 0); }
  check(ends(c) == 0, "one small module is built");
  check(started(f) == 0, "  and no java, javac or curl is started for it");

  char big[2][PATH_MAX * 2];
  for (int i = 0; i < 2; i++) { snprintf(big[i], sizeof big[i], "%s/big%d.wasm", T, i); large_module_of(big[i], 50 + i, 200000); }
  fflush(stdout);
  c = fork();
  if (!c) { native_object(big[0], obj, sizeof obj, 1); _exit(access(obj, R_OK) ? 3 : 0); }
  check(ends(c) == 0, "one module of 200 KB is built");
  check(started(f) == 0, "  and no java, javac or curl is started for it");

  { /* a native translator without the room for it, this program under the name `modc`: the Java there is is asked */
    char dir[PATH_MAX * 2], was[PATH_MAX * 3], now[PATH_MAX * 3];
    snprintf(dir, sizeof dir, "%s/.toolchain/modc-native-%.16s/" HOST, cache, tid);
    snprintf(now, sizeof now, "%s/modc" EXE_SUFFIX, dir); snprintf(was, sizeof was, "%s/modc.kept", dir);
    mkdirs(dir);
    int moved = rename(now, was) == 0;
    if (symlink(self, now)) { perror(now); return 2; }
    fflush(stdout);
    c = fork();
    if (!c) { native_object(big[1], obj, sizeof obj, 1); _exit(0); }
    ends(c);
    check(started(f) > 0, "one too large for the native translator's heap goes to the Java on PATH");
    remove(now);
    if (moved) rename(was, now);
  }

  fflush(stdout);
  recipe_hash(rhex);
  snprintf(p, sizeof p, "%s/lib", T);
  c = fork();
  if (!c) {
    char *paths[2] = {m[1], m[2]}, shas[2][65];
    if (!sha_file(m[1], shas[0]) || !sha_file(m[2], shas[1])) _exit(2);
    records_build(cache, tid, rhex, p, paths, shas, 2);
    robj_store(p);
    _exit(NRSO && RSO[0] && !access(RSO[0], R_OK) ? 0 : 3);
  }
  check(ends(c) == 0, "a list of definitions is built as one library");
  check(started(f) == 0, "  and no java, javac or curl is started for it");

#ifdef RECORDS_A_FILE
  { /* 150 definitions by several translators at once: the files one makes of the whole list */
    enum { MANY = 150 };
    char *paths[MANY], one[PATH_MAX * 2], two[PATH_MAX * 2], tmp[PATH_MAX * 2], list[PATH_MAX * 2], log[PATH_MAX * 2], a[65], z[65];
    int same = 0, killed = 0;
    snprintf(one, sizeof one, "%s/one", T); snprintf(two, sizeof two, "%s/two", T); snprintf(tmp, sizeof tmp, "%s/parts", T);
    snprintf(list, sizeof list, "%s/all", T); snprintf(log, sizeof log, "%s/log", T);
    mkdirs(one); mkdirs(two); mkdirs(tmp);
    FILE *l = fopen(list, "w");
    if (!l) { perror(list); return 2; }
    for (int i = 0; i < MANY; i++) {
      char q[PATH_MAX * 2];
      snprintf(q, sizeof q, "%s/d%d.wasm", T, i);
      paths[i] = xstrdup(q);
      module_of(q, i % 128, i / 128);
      fprintf(l, "%s\n", q);
    }
    fclose(l);
    snprintf(p, sizeof p, "%s/prebuilt/modc-native/%s/" HOST "/modc" EXE_SUFFIX, aot_dir(), tid);
    char *av[] = {p, "--records", list, one, 0};
    setenv("VS_AOT_JOBS", "3", 1);
    int ok = run(av, log, 1) && records_native(p, tmp, two, paths, MANY, log, &killed);
    for (int k = 0; k < 4; k++) {
      char q[PATH_MAX * 3], w[PATH_MAX * 3];
      snprintf(q, sizeof q, "%s/r%03d.c", one, k); snprintf(w, sizeof w, "%s/r%03d.c", two, k);
      if (k == 3) same += !exists(q) && !exists(w); else same += sha_file(q, a) && sha_file(w, z) && !strcmp(a, z);
    }
    check(ok && same == 4, "150 definitions by three translators at once: the same three files as by one");
    paths[77] = "/nowhere.wasm";
    check(!records_native(p, tmp, two, paths, MANY, log, &killed), "one of them fails: the whole list has failed");
  }
#endif
  rm_rf(T);
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
