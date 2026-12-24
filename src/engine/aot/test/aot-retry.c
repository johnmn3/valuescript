/*
 * aot/test/aot-retry.c: the test of vs-aot's KILLED COMPILE RETRY (compile_native). When the kernel kills a cc (the
 * OOM killer under memory pressure sends SIGKILL to cc1), vs-aot compiles that file again alone, once, and then goes
 * on at half the parallelism. A kill is either cc's own death by a signal or, as gcc's driver reports a killed cc1,
 * exit 1 with "Killed signal terminated program" in the log. A cc that fails otherwise is not retried, and neither is
 * a second kill. The emitter's steps (javac, ModC's java) go through run_kill_retry: a step killed once runs again;
 * killed twice, it fails with killed set, and the build is not kept as <key>.failed.
 *
 * The native module compiler out of its heap (NATIVE_OOM) is not run again, whatever signal ended it; its module is kept
 * at <key>.toolarge and the next launch without a JVM says so and starts nothing.
 *
 *   cc -Wno-format-truncation -o <aot>/out/aot-retry-test <aot>/test/aot-retry.c && <aot>/out/aot-retry-test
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
static int build(const char *name, const char *const *files, int always) {
  char cdir[PATH_MAX * 2], host[PATH_MAX * 2], obj[PATH_MAX * 2], p[PATH_MAX * 3];
  snprintf(cdir, sizeof cdir, "%s/%s/c", T, name);
  snprintf(host, sizeof host, "%s/%s/host", T, name);
  snprintf(obj, sizeof obj, "%s/%s/module.so", T, name);
  snprintf(p, sizeof p, "%s/%s", T, name);
  mkdir(p, 0755);
  mkdir(cdir, 0755);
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
    compile_native(cdir, host, obj, 0, 0);
    _exit(access(obj, F_OK) == 0 ? 0 : 99);
  }
  int st;
  waitpid(c, &st, 0);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char self[PATH_MAX], cc[PATH_MAX * 2];
  if (!strcmp(b, "fake-cc")) return fake_cc(argc, argv);
  if (!strcmp(b, "fake-step")) { /* argv[1]: a mark file; argv[2]: kill-once | kill-always | exit3 */
    if (!strcmp(argv[2], "exit3")) return 3;
    if (!strcmp(argv[2], "oom")) {   /* TeaVM's end when its heap is out; one line of the mark a run */
      FILE *f = fopen(argv[1], "a");
      if (f) { fputs("1\n", f); fclose(f); }
      fprintf(stderr, NATIVE_OOM "\n");
      abort();
    }
    if (!strcmp(argv[2], "kill-always") || access(argv[1], F_OK) != 0) { put(argv[1], "1\n"); raise(SIGKILL); }
    return 0;
  }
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
  {
    char step[PATH_MAX * 2], mark[PATH_MAX * 2], log[PATH_MAX * 2];
    int killed;
    snprintf(step, sizeof step, "%s/fake-step", T);
    snprintf(log, sizeof log, "%s/step.log", T);
    if (symlink(self, step) != 0) { perror("symlink"); return 2; }
    snprintf(mark, sizeof mark, "%s/once.mark", T);
    { char *a[] = {step, mark, "kill-once", 0}; killed = 0;
      check(run_kill_retry(a, log, &killed) == 1 && !killed, "an emitter step killed once: run again, ok"); }
    snprintf(mark, sizeof mark, "%s/always.mark", T);
    { char *a[] = {step, mark, "kill-always", 0}; killed = 0;
      check(run_kill_retry(a, log, &killed) == 0 && killed, "an emitter step killed twice: fails, killed (no .failed)"); }
    { char *a[] = {step, mark, "exit3", 0}; killed = 0;
      check(run_kill_retry(a, log, &killed) == 0 && !killed, "an emitter step that exits 3: fails, not killed (kept as .failed)"); }
    snprintf(mark, sizeof mark, "%s/oom.mark", T);
    { char *a[] = {step, mark, "oom", 0}, n[16] = ""; killed = 0;
      int r = run_kill_retry(a, log, &killed);
      FILE *f = fopen(mark, "r");
      size_t got = f ? fread(n, 1, sizeof n - 1, f) : 0;
      if (f) fclose(f);
      check(r == 0 && !killed && got == 2, "the native module compiler out of its heap: run once, not again, not killed"); }
  }
  printf("%s: %d failed\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
