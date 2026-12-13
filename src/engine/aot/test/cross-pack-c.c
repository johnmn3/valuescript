/*
 * aot/test/cross-pack-c.c: the test of THE PACK KEEPS EVERY MODULE'S C (VS_AOT_KEEP_C, native_object) for the cross
 * build (vs-aot --cross-pack). The cross build compiles each module of a pack from the universal C the cache keeps
 * under <key>/c; a module whose object the pack's --build took ready-made (the cache's own object, an older pack, the
 * store or an in-place prebuilt) had no C there, and the cross-pack died: "cross-pack: no cached C for the pack's
 * module <key>" (the darwin-aarch64 pack of main 3298335813, 2026-12-13: 15 of 36 modules). With VS_AOT_KEEP_C=1 a
 * --build that reuses an object still emits the module's C under its key; without it nothing is emitted (a run, a
 * --build of vs-install or the gate, pays nothing).
 *
 *   cc -Wno-format-truncation -o <aot>/out/cross-pack-c-test <aot>/test/cross-pack-c.c && <aot>/out/cross-pack-c-test
 *
 * Its emitter is itself under the name fake-modc (VS_AOT_MODC, the native module compiler's override): it writes a
 * one-function module.c and its module.h, so no JVM and no Endive run. Its cc is the host's. Each vs-aot verb runs in a
 * child (vs_aot_main exits). It prints PASS or FAIL for each check and exits 0 only when all pass.
 */
#define main vs_aot_main
#include "../vs-aot.c"
#undef main
#include <sys/wait.h>

static int FAILS;
static char T[PATH_MAX];

static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); if (!ok) FAILS++; }

/* fake-modc <module.wasm> <out module.c> --split <n> [--names <f>]: a module's C, named by the module's bytes */
static int fake_modc(int argc, char **argv) {
  char hex[65], text[400], h[PATH_MAX + 16], *sl;
  if (argc < 3 || !sha_file(argv[1], hex)) return 3;
  snprintf(text, sizeof text, "#include \"module.h\"\nint vs_cross_pack_c_%.16s(void) { return 7; }\n", hex);
  put(argv[2], text);
  snprintf(h, sizeof h, "%s", argv[2]);
  if ((sl = strrchr(h, '/')) != 0) sl[1] = 0;
  strcat(h, "module.h");
  put(h, "/* the fake module's header */\n");
  return 0;
}

/* one vs-aot verb in a child, its stdout to <out> when out is given: its exit status */
static int verb(const char *out, const char *a1, const char *a2, const char *a3) {
  fflush(stdout);
  pid_t p = fork();
  if (p == 0) {
    if (out && !freopen(out, "w", stdout)) _exit(2);
    char *argv[] = {"vs-aot", (char *) a1, (char *) a2, (char *) a3, 0};
    int rc = vs_aot_main(a3 ? 4 : 3, argv);
    fflush(stdout);
    _exit(rc);
  }
  int st = 0;
  waitpid(p, &st, 0);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}

/* the cache key of an unnamed module, as native_object computes it */
static void key_of(const char *wasm, char key[65]) {
  char tid[65], mhex[65], line[300];
  if (!sha_kept(wasm, mhex)) { fprintf(stderr, "no module %s\n", wasm); exit(2); }
  toolchain_id(tid);
  snprintf(line, sizeof line, "toolchain:%s\nmodule:%s\n", tid, mhex);
  sha_str(line, key);
}

/* an object put where an older pack leaves it: <store>/<key>/HOST/module.so */
static void older_pack_object(const char *key, const char *from) {
  char d[PATH_MAX * 2], o[PATH_MAX * 2];
  snprintf(d, sizeof d, "%s/store/%s/" HOST, T, key);
  mkdirs(d);
  snprintf(o, sizeof o, "%s/module.so", d);
  if (!copy_file(from, o)) { fprintf(stderr, "copy %s\n", o); exit(2); }
}

/* the pack's stage: <pack>/<key>/HOST/module.so */
static void stage(const char *key, const char *from) {
  char d[PATH_MAX * 2], o[PATH_MAX * 2];
  snprintf(d, sizeof d, "%s/pack/%s/" HOST, T, key);
  mkdirs(d);
  snprintf(o, sizeof o, "%s/module.so", d);
  if (!copy_file(from, o)) { fprintf(stderr, "copy %s\n", o); exit(2); }
}

static int has_c(const char *key) {
  char b[PATH_MAX * 2];
  snprintf(b, sizeof b, "%s/cache/%s/c/BUILD", T, key);
  return exists(b);
}

