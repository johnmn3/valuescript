/*
 * aot/test/session-start.c: the test of THE SESSION'S SAVED START (vs-embed-native.c). `vs-embed-native --save-start` keeps
 * the dev image as its init leaves it in <module.so>.start; a session that finds the file starts from it. It FAILS if the
 * file holds a value of the environment it was made under, if a session answers otherwise from it than after its own
 * init, or if one starts from it that must not: a variable the init asked for is set, or the file is cut short.
 *
 *   cc -o <aot>/out/session-start-test <aot>/test/session-start.c && <aot>/out/session-start-test [<image.wasm>]
 *
 * The image is the dev image landed beside the pair unless one is named; its native object is found as every session's is
 * (out/vs-aot --build). It is linked into a scratch folder, so no install's file is touched. It prints PASS or FAIL for
 * each check and exits 0 only when all pass.
 */
#define _GNU_SOURCE
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int FAILS;
static char T[PATH_MAX], OUT[PATH_MAX], IMG[PATH_MAX];
static void expect(int ok, const char *what) { printf("%s %s\n", ok ? "PASS" : "FAIL", what); FAILS += !ok; }
static char *text(const char *name, size_t *n) {
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/%s", T, name);
  FILE *f = fopen(p, "rb");
  if (!f) { *n = 0; return strdup(""); }
  fseek(f, 0, SEEK_END);
  long k = ftell(f);
  rewind(f);
  char *b = malloc((size_t) k + 1);
  *n = fread(b, 1, (size_t) k, f);
  b[*n] = 0;
  fclose(f);
  return b;
}
static int sh(const char *fmt, const char *a, const char *b) {
  char c[PATH_MAX * 6];
  int n = snprintf(c, sizeof c, "cd %s && T=%s OUT=%s IMG=%s; ", T, T, OUT, IMG);
  snprintf(c + n, sizeof c - (size_t) n, fmt, a, b);
  return system(c);
}
/* one session over the requests in <T>/in, its rows in <T>/<name>: 1 when it says it started from the saved start. Of a row its
 * tag, its request and its text are kept: the rest are times, pages and places in memory */
static int session(const char *env, const char *name) {
  sh("env %s \"$OUT/vs-embed-native\" --so $T/module.so --exec-load abi --dir $T/work::/ \"$IMG\" session lazy macros library session.vs"
     " < in 2> err | grep -v '^[TP] ' | awk '{$3=$4=$5=$6=$7=\"\"; print}' > %s", env, name);
  size_t n;
  char *e = text("err", &n);
  int from = strstr(e, "from the saved start") != 0;
  free(e);
  return from;
}
static int same(const char *a, const char *b) {
  size_t n, m;
  char *x = text(a, &n), *y = text(b, &m);
  int r = n > 0 && n == m && !memcmp(x, y, n);
  free(x);
  free(y);
  return r;
}

int main(int argc, char **argv) {
  ssize_t r = readlink("/proc/self/exe", OUT, sizeof OUT - 1);
  if (r <= 0) { perror(argv[0]); return 2; }
  OUT[r] = 0;
  *strrchr(OUT, '/') = 0;   /* <aot>/out */
  if (argc > 1 ? !realpath(argv[1], IMG) : snprintf(IMG, sizeof IMG, "%s/../../../vs/kernel/wasm/valuescript-dev.wasm", OUT) < 0) { perror(argv[1]); return 2; }
  const char *tmp = getenv("TMPDIR");
  snprintf(T, sizeof T, "%s/session-start-test.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  if (sh("mkdir work && so=$(\"$OUT/vs-aot\" --build \"$IMG\") && ln -s \"$so\" module.so%s%s", "", "")) { fprintf(stderr, "session-start-test: no native object of %s\n", IMG); return 2; }
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/in", T);
  FILE *f = fopen(p, "w");
  if (!f) { perror(p); return 2; }
  static const char *const forms[] = {"(defn sq [x] (* x x))", "(defmacro twice [f] `(do ~f ~f))", "(def s (mapv sq [1 2 3]))", "(defn g [] (twice (sq 3)))",
                                      "(defmacro bad [] (throw (ex-info \"no\" {})))", "(bad)", "(foo bar", 0};
  for (int i = 0; forms[i]; i++) fprintf(f, "eval %d %zu\n%s", i + 1, strlen(forms[i]), forms[i]);
  fclose(f);

  expect(!session("-u VS_EEK", "own") && same("own", "own"), "no file: the session runs its own init and answers");
  /* THE INSTALL'S STEP: a home with no cache, a C compiler that says when it is asked, and an input nobody closes */
  sh("printf '#!/bin/sh\\n: > %s/asked\\nexec cc \"$@\"\\n' > cc && chmod +x cc%s", T, "");
  expect(!sh("mkfifo open && timeout 15 env MADE_UP_KEY=zebra-in-the-file CC=$T/cc VS_AOT_CACHE=$T/cache \"$OUT/vs-embed-native\""
             " --so $T/module.so --save-start --dir $T/work::/ \"$IMG\" session 0<> open 2> err%s%s", "", ""),
         "--save-start writes the file, and ends though its input stays open");
  expect(!sh("test -e module.so.start && ! test -e asked%s%s", "", ""), "and asks nothing of the C compiler");
  size_t n;
  char *s = text("module.so.start", &n);
  expect(n > 1 << 20 && !memmem(s, n, "zebra-in-the-file", 17) && !memmem(s, n, "MADE_UP_KEY", 11), "the file holds nothing of the environment it was made under");
  free(s);
  expect(session("-u VS_EEK", "saved"), "the next session starts from it");
  expect(same("own", "saved"), "and answers every request as after its own init");
  expect(!session("VS_EEK=draw", "other") && same("own", "other"), "a variable the init asks for is set: its own init");
  expect(session("ANY_OTHER=1", "other") && same("own", "other"), "any other variable set: the saved start");
  sh("truncate -s 2000000 module.so.start%s%s", "", "");
  expect(!session("-u VS_EEK", "other") && same("own", "other"), "a file cut short: its own init");
  if (!FAILS) sh("cd / && rm -rf %s%s", T, "");
  printf("session-start-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
