/*
 * aot/test/upgrade-e.c: THE UPGRADE LEAVES `vs -e` AS FAST AS THE INSTALL DOES, and of the new evaluator. The last release is
 * installed in a home of its own and used; the tree moves to this one, as `git pull` moves it; a `vs -e`; `vs upgrade`; and
 * then the next `vs -e '(+ 1 2 3)'` prints 6 within 50 ms, says nothing (so nothing is built or fetched), and the start image
 * it uses is of this commit and the evaluator now installed. gate-fresh-clone.sh runs it beside the fresh clone's rows, which
 * cannot see an install that was there before.
 *
 *   cc -Wno-format-truncation -o upgrade-e <aot>/test/upgrade-e.c && ./upgrade-e <repository> <old commit> <new tree> [summary-file]
 *
 * <repository> holds <old commit>, whose pinned pack is fetched as a user's is; <new tree> is a git checkout of this release.
 * UPGRADE_NEW_DIR names the folder of its pack when that is not published yet; UPGRADE_OLD_DIR the old one's, to fetch nothing.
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

#define FIRST_MS 50.0   /* CLAUDE.md: the first `vs -e` after an install; the upgrade's is held to the same */

static char W[PATH_MAX], OUT[8192], ERR[16384];
static int FAILS;
static FILE *SUM;

