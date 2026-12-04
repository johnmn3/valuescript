/*
 * aot/test/front-key.c: the test of THE FRONT IS THE TREE'S (vs.c sibling_adopt; front_key removed 2026-11-30). A tree's front lives in
 * <cache>/front/<its realpath, / as %>; a tree whose front sources equal another's adopts that front, and a tree
 * whose sources differ never runs another tree's front. Its trees are three fake ones (a front.vs, the committed
 * manifest and a seed front.wasm), and its launcher is a stub vs-aot (/bin/echo), so `vs` prints the front it would
 * run and nothing compiles. A tree whose cached front is stale and whose committed seed is current (a pull that
 * brought the seed minted for its sources) adopts the seed and rebuilds nothing.
 *
 *   cc -Wno-format-truncation -o <aot>/out/front-key-test <aot>/test/front-key.c && <aot>/out/front-key-test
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

static int FAILS;
static char T[PATH_MAX], VS[PATH_MAX];

static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void tree(const char *name, const char *front_src) {
  char p[PATH_MAX * 2], hex[65], line[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/%s/src/vs/main", T, name);
  char cmd[PATH_MAX * 3];
  snprintf(cmd, sizeof cmd, "%s/%s", T, name); mkdir(cmd, 0755);
  snprintf(cmd, sizeof cmd, "%s/%s/src", T, name); mkdir(cmd, 0755);
  snprintf(cmd, sizeof cmd, "%s/%s/src/vs", T, name); mkdir(cmd, 0755);
  mkdir(p, 0755);
  snprintf(line, sizeof line, "%s/front.vs", p); put(line, front_src);
  if (!sha_file(line, hex)) exit(2);
  snprintf(line, sizeof line, "%s/front.wasm", p); put(line, "seed");
  char man[PATH_MAX * 2];
  snprintf(man, sizeof man, "%s/front.sources", p);
  snprintf(line, sizeof line, "%s src/vs/main/front.vs\n", hex);
  put(man, line);
}
/* `vs` over tree `name`: the front path the stub launcher was handed (the 11th word echo prints), or "" and its exit */
static int front_of(const char *name, char *out, size_t n) {
  char cmd[PATH_MAX * 4];
  snprintf(cmd, sizeof cmd, "cd %s && VSROOT=%s/%s VS_AOT_DIR=%s/stub VS_AOT_CACHE=%s/cache %s 2>%s/err-%s",
           T, T, name, T, T, VS, T, name);
  FILE *p = popen(cmd, "r");
  char buf[PATH_MAX * 4] = {0};
  if (!p) return -1;
  size_t k = fread(buf, 1, sizeof buf - 1, p);
  buf[k] = 0;
  int st = pclose(p);
  out[0] = 0;
  char *w = strtok(buf, " \n");
  for (int i = 0; w && i < 10; i++) w = strtok(0, " \n");   /* echo drops argv0: --host --inherit-env, three --env pairs, --dir /::/, then <front> */
  if (w) snprintf(out, n, "%s", w);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
static void expect(int ok, const char *what) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", what);
  if (!ok) FAILS++;
}

