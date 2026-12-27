/*
 * aot/test/snap-of.c: the -e start image is of the evaluator beside it, or it is not used (vs.c snap_from, snap_kick). The
 * image is kept by commit, and an engine pack is not the commit: a new pack at the same commit (a pull, a `vs -e` on the
 * engine still installed, then `vs upgrade`), an evaluator copied in by hand, or a pack whose image modules were made from
 * another evaluator left an image that answered with the OLD evaluator's words, silently (MEASURED 2026-12-26: 35 of 382 lines).
 *
 * A scratch git tree holds a copy of every ENGINE_SOURCES file, this <aot>'s out/vs, and a pack of words: eval-any.wasm holds
 * the evaluator's name, and the stub vs-aot answers a line with the name of the evaluator it was given, writes each call
 * down, and "builds" a module by copying it. So the image kept for the commit (snap.so) reads as the evaluator it is of, and
 * nothing runs or compiles.
 *
 *   cc -Wno-format-truncation -o <aot>/out/snap-of-test <aot>/test/snap-of.c && <aot>/out/snap-of-test
 *
 * It needs git and <aot>/out/vs built from this <aot>'s vs.c (aot/build.c). SNAP_TEST_AOT / SNAP_TEST_VS name another <aot> or
 * vs. It prints PASS or FAIL for each check and exits 0 only when all pass.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>
#include "../sha256.h"
#include "../engine-sources.h"

static int FAILS;
static char T[PATH_MAX], AOTT[PATH_MAX + 32], OUTT[PATH_MAX + 64], PRE[PATH_MAX + 64], SELF[PATH_MAX], OUT[4096], ERR[16384], WHY[PATH_MAX * 2 + 256];

static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f || fputs(text, f) < 0 || fclose(f) != 0) { perror(path); exit(2); }
}
static void copy(const char *from, const char *to, mode_t mode) {
  FILE *a = fopen(from, "rb"), *b = a ? fopen(to, "wb") : 0;
  if (!a || !b) { perror(a ? to : from); exit(2); }
  char buf[65536];
  size_t n;
  while ((n = fread(buf, 1, sizeof buf, a)) > 0) if (fwrite(buf, 1, n, b) != n) { perror(to); exit(2); }
  fclose(a);
  if (fclose(b) != 0) { perror(to); exit(2); }
  chmod(to, mode);
}
static void mkdirs(const char *p) {
  char b[PATH_MAX * 2];
  snprintf(b, sizeof b, "%s", p);
  for (char *s = b + 1; *s; s++) if (*s == '/') { *s = 0; mkdir(b, 0755); *s = '/'; }
  mkdir(b, 0755);
}
static char *slurp(const char *p, char *out, size_t n) {
  FILE *f = fopen(p, "r");
  size_t k = f ? fread(out, 1, n - 1, f) : 0;
  out[k] = 0;
  if (f) fclose(f);
  return out;
}
/* a file of <T>, written and dated `sec` seconds from now (two files made in one instant are still two evaluators) */
static void dated(const char *path, long sec) {
  struct timeval tv[2];
  gettimeofday(&tv[0], 0);
  tv[0].tv_sec += sec;
  tv[1] = tv[0];
  if (utimes(path, tv) != 0) { perror(path); exit(2); }
}
/* <aot>/prebuilt/eval-any as a pack leaves it: an evaluator of this name, and image modules made from the one named `of` */
static void pack(const char *name, const char *of, long sec) {
  char p[PATH_MAX * 2], hex[65];
  snprintf(p, sizeof p, "%s/of.tmp", T);
  put(p, of);
  if (!sha_file(p, hex)) exit(2);
  snprintf(p, sizeof p, "%s/snap.of", PRE); put(p, hex);
  snprintf(p, sizeof p, "%s/eval-any.wasm", PRE); put(p, name); dated(p, sec);
  snprintf(p, sizeof p, "%s/eval-any.names", PRE); put(p, "");
  snprintf(p, sizeof p, "%s/eval-snap.wasm", PRE); put(p, "the tool\n");
  snprintf(p, sizeof p, "%s/eval-snap.names", PRE); put(p, "");
  snprintf(p, sizeof p, "%s/instr.wasm", PRE); put(p, of);
  snprintf(p, sizeof p, "%s/snap.wasm", PRE); put(p, of);
  snprintf(p, sizeof p, "%s/snap.dumplen", PRE); put(p, "5\n");
}
static void unpacked(void) {   /* fetch.sh's stamp, and a last prepare that is older: a pack was installed since */
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/pin.unpacked", OUTT);
  put(p, "0000\n");
  dated(p, -10);
  snprintf(p, sizeof p, "%s/prepared", OUTT);
  if (access(p, F_OK) == 0) dated(p, -1000);
}
/* `bin/vs -e <form>`: its answer in OUT, its words in ERR, the calls of the stub since in <T>/calls */
static void vs_e(const char *form) {
  char cmd[PATH_MAX * 8], p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/calls", T);
  put(p, "");
  snprintf(cmd, sizeof cmd,
           "cd %s/cwd && env -u VS_FRONT -u VS_UPGRADE -u VS_E_SNAP -u VS_E_ANY -u VS_E_SNAP_COMPILE -u VS_AOT_NO_COMPILE "
           "-u VS_AOT_CACHE -u WASMTIME_BIN VSROOT=%s/tree VS_LAUNCHER=%s/tree/bin/vs VS_AOT_DIR=%s HOME=%s/home "
           "XDG_CACHE_HOME=%s/xdg TMPDIR=%s/tmp SNAP_TEST_T=%s PATH=/usr/bin:/bin timeout 170 %s/vs -e '%s' "
           "</dev/null >%s/out 2>%s/err", T, T, T, AOTT, T, T, T, T, OUTT, form, T, T);
  if (system(cmd) < 0) { perror("system"); exit(2); }
  snprintf(p, sizeof p, "%s/out", T); slurp(p, OUT, sizeof OUT);
  snprintf(p, sizeof p, "%s/err", T); slurp(p, ERR, sizeof ERR);
}
static int called(const char *what) {
  char p[PATH_MAX * 2], b[16384];
  snprintf(p, sizeof p, "%s/calls", T);
  return strstr(slurp(p, b, sizeof b), what) != 0;
}
/* the directory of the kept image (there is one: one tree, one environment) */
static const char *image_dir(void) {
  static char d[PATH_MAX * 3];
  char p[PATH_MAX * 2];
  snprintf(p, sizeof p, "%s/xdg/vs/run-e-snap", T);
  DIR *h = opendir(p);
  d[0] = 0;
  for (struct dirent *e; h && (e = readdir(h));) if (e->d_name[0] != '.') snprintf(d, sizeof d, "%s/%s", p, e->d_name);
  if (h) closedir(h);
  return d;
}
static int image_of(const char *name) {   /* the image kept for this commit is of the evaluator of this name; 0: there is none */
  char p[PATH_MAX * 4], b[256];
  snprintf(p, sizeof p, "%s/snap.so", image_dir());
  snprintf(WHY, sizeof WHY, "the kept image: %s", slurp(p, b, sizeof b)[0] ? b : "none");
  return !strcmp(b, name);
}
static void expect(int ok, const char *what) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", what);
  if (!ok) { FAILS++; printf("     %s\n     answer: %s\n     stderr: %s\n", WHY, OUT, ERR); }
}
static int said(const char *s) { return strstr(ERR, s) != 0; }

