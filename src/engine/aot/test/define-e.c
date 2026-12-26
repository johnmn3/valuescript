/*
 * aot/test/define-e.c: the gate of A NEW FUNCTION AT NATIVE SPEED (John 2026-12-23, after `vs -e` with a new fib ran
 * interpreted at every run on his Mac while the gate was green: "add the gate case (new function, doc edited, no Java ->
 * native speed)"). The gate's other rows forbid every compile, so none of them defines a function: a line whose
 * definitions cannot be compiled passed them all. This one lets the pack compile, as a user's machine does.
 *
 *   cc -o define-e <aot>/test/define-e.c && ./define-e <tree> [summary-file]
 *
 * <tree> is a scratch git checkout with the engine installed (gate-fresh-clone.sh's; its files are edited and put back);
 * HOME and XDG_CACHE_HOME are the caller's. Each case defines a function the machine has never seen, runs it once (the
 * compile is that run's, and the answer is back within FIRST_MS: B-25, that run took 74-203 s until 2026-12-25, compiling
 * the whole program the function was linked into), and then calls it with another argument: the answer is right, within
 * NATIVE_MS, and nothing on stderr says it ran interpreted. fib 27 is ~0.1 s native and several seconds interpreted, so
 * the bound is not near either. The cases:
 *   0. the C compiler made ready, as THE PREPARE of an install does (the gate's rows before this one hide it);
 *   1. a clean tree; and the two lines, one definition with two endings, left one evaluator image, not one each;
 *   2. docs/build.md edited and staged: an edit the compile does not read changes nothing;
 *   3. the same edit, and no Java on PATH;
 *   4. without Java, where the pack cannot translate: the line says so, and is compiled at the first run with Java back;
 *   5. a library source edited: the line runs interpreted, names the file, and is compiled once the edit is undone.
 * PASS or FAIL a row; exit 0 only when all pass.
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define NEED_MB 3072   /* the rows' compiles keep about 1.6 GB and use more while they run (traced 2026-12-24) */
#define NATIVE_MS 1500.0
#define FIRST_MS 10000.0   /* measured 0.6-1.9 s on 4 cores, idle and loaded (2026-12-25) */

static char TREE[PATH_MAX], WORK[PATH_MAX], NOJAVA[PATH_MAX + 16];
static int FAILS, PASSES;
static FILE *SUM;

