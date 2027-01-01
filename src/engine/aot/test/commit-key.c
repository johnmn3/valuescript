/*
 * aot/test/commit-key.c: the test of FRESHNESS IS THE COMMIT in vs.c (John 9:54-9:55 PM ET 2026-11-30: "a build level
 * feature ... that notices when the commit has changed, and then triggers the rebuild from outside"; "the old build
 * would build the new build"; 11:00 PM ET, P1). Its tree is a fake one in a git repository (a front.vs, the committed
 * manifest and a seed front.wasm), its launcher a stub vs-aot (/bin/echo: the front's argv printed, nothing compiles).
 * It checks: the tree's commit stamp; a stamped commit that reads no manifest (the cached front's manifest removed, and
 * nothing notices); a new commit that leaves the front's sources unchanged (the stamp moves, nothing rebuilds); a dirty
 * tree (the stamp says so); a commit that changes the front's sources on a clean tree (UPGRADES ARE EXPLICIT: the installed front runs,
 * nothing compiles); and the same with VS_UPGRADE=1 (the refresh, the cached old front as the builder). THE -e ENTRY's checks (a compiled module kept per expression) were deleted with it, 2026-12-08.
 *
 *   cc -Wno-format-truncation -o <aot>/out/commit-key-test <aot>/test/commit-key.c && <aot>/out/commit-key-test
 *
 * The engine under test is <aot> without its prebuilt/: <aot>'s files linked into the scratch tree, and a copy of its
 * launcher, which finds its own engine by its own path. MEASURED before (2026-12-25, 5febf4addbf): beside a pack's own
 * front (<aot>/prebuilt/front) the first four checks failed, the first launch having installed that front, whose manifest
 * is no fake tree's. The last check puts a pack's front beside it and expects it installed.
 *
 * It needs <aot>/out/vs (aot/build.c) and git on PATH. It prints PASS or FAIL for each check and exits 0 only when all
 * pass.
 */
#define _GNU_SOURCE
#include <dirent.h>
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
/* every entry of `from` linked into `to`, but the one named `skip` */
static void link_all(const char *from, const char *to, const char *skip) {
  DIR *d = opendir(from);
  if (!d) { perror(from); exit(2); }
  for (struct dirent *e; (e = readdir(d));) {
    char a[PATH_MAX * 2], b[PATH_MAX * 2];
    if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..") || !strcmp(e->d_name, skip)) continue;
    snprintf(a, sizeof a, "%s/%s", from, e->d_name);
    snprintf(b, sizeof b, "%s/%s", to, e->d_name);
    if (symlink(a, b) != 0) { perror(b); exit(2); }
  }
  closedir(d);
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
static int vs_e_with(const char *env) {
  char cmd[PATH_MAX * 6], o[PATH_MAX + 16], e[PATH_MAX + 16];
  snprintf(o, sizeof o, "%s/out", T);
  snprintf(e, sizeof e, "%s/err", T);
  snprintf(cmd, sizeof cmd,
           "cd %s && env -u VS_FRONT -u VS_WORKERS -u VS_MAX_THREADS -u VS_RUN_CACHE -u VS_UPGRADE %s VSROOT=%s VS_AOT_DIR=%s/stub "
           "VS_AOT_CACHE=%s/cache XDG_CACHE_HOME=%s/xdg %s -e '(+ 1 2 3)' >%s 2>%s",
           R, env, R, T, T, T, VS, o, e);
  int rc = sh(cmd);
  slurp(o, OUT, sizeof OUT);
  slurp(e, ERR, sizeof ERR);
  return rc;
}
static int vs_e(void) { return vs_e_with(""); }
static void expect(int ok, const char *what) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", what);
  if (!ok) { FAILS++; fprintf(stderr, "  out: %s  err: %s\n", OUT, ERR); }
}

