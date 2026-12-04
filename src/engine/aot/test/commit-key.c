/*
 * aot/test/commit-key.c: the test of FRESHNESS IS THE COMMIT in vs.c (John 9:54-9:55 PM ET 2026-11-30: "a build level
 * feature ... that notices when the commit has changed, and then triggers the rebuild from outside"; "the old build
 * would build the new build"; 11:00 PM ET, P1). Its tree is a fake one in a git repository (a front.vs, the committed
 * manifest and a seed front.wasm, and lib.vs, the one source of a fake -e entry), its launcher a stub vs-aot (/bin/echo:
 * the front's argv printed, nothing compiles), and its -e entry's embedder a stub script that prints 6. It checks:
 * the tree's commit stamp; an entry certified for the commit; a commit hit that runs before any front work (the cached
 * front's manifest removed, and nothing notices); a new commit that leaves the entry's sources byte-identical (adopted,
 * nothing compiles); one that changes them (the front's -e runs); a dirty tree (nothing certified); an entry file edited
 * after its commit hit (not served); and a commit that
 * changes the front's sources (the refresh, the cached old front as the builder).
 *
 *   cc -Wno-format-truncation -o <aot>/out/commit-key-test <aot>/test/commit-key.c && <aot>/out/commit-key-test
 *
 * It needs <aot>/out/vs (aot/build.c) and git on PATH. It prints PASS or FAIL for each check and exits 0 only when all
 * pass.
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

static int FAILS;
static char T[PATH_MAX], VS[PATH_MAX], R[PATH_MAX], OUT[8192], ERR[8192];

static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void slurp(const char *path, char *buf, size_t n) {
  FILE *f = fopen(path, "r");
  buf[0] = 0;
  if (!f) return;
  size_t k = fread(buf, 1, n - 1, f);
  buf[k] = 0;
  fclose(f);
}
static int sh(const char *cmd) {
  int st = system(cmd);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
static void git(const char *args) {
  char cmd[PATH_MAX * 2];
  snprintf(cmd, sizeof cmd, "git -C %s -c user.name=t -c user.email=t@t %s >/dev/null 2>&1", R, args);
  if (sh(cmd) != 0) { fprintf(stderr, "commit-key-test: git %s failed\n", args); exit(2); }
}
static void head(char *out) {
  char cmd[PATH_MAX * 2];
  snprintf(cmd, sizeof cmd, "git -C %s rev-parse HEAD", R);
  FILE *p = popen(cmd, "r");
  out[0] = 0;
  if (p) { if (fgets(out, 64, p)) out[strcspn(out, "\n")] = 0; pclose(p); }
}
/* `vs -e '(+ 1 2 3)'` in the tree: its exit; stdout in OUT, stderr in ERR */
static int vs_e(void) {
  char cmd[PATH_MAX * 6], o[PATH_MAX + 16], e[PATH_MAX + 16];
  snprintf(o, sizeof o, "%s/out", T);
  snprintf(e, sizeof e, "%s/err", T);
  snprintf(cmd, sizeof cmd,
           "cd %s && env -u VS_FRONT -u VS_WORKERS -u VS_MAX_THREADS -u VS_RUN_CACHE VSROOT=%s VS_AOT_DIR=%s/stub "
           "VS_AOT_CACHE=%s/cache XDG_CACHE_HOME=%s/xdg %s -e '(+ 1 2 3)' >%s 2>%s",
           R, R, T, T, T, VS, o, e);
  int rc = sh(cmd);
  slurp(o, OUT, sizeof OUT);
  slurp(e, ERR, sizeof ERR);
  return rc;
}
static void sig(const char *p, char *out, size_t n) {
  struct stat st;
  if (stat(p, &st) != 0) { snprintf(out, n, "-"); return; }
  snprintf(out, n, "%llu:%llu:%lld:%lld", (unsigned long long) st.st_dev, (unsigned long long) st.st_ino,
           (long long) st.st_size, (long long) st.st_mtim.tv_sec * 1000000000LL + st.st_mtim.tv_nsec);
}
/* THE -e ENTRY as the front keeps it (vs.main.run run-e-put!): the slot of `(+ 1 2 3)` in this tree and directory */
static char SLOT[PATH_MAX * 2];
static void entry(void) {
  char key[PATH_MAX * 3], hex[65], p[PATH_MAX * 3], s[256], cwd[PATH_MAX];
  if (!realpath(R, cwd)) exit(2);
  snprintf(key, sizeof key, "vs-e-v1\n%s\n%s\n(+ 1 2 3)", R, cwd);
  sha256 h;
  sha_init(&h);
  sha_update(&h, key, strlen(key));
  sha_hex(&h, hex);
  snprintf(SLOT, sizeof SLOT, "%s/xdg/vs/run-e/%s", T, hex);
  snprintf(p, sizeof p, "rm -rf %s && mkdir -p %s", SLOT, SLOT);
  if (sh(p) != 0) exit(2);
  snprintf(p, sizeof p, "%s/env", SLOT); put(p, "");
  snprintf(p, sizeof p, "%s/embedder", SLOT);
  { char e[PATH_MAX + 16]; snprintf(e, sizeof e, "%s/emb.sh", T); put(p, e); }
  snprintf(p, sizeof p, "%s/prog.threads.wasm", SLOT); put(p, "module");
  snprintf(p, sizeof p, "%s/prog.threads.wasm.tcb.json", SLOT); put(p, "{}");
  char lib[PATH_MAX + 16];
  snprintf(lib, sizeof lib, "%s/lib.vs", R);
  snprintf(p, sizeof p, "%s/paths", SLOT);
  { char l[PATH_MAX + 16]; snprintf(l, sizeof l, "%s\n", lib); put(p, l); }
  sig(lib, s, sizeof s);
  snprintf(p, sizeof p, "%s/stats", SLOT);
  { char l[300]; snprintf(l, sizeof l, "%s\n", s); put(p, l); }
}
static void slot_file(const char *name, char *buf, size_t n) {
  char p[PATH_MAX * 3];
  snprintf(p, sizeof p, "%s/%s", SLOT, name);
  slurp(p, buf, n);
  buf[strcspn(buf, "\n")] = 0;
}
static void expect(int ok, const char *what) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", what);
  if (!ok) { FAILS++; fprintf(stderr, "  out: %s  err: %s\n", OUT, ERR); }
}