int main(int argc, char **argv) {
  (void) argc;
  char aot[PATH_MAX], vsbin[PATH_MAX + 16], p[PATH_MAX * 4], q[PATH_MAX * 2], cmd[PATH_MAX * 4];
  ssize_t r = readlink("/proc/self/exe", SELF, sizeof SELF - 1);
  if (r > 0) SELF[r] = 0;
  else if (!realpath(argv[0], SELF)) { perror(argv[0]); return 2; }
  *strrchr(SELF, '/') = 0;   /* <aot>/out */
  snprintf(aot, sizeof aot, "%s", SELF);
  *strrchr(aot, '/') = 0;
  if (getenv("SNAP_TEST_AOT")) snprintf(aot, sizeof aot, "%s", getenv("SNAP_TEST_AOT"));
  snprintf(vsbin, sizeof vsbin, "%s/vs", SELF);
  if (getenv("SNAP_TEST_VS")) snprintf(vsbin, sizeof vsbin, "%s", getenv("SNAP_TEST_VS"));
  if (access(vsbin, X_OK) != 0) { fprintf(stderr, "snap-of-test: no %s (aot/build.c)\n", vsbin); return 2; }
  const char *tmp = getenv("TMPDIR");
  snprintf(T, sizeof T, "%s/snap-of-test.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  snprintf(AOTT, sizeof AOTT, "%s/tree/src/engine/aot", T);
  snprintf(OUTT, sizeof OUTT, "%s/out", AOTT);
  snprintf(PRE, sizeof PRE, "%s/prebuilt/eval-any", AOTT);
  mkdirs(OUTT);
  mkdirs(PRE);
  for (int i = 0; ENGINE_SOURCES[i]; i++) {
    snprintf(p, sizeof p, "%s/%s", aot, ENGINE_SOURCES[i]);
    snprintf(q, sizeof q, "%s/%s", AOTT, ENGINE_SOURCES[i]);
    char d[PATH_MAX * 2];
    snprintf(d, sizeof d, "%s", q);
    *strrchr(d, '/') = 0;
    mkdirs(d);
    copy(p, q, 0644);
  }
  snprintf(q, sizeof q, "%s/vs", OUTT);
  copy(vsbin, q, 0755);
  if (!engine_manifest_write(AOTT, OUTT)) { fprintf(stderr, "snap-of-test: the manifest\n"); return 2; }
  for (const char *const *d = (const char *const[]){"cwd", "tmp", "home", "obj", "tree/bin", "tree/src/vs", 0}; *d; d++) {
    snprintf(p, sizeof p, "%s/%s", T, *d);
    mkdirs(p);
  }
  /* the stub: --build copies the module and names the copy; the instrumented module's run prints a dump of 5 bytes; a run of
   * the evaluator (its last word) prints that evaluator's name */
  snprintf(p, sizeof p, "%s/vs-aot", OUTT);
  put(p, "#!/bin/sh\necho \"$*\" >> \"$SNAP_TEST_T/calls\"\nfor last; do :; done\ncase \"$1\" in\n"
         "--build) o=\"$SNAP_TEST_T/obj/$(basename \"$2\").$$\"; cp \"$2\" \"$o\"; echo \"$o\" ;;\n"
         "--inherit-env) printf 'DUMP\\n' ;;\n--host) cat \"$last\" ;;\n*) exit 1 ;;\nesac\n");
  chmod(p, 0755);
  snprintf(p, sizeof p, "%s/vs-load", OUTT);
  put(p, "#!/bin/sh\necho 3\n");   /* the build's own check of (+ 1 2) */
  chmod(p, 0755);
  snprintf(p, sizeof p, "%s/tree/src/vs/a.vs", T);
  put(p, "(ns a)\n");
  snprintf(cmd, sizeof cmd, "cd %s/tree && git init -q . && git add src/vs/a.vs && git -c user.name=test -c user.email=test@localhost "
                            "-c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m test", T);
  if (system(cmd) != 0) { fprintf(stderr, "snap-of-test: git\n"); return 2; }

  pack("one\n", "one\n", -300);
  unpacked();
  vs_e("(+ 1 2)");
  expect(image_of("one\n"), "an install: this commit's image is of its evaluator");
  /* another pack at the same commit: `vs upgrade` after a pull whose first `vs -e` ran on the engine still installed */
  pack("two\n", "two\n", -200);
  unpacked();
  vs_e("(+ 1 2)");
  expect(image_of("two\n"), "another pack at the same commit: the install makes the image again, of the new evaluator");
  /* and one kept by a launcher that did not write what its image is of */
  snprintf(p, sizeof p, "%s/from", image_dir());
  unlink(p);
  snprintf(p, sizeof p, "%s/snap.so", image_dir());
  put(p, "before\n");
  unpacked();
  vs_e("(+ 1 2)");
  expect(image_of("two\n"), "an image from before this check: the install makes it again");
  /* a build of the evaluator before, still running when the pack is installed */
  pack("three\n", "three\n", -100);
  unpacked();
  snprintf(p, sizeof p, "%s/building", image_dir());
  mkdirs(p);
  snprintf(cmd, sizeof cmd, "sh -c 'sleep 2; echo old > %s/snap.so' >/dev/null 2>&1 & echo $! > %s/pid", image_dir(), p);
  if (system(cmd) != 0) return 2;
  vs_e("(+ 1 2)");
  expect(image_of("three\n"), "a build of the replaced evaluator still running: waited for, then the image is made again");
  /* an evaluator put in with no install: it answers itself, and nothing is built */
  pack("four\n", "four\n", -50);
  vs_e("(+ 1 2)");
  expect(!strcmp(OUT, "four\n"), "another evaluator with no install: the evaluator beside the image answers");
  expect(said("fast start is of another evaluator") && said("`vs upgrade`"), "and one line says why it is slower, and what mends it");
  expect(!said("preparing") && !called("--build") && !image_of("four\n"), "and nothing is built at a launch");
  /* a pack whose image modules were made from another evaluator than its own */
  pack("five\n", "one\n", -20);
  unpacked();
  vs_e("(+ 1 2)");
  expect(!strcmp(OUT, "five\n") && !image_of("one\n"), "a pack with another evaluator's image modules: they are not used, its evaluator answers");
  expect(said("a fault of the pack"), "and one line says so");
  vs_e("(+ 1 2)");
  expect(!strcmp(OUT, "five\n") && !called("--build"), "the next line too, and nothing is tried again");

  snprintf(cmd, sizeof cmd, "rm -rf %s", T);
  if (!FAILS && system(cmd) != 0) fprintf(stderr, "snap-of-test: %s left behind\n", T);
  if (FAILS) printf("snap-of-test: %s is kept\n", T);
  printf("snap-of-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