int main(int argc, char **argv) {
  (void) argc;
  char self[PATH_MAX], p[PATH_MAX * 3], hex[65], h[64], stamp[PATH_MAX * 3], st[128];
  ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
  if (r <= 0) { perror(argv[0]); return 2; }
  self[r] = 0;
  *strrchr(self, '/') = 0;
  snprintf(p, sizeof p, "%s/vs", self);
  if (access(p, X_OK) != 0) { fprintf(stderr, "commit-key-test: no %s (aot/build.c)\n", p); return 2; }
  const char *tmp = getenv("TMPDIR");
  snprintf(T, sizeof T, "%s/commit-key-test.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  snprintf(p, sizeof p, "mkdir -p %s/stub/out %s/t/src/vs/main %s/cache %s/xdg %s/aot/out && cp %s/vs %s/aot/out/vs", T, T, T, T, T, self, T);
  if (sh(p) != 0) return 2;
  snprintf(VS, sizeof VS, "%s/aot/out/vs", T);
  { char to[PATH_MAX * 2], from[PATH_MAX];
    snprintf(to, sizeof to, "%s/aot/out", T);
    link_all(self, to, "vs");
    snprintf(from, sizeof from, "%s", self);
    *strrchr(from, '/') = 0;
    snprintf(to, sizeof to, "%s/aot", T);
    snprintf(p, sizeof p, "%s/prebuilt", from);
    int packed = access(p, F_OK) == 0;
    link_all(from, to, "out");
    snprintf(p, sizeof p, "%s/prebuilt", to);
    if (packed && unlink(p) != 0) { perror(p); return 2; } }
  snprintf(p, sizeof p, "%s/stub/out/vs-aot", T);
  if (symlink("/bin/echo", p) != 0) { perror(p); return 2; }
  snprintf(R, sizeof R, "%s/t", T);
  snprintf(p, sizeof p, "%s/src/vs/main/front.vs", R); put(p, "(ns vs.main.front) ;; one\n");
  if (!sha_file(p, hex)) return 2;
  snprintf(p, sizeof p, "%s/src/vs/main/front.wasm", R); put(p, "seed");
  { char l[128]; snprintf(l, sizeof l, "%s src/vs/main/front.vs\n", hex);
    snprintf(p, sizeof p, "%s/src/vs/main/front.sources", R); put(p, l); }
  snprintf(p, sizeof p, "%s/README", R); put(p, "one\n");
  snprintf(p, sizeof p, "%s/src/vs/lib.vs", R); put(p, "(ns vs.lib) ;; one\n");
  git("init -q");
  git("add -A");
  git("commit -q -m N");
  head(h);
  char real[PATH_MAX], mine[PATH_MAX];
  if (!realpath(R, real)) return 2;
  snprintf(mine, sizeof mine, "%s", real);
  for (char *q = mine; *q; q++) if (*q == '/') *q = '%';
  snprintf(stamp, sizeof stamp, "%s/cache/front/%s/commit", T, mine);

  /* 1. a first launch: the seed adopted, the stamp written for this commit (clean), the front's -e runs */
  int rc = vs_e();
  slurp(stamp, st, sizeof st);
  st[strcspn(st, "\n")] = 0;
  expect(rc == 0 && strstr(OUT, "--host") && !strcmp(st, h), "first launch: the stamp is this commit (clean); the front's -e runs");

  /* 2. the stamp held: the cached front's manifest removed — a launch that hashed the front's sources would rebuild
   * (the stub compiles nothing: exit 75); a stamped commit never looks */
  snprintf(p, sizeof p, "%s/cache/front/%s/front.sources", T, mine);
  char saved[4096];
  slurp(p, saved, sizeof saved);
  unlink(p);
  rc = vs_e();
  expect(rc == 0 && strstr(OUT, "--host") && !strstr(ERR, "rebuild"), "stamped commit: no manifest read, no rebuild");
  put(p, saved);

  /* 3. a new commit that leaves the front's sources unchanged: the stamp moves, nothing rebuilds */
  snprintf(p, sizeof p, "%s/README", R); put(p, "two\n");
  git("commit -q -am N+1");
  char h1[64];
  head(h1);
  rc = vs_e();
  slurp(stamp, st, sizeof st);
  st[strcspn(st, "\n")] = 0;
  expect(rc == 0 && strstr(OUT, "--host") && !strcmp(st, h1) && !strstr(ERR, "rebuild"), "new commit, front sources unchanged: the stamp moves, no rebuild");

  /* 4. an edit no compile reads (vs.c COMPILE_READS): the stamp is clean (John 2026-12-23: "ignore unrelated edits") */
  git("commit -q --allow-empty -m N+2");
  char h2[64];
  head(h2);
  snprintf(p, sizeof p, "%s/README", R); put(p, "unrelated\n");
  rc = vs_e();
  slurp(stamp, st, sizeof st);
  st[strcspn(st, "\n")] = 0;
  expect(rc == 0 && strstr(OUT, "--host") && !strcmp(st, h2), "README edited: the stamp is this commit (clean)");
  git("checkout -q -- README");

  /* 4b. an edited library source, which compiled code is built from: the stamp says so */
  git("commit -q --allow-empty -m N+3");
  char h3[64];
  head(h3);
  snprintf(p, sizeof p, "%s/src/vs/lib.vs", R); put(p, "(ns vs.lib) ;; dirty\n");
  rc = vs_e();
  slurp(stamp, st, sizeof st);
  st[strcspn(st, "\n")] = 0;
  char want[96];
  snprintf(want, sizeof want, "%s dirty", h3);
  expect(rc == 0 && strstr(OUT, "--host") && !strcmp(st, want), "a library source edited: stamp `<sha> dirty`");
  git("checkout -q -- src/vs/lib.vs");

  /* 5. a commit that changes the front's sources, on a clean tree: UPGRADES ARE EXPLICIT (vs.c; John 2026-12-04) —
   * the installed front runs, nothing compiles, and it says `bin/vs upgrade` rebuilds it */
  snprintf(p, sizeof p, "%s/src/vs/main/front.vs", R); put(p, "(ns vs.main.front) ;; two\n");
  git("commit -q -am N+4");
  rc = vs_e();
  expect(rc == 0 && strstr(OUT, "--host") && strstr(ERR, "running the installed front (no compile)") && !strstr(ERR, "rebuilding it with"),
         "new commit changing the front: the installed front runs, no compile");

  /* 6. the same commit with VS_UPGRADE=1 (bin/vs upgrade): the refresh runs, the cached (old) front the builder */
  rc = vs_e_with("VS_UPGRADE=1");
  snprintf(p, sizeof p, "rebuilding it with %s/cache/front/%s/front.wasm", T, mine);
  expect(rc == 75 && strstr(ERR, p), "VS_UPGRADE=1: the old cached front rebuilds it (stub: exit 75)");

  /* 7. a pack's own front beside the engine and no front cached: it is installed, whatever tree it was packed from */
  snprintf(p, sizeof p, "rm -rf %s/cache/front && mkdir -p %s/aot/prebuilt/front", T, T);
  if (sh(p) != 0) return 2;
  snprintf(p, sizeof p, "%s/aot/prebuilt/front/front.wasm", T); put(p, "pack");
  snprintf(p, sizeof p, "%s/aot/prebuilt/front/front.names", T); put(p, "");
  snprintf(p, sizeof p, "%s/aot/prebuilt/front/front.sources", T); put(p, "0 src/vs/main/front.vs\n");
  rc = vs_e();
  snprintf(p, sizeof p, "%s/cache/front/%s/front.wasm", T, mine);
  slurp(p, saved, sizeof saved);
  expect(rc == 0 && strstr(OUT, "--host") && strstr(ERR, "the front is this engine pack's own") && !strcmp(saved, "pack"),
         "no front cached, a pack's front beside the engine: it is installed and runs");

  snprintf(p, sizeof p, "rm -rf %s", T);
  if (!FAILS && system(p) != 0) fprintf(stderr, "commit-key-test: %s left behind\n", T);
  printf("commit-key-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
