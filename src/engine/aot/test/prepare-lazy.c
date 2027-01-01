/*
 * aot/test/prepare-lazy.c: the test of THE PREPARE, per command (vs.c prepare_once). A pack unpacked since the last
 * prepare (out/pin.unpacked newer than the stamp) prepares what the launched command runs on: `vs -e` the -e evaluator
 * only (out/prepared), never the REPL; the REPL's own first launch the REPL (out/prepared-repl). It FAILS if `vs -e`
 * prepares the REPL again (MEASURED 2026-12-13 on a fresh clone at 3298335813a: 31.5 s of the first -e's 70.0 s were the
 * REPL's two bake-image runs). Also the fresh-install notice: with release/RELEASE.edn and nothing installed, the hint
 * is `vs hydrate`, not "`vs upgrade` moves up".
 *
 * A scratch tree holds a copy of every ENGINE_SOURCES file, this <aot>'s out/vs and a manifest written for the copy,
 * so the engine is current; its launcher is a stub vs-aot (/bin/true), so nothing runs or compiles.
 *
 *   cc -Wno-format-truncation -o <aot>/out/prepare-lazy-test <aot>/test/prepare-lazy.c && <aot>/out/prepare-lazy-test
 *
 * A command that compiles a program also prepares the C compiler (cc-wasm-boot --prepare-behind; its
 * stamp is beside it, in the user's cache), once a cache.
 *
 * It prepares the compile session's saved start too (vs-embed-native --save-start over the dev image; stamp
 * out/prepared-session), once a pack.
 *
 * It needs <aot>/out/vs built from this <aot>'s vs.c (aot/build.c). PREPARE_TEST_AOT / PREPARE_TEST_VS name another
 * <aot> or vs. It prints PASS or FAIL for each check and exits 0 only when all pass.
 */
#define _GNU_SOURCE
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
static char T[PATH_MAX], AOTT[PATH_MAX + 32], OUTT[PATH_MAX + 64], ERR[16384];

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
static int has(const char *p) { struct stat st; return stat(p, &st) == 0; }
static int stamp(const char *name) { char p[PATH_MAX * 2]; snprintf(p, sizeof p, "%s/%s", OUTT, name); return has(p); }
/* `vs <args>` launched as bin/vs launches it, stdin empty; its exit, its stderr in ERR */
static int vs(const char *args) {
  char cmd[PATH_MAX * 8], p[PATH_MAX + 16];
  snprintf(cmd, sizeof cmd,
           "cd %s/cwd && env -u VS_FRONT -u VS_UPGRADE -u VS_E_SNAP -u VS_RUN_CACHE -u VS_COMPILE_CACHE -u VS_REPL_ENTRY "
           "VSROOT=%s/tree VS_LAUNCHER=%s/tree/bin/vs VS_AOT_DIR=%s/stub VS_AOT_CACHE=%s/cache XDG_CACHE_HOME=%s/xdg "
           "TMPDIR=%s/tmp timeout 120 %s/vs %s </dev/null >/dev/null 2>%s/err",
           T, T, T, T, T, T, T, OUTT, args, T);
  int st = system(cmd);
  snprintf(p, sizeof p, "%s/err", T);
  FILE *f = fopen(p, "r");
  size_t k = f ? fread(ERR, 1, sizeof ERR - 1, f) : 0;
  ERR[k] = 0;
  if (f) fclose(f);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128;
}
static void expect(int ok, const char *what) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", what);
  if (!ok) { FAILS++; printf("     stderr: %s\n", ERR); }
}
static int cc_ready(void) { char p[PATH_MAX * 2]; snprintf(p, sizeof p, "%s/xdg/vs/cc-wasm/prepared", T); return has(p); }
static int said(const char *s) { return strstr(ERR, s) != 0; }

/* the stand-ins of the C compiler and of the session's embedder (this test under their names): what each was asked, a line a run */
static int asked(const char *tool, const char *want) {
  char p[PATH_MAX * 2], b[256];
  snprintf(p, sizeof p, "%s/%s.asked", OUTT, tool);
  FILE *f = fopen(p, "r");
  size_t k = f ? fread(b, 1, sizeof b - 1, f) : 0;
  b[k] = 0;
  if (f) fclose(f);
  return strcmp(b, want) == 0;
}
static int cc_asked(const char *want) { return asked("cc-wasm-boot", want); }