static void last_line(const char *file, char *out, size_t n) {
  FILE *f = fopen(file, "r");
  char l[PATH_MAX * 2];
  out[0] = 0;
  while (f && fgets(l, sizeof l, f)) { l[strcspn(l, "\n")] = 0; if (*l) snprintf(out, n, "%s", l); }
  if (f) fclose(f);
}

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char self[PATH_MAX], aot[PATH_MAX], p[PATH_MAX * 2], q[PATH_MAX * 2], so[PATH_MAX * 2], *sl;
  char ka[65], kb[65], kc[65];
  if (!strcmp(b, "fake-modc")) return fake_modc(argc, argv);
  if (!realpath(argv[0], self)) { perror(argv[0]); return 2; }
  snprintf(aot, sizeof aot, "%s", self);   /* <aot>/out/cross-pack-c-test */
  if ((sl = strrchr(aot, '/')) != 0) *sl = 0;
  if ((sl = strrchr(aot, '/')) != 0) *sl = 0;
  snprintf(T, sizeof T, "%s/cross-pack-c.XXXXXX", getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  snprintf(p, sizeof p, "%s/fake-modc", T);
  if (symlink(self, p) != 0) { perror(p); return 2; }
  setenv("VS_AOT_MODC", p, 1);
  setenv("VS_AOT_DIR", aot, 1);
  snprintf(p, sizeof p, "%s/cache", T);
  setenv("VS_AOT_CACHE", p, 1);
  snprintf(p, sizeof p, "%s/store", T);
  setenv("VS_AOT_STORE", p, 1);
  setenv("VS_AOT_JOBS", "1", 1);
  unsetenv("VS_AOT_NO_COMPILE");
  unsetenv("VS_AOT_KEEP_C");
  unsetenv("VS_AOT_PREBUILT_IN_PLACE");
  /* three modules, distinct bytes (the fake emitter reads none of them as wasm) */
  const char *names[] = {"a", "b", "c"};
  for (int i = 0; i < 3; i++) {
    char text[80];
    snprintf(p, sizeof p, "%s/%s.wasm", T, names[i]);
    snprintf(text, sizeof text, "cross-pack-c module %s %s\n", names[i], T);
    put(p, text);
  }
  snprintf(p, sizeof p, "%s/a.wasm", T); key_of(p, ka);
  snprintf(p, sizeof p, "%s/b.wasm", T); key_of(p, kb);
  snprintf(p, sizeof p, "%s/c.wasm", T); key_of(p, kc);

  /* a: built from nothing, the way a pack's first build of a module goes: its C is emitted, its object compiled */
  snprintf(p, sizeof p, "%s/a.wasm", T);
  snprintf(q, sizeof q, "%s/a.out", T);
  check(verb(q, "--build", p, 0) == 0, "--build of a new module exits 0");
  last_line(q, so, sizeof so);
  check(exists(so) && has_c(ka), "a new module's build keeps its C under its key");

  /* c: an object an older pack left, built with no VS_AOT_KEEP_C — the run's and vs-install's --build: no emit */
  older_pack_object(kc, so);
  snprintf(p, sizeof p, "%s/c.wasm", T);
  snprintf(q, sizeof q, "%s/c.out", T);
  check(verb(q, "--build", p, 0) == 0, "--build of a reused module exits 0");
  check(!has_c(kc), "without VS_AOT_KEEP_C a reused object emits nothing");

  /* b: an object an older pack left, built as the pack builds (VS_AOT_KEEP_C=1): the object reused, its C emitted */
  older_pack_object(kb, so);
  setenv("VS_AOT_KEEP_C", "1", 1);
  snprintf(p, sizeof p, "%s/b.wasm", T);
  snprintf(q, sizeof q, "%s/b.out", T);
  int rb = verb(q, "--build", p, 0);
  char sob[PATH_MAX * 2];
  last_line(q, sob, sizeof sob);
  check(rb == 0 && exists(sob), "the pack's --build of a reused module exits 0 with its object");
  check(has_c(kb), "the pack's --build keeps a reused module's C under its key (VS_AOT_KEEP_C)");
  unsetenv("VS_AOT_KEEP_C");

  /* d, e: modules answered by an IN-PLACE PREBUILT, <aot>/prebuilt/<key>/<HOST>/module.so, which --build returns
     before the cache is asked. A scratch aot dir: the real one's sources and pins linked in, its prebuilt our own. */
  char kd[65], ke[65], adot[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/d.wasm", T); put(p, "cross-pack-c module d\n"); key_of(p, kd);
  snprintf(p, sizeof p, "%s/e.wasm", T); put(p, "cross-pack-c module e\n"); key_of(p, ke);
  /* <T>/root/aot stands in for aot/: its parent holds the emitter's sources and pins (linked from the real ones,
     so the toolchain id, and the keys, are the same), and its prebuilt is ours */
  snprintf(p, sizeof p, "%s/root", T);
  mkdirs(p);
  snprintf(adot, sizeof adot, "%s/root/aot", T);
  mkdirs(adot);
  {
    static const char *const links[][2] = {{"../emit-c", "../emit-c"}, {"../endive-patches", "../endive-patches"},
                                           {"../pins.sha256", "../pins.sha256"}, {"vsmod.h", "vsmod.h"}};
    for (size_t i = 0; i < sizeof links / sizeof *links; i++) {
      char from[PATH_MAX * 2], to[PATH_MAX * 2];
      snprintf(from, sizeof from, "%s/%s", aot, links[i][0]);
      snprintf(to, sizeof to, "%s/%s", adot, links[i][1]);
      if (symlink(from, to) != 0) { perror(to); return 2; }
    }
  }
  snprintf(p, sizeof p, "%s/prebuilt/%s/" HOST, adot, kd); mkdirs(p);
  snprintf(p, sizeof p, "%s/prebuilt/%s/" HOST "/module.so", adot, kd);
  if (!copy_file(so, p)) { fprintf(stderr, "copy %s\n", p); return 2; }
  snprintf(p, sizeof p, "%s/prebuilt/%s/" HOST, adot, ke); mkdirs(p);
  snprintf(p, sizeof p, "%s/prebuilt/%s/" HOST "/module.so", adot, ke);
  if (!copy_file(so, p)) { fprintf(stderr, "copy %s\n", p); return 2; }
  setenv("VS_AOT_DIR", adot, 1);
  unsetenv("VS_AOT_KEEP_C");
  snprintf(p, sizeof p, "%s/d.wasm", T);
  snprintf(q, sizeof q, "%s/d.out", T);
  int rd = verb(q, "--build", p, 0);
  char sod[PATH_MAX * 2], inpre[PATH_MAX * 2];
  last_line(q, sod, sizeof sod);
  snprintf(inpre, sizeof inpre, "%s/prebuilt/%s/" HOST "/module.so", adot, kd);
  check(rd == 0 && !strcmp(sod, inpre), "--build answered by the in-place prebuilt, where it lies");
  check(!has_c(kd), "without VS_AOT_KEEP_C an in-place prebuilt emits nothing");
  setenv("VS_AOT_KEEP_C", "1", 1);
  snprintf(p, sizeof p, "%s/e.wasm", T);
  snprintf(q, sizeof q, "%s/e.out", T);
  int re = verb(q, "--build", p, 0);
  char soe[PATH_MAX * 2];
  last_line(q, soe, sizeof soe);
  snprintf(inpre, sizeof inpre, "%s/prebuilt/%s/" HOST "/module.so", adot, ke);
  check(re == 0 && !strcmp(soe, inpre), "the pack's --build answered by the in-place prebuilt, where it lies");
  check(has_c(ke), "the pack's --build keeps an in-place prebuilt module's C under its key (VS_AOT_KEEP_C)");
  unsetenv("VS_AOT_KEEP_C");
  setenv("VS_AOT_DIR", aot, 1);

  /* the cross build of the pack {a, b}: every module from its cached C */
  stage(ka, so);
  stage(kb, sob);
  snprintf(p, sizeof p, "%s/pack", T);
  snprintf(q, sizeof q, "%s/xout", T);
  mkdirs(q);
  int rx = verb(0, "--cross-pack", p, q);
  char xa[PATH_MAX * 2], xb[PATH_MAX * 2];
  snprintf(xa, sizeof xa, "%s/xout/%s/" HOST "/module.so", T, ka);
  snprintf(xb, sizeof xb, "%s/xout/%s/" HOST "/module.so", T, kb);
  check(rx == 0, "--cross-pack of a pack holding a reused module exits 0 (no \"no cached C\")");
  check(exists(xa) && exists(xb), "--cross-pack makes both modules");

  if (!FAILS) { char cmd[PATH_MAX + 16]; snprintf(cmd, sizeof cmd, "rm -rf '%s'", T); if (system(cmd) != 0) {} }
  else printf("scratch kept: %s\n", T);
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
