/*
 * aot/test/repl-entry.c: the test of THE REPL ENTRY (vs.c repl_fast). `vs` with no arguments execs the command line
 * the front kept in <cache home>/vs/repl-entry/<sha256 of `vs-repl-v1\n<tree>\n<cwd>`>/argv while the entry's `env`
 * is this process's and every file of its `paths` has the signature of its `stats`; anything else — no entry, a file
 * touched, a variable changed, an argument, the caches off — is the front's. Its tree is a fake one (a front.vs, the
 * committed manifest and a seed front.wasm) and its launcher a stub vs-aot (/bin/echo), so the front "runs" by
 * printing its own command line and nothing compiles; the entry here is written by the test as vs.main.run writes it.
 *
 *   cc -Wno-format-truncation -o <aot>/out/repl-entry-test <aot>/test/repl-entry.c && <aot>/out/repl-entry-test
 *
 * It needs <aot>/out/vs (aot/build.c). It prints PASS or FAIL for each check and exits 0 only when all pass.
 */
#define _GNU_SOURCE
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include "../sha256.h"
#include "../engine-sources.h"

static int FAILS;
static char T[PATH_MAX], VS[PATH_MAX], CWD[PATH_MAX], ROOT[PATH_MAX * 2], ENTRY[PATH_MAX * 3], OUT[8192];