int main(int argc, char **argv) {
  (void) argc;
  char self[PATH_MAX], a[PATH_MAX], b[PATH_MAX], c[PATH_MAX], a2[PATH_MAX], p[PATH_MAX * 2];
  ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
  if (r <= 0) { perror(argv[0]); return 2; }
  self[r] = 0;
  *strrchr(self, '/') = 0;
  snprintf(VS, sizeof VS, "%s/vs", self);
  if (access(VS, X_OK) != 0) { fprintf(stderr, "front-key-test: no %s (aot/build.c)\n", VS); return 2; }
  const char *tmp = getenv("TMPDIR");
  snprintf(T, sizeof T, "%s/front-key-test.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  snprintf(p, sizeof p, "%s/stub", T); mkdir(p, 0755);
  snprintf(p, sizeof p, "%s/stub/out", T); mkdir(p, 0755);
  snprintf(p, sizeof p, "%s/stub/out/vs-aot", T);
  if (symlink("/bin/echo", p) != 0) { perror(p); return 2; }
  tree("a", "(ns vs.main.front) ;; one\n");
  tree("b", "(ns vs.main.front) ;; one\n");
  tree("c", "(ns vs.main.front) ;; two\n");
  int ea = front_of("a", a, sizeof a), eb = front_of("b", b, sizeof b), ec = front_of("c", c, sizeof c);
  expect(ea == 0 && eb == 0 && ec == 0, "each tree adopts its seed (exit 0)");
  /* THE FRONT IS THE TREE'S (vs.c sibling_adopt): b, its front sources equal to a's, adopts a's front — no rebuild —
   * into its own directory (front_key's one shared directory removed, coordinator 7:04 PM ET follow-up, 2026-11-30) */
  char eb_log[PATH_MAX + 16], eb_text[4096] = {0};
  snprintf(eb_log, sizeof eb_log, "%s/err-b", T);
  { FILE *ef = fopen(eb_log, "r"); if (ef) { size_t k = fread(eb_text, 1, sizeof eb_text - 1, ef); eb_text[k] = 0; fclose(ef); } }
  expect(*a && *b && strcmp(a, b) != 0 && strstr(eb_text, "/a's (its sources and this tree's are byte-identical)"),
         "two trees with equal front sources: the second adopts the first's front (no rebuild)");
  expect(*c && strcmp(a, c) != 0, "a tree whose front sources differ has its own front");
  snprintf(p, sizeof p, "%s/a/src/vs/main/front.vs", T);
  put(p, "(ns vs.main.front) ;; one, edited\n");
  int ea2 = front_of("a", a2, sizeof a2);
  /* the edit leaves the seed stale, so `vs` rebuilds; the stub compiles nothing and the rebuild fails (75), and
   * the point is that tree b's front is not what runs */
  expect(ea2 == 75 && strcmp(a2, b) != 0, "an edited tree does not run the other tree's front (rebuild attempted, exit 75)");
  char again[PATH_MAX];
  expect(front_of("b", again, sizeof again) == 0 && !strcmp(again, b), "the other tree's front is untouched");
  /* A PULL THAT BRINGS ITS SEED (vs.c, 2026-12-01): tree c's front source changes and so does its committed seed,
   * minted for it. The cached front is stale and the seed is current, so the seed is adopted — no rebuild (the stub
   * compiles nothing: a rebuild exits 75) — and the tree's front is the new seed's bytes. Before, the seed was tried
   * only for a cache with no front: a fresh clone was fast and a pulled checkout rebuilt with its old front. */
  {
    char c2[PATH_MAX], q[PATH_MAX * 2], hex[65], line[PATH_MAX * 2], ec_text[4096] = {0}, got[64] = {0};
    snprintf(q, sizeof q, "%s/c/src/vs/main/front.vs", T);
    put(q, "(ns vs.main.front) ;; two, pulled\n");
    if (!sha_file(q, hex)) return 2;
    snprintf(q, sizeof q, "%s/c/src/vs/main/front.wasm", T);
    put(q, "seed pulled");
    snprintf(q, sizeof q, "%s/c/src/vs/main/front.sources", T);
    snprintf(line, sizeof line, "%s src/vs/main/front.vs\n", hex);
    put(q, line);
    int ec2 = front_of("c", c2, sizeof c2);
    snprintf(q, sizeof q, "%s/err-c", T);
    { FILE *ef = fopen(q, "r"); if (ef) { size_t k = fread(ec_text, 1, sizeof ec_text - 1, ef); ec_text[k] = 0; fclose(ef); } }
    { FILE *ff = *c2 ? fopen(c2, "r") : 0; if (ff) { size_t k = fread(got, 1, sizeof got - 1, ff); got[k] = 0; fclose(ff); } }
    expect(ec2 == 0 && !strcmp(c2, c) && strstr(ec_text, "the front is the committed seed") && !strcmp(got, "seed pulled"),
           "a stale cached front and a current seed: the seed is adopted (no rebuild)");
  }
  char cmd[PATH_MAX + 16];
  snprintf(cmd, sizeof cmd, "rm -rf %s", T);
  if (!FAILS && system(cmd) != 0) fprintf(stderr, "front-key-test: %s left behind\n", T);
  printf("front-key-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
