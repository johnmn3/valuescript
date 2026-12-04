/*
 * builder-ab.c — the builder's own session (src/vs/kernel/wasm/valuescript.wasm, `session session.vs`) through
 * vs-embed (wasmtime 45.0.1) and vs-embed-native (its native object), the same request stream — T-edit's edits as
 * ecalls (src/term/hosts/c/t-edit), calls of the loaded records, a second thread — rows compared with timing blanked. In C
 * (operator, 2026-11-23: no bash or Python in the pipeline); it replaces the M3 agent's builder-ab.py and its bash
 * measure-builder (--measure).
 *
 *   cc -o <aot>/out/builder-ab <aot>/test/embed/builder-ab.c   (aot/build.c builds it)
 *   builder-ab --image <builder.wasm> --work <dir> [--side wasmtime|native|both] [--mode ecall|exec]
 *              [--vs-embed <bin>] [--cwasm <builder.cwasm>] [--native <bin>] [--so <builder native object>]
 *              [--aot <vs-aot>] [--cpus <list, e.g. 2,3>]
 *   builder-ab --measure --image … --work <dir> --vs-embed … --native … --so … --aot … [--cwasm …] [--cpus …]
 *              wasmtime once, then native with a cold record cache (<work>/cache) and again warm: three row sets,
 *              compared, normalized
 * Each side runs in its own preopen <work>/<side>; rows land in <work>/<side>.rows (stderr: .err). With both sides,
 * the normalized rows are compared. Exit 0 on a match.
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

/* T-edit's warm form and edits, then defs whose bodies call legs, a two-argument call, a record called again by k, a
 * second thread, a call there */
static const char *EDITS[][2] = {
  {"1 11", "(defn te [x] x)"},
  {"1 1002", "(defn te [x] (do x))"},
  {"1 1003", "(defn te [x] (let [y x] y))"},
  {"1 1004", "(defn te [y] y)"},
  {"1 1005", "(defn te [x] (let [a x b a] b))"},
  {"1 1006", "(defn te [x] x)"},
  {"1 1007", "(defn te [x] [x x])"},
  {"1 1008", "(defn te [x] [x [x 1]])"},
  {"1 41", "(defn h3 [x] (inc x))"},
  {"2 3 4", "(defn add2 [a b] (+ a b))"},
  {"1 5", "(defn cnt [x] (count [x x x]))"},
  {"0", "(def answer 42)"},
};
#define NEDITS (int) (sizeof EDITS / sizeof *EDITS)
/* --mode exec: THE SESSION under `session exec lazy print` answers each eval with a delta frame the embedder serves by
 * the ABI (--exec-load abi: the request's records loaded by its stream, a def published by its form record) */
static const char *EVALS[] = {"(defn te [x] x)", "(te 5)", "(def v (te [1 2 3]))", "(count v)", "(defn sq [x] (* x x))",
                              "(sq 12)", "(map inc [1 2 3])", "(str \"a\" \"b\" \"c\" \"d\")", "(+ 1 2 3 4 5)",
                              "(reduce + (range 10))"};
#define NEVALS (int) (sizeof EVALS / sizeof *EVALS)

static const char *IMAGE, *VSEMBED, *CWASM, *NATIVE, *SO, *AOT, *CPUS;
static int MODE_EXEC;

static void die(const char *a, const char *b) { fprintf(stderr, "builder-ab: %s%s\n", a, b); exit(2); }
static double now_s(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }

static size_t req(char *out, size_t cap, const char *op, int id, const char *payload) {
  return (size_t) snprintf(out, cap, "%s %d %zu\n%s", op, id, strlen(payload), payload);
}

/* a row with its timing fields blanked: the loader's (L, R, X, D of its ops) and THE SESSION's own clocks (V's µs,
 * T's three phases, D's µs, the delta's load µs on Q) */