int main(int argc, char **argv) {
  if (strstr(argv[0], "/cc-wasm-boot") || strstr(argv[0], "/vs-embed-native")) {
    char l[PATH_MAX + 8];
    snprintf(l, sizeof l, "%s.asked", argv[0]);
    FILE *f = fopen(l, "a");
    if (f) { fprintf(f, "%s\n", argc > 1 ? argv[1] : ""); fclose(f); }
    if (strstr(argv[0], "/vs-embed-native")) return 0;
    snprintf(l, sizeof l, "mkdir -p %s/vs/cc-wasm && : > %s/vs/cc-wasm/prepared", getenv("XDG_CACHE_HOME"), getenv("XDG_CACHE_HOME"));
    return system(l) != 0;
  }
  char self[PATH_MAX], aot[PATH_MAX], vsbin[PATH_MAX + 16], p[PATH_MAX * 2], q[PATH_MAX * 2];
  ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
  if (r <= 0) { perror(argv[0]); return 2; }
  self[r] = 0;
  char me[PATH_MAX];
  snprintf(me, sizeof me, "%s", self);
  *strrchr(self, '/') = 0;   /* <aot>/out */
  snprintf(aot, sizeof aot, "%s", self);
  *strrchr(aot, '/') = 0;    /* <aot> */
  if (getenv("PREPARE_TEST_AOT")) snprintf(aot, sizeof aot, "%s", getenv("PREPARE_TEST_AOT"));
  snprintf(vsbin, sizeof vsbin, "%s/vs", self);
  if (getenv("PREPARE_TEST_VS")) snprintf(vsbin, sizeof vsbin, "%s", getenv("PREPARE_TEST_VS"));
  if (access(vsbin, X_OK) != 0) { fprintf(stderr, "prepare-lazy-test: no %s (aot/build.c)\n", vsbin); return 2; }
  const char *tmp = getenv("TMPDIR");
  snprintf(T, sizeof T, "%s/prepare-lazy-test.XXXXXX", tmp && *tmp ? tmp : "/tmp");
  if (!mkdtemp(T)) { perror("mkdtemp"); return 2; }
  /* the scratch tree: <T>/tree/src/engine/aot with every engine source, out/vs and its manifest */
  snprintf(AOTT, sizeof AOTT, "%s/tree/src/engine/aot", T);
  snprintf(OUTT, sizeof OUTT, "%s/out", AOTT);
  mkdirs(OUTT);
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
  snprintf(q, sizeof q, "%s/cc-wasm-boot", OUTT);
  copy(me, q, 0755);
  snprintf(q, sizeof q, "%s/vs-embed-native", OUTT);
  copy(me, q, 0755);
  snprintf(p, sizeof p, "%s/tree/src/vs/kernel/wasm", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tree/src/vs/kernel/wasm/valuescript-dev.wasm", T);
  put(p, "");
  if (!engine_manifest_write(AOTT, OUTT)) { fprintf(stderr, "prepare-lazy-test: the manifest\n"); return 2; }
  snprintf(p, sizeof p, "%s/stub/out", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/stub/out/vs-aot", T);
  if (symlink("/bin/true", p) != 0) { perror(p); return 2; }
  snprintf(p, sizeof p, "%s/cwd", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tmp", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tree/bin", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tree/release", T); mkdirs(p);
  snprintf(p, sizeof p, "%s/tree/release/RELEASE.edn", T);
  put(p, ";; release/RELEASE.edn (the test's)\n{:base {:version \"0.0.1\"}}\n");
  /* a pack just unpacked: fetch.sh's stamp, no prepare yet */
  snprintf(p, sizeof p, "%s/pin.unpacked", OUTT);
  put(p, "0000\n");

  vs("-e '(+ 1 2)'");
  expect(said("preparing this install") && said("`vs -e` evaluator"), "first -e after an unpack: prepares the -e evaluator");
  expect(!said("REPL start") && !stamp("prepared-repl"), "first -e after an unpack: does NOT prepare the REPL");
  expect(stamp("prepared"), "first -e: out/prepared written");
  expect(said("`vs hydrate` installs") && !said("`vs upgrade` moves up"),
         "nothing installed: the notice says vs hydrate, not vs upgrade");
  vs("-e '(+ 1 2)'");
  expect(!said("preparing"), "second -e: prepares nothing");
  vs("");
  expect(said("preparing the REPL") && said("`vs` REPL start") && !said("evaluator"),
         "first REPL launch: prepares the REPL, and only it");
  expect(stamp("prepared-repl"), "first REPL launch: out/prepared-repl written");
  vs("");
  expect(!said("preparing"), "second REPL launch: prepares nothing");
  /* the C compiler: for the commands that compile a program, once, at the install and not inside the program's compile */
  expect(cc_asked("") && !cc_ready(), "-e and the REPL: no C compiler is fetched");
  expect(asked("vs-embed-native", ""), "-e and the REPL: no compile session's start is made");
  vs("run nothing.clj");
  expect(said("C compiler") && cc_asked("--prepare-behind\n") && cc_ready(), "first run after an unpack: prepares the C compiler");
  expect(said("compile session's start") && asked("vs-embed-native", "--save-start\n") && stamp("prepared-session"),
         "first run after an unpack: prepares the compile session's start");
  expect(!said("evaluator") && !said("REPL start"), "first run after an -e: prepares nothing else");
  vs("run nothing.clj");
  expect(!said("preparing") && cc_asked("--prepare-behind\n"), "second run: prepares nothing");
  snprintf(p, sizeof p, "%s/xdg/vs/cc-wasm/prepared", T);
  unlink(p);
  vs("run nothing.clj");
  expect(said("C compiler") && cc_asked("--prepare-behind\n--prepare-behind\n"), "a run with another cache: prepares its C compiler");
  expect(asked("vs-embed-native", "--save-start\n"), "a run with another cache: the session's start is the install's, not made again");
  /* a newer pack unpacked: -e prepares its evaluator again, still not the REPL */
  {
    struct timeval tv[2];
    gettimeofday(&tv[0], 0);
    tv[0].tv_sec += 30;
    tv[1] = tv[0];
    snprintf(p, sizeof p, "%s/pin.unpacked", OUTT);
    utimes(p, tv);
  }
  vs("-e '(+ 1 2)'");
  expect(said("`vs -e` evaluator") && !said("REPL start"), "a newer pack: -e prepares the evaluator again, not the REPL");

  char cmd[PATH_MAX + 16];
  snprintf(cmd, sizeof cmd, "rm -rf %s", T);
  if (!FAILS && system(cmd) != 0) fprintf(stderr, "prepare-lazy-test: %s left behind\n", T);
  printf("prepare-lazy-test: %d failed\n", FAILS);
  return FAILS ? 1 : 0;
}
