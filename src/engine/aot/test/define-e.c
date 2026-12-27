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
 *   0. a machine with no C compiler yet, by either value of its pin: compiled there by the first new function, which says
 *      so once, or fetched by the install;
 *   1. a clean tree; the two lines, one definition with two endings, left one evaluator image, not one each; and a line
 *      that defines nothing is as fast after them as it was on the fresh install (CLAUDE.md: 50 ms);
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
#define PLAIN_MS 50.0
#define FIRST_MS 10000.0   /* measured 0.6-1.9 s on 4 cores, idle and loaded (2026-12-25) */
#define HERE_MS 300000.0   /* clang compiled by wasmtime: 39 s alone on 4 cores (2026-12-25), and a 20 MB download */

static char TREE[PATH_MAX], WORK[PATH_MAX], NOJAVA[PATH_MAX + 16], NOWASMTIME[PATH_MAX + 16];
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
#define NO_WASMTIME 2   /* for `java`: 1 the machine's PATH, 0 the same without Java, 2 the same without wasmtime */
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
    if (java == NO_WASMTIME) {
      setenv("PATH", NOWASMTIME, 1);
      unsetenv("WASMTIME_BIN");
      unsetenv("WASMTIME");
    } else if (!java) {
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
/* the launcher said it waits for the C compiler: how often, in the last line's stderr */
static int waits_said(void) {
  int n = 0;
  for (const char *p = ERR; (p = strstr(p, "preparing the C compiler, once on this machine")); p++) n++;
  return n;
}
/* a new function while the C compiler stands: at once, and nothing is said */
static void stands(const char *what, const char *name) {
  int rc = fib(name, 20, 1), ok = rc == 0 && !strcmp(OUT, "6765\n") && !*ERR && MS <= FIRST_MS;
  row(ok, "%s: the next new function in %.1f s (at most %.0f), and it says nothing", what, MS / 1e3, FIRST_MS / 1e3);
  if (!ok) { printf("    exit %d, printed %.40s, stderr %.300s\n", rc, OUT, ERR); evidence(); }
}
/* THE C COMPILER, both ways it comes to a machine (toolchain/cc-wasm/pin.h CC_WASM_KIT_COMMIT). "none": the first new
 * function compiles it there, once, and says so. A published kit, or the one beside the pack that is about to be
 * ($VS_CC_WASM_URL, gate-fresh-clone.sh): fetched and tried by the install (--prepare). A pin says one of them; with
 * "none" and a kit beside the pack, both are run. */
static void compiler(void) {
  char boot[PATH_MAX + 64], d[PATH_MAX + 64], aside[PATH_MAX + 80];
  const char *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME"), *u = getenv("VS_CC_WASM_URL");
  char *url = u && *u ? strdup(u) : 0, *ready[] = {boot, "--ready", 0}, *prep[] = {boot, "--prepare", 0};
  snprintf(boot, sizeof boot, "%s/src/engine/aot/out/cc-wasm-boot", TREE);
  if (x && *x) snprintf(d, sizeof d, "%s/vs/cc-wasm", x);
  else snprintf(d, sizeof d, "%s/.cache/vs/cc-wasm", h ? h : "");
  snprintf(aside, sizeof aside, "%s.compiled-here", d);
  unsetenv("VS_CC_WASM_URL");
  int st = run(ready, 1, OUT, sizeof OUT, ERR, sizeof ERR, 0);
  if (st == 3) {
    int n = 0, rc = fib("gate-fib-0a", 20, NO_WASMTIME);
    for (const char *p = ERR; (p = strstr(p, "run interpreted")); p++) n++;   /* a first launch may say other things beside it */
    int told = rc == 0 && !strcmp(OUT, "6765\n") && n == 1 && strstr(ERR, "Install wasmtime");
    row(told, "0. no kit and no wasmtime: the right answer, interpreted, and one line that says what to install (%.1f s)", MS / 1e3);
    if (!told) printf("    exit %d, printed %.40s, stderr %.900s\n", rc, OUT, ERR);
    rc = fib("gate-fib-0a", 20, 1);
    int ok = rc == 0 && !strcmp(OUT, "6765\n") && waits_said() == 1 && MS <= HERE_MS;
    row(ok, "0a. no kit: the machine's first new function compiles the C compiler, says so once, and answers in %.1f s (at most %.0f)", MS / 1e3, HERE_MS / 1e3);
    if (!ok) { printf("    exit %d, printed %.40s, stderr %.600s\n", rc, OUT, ERR); evidence(); }
    stands("0b. no kit", "gate-fib-0b");
  } else if (st != 1) row(st == 0, "0a. the C compiler is on this machine already (--ready %d%s)", st, st == 4 ? ": no kit, and no wasmtime on PATH" : "");
  if (st != 1 && !url) return;
  if (st == 3 && rename(d, aside) != 0) { row(0, "0c. %s: %s", d, strerror(errno)); return; }
  if (url) setenv("VS_CC_WASM_URL", url, 1);
  int rc = run(prep, 1, OUT, sizeof OUT, ERR, sizeof ERR, &MS);
  row(rc == 0, "0c. the kit (%s): fetched and tried in %.1f s", url ? "beside the pack" : "published", MS / 1e3);
  if (rc != 0) printf("    exit %d, stderr %.600s\n", rc, ERR);
  else stands("0d. the kit", "gate-fib-0d");
  if (st == 3) { char *rm[] = {"rm", "-rf", aside, 0}; run(rm, 1, OUT, sizeof OUT, ERR, sizeof ERR, 0); }
}
/* every program on PATH but the two named, as links in the directory `into` */
static int path_without(char *into, const char *name, const char *a, const char *b) {
  char *path = strdup(getenv("PATH") ? getenv("PATH") : ""), l[PATH_MAX * 2], t[PATH_MAX * 2];
  snprintf(into, sizeof NOJAVA, "%s/%s", WORK, name);
  if (mkdir(into, 0755) != 0) return 0;
  for (char *d = strtok(path, ":"); d; d = strtok(0, ":")) {
    DIR *h = opendir(d);
    struct dirent *e;
    while (h && (e = readdir(h))) {
      if (e->d_name[0] == '.' || !strcmp(e->d_name, a) || !strcmp(e->d_name, b)) continue;
      snprintf(l, sizeof l, "%s/%s", into, e->d_name);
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
  if (!mkdtemp(WORK) || !path_without(NOJAVA, "nojava", "java", "javac") || !path_without(NOWASMTIME, "nowasmtime", "wasmtime", "wasmtime-min")) { perror("define-e: the work directory"); return 2; }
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
  char vs[PATH_MAX + 16], *plain[] = {vs, "-e", "(+ 1 2 3)", 0};
  snprintf(vs, sizeof vs, "%s/bin/vs", TREE);
  int rc = run(plain, 1, OUT, sizeof OUT, ERR, sizeof ERR, &MS), quick = rc == 0 && !strcmp(OUT, "6\n") && !*ERR && MS <= PLAIN_MS;
  row(quick, "1d. and then (+ 1 2 3) in %.0f ms (at most %.0f), nothing on stderr", MS, PLAIN_MS);
  if (!quick) { printf("    exit %d, printed %.40s, stderr %.300s\n", rc, OUT, ERR); evidence(); }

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
