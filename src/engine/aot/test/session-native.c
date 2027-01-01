/*
 * aot/test/session-native.c: A HOT RECORD OF A COMPILE BECOMES MACHINE CODE, ON AN ENGINE THAT WAS BUILT SOMEWHERE ELSE.
 * A program with a macro is compiled in a session (vs-embed-native): a record the session makes runs from its IR, and one that is
 * called often is built natively while the session goes on. An engine from a pack carries the folder it was built in, which is
 * on no user's machine. MEASURED before (2026-12-26, the released engine): every such build ended with "m.c:2:10: fatal error:
 * vsmod.h: No such file or directory" in the session's err, which nobody reads, and the session went on interpreting.
 *
 *   cc -Wno-format-truncation -o session-native <aot>/test/session-native.c && ./session-native <tree> [summary-file]
 *
 * <tree> is a checkout with its engine installed (gate-fresh-clone.sh's, from the pack) or built (aot/build.c). It compiles a
 * program whose macro counts to 20,000 while it is expanded and reads the session's err: a native object came out of a hot
 * record, and no "vsmod.h" stands there. An engine built in place cannot show the fault, so the row that counts is the gate's.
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
#include <unistd.h>

static char TREE[PATH_MAX], WORK[PATH_MAX];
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
  if (SUM) { fprintf(SUM, "%s  session-native: %s\n", ok ? "PASS" : "FAIL", b); fflush(SUM); }
  if (ok) PASSES++; else FAILS++;
}
static char *slurp(const char *p) {
  FILE *f = fopen(p, "rb");
  char *b = calloc(1, 1);
  size_t n = 0, k;
  char t[65536];
  while (f && (k = fread(t, 1, sizeof t, f)) > 0) { b = realloc(b, n + k + 1); memcpy(b + n, t, k); b[n += k] = 0; }
  if (f) fclose(f);
  return b;
}
static int sh(const char *fmt, ...) {
  char b[16384];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(b, sizeof b, fmt, ap);
  va_end(ap);
  fflush(stdout);
  int st = system(b);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
/* the session's err: WORK/tmp/vs-session-compile.<n>/err, kept by VS_SESSION_KEEP */
static char *session_err(void) {
  char d[PATH_MAX + 8], p[PATH_MAX * 2];
  snprintf(d, sizeof d, "%s/tmp", WORK);
  DIR *h = opendir(d);
  char *b = 0;
  for (struct dirent *e; h && (e = readdir(h));)
    if (!strncmp(e->d_name, "vs-session-compile.", 19)) { snprintf(p, sizeof p, "%s/%s/err", d, e->d_name); free(b); b = slurp(p); }
  if (h) closedir(h);
  return b;
}
/* the program compiled with its own name (a record is keyed by its bytes, and what one compile built the next would find) */
static void compile_it(const char *what, const char *name, const char *env) {
  int rc = sh("cd '%s' && rm -rf tmp && mkdir tmp && printf '(ns %s)\\n(defmacro %s-sum [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (* i i) %d)) a)))\\n"
              "(println (%s-sum 20000))\\n' > %s.vs && TMPDIR='%s/tmp' VS_SESSION_KEEP=1 VS_EMBED_NATIVE_TIMES=1 %s '%s/bin/vs' compile %s.vs -o %s.wasm > %s.log 2>&1",
              WORK, name, name, (int) strlen(name), name, name, WORK, env, TREE, name, name, name);
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/%s.log", WORK, name);
  char *log = slurp(p), *err = session_err();
  row(rc == 0 && err, "%s: the program compiles%s%.300s", what, rc == 0 && err ? "" : "; it said: ", rc == 0 && err ? "" : log);
  char *made = err ? strstr(err, "promoted: native object") : 0, *miss = err ? strstr(err, "vsmod.h") : 0;
  row(made != 0, "%s: a hot record became machine code", what);
  row(!miss, "%s: no \"vsmod.h\" in the session's err%s%.*s", what, miss ? ": " : "", miss ? (int) strcspn(miss, "\n") : 0, miss ? miss : "");
  free(log);
  free(err);
}

int main(int argc, char **argv) {
  if (argc < 2 || !realpath(argv[1], TREE)) { fprintf(stderr, "usage: session-native <tree> [summary-file]\n"); return 64; }
  if (argc > 2) SUM = fopen(argv[2], "a");
  const char *tmp = getenv("TMPDIR"), *off[] = {"VS_EMBED", "VS_RECORD_TIER", "VS_PROMOTE", "VS_AOT_NO_COMPILE", "VS_AOT_MODI", "VS_AOT_MODC", 0};
  for (int i = 0; off[i]; i++) unsetenv(off[i]);
  snprintf(WORK, sizeof WORK, "%s/session-native.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(WORK)) { perror("session-native: the work directory"); return 2; }
  printf("======== session-native: a compile's hot record becomes machine code ========\n");
  compile_it("the engine as it is", "hotone", "");
  if (!getenv("SESSION_NATIVE_KEEP")) sh("rm -rf '%s'", WORK); else printf("  kept: %s\n", WORK);
  printf("session-native: %d pass, %d fail\n", PASSES, FAILS);
  if (SUM) fclose(SUM);
  return FAILS ? 1 : 0;
}
