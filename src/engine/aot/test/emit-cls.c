/*
 * aot/test/emit-cls.c: the test of THE CLASSES' PUBLISH (vs-aot publish_dir, used by emit_c for the emitter's classes
 * and by the translator for ModI's). A classes directory is published when its marker class is missing, never only
 * when the directory is missing: on 2026-12-12 an EMPTY ~/.cache/vs/aot/.toolchain/emit-c-<src> (7:23-11:18 PM ET)
 * made every build compile ModC, skip the rename because the directory existed, drop the classes, and fail with
 * "Could not find or load main class spike.modc.ModC" (rc 72 on every vs test and tool).
 *
 *   cc -Wno-format-truncation -o <aot>/out/emit-cls-test <aot>/test/emit-cls.c && <aot>/out/emit-cls-test
 *
 * Checks:
 *   1. publish_dir over no directory, an empty one, a partial one (entries, no marker) and a published one (marker
 *      kept as it was, the fresh copy dropped), leaving no tmp or .stale directory behind;
 *   2. emit_c with the emitter's classes directory pre-made EMPTY, JAVA set to this program as fake-java (it answers
 *      as ModC does when spike/modc/ModC.class is on its class path, and as the JVM did on 2026-12-12 when it is not):
 *      the build passes, the C is published under <key>/c, no <key>.failed is kept, and the class is in the
 *      directory. Check 2 needs the pinned Endive jar (VS_AOT_ENDIVE_JAR, or the one aot/build fetched into the cache)
 *      and javac, and is skipped without the jar.
 *
 * It prints PASS, FAIL or SKIP for each check and exits 0 only when none fails.
 */
#define main vs_aot_main
#include "../vs-aot.c"
#undef main

static int FAILS;
static char T[PATH_MAX];