static void row(int ok, const char *fmt, ...) {
  char b[2048];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(b, sizeof b, fmt, ap);
  va_end(ap);
  printf("  %s  %s\n", ok ? "PASS" : "FAIL", b);
  if (!ok) { FAILS++; printf("        answer: %s\n        stderr: %s\n", OUT, ERR); }
  fflush(stdout);
  if (SUM) { fprintf(SUM, "%s  upgrade-e: %s\n", ok ? "PASS" : "FAIL", b); fflush(SUM); }
}
static char *slurp(const char *p, char *out, size_t n) {
  FILE *f = fopen(p, "r");
  size_t k = f ? fread(out, 1, n - 1, f) : 0;
  out[k] = 0;
  if (f) fclose(f);
  return out;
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
/* `bin/vs <args>` in an empty folder, stdin empty: its milliseconds; its exit in *rc, its words in OUT and ERR */
static double vs(const char *args, const char *packs, int *rc) {
  char p[PATH_MAX + 16], env[PATH_MAX + 64] = "-u VS_ENGINE_PREBUILT_DIR";
  struct timespec a, b;
  if (packs && *packs) snprintf(env, sizeof env, "VS_ENGINE_PREBUILT_DIR='%s'", packs);
  clock_gettime(CLOCK_MONOTONIC, &a);
  *rc = sh("cd '%s/cwd' && env -u VS_FRONT -u VS_E_SNAP -u VS_E_ANY -u VS_AOT_NO_COMPILE -u VS_AOT_CACHE -u VS_UPGRADE %s HOME='%s/home' "
           "XDG_CACHE_HOME='%s/cache' timeout 900 '%s/src/bin/vs' %s </dev/null >'%s/out' 2>'%s/err'", W, env, W, W, W, args, W, W);
  clock_gettime(CLOCK_MONOTONIC, &b);
  snprintf(p, sizeof p, "%s/out", W); slurp(p, OUT, sizeof OUT);
  snprintf(p, sizeof p, "%s/err", W); slurp(p, ERR, sizeof ERR);
  return (double) (b.tv_sec - a.tv_sec) * 1e3 + (double) (b.tv_nsec - a.tv_nsec) / 1e6;
}
/* how many of the kept start images are published at this commit with `from` naming the evaluator now installed. Every other one
 * is taken out of the test's own cache, so that the start after this can only be served by one that is counted. An upgrade
 * leaves three (2027-01-01): the last release's, this commit's, and one that `vs hydrate` prepares inside `vs upgrade` with
 * VS_UPGRADE_HYDRATE in its environment: every VS_ name is part of an image's name, so no later start looks for that one */
static int images_new(char *why, size_t n) {
  char d[PATH_MAX + 64], p[PATH_MAX * 2], commit[128], from[128], head[128];
  struct stat st;
  int seen = 0, ok = 0;
  snprintf(p, sizeof p, "%s/src/src/engine/aot/prebuilt/eval-any/eval-any.wasm", W);
  if (stat(p, &st) != 0) { snprintf(why, n, "no evaluator installed"); return 0; }
  sh("git -C '%s/src' rev-parse HEAD > '%s/head'", W, W);
  snprintf(p, sizeof p, "%s/head", W); slurp(p, head, sizeof head);
  snprintf(d, sizeof d, "%s/cache/vs/run-e-snap", W);
  DIR *h = opendir(d);
  size_t o = 0;
  why[0] = 0;
  for (struct dirent *e; h && (e = readdir(h));) {
    if (e->d_name[0] == '.') continue;
    seen++;
    snprintf(p, sizeof p, "%s/%s/commit", d, e->d_name); slurp(p, commit, sizeof commit);
    snprintf(p, sizeof p, "%s/%s/from", d, e->d_name); slurp(p, from, sizeof from);
    int new = !strcmp(commit, head) && atoll(from) == (long long) st.st_size;
    ok += new;
    if (!new && sh("rm -rf '%s/%s'", d, e->d_name) != 0) ok = -99;
    if (o < n) o += (size_t) snprintf(why + o, n - o, "%s%.11s by an evaluator of %lld bytes%s", seen > 1 ? ", " : "", commit,
                                      atoll(from), new ? " (this one)" : "");
  }
  if (h) closedir(h);
  if (o < n) snprintf(why + o, n - o, "%s; installed is one of %lld bytes", seen ? "" : "none kept", (long long) st.st_size);
  return ok < 0 ? 0 : ok;
}
static int images(void) {
  char p[PATH_MAX + 64];
  int n = 0;
  snprintf(p, sizeof p, "%s/cache/vs/run-e-snap", W);
  DIR *h = opendir(p);
  for (struct dirent *e; h && (e = readdir(h));) n += e->d_name[0] != '.';
  if (h) closedir(h);
  return n;
}

int main(int argc, char **argv) {
  char why[2048];
  int rc;
  if (argc < 4) { fprintf(stderr, "usage: upgrade-e <repository> <old commit> <new tree> [summary-file]\n"); return 2; }
  if (argc > 4) SUM = fopen(argv[4], "a");
  const char *tmp = getenv("TMPDIR"), *was = getenv("UPGRADE_OLD_DIR"), *now = getenv("UPGRADE_NEW_DIR");
  snprintf(W, sizeof W, "%s/vs-upgrade-e.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(W)) { perror("mkdtemp"); return 2; }
  const char *git = "git -c user.name=gate -c user.email=gate@localhost -c commit.gpgsign=false -c core.hooksPath=/dev/null";
  if (sh("mkdir '%s/src' '%s/home' '%s/cache' '%s/cwd' && git -C '%s' archive '%s' | tar -x -C '%s/src' && cd '%s/src' && git init -q . "
         "&& git add -A . >/dev/null 2>&1 && %s commit -q -m old && { u=$(git -C '%s' remote get-url origin 2>/dev/null) "
         "&& git remote add origin \"$u\" || :; }", W, W, W, W, argv[1], argv[2], W, W, git, argv[1]) != 0) {   /* its remote too: the records release comes from there */
    fprintf(stderr, "upgrade-e: no checkout of %s\n", argv[2]);
    return 2;
  }
  vs("-e '(+ 1 2 3)'", was, &rc);
  row(rc == 0 && !strcmp(OUT, "6\n"), "the last release (%.11s), installed: (+ 1 2 3) is 6", argv[2]);
  /* a command of the front's installs the last release's front, which every user of `vs run` has. `vs upgrade` hydrates on the
   * installed front, and 958fa00a9e2's called a script the next tree no longer had: rc 1, and this row, which ran `vs -e` alone, was green */
  vs("--version", was, &rc);
  row(rc == 0 && OUT[0], "and its front, by `vs --version`");
  /* the pull: every tracked file of the new tree, none of the old one's others; the installed engine stays where it is */
  if (sh("cd '%s/src' && git rm -rq --ignore-unmatch . && git -C '%s' archive HEAD | tar -x -C '%s/src' && git add -A . >/dev/null 2>&1 "
         "&& %s commit -q -m new", W, argv[3], W, git) != 0) {
    fprintf(stderr, "upgrade-e: the tree did not move to %s\n", argv[3]);
    return 2;
  }
  vs("-e '(+ 1 2 3)'", now, &rc);
  row(rc == 0 && !strcmp(OUT, "6\n"), "after the pull, before `vs upgrade`: 6");
  double ms = vs("upgrade", now, &rc);
  row(rc == 0, "vs upgrade: rc %d, %.0f s", rc, ms / 1e3);
  ms = vs("--version", now, &rc);
  row(rc == 0 && OUT[0] && !ERR[0], "the next `vs --version`, this release's front: rc %d, %.1f s, nothing said%s%.200s", rc, ms / 1e3, ERR[0] ? ", but: " : "", ERR);
  ms = vs("-e '(+ 1 2 3)'", now, &rc);
  row(rc == 0 && !strcmp(OUT, "6\n") && ms <= FIRST_MS, "the next `vs -e '(+ 1 2 3)'`: 6 in %.0f ms (bound %.0f)", ms, FIRST_MS);
  row(!ERR[0], "and it builds nothing and has nothing to say");
  int of_this = images_new(why, sizeof why);
  row(of_this, "a start image is of this commit and the evaluator the upgrade installed: %s", why);
  ms = vs("-e '(+ 1 2 3)'", now, &rc);
  row(rc == 0 && !strcmp(OUT, "6\n") && ms <= FIRST_MS && !ERR[0] && images() == of_this,
      "and a start uses one of these: with the others gone 6 in %.0f ms (bound %.0f), nothing said, %d kept and %d after it", ms,
      FIRST_MS, of_this, images());
  if (sh("rm -rf '%s'", W) != 0) fprintf(stderr, "upgrade-e: %s left behind\n", W);
  printf("upgrade-e: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