static void norm(const char *line, char *out, size_t cap) {
  char buf[8192], *f[128];
  int n = 0;
  snprintf(buf, sizeof buf, "%s", line);
  if (!(isupper((unsigned char) buf[0]) && (buf[1] == ' ' || buf[1] == 0))) { snprintf(out, cap, "%s", line); return; }
  for (char *p = buf;;) {
    f[n++] = p;
    char *sp = strchr(p, ' ');
    if (!sp || n == 128) break;
    *sp = 0;
    p = sp + 1;
  }
  char t = f[0][0];
  const char *last = f[n - 1];
  int loader_op = !strcmp(last, "ecall") || !strcmp(last, "call") || !strcmp(last, "xcall") || !strcmp(last, "spawn") ||
                  !strcmp(last, "kcall") || !strcmp(last, "kload") || !strcmp(last, "kecall");
  if (t == 'L' && n > 5) { f[4] = f[5] = "_"; }
  else if (t == 'R' && n > 5) f[5] = "_";
  else if (t == 'X' && n > 4) f[4] = "_";
  else if (t == 'D' && n > 7 && loader_op) { f[3] = f[4] = f[5] = f[6] = "_"; }
  else if (t == 'V' && n > 6) f[6] = "_";
  else if (t == 'T' && n > 5) { f[3] = f[4] = f[5] = "_"; }
  else if (t == 'D' && n > 7 && !strcmp(last, "-")) f[5] = "_";
  else if (t == 'Q' && n > 3) f[3] = "_";
  out[0] = 0;
  for (int k = 0; k < n; k++) {
    if (k) strncat(out, " ", cap - strlen(out) - 1);
    strncat(out, f[k], cap - strlen(out) - 1);
  }
}

/* --cpus "2,3" / "0-3": the child's affinity, as taskset sets it */
static void set_cpus(void) {
  if (!CPUS || !*CPUS) return;
#ifndef __linux__   /* no sched_setaffinity off Linux (macOS has only affinity hints): the run is unpinned */
  fprintf(stderr, "builder-ab: --cpus is Linux-only; ignored\n");
#else
  cpu_set_t s;
  CPU_ZERO(&s);
  for (const char *p = CPUS; *p;) {
    int a = atoi(p), b = a;
    while (isdigit((unsigned char) *p)) p++;
    if (*p == '-') { p++; b = atoi(p); while (isdigit((unsigned char) *p)) p++; }
    for (int c = a; c <= b; c++) CPU_SET(c, &s);
    if (*p == ',') p++;
  }
  sched_setaffinity(0, sizeof s, &s);
#endif
}

