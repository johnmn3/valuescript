/*
 * aot/test/front-key.c: the test of THE FRONT'S CACHE KEY (vs.c front_key). A tree's front lives in
 * <cache>/front/<digest of its front sources>, so two trees whose front sources are equal share one front, and a tree
 * whose sources differ never runs another tree's front. Its trees are three fake ones (a front.vs, the committed
 * manifest and a seed front.wasm), and its launcher is a stub vs-aot (/bin/echo), so `vs` prints the front it would
 * run and nothing compiles.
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
  expect(*a && !strcmp(a, b), "two trees with equal front sources share one front");
  expect(*c && strcmp(a, c) != 0, "a tree whose front sources differ has its own front");
  snprintf(p, sizeof p, "%s/a/src/vs/main/front.vs", T);
  put(p, "(ns vs.main.front) ;; one, edited\n");
  int ea2 = front_of("a", a2, sizeof a2);
  /* the edit leaves the seed stale, so `vs` rebuilds; the stub compiles nothing and the rebuild fails (75), and
   * the point is that tree b's front is not what runs */
  expect(ea2 == 75 && strcmp(a2, b) != 0, "an edited tree does not run the other tree's front (rebuild attempted, exit 75)");
  char again[PATH_MAX];
  expect(front_of("b", again, sizeof again) == 0 && !strcmp(again, b), "the other tree's front is untouched");
  char cmd[PATH_MAX + 16];
  snprintf(cmd, sizeof cmd, "rm -rf %s", T);
  if (!FAILS && system(cmd) != 0) fprintf(stderr, "front-key-test: %s left behind\n", T);
  printf("front-key-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