static void row(int ok, const char *fmt, ...) {
  char b[2048];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(b, sizeof b, fmt, ap);
  va_end(ap);
  printf("  %s  %s\n", ok ? "PASS" : "FAIL", b);
  fflush(stdout);
  if (SUM) { fprintf(SUM, "%s  define-e: %s\n", ok ? "PASS" : "FAIL", b); fflush(SUM); }
  if (ok) PASSES++; else FAILS++;
}
static double now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (double) t.tv_sec * 1e3 + (double) t.tv_nsec / 1e6;
}
static void slurp(const char *p, char *out, size_t n) {
  FILE *f = fopen(p, "rb");
  size_t k = f ? fread(out, 1, n - 1, f) : 0;
  if (f) fclose(f);
  out[k] = 0;
}
/* argv in the tree; its output in out/err; the wall time in *ms; its exit code */
static int run(char *const argv[], int java, char *out, size_t on, char *err, size_t en, double *ms) {
  char of[PATH_MAX + 8], ef[PATH_MAX + 8];
  snprintf(of, sizeof of, "%s/out", WORK);
  snprintf(ef, sizeof ef, "%s/err", WORK);
  fflush(stdout);
  double t0 = now_ms();
  pid_t p = fork();
  if (p == 0) {
    int o = open(of, O_WRONLY | O_CREAT | O_TRUNC, 0644), e = open(ef, O_WRONLY | O_CREAT | O_TRUNC, 0644),
        i = open("/dev/null", O_RDONLY);
    dup2(i, 0);
    dup2(o, 1);
    dup2(e, 2);
    if (chdir(TREE) != 0) _exit(126);
    if (!java) {
      setenv("PATH", NOJAVA, 1);
      unsetenv("JAVA");
      unsetenv("JAVAC");
      unsetenv("JAVA_HOME");
    }
    execvp(argv[0], argv);
    _exit(127);
  }
  int st = -1;
  while (p > 0 && waitpid(p, &st, 0) < 0 && errno == EINTR) {}
  if (ms) *ms = now_ms() - t0;
  slurp(of, out, on);
  slurp(ef, err, en);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
static int git(const char *a, const char *b, const char *c) {
  char *av[] = {"git", (char *) a, (char *) b, (char *) c, 0}, o[4096], e[4096];
  return run(av, 1, o, sizeof o, e, sizeof e, 0) == 0;
}
static int append(const char *rel, const char *text) {
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/%s", TREE, rel);
  FILE *f = fopen(p, "a");
  if (!f) return 0;
  int ok = fputs(text, f) >= 0;
  return fclose(f) == 0 && ok;
}
static int restore(const char *rel) {
  return git("reset", "-q", "HEAD") && git("checkout", "--", rel);
}
static char OUT[65536], ERR[65536];
static double MS;
/* `vs -e` with the function `name` and one call of it */
static int fib(const char *name, int n, int java) {
  char vs[PATH_MAX + 16], form[1024];
  snprintf(vs, sizeof vs, "%s/bin/vs", TREE);
  snprintf(form, sizeof form, "(defn %s [n] (if (< n 2) n (+ (%s (- n 1)) (%s (- n 2))))) (println (%s %d))", name, name, name, name, n);
  char *av[] = {vs, "-e", form, 0};
  return run(av, java, OUT, sizeof OUT, ERR, sizeof ERR, &MS);
}
static const char *said(void) {   /* why it was slow, in the launcher's own words, for a row */
  static char b[700];
  char *p = strstr(ERR, "run interpreted");
  if (!p) return "";
  snprintf(b, sizeof b, "; it said: %.*s", (int) strcspn(p, "\n") < 600 ? (int) strcspn(p, "\n") : 600, p);
  return b;
}
/* a red row's evidence, printed under it (the gate's scratch tree is deleted with its logs): the last lines of the build
 * log the launcher named, of the engine's own log that one names, and the disk left where the caches are */
static void tail_of(const char *path, char *text, size_t n) {
  slurp(path, text, n);
  const char *p = text + strlen(text);
  for (int k = 0; p > text && k < 14; p--) if (p[-1] == '\n' && ++k == 14) break;
  printf("    ---- %s\n", path);
  for (const char *l = p; *l;) { int w = (int) strcspn(l, "\n"); printf("    %.*s\n", w < 300 ? w : 300, l); l += w; if (*l) l++; }
}
static int log_named(const char *text, const char *mark, char *out, size_t n) {   /* the last `<mark><path>` in text */
  const char *at = 0;
  for (const char *p = text; (p = strstr(p, mark)); p += strlen(mark)) at = p + strlen(mark);
  if (!at || *at != '/') return 0;
  snprintf(out, n, "%.*s", (int) strcspn(at, " \n;)"), at);
  size_t L = strlen(out);
  if (L && out[L - 1] == '.') out[L - 1] = 0;
  return 1;
}
static long long disk_mb(void) {
  const char *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  struct statvfs v;
  return statvfs(x && *x ? x : h && *h ? h : "/", &v) ? -1 : (long long) ((unsigned long long) v.f_bavail * v.f_frsize / 1048576);
}
static void evidence(void) {
  static char text[1 << 20];
  char p[PATH_MAX], q[PATH_MAX];
  printf("    disk free where the caches are: %lld MB\n", disk_mb());
  if (log_named(ERR, "log: ", p, sizeof p)) {
    tail_of(p, text, sizeof text);
    if (log_named(text, " ms; log ", q, sizeof q)) tail_of(q, text, sizeof text);
  }
  fflush(stdout);
}
static int native_now(void) { return !strcmp(OUT, "196418\n") && MS <= NATIVE_MS && !strstr(ERR, "interpreted"); }
/* the function's first line, then another call of it, native */
static void native(const char *what, const char *name, int java) {
  int rc = fib(name, 20, java);
  double first = MS;
  if (rc != 0 || strcmp(OUT, "6765\n")) { row(0, "%s: (%s 20) exit %d, printed %.40s", what, name, rc, OUT); evidence(); return; }
  row(first <= FIRST_MS, "%s: (%s 20), its first run, in %.1f s (at most %.0f)", what, name, first / 1e3, FIRST_MS / 1e3);
  if (first > FIRST_MS) evidence();
  fib(name, 27, java);
  int ok = native_now();
  row(ok, "%s: (%s 27) in %.0f ms (at most %.0f)%s", what, name, MS, NATIVE_MS, said());
  if (!ok) evidence();
}
/* the evaluator images this machine keeps (vs.c snap_dir) */
static int images(void) {
  const char *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  char d[PATH_MAX + 64];
  if (x && *x) snprintf(d, sizeof d, "%s/vs/run-e-snap", x);
  else snprintf(d, sizeof d, "%s/.cache/vs/run-e-snap", h ? h : "");
  DIR *dir = opendir(d);
  int n = 0;
  for (struct dirent *e; dir && (e = readdir(dir));) n += e->d_name[0] != '.';
  if (dir) closedir(dir);
  return n;
}
/* the shipped compiler ready before a line needs it (toolchain/cc-wasm/cc-wasm-boot.c --prepare) */
static void compiler(void) {
  char boot[PATH_MAX + 64], aot[PATH_MAX + 64];
  snprintf(boot, sizeof boot, "%s/src/engine/aot/out/cc-wasm-boot", TREE);
  snprintf(aot, sizeof aot, "%s/src/engine/aot/out/vs-aot", TREE);
  char *a[] = {boot, "--prepare", 0}, *b[] = {aot, "--cc-ready", 0};
  char *c[] = {boot, "--version", 0};
  int rc = run(a, 1, OUT, sizeof OUT, ERR, sizeof ERR, &MS), here = rc == 3;
  double took = MS;
  if (here && (rc = run(c, 1, OUT, sizeof OUT, ERR, sizeof ERR, &MS)) == 0) took += MS;   /* no precompiled one for this host */
  int ready = rc == 0 && run(b, 1, OUT, sizeof OUT, ERR + strlen(ERR), sizeof ERR - strlen(ERR), 0) == 0;
  row(ready, "0. the C compiler is ready: %s in %.1f s", here ? "compiled here (none precompiled for this host)" : "fetched precompiled", took / 1e3);
  if (!ready) printf("    %s\n", ERR);
}
/* every program on PATH but Java's, as links in one directory */
static int nojava_path(void) {
  char *path = strdup(getenv("PATH") ? getenv("PATH") : ""), l[PATH_MAX * 2], t[PATH_MAX * 2];
  snprintf(NOJAVA, sizeof NOJAVA, "%s/nojava", WORK);
  if (mkdir(NOJAVA, 0755) != 0) return 0;
  for (char *d = strtok(path, ":"); d; d = strtok(0, ":")) {
    DIR *h = opendir(d);
    struct dirent *e;
    while (h && (e = readdir(h))) {
      if (e->d_name[0] == '.' || !strcmp(e->d_name, "java") || !strcmp(e->d_name, "javac")) continue;
      snprintf(l, sizeof l, "%s/%s", NOJAVA, e->d_name);
      snprintf(t, sizeof t, "%s/%s", d, e->d_name);
      if (symlink(t, l) != 0 && errno != EEXIST) { closedir(h); return 0; }
    }
    if (h) closedir(h);
  }
  free(path);
  return 1;
}

int main(int argc, char **argv) {
  if (argc < 2 || !realpath(argv[1], TREE)) { fprintf(stderr, "usage: define-e <tree> [summary-file]\n"); return 64; }
  if (argc > 2) SUM = fopen(argv[2], "a");
  const char *tmp = getenv("TMPDIR"), *off[] = {"CC", "VS_HOST_CC", "VS_AOT_NO_COMPILE", "VS_E_TIER", "VS_AOT_RETRY", "VS_AOT_MODC", 0};
  for (int i = 0; off[i]; i++) unsetenv(off[i]);   /* a user's machine sets none of these */
  snprintf(WORK, sizeof WORK, "%s/define-e.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(WORK) || !nojava_path()) { perror("define-e: the work directory"); return 2; }
  printf("======== define-e: a new function runs at native speed ========\n");
  if (!git("diff", "--quiet", "HEAD")) { row(0, "the tree is not clean, so no case means anything"); return 1; }

  /* a compile fails on a full disk, and the row would blame the pack (2026-12-24: 4.5 GB free at the gate's start, 0.1 GB
   * at these rows, two compiles dead of "No space left on device") */
  if (disk_mb() >= 0 && disk_mb() < NEED_MB) {
    row(0, "%lld MB free where the caches are, and these rows need %d: nothing was measured", disk_mb(), NEED_MB);
    return 1;
  }

  compiler();
  fib("gate-fib-a", 20, 1);
  double first = MS;
  int one = images();
  row(!strcmp(OUT, "6765\n") && first <= FIRST_MS, "1a. a clean tree: a function's first run in %.1f s (at most %.0f)", first / 1e3, FIRST_MS / 1e3);
  fib("gate-fib-a", 27, 1);
  row(native_now(), "1b. a clean tree: (gate-fib-a 27) in %.0f ms (at most %.0f)%s", MS, NATIVE_MS, said());
  if (first > FIRST_MS || !native_now()) evidence();
  row(images() == one, "1c. one definition with two endings: %d evaluator image(s) after the first line, %d after the second", one, images());

  int ed = append("docs/build.md", "\nAn edit the compile does not read.\n") && git("add", "--", "docs/build.md");
  if (!ed) row(0, "docs/build.md could not be edited and staged");
  native("2. docs/build.md edited and staged", "gate-fib-b", 1);

  native("3. docs/build.md edited and staged, no Java on PATH", "gate-fib-c", 0);
  if (strstr(ERR, "interpreted")) {   /* this pack cannot translate without Java: it says so, spends nothing more on it, and mends */
    row(strstr(ERR, "no Java on PATH") != 0, "4a. without Java the line says why%s", said());
    fib("gate-fib-c", 21, 0);
    row(MS < 5000, "4b. and does not try the compile again while nothing changed: %.1f s", MS / 1e3);
    native("4c. Java back on PATH: the same function", "gate-fib-c", 1);
  }
  if (!restore("docs/build.md")) row(0, "docs/build.md could not be put back");

  const char *lib = "src/vs/repl/vocab.vs";   /* read by the compile, not one of the front's sources */
  if (!append(lib, "\n;; an edit the compile reads\n")) row(0, "%s could not be edited", lib);
  fib("gate-fib-d", 20, 1);
  row(!strcmp(OUT, "6765\n") && strstr(ERR, "interpreted") && strstr(ERR, lib), "5a. %s edited: right answer, interpreted, and the file named%s", lib, said());
  if (!restore(lib)) row(0, "%s could not be put back", lib);
  native("5b. the edit undone: the same function", "gate-fib-d", 1);

  char *rm[] = {"rm", "-rf", WORK, 0};
  pid_t p = fork();
  if (p == 0) { execvp(rm[0], rm); _exit(127); }
  waitpid(p, 0, 0);
  printf("define-e: %d pass, %d fail\n", PASSES, FAILS);
  if (SUM) fclose(SUM);
  return FAILS ? 1 : 0;
}