/* start the side's embedder: stdin and stdout pipes (stdout to *rd, stdin from *wr), stderr to err_path */
static pid_t start(char *const argv[], const char *err_path, FILE **rd, FILE **wr) {
  int in[2], out[2];
  if (pipe(in) || pipe(out)) die("pipe", "");
  pid_t pid = fork();
  if (pid < 0) die("fork", "");
  if (pid == 0) {
    set_cpus();
    dup2(in[0], 0);
    dup2(out[1], 1);
    int e = open(err_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (e >= 0) dup2(e, 2);
    close(in[1]);
    close(out[0]);
    execvp(argv[0], argv);
    _exit(127);
  }
  close(in[0]);
  close(out[1]);
  *wr = fdopen(in[1], "w");
  *rd = fdopen(out[0], "r");
  return pid;
}

typedef struct { char **v; int n, cap; } lines_t;
static void add(lines_t *L, const char *s) {
  if (L->n == L->cap) { L->cap = L->cap ? 2 * L->cap : 256; L->v = realloc(L->v, (size_t) L->cap * sizeof *L->v); }
  L->v[L->n++] = strdup(s);
}

/* read rows into L (and rows_f) until `D <rid> … <suffix>`; that row, or 0 at the end */
static const char *wait_for(FILE *rd, FILE *rows_f, lines_t *L, int rid, const char *suffix) {
  static char line[65536];
  char pre[64];
  snprintf(pre, sizeof pre, "D %d ", rid);
  while (fgets(line, sizeof line, rd)) {
    fputs(line, rows_f);
    fflush(rows_f);
    line[strcspn(line, "\n")] = 0;
    add(L, line);
    size_t ls = strlen(line), ss = strlen(suffix);
    if (!strncmp(line, pre, strlen(pre)) && ls > ss && line[ls - ss - 1] == ' ' && !strcmp(line + ls - ss, suffix))
      return line;
  }
  return 0;
}

static int build_argv(const char *side, const char *dir, char **a) {
  int k = 0;
  if (!strcmp(side, "wasmtime")) {
    a[k++] = (char *) VSEMBED;
    if (CWASM) { a[k++] = "--cwasm"; a[k++] = (char *) CWASM; }
  } else {
    a[k++] = (char *) NATIVE;
    a[k++] = "--so";
    a[k++] = (char *) SO;
    if (AOT) { a[k++] = "--engine"; a[k++] = (char *) AOT; }
  }
  if (MODE_EXEC) { a[k++] = "--exec-load"; a[k++] = "abi"; }
  a[k++] = "--dir";
  a[k++] = (char *) dir;
  a[k++] = (char *) IMAGE;
  a[k++] = "session";
  if (MODE_EXEC) { a[k++] = "exec"; a[k++] = "lazy"; a[k++] = "print"; }
  a[k++] = "session.vs";
  a[k] = 0;
  return k;
}

static lines_t run_side(const char *side, const char *w, const char *label) {
  char d[PATH_MAX + 64], dir[PATH_MAX + 80], rows[PATH_MAX + 64], err[PATH_MAX + 64], *a[32], buf[8192];
  lines_t L = {0};
  snprintf(d, sizeof d, "%s/%s", w, side);
  mkdir(w, 0755);
  mkdir(d, 0755);
  snprintf(dir, sizeof dir, "%s::/", d);
  snprintf(rows, sizeof rows, "%s/%s.rows", w, side);
  snprintf(err, sizeof err, "%s/%s.err", w, side);
  build_argv(side, dir, a);
  if (!strcmp(side, "wasmtime") && !VSEMBED) die("--vs-embed is needed for the wasmtime side", "");
  if (!strcmp(side, "native") && (!NATIVE || !SO)) die("--native and --so are needed for the native side", "");
  FILE *rd, *wr, *rf = fopen(rows, "w");
  double t0 = now_s();
  pid_t pid = start(a, err, &rd, &wr);
  int rid = 1, last_k = -1;
  if (MODE_EXEC) {
    for (int i = 0; i < NEVALS; i++) { req(buf, sizeof buf, "eval", i + 1, EVALS[i]); fputs(buf, wr); }
    req(buf, sizeof buf, "quit", NEVALS + 1, "");
    fputs(buf, wr);
    fclose(wr);
    char line[65536];
    while (fgets(line, sizeof line, rd)) {
      fputs(line, rf);
      line[strcspn(line, "\n")] = 0;
      add(&L, line);
      if ((!strncmp(line, "Q ", 2) || !strncmp(line, "R ", 2) || !strncmp(line, "E ", 2)) && strncmp(line, "E 0 ", 4))
        printf("%s: %s\n", label, line);
    }
  } else {
    for (int i = 0; i < NEDITS; i++, rid++) {
      char payload[512];
      snprintf(payload, sizeof payload, "%s\n%s", EDITS[i][0], EDITS[i][1]);
      req(buf, sizeof buf, "ecall", rid, payload);
      fputs(buf, wr);
      fflush(wr);
      const char *got = wait_for(rd, rf, &L, rid, "ecall");
      if (!got) break;
      printf("%s: %-40s %s\n", label, EDITS[i][1], got);
    }
    /* the last fn record that answered an R row: call it again by k, then from a second thread */
    for (int i = 0; i < L.n; i++) {
      int x, k;
      if (sscanf(L.v[i], "R %d 0 %d ", &x, &k) == 2) last_k = k;
    }
    if (last_k >= 0) {
      char p1[64], p3[64];
      snprintf(p1, sizeof p1, "%d 7", last_k);
      snprintf(p3, sizeof p3, "1 %d 4242", last_k);
      const char *ops[3][2] = {{"call", p1}, {"spawn", ""}, {"xcall", p3}};
      for (int t = 0; t < 3; t++, rid++) {
        req(buf, sizeof buf, ops[t][0], rid, ops[t][1]);
        fputs(buf, wr);
        fflush(wr);
        const char *got = wait_for(rd, rf, &L, rid, ops[t][0]);
        printf("%s: %s %-30s %s\n", label, ops[t][0], ops[t][1], got ? got : "(none)");
      }
    }
    req(buf, sizeof buf, "quit", rid, "");
    fputs(buf, wr);
    fclose(wr);
    char line[65536];
    while (fgets(line, sizeof line, rd)) {
      fputs(line, rf);
      line[strcspn(line, "\n")] = 0;
      add(&L, line);
    }
  }
  fclose(rd);
  fclose(rf);
  int st;
  waitpid(pid, &st, 0);
  printf("%s: exit %d, %d rows, %.1f s wall\n", label, WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st), L.n, now_s() - t0);
  return L;
}

