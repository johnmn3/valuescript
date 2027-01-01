/*
 * aot/test/aot-retry.c: the test of vs-aot's KILLED COMPILE RETRY (compile_native). When the kernel kills a cc (the
 * OOM killer under memory pressure sends SIGKILL to cc1), vs-aot compiles that file again alone, once, and then goes
 * on at half the parallelism. A kill is either cc's own death by a signal or, as gcc's driver reports a killed cc1,
 * exit 1 with "Killed signal terminated program" in the log. A cc that fails otherwise is not retried, and neither is
 * a second kill.
 * And of two things a build of many files has to keep (2027-01-01, a program over eve, 8,207 files): a failed build leaves the
 * objects of the install where they lie (it deleted each one it had meant to link), and a list of names longer than a command
 * line can be still reaches the linker.
 *
 *   cc -Wno-format-truncation -o <aot>/out/aot-retry-test <aot>/test/aot-retry.c <aot>/out/vs-modc.o && <aot>/out/aot-retry-test
 *
 * Its cc is itself under the name fake-cc. On the first compile of each file named sig*.c it kills itself, and of each
 * kill*.c it says what gcc's driver says of a killed cc1 and exits 1 (every compile when FAKE_CC_ALWAYS=1). It fails
 * with status 1 on bad*.c, and otherwise execs the real cc. It prints PASS or FAIL
 * for each check and exits 0 only when all pass.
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
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); if (!ok) FAILS++; }

static int fake_cc(int argc, char **argv) {
  const char *src = 0, *base;
  for (int i = 1; i < argc; i++) { size_t l = strlen(argv[i]); if (l > 2 && !strcmp(argv[i] + l - 2, ".c")) src = argv[i]; }
  if (src) {
    char mark[PATH_MAX * 2];
    base = strrchr(src, '/') ? strrchr(src, '/') + 1 : src;
    if (!strncmp(base, "bad", 3)) return 1;
    snprintf(mark, sizeof mark, "%s.killed", src);
    int sig = !strncmp(base, "sig", 3);
    if ((sig || !strncmp(base, "kill", 4)) && (getenv("FAKE_CC_ALWAYS") || access(mark, F_OK) != 0)) {
      put(mark, "1\n");
      if (sig) raise(SIGKILL);
      fprintf(stderr, "cc: fatal error: Killed signal terminated program cc1\ncompilation terminated.\n");
      return 1;
    }
  }
  argv[0] = "cc";
  execvp("cc", argv);
  return 127;
}

/* one compile_native run on a fresh C dir holding the named files; its exit status */
static const char *CACHE; /* the next build's object cache is <its folder>/objects */
static int build(const char *name, const char *const *files, int always) {
  char cdir[PATH_MAX * 2], host[PATH_MAX * 2], obj[PATH_MAX * 2], p[PATH_MAX * 3];
  snprintf(cdir, sizeof cdir, "%s/%s/c", T, name);
  snprintf(host, sizeof host, "%s/%s/host", T, name);
  snprintf(obj, sizeof obj, "%s/%s/module.so", T, name);
  mkdirs(cdir);
  snprintf(p, sizeof p, "%s/vsmod.h", cdir);
  put(p, "/* stub ABI header */\n");
  for (int i = 0; files[i]; i++) {
    char fn[64];
    snprintf(p, sizeof p, "%s/%s", cdir, files[i]);
    snprintf(fn, sizeof fn, "%.*s", (int) strcspn(files[i], "."), files[i]);
    char text[256];
    snprintf(text, sizeof text, "int f_%s(void) { return %d; }\n", fn, i + 1);
    put(p, text);
  }
  fflush(stdout);
  fflush(stderr);
  pid_t c = fork();
  if (c == 0) {
    if (always) setenv("FAKE_CC_ALWAYS", "1", 1); else unsetenv("FAKE_CC_ALWAYS");
    snprintf(p, sizeof p, "%s/%s/objects", T, name);
    compile_native(cdir, host, obj, CACHE ? p : 0);
    _exit(access(obj, F_OK) == 0 ? 0 : 99);
  }
  int st;
  waitpid(c, &st, 0);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}

