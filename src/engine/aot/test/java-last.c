/*
 * aot/test/java-last.c: the test of WHICH TRANSLATOR RUNS (vs-aot native_translator, native_modi). operator, 2026-12-25: "this is
 * VS. It's not Java." A JVM is a fallback a person chooses, never part of a normal compile. Until that day the native
 * translators ran only where no Java was found, so a machine with Java started a JVM for every module.
 *
 *   cc -Wno-format-truncation -o <aot>/out/java-last-test <aot>/test/java-last.c && <aot>/out/java-last-test
 *
 * It plays every tool itself, by the name it is started under: `modc` and `modi`, the pack's native translators, put where the
 * cache keeps them; `java` and `javac`, first on PATH and named by JAVA, JAVAC and JAVA_HOME. Each appends a line to a file when
 * it starts. For ModC (emit_c) and ModI (ir_object) both:
 *   1. a native translator that works: it runs, once, and no Java starts, whatever PATH, JAVA and JAVA_HOME hold, for a small
 *      module and for one as large as it is known to hold;
 *   2. one that refuses the module: Java is not asked, it would refuse it too;
 *   3. a module as large as one it could not hold (operator, 2026-12-26: only those): Java does it at once, and stderr says so and why;
 *      one between the two sizes: the native one is tried, Java does it when its heap runs out; without Java the native one is tried,
 *      and when it fails the message names the way without Java first;
 *   4. one that crashes, or is out of its heap, on a module of a size it holds: Java is not started, the build fails and says so;
 *      one that cannot be started on this machine: Java does the module, and stderr says so; without Java the build fails;
 *   5. no native translator (an edited one, a host without a pack): Java does the module, and stderr says so and why.
 * Check 5 and what Java does itself need the pinned Endive jar's file (VS_AOT_ENDIVE_JAR or the cache's): skipped without it.
 * It prints PASS, FAIL or SKIP for each check and exits 0 only when none fails.
 */
#define main vs_aot_main
#include "../vs-aot.c"
#undef main

static int FAILS;
static char T[PATH_MAX], SELF[PATH_MAX];