static int compare(lines_t a, lines_t b, int verbose) {
  int same = a.n == b.n, m = a.n > b.n ? a.n : b.n, differ = 0;
  for (int i = 0; i < m; i++) {
    char x[8192], y[8192];
    if (i < a.n) norm(a.v[i], x, sizeof x); else snprintf(x, sizeof x, "<none>");
    if (i < b.n) norm(b.v[i], y, sizeof y); else snprintf(y, sizeof y, "<none>");
    int eq = !strcmp(x, y);
    if (!eq) { same = 0; differ++; }
    if (verbose) { if (eq) printf("  = %s\n", x); else printf("  ≠ %s\n      native: %s\n", x, y); }
  }
  return verbose ? same : differ;
}

int main(int argc, char **argv) {
  const char *side = "both", *work = 0;
  int measure = 0;
  for (int i = 1; i < argc; i++) {
    const char *k = argv[i], *v = i + 1 < argc ? argv[i + 1] : 0;
    if (!strcmp(k, "--measure")) { measure = 1; continue; }
    if (!v) die("a value is missing after ", k);
    if (!strcmp(k, "--side")) side = v;
    else if (!strcmp(k, "--mode")) MODE_EXEC = !strcmp(v, "exec");
    else if (!strcmp(k, "--image")) IMAGE = v;
    else if (!strcmp(k, "--work")) work = v;
    else if (!strcmp(k, "--vs-embed")) VSEMBED = v;
    else if (!strcmp(k, "--cwasm")) CWASM = v;
    else if (!strcmp(k, "--native")) NATIVE = v;
    else if (!strcmp(k, "--so")) SO = v;
    else if (!strcmp(k, "--aot")) AOT = v;
    else if (!strcmp(k, "--cpus")) CPUS = v;
    else die("unknown argument ", k);
    i++;
  }
  if (!IMAGE || !work) die("usage: builder-ab --image <builder.wasm> --work <dir> [...]", "");
  char w[PATH_MAX];
  mkdir(work, 0755);
  if (!realpath(work, w)) die("bad --work ", work);
  if (measure) {
    /* measure-builder's three runs: wasmtime, native with a cold record cache (its own, under <work>), native warm */
    char cache[PATH_MAX + 16], sub[PATH_MAX + 16];
    time_t t = time(0);
    char ts[64];
    setenv("TZ", "America/New_York", 1);
    tzset();
    strftime(ts, sizeof ts, "%Y-%m-%d %I:%M:%S %p ET", localtime(&t));
    printf("start %s\n", ts);
    snprintf(sub, sizeof sub, "%s/w", w);
    lines_t wl = run_side("wasmtime", sub, "wasmtime");
    snprintf(cache, sizeof cache, "%s/cache", w);
    setenv("VS_AOT_CACHE", cache, 1);
    setenv("VS_EMBED_NATIVE_TIMES", "1", 1);
    snprintf(sub, sizeof sub, "%s/cold", w);
    lines_t cl = run_side("native", sub, "native-cold");
    snprintf(sub, sizeof sub, "%s/warm", w);
    lines_t hl = run_side("native", sub, "native-warm");
    t = time(0);
    strftime(ts, sizeof ts, "%Y-%m-%d %I:%M:%S %p ET", localtime(&t));
    printf("end %s\n", ts);
    printf("cold: %d wasmtime rows, %d native rows, %d differ\n", wl.n, cl.n, compare(wl, cl, 0));
    printf("warm: %d wasmtime rows, %d native rows, %d differ\n", wl.n, hl.n, compare(wl, hl, 0));
    return compare(wl, cl, 0) || compare(wl, hl, 0);
  }
  if (!strcmp(side, "both")) {
    lines_t a = run_side("wasmtime", w, "wasmtime"), b = run_side("native", w, "native");
    int same = compare(a, b, 1);
    printf(same ? "ROWS MATCH\n" : "ROWS DIFFER\n");
    return same ? 0 : 1;
  }
  run_side(side, w, side);
  return 0;
}