/* a build with an object cache, in an install whose pack brings the object of a.c: is that object still there after it? */
static int pack_object_kept(const char *name, const char *second, int *rc) {
  char p[PATH_MAX * 2], cdir[PATH_MAX * 2], objs[PATH_MAX * 2], hhex[65], prhex[65], line[300], key[65];
  const char *f[] = {"a.c", second, 0};
  snprintf(p, sizeof p, "%s/aot", T);
  setenv("VS_AOT_DIR", p, 1);
  snprintf(objs, sizeof objs, "%s/aot/prebuilt/objects/" HOST, T);
  mkdirs(objs);
  CACHE = name;
  build(name, (const char *const[]) {0}, 0);   /* the C directory and its header, which the key reads */
  snprintf(cdir, sizeof cdir, "%s/%s/c", T, name);
  snprintf(p, sizeof p, "%s/a.c", cdir);
  put(p, "int f_a(void) { return 1; }\n");
  snprintf(line, sizeof line, "pack-objects-v1 %s %s", aot_opt(), GUARD);
  sha_str(line, prhex);
  if (!header_hash(cdir, hhex) || !obj_key(p, hhex, prhex, key)) return 0;
  snprintf(line, sizeof line, "cc -fPIC -c -o '%.180s/%.64s.o' -x c /dev/null", objs, key);
  if (system(line) != 0) return 0;
  *rc = build(name, f, 0);
  CACHE = 0;
  snprintf(p, sizeof p, "%s/%s.o", objs, key);
  return access(p, F_OK) == 0;
}

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char self[PATH_MAX], cc[PATH_MAX * 2];
  if (!strcmp(b, "fake-cc")) return fake_cc(argc, argv);
  snprintf(T, sizeof T, "/tmp/aot-retry.XXXXXX");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  ssize_t k = readlink("/proc/self/exe", self, sizeof self - 1);
  if (k <= 0) { perror("readlink"); return 2; }
  self[k] = 0;
  snprintf(cc, sizeof cc, "%s/fake-cc", T);
  if (symlink(self, cc) != 0) { perror("symlink"); return 2; }
  setenv("CC", cc, 1);
  setenv("VS_AOT_JOBS", "4", 1);
  { const char *f[] = {"a.c", "b.c", "c.c", 0}; check(build("plain", f, 0) == 0, "no kill: the module links"); }
  { const char *f[] = {"a.c", "kill1.c", "b.c", "kill2.c", 0};
    check(build("killed", f, 0) == 0, "two cc1 killed once each (cc exits 1): each compiled again alone, the module links"); }
  { const char *f[] = {"a.c", "sig1.c", 0}; check(build("sig", f, 0) == 0, "cc itself killed once: compiled again alone, the module links"); }
  { const char *f[] = {"kill1.c", "bad1.c", 0}; check(build("mixed", f, 0) == 73, "a kill and an error: exit 73"); }
  { const char *f[] = {"a.c", "kill1.c", 0}; check(build("always", f, 1) == 73, "a file killed twice: exit 73, no third try"); }
  { const char *f[] = {"a.c", "bad1.c", 0}; check(build("bad", f, 0) == 73, "a cc that exits 1: exit 73, not retried"); }
  { int rc = -1;
    check(pack_object_kept("linked", "b.c", &rc) && rc == 0, "a build that links an object of the install leaves it there");
    check(pack_object_kept("failed", "bad1.c", &rc) && rc == 73, "a build that fails leaves the install's objects there"); }
  { enum { MANY = 700 };
    static char names[MANY][16];
    static const char *f[MANY + 1];
    char deep[PATH_MAX];
    size_t at = 0;
    for (int i = 0; i < MANY; i++) { snprintf(names[i], sizeof names[i], "m%d.c", i); f[i] = names[i]; }
    while (at < 3000) at += (size_t) snprintf(deep + at, sizeof deep - at, "%s%0200d", at ? "/" : "", 0);
    check(build(deep, f, 0) == 0, "700 objects of 3,000 characters each in their names, 2.1 MB: linked"); }
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