static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); fflush(stdout); if (!ok) FAILS++; }
static int has_text(const char *path, const char *text) {
  char b[256] = {0};
  FILE *f = fopen(path, "r");
  if (!f) return 0;
  size_t n = fread(b, 1, sizeof b - 1, f);
  fclose(f);
  b[n] = 0;
  return !strcmp(b, text);
}
static int count_prefix(const char *dir, const char *prefix) { /* entries of dir whose name starts with prefix */
  DIR *d = opendir(dir);
  struct dirent *e;
  int n = 0;
  if (!d) return -1;
  while ((e = readdir(d)) != 0) if (!strncmp(e->d_name, prefix, strlen(prefix))) n++;
  closedir(d);
  return n;
}
static void fresh_tmp(const char *tmp, const char *text) { /* a freshly compiled classes dir: spike/modc/M.class */
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/spike/modc", tmp);
  mkdirs(p);
  snprintf(p, sizeof p, "%s/spike/modc/M.class", tmp);
  put(p, text);
}
static int fake_java(int argc, char **argv) { /* ModC when its class is on the class path, else the JVM's refusal */
  const char *cp = 0, *out = 0;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "-cp") && i + 1 < argc) cp = argv[i + 1];
    if (!strcmp(argv[i], "spike.modc.ModC") && i + 2 < argc) out = argv[i + 2];
  }
  char cls[PATH_MAX * 2], p[PATH_MAX * 3];
  snprintf(cls, sizeof cls, "%s", cp ? cp : "");
  char *sep = strchr(cls, ':');
  if (sep) *sep = 0;
  snprintf(p, sizeof p, "%s/spike/modc/ModC.class", cls);
  if (!out || access(p, R_OK) != 0) {
    fprintf(stderr, "Error: Could not find or load main class spike.modc.ModC\n");
    return 1;
  }
  put(out, "/* fake-java: the universal C */\n");
  return 0;
}
static const char *find_jar(void) {
  static char p[PATH_MAX * 2];
  const char *e = getenv("VS_AOT_ENDIVE_JAR"), *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  if (e && *e && access(e, R_OK) == 0) return e;
  if (x && *x) { snprintf(p, sizeof p, "%s/vs/aot/.toolchain/lib/" JAR_NAME, x); if (access(p, R_OK) == 0) return p; }
  if (h && *h) { snprintf(p, sizeof p, "%s/.cache/vs/aot/.toolchain/lib/" JAR_NAME, h); if (access(p, R_OK) == 0) return p; }
  return 0;
}

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char self[PATH_MAX], here[PATH_MAX];
  (void) argc;
  if (!strcmp(b, "fake-java")) return fake_java(argc, argv);
  if (!getenv("VS_AOT_DIR") && realpath(__FILE__, here)) { /* <aot>/test/emit-cls.c -> <aot> */
    for (int k = 0; k < 2; k++) { char *s = strrchr(here, '/'); if (s) *s = 0; }
    setenv("VS_AOT_DIR", here, 1);
  }
  snprintf(T, sizeof T, "/tmp/emit-cls.XXXXXX");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  ssize_t k = readlink("/proc/self/exe", self, sizeof self - 1);
  if (k <= 0) { perror("readlink"); return 2; }
  self[k] = 0;

  /* 1. publish_dir */
  {
    char dir[PATH_MAX * 2], tmp[PATH_MAX * 2], mk[PATH_MAX * 3], p[PATH_MAX * 3];
    snprintf(dir, sizeof dir, "%s/cls", T);
    snprintf(tmp, sizeof tmp, "%s/cls.tmp.1", T);
    snprintf(mk, sizeof mk, "%s/spike/modc/M.class", dir);

    fresh_tmp(tmp, "new");
    check(publish_dir(tmp, dir, mk) && has_text(mk, "new") && !exists(tmp), "no directory: the fresh classes are published");

    rm_rf(dir); mkdir(dir, 0755); fresh_tmp(tmp, "new");
    check(publish_dir(tmp, dir, mk) && has_text(mk, "new") && !exists(tmp),
          "an EMPTY directory (2026-12-12): the fresh classes take its place");

    rm_rf(dir); snprintf(p, sizeof p, "%s/spike", dir); mkdirs(p);
    snprintf(p, sizeof p, "%s/junk", dir); put(p, "half a compile");
    fresh_tmp(tmp, "new");
    int ok = publish_dir(tmp, dir, mk);
    check(ok && has_text(mk, "new") && !exists(p) && !exists(tmp),
          "a partial directory (entries, no marker): moved aside, the fresh classes published, the junk gone");
    check(count_prefix(T, "cls.stale.") == 0, "no .stale directory is left behind");

    fresh_tmp(tmp, "newer");
    check(publish_dir(tmp, dir, mk) && has_text(mk, "new") && !exists(tmp),
          "a published directory (marker present): kept as it was, the fresh copy dropped");
  }

  /* 2. emit_c over an empty classes directory */
  {
    const char *jar = find_jar();
    if (!jar) printf("SKIP emit_c over an empty classes directory (no pinned Endive jar found: set VS_AOT_ENDIVE_JAR)\n");
    else {
      char fj[PATH_MAX * 2], cache[PATH_MAX * 2], keydir[PATH_MAX * 3], wasm[PATH_MAX * 2], errf[PATH_MAX * 2],
           modc[PATH_MAX * 2], enc[4400], a[65], e[65], both[200], srchex[65], cls[PATH_MAX * 3], p[PATH_MAX * 4];
      snprintf(modc, sizeof modc, "%s/../emit-c/spike/modc/ModC.java", aot_dir());
      encoding_patch(enc, sizeof enc);
      if (!sha_file(modc, a) || !sha_file(enc, e)) { check(0, "the emitter's sources are readable"); goto done; }
      snprintf(both, sizeof both, "%s\n%s\n", a, e);
      sha_str(both, srchex);
      snprintf(fj, sizeof fj, "%s/fake-java", T);
      if (symlink(self, fj) != 0) { perror("symlink"); return 2; }
      snprintf(cache, sizeof cache, "%s/cache", T);
      snprintf(keydir, sizeof keydir, "%s/0123456789abcdef", cache);
      snprintf(wasm, sizeof wasm, "%s/m.wasm", T);
      snprintf(errf, sizeof errf, "%s/emit.err", T);
      snprintf(cls, sizeof cls, "%s/.toolchain/emit-c-%.16s", cache, srchex);
      mkdirs(cls);                                   /* the wedge: the classes' directory exists, empty */
      put(wasm, "\\0asm stub\n");
      fflush(stdout);
      pid_t c = fork();
      if (c == 0) {
        setenv("VS_AOT_ENDIVE_JAR", jar, 1);
        setenv("JAVA", fj, 1);
        unsetenv("VS_AOT_MODC");
        if (!freopen(errf, "w", stderr)) _exit(98);
        emit_c(wasm, 0, cache, keydir, "test-toolchain");
        _exit(0);
      }
      int st;
      waitpid(c, &st, 0);
      check(WIFEXITED(st) && WEXITSTATUS(st) == 0, "emit_c over an empty classes directory passes (exit 0, was 72)");
      snprintf(p, sizeof p, "%s/c/module.c", keydir);
      check(access(p, F_OK) == 0, "the universal C is published under <key>/c");
      snprintf(p, sizeof p, "%s.failed", keydir);
      check(access(p, F_OK) != 0, "no <key>.failed is kept");
      snprintf(p, sizeof p, "%s/spike/modc/ModC.class", cls);
      check(access(p, F_OK) == 0, "the emitter's class is in its directory");
    }
  }
done:
  rm_rf(T);
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