int main(int argc, char **argv) {
  (void) argc;
  char self[PATH_MAX], p[PATH_MAX * 3], hex[65], h[64], c[64], stamp[PATH_MAX * 3], st[128];
  ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
  if (r <= 0) { perror(argv[0]); return 2; }
  self[r] = 0;
  *strrchr(self, '/') = 0;
  snprintf(VS, sizeof VS, "%s/vs", self);
  if (access(VS, X_OK) != 0) { fprintf(stderr, "commit-key-test: no %s (aot/build.c)\n", VS); return 2; }
  const char *tmp = getenv("TMPDIR");
  snprintf(T, sizeof T, "%s/commit-key-test.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  snprintf(p, sizeof p, "mkdir -p %s/stub/out %s/t/src/vs/main %s/cache %s/xdg", T, T, T, T);
  if (sh(p) != 0) return 2;
  snprintf(p, sizeof p, "%s/stub/out/vs-aot", T);
  if (symlink("/bin/echo", p) != 0) { perror(p); return 2; }
  snprintf(p, sizeof p, "%s/emb.sh", T);
  put(p, "#!/bin/sh\necho 6\n");
  chmod(p, 0755);
  snprintf(R, sizeof R, "%s/t", T);
  snprintf(p, sizeof p, "%s/src/vs/main/front.vs", R); put(p, "(ns vs.main.front) ;; one\n");
  if (!sha_file(p, hex)) return 2;
  snprintf(p, sizeof p, "%s/src/vs/main/front.wasm", R); put(p, "seed");
  { char l[128]; snprintf(l, sizeof l, "%s src/vs/main/front.vs\n", hex);
    snprintf(p, sizeof p, "%s/src/vs/main/front.sources", R); put(p, l); }
  snprintf(p, sizeof p, "%s/lib.vs", R); put(p, "(def answer 41)\n");
  snprintf(p, sizeof p, "%s/README", R); put(p, "one\n");
  git("init -q");
  git("add -A");
  git("commit -q -m N");
  head(h);
  char real[PATH_MAX], mine[PATH_MAX];
  if (!realpath(R, real)) return 2;
  snprintf(mine, sizeof mine, "%s", real);
  for (char *q = mine; *q; q++) if (*q == '/') *q = '%';
  snprintf(stamp, sizeof stamp, "%s/cache/front/%s/commit", T, mine);

  /* 1. a first launch: the seed adopted, the stamp written for this commit (clean), the front's -e runs (a miss) */
  int rc = vs_e();
  slurp(stamp, st, sizeof st);
  st[strcspn(st, "\n")] = 0;
  expect(rc == 0 && strstr(OUT, "--host") && !strcmp(st, h), "first launch: the stamp is this commit (clean); a miss runs the front's -e");

  /* 2. the entry the front keeps; the next launch certifies it for this commit (its stats hold) and runs it */
  entry();
  rc = vs_e();
  slot_file("commit", c, sizeof c);
  expect(rc == 0 && !strcmp(OUT, "6\n") && !strcmp(c, h), "a kept entry is certified for this commit and runs (6)");

  /* 3. THE COMMIT HIT: the cached front's manifest removed — a launch that hashed the front's sources would rebuild
   * (the stub compiles nothing: exit 75); a commit hit never looks */
  snprintf(p, sizeof p, "%s/cache/front/%s/front.sources", T, mine);
  char saved[4096];
  slurp(p, saved, sizeof saved);
  unlink(p);
  rc = vs_e();
  expect(rc == 0 && !strcmp(OUT, "6\n") && !strstr(ERR, "rebuild"), "commit hit: runs before any front work (no manifest read)");
  put(p, saved);

  /* 4. a new commit that leaves the entry's sources byte-identical: adopted, nothing compiles */
  snprintf(p, sizeof p, "%s/README", R); put(p, "two\n");
  git("commit -q -am N+1");
  char h1[64];
  head(h1);
  rc = vs_e();
  slot_file("commit", c, sizeof c);
  slurp(stamp, st, sizeof st);
  st[strcspn(st, "\n")] = 0;
  expect(rc == 0 && !strcmp(OUT, "6\n") && !strcmp(c, h1) && !strcmp(st, h1) && strstr(ERR, "adopted"),
         "new commit, entry sources unchanged: the stamp moves, the entry is adopted (no compile), 6");

  /* 5. a new commit that changes an entry source: not adopted, not a stat hit — the front's -e runs */
  snprintf(p, sizeof p, "%s/lib.vs", R); put(p, "(def answer 42) ;; changed\n");
  git("commit -q -am N+2");
  rc = vs_e();
  slot_file("commit", c, sizeof c);
  expect(rc == 0 && strstr(OUT, "--host") && strcmp(c, h1) == 0, "new commit, entry source changed: the front's -e runs (the entry not served)");

  /* 6. a dirty tree: the stamp says so, and a valid entry runs but is not certified */
  git("commit -q --allow-empty -m N+3");
  char h3[64];
  head(h3);
  snprintf(p, sizeof p, "%s/README", R); put(p, "dirty\n");
  entry();
  rc = vs_e();
  slot_file("commit", c, sizeof c);
  slurp(stamp, st, sizeof st);
  st[strcspn(st, "\n")] = 0;
  char want[96];
  snprintf(want, sizeof want, "%s dirty", h3);
  expect(rc == 0 && !strcmp(OUT, "6\n") && !*c && !strcmp(st, want), "dirty tree: stamp `<sha> dirty`, the entry runs uncertified");
  git("checkout -q -- README");

  /* 6b. the commit hit with a file of the entry edited and not committed (MEASURED 2026-12-01 2:41 AM ET on the real
   * front: answer.vs 42 -> 43 uncommitted still printed 42): not served, its certificate dropped, the front's -e runs */
  git("commit -q --allow-empty -m N+3b");
  char h3b[64];
  head(h3b);
  entry();
  rc = vs_e();
  slot_file("commit", c, sizeof c);
  int certified = rc == 0 && !strcmp(OUT, "6\n") && !strcmp(c, h3b);
  snprintf(p, sizeof p, "%s/lib.vs", R); put(p, "(def answer 43) ;; not committed\n");
  rc = vs_e();
  slot_file("commit", c, sizeof c);
  expect(certified && rc == 0 && strstr(OUT, "--host") && !*c,
         "commit hit, an entry file edited and not committed: not served, certificate dropped, the front's -e runs");
  /* 6c. the front keeps the edited entry again (entry(): its stats the edited lib.vs's) under the clean stamp: the tree
   * is asked now — dirty — so the entry is marked `<sha> dirty`, not certified (MEASURED 2026-12-01 2:50 AM ET on the
   * real front: it was certified for HEAD); it runs, and runs again without the tree asked */
  entry();
  rc = vs_e();
  slot_file("commit", c, sizeof c);
  char want3b[96];
  snprintf(want3b, sizeof want3b, "%s dirty", h3b);
  int marked = rc == 0 && !strcmp(OUT, "6\n") && !strcmp(c, want3b);
  rc = vs_e();
  expect(marked && rc == 0 && !strcmp(OUT, "6\n"), "an entry kept after an uncommitted edit under a clean stamp: marked `<sha> dirty`, not certified, runs");
  git("checkout -q -- lib.vs");

  /* 7. a commit that changes the front's sources: the refresh runs, the cached (old) front the builder */
  snprintf(p, sizeof p, "%s/src/vs/main/front.vs", R); put(p, "(ns vs.main.front) ;; two\n");
  git("commit -q -am N+4");
  rc = vs_e();
  snprintf(p, sizeof p, "rebuilding it with %s/cache/front/%s/front.wasm", T, mine);
  expect(rc == 75 && strstr(ERR, p), "new commit changing the front: the old cached front rebuilds it (stub: exit 75)");

  snprintf(p, sizeof p, "rm -rf %s", T);
  if (!FAILS && system(p) != 0) fprintf(stderr, "commit-key-test: %s left behind\n", T);
  printf("commit-key-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
