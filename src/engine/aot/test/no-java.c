/*
 * aot/test/no-java.c: NO JAVA IN A NORMAL COMPILE. operator, 2026-12-25: "this is VS. It's not Java." On a machine with Java
 * every module a user compiled started a JVM until that day (vs-aot native_translator had the pack's own translators run only
 * where no Java was found).
 *
 *   cc -Wno-format-truncation -o no-java <aot>/test/no-java.c && ./no-java <tree> [summary-file]
 *
 * <tree> is a checkout with the engine installed (gate-fresh-clone.sh's). This program is also the `java` and the `javac` that
 * come first on PATH and that JAVA, JAVAC and JAVA_HOME name: started under either name it appends its command line to a file and
 * fails. In a home and a cache of this test's own — but for the C compiler, which is the caller's when that is ready — it runs
 * what a new user runs: `vs -e` with an expression, `vs -e` with a new definition, `vs run` and `vs compile` of a new program,
 * the translation to C of the module that compile made, `vs run` again, and `vs run` of a program that defines a macro, whose
 * compile is another one (THE SESSION: every form a record, loaded and run as it is made). Each answers right and has started
 * no Java, nor has what they left building in the background. The recorder is proved first: a `java -version` is one line in
 * the file.
 * PASS or FAIL a row; exit 0 only when all pass.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define LINE_S 600   /* a line that is not back by then is stopped; the first compile of a whole program is ~2 min */

static char TREE[PATH_MAX], WORK[PATH_MAX], STARTS[PATH_MAX + 16], OUT[65536], ERR[65536];
static int FAILS, PASSES;
static FILE *SUM;

