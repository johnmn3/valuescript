/*
 * aot/test/eve-first.c: ON A FRESH INSTALL A PROGRAM OVER EVE COMPILES ITS OWN DEFINITIONS AND NO OTHER. The engine pack carries
 * eve's stream (eve's records linked as one library) and the machine code of eve's definitions, both from its own run of
 * toolchain/engine-prebuilt/gate/eve.vs (build-and-pack.sh); the install puts the stream into the cache (fetch.sh seed_streams).
 * Before, a machine's first such program made the stream and compiled every definition of eve itself.
 *
 *   cc -Wno-format-truncation -o eve-first <aot>/test/eve-first.c && ./eve-first <tree> [summary-file]
 *
 * <tree> is a checkout with its engine pack installed (gate-fresh-clone.sh's). The home and the cache are the test's own, empty
 * but for what the install seeds. The program is one no pack has seen: a function of its own over a vs.atom, run with
 * VS_AOT_MAX_COMPILE at 64, so vs-aot refuses it when more than 64 of its files are missing from the pack. No stream may be made.
 * PASS or FAIL a row; exit 0 only when all pass.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <limits.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static char TREE[PATH_MAX], W[PATH_MAX], OUT[8192], ERR[65536];
static int FAILS;
static FILE *SUM;

static void row(int ok, const char *fmt, ...) {
  char b[2048];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(b, sizeof b, fmt, ap);
  va_end(ap);
  printf("  %s  %s\n", ok ? "PASS" : "FAIL", b);
  if (!ok) { FAILS++; printf("        answer: %s\n        stderr: %.6000s\n", OUT, ERR); }
  fflush(stdout);
  if (SUM) { fprintf(SUM, "%s  eve-first: %s\n", ok ? "PASS" : "FAIL", b); fflush(SUM); }
}
static void slurp(const char *name, char *out, size_t n) {
  char p[PATH_MAX + 16];
  snprintf(p, sizeof p, "%s/%s", W, name);
  FILE *f = fopen(p, "r");
  size_t k = f ? fread(out, 1, n - 1, f) : 0;
  out[k] = 0;
  if (f) fclose(f);
}
static int sh(const char *fmt, ...) {
  char c[PATH_MAX * 4];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(c, sizeof c, fmt, ap);
  va_end(ap);
  int st = system(c);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
/* `bin/vs <file>` in the test's folder: its seconds; its exit in *rc, its words in OUT and ERR */
static double vs(const char *file, int *rc) {
  struct timespec a, b;
  clock_gettime(CLOCK_MONOTONIC, &a);
  *rc = sh("cd '%s/cwd' && env -u VS_FRONT -u VS_AOT_CACHE -u VS_AOT_NO_COMPILE HOME='%s/home' XDG_CACHE_HOME='%s/cache' VS_AOT_MAX_COMPILE=64 "
           "timeout 900 '%s/bin/vs' %s </dev/null >'%s/out' 2>'%s/err'", W, W, W, TREE, file, W, W);
  clock_gettime(CLOCK_MONOTONIC, &b);
  slurp("out", OUT, sizeof OUT);
  slurp("err", ERR, sizeof ERR);
  return (double) (b.tv_sec - a.tv_sec) + (double) (b.tv_nsec - a.tv_nsec) / 1e9;
}
/* how many streams the test's cache holds */
static int streams(void) {
  char p[PATH_MAX + 48];
  int n = 0;
  snprintf(p, sizeof p, "%s/cache/vs-hosts/eve-stream", W);
  DIR *h = opendir(p);
  for (struct dirent *e; h && (e = readdir(h));) n += e->d_name[0] != '.';
  if (h) closedir(h);
  return n;
}

int main(int argc, char **argv) {
  int rc, before, k = (int) (getpid() % 1000);
  char want[64];
  if (argc < 2 || !realpath(argv[1], TREE)) { fprintf(stderr, "usage: eve-first <tree> [summary-file]\n"); return 2; }
  if (argc > 2) SUM = fopen(argv[2], "a");
  const char *tmp = getenv("TMPDIR");
  snprintf(W, sizeof W, "%s/vs-eve-first.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(W)) { perror("mkdtemp"); return 2; }
  rc = sh("cd '%s' && mkdir home cache cwd && HOME='%s/home' XDG_CACHE_HOME='%s/cache' bash '%s/toolchain/engine-prebuilt/fetch.sh' '%s'", W, W, W, TREE, TREE);
  before = streams();
  row(rc == 0 && before > 0, "the install puts eve's stream into the cache: %d there", before);
  sh("printf '(ns first%d (:require [vs.atom :as ea]))\\n(def a (ea/atom {:n %d}))\\n(defn bump%d [m] (update m :n + 2))\\n"
     "(swap! a bump%d)\\n(println (:n @a))\\n' > '%s/cwd/first.vs'", k, k, k, k, W);
  snprintf(want, sizeof want, "%d\n", k + 2);
  double s = vs("first.vs", &rc);
  row(rc == 0 && !strcmp(OUT, want), "a new program over eve: %.*s in %.1f s, at most 64 C files compiled", (int) strcspn(OUT, "\n"), OUT, s);
  row(streams() == before, "it makes no stream: %d in the cache, %d before", streams(), before);
  s = vs("first.vs", &rc);
  row(rc == 0 && !strcmp(OUT, want), "the same program again: %.1f s", s);
  if (sh("rm -rf '%s'", W) != 0) fprintf(stderr, "eve-first: %s left behind\n", W);
  printf("eve-first: %d failed\n", FAILS);
  if (SUM) fclose(SUM);
  return FAILS ? 1 : 0;
}
