/*
 * aot/test/first-e.c: THE FIRST -e AFTER AN INSTALL (CLAUDE.md: on a fresh clone and an empty cache the first `vs -e '(+ 1 2 3)'`
 * prints 6 in 50 ms or less and starts no build). Everything the install owes is done by the install: THE PREPARE and, in it, the
 * new engine tried on a small program (vs.c engine_tried). Until 2026-12-26 no row of the gate looked: fetch.sh only unpacks,
 * and the gate's first -e was the launch that prepared, some two seconds.
 *
 *   cc -Wno-format-truncation -o first-e <aot>/test/first-e.c && ./first-e <tree> [summary-file]
 *
 * <tree> is a checkout whose engine pack is unpacked and has run nothing yet (gate-fresh-clone.sh's), XDG_CACHE_HOME an empty
 * cache. The install is `bin/vs --version`, as docs/release/mac-seat.sh has it. During the first -e the pack's vs-aot,
 * vs-interp, vs-load and cc-wasm-boot are programs that only write their name down: a launch that translated, tried or built
 * anything would start one. (That the evaluator is made without compiling is gate/snap-verify.sh's to show: with its compilers
 * forbidden it makes one of its own.)
 * PASS or FAIL a row; exit 0 only when all pass.
 */
#define _GNU_SOURCE
#include <fcntl.h>
#include <limits.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define BAR_MS 50

static char AOTOUT[PATH_MAX + 32], WORK[] = "/tmp/vs-first-e.XXXXXX", OUT[4096], ERR[4096];
static int FAILS;
static FILE *SUM;

static void row(int ok, const char *fmt, ...) {
  char b[6000];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(b, sizeof b, fmt, ap);
  va_end(ap);
  printf("  %s  %s\n", ok ? "PASS" : "FAIL", b);
  fflush(stdout);
  if (SUM) fprintf(SUM, "%s  first-e: %s\n", ok ? "PASS" : "FAIL", b);
  FAILS += !ok;
}
static void slurp(const char *p, char *out, size_t n) {
  FILE *f = fopen(p, "rb");
  size_t k = f ? fread(out, 1, n - 1, f) : 0;
  if (f) fclose(f);
  out[k] = 0;
}
/* `vs <args>` from another directory than the tree: its exit code, its output in OUT and ERR, its milliseconds */
static int vs(const char *bin, const char *a, const char *b, double *ms) {
  char of[64], ef[64];
  struct timespec t0, t1;
  int st = -1;
  snprintf(of, sizeof of, "%s/out", WORK);
  snprintf(ef, sizeof ef, "%s/err", WORK);
  fflush(stdout);
  clock_gettime(CLOCK_MONOTONIC, &t0);
  pid_t p = fork();
  if (p == 0) {
    dup2(open("/dev/null", O_RDONLY), 0);
    dup2(open(of, O_WRONLY | O_CREAT | O_TRUNC, 0644), 1);
    dup2(open(ef, O_WRONLY | O_CREAT | O_TRUNC, 0644), 2);
    if (chdir(WORK) != 0) _exit(126);
    execl(bin, bin, a, b, (char *) 0);
    _exit(127);
  }
  if (p > 0) waitpid(p, &st, 0);
  clock_gettime(CLOCK_MONOTONIC, &t1);
  *ms = (double) (t1.tv_sec - t0.tv_sec) * 1e3 + (double) (t1.tv_nsec - t0.tv_nsec) / 1e6;
  slurp(of, OUT, sizeof OUT);
  slurp(ef, ERR, sizeof ERR);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
static int has(const char *name) {
  char p[PATH_MAX * 2];
  struct stat st;
  snprintf(p, sizeof p, "%s/%s", AOTOUT, name);
  return stat(p, &st) == 0;
}
/* the programs a build, a translation or a try would start, each replaced by one that only writes its name down; or put back */
static void stand_ins(int on) {
  static const char *const n[] = {"vs-aot", "vs-interp", "vs-load", "cc-wasm-boot"};
  char p[PATH_MAX * 2], q[PATH_MAX * 2];
  for (int i = 0; i < 4; i++) {
    snprintf(p, sizeof p, "%s/%s", AOTOUT, n[i]);
    snprintf(q, sizeof q, "%s/%s.first-e", AOTOUT, n[i]);
    if (rename(on ? p : q, on ? q : p) != 0) { perror(p); exit(2); }
    if (!on) continue;
    FILE *f = fopen(p, "w");
    if (!f || fprintf(f, "#!/bin/sh\necho %s >> '%s/starts'\nexit 69\n", n[i], WORK) < 0 || fclose(f) != 0 || chmod(p, 0755) != 0) { perror(p); exit(2); }
  }
}

int main(int argc, char **argv) {
  char tree[PATH_MAX], bin[PATH_MAX + 16], p[128], starts[256];
  double ms, load = 0;
  if (argc < 2 || !realpath(argv[1], tree)) { fprintf(stderr, "usage: first-e <tree> [summary-file]\n"); return 2; }
  if (argc > 2) SUM = fopen(argv[2], "a");
  if (!mkdtemp(WORK)) { perror(WORK); return 2; }
  snprintf(bin, sizeof bin, "%s/bin/vs", tree);
  snprintf(AOTOUT, sizeof AOTOUT, "%s/src/engine/aot/out", tree);
  if (has("prepared") || has("worked")) { fprintf(stderr, "first-e: %s has been prepared already: not a fresh unpack\n", tree); return 2; }
  int rc = vs(bin, "--version", 0, &ms);
  row(rc == 0 && !strncmp(OUT, "vs ", 3), "the install, `vs --version`: exit %d, %.0f ms%s%.600s", rc, ms, rc ? "; it said: " : "", rc ? ERR : "");
  row(has("prepared") && has("worked"), "the install leaves the evaluator prepared and the engine tried: out/prepared %s, out/worked %s",
      has("prepared") ? "there" : "absent", has("worked") ? "there" : "absent");
  stand_ins(1);
  rc = vs(bin, "-e", "(+ 1 2 3)", &ms);
  usleep(200000);   /* one started behind it writes its name too */
  stand_ins(0);
  snprintf(p, sizeof p, "%s/starts", WORK);
  slurp(p, starts, sizeof starts);
  for (char *c = starts; *c; c++) if (*c == '\n') *c = ' ';
  if (getloadavg(&load, 1) != 1) load = -1;
  row(rc == 0 && !strcmp(OUT, "6\n"), "the first -e: (+ 1 2 3) => %.*s", (int) strcspn(OUT, "\n"), OUT);
  row(!*ERR && !*starts, "the first -e prepares, tries and builds nothing%s%s%s%.600s", *starts ? "; started: " : "", starts, *ERR ? "; it said: " : "", ERR);
  row(ms <= BAR_MS, "the first -e: %.0f ms (bar %d ms, load average %.1f)", ms, BAR_MS, load);
  if (SUM) fclose(SUM);
  snprintf(p, sizeof p, "rm -rf '%s'", WORK);
  if (system(p) != 0) fprintf(stderr, "first-e: %s left behind\n", WORK);
  return FAILS ? 1 : 0;
}
