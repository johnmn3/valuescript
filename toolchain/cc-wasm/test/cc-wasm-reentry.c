/*
 * toolchain/cc-wasm/test/cc-wasm-reentry.c: the regression test of the cc-wasm launcher's fork bomb (2026-12-01 00:37
 * ET). The launcher execs the host vs-aot on the driver; a vs-aot with no native object of the driver compiles one
 * with $CC, and with CC = the launcher that started the launcher again, without end. This binary is the launcher
 * (cc-wasm.c, under the name cc-wasm) and a stand-in host (under the name fake-vs-aot: it does what a cold vs-aot
 * does — execs $CC when CC is set — and exits 0 when it is not). Every run is bounded: at most 256 processes more than
 * this user already has (RLIMIT_NPROC counts all of a uid's tasks), its own process group, killed at 30 s.
 *
 *   cc -O2 -o <out>/cc-wasm-reentry-test toolchain/cc-wasm/test/cc-wasm-reentry.c
 *   (ulimit -u 256 under a uid of its own, else unchanged) timeout 120 <out>/cc-wasm-reentry-test
 *
 * PASS/FAIL a check; exit 0 only when all pass.
 */
#define main launcher_main
#include "../cc-wasm.c"
#undef main
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <signal.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>

static int FAILS;
static char SELF[PATH_MAX], DIR_[PATH_MAX], LAUNCHER[PATH_MAX + 16], HOST[PATH_MAX + 16];

static void check(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); fflush(stdout); if (!ok) FAILS++; }

static int fake_host(void) {
  const char *cc = getenv("CC");
  if (cc && *cc) {   /* a cold vs-aot: compile the driver with $CC */
    execlp(cc, cc, "-c", "driver.c", (char *) 0);
    return 127;
  }
  return 0;
}

static long user_tasks(void) {
  DIR *d = opendir("/proc");
  struct dirent *e, *x;
  long n = 0;
  uid_t me = getuid();
  if (!d) return 0;
  while ((e = readdir(d)) != 0) {
    char p[300];
    struct stat st;
    if (e->d_name[0] < '0' || e->d_name[0] > '9') continue;
    snprintf(p, sizeof p, "/proc/%s/task", e->d_name);
    if (stat(p, &st) != 0 || st.st_uid != me) continue;
    DIR *t = opendir(p);
    if (!t) continue;
    while ((x = readdir(t)) != 0) if (x->d_name[0] != '.') n++;
    closedir(t);
  }
  closedir(d);
  return n;
}

/* runs the launcher with env changes (k=v sets, k= unsets); its exit code, -1 on timeout (group killed) */
static int run(const char *const *envs, int *ms) {
  struct timespec t0, t1;
  int st = 0;
  pid_t p;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  p = fork();
  if (p < 0) { perror("fork"); return -2; }
  if (p == 0) {
    setpgid(0, 0);
    for (int i = 0; envs[i]; i++) {
      char k[256];
      const char *eq = strchr(envs[i], '=');
      snprintf(k, sizeof k, "%.*s", (int) (eq - envs[i]), envs[i]);
      if (eq[1]) setenv(k, eq + 1, 1); else unsetenv(k);
    }
    execl(LAUNCHER, "cc-wasm", "--version", (char *) 0);
    _exit(127);
  }
  setpgid(p, p);
  for (;;) {
    pid_t r = waitpid(p, &st, WNOHANG);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    *ms = (int) ((t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000);
    if (r == p) break;
    if (*ms > 30000) {
      kill(-p, SIGKILL);
      waitpid(p, &st, 0);
      return -1;
    }
    usleep(10000);
  }
  kill(-p, SIGKILL);   /* nothing of the group outlives the run */
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}

int main(int argc, char **argv) {
  const char *base = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  char tmpl[PATH_MAX];
  int ms, rc;
  if (!strcmp(base, "cc-wasm")) return launcher_main(argc, argv);
  if (!strcmp(base, "fake-vs-aot")) return fake_host();
  {
    struct rlimit rl;
    long cap = user_tasks() + 256;
    if (getrlimit(RLIMIT_NPROC, &rl) == 0 && (rl.rlim_cur == RLIM_INFINITY || (long) rl.rlim_cur > cap)) {
      rl.rlim_cur = (rlim_t) cap;
      setrlimit(RLIMIT_NPROC, &rl);
    }
  }
  if (!realpath("/proc/self/exe", SELF)) { perror("self"); return 2; }
  snprintf(tmpl, sizeof tmpl, "%s/cc-wasm-reentry.XXXXXX", getenv("TMPDIR") && *getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
  if (!mkdtemp(tmpl)) { perror("mkdtemp"); return 2; }
  snprintf(DIR_, sizeof DIR_, "%s", tmpl);
  snprintf(LAUNCHER, sizeof LAUNCHER, "%s/cc-wasm", DIR_);
  snprintf(HOST, sizeof HOST, "%s/fake-vs-aot", DIR_);
  if (symlink(SELF, LAUNCHER) || symlink(SELF, HOST)) { perror("symlink"); return 2; }
  {
    char cc[PATH_MAX + 64], h[PATH_MAX + 64], ncc_self[PATH_MAX + 64];
    snprintf(cc, sizeof cc, "CC=%s", LAUNCHER);
    snprintf(h, sizeof h, "VS_CC_WASM_HOST=%s", HOST);
    snprintf(ncc_self, sizeof ncc_self, "VS_CC_WASM_NATIVE_CC=%s", LAUNCHER);
    {
      const char *e[] = {cc, h, "VS_CC_WASM=/bin/true", "VS_CC_WASM_NATIVE_CC=", "VS_CC_WASM_ACTIVE=", 0};
      rc = run(e, &ms);
      printf("  CC=launcher, no native CC: exit %d, %d ms\n", rc, ms);
      check(rc == 0, "CC = the launcher: the host gets no CC, so it does not start the launcher again");
    }
    {
      const char *e[] = {cc, h, "VS_CC_WASM=/bin/true", "VS_CC_WASM_NATIVE_CC=/bin/true", "VS_CC_WASM_ACTIVE=", 0};
      rc = run(e, &ms);
      printf("  native CC /bin/true: exit %d, %d ms\n", rc, ms);
      check(rc == 0, "VS_CC_WASM_NATIVE_CC is the host's CC");
    }
    {
      const char *e[] = {cc, h, "VS_CC_WASM=/bin/true", ncc_self, "VS_CC_WASM_ACTIVE=", 0};
      rc = run(e, &ms);
      printf("  native CC = the launcher (misconfigured): exit %d, %d ms\n", rc, ms);
      check(rc == 125 && ms < 10000, "a CC that leads back to the launcher: the nested launch exits 125 at once, no recursion");
    }
    {
      const char *e[] = {cc, h, "VS_CC_WASM=/bin/true", "VS_CC_WASM_NATIVE_CC=", "VS_CC_WASM_ACTIVE=1", 0};
      rc = run(e, &ms);
      printf("  VS_CC_WASM_ACTIVE preset: exit %d, %d ms\n", rc, ms);
      check(rc == 125, "VS_CC_WASM_ACTIVE set: the launcher refuses before it execs anything");
    }
  }
  unlink(LAUNCHER);
  unlink(HOST);
  rmdir(DIR_);
  printf("%s cc-wasm-reentry (%d failed)\n", FAILS ? "FAIL" : "PASS", FAILS);
  return FAILS ? 1 : 0;
}