static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void dir(const char *fmt, const char *a) {
  char p[PATH_MAX * 3];
  snprintf(p, sizeof p, fmt, T, a);
  mkdir(p, 0755);
}
/* a file's signature as vs.main.fs stat-sig and vs.c run_stat_sig write it: dev:ino:size:mtime-ns */
static void sig(const char *p, char *out, size_t n) {
  struct stat st;
  if (stat(p, &st) != 0) snprintf(out, n, "-");
  else snprintf(out, n, "%llu:%llu:%lld:%lld", (unsigned long long) st.st_dev, (unsigned long long) st.st_ino,
                (long long) st.st_size, (long long) st.st_mtime * 1000000000LL + ENGINE_MTIME_NSEC(st));
}
/* `vs <args>` in the working directory with `env` in front; its exit, stdout in OUT */
static int vs(const char *env, const char *args) {
  char cmd[PATH_MAX * 6];
  snprintf(cmd, sizeof cmd,
           "cd %s && env -u VS_FRONT -u VS_RUN_CACHE -u VS_COMPILE_CACHE -u VS_REPL_ENTRY -u VS_REPL_ENGINE VSROOT=%s "
           "VS_AOT_DIR=%s/stub VS_AOT_CACHE=%s/cache XDG_CACHE_HOME=%s/xdg %s %s %s 2>%s/err",
           CWD, ROOT, T, T, T, env, VS, args, T);
  FILE *p = popen(cmd, "r");
  if (!p) return -1;
  size_t k = fread(OUT, 1, sizeof OUT - 1, p);
  OUT[k] = 0;
  int st = pclose(p);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
static void expect(int ok, const char *what) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", what);
  if (!ok) { FAILS++; printf("     stdout: %s\n", OUT); }
}
static int front_ran(void) { return strstr(OUT, "--host --inherit-env --env VSROOT=") != 0; }
static int host_ran(void) { return !strcmp(OUT, "REPL-HOST an argument\n"); }
/* the entry's four files, as vs.main.run repl-entry-put! writes them */
static void entry(const char *argv_text, const char *env_text, const char *file) {
  char p[PATH_MAX * 4], s[160], line[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/argv", ENTRY); put(p, argv_text);
  snprintf(p, sizeof p, "%s/env", ENTRY); put(p, env_text);
  snprintf(line, sizeof line, "%s\n", file);
  snprintf(p, sizeof p, "%s/paths", ENTRY); put(p, line);
  sig(file, s, sizeof s - 2);
  strcat(s, "\n");
  snprintf(p, sizeof p, "%s/stats", ENTRY); put(p, s);
}

int main(int argc, char **argv) {
  (void) argc;
  char self[PATH_MAX], p[PATH_MAX * 3], hex[65], line[PATH_MAX * 2], front[PATH_MAX * 2], file[PATH_MAX * 2],
       envt[PATH_MAX * 3], argvt[PATH_MAX];
  ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
  if (r <= 0) { perror(argv[0]); return 2; }
  self[r] = 0;
  *strrchr(self, '/') = 0;
  snprintf(VS, sizeof VS, "%s/vs", self);
  if (access(VS, X_OK) != 0) { fprintf(stderr, "repl-entry-test: no %s (aot/build.c)\n", VS); return 2; }
  const char *tmp = getenv("TMPDIR");
  snprintf(T, sizeof T, "%s/repl-entry-test.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  /* the working directory as the launcher's getcwd names it (a TMPDIR behind a symlink has two names) */
  dir("%s/cwd%s", "");
  snprintf(p, sizeof p, "%s/cwd", T);
  if (chdir(p) != 0 || !getcwd(CWD, sizeof CWD)) { perror(p); return 2; }
  dir("%s/stub%s", ""); dir("%s/stub/out%s", "");
  snprintf(p, sizeof p, "%s/stub/out/vs-aot", T);
  if (symlink("/bin/echo", p) != 0) { perror(p); return 2; }
  /* the tree: a front source, its manifest, a seed */
  dir("%s/tree%s", ""); dir("%s/tree/src%s", ""); dir("%s/tree/src/vs%s", ""); dir("%s/tree/src/vs/main%s", "");
  snprintf(ROOT, sizeof ROOT, "%s/tree", T);
  snprintf(p, sizeof p, "%s/src/vs/main/front.vs", ROOT); put(p, "(ns vs.main.front)\n");
  if (!sha_file(p, hex)) return 2;
  snprintf(line, sizeof line, "%s src/vs/main/front.vs\n", hex);
  snprintf(p, sizeof p, "%s/src/vs/main/front.sources", ROOT); put(p, line);
  snprintf(p, sizeof p, "%s/src/vs/main/front.wasm", ROOT); put(p, "seed");
  snprintf(file, sizeof file, "%s/repl.vs", ROOT); put(file, "(ns repl)\n");

  /* no entry: the front (the stub prints the front's command line; its 11th word is the front it adopted) */
  expect(vs("", "") == 0 && front_ran(), "no entry: `vs` runs the front");
  {
    char buf[sizeof OUT], *w;
    snprintf(buf, sizeof buf, "%s", OUT);
    w = strtok(buf, " \n");
    for (int i = 0; w && i < 10; i++) w = strtok(0, " \n");
    snprintf(front, sizeof front, "%s", w ? w : "");
  }
  /* the entry's directory: <cache home>/vs/repl-entry/<sha256 of vs-repl-v1\n<tree>\n<cwd>> */
  {
    sha256 s;
    sha_init(&s);
    sha_update(&s, "vs-repl-v1\n", 11);
    sha_update(&s, ROOT, strlen(ROOT));
    sha_update(&s, "\n", 1);
    sha_update(&s, CWD, strlen(CWD));
    sha_hex(&s, hex);
    dir("%s/xdg%s", ""); dir("%s/xdg/vs%s", ""); dir("%s/xdg/vs/repl-entry%s", "");
    snprintf(ENTRY, sizeof ENTRY, "%s/xdg/vs/repl-entry/%s", T, hex);
    mkdir(ENTRY, 0755);
  }
  snprintf(argvt, sizeof argvt, "/bin/echo\nREPL-HOST\nan argument\n");
  snprintf(envt, sizeof envt, "VS_REPL_ENGINE=\nVS_FRONT=%s\nHOME=%s\n", front, getenv("HOME") ? getenv("HOME") : "");
  entry(argvt, envt, file);
  expect(*front && vs("", "") == 0 && host_ran(), "the entry stands: `vs` execs the kept command line, not the front");
  expect(vs("", "--help") == 0 && front_ran(), "an argument: the front");
  expect(vs("VS_REPL_ENTRY=0", "") == 0 && front_ran(), "VS_REPL_ENTRY=0: the front");
  expect(vs("VS_RUN_CACHE=0", "") == 0 && front_ran(), "VS_RUN_CACHE=0: the front");
  expect(vs("VS_REPL_ENGINE=/other/engine.vs", "") == 0 && front_ran(), "a variable of the entry changed: the front");
  expect(vs("", "") == 0 && host_ran(), "the variable as kept again: the entry");
  put(file, "(ns repl) ;; edited\n");
  expect(vs("", "") == 0 && front_ran(), "a file of the entry rewritten (not committed): the front");
  entry(argvt, envt, file);
  expect(vs("", "") == 0 && host_ran(), "kept again for the new file: the entry");
  snprintf(p, sizeof p, "VS_FRONT=%s/another-front.wasm\n", T);
  entry(argvt, p, file);
  expect(vs("", "") == 0 && front_ran(), "an entry kept by another front: the front");
  entry("echo\nREPL-HOST\nan argument\n", envt, file);
  expect(vs("", "") == 0 && front_ran(), "a command that is no absolute path: the front");
  entry("/bin/echo\nREPL-HOST\nan argument", envt, file);
  expect(vs("", "") == 0 && front_ran(), "an argv cut short (no final newline): the front");
  entry(argvt, envt, file);
  unlink(file);
  expect(vs("", "") == 0 && front_ran(), "a file of the entry gone: the front");

  char cmd[PATH_MAX + 16];
  snprintf(cmd, sizeof cmd, "rm -rf %s", T);
  if (!FAILS && system(cmd) != 0) fprintf(stderr, "repl-entry-test: %s left behind\n", T);
  printf("repl-entry-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