static void check(int ok, const char *who, const char *how, const char *what) {
  printf("%s %s, %s: %s\n", ok ? "PASS" : "FAIL", who, how, what);
  fflush(stdout);
  if (!ok) FAILS++;
}
static void put(const char *path, const char *text, const char *mode) {
  FILE *f = fopen(path, mode);
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static int lines_of(const char *path, const char *word) { /* the file's lines that are this word */
  FILE *f = fopen(path, "r");
  char l[256];
  int n = 0;
  while (f && fgets(l, sizeof l, f)) { l[strcspn(l, "\n")] = 0; if (!strcmp(l, word)) n++; }
  if (f) fclose(f);
  return n;
}

/* one of the tools: what it was started as goes to $JL_LOG, how the native ones end is $JL_HOW */
static int tool(const char *name, int argc, char **argv) {
  const char *how = getenv("JL_HOW"), *out = 0;
  char line[64];
  snprintf(line, sizeof line, "%s\n", name);
  put(getenv("JL_LOG"), line, "a");
  if (!strcmp(name, "javac")) { /* the classes: the marker of each, under -d */
    for (int i = 1; i + 1 < argc; i++) if (!strcmp(argv[i], "-d")) {
      char d[PATH_MAX * 2], p[PATH_MAX * 3];
      snprintf(d, sizeof d, "%s/spike/modc", argv[i + 1]);
      mkdirs(d);
      snprintf(p, sizeof p, "%s/ModC.class", d); put(p, "x", "w");
      snprintf(p, sizeof p, "%s/ModI.class", d); put(p, "x", "w");
    }
    return 0;
  }
  if (!strcmp(name, "java")) {
    for (int i = 1; i + 2 < argc; i++) if (!strncmp(argv[i], "spike.modc.Mod", 14)) out = argv[i + 2];
  } else {
    if (!strcmp(how, "refuse")) { fprintf(stderr, "Exception: a module it does not take\n\tat spike.modc.Mod.main\n"); abort(); }
    if (!strcmp(how, "heap")) { fprintf(stderr, NATIVE_OOM "\n"); abort(); }
    if (!strcmp(how, "crash")) raise(SIGSEGV);
    out = argc > 2 ? argv[2] : 0;
  }
  if (!out) return 1;
  put(out, "/* a translation */\n", "w");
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

static double SIZE_MB;   /* the next modules' size; 0: a few bytes. The file is a hole: nothing is written */
static char LOGF[PATH_MAX * 2], ERRF[PATH_MAX * 2], OUTF[PATH_MAX * 3];
/* one module through ModC (modi 0) or ModI (1), in a cache of its own, in a child; its exit status. how: ok, refuse, heap,
 * crash, unstartable (a native translator this machine does not run) or none (there is none); java: Java is on the machine */
static int translate(int modi, const char *how, int java, const char *jar) {
  static int nth;
  char cache[PATH_MAX * 2], dir[PATH_MAX * 3], tool_at[PATH_MAX * 4], wasm[PATH_MAX * 2], bin[PATH_MAX * 2], id[65], text[64];
  char **srcs;
  int n, st;
  nth++;
  snprintf(cache, sizeof cache, "%s/%d", T, nth);
  snprintf(LOGF, sizeof LOGF, "%s/%d.started", T, nth);
  snprintf(ERRF, sizeof ERRF, "%s/%d.err", T, nth);
  snprintf(wasm, sizeof wasm, "%s/%d.wasm", T, nth);
  snprintf(bin, sizeof bin, "%s/%s", T, java ? "bin" : "nobin");
  snprintf(text, sizeof text, "module %d\n", nth);
  put(wasm, text, "w");
  if (SIZE_MB > 0 && truncate(wasm, (off_t) (SIZE_MB * 1e6)) != 0) { perror(wasm); exit(2); }
  put(LOGF, "", "w");
  if (modi) translator_id(id, &srcs, &n); else snprintf(id, sizeof id, "the-test-of-which-translator-runs");
  if (strcmp(how, "none")) {
    snprintf(dir, sizeof dir, "%s/.toolchain/%s-native-%.16s/" HOST, cache, modi ? "modi" : "modc", id);
    mkdirs(dir);
    snprintf(tool_at, sizeof tool_at, "%s/%s", dir, modi ? "modi" : "modc");
    if (!strcmp(how, "unstartable")) { put(tool_at, "\177ELF of another machine", "w"); chmod(tool_at, 0755); }
    else if (symlink(SELF, tool_at) != 0) { perror("symlink"); exit(2); }
  }
  snprintf(OUTF, sizeof OUTF, "%s/0123456789abcdef/c/module.c", cache);
  fflush(stdout);
  pid_t c = fork();
  if (c == 0) {
    const char *off[] = {"VS_AOT_MODC", "VS_AOT_MODI", "VS_AOT_STORE", "JAVA", "JAVAC", "JAVA_HOME", 0};
    for (int i = 0; off[i]; i++) unsetenv(off[i]);
    setenv("VS_AOT_PROGRESS", "0", 1);
    setenv("VS_AOT_CACHE", cache, 1);
    setenv("JL_LOG", LOGF, 1);
    setenv("JL_HOW", how, 1);
    setenv("PATH", bin, 1);
    if (java) {
      char j[PATH_MAX * 3];
      snprintf(j, sizeof j, "%s/java", bin); setenv("JAVA", j, 1);
      snprintf(j, sizeof j, "%s/javac", bin); setenv("JAVAC", j, 1);
      setenv("JAVA_HOME", T, 1);
    }
    if (jar) setenv("VS_AOT_ENDIVE_JAR", jar, 1);
    if (!freopen(ERRF, "w", stderr)) _exit(98);
    if (modi) {
      char out[4600];
      ir_object(wasm, out, sizeof out);
      _exit(access(out, F_OK) ? 97 : 0);
    }
    char keydir[PATH_MAX * 3];
    snprintf(keydir, sizeof keydir, "%s/0123456789abcdef", cache);
    emit_c(wasm, 0, cache, keydir, id);
    _exit(access(OUTF, F_OK) ? 97 : 0);
  }
  waitpid(c, &st, 0);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 256;
}
/* the engine's folder as vs-aot reads it for a translation, without its pack: its store then holds no translator to find.
 * Folders of this test's own with a link for each file, never a link to a folder: what clears them may follow one */
static void engine_without_its_pack(void) {
  static const char *file[] = {"pins.sha256", "aot/vsmod.h", "endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java", 0};
  char up[PATH_MAX], a[PATH_MAX * 2], b[PATH_MAX * 3];
  struct dirent *e;
  snprintf(up, sizeof up, "%s", SELF);
  for (int i = 0; i < 3; i++) { char *sl = strrchr(up, '/'); if (sl) *sl = 0; }   /* <engine>/aot/out/java-last-test */
  snprintf(b, sizeof b, "%s/engine/aot", T); mkdirs(b);
  setenv("VS_AOT_DIR", b, 1);
  for (int i = 0; file[i]; i++) {
    snprintf(a, sizeof a, "%s/%s", up, file[i]);
    snprintf(b, sizeof b, "%s/engine/%s", T, file[i]);
    *strrchr(b, '/') = 0; mkdirs(b); b[strlen(b)] = '/';
    if (symlink(a, b) != 0) { perror(b); exit(2); }
  }
  snprintf(b, sizeof b, "%s/engine/emit-c/spike/modc", T); mkdirs(b);
  snprintf(a, sizeof a, "%s/emit-c/spike/modc", up);
  DIR *d = opendir(a);
  if (!d) { perror(a); exit(2); }
  while ((e = readdir(d))) {
    if (e->d_name[0] == '.') continue;
    snprintf(a, sizeof a, "%s/emit-c/spike/modc/%s", up, e->d_name);
    snprintf(b, sizeof b, "%s/engine/emit-c/spike/modc/%s", T, e->d_name);
    if (symlink(a, b) != 0) { perror(b); exit(2); }
  }
  closedir(d);
}
static int javas(void) { return lines_of(LOGF, "java") + lines_of(LOGF, "javac"); }

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  if (!strcmp(b, "modc") || !strcmp(b, "modi") || !strcmp(b, "java") || !strcmp(b, "javac")) return tool(b, argc, argv);
  char p[PATH_MAX * 2];
  if (!realpath(argv[0], SELF)) { perror(argv[0]); return 2; }
  snprintf(T, sizeof T, "/tmp/java-last.XXXXXX");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  snprintf(p, sizeof p, "%s/nobin", T); mkdir(p, 0755);
  snprintf(p, sizeof p, "%s/bin", T); mkdir(p, 0755);
  snprintf(p, sizeof p, "%s/bin/java", T); if (symlink(SELF, p) != 0) { perror("symlink"); return 2; }
  snprintf(p, sizeof p, "%s/bin/javac", T); if (symlink(SELF, p) != 0) { perror("symlink"); return 2; }
  engine_without_its_pack();
  const char *jar = find_jar();
  if (!jar) printf("SKIP what Java itself translates (no pinned Endive jar found: set VS_AOT_ENDIVE_JAR)\n");
  for (int modi = 0; modi < 2; modi++) {
    const char *who = modi ? "modi" : "modc", *does_not[] = {"crash", "heap", 0};
    const double fits = modi ? 28.8 : 19.6, between = modi ? 32 : 19.7, not = modi ? 35 : 19.8;
    int rc = translate(modi, "ok", 1, jar);
    check(rc == 0 && lines_of(LOGF, who) == 1, who, "java on PATH, JAVA and JAVA_HOME set", "the native one translates the module");
    check(javas() == 0 && !log_has(ERRF, "Java"), who, "java on PATH, JAVA and JAVA_HOME set", "no Java is started, or named");
    SIZE_MB = fits;
    rc = translate(modi, "ok", 1, jar);
    check(rc == 0 && lines_of(LOGF, who) == 1 && javas() == 0 && !log_has(ERRF, "Java"), who, "the largest it holds, java on PATH",
          "the native one translates it, no Java is started, or named");
    SIZE_MB = 0;
    rc = translate(modi, "refuse", 1, jar);
    check(rc == 72 && lines_of(LOGF, who) == 1 && javas() == 0, who, "a module it refuses", "refused after one run, Java not asked");
    for (int i = 0; does_not[i]; i++) {
      rc = translate(modi, does_not[i], 1, jar);
      check(rc == 72 && lines_of(LOGF, who) >= 1 && javas() == 0, who, does_not[i], "a small module, java on PATH: the build fails, no Java is started");
      if (!strcmp(does_not[i], "heap"))
        check(log_has(ERRF, "vs: this is a fault in vs: ") && !log_has(ERRF, "Java"), who, does_not[i], "and says the fault is vs's");
    }
    if (jar) {
      SIZE_MB = not;
      rc = translate(modi, "ok", 1, jar);
      check(rc == 0 && lines_of(LOGF, "java") == 1 && lines_of(LOGF, who) == 0, who, "as large as one it did not hold", "Java translates it, at once");
      check(log_has(ERRF, "vs-aot: using the Java on PATH for this module: " LARGER), who, "as large as one it did not hold", "stderr says Java is used, and why");
      SIZE_MB = between;
      rc = translate(modi, "ok", 1, jar);
      check(rc == 0 && lines_of(LOGF, who) == 1 && javas() == 0, who, "between the sizes", "the native one translates it, no Java is started");
      rc = translate(modi, "heap", 1, jar);
      check(rc == 0 && lines_of(LOGF, who) == 1 && lines_of(LOGF, "java") == 1 && log_has(ERRF, LARGER), who, "between the sizes, out of its heap",
            "Java translates it, and stderr says why");
      SIZE_MB = 0;
      rc = translate(modi, "unstartable", 1, jar);
      check(rc == 0 && lines_of(LOGF, "java") == 1 && log_has(ERRF, "does not run on this machine"), who, "unstartable", "Java translates the module, and stderr says why");
    }
    SIZE_MB = 0;
    rc = translate(modi, "unstartable", 0, jar);
    check(rc == 72 && javas() == 0, who, "unstartable", "without Java the build fails and starts none");
    SIZE_MB = not;
    rc = translate(modi, "ok", 0, jar);
    check(rc == 0 && lines_of(LOGF, who) == 1, who, "as large as one it did not hold, no java", "the native one is tried");
    rc = translate(modi, "heap", 0, jar);
    check(rc == 72 && javas() == 0, who, "out of its heap, no java", "the build fails and starts none");
    check(log_has(ERRF, "vs: this program compiles to ") && log_has(ERRF, "then `wasmtime run ") && log_has(ERRF, "Or install Java"), who,
          "out of its heap, no java", "and says the size and what to do, the way without Java first");
    SIZE_MB = 0;
    if (jar) {
      rc = translate(modi, "none", 1, jar);
      check(rc == 0 && lines_of(LOGF, "java") == 1, who, "none for this machine", "Java translates the module");
      check(log_has(ERRF, "vs-aot: using the Java on PATH for this module: this engine has no native "), who, "none for this machine",
            "stderr says Java is used, and why");
    }
  }
  rm_rf(T);
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
