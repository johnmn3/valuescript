/*
 * aot/test/tier-guard.c: the test of NO SYSTEM COMPILE ON A USER'S MACHINE (vs-aot compile_native; John 2026-12-07
 * 7:53 AM ET: "It needs to stop putting entire system compiles on to end users like that. That's a regression.").
 *   - VS_AOT_MAX_COMPILE=<n>: a build that would compile more than n files exits 69 before any compiler starts;
 *   - the pack's objects (<aot>/prebuilt/objects/<host>/<pack key>.o, keyed by the text and the flags, not the
 *     compiler): a file whose object the pack carries is linked from there and not compiled, so a build the pack
 *     covers compiles nothing and passes a cap of 1.
 * Before (main 4c3a4ad633) the cap was not read and the pack was not looked in: checks 1, 3 and 4 FAIL.
 *
 *   cc -Wno-format-truncation -o <aot>/out/tier-guard-test <aot>/test/tier-guard.c <aot>/out/vs-modc.o && <aot>/out/tier-guard-test
 *
 * Its cc is itself under the name fake-cc: it appends a line to $FAKE_CC_LOG for every compile, fails every compile
 * when FAKE_CC_FAIL=1, and otherwise execs the real cc. It prints PASS or FAIL for each check and exits 0 only when
 * all pass.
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
  int compile = 0;
  for (int i = 1; i < argc; i++) if (!strcmp(argv[i], "-c")) compile = 1;
  if (compile) {
    const char *l = getenv("FAKE_CC_LOG");
    FILE *f = l ? fopen(l, "a") : 0;
    if (f) { fputs("cc\n", f); fclose(f); }
    if (getenv("FAKE_CC_FAIL")) return 1;
  }
  argv[0] = "cc";
  execvp("cc", argv);
  return 127;
}
static int compiles(void) {
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/cc.log", T);
  FILE *f = fopen(p, "r");
  int n = 0, c;
  if (!f) return 0;
  while ((c = getc(f)) != EOF) n += c == '\n';
  fclose(f);
  unlink(p);
  return n;
}
static void cdir_of(const char *name, char *cdir, size_t n) { snprintf(cdir, n, "%s/%s/c", T, name); }
/* a fresh C dir holding three files (the same text under every name) */
static void make(const char *name) {
  char cdir[PATH_MAX * 2], p[PATH_MAX * 3];
  snprintf(p, sizeof p, "%s/%s", T, name);
  mkdir(p, 0755);
  cdir_of(name, cdir, sizeof cdir);
  mkdir(cdir, 0755);
  snprintf(p, sizeof p, "%s/vsmod.h", cdir);
  put(p, "/* stub ABI header */\n");
  const char *f[] = {"a.c", "b.c", "c.c"};
  for (int i = 0; i < 3; i++) {
    char text[128];
    snprintf(p, sizeof p, "%s/%s", cdir, f[i]);
    snprintf(text, sizeof text, "int f_%c(void) { return %d; }\n", 'a' + i, i + 1);
    put(p, text);
  }
}
/* one compile_native run (objects cached in <T>/<objcache>); its exit status */
static int build(const char *name, const char *objcache) {
  char cdir[PATH_MAX * 2], host[PATH_MAX * 2], obj[PATH_MAX * 2], oc[PATH_MAX * 2];
  cdir_of(name, cdir, sizeof cdir);
  snprintf(host, sizeof host, "%s/%s/host", T, name);
  snprintf(obj, sizeof obj, "%s/%s/module.so", T, name);
  snprintf(oc, sizeof oc, "%s/%s", T, objcache);
  fflush(stdout);
  fflush(stderr);
  pid_t c = fork();
  if (c == 0) {
    compile_native(cdir, host, obj, oc);
    _exit(access(obj, F_OK) == 0 ? 0 : 99);
  }
  int st;
  waitpid(c, &st, 0);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char self[PATH_MAX], cc[PATH_MAX * 2], log[PATH_MAX * 2], aot[PATH_MAX * 2], pdir[PATH_MAX * 3];
  if (!strcmp(b, "fake-cc")) return fake_cc(argc, argv);
  snprintf(T, sizeof T, "/tmp/tier-guard.XXXXXX");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  ssize_t k = readlink("/proc/self/exe", self, sizeof self - 1);
  if (k <= 0) { perror("readlink"); return 2; }
  self[k] = 0;
  snprintf(cc, sizeof cc, "%s/fake-cc", T);
  if (symlink(self, cc) != 0) { perror("symlink"); return 2; }
  snprintf(log, sizeof log, "%s/cc.log", T);
  snprintf(aot, sizeof aot, "%s/aot", T);
  mkdir(aot, 0755);
  setenv("CC", cc, 1);
  setenv("FAKE_CC_LOG", log, 1);
  setenv("VS_AOT_DIR", aot, 1);
  setenv("VS_AOT_JOBS", "2", 1);

  make("capped");
  setenv("VS_AOT_MAX_COMPILE", "2", 1);
  check(build("capped", "oc-capped") == 69 && compiles() == 0, "1. three files to compile, cap 2: exit 69, no compiler started");
  setenv("VS_AOT_MAX_COMPILE", "3", 1);
  check(build("capped", "oc-capped") == 0 && compiles() == 3, "2. cap 3: the three compile, the module links");
  unsetenv("VS_AOT_MAX_COMPILE");

  /* the pack: the objects of a module built here, under their pack keys (vs-aot --pack-objects's copy) */
  make("packsrc");
  check(build("packsrc", "oc-src") == 0, "   (the pack's module builds)");
  compiles();
  {
    char cdir[PATH_MAX * 2], h[PATH_MAX * 3], hhex[65], rhex[65], prhex[65], pline[300];
    snprintf(pdir, sizeof pdir, "%s/prebuilt/objects/" HOST, aot);
    snprintf(h, sizeof h, "%s/prebuilt", aot); mkdir(h, 0755);
    snprintf(h, sizeof h, "%s/prebuilt/objects", aot); mkdir(h, 0755);
    mkdir(pdir, 0755);
    cdir_of("packsrc", cdir, sizeof cdir);
    snprintf(h, sizeof h, "%s/vsmod.h", cdir);
    if (!sha_file(h, hhex)) return 2;
    recipe_hash(rhex);
    snprintf(pline, sizeof pline, "pack-objects-v1 %s %s", aot_opt(), GUARD);
    sha_str(pline, prhex);
    const char *f[] = {"a.c", "b.c", "c.c"};
    for (int i = 0; i < 3; i++) {
      char src[PATH_MAX * 3], key[65], pk[65], o[PATH_MAX * 3], d[PATH_MAX * 4];
      snprintf(src, sizeof src, "%s/%s", cdir, f[i]);
      obj_key(src, hhex, rhex, key);
      obj_key(src, hhex, prhex, pk);
      snprintf(o, sizeof o, "%s/oc-src/%s.o", T, key);
      snprintf(d, sizeof d, "%s/%s.o", pdir, pk);
      if (!copy_file(o, d)) { perror(o); return 2; }
    }
  }
  make("user");
  setenv("FAKE_CC_FAIL", "1", 1);
  setenv("VS_AOT_MAX_COMPILE", "1", 1);
  check(build("user", "oc-user") == 0 && compiles() == 0,
        "3. a user's build the pack covers (empty object cache, every compile failing, cap 1): links, nothing compiled");
  { char p[PATH_MAX * 3]; snprintf(p, sizeof p, "%s/user/c/d.c", T); put(p, "int f_d(void) { return 4; }\n"); }
  unsetenv("FAKE_CC_FAIL");
  { char p[PATH_MAX * 3]; snprintf(p, sizeof p, "%s/user/module.so", T); unlink(p); }
  { char p[PATH_MAX * 3]; snprintf(p, sizeof p, "rm -rf %s/user/host", T); if (system(p)) {} }
  check(build("user", "oc-user") == 0 && compiles() == 1, "4. one file the pack lacks (the form's own): that one compiles, under cap 1");
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  { char p[PATH_MAX * 2]; snprintf(p, sizeof p, "rm -rf %s", T); if (system(p)) {} }
  return FAILS ? 1 : 0;
}