static void row(int ok, const char *fmt, ...) {
  char b[4096];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(b, sizeof b, fmt, ap);
  va_end(ap);
  printf("  %s  %s\n", ok ? "PASS" : "FAIL", b);
  fflush(stdout);
  if (SUM) { fprintf(SUM, "%s  no-java: %s\n", ok ? "PASS" : "FAIL", b); fflush(SUM); }
  if (ok) PASSES++; else FAILS++;
}
static void slurp(const char *p, char *out, size_t n) {
  FILE *f = fopen(p, "rb");
  size_t k = f ? fread(out, 1, n - 1, f) : 0;
  if (f) fclose(f);
  out[k] = 0;
}
static void put(const char *p, const char *text) {
  FILE *f = fopen(p, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(p); exit(2); }
}
static volatile pid_t RUNNING;   /* the command in hand, a process group of its own */
/* stopped before its end: the command goes too, and the work directory (some 500 MB) */
static void stopped(int sig) {
  (void) sig;
  if (RUNNING > 0) kill(-RUNNING, SIGKILL);
  if (*WORK && !getenv("NO_JAVA_KEEP")) execl("/bin/rm", "rm", "-rf", WORK, (char *) 0);
  _exit(2);
}
/* argv in the tree, its output in OUT and ERR; its exit code, 128 when a signal or LINE_S ended it */
static int run(char *const argv[]) {
  char of[PATH_MAX + 8], ef[PATH_MAX + 8];
  int st = -1;
  snprintf(of, sizeof of, "%s/out", WORK);
  snprintf(ef, sizeof ef, "%s/err", WORK);
  fflush(stdout);
  pid_t p = RUNNING = fork();
  if (p == 0) {
    int o = open(of, O_WRONLY | O_CREAT | O_TRUNC, 0644), e = open(ef, O_WRONLY | O_CREAT | O_TRUNC, 0644), i = open("/dev/null", O_RDONLY);
    dup2(i, 0); dup2(o, 1); dup2(e, 2);
    setpgid(0, 0);
    if (chdir(TREE) != 0) _exit(126);
    execvp(argv[0], argv);
    _exit(127);
  }
  time_t end = time(0) + LINE_S;
  while (p > 0) {
    pid_t w = waitpid(p, &st, WNOHANG);
    if (w == p || (w < 0 && errno != EINTR)) break;
    if (time(0) > end) { kill(-p, SIGKILL); waitpid(p, &st, 0); break; }
    struct timespec t = {0, 20000000};
    nanosleep(&t, 0);
  }
  RUNNING = 0;
  slurp(of, OUT, sizeof OUT);
  slurp(ef, ERR, sizeof ERR);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
static int starts(char *first, size_t n) {
  static char b[1 << 18];
  int k = 0;
  slurp(STARTS, b, sizeof b);
  for (char *p = b; *p; p++) k += *p == '\n';
  snprintf(first, n, "%.*s", (int) strcspn(b, "\n"), b);
  return k;
}
/* the line answered what it should, and no Java was started for it */
static void line(const char *what, int rc, int ok) {
  char first[400];
  row(rc == 0 && ok, "%s: answers right%s%.300s", what, rc == 0 && ok ? "" : "; it said: ", rc == 0 && ok ? "" : *ERR ? ERR : OUT);
  int k = starts(first, sizeof first);
  row(k == 0, "%s: starts Java %d times%s%.200s", what, k, k ? ", first: " : "", first);
  put(STARTS, "");
}
/* a build in the background holds a lock, a directory <key>.lock, in the object cache */
static int building(void) {
  char d[PATH_MAX * 2];
  snprintf(d, sizeof d, "%s/cache/vs/aot", WORK);
  DIR *h = opendir(d);
  int n = 0;
  for (struct dirent *e; h && (e = readdir(h));) { size_t k = strlen(e->d_name); n += k > 5 && !strcmp(e->d_name + k - 5, ".lock"); }
  if (h) closedir(h);
  return n;
}
static void link_to(const char *from, const char *name) {
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/%s", WORK, name);
  if (symlink(from, p) != 0) { perror(p); exit(2); }
}
static void dir(const char *name) {
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/%s", WORK, name);
  if (mkdir(p, 0755) != 0) { perror(p); exit(2); }
}
/* the C compiler this box has already fetched, as files of the new cache: hard links, or a copy on another disk. A symbolic
 * link does not do: clang runs under WASI, which follows no absolute link, so it found none of its own headers */
static void compiler_from(const char *cc) {
  char to[PATH_MAX * 2];
  snprintf(to, sizeof to, "%s/cache/vs/cc-wasm", WORK);
  for (int i = 0; i < 2; i++) {
    char *a[] = {"cp", i ? "-Rp" : "-Rpl", (char *) cc, to, 0}, *rm[] = {"rm", "-rf", to, 0};
    int st = -1;
    pid_t p = fork();
    if (p == 0) { if (!i) freopen("/dev/null", "w", stderr); execvp(a[0], a); _exit(127); }
    waitpid(p, &st, 0);
    if (WIFEXITED(st) && WEXITSTATUS(st) == 0) return;
    if ((p = fork()) == 0) { execvp(rm[0], rm); _exit(127); }
    waitpid(p, 0, 0);
  }
}
static void env_in_work(const char *var, const char *name) {
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/%s", WORK, name);
  setenv(var, p, 1);
}

int main(int argc, char **argv) {
  const char *b = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  if (!strcmp(b, "java") || !strcmp(b, "javac")) {
    FILE *f = fopen(getenv("NO_JAVA_STARTS") ? getenv("NO_JAVA_STARTS") : "/dev/null", "a");
    if (f) { fputs(b, f); for (int i = 1; i < argc; i++) fprintf(f, " %s", argv[i]); fputs("\n", f); fclose(f); }
    fprintf(stderr, "%s: this is the test's own, it only records that it was started\n", b);
    return 1;
  }
  char self[PATH_MAX], cc[PATH_MAX * 2], p[PATH_MAX * 2], q[PATH_MAX * 2], vs[PATH_MAX + 16], aot[PATH_MAX + 64], *path;
  if (argc < 2 || !realpath(argv[1], TREE) || !realpath(argv[0], self)) { fprintf(stderr, "usage: no-java <tree> [summary-file]\n"); return 64; }
  if (argc > 2) SUM = fopen(argv[2], "a");
  const char *tmp = getenv("TMPDIR"), *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME"),
             *off[] = {"CC", "VS_HOST_CC", "VS_AOT_NO_COMPILE", "VS_AOT_RETRY", "VS_AOT_MODC", "VS_AOT_MODI", "VS_AOT_CACHE", 0};
  for (int i = 0; off[i]; i++) unsetenv(off[i]);   /* a user's machine sets none of these */
  snprintf(WORK, sizeof WORK, "%s/no-java.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  signal(SIGTERM, stopped); signal(SIGINT, stopped); signal(SIGHUP, stopped);
  if (!mkdtemp(WORK)) { perror("no-java: the work directory"); return 2; }
  if (x && *x) snprintf(cc, sizeof cc, "%s/vs/cc-wasm", x); else snprintf(cc, sizeof cc, "%s/.cache/vs/cc-wasm", h ? h : "");
  dir("home"); dir("cache"); dir("cache/vs"); dir("bin"); dir("jdk"); dir("jdk/bin");
  if (access(cc, X_OK) == 0) compiler_from(cc);
  link_to(self, "bin/java"); link_to(self, "bin/javac"); link_to(self, "jdk/bin/java"); link_to(self, "jdk/bin/javac");
  snprintf(STARTS, sizeof STARTS, "%s/starts", WORK);
  setenv("NO_JAVA_STARTS", STARTS, 1);
  env_in_work("HOME", "home"); env_in_work("XDG_CACHE_HOME", "cache"); env_in_work("JAVA_HOME", "jdk");
  env_in_work("JAVA", "bin/java"); env_in_work("JAVAC", "bin/javac");
  if (asprintf(&path, "%s/bin:%s", WORK, getenv("PATH") ? getenv("PATH") : "") < 0) return 2;
  setenv("PATH", path, 1);
  printf("======== no-java: what a new user runs starts no Java ========\n");
  snprintf(vs, sizeof vs, "%s/bin/vs", TREE);
  snprintf(aot, sizeof aot, "%s/src/engine/aot/out/vs-aot", TREE);

  put(STARTS, "");
  { char *a[] = {"java", "-version", 0}, first[400];
    run(a);
    row(starts(first, sizeof first) == 1 && !strcmp(first, "java -version"), "the recorder: a java that is started is seen (%s)", first);
    put(STARTS, ""); }

  { char *a[] = {vs, "-e", "(+ 1 2 3)", 0}; int rc = run(a); line("the first vs -e", rc, !strcmp(OUT, "6\n")); }
  { char *a[] = {vs, "-e", "(defn no-java-fib [n] (if (< n 2) n (+ (no-java-fib (- n 1)) (no-java-fib (- n 2))))) (no-java-fib 25)", 0};
    int rc = run(a); line("the first vs -e with a new definition", rc, !strcmp(OUT, "75025\n")); }
  snprintf(p, sizeof p, "%s/newrun.vs", WORK);
  put(p, "(ns newrun)\n(defn no-java-run [n] (reduce + (map (fn [x] (* x x)) (range n))))\n(println \"squares\" (no-java-run 10))\n");
  { char *a[] = {vs, "run", p, 0}; int rc = run(a); line("vs run of a new program", rc, !strcmp(OUT, "squares 285\n")); }
  snprintf(p, sizeof p, "%s/newcompile.vs", WORK);
  snprintf(q, sizeof q, "%s/newcompile.wasm", WORK);
  put(p, "(ns newcompile)\n(defn no-java-compile [s] (apply str (reverse s)))\n(println (no-java-compile \"avaj on\"))\n");
  { char *a[] = {vs, "compile", p, "-o", q, 0}; int rc = run(a); line("vs compile of a new program", rc, access(q, R_OK) == 0); }
  { char *a[] = {aot, "--plan", q, 0}; int rc = run(a); line("that module translated to C", rc, 1); }
  { char *a[] = {vs, "run", p, 0}; int rc = run(a); line("vs run of the compiled program", rc, !strcmp(OUT, "no java\n")); }
  snprintf(p, sizeof p, "%s/newmacro.vs", WORK);
  put(p, "(ns newmacro)\n(defmacro no-java-twice [x] `(let [y# ~x] (+ y# y#)))\n(defn no-java-macro [n] (no-java-twice (inc n)))\n(println \"twice\" (no-java-macro 20))\n");
  { char *a[] = {vs, "run", p, 0}; int rc = run(a); line("vs run of a program with a macro", rc, !strcmp(OUT, "twice 42\n")); }
  { char first[400]; int s = 0, k;
    for (sleep(2); building() && s < LINE_S; s++) sleep(1);
    k = starts(first, sizeof first);
    row(k == 0 && !building(), "what they left building in the background: starts Java %d times%s%.200s", k, k ? ", first: " : "", first); }

  if (!getenv("NO_JAVA_KEEP")) {
    char *rm[] = {"rm", "-rf", WORK, 0};
    pid_t c = fork();
    if (c == 0) { execvp(rm[0], rm); _exit(127); }
    waitpid(c, 0, 0);
  } else printf("  kept: %s\n", WORK);
  printf("no-java: %d pass, %d fail\n", PASSES, FAILS);
  if (SUM) fclose(SUM);
  return FAILS ? 1 : 0;
}
